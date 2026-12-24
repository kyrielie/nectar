//
//  AmbrosiaSQLiteImportTable.swift
//  ArticlesDatabase
//
//  SQLite transfer route (client side): Phase 2, section 2e "Import path"
//  and the Wire Contract's status field mapping.
//
//  This does the entire import in one shot via ATTACH DATABASE + INSERT OR
//  REPLACE ... SELECT, rather than reading every row into Swift structs --
//  this is the entire import, with no post-copy search reindexing and no
//  BookReadStateTable writes (explicit non-goals; confirmed accepted
//  trade-off, do not add back in).
//
//  bookKey is computed per row with a SQL CASE expression that mirrors
//  ParsedItem.bookKey's precedence exactly (anthology series id/name, then
//  AO3 work id, then the wire row's own `id`) -- see ParsedItem.swift's
//  bookKey doc comment. Do not reorder this without re-checking that source.
//

import Foundation
import Articles
import RSParser
import os
import RSDatabase
import RSDatabaseObjC

/// Manifest describing one page's position within a paginated `.sqlite`
/// transfer walk, read from the `transfer_manifest`
/// table Ambrosia writes alongside `items` in every page file. Public so
/// `AmbrosiaSQLiteTransferFetcher` (Account module) can read and validate a
/// page before deciding whether to import it at all.
public struct AmbrosiaSQLiteTransferManifest: Sendable {
	public let walkID: String
	public let pageNumber: Int
	public let hasMore: Bool
	public let pageRowCount: Int
	public let expectedTotalRowCount: Int
}

public enum AmbrosiaSQLiteImportError: Error, CustomStringConvertible {
	case couldNotOpenTransferFile(String)
	case couldNotReadWireFormatVersion
	case wireFormatVersionMismatch(found: Int32, expected: Int32)
	case attachFailed
	case importFailed(String)
	case manifestMissing
	case manifestRowCountMismatch(claimed: Int, actual: Int)

	public var description: String {
		switch self {
		case .couldNotOpenTransferFile(let path):
			return "Ambrosia SQLite transfer: could not open downloaded file at \(path)"
		case .couldNotReadWireFormatVersion:
			return "Ambrosia SQLite transfer: could not read PRAGMA user_version from downloaded file"
		case .wireFormatVersionMismatch(let found, let expected):
			return "Ambrosia SQLite transfer: wire format version mismatch (file is v\(found), app expects v\(expected)) -- this is a build/version skew bug, not a compatibility condition to handle gracefully"
		case .attachFailed:
			return "Ambrosia SQLite transfer: ATTACH DATABASE failed"
		case .importFailed(let detail):
			return "Ambrosia SQLite transfer: import failed (\(detail))"
		case .manifestMissing:
			return "Ambrosia SQLite transfer: transfer_manifest table missing or unreadable in downloaded page file"
		case .manifestRowCountMismatch(let claimed, let actual):
			return "Ambrosia SQLite transfer: transfer_manifest page_row_count (\(claimed)) does not match actual items row count (\(actual)) in downloaded page file"
		}
	}
}

enum AmbrosiaSQLiteImportTable {

	private static let logger = Logger(subsystem: "ArticlesDatabase", category: "AmbrosiaSQLiteImportTable")

	/// The alias the transfer file is ATTACHed under for the duration of the import.
	private static let attachedSchemaName = "ambrosia_transfer"

	/// Phase 0 verification item: reads `PRAGMA user_version` off the downloaded,
	/// not-yet-attached file with a lightweight standalone `sqlite3_open`, not a
	/// full `DatabaseQueue`/`FMDatabase` open against the app's own connection.
	/// Must happen before ATTACH DATABASE, not inside the same transaction as
	/// the import -- do this check first and fail hard on
	/// mismatch before touching the app database at all.
	static func readWireFormatVersion(atPath path: String) throws -> Int32 {
		guard let standaloneDatabase = FMDatabase(path: path), standaloneDatabase.open() else {
			throw AmbrosiaSQLiteImportError.couldNotOpenTransferFile(path)
		}
		defer { standaloneDatabase.close() }

		guard let resultSet = standaloneDatabase.executeQuery("PRAGMA user_version;", withArgumentsIn: []) else {
			throw AmbrosiaSQLiteImportError.couldNotReadWireFormatVersion
		}
		defer { resultSet.close() }

		guard resultSet.next() else {
			throw AmbrosiaSQLiteImportError.couldNotReadWireFormatVersion
		}
		return resultSet.int(forColumnIndex: 0)
	}

