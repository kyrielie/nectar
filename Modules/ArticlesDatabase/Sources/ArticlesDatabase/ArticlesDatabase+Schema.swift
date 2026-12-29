//
//  ArticlesDatabase+Schema.swift
//  ArticlesDatabase
//
//  Schema v7 DDL and in-place additive column/index self-healing.
//

import Foundation
import os
import RSDatabase
import RSDatabaseObjC

extension ArticlesDatabase {

	nonisolated static let searchTableCreationStatement = "CREATE VIRTUAL TABLE IF NOT EXISTS search USING fts5(title, body, tokenize='unicode61 remove_diacritics 2');"

	nonisolated static let searchTableCreationStatements = """
	\(searchTableCreationStatement)
	CREATE TRIGGER IF NOT EXISTS works_after_delete_trigger_delete_search_text AFTER DELETE ON works BEGIN DELETE FROM search WHERE rowid = OLD.searchRowID; END;
	"""

	nonisolated static let searchTableDropStatements = """
	DROP TRIGGER IF EXISTS works_after_delete_trigger_delete_search_text;
	DROP TABLE IF EXISTS search;
	"""

	/// Shared index and `activityEvents` DDL used by both fresh-install
	/// table creation (`tableCreationStatements`) and existing-v7 startup
	/// self-healing (`ensureAllColumns`).
	nonisolated private static let sharedIndexAndActivityStatements = """
	CREATE INDEX IF NOT EXISTS works_bookKey_index ON works(bookKey);
	CREATE INDEX IF NOT EXISTS works_searchRowID ON works(searchRowID);
	CREATE INDEX IF NOT EXISTS works_language_nocase_index ON works(language COLLATE NOCASE);
	CREATE INDEX IF NOT EXISTS works_isComplete_index ON works(isComplete);
	CREATE INDEX IF NOT EXISTS works_wordCount_index ON works(wordCount);
	CREATE INDEX IF NOT EXISTS works_dateModified_index ON works(dateModified);
	CREATE INDEX IF NOT EXISTS works_datePublished_index ON works(datePublished);
	CREATE INDEX IF NOT EXISTS works_kudosCount_index ON works(kudosCount);
	CREATE INDEX IF NOT EXISTS annotations_bookKey_index ON annotations(bookKey);
	CREATE INDEX IF NOT EXISTS workState_readAt_index ON workState(readAt);
	CREATE INDEX IF NOT EXISTS workState_starredAt_index ON workState(starredAt);
	CREATE INDEX IF NOT EXISTS workState_lovedAt_index ON workState(lovedAt);
	CREATE TABLE IF NOT EXISTS activityEvents (eventID TEXT NOT NULL PRIMARY KEY, kind TEXT NOT NULL, workID TEXT, bookKey TEXT, occurredAt DATE NOT NULL, endedAt DATE, payloadJSON TEXT);
	CREATE INDEX IF NOT EXISTS activityEvents_occurredAt_index ON activityEvents(occurredAt DESC);
	CREATE INDEX IF NOT EXISTS activityEvents_kind_occurredAt_index ON activityEvents(kind, occurredAt DESC);
	CREATE INDEX IF NOT EXISTS activityEvents_workID_occurredAt_index ON activityEvents(workID, occurredAt DESC);
	CREATE TABLE IF NOT EXISTS workMetadataRevisions (revisionID TEXT NOT NULL PRIMARY KEY, workID TEXT NOT NULL REFERENCES works(workID) ON DELETE CASCADE, source TEXT NOT NULL, metadataHash TEXT NOT NULL, firstSeenAt DATE NOT NULL, lastSeenAt DATE NOT NULL, changeSummary TEXT, metadataJSON TEXT NOT NULL, UNIQUE(workID, metadataHash));
	CREATE INDEX IF NOT EXISTS workMetadataRevisions_workID_index ON workMetadataRevisions(workID, lastSeenAt DESC);
	CREATE TABLE IF NOT EXISTS workRevisions (revisionID TEXT NOT NULL PRIMARY KEY, workID TEXT NOT NULL REFERENCES works(workID) ON DELETE CASCADE, source TEXT NOT NULL, status TEXT NOT NULL, contentHash TEXT NOT NULL, firstSeenAt DATE NOT NULL, lastSeenAt DATE NOT NULL, wordCount INTEGER, chapterCount INTEGER, isProtected BOOL NOT NULL DEFAULT 0, changeSummary TEXT, chapterHashesJSON TEXT, contentBytes INTEGER NOT NULL DEFAULT 0, contentHTML BLOB NOT NULL, UNIQUE(workID, contentHash));
	CREATE INDEX IF NOT EXISTS workRevisions_workID_index ON workRevisions(workID, lastSeenAt DESC);
	CREATE INDEX IF NOT EXISTS workRevisions_status_index ON workRevisions(status, lastSeenAt DESC);
	CREATE TRIGGER IF NOT EXISTS works_after_delete_trigger_delete_work_revisions AFTER DELETE ON works BEGIN DELETE FROM workRevisions WHERE workID = OLD.workID; DELETE FROM workMetadataRevisions WHERE workID = OLD.workID; END;
	"""

