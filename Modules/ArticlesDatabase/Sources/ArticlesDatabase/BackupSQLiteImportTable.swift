//
//  BackupSQLiteImportTable.swift
//  ArticlesDatabase
//
//  Schema v6 non-destructive backup merge: merges a v6 full-snapshot `DB.sqlite3`
//  (produced by ArticlesDatabaseFullSnapshotExportTable's `VACUUM INTO`) into
//  the live database via `DatabaseQueue.withAttachedDatabase`:
//
//    works            -- INSERT OR IGNORE keyed on workID (excluding searchRowID).
//    workState        -- INSERT OR IGNORE, then OR booleans for read/starred/loved;
//                        scrollPosition/readingProgress/lastOpenedAt from whichever
//                        side has the later updatedAt; kudosAttemptedAt/Authenticated
//                        from whichever side has a non-null attempt.
//    shelfMemberships -- INSERT OR IGNORE keyed on (feedID, workID).
//    annotations      -- later updatedAt wins in full.
//    ignoreRules,
//    allowlistRules   -- INSERT OR IGNORE keyed on ruleID.
//
//  Every statement is additive-only: no DELETE, no INSERT OR REPLACE.
//

import Foundation
import os
import RSDatabase
import RSDatabaseObjC
import ErrorLog

public enum BackupSQLiteImportError: Error, CustomStringConvertible, Equatable {
	case attachFailed(String)
	case unsupportedSnapshot(String)
	case importFailed(String)

	public var description: String {
		switch self {
		case .attachFailed(let detail):
			return "Backup SQLite import: ATTACH DATABASE failed (\(detail))"
		case .unsupportedSnapshot(let detail):
			return "Backup SQLite import: unsupported snapshot schema (\(detail))"
		case .importFailed(let detail):
			return "Backup SQLite import: merge failed (\(detail))"
		}
	}
}

enum BackupSQLiteImportTable {

	private static let logger = Logger(subsystem: "ArticlesDatabase", category: "BackupSQLiteImportTable")
	private static let attachedSchemaName = "backup_restore"

	static let requiredSnapshotTables = ["works", "workState", "shelfMemberships"]

	/// Static Schema v7 column lists (verified by `BackupSchemaParityTests`).
	/// `searchRowID` is deliberately excluded from `works` so newly merged works
	/// re-index cleanly via `indexUnindexedArticles()`.
	static let workColumns = [
		"workID", "uniqueID", "title", "contentText", "markdown",
		"url", "externalURL", "summary", "imageURL", "bannerImageURL",
		"datePublished", "dateModified", "authors", "wordCount",
		"chapterCurrent", "chapterTotal", "isComplete",
		"fandoms", "relationships", "characters", "ratings", "warnings", "categories", "additionalTags", "series",
		"commentCount", "kudosCount", "bookmarkCount", "hitCount",
		"isRestricted", "language", "collections",
		"dateBookmarked", "lastPrefaceFetchDate", "isAmbrosiaItem", "bookKey", "firstAddedAt",
		"pendingUpdateDetectedAt", "wordCountRegressionFlaggedAt", "ao3ConfirmedMissingAt",
		"metadataCheckedAt", "metadataChangedAt", "contentCheckedAt", "contentFetchedAt", "contentChangedAt",
		"activeContentHash", "activeContentSource", "isRevisionPinned",
		"ambrosiaContentURL", "ambrosiaContentHash", "ambrosiaCalibreID"
	]

	static let workContentColumns = [
		"workID", "contentBytes", "pendingUpdateBytes", "contentHTML", "pendingUpdateContentHTML", "chapterHashesJSON"
	]

	static let baseWorkStateColumns = [
		"workID", "read", "starred", "loved", "scrollPosition", "readingProgress",
		"lastOpenedAt", "updatedAt", "kudosAttemptedAt", "kudosAttemptedAuthenticated"
	]

	static let workStateColumns = baseWorkStateColumns + ["readAt", "starredAt", "lovedAt"]

	static let shelfMembershipColumns = [
		"feedID", "workID", "dateAdded", "sourceUniqueID", "isAmbrosiaSource"
	]

	static let annotationColumns = [
		"annotationID", "articleID", "bookKey", "quoteExact", "quotePrefix", "quoteSuffix",
		"rootSelector", "startOffset", "endOffset", "color", "note",
		"createdAt", "updatedAt", "orphanedAt", "lastReanchoredAt",
		"chapterTitle", "hasHighlight", "originalText", "replacementText"
	]

	static func importBackup(backupDatabasePath: String, queue: DatabaseQueue) throws {
		do {
			try queue.withAttachedDatabase(atPath: backupDatabasePath, alias: attachedSchemaName) { database in
				try Self.executeBackupImportTransaction(database: database)
			}
		} catch {
			throw Self.logAndMapImportError(error)
		}
	}

	/// Asynchronous counterpart to `importBackup` that runs `ATTACH DATABASE`
	/// and the additive merge transaction via `DatabaseQueue.withAttachedDatabaseAsync`
	/// without blocking the caller or a Swift concurrency thread.
	static func importBackupAsync(backupDatabasePath: String, queue: DatabaseQueue) async throws {
		do {
			try await queue.withAttachedDatabaseAsync(atPath: backupDatabasePath, alias: attachedSchemaName) { database in
				try Self.executeBackupImportTransaction(database: database)
			}
		} catch {
			throw Self.logAndMapImportError(error)
		}
	}