	/// Reads and validates `transfer_manifest` off the downloaded, not-yet-attached
	/// page file, after first re-running the same wire-format-version check as
	/// `readWireFormatVersion` (both must happen before ATTACH DATABASE, and
	/// before any decision is made about whether this page is trustworthy
	/// enough to import at all.
	///
	/// Also verifies `page_row_count` against the actual row count in this
	/// file's own `items` table: a page whose manifest disagrees with its own
	/// row data is internally inconsistent and must not be imported, per 3c
	/// ("this page's file is internally inconsistent, don't trust any of it").
	static func readAndValidateManifest(atPath path: String, expectedWireFormatVersion: Int32) throws -> AmbrosiaSQLiteTransferManifest {
		let foundVersion = try readWireFormatVersion(atPath: path)
		guard foundVersion == expectedWireFormatVersion else {
			throw AmbrosiaSQLiteImportError.wireFormatVersionMismatch(found: foundVersion, expected: expectedWireFormatVersion)
		}

		guard let standaloneDatabase = FMDatabase(path: path), standaloneDatabase.open() else {
			throw AmbrosiaSQLiteImportError.couldNotOpenTransferFile(path)
		}
		defer { standaloneDatabase.close() }

		guard let manifestResultSet = standaloneDatabase.executeQuery(
			"SELECT walk_id, page_number, has_more, page_row_count, expected_total_row_count FROM transfer_manifest LIMIT 1;",
			withArgumentsIn: []
		) else {
			throw AmbrosiaSQLiteImportError.manifestMissing
		}
		guard manifestResultSet.next(), let walkID = manifestResultSet.swiftString(forColumn: "walk_id") else {
			manifestResultSet.close()
			throw AmbrosiaSQLiteImportError.manifestMissing
		}
		let pageNumber = Int(manifestResultSet.int(forColumn: "page_number"))
		let hasMore = manifestResultSet.bool(forColumn: "has_more")
		let pageRowCount = Int(manifestResultSet.int(forColumn: "page_row_count"))
		let expectedTotalRowCount = Int(manifestResultSet.int(forColumn: "expected_total_row_count"))
		manifestResultSet.close()

		guard let countResultSet = standaloneDatabase.executeQuery("SELECT COUNT(*) FROM items;", withArgumentsIn: []),
		      let actualRowCount = countResultSet.intWithCountResult() else {
			throw AmbrosiaSQLiteImportError.manifestMissing
		}
		guard actualRowCount == pageRowCount else {
			throw AmbrosiaSQLiteImportError.manifestRowCountMismatch(claimed: pageRowCount, actual: actualRowCount)
		}

		return AmbrosiaSQLiteTransferManifest(
			walkID: walkID,
			pageNumber: pageNumber,
			hasMore: hasMore,
			pageRowCount: pageRowCount,
			expectedTotalRowCount: expectedTotalRowCount
		)
	}

	/// Runs the version check (2b) and, on success, the full import (2e) --
	/// ATTACH, bulk-copy `items` into `articles`/`statuses` computing `bookKey`
	/// per row, DETACH. Everything after the version check happens inside one
	/// transaction: a hard error midway rolls back cleanly with no partial writes.
	///
	/// Returns which incoming articleIDs were new vs. already-present before
	/// this import, so the caller can construct an `ArticleChanges` and post
	/// `.AccountDidDownloadArticles` -- previously this import path wrote
	/// straight into `articles`/`statuses` via `INSERT OR REPLACE ... SELECT`
	/// without ever producing `Article` values, so that notification never
	/// fired for `.sqlite`-routed imports.
	static func importTransfer(temporaryFilePath: String, feedID: String, expectedWireFormatVersion: Int32, queue: DatabaseQueue) throws -> (new: Set<String>, updated: Set<String>) {

		let foundVersion = try readWireFormatVersion(atPath: temporaryFilePath)
		guard foundVersion == expectedWireFormatVersion else {
			throw AmbrosiaSQLiteImportError.wireFormatVersionMismatch(found: foundVersion, expected: expectedWireFormatVersion)
		}

		do {
			return try queue.withAttachedDatabase(atPath: temporaryFilePath, alias: attachedSchemaName) { database in
				try Self.executeImportTransaction(feedID: feedID, database: database)
			}
		} catch {
			throw Self.logAndMapImportError(error, feedID: feedID)
		}
	}