	/// Additional indexes created on fresh v7 installs alongside the shared set.
	nonisolated private static let freshInstallIndexStatements = """
	CREATE INDEX IF NOT EXISTS workState_read_index ON workState(read);
	CREATE INDEX IF NOT EXISTS workState_starred_index ON workState(starred);
	CREATE INDEX IF NOT EXISTS workState_loved_index ON workState(loved);
	CREATE INDEX IF NOT EXISTS workState_lastOpenedAt_index ON workState(lastOpenedAt);
	CREATE INDEX IF NOT EXISTS shelfMemberships_workID_index ON shelfMemberships(workID);
	CREATE INDEX IF NOT EXISTS shelfMemberships_feedID_dateAdded_index ON shelfMemberships(feedID, dateAdded);
	CREATE INDEX IF NOT EXISTS annotations_articleID_index ON annotations(articleID);
	"""

	nonisolated static let tableCreationStatements = """
	CREATE TABLE IF NOT EXISTS works (workID TEXT NOT NULL PRIMARY KEY, uniqueID TEXT NOT NULL, title TEXT, contentText TEXT, markdown TEXT, url TEXT, externalURL TEXT, summary TEXT, imageURL TEXT, bannerImageURL TEXT, datePublished DATE, dateModified DATE, searchRowID INTEGER, authors TEXT, wordCount INTEGER, chapterCurrent INTEGER, chapterTotal INTEGER, isComplete BOOL, fandoms TEXT, relationships TEXT, characters TEXT, ratings TEXT, warnings TEXT, categories TEXT, additionalTags TEXT, series TEXT, commentCount INTEGER, kudosCount INTEGER, bookmarkCount INTEGER, hitCount INTEGER, isRestricted BOOL, language TEXT, collections TEXT, dateBookmarked DATE, lastPrefaceFetchDate DATE, isAmbrosiaItem BOOL NOT NULL DEFAULT 0, bookKey TEXT NOT NULL, firstAddedAt DATE NOT NULL DEFAULT 0, pendingUpdateDetectedAt DATE, wordCountRegressionFlaggedAt DATE, ao3ConfirmedMissingAt DATE, metadataCheckedAt DATE, metadataChangedAt DATE, contentCheckedAt DATE, contentFetchedAt DATE, contentChangedAt DATE, activeContentHash TEXT, activeContentSource TEXT, isRevisionPinned BOOL NOT NULL DEFAULT 0, ambrosiaContentURL TEXT, ambrosiaContentHash TEXT, ambrosiaCalibreID INTEGER);

	CREATE TABLE IF NOT EXISTS workContent (workID TEXT NOT NULL PRIMARY KEY REFERENCES works(workID) ON DELETE CASCADE, contentBytes INTEGER NOT NULL DEFAULT 0, pendingUpdateBytes INTEGER NOT NULL DEFAULT 0, contentHTML BLOB, pendingUpdateContentHTML BLOB, chapterHashesJSON TEXT);

	CREATE TABLE IF NOT EXISTS workState (workID TEXT NOT NULL PRIMARY KEY, read BOOL NOT NULL DEFAULT 0, starred BOOL NOT NULL DEFAULT 0, loved BOOL NOT NULL DEFAULT 0, scrollPosition REAL NOT NULL DEFAULT 0, readingProgress REAL, lastOpenedAt DATE, updatedAt DATE NOT NULL DEFAULT 0, kudosAttemptedAt DATE, kudosAttemptedAuthenticated BOOL NOT NULL DEFAULT 0, readAt DATE, starredAt DATE, lovedAt DATE);

	CREATE TABLE IF NOT EXISTS shelfMemberships (feedID TEXT NOT NULL, workID TEXT NOT NULL, dateAdded DATE NOT NULL DEFAULT 0, sourceUniqueID TEXT, isAmbrosiaSource BOOL NOT NULL DEFAULT 0, PRIMARY KEY (feedID, workID));

	CREATE TABLE IF NOT EXISTS annotations (annotationID TEXT NOT NULL PRIMARY KEY, articleID TEXT NOT NULL, bookKey TEXT, quoteExact TEXT NOT NULL, quotePrefix TEXT NOT NULL DEFAULT '', quoteSuffix TEXT NOT NULL DEFAULT '', rootSelector TEXT NOT NULL DEFAULT '.articleBody', startOffset INTEGER NOT NULL, endOffset INTEGER NOT NULL, color TEXT NOT NULL DEFAULT 'yellow', note TEXT, createdAt DATE NOT NULL, updatedAt DATE NOT NULL, orphanedAt DATE, lastReanchoredAt DATE, chapterTitle TEXT, hasHighlight BOOL NOT NULL DEFAULT 1, originalText TEXT, replacementText TEXT);

	\(sharedIndexAndActivityStatements)
	\(freshInstallIndexStatements)

	CREATE TRIGGER IF NOT EXISTS works_after_delete_trigger_delete_work_content AFTER DELETE ON works BEGIN DELETE FROM workContent WHERE workID = OLD.workID; END;
	"""