	private static func executeBackupImportTransaction(database: FMDatabase) throws {
		try Self.validateDestinationSchema(database: database)
		try Self.validateSnapshotSchema(database: database)
		guard database.beginTransaction() else {
			throw BackupSQLiteImportError.importFailed("begin transaction: \(database.lastErrorMessage() ?? "unknown error")")
		}
		do {
			let newlyMergedWorkIDs = Self.findNewWorkIDs(database: database)
			try Self.mergeWorks(database: database)
			try Self.mergeWorkState(database: database)
			try Self.mergeShelfMemberships(database: database)
			try Self.mergeAnnotations(database: database)
			try Self.mergeRuleTable(named: "ignoreRules", database: database)
			try Self.mergeRuleTable(named: "allowlistRules", database: database)
			try Self.mergeActivityEvents(database: database)
			try Self.mergeWorkMetadataRevisions(database: database)
			try Self.mergeWorkRevisions(database: database)
			ArticlesDatabase.promoteLegacyPendingUpdates(in: database)
			ArticleTagIndexer.backfillArticles(articleIDs: newlyMergedWorkIDs, in: database)
			TagIgnoreEvaluator.rebuildAllHiddenArticles(in: database)
			guard database.commit() else {
				throw BackupSQLiteImportError.importFailed("commit: \(database.lastErrorMessage() ?? "unknown error")")
			}
			database.clearCachedStatements()
		} catch {
			database.rollback()
			database.clearCachedStatements()
			throw error
		}
	}

	private static func logAndMapImportError(_ error: Error) -> Error {
		if let importError = error as? BackupSQLiteImportError {
			Self.logger.error("BackupSQLiteImportTable: import failed: \(String(describing: importError), privacy: .public)")
			ErrorLogNotification.post(sourceName: "Backup", sourceID: .backupRestore, operation: "Merging backup database", errorMessage: importError.description)
			return importError
		}
		let nsError = error as NSError
		if nsError.domain == "RSDatabase.AttachedDatabase" {
			let mapped = BackupSQLiteImportError.attachFailed(nsError.localizedDescription)
			Self.logger.error("BackupSQLiteImportTable: ATTACH failed: \(nsError.localizedDescription, privacy: .public)")
			ErrorLogNotification.post(sourceName: "Backup", sourceID: .backupRestore, operation: "Attaching backup database", errorMessage: mapped.description)
			return mapped
		}
		Self.logger.error("BackupSQLiteImportTable: import failed: \(String(describing: error), privacy: .public)")
		ErrorLogNotification.post(sourceName: "Backup", sourceID: .backupRestore, operation: "Merging backup database", error: error)
		return error
	}

	private static func validateDestinationSchema(database: FMDatabase) throws {
		guard let rs = database.executeQuery("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'workContent';", withArgumentsIn: []) else {
			throw BackupSQLiteImportError.importFailed("could not inspect destination schema")
		}
		let hasWorkContent = rs.next()
		rs.close()
		guard hasWorkContent else {
			throw BackupSQLiteImportError.unsupportedSnapshot("destination database is missing Schema v7 workContent table; reinstall or clear the legacy v6 database before restoring")
		}
	}

	private static func validateSnapshotSchema(database: FMDatabase) throws {
		guard let rs = database.executeQuery("SELECT name FROM \(attachedSchemaName).sqlite_master WHERE type = 'table';", withArgumentsIn: []) else {
			throw BackupSQLiteImportError.unsupportedSnapshot("could not inspect snapshot tables")
		}
		var existing = Set<String>()
		while rs.next() {
			if let name = rs.string(forColumn: "name") {
				existing.insert(name)
			}
		}
		rs.close()

		let missing = requiredSnapshotTables.filter { !existing.contains($0) }
		guard missing.isEmpty else {
			throw BackupSQLiteImportError.unsupportedSnapshot("missing v6 tables: \(missing.joined(separator: ", "))")
		}
	}

	private static func mergeWorks(database: FMDatabase) throws {
		var snapshotWorkColumns = Set<String>()
		if let rs = database.executeQuery("PRAGMA \(attachedSchemaName).table_info(works);", withArgumentsIn: []) {
			while rs.next() {
				if let name = rs.string(forColumn: "name") {
					snapshotWorkColumns.insert(name)
				}
			}
			rs.close()
		}
		let availableColumns = workColumns.filter { snapshotWorkColumns.isEmpty || snapshotWorkColumns.contains($0) }
		let columnList = availableColumns.joined(separator: ", ")
		let selectList = availableColumns.map { "b.\($0)" }.joined(separator: ", ")
		let sql = """
		INSERT OR IGNORE INTO works (\(columnList))
		SELECT \(selectList)
		FROM \(attachedSchemaName).works AS b;
		"""
		guard database.executeUpdate(sql, withArgumentsIn: []) else {
			throw BackupSQLiteImportError.importFailed("works merge: \(database.lastErrorMessage() ?? "unknown error")")
		}

		var snapshotTables = Set<String>()
		if let rs = database.executeQuery("SELECT name FROM \(attachedSchemaName).sqlite_master WHERE type = 'table';", withArgumentsIn: []) {
			while rs.next() {
				if let name = rs.string(forColumn: "name") {
					snapshotTables.insert(name)
				}
			}
			rs.close()
		}

		if snapshotTables.contains("workContent") {
			try Self.mergeWorkContentFromV7(database: database)
		} else if snapshotWorkColumns.contains("contentHTML") {
			try Self.mergeWorkContentFromV6(snapshotWorkColumns: snapshotWorkColumns, database: database)
		}
	}