	/// Asynchronous counterpart to `importTransfer` that runs `ATTACH DATABASE`
	/// and the merge transaction via `DatabaseQueue.withAttachedDatabaseAsync`
	/// without blocking the caller or a Swift concurrency thread.
	static func importTransferAsync(temporaryFilePath: String, feedID: String, expectedWireFormatVersion: Int32, queue: DatabaseQueue) async throws -> (new: Set<String>, updated: Set<String>) {
		let foundVersion = try readWireFormatVersion(atPath: temporaryFilePath)
		guard foundVersion == expectedWireFormatVersion else {
			throw AmbrosiaSQLiteImportError.wireFormatVersionMismatch(found: foundVersion, expected: expectedWireFormatVersion)
		}

		do {
			return try await queue.withAttachedDatabaseAsync(atPath: temporaryFilePath, alias: attachedSchemaName) { database in
				try Self.executeImportTransaction(feedID: feedID, database: database)
			}
		} catch {
			throw Self.logAndMapImportError(error, feedID: feedID)
		}
	}

	private static func executeImportTransaction(feedID: String, database: FMDatabase) throws -> (new: Set<String>, updated: Set<String>) {
		guard database.beginTransaction() else {
			throw AmbrosiaSQLiteImportError.importFailed("begin transaction: \(database.lastErrorMessage() ?? "unknown error")")
		}
		do {
			let result = try Self.copyItems(feedID: feedID, database: database)
			guard database.commit() else {
				throw AmbrosiaSQLiteImportError.importFailed("commit: \(database.lastErrorMessage() ?? "unknown error")")
			}
			database.clearCachedStatements()
			return result
		} catch {
			database.rollback()
			database.clearCachedStatements()
			throw error
		}
	}

	private static func logAndMapImportError(_ error: Error, feedID: String) -> Error {
		if let importError = error as? AmbrosiaSQLiteImportError {
			Self.logger.error("AmbrosiaSQLiteImportTable: import failed for feedID \(feedID, privacy: .public): \(String(describing: importError), privacy: .public)")
			return importError
		}
		let nsError = error as NSError
		if nsError.domain == "RSDatabase.AttachedDatabase" {
			Self.logger.error("AmbrosiaSQLiteImportTable: ATTACH failed for feedID \(feedID, privacy: .public): \(nsError.localizedDescription, privacy: .public)")
			return AmbrosiaSQLiteImportError.attachFailed
		}
		Self.logger.error("AmbrosiaSQLiteImportTable: import failed for feedID \(feedID, privacy: .public): \(String(describing: error), privacy: .public)")
		return error
	}

	/// Canonical `works.workID` SQL expression, mirrored from `WorkIdentity.workID`
	/// for non-anthology, non-series wire rows. Covered by `WorkIdentitySQLParityTests`.
	static let workIDSQLExpression = """
	CASE
	  WHEN ao3_work_id IS NOT NULL AND ao3_work_id != '' THEN '\(BookKeyPrefix.ao3Work)' || ao3_work_id
	  ELSE 'ambrosia:' || id
	END
	"""