	nonisolated static func ensureAllColumns(in database: FMDatabase) {
		ensureColumns([
			("title", "TEXT"), ("contentText", "TEXT"), ("markdown", "TEXT"),
			("url", "TEXT"), ("externalURL", "TEXT"), ("summary", "TEXT"), ("imageURL", "TEXT"),
			("bannerImageURL", "TEXT"), ("datePublished", "DATE"), ("dateModified", "DATE"),
			("searchRowID", "INTEGER"), ("authors", "TEXT"), ("wordCount", "INTEGER"),
			("chapterCurrent", "INTEGER"), ("chapterTotal", "INTEGER"), ("isComplete", "BOOL"),
			("fandoms", "TEXT"), ("relationships", "TEXT"), ("characters", "TEXT"),
			("ratings", "TEXT"), ("warnings", "TEXT"), ("categories", "TEXT"),
			("additionalTags", "TEXT"), ("series", "TEXT"), ("commentCount", "INTEGER"),
			("kudosCount", "INTEGER"), ("bookmarkCount", "INTEGER"), ("hitCount", "INTEGER"),
			("isRestricted", "BOOL"), ("language", "TEXT"), ("collections", "TEXT"),
			("dateBookmarked", "DATE"), ("lastPrefaceFetchDate", "DATE"), ("isAmbrosiaItem", "BOOL"),
			("bookKey", "TEXT"), ("firstAddedAt", "DATE NOT NULL DEFAULT 0"),
			("pendingUpdateDetectedAt", "DATE"),
			("wordCountRegressionFlaggedAt", "DATE"), ("ao3ConfirmedMissingAt", "DATE"),
			("metadataCheckedAt", "DATE"), ("metadataChangedAt", "DATE"),
			("contentCheckedAt", "DATE"), ("contentFetchedAt", "DATE"), ("contentChangedAt", "DATE"),
			("activeContentHash", "TEXT"), ("activeContentSource", "TEXT"),
			("isRevisionPinned", "BOOL NOT NULL DEFAULT 0"),
			("ambrosiaContentURL", "TEXT"), ("ambrosiaContentHash", "TEXT"),
			("ambrosiaCalibreID", "INTEGER")
		], in: "works", database: database)

		ensureColumns([
			("contentBytes", "INTEGER NOT NULL DEFAULT 0"), ("pendingUpdateBytes", "INTEGER NOT NULL DEFAULT 0"),
			("contentHTML", "BLOB"), ("pendingUpdateContentHTML", "BLOB"),
			("chapterHashesJSON", "TEXT")
		], in: "workContent", database: database)

		ensureColumns([
			("read", "BOOL NOT NULL DEFAULT 0"), ("starred", "BOOL NOT NULL DEFAULT 0"),
			("loved", "BOOL NOT NULL DEFAULT 0"), ("scrollPosition", "REAL NOT NULL DEFAULT 0"),
			("readingProgress", "REAL"), ("lastOpenedAt", "DATE"),
			("updatedAt", "DATE NOT NULL DEFAULT 0"), ("kudosAttemptedAt", "DATE"),
			("kudosAttemptedAuthenticated", "BOOL NOT NULL DEFAULT 0"),
			("readAt", "DATE"), ("starredAt", "DATE"), ("lovedAt", "DATE")
		], in: "workState", database: database)

		database.executeStatements("""
			UPDATE workState SET readAt = updatedAt WHERE read = 1 AND readAt IS NULL AND updatedAt > 0;
			UPDATE workState SET starredAt = updatedAt WHERE starred = 1 AND starredAt IS NULL AND updatedAt > 0;
			UPDATE workState SET lovedAt = updatedAt WHERE loved = 1 AND lovedAt IS NULL AND updatedAt > 0;
			""")

		ensureColumns([
			("dateAdded", "DATE NOT NULL DEFAULT 0"), ("sourceUniqueID", "TEXT"),
			("isAmbrosiaSource", "BOOL NOT NULL DEFAULT 0")
		], in: "shelfMemberships", database: database)

		ensureColumns([
			("bookKey", "TEXT"), ("quoteExact", "TEXT NOT NULL DEFAULT ''"),
			("quotePrefix", "TEXT NOT NULL DEFAULT ''"), ("quoteSuffix", "TEXT NOT NULL DEFAULT ''"),
			("rootSelector", "TEXT NOT NULL DEFAULT '.articleBody'"),
			("startOffset", "INTEGER NOT NULL DEFAULT 0"), ("endOffset", "INTEGER NOT NULL DEFAULT 0"),
			("color", "TEXT NOT NULL DEFAULT 'yellow'"), ("note", "TEXT"),
			("createdAt", "DATE NOT NULL DEFAULT 0"), ("updatedAt", "DATE NOT NULL DEFAULT 0"),
			("orphanedAt", "DATE"), ("lastReanchoredAt", "DATE"), ("chapterTitle", "TEXT"),
			("hasHighlight", "BOOL NOT NULL DEFAULT 1"), ("originalText", "TEXT"),
			("replacementText", "TEXT")
		], in: "annotations", database: database)

		database.executeStatements(sharedIndexAndActivityStatements)
		database.executeStatements(freshInstallIndexStatements)
		database.executeStatements(ArticleTagIndexer.tableCreationStatements)
		ensureColumns([("normalizedName", "TEXT NOT NULL DEFAULT ''")], in: "tags", database: database)
		database.executeStatements("CREATE INDEX IF NOT EXISTS tags_category_normalizedName_index ON tags(category, normalizedName);")
		if isTableEmpty("tags", in: database) && !isTableEmpty("works", in: database) {
			ArticleTagIndexer.backfillAllArticles(in: database)
		}
		backfillWorkFreshnessAndPromoteLegacyPendingUpdates(in: database)
	}