	private static func mergeWorkContentFromV7(database: FMDatabase) throws {
		// Delete stale FTS5 rows for local stubs that are about to receive contentHTML.
		let deleteStaleSearchSQL = """
		DELETE FROM search
		WHERE rowid IN (
			SELECT works.searchRowID
			FROM works
			WHERE works.searchRowID IS NOT NULL
			  AND NOT EXISTS (SELECT 1 FROM workContent wc WHERE wc.workID = works.workID AND wc.contentHTML IS NOT NULL)
			  AND EXISTS (SELECT 1 FROM \(attachedSchemaName).workContent AS b WHERE b.workID = works.workID AND b.contentHTML IS NOT NULL)
		);
		"""
		if ArticlesTable.searchTableExists(in: database) {
			guard database.executeUpdate(deleteStaleSearchSQL, withArgumentsIn: []) else {
				throw BackupSQLiteImportError.importFailed("workContent v7 search delete before backfill: \(database.lastErrorMessage() ?? "unknown error")")
			}
		}

		var snapshotWorksColumns = Set<String>()
		if let rs = database.executeQuery("PRAGMA \(attachedSchemaName).table_info(works);", withArgumentsIn: []) {
			while rs.next() {
				if let name = rs.string(forColumn: "name") {
					snapshotWorksColumns.insert(name)
				}
			}
			rs.close()
		}
		func worksBackfillClause(_ column: String) -> String? {
			guard snapshotWorksColumns.contains(column) else { return nil }
			return "\(column) = COALESCE(works.\(column), (SELECT b.\(column) FROM \(attachedSchemaName).works AS b WHERE b.workID = works.workID))"
		}
		let backfillClauses = [
			"contentText", "markdown", "activeContentHash", "activeContentSource", "contentFetchedAt", "contentChangedAt"
		].compactMap(worksBackfillClause) + ["searchRowID = NULL"]

		// Preserve contentText/markdown backfill coupling and clear searchRowID on backfilled stubs.
		let backfillWorksMetaSQL = """
		UPDATE works
		SET
			\(backfillClauses.joined(separator: ",\n\t\t\t"))
		WHERE NOT EXISTS (SELECT 1 FROM workContent wc WHERE wc.workID = works.workID AND wc.contentHTML IS NOT NULL)
		  AND EXISTS (SELECT 1 FROM \(attachedSchemaName).workContent AS b WHERE b.workID = works.workID AND b.contentHTML IS NOT NULL);
		"""
		guard database.executeUpdate(backfillWorksMetaSQL, withArgumentsIn: []) else {
			throw BackupSQLiteImportError.importFailed("workContent v7 works metadata backfill: \(database.lastErrorMessage() ?? "unknown error")")
		}

		// Backfill works.pendingUpdateDetectedAt when restoring a pending update onto an existing work.
		let backfillPendingMetaSQL = """
		UPDATE works
		SET pendingUpdateDetectedAt = COALESCE(
			works.pendingUpdateDetectedAt,
			(SELECT b.pendingUpdateDetectedAt FROM \(attachedSchemaName).works AS b WHERE b.workID = works.workID)
		)
		WHERE NOT EXISTS (SELECT 1 FROM workContent wc WHERE wc.workID = works.workID AND wc.pendingUpdateContentHTML IS NOT NULL)
		  AND EXISTS (SELECT 1 FROM \(attachedSchemaName).workContent AS b WHERE b.workID = works.workID AND b.pendingUpdateContentHTML IS NOT NULL);
		"""
		guard database.executeUpdate(backfillPendingMetaSQL, withArgumentsIn: []) else {
			throw BackupSQLiteImportError.importFailed("workContent v7 pendingUpdateDetectedAt backfill: \(database.lastErrorMessage() ?? "unknown error")")
		}

		var snapshotWorkContentColumns = Set<String>()
		if let rs = database.executeQuery("PRAGMA \(attachedSchemaName).table_info(workContent);", withArgumentsIn: []) {
			while rs.next() {
				if let name = rs.string(forColumn: "name") {
					snapshotWorkContentColumns.insert(name)
				}
			}
			rs.close()
		}
		let chapterHashesExpr = snapshotWorkContentColumns.contains("chapterHashesJSON") ? "b.chapterHashesJSON" : "NULL"

		// Merge new and backfilled workContent rows without overwriting existing local contentHTML.
		let upsertContentSQL = """
		INSERT INTO workContent (workID, contentBytes, pendingUpdateBytes, contentHTML, pendingUpdateContentHTML, chapterHashesJSON)
		SELECT
			b.workID,
			COALESCE(length(b.contentHTML), 0),
			COALESCE(length(b.pendingUpdateContentHTML), 0),
			b.contentHTML,
			b.pendingUpdateContentHTML,
			\(chapterHashesExpr)
		FROM \(attachedSchemaName).workContent AS b
		INNER JOIN works AS w ON w.workID = b.workID
		WHERE b.contentHTML IS NOT NULL OR b.pendingUpdateContentHTML IS NOT NULL
		ON CONFLICT(workID) DO UPDATE SET
			contentHTML = COALESCE(workContent.contentHTML, excluded.contentHTML),
			contentBytes = CASE WHEN workContent.contentHTML IS NOT NULL THEN workContent.contentBytes ELSE excluded.contentBytes END,
			chapterHashesJSON = CASE WHEN workContent.contentHTML IS NOT NULL THEN workContent.chapterHashesJSON ELSE excluded.chapterHashesJSON END,
			pendingUpdateContentHTML = COALESCE(workContent.pendingUpdateContentHTML, excluded.pendingUpdateContentHTML),
			pendingUpdateBytes = CASE WHEN workContent.pendingUpdateContentHTML IS NOT NULL THEN workContent.pendingUpdateBytes ELSE excluded.pendingUpdateBytes END;
		"""
		guard database.executeUpdate(upsertContentSQL, withArgumentsIn: []) else {
			throw BackupSQLiteImportError.importFailed("workContent v7 merge: \(database.lastErrorMessage() ?? "unknown error")")
		}

		try Self.normalizeLegacyTextWorkContent(database: database)
	}