	/// bookKey precedence, mirrored from ParsedItem.bookKey exactly:
	/// 1. ao3_series_id non-empty                  -> "ao3-series:<id>"
	///    (routes on ao3_series_id's presence, not is_anthology -- a series-group
	///    row sets ao3_series_id without is_anthology, and needs the same
	///    single-pre-merged-row keying an anthology-with-a-series-id gets)
	/// 2. isAnthology && series_name non-null     -> "calibre-series:<name>"
	/// 3. ao3_work_id non-empty                   -> "ao3-work:<id>"
	/// 4. fallback                                -> the wire row's own id
	/// `internal`-by-default (not `public`): nothing outside the module
	/// gains access, but this widening lets `@testable import
	/// ArticlesDatabase` see it from `ArticlesDatabaseTests` so a parity
	/// test can run this exact SQL and compare it against
	/// `ParsedItem.bookKey`, rather than trusting the two stay in sync by
	/// convention alone. `AmbrosiaSQLiteImportTable` is itself a
	/// non-public `enum`, so this does not change the framework's public
	/// API surface described at the top of ArticlesDatabase.swift.
	static let bookKeySQLExpression = """
	-- Required parity gate: BookKeySQLParityTests. Changes to this SQL
	-- implementation require running that test.
	CASE
	  WHEN ao3_series_id IS NOT NULL AND ao3_series_id != '' THEN '\(BookKeyPrefix.ao3Series)' || ao3_series_id
	  WHEN is_anthology = 1 AND series_name IS NOT NULL THEN '\(BookKeyPrefix.calibreSeries)' || series_name
	  WHEN ao3_work_id IS NOT NULL AND ao3_work_id != '' THEN '\(BookKeyPrefix.ao3Work)' || ao3_work_id
	  ELSE id
	END
	"""