	nonisolated private static func backfillWorkFreshnessAndPromoteLegacyPendingUpdates(in database: FMDatabase) {
		database.executeStatements("""
			UPDATE works
			SET activeContentSource = CASE WHEN isAmbrosiaItem = 1 THEN 'ambrosia' ELSE 'ao3' END
			WHERE activeContentSource IS NULL
			  AND EXISTS (SELECT 1 FROM workContent wc WHERE wc.workID = works.workID AND wc.contentBytes > 0);
			UPDATE works
			SET contentCheckedAt = lastPrefaceFetchDate,
			    metadataCheckedAt = COALESCE(metadataCheckedAt, lastPrefaceFetchDate)
			WHERE lastPrefaceFetchDate IS NOT NULL AND contentCheckedAt IS NULL;
			""")

		promoteLegacyPendingUpdates(in: database)
	}

	/// Promotes any legacy single-slot `pendingUpdateContentHTML` blobs into
	/// `workRevisions` (`status = 'regressed'`) and clears the legacy columns.
	/// Safe to call repeatedly (idempotent) on startup and after backup restores.
	nonisolated static func promoteLegacyPendingUpdates(in database: FMDatabase) {
		guard let rs = database.executeQuery(
			"""
			SELECT wc.workID, wc.pendingUpdateBytes, wc.pendingUpdateContentHTML, w.pendingUpdateDetectedAt
			FROM workContent wc
			INNER JOIN works w ON w.workID = wc.workID
			WHERE wc.pendingUpdateContentHTML IS NOT NULL;
			""",
			withArgumentsIn: []
		) else {
			return
		}
		var pendingRows: [(workID: String, bytes: Int, blob: Data, detectedAt: Date)] = []
		while rs.next() {
			if let workID = rs.string(forColumn: "workID"),
			   let blob = rs.data(forColumn: "pendingUpdateContentHTML"), !blob.isEmpty {
				let bytes = Int(rs.longLongInt(forColumn: "pendingUpdateBytes"))
				let detectedAt = rs.date(forColumn: "pendingUpdateDetectedAt") ?? Date()
				pendingRows.append((workID, bytes > 0 ? bytes : blob.count, blob, detectedAt))
			}
		}
		rs.close()

		for row in pendingRows {
			let hash = ArticlesDatabase.contentHash(forStoredBlob: row.blob)
			let savepoint = "promote_pending_update"
			let startedSavepoint = database.executeStatements("SAVEPOINT \(savepoint);")
			let inserted = database.executeUpdate(
				"""
				INSERT OR IGNORE INTO workRevisions (
					revisionID, workID, source, status, contentHash,
					firstSeenAt, lastSeenAt, wordCount, chapterCount,
					isProtected, changeSummary, chapterHashesJSON, contentBytes, contentHTML
				) VALUES (?, ?, 'ao3', 'regressed', ?, ?, ?, NULL, NULL, 0, 'Shorter than archived copy', NULL, ?, ?);
				""",
				withArgumentsIn: [UUID().uuidString, row.workID, hash, row.detectedAt, row.detectedAt, row.bytes, row.blob]
			)
			guard inserted else {
				if startedSavepoint {
					database.executeStatements("ROLLBACK TO SAVEPOINT \(savepoint); RELEASE SAVEPOINT \(savepoint);")
				}
				continue
			}
			let clearedContent = database.executeUpdate(
				"UPDATE workContent SET pendingUpdateContentHTML = NULL, pendingUpdateBytes = 0 WHERE workID = ?;",
				withArgumentsIn: [row.workID]
			)
			let prunedEmpty = clearedContent && database.executeUpdate(
				"DELETE FROM workContent WHERE workID = ? AND contentHTML IS NULL AND pendingUpdateContentHTML IS NULL;",
				withArgumentsIn: [row.workID]
			)
			let clearedDetected = prunedEmpty && database.executeUpdate(
				"UPDATE works SET pendingUpdateDetectedAt = NULL WHERE workID = ?;",
				withArgumentsIn: [row.workID]
			)
			if startedSavepoint {
				if clearedDetected {
					database.executeStatements("RELEASE SAVEPOINT \(savepoint);")
				} else {
					database.executeStatements("ROLLBACK TO SAVEPOINT \(savepoint); RELEASE SAVEPOINT \(savepoint);")
				}
			}
		}
	}

	nonisolated private static func isTableEmpty(_ table: String, in database: FMDatabase) -> Bool {
		guard let resultSet = database.executeQuery("SELECT 1 FROM \(table) LIMIT 1;", withArgumentsIn: []) else {
			return true
		}
		defer { resultSet.close() }
		return !resultSet.next()
	}

	nonisolated private static func ensureColumns(_ columns: [(name: String, definition: String)], in table: String, database: FMDatabase) {
		guard let resultSet = database.executeQuery("PRAGMA table_info(\(table));", withArgumentsIn: []) else {
			return
		}
		var existing = Set<String>()
		while resultSet.next() {
			if let name = resultSet.string(forColumn: "name") {
				existing.insert(name.lowercased())
			}
		}
		resultSet.close()
		for column in columns where !existing.contains(column.name.lowercased()) {
			logger.notice("ArticlesDatabase: adding missing column \(table, privacy: .public).\(column.name, privacy: .public)")
			database.executeStatements("ALTER TABLE \(table) ADD COLUMN \(column.name) \(column.definition);")
		}
	}
}