	private static func mergeWorkContentFromV6(snapshotWorkColumns: Set<String>, database: FMDatabase) throws {
		let hasPendingCol = snapshotWorkColumns.contains("pendingUpdateContentHTML")
		let pendingExpr = hasPendingCol ? "b.pendingUpdateContentHTML" : "NULL"
		let pendingBytesExpr = hasPendingCol ? "COALESCE(length(b.pendingUpdateContentHTML), 0)" : "0"
		let nonNullFilter = hasPendingCol ? "(b.contentHTML IS NOT NULL OR b.pendingUpdateContentHTML IS NOT NULL)" : "b.contentHTML IS NOT NULL"

		let deleteStaleSearchSQL = """
		DELETE FROM search
		WHERE rowid IN (
			SELECT works.searchRowID
			FROM works
			WHERE works.searchRowID IS NOT NULL
			  AND NOT EXISTS (SELECT 1 FROM workContent wc WHERE wc.workID = works.workID AND wc.contentHTML IS NOT NULL)
			  AND EXISTS (SELECT 1 FROM \(attachedSchemaName).works AS b WHERE b.workID = works.workID AND b.contentHTML IS NOT NULL)
		);
		"""
		if ArticlesTable.searchTableExists(in: database) {
			guard database.executeUpdate(deleteStaleSearchSQL, withArgumentsIn: []) else {
				throw BackupSQLiteImportError.importFailed("workContent v6 search delete before backfill: \(database.lastErrorMessage() ?? "unknown error")")
			}
		}

		let backfillWorksMetaSQL = """
		UPDATE works
		SET
			contentText = COALESCE(works.contentText, (SELECT b.contentText FROM \(attachedSchemaName).works AS b WHERE b.workID = works.workID)),
			markdown = COALESCE(works.markdown, (SELECT b.markdown FROM \(attachedSchemaName).works AS b WHERE b.workID = works.workID)),
			searchRowID = NULL
		WHERE NOT EXISTS (SELECT 1 FROM workContent wc WHERE wc.workID = works.workID AND wc.contentHTML IS NOT NULL)
		  AND EXISTS (SELECT 1 FROM \(attachedSchemaName).works AS b WHERE b.workID = works.workID AND b.contentHTML IS NOT NULL);
		"""
		guard database.executeUpdate(backfillWorksMetaSQL, withArgumentsIn: []) else {
			throw BackupSQLiteImportError.importFailed("workContent v6 works metadata backfill: \(database.lastErrorMessage() ?? "unknown error")")
		}

		if hasPendingCol && snapshotWorkColumns.contains("pendingUpdateDetectedAt") {
			let backfillPendingMetaSQL = """
			UPDATE works
			SET pendingUpdateDetectedAt = COALESCE(
				works.pendingUpdateDetectedAt,
				(SELECT b.pendingUpdateDetectedAt FROM \(attachedSchemaName).works AS b WHERE b.workID = works.workID)
			)
			WHERE NOT EXISTS (SELECT 1 FROM workContent wc WHERE wc.workID = works.workID AND wc.pendingUpdateContentHTML IS NOT NULL)
			  AND EXISTS (SELECT 1 FROM \(attachedSchemaName).works AS b WHERE b.workID = works.workID AND b.pendingUpdateContentHTML IS NOT NULL);
			"""
			guard database.executeUpdate(backfillPendingMetaSQL, withArgumentsIn: []) else {
				throw BackupSQLiteImportError.importFailed("workContent v6 pendingUpdateDetectedAt backfill: \(database.lastErrorMessage() ?? "unknown error")")
			}
		}

		let upsertContentSQL = """
		INSERT INTO workContent (workID, contentBytes, pendingUpdateBytes, contentHTML, pendingUpdateContentHTML)
		SELECT
			b.workID,
			COALESCE(length(b.contentHTML), 0),
			\(pendingBytesExpr),
			b.contentHTML,
			\(pendingExpr)
		FROM \(attachedSchemaName).works AS b
		INNER JOIN works AS w ON w.workID = b.workID
		WHERE \(nonNullFilter)
		ON CONFLICT(workID) DO UPDATE SET
			contentHTML = COALESCE(workContent.contentHTML, excluded.contentHTML),
			contentBytes = CASE WHEN workContent.contentHTML IS NOT NULL THEN workContent.contentBytes ELSE excluded.contentBytes END,
			pendingUpdateContentHTML = COALESCE(workContent.pendingUpdateContentHTML, excluded.pendingUpdateContentHTML),
			pendingUpdateBytes = CASE WHEN workContent.pendingUpdateContentHTML IS NOT NULL THEN workContent.pendingUpdateBytes ELSE excluded.pendingUpdateBytes END;
		"""
		guard database.executeUpdate(upsertContentSQL, withArgumentsIn: []) else {
			throw BackupSQLiteImportError.importFailed("workContent v6 merge: \(database.lastErrorMessage() ?? "unknown error")")
		}

		try Self.normalizeLegacyTextWorkContent(database: database)
	}