	private static func copyItems(feedID: String, database: FMDatabase) throws -> (new: Set<String>, updated: Set<String>) {
		guard let incomingIDsResultSet = database.executeQuery(
			"SELECT \(workIDSQLExpression) AS workID FROM \(attachedSchemaName).items AS t WHERE \(Self.nonAnthologyFilterSQL);",
			withArgumentsIn: []
		) else {
			throw AmbrosiaSQLiteImportError.importFailed("incoming id read: \(database.lastErrorMessage() ?? "unknown error")")
		}
		var incomingWorkIDs = Set<String>()
		while incomingIDsResultSet.next() {
			if let id = incomingIDsResultSet.swiftString(forColumn: "workID") {
				incomingWorkIDs.insert(id)
			}
		}
		incomingIDsResultSet.close()

		var existingIDsBeforeImport = Set<String>()
		if let idFilter = SQLiteIDList.clause(column: "workID", strings: incomingWorkIDs) {
			let sql = "SELECT workID FROM works WHERE \(idFilter.sql);"
			guard let existingIDsResultSet = database.executeQuery(sql, withArgumentsIn: [idFilter.parameter]) else {
				throw AmbrosiaSQLiteImportError.importFailed("existing id read: \(database.lastErrorMessage() ?? "unknown error")")
			}
			while existingIDsResultSet.next() {
				if let id = existingIDsResultSet.swiftString(forColumn: "workID") {
					existingIDsBeforeImport.insert(id)
				}
			}
			existingIDsResultSet.close()
		}

		let now = Date().timeIntervalSince1970

		// Upsert works: on conflict, coalesce non-null metadata while preserving
		// existing contentHTML, live AO3 stats (kudosCount if already fetched),
		// preface fetch date, pending/regression flags, firstAddedAt, and searchRowID.
		let upsertWorksSQL = """
		INSERT INTO works (
		  workID, uniqueID, title, url, externalURL, summary,
		  authors,
		  wordCount, chapterCurrent, chapterTotal, isComplete,
		  fandoms, relationships, characters, ratings, warnings, categories, additionalTags, series,
		  kudosCount, isRestricted, language,
		  isAmbrosiaItem, bookKey, firstAddedAt
		)
		SELECT
		  \(workIDSQLExpression), t.id, t.title, t.url, t.url, t.summary,
		  t.authors_json,
		  t.word_count, t.chapter_current, t.chapter_total, t.is_complete,
		  t.fandoms_json, t.relationships_json, t.characters_json, t.ratings_json,
		  t.warnings_json, t.categories_json, t.additional_tags_json, t.series_json,
		  t.kudos, t.is_restricted, t.ao3_language,
		  1, \(bookKeySQLExpression), ?
		FROM \(attachedSchemaName).items AS t
		WHERE \(Self.nonAnthologyFilterSQL)
		ON CONFLICT(workID) DO UPDATE SET
		  title = COALESCE(excluded.title, works.title),
		  url = COALESCE(excluded.url, works.url),
		  externalURL = COALESCE(excluded.externalURL, works.externalURL),
		  summary = COALESCE(excluded.summary, works.summary),
		  authors = COALESCE(excluded.authors, works.authors),
		  wordCount = COALESCE(excluded.wordCount, works.wordCount),
		  chapterCurrent = COALESCE(excluded.chapterCurrent, works.chapterCurrent),
		  chapterTotal = COALESCE(excluded.chapterTotal, works.chapterTotal),
		  isComplete = COALESCE(excluded.isComplete, works.isComplete),
		  fandoms = COALESCE(excluded.fandoms, works.fandoms),
		  relationships = COALESCE(excluded.relationships, works.relationships),
		  characters = COALESCE(excluded.characters, works.characters),
		  ratings = COALESCE(excluded.ratings, works.ratings),
		  warnings = COALESCE(excluded.warnings, works.warnings),
		  categories = COALESCE(excluded.categories, works.categories),
		  additionalTags = COALESCE(excluded.additionalTags, works.additionalTags),
		  series = COALESCE(excluded.series, works.series),
		  kudosCount = COALESCE(works.kudosCount, excluded.kudosCount),
		  isRestricted = COALESCE(excluded.isRestricted, works.isRestricted),
		  language = COALESCE(excluded.language, works.language),
		  bookKey = COALESCE(excluded.bookKey, works.bookKey),
		  isAmbrosiaItem = works.isAmbrosiaItem;
		"""
		guard database.executeUpdate(upsertWorksSQL, withArgumentsIn: [now]) else {
			throw AmbrosiaSQLiteImportError.importFailed("works upsert: \(database.lastErrorMessage() ?? "unknown error")")
		}

		try Self.copyItemPayloads(database: database)

		// Upsert workState: OR booleans; keep local readingProgress if the work has
		// already been opened locally (or already has local progress).
		let upsertWorkStateSQL = """
		INSERT INTO workState (
		  workID, read, starred, loved, readingProgress, updatedAt
		)
		SELECT
		  \(workIDSQLExpression), COALESCE(t.is_finished, 0), COALESCE(t.is_read_later, 0), COALESCE(t.is_liked, 0), t.reading_progress, ?
		FROM \(attachedSchemaName).items AS t
		WHERE \(Self.nonAnthologyFilterSQL)
		ON CONFLICT(workID) DO UPDATE SET
		  read = (workState.read OR excluded.read),
		  starred = (workState.starred OR excluded.starred),
		  loved = (workState.loved OR excluded.loved),
		  readingProgress = CASE
		    WHEN (workState.lastOpenedAt IS NOT NULL AND workState.readingProgress IS NOT NULL)
		      OR (workState.readingProgress IS NOT NULL AND (excluded.readingProgress IS NULL OR excluded.readingProgress <= 0))
		      THEN workState.readingProgress
		    ELSE COALESCE(excluded.readingProgress, workState.readingProgress)
		  END,
		  updatedAt = MAX(workState.updatedAt, excluded.updatedAt);
		"""
		guard database.executeUpdate(upsertWorkStateSQL, withArgumentsIn: [now]) else {
			throw AmbrosiaSQLiteImportError.importFailed("workState upsert: \(database.lastErrorMessage() ?? "unknown error")")
		}

		let insertMembershipsSQL = """
		INSERT OR IGNORE INTO shelfMemberships (
		  feedID, workID, dateAdded, sourceUniqueID, isAmbrosiaSource
		)
		SELECT
		  ?, \(workIDSQLExpression), ?, t.id, 1
		FROM \(attachedSchemaName).items AS t
		WHERE \(Self.nonAnthologyFilterSQL);
		"""
		guard database.executeUpdate(insertMembershipsSQL, withArgumentsIn: [feedID, now]) else {
			throw AmbrosiaSQLiteImportError.importFailed("shelfMemberships insert: \(database.lastErrorMessage() ?? "unknown error")")
		}

		ArticleTagIndexer.backfillArticles(articleIDs: incomingWorkIDs, in: database)
		TagIgnoreEvaluator.evaluateHiddenArticles(forArticleIDs: incomingWorkIDs, in: database)

		return (incomingWorkIDs.subtracting(existingIDsBeforeImport), incomingWorkIDs.intersection(existingIDsBeforeImport))
	}