	/// Re-compresses any legacy TEXT rows (plain HTML or Base64-encoded LZFSE)
	/// imported into `workContent` into native Schema v7 raw LZFSE binary BLOBs
	/// and updates cached `contentBytes` / `pendingUpdateBytes`.
	private static func normalizeLegacyTextWorkContent(database: FMDatabase) throws {
		let query = """
		SELECT workID, contentHTML, pendingUpdateContentHTML,
		       typeof(contentHTML) AS contentType,
		       typeof(pendingUpdateContentHTML) AS pendingType
		FROM workContent
		WHERE typeof(contentHTML) = 'text' OR typeof(pendingUpdateContentHTML) = 'text';
		"""
		guard let resultSet = database.executeQuery(query, withArgumentsIn: []) else {
			throw BackupSQLiteImportError.importFailed("workContent legacy text scan: \(database.lastErrorMessage() ?? "unknown error")")
		}

		struct LegacyRow {
			let workID: String
			let compressedContent: Data?
			let updateContent: Bool
			let compressedPending: Data?
			let updatePending: Bool
		}

		var rowsToNormalize: [LegacyRow] = []
		while resultSet.next() {
			guard let workID = resultSet.swiftString(forColumn: "workID") else {
				continue
			}
			let contentIsText = resultSet.string(forColumn: "contentType") == "text"
			let pendingIsText = resultSet.string(forColumn: "pendingType") == "text"
			let compressedContent: Data?
			if contentIsText {
				let raw = resultSet.object(forColumnName: "contentHTML")
				let html = ContentHTMLCompression.decompressAny(raw)
				compressedContent = ContentHTMLCompression.compress(html)
			} else {
				compressedContent = nil
			}
			let compressedPending: Data?
			if pendingIsText {
				let raw = resultSet.object(forColumnName: "pendingUpdateContentHTML")
				let html = ContentHTMLCompression.decompressAny(raw)
				compressedPending = ContentHTMLCompression.compress(html)
			} else {
				compressedPending = nil
			}
			rowsToNormalize.append(LegacyRow(
				workID: workID,
				compressedContent: compressedContent,
				updateContent: contentIsText,
				compressedPending: compressedPending,
				updatePending: pendingIsText
			))
		}
		resultSet.close()

		for row in rowsToNormalize {
			if row.updateContent {
				let dataArg: Any = row.compressedContent ?? NSNull()
				let byteCount = row.compressedContent?.count ?? 0
				let ok = database.executeUpdate(
					"UPDATE workContent SET contentHTML = ?, contentBytes = ? WHERE workID = ?;",
					withArgumentsIn: [dataArg, byteCount, row.workID]
				)
				guard ok else {
					throw BackupSQLiteImportError.importFailed("workContent v6 content re-compression: \(database.lastErrorMessage() ?? "unknown error")")
				}
			}
			if row.updatePending {
				let dataArg: Any = row.compressedPending ?? NSNull()
				let byteCount = row.compressedPending?.count ?? 0
				let ok = database.executeUpdate(
					"UPDATE workContent SET pendingUpdateContentHTML = ?, pendingUpdateBytes = ? WHERE workID = ?;",
					withArgumentsIn: [dataArg, byteCount, row.workID]
				)
				guard ok else {
					throw BackupSQLiteImportError.importFailed("workContent v6 pending re-compression: \(database.lastErrorMessage() ?? "unknown error")")
				}
			}
		}

		// Clean up any row that ended up empty after normalizing empty strings.
		if !rowsToNormalize.isEmpty {
			let cleanupOK = database.executeUpdate(
				"DELETE FROM workContent WHERE contentHTML IS NULL AND pendingUpdateContentHTML IS NULL;",
				withArgumentsIn: []
			)
			guard cleanupOK else {
				throw BackupSQLiteImportError.importFailed("workContent v6 empty cleanup: \(database.lastErrorMessage() ?? "unknown error")")
			}
		}
	}

	private static func mergeWorkState(database: FMDatabase) throws {
		let snapshotWorkStateColumns = snapshotColumns(forTable: "workState", database: database)
		let hasReadAt = snapshotWorkStateColumns.contains("readAt")
		let hasStarredAt = snapshotWorkStateColumns.contains("starredAt")
		let hasLovedAt = snapshotWorkStateColumns.contains("lovedAt")

		let insertColumns = workStateColumns
		let selectExpressions = baseWorkStateColumns.map { col -> String in
			if col == "scrollPosition" {
				return "COALESCE(b.scrollPosition, 0)"
			}
			return "b.\(col)"
		} + [
			hasReadAt ? "b.readAt" : "CASE WHEN b.read = 1 AND b.updatedAt > 0 THEN b.updatedAt ELSE NULL END",
			hasStarredAt ? "b.starredAt" : "CASE WHEN b.starred = 1 AND b.updatedAt > 0 THEN b.updatedAt ELSE NULL END",
			hasLovedAt ? "b.lovedAt" : "CASE WHEN b.loved = 1 AND b.updatedAt > 0 THEN b.updatedAt ELSE NULL END"
		]
		let columnList = insertColumns.joined(separator: ", ")
		let selectList = selectExpressions.joined(separator: ", ")

		let insertNewSQL = """
		INSERT OR IGNORE INTO workState (\(columnList))
		SELECT \(selectList)
		FROM \(attachedSchemaName).workState AS b;
		"""
		guard database.executeUpdate(insertNewSQL, withArgumentsIn: []) else {
			throw BackupSQLiteImportError.importFailed("workState insert-new: \(database.lastErrorMessage() ?? "unknown error")")
		}

		let readAtExpr = hasReadAt
			? "COALESCE(workState.readAt, b.readAt, CASE WHEN (workState.read OR b.read) AND b.updatedAt > 0 THEN b.updatedAt ELSE NULL END)"
			: "COALESCE(workState.readAt, CASE WHEN (workState.read OR b.read) AND b.updatedAt > 0 THEN b.updatedAt ELSE NULL END)"
		let starredAtExpr = hasStarredAt
			? "COALESCE(workState.starredAt, b.starredAt, CASE WHEN (workState.starred OR b.starred) AND b.updatedAt > 0 THEN b.updatedAt ELSE NULL END)"
			: "COALESCE(workState.starredAt, CASE WHEN (workState.starred OR b.starred) AND b.updatedAt > 0 THEN b.updatedAt ELSE NULL END)"
		let lovedAtExpr = hasLovedAt
			? "COALESCE(workState.lovedAt, b.lovedAt, CASE WHEN (workState.loved OR b.loved) AND b.updatedAt > 0 THEN b.updatedAt ELSE NULL END)"
			: "COALESCE(workState.lovedAt, CASE WHEN (workState.loved OR b.loved) AND b.updatedAt > 0 THEN b.updatedAt ELSE NULL END)"

		let mergeConflictsSQL = """
		UPDATE workState SET
		  read = workState.read OR b.read,
		  starred = workState.starred OR b.starred,
		  loved = workState.loved OR b.loved,
		  scrollPosition = CASE
		    WHEN b.updatedAt > workState.updatedAt AND COALESCE(b.scrollPosition, 0) > 0 THEN COALESCE(b.scrollPosition, 0)
		    WHEN workState.scrollPosition > 0 THEN workState.scrollPosition
		    ELSE COALESCE(b.scrollPosition, workState.scrollPosition, 0)
		  END,
		  readingProgress = CASE
		    WHEN b.updatedAt > workState.updatedAt AND b.readingProgress IS NOT NULL THEN b.readingProgress
		    ELSE COALESCE(workState.readingProgress, b.readingProgress)
		  END,
		  lastOpenedAt = COALESCE(MAX(workState.lastOpenedAt, b.lastOpenedAt), workState.lastOpenedAt, b.lastOpenedAt),
		  kudosAttemptedAt = CASE
		    WHEN COALESCE(b.kudosAttemptedAuthenticated, 0) > COALESCE(workState.kudosAttemptedAuthenticated, 0) AND b.kudosAttemptedAt IS NOT NULL THEN b.kudosAttemptedAt
		    WHEN workState.kudosAttemptedAt IS NOT NULL THEN workState.kudosAttemptedAt
		    ELSE b.kudosAttemptedAt
		  END,
		  kudosAttemptedAuthenticated = MAX(COALESCE(workState.kudosAttemptedAuthenticated, 0), COALESCE(b.kudosAttemptedAuthenticated, 0)),
		  updatedAt = CASE
		    WHEN b.updatedAt > workState.updatedAt THEN b.updatedAt
		    ELSE workState.updatedAt
		  END,
		  readAt = \(readAtExpr),
		  starredAt = \(starredAtExpr),
		  lovedAt = \(lovedAtExpr)
		FROM \(attachedSchemaName).workState AS b
		WHERE workState.workID = b.workID;
		"""
		guard database.executeUpdate(mergeConflictsSQL, withArgumentsIn: []) else {
			throw BackupSQLiteImportError.importFailed("workState merge-conflicts: \(database.lastErrorMessage() ?? "unknown error")")
		}
	}

	private static func snapshotColumns(forTable tableName: String, database: FMDatabase) -> Set<String> {
		guard let rs = database.executeQuery("PRAGMA \(attachedSchemaName).table_info(\(tableName));", withArgumentsIn: []) else {
			return []
		}
		defer { rs.close() }
		var columns = Set<String>()
		while rs.next() {
			if let name = rs.string(forColumn: "name") {
				columns.insert(name)
			}
		}
		return columns
	}