	private static let nonAnthologyFilterSQL = "COALESCE(t.is_anthology, 0) != 1 AND (t.ao3_series_id IS NULL OR t.ao3_series_id = '')"

	/// Reads `content_html`, `date_published`, `date_modified`, and `collections_json`
	/// off non-anthology rows in the attached transfer file in a single cursor pass,
	/// applying compression, ISO 8601 date parsing, and collection normalization.
	private static func copyItemPayloads(database: FMDatabase) throws {
		let query = """
		SELECT \(workIDSQLExpression) AS workID, t.content_html, t.date_published, t.date_modified, t.collections_json
		FROM \(attachedSchemaName).items AS t
		WHERE \(nonAnthologyFilterSQL);
		"""
		guard let resultSet = database.executeQuery(query, withArgumentsIn: []) else {
			throw AmbrosiaSQLiteImportError.importFailed("item payloads read: \(database.lastErrorMessage() ?? "unknown error")")
		}

		let encoder = JSONEncoder()
		let decoder = JSONDecoder()
		while resultSet.next() {
			guard let workID = resultSet.swiftString(forColumn: "workID") else {
				continue
			}
			let rawContentHTML = resultSet.swiftString(forColumn: "content_html")
			let compressed = ContentHTMLCompression.compress(rawContentHTML)
			let datePublished = resultSet.swiftString(forColumn: "date_published").flatMap { DateParser.date(from: $0) }
			let dateModified = resultSet.swiftString(forColumn: "date_modified").flatMap { DateParser.date(from: $0) }
			var normalizedJSON: String?
			if let rawJSON = resultSet.swiftString(forColumn: "collections_json"), !rawJSON.isEmpty, let data = rawJSON.data(using: .utf8) {
				if let entries = try? decoder.decode([ArticleCollectionEntry].self, from: data),
				   let encoded = try? encoder.encode(entries) {
					normalizedJSON = String(data: encoded, encoding: .utf8)
				} else if let names = try? decoder.decode([String].self, from: data),
						  let encoded = try? encoder.encode(names.map { ArticleCollectionEntry(name: $0, slug: nil) }) {
					normalizedJSON = String(data: encoded, encoding: .utf8)
				}
			}
			if datePublished != nil || dateModified != nil || normalizedJSON != nil {
				guard database.executeUpdate(
					"UPDATE works SET datePublished = COALESCE(?, datePublished), dateModified = COALESCE(?, dateModified), collections = COALESCE(?, collections) WHERE workID = ?;",
					withArgumentsIn: [datePublished as Any, dateModified as Any, normalizedJSON as Any, workID]
				) else {
					resultSet.close()
					throw AmbrosiaSQLiteImportError.importFailed("item payloads update: \(database.lastErrorMessage() ?? "unknown error")")
				}
			}
			if let compressed {
				let incomingHash = ArticlesDatabase.sha256Hex(Data((rawContentHTML ?? "").utf8))
				let observedDate = dateModified ?? datePublished ?? Date()

				var hasExistingContent = false
				var existingActiveHash: String?
				if let existingRS = database.executeQuery(
					"""
					SELECT (wc.contentHTML IS NOT NULL AND wc.contentBytes > 0) AS hasBody, w.activeContentHash
					FROM works w
					LEFT JOIN workContent wc ON wc.workID = w.workID
					WHERE w.workID = ?;
					""",
					withArgumentsIn: [workID]
				) {
					if existingRS.next() {
						hasExistingContent = existingRS.bool(forColumn: "hasBody")
						existingActiveHash = existingRS.string(forColumn: "activeContentHash")
					}
					existingRS.close()
				}

				if !hasExistingContent {
					// If backfilling contentHTML onto an existing title-only stub, invalidate its stale
					// FTS5 row so indexUnindexedArticles() re-indexes the newly stored body.
					let deleteStaleSearchSQL = """
					DELETE FROM search
					WHERE rowid IN (
						SELECT searchRowID FROM works
						WHERE workID = ? AND searchRowID IS NOT NULL
						  AND NOT EXISTS (SELECT 1 FROM workContent wc WHERE wc.workID = works.workID AND wc.contentBytes > 0)
					);
					"""
					if ArticlesTable.searchTableExists(in: database) {
						guard database.executeUpdate(deleteStaleSearchSQL, withArgumentsIn: [workID]) else {
							resultSet.close()
							throw AmbrosiaSQLiteImportError.importFailed("item search delete before backfill: \(database.lastErrorMessage() ?? "unknown error")")
						}
					}
					let clearSearchRowSQL = """
					UPDATE works SET searchRowID = NULL
					WHERE workID = ? AND searchRowID IS NOT NULL
					  AND NOT EXISTS (SELECT 1 FROM workContent wc WHERE wc.workID = works.workID AND wc.contentBytes > 0);
					"""
					guard database.executeUpdate(clearSearchRowSQL, withArgumentsIn: [workID]) else {
						resultSet.close()
						throw AmbrosiaSQLiteImportError.importFailed("item searchRowID clear before backfill: \(database.lastErrorMessage() ?? "unknown error")")
					}
					let upsertContentSQL = """
					INSERT INTO workContent (workID, contentBytes, pendingUpdateBytes, contentHTML, pendingUpdateContentHTML)
					VALUES (?, length(?), 0, ?, NULL)
					ON CONFLICT(workID) DO UPDATE SET
						contentHTML = COALESCE(workContent.contentHTML, excluded.contentHTML),
						contentBytes = CASE WHEN workContent.contentHTML IS NOT NULL THEN workContent.contentBytes ELSE length(excluded.contentHTML) END;
					"""
					guard database.executeUpdate(upsertContentSQL, withArgumentsIn: [workID, compressed, compressed]) else {
						resultSet.close()
						throw AmbrosiaSQLiteImportError.importFailed("item contentHTML upsert: \(database.lastErrorMessage() ?? "unknown error")")
					}
					let markAmbrosiaSourceSQL = """
					UPDATE works
					SET activeContentSource = COALESCE(activeContentSource, 'ambrosia'),
					    activeContentHash = COALESCE(activeContentHash, ?),
					    contentFetchedAt = COALESCE(contentFetchedAt, ?),
					    contentChangedAt = COALESCE(contentChangedAt, ?)
					WHERE workID = ?;
					"""
					guard database.executeUpdate(markAmbrosiaSourceSQL, withArgumentsIn: [incomingHash, observedDate, observedDate, workID]) else {
						resultSet.close()
						throw AmbrosiaSQLiteImportError.importFailed("item ambrosia freshness update: \(database.lastErrorMessage() ?? "unknown error")")
					}
				} else if existingActiveHash != incomingHash {
					// Preserve the incoming Ambrosia copy in workRevisions as a protected baseline
					// without overwriting an already-active AO3 or Ambrosia copy.
					let archiveAmbrosiaSQL = """
					INSERT OR IGNORE INTO workRevisions (
						revisionID, workID, source, status, contentHash,
						firstSeenAt, lastSeenAt, wordCount, chapterCount,
						isProtected, changeSummary, chapterHashesJSON, contentBytes, contentHTML
					) VALUES (?, ?, 'ambrosia', 'archived', ?, ?, ?, NULL, NULL, 1, 'Ambrosia library copy', NULL, length(?), ?);
					"""
					guard database.executeUpdate(archiveAmbrosiaSQL, withArgumentsIn: [UUID().uuidString, workID, incomingHash, observedDate, observedDate, compressed, compressed]) else {
						resultSet.close()
						throw AmbrosiaSQLiteImportError.importFailed("item ambrosia revision archive: \(database.lastErrorMessage() ?? "unknown error")")
					}
				}
			}
		}
		resultSet.close()
	}
}