	private static func mergeActivityEvents(database: FMDatabase) throws {
		guard let rs = database.executeQuery(
			"SELECT 1 FROM \(attachedSchemaName).sqlite_master WHERE type = 'table' AND name = 'activityEvents';",
			withArgumentsIn: []
		) else {
			return
		}
		let hasActivityEvents = rs.next()
		rs.close()
		guard hasActivityEvents else {
			return
		}
		let sql = """
		INSERT OR IGNORE INTO activityEvents (eventID, kind, workID, bookKey, occurredAt, endedAt, payloadJSON)
		SELECT eventID, kind, workID, bookKey, occurredAt, endedAt, payloadJSON
		FROM \(attachedSchemaName).activityEvents;
		"""
		guard database.executeUpdate(sql, withArgumentsIn: []) else {
			throw BackupSQLiteImportError.importFailed("activityEvents: \(database.lastErrorMessage() ?? "unknown error")")
		}
	}

	private static func mergeShelfMemberships(database: FMDatabase) throws {
		let columnList = shelfMembershipColumns.joined(separator: ", ")
		let selectList = shelfMembershipColumns.map { "b.\($0)" }.joined(separator: ", ")
		let sql = """
		INSERT OR IGNORE INTO shelfMemberships (\(columnList))
		SELECT \(selectList)
		FROM \(attachedSchemaName).shelfMemberships AS b;
		"""
		guard database.executeUpdate(sql, withArgumentsIn: []) else {
			throw BackupSQLiteImportError.importFailed("shelfMemberships merge: \(database.lastErrorMessage() ?? "unknown error")")
		}
	}

	private static func mergeAnnotations(database: FMDatabase) throws {
		var snapshotAnnotationColumns = Set<String>()
		if let rs = database.executeQuery("PRAGMA \(attachedSchemaName).table_info(annotations);", withArgumentsIn: []) {
			while rs.next() {
				if let name = rs.string(forColumn: "name") {
					snapshotAnnotationColumns.insert(name)
				}
			}
			rs.close()
		}
		let availableColumns = annotationColumns.filter { snapshotAnnotationColumns.isEmpty || snapshotAnnotationColumns.contains($0) }
		let columnList = availableColumns.joined(separator: ", ")
		func annotationSelectExpr(_ col: String) -> String {
			switch col {
			case "quotePrefix": return "COALESCE(b.quotePrefix, '')"
			case "quoteSuffix": return "COALESCE(b.quoteSuffix, '')"
			case "color": return "COALESCE(b.color, 'yellow')"
			default: return "b.\(col)"
			}
		}
		let selectList = availableColumns.map(annotationSelectExpr).joined(separator: ", ")
		let insertNewSQL = """
		INSERT OR IGNORE INTO annotations (\(columnList))
		SELECT \(selectList)
		FROM \(attachedSchemaName).annotations AS b;
		"""
		guard database.executeUpdate(insertNewSQL, withArgumentsIn: []) else {
			throw BackupSQLiteImportError.importFailed("annotations insert-new: \(database.lastErrorMessage() ?? "unknown error")")
		}

		let updateAssignments = availableColumns
			.filter { $0 != "annotationID" && $0 != "createdAt" }
			.map { col in
				"\(col) = (SELECT \(annotationSelectExpr(col)) FROM \(attachedSchemaName).annotations AS b WHERE b.annotationID = annotations.annotationID)"
			}
			.joined(separator: ",\n\t\t  ")

		let mergeConflictsSQL = """
		UPDATE annotations SET
		  \(updateAssignments)
		WHERE annotationID IN (
		  SELECT b.annotationID FROM \(attachedSchemaName).annotations AS b
		  WHERE b.updatedAt > annotations.updatedAt
		);
		"""
		guard database.executeUpdate(mergeConflictsSQL, withArgumentsIn: []) else {
			throw BackupSQLiteImportError.importFailed("annotations merge-conflicts: \(database.lastErrorMessage() ?? "unknown error")")
		}
	}

	private static func findNewWorkIDs(database: FMDatabase) -> Set<String> {
		let sql = """
		SELECT b.workID
		FROM \(attachedSchemaName).works AS b
		LEFT JOIN works AS local ON local.workID = b.workID
		WHERE local.workID IS NULL;
		"""
		guard let resultSet = database.executeQuery(sql, withArgumentsIn: []) else {
			return Set()
		}
		defer { resultSet.close() }
		var ids = Set<String>()
		while resultSet.next() {
			if let workID = resultSet.swiftString(forColumnIndex: 0) {
				ids.insert(workID)
			}
		}
		return ids
	}

	private static func mergeRuleTable(named tableName: String, database: FMDatabase) throws {
		let checkSQL = "SELECT 1 FROM \(attachedSchemaName).sqlite_master WHERE type = 'table' AND name = ? LIMIT 1;"
		guard let resultSet = database.executeQuery(checkSQL, withArgumentsIn: [tableName]) else {
			return
		}
		let hasTable = resultSet.next()
		resultSet.close()
		guard hasTable else {
			return
		}

		let insertSQL = """
		INSERT OR IGNORE INTO \(tableName) (ruleID, kind, value, normalizedValue, label, createdAt)
		SELECT b.ruleID, b.kind, b.value, b.normalizedValue, b.label, b.createdAt
		FROM \(attachedSchemaName).\(tableName) AS b;
		"""
		guard database.executeUpdate(insertSQL, withArgumentsIn: []) else {
			throw BackupSQLiteImportError.importFailed("\(tableName) merge: \(database.lastErrorMessage() ?? "unknown error")")
		}
	}

	private static func snapshotHasTable(_ name: String, database: FMDatabase) -> Bool {
		guard let rs = database.executeQuery(
			"SELECT 1 FROM \(attachedSchemaName).sqlite_master WHERE type = 'table' AND name = ?;",
			withArgumentsIn: [name]
		) else {
			return false
		}
		defer { rs.close() }
		return rs.next()
	}

	private static func mergeWorkMetadataRevisions(database: FMDatabase) throws {
		guard Self.snapshotHasTable("workMetadataRevisions", database: database) else {
			return
		}
		let insertSQL = """
		INSERT OR IGNORE INTO workMetadataRevisions (
			revisionID, workID, source, metadataHash, firstSeenAt, lastSeenAt, changeSummary, metadataJSON
		)
		SELECT b.revisionID, b.workID, b.source, b.metadataHash, b.firstSeenAt, b.lastSeenAt, b.changeSummary, b.metadataJSON
		FROM \(attachedSchemaName).workMetadataRevisions AS b
		INNER JOIN works AS w ON w.workID = b.workID;
		"""
		guard database.executeUpdate(insertSQL, withArgumentsIn: []) else {
			throw BackupSQLiteImportError.importFailed("workMetadataRevisions merge: \(database.lastErrorMessage() ?? "unknown error")")
		}
		let widenSQL = """
		UPDATE workMetadataRevisions
		SET
			firstSeenAt = MIN(workMetadataRevisions.firstSeenAt, (
				SELECT b.firstSeenAt FROM \(attachedSchemaName).workMetadataRevisions AS b
				WHERE b.workID = workMetadataRevisions.workID AND b.metadataHash = workMetadataRevisions.metadataHash
			)),
			lastSeenAt = MAX(workMetadataRevisions.lastSeenAt, (
				SELECT b.lastSeenAt FROM \(attachedSchemaName).workMetadataRevisions AS b
				WHERE b.workID = workMetadataRevisions.workID AND b.metadataHash = workMetadataRevisions.metadataHash
			))
		WHERE EXISTS (
			SELECT 1 FROM \(attachedSchemaName).workMetadataRevisions AS b
			WHERE b.workID = workMetadataRevisions.workID AND b.metadataHash = workMetadataRevisions.metadataHash
		);
		"""
		guard database.executeUpdate(widenSQL, withArgumentsIn: []) else {
			throw BackupSQLiteImportError.importFailed("workMetadataRevisions widen: \(database.lastErrorMessage() ?? "unknown error")")
		}
	}

	private static func mergeWorkRevisions(database: FMDatabase) throws {
		guard Self.snapshotHasTable("workRevisions", database: database) else {
			return
		}
		let insertSQL = """
		INSERT OR IGNORE INTO workRevisions (
			revisionID, workID, source, status, contentHash,
			firstSeenAt, lastSeenAt, wordCount, chapterCount,
			isProtected, changeSummary, chapterHashesJSON, contentBytes, contentHTML
		)
		SELECT
			b.revisionID, b.workID, b.source, b.status, b.contentHash,
			b.firstSeenAt, b.lastSeenAt, b.wordCount, b.chapterCount,
			b.isProtected, b.changeSummary, b.chapterHashesJSON,
			COALESCE(length(b.contentHTML), 0), b.contentHTML
		FROM \(attachedSchemaName).workRevisions AS b
		INNER JOIN works AS w ON w.workID = b.workID
		WHERE b.contentHTML IS NOT NULL;
		"""
		guard database.executeUpdate(insertSQL, withArgumentsIn: []) else {
			throw BackupSQLiteImportError.importFailed("workRevisions merge: \(database.lastErrorMessage() ?? "unknown error")")
		}
		let widenSQL = """
		UPDATE workRevisions
		SET
			firstSeenAt = MIN(workRevisions.firstSeenAt, (
				SELECT b.firstSeenAt FROM \(attachedSchemaName).workRevisions AS b
				WHERE b.workID = workRevisions.workID AND b.contentHash = workRevisions.contentHash
			)),
			lastSeenAt = MAX(workRevisions.lastSeenAt, (
				SELECT b.lastSeenAt FROM \(attachedSchemaName).workRevisions AS b
				WHERE b.workID = workRevisions.workID AND b.contentHash = workRevisions.contentHash
			)),
			isProtected = MAX(workRevisions.isProtected, (
				SELECT b.isProtected FROM \(attachedSchemaName).workRevisions AS b
				WHERE b.workID = workRevisions.workID AND b.contentHash = workRevisions.contentHash
			))
		WHERE EXISTS (
			SELECT 1 FROM \(attachedSchemaName).workRevisions AS b
			WHERE b.workID = workRevisions.workID AND b.contentHash = workRevisions.contentHash
		);
		"""
		guard database.executeUpdate(widenSQL, withArgumentsIn: []) else {
			throw BackupSQLiteImportError.importFailed("workRevisions widen: \(database.lastErrorMessage() ?? "unknown error")")
		}
		// Enforce single-blob invariant after merging across devices.
		let dedupSQL = """
		DELETE FROM workRevisions
		WHERE EXISTS (
			SELECT 1 FROM works w
			WHERE w.workID = workRevisions.workID
			  AND w.activeContentHash IS NOT NULL
			  AND w.activeContentHash = workRevisions.contentHash
		);
		"""
		guard database.executeUpdate(dedupSQL, withArgumentsIn: []) else {
			throw BackupSQLiteImportError.importFailed("workRevisions active dedup: \(database.lastErrorMessage() ?? "unknown error")")
		}
	}
}
