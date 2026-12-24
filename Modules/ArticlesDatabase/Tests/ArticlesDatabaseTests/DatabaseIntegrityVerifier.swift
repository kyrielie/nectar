//
//  DatabaseIntegrityVerifier.swift
//  ArticlesDatabaseTests
//
//  Reusable Schema v7 SQLite integrity checker running the 8 core invariants
//  against a live or restored ArticlesDatabase.
//

import Foundation
import Testing
import RSDatabaseObjC
@testable import ArticlesDatabase

struct DatabaseIntegrityReport: Equatable {
	let integrityCheckResult: String
	let foreignKeyViolationCount: Int
	let userVersion: UInt32
	let emptyWorkContentRows: Int
	let mismatchedByteCounts: Int
	let legacyTextWorkContentRows: Int
	let orphanWorkContentRows: Int
	let worksMissingWorkState: Int
	let orphanWorkStateRows: Int
	let orphanShelfMemberships: Int
	let annotationsMissingWork: Int
	let annotationsMismatchedBookKey: Int
	let unindexedWorks: Int
	let danglingSearchRows: Int
	let orphanArticleTags: Int
	let orphanWorkRevisions: Int
	let orphanWorkMetadataRevisions: Int
	let mismatchedRevisionByteCounts: Int
	let duplicateActiveRevisionHashes: Int

	var hasStructuralViolations: Bool {
		integrityCheckResult.lowercased() != "ok"
			|| foreignKeyViolationCount > 0
			|| userVersion != 7
			|| emptyWorkContentRows > 0
			|| mismatchedByteCounts > 0
			|| legacyTextWorkContentRows > 0
			|| orphanWorkContentRows > 0
			|| worksMissingWorkState > 0
			|| orphanWorkStateRows > 0
			|| orphanShelfMemberships > 0
			|| annotationsMissingWork > 0
			|| annotationsMismatchedBookKey > 0
			|| danglingSearchRows > 0
			|| orphanArticleTags > 0
			|| orphanWorkRevisions > 0
			|| orphanWorkMetadataRevisions > 0
			|| mismatchedRevisionByteCounts > 0
			|| duplicateActiveRevisionHashes > 0
	}
}

@MainActor
enum DatabaseIntegrityVerifier {

	static func verify(_ db: ArticlesDatabase) -> DatabaseIntegrityReport {
		nonisolated(unsafe) var report = DatabaseIntegrityReport(
			integrityCheckResult: "unknown",
			foreignKeyViolationCount: -1,
			userVersion: 0,
			emptyWorkContentRows: -1,
			mismatchedByteCounts: -1,
			legacyTextWorkContentRows: -1,
			orphanWorkContentRows: -1,
			worksMissingWorkState: -1,
			orphanWorkStateRows: -1,
			orphanShelfMemberships: -1,
			annotationsMissingWork: -1,
			annotationsMismatchedBookKey: -1,
			unindexedWorks: -1,
			danglingSearchRows: -1,
			orphanArticleTags: -1,
			orphanWorkRevisions: -1,
			orphanWorkMetadataRevisions: -1,
			mismatchedRevisionByteCounts: -1,
			duplicateActiveRevisionHashes: -1
		)

		db.queue.runInDatabaseSync { database in
			let integrity = singleString(database, sql: "PRAGMA integrity_check;") ?? "query-failed"
			let fkCount = rowCount(database, sql: "PRAGMA foreign_key_check;")
			let userVersion = database.userVersion()

			let emptyWorkContent = singleInt(database, sql: """
				SELECT COUNT(*) FROM workContent
				WHERE contentHTML IS NULL AND pendingUpdateContentHTML IS NULL;
				""")
			let mismatchedBytes = singleInt(database, sql: """
				SELECT COUNT(*) FROM workContent
				WHERE contentBytes != COALESCE(length(contentHTML), 0)
				   OR pendingUpdateBytes != COALESCE(length(pendingUpdateContentHTML), 0);
				""")
			let legacyTextRows = singleInt(database, sql: """
				SELECT COUNT(*) FROM workContent
				WHERE typeof(contentHTML) = 'text' OR typeof(pendingUpdateContentHTML) = 'text';
				""")
			let orphanWorkContent = singleInt(database, sql: """
				SELECT COUNT(*) FROM workContent wc
				LEFT JOIN works w ON w.workID = wc.workID
				WHERE w.workID IS NULL;
				""")
			let worksMissingState = singleInt(database, sql: """
				SELECT COUNT(*) FROM works w
				LEFT JOIN workState ws ON ws.workID = w.workID
				WHERE ws.workID IS NULL;
				""")
			let orphanState = singleInt(database, sql: """
				SELECT COUNT(*) FROM workState ws
				LEFT JOIN works w ON w.workID = ws.workID
				WHERE w.workID IS NULL;
				""")
			let orphanMemberships = singleInt(database, sql: """
				SELECT COUNT(*) FROM shelfMemberships sm
				LEFT JOIN works w ON w.workID = sm.workID
				WHERE w.workID IS NULL;
				""")
			let annotationsMissingWork = singleInt(database, sql: """
				SELECT COUNT(*) FROM annotations a
				LEFT JOIN works w ON w.workID = a.articleID
				WHERE w.workID IS NULL;
				""")
			let annotationsMismatchedBookKey = singleInt(database, sql: """
				SELECT COUNT(*) FROM annotations a
				JOIN works w ON w.workID = a.articleID
				WHERE a.bookKey IS NOT NULL AND w.bookKey IS NOT NULL AND a.bookKey != w.bookKey;
				""")
			let ftsTableExists = ArticlesTable.searchTableExists(in: database)
			let unindexedWorks = ftsTableExists ? singleInt(database, sql: """
				SELECT COUNT(*) FROM works WHERE searchRowID IS NULL;
				""") : 0
			let danglingSearch = ftsTableExists ? singleInt(database, sql: """
				SELECT COUNT(*) FROM search s
				WHERE NOT EXISTS (SELECT 1 FROM works w WHERE w.searchRowID = s.rowid);
				""") : 0
			let orphanTags = singleInt(database, sql: """
				SELECT COUNT(*) FROM article_tags at
				LEFT JOIN works w ON w.workID = at.articleID
				WHERE w.workID IS NULL;
				""")
			let orphanRevisions = singleInt(database, sql: """
				SELECT COUNT(*) FROM workRevisions r
				LEFT JOIN works w ON w.workID = r.workID
				WHERE w.workID IS NULL;
				""")
			let orphanMetaRevisions = singleInt(database, sql: """
				SELECT COUNT(*) FROM workMetadataRevisions m
				LEFT JOIN works w ON w.workID = m.workID
				WHERE w.workID IS NULL;
				""")
			let mismatchedRevBytes = singleInt(database, sql: """
				SELECT COUNT(*) FROM workRevisions
				WHERE contentBytes != COALESCE(length(contentHTML), 0);
				""")
			let duplicateActiveRevHashes = singleInt(database, sql: """
				SELECT COUNT(*) FROM workRevisions r
				INNER JOIN works w ON w.workID = r.workID
				WHERE w.activeContentHash IS NOT NULL AND w.activeContentHash = r.contentHash;
				""")

			report = DatabaseIntegrityReport(
				integrityCheckResult: integrity,
				foreignKeyViolationCount: fkCount,
				userVersion: userVersion,
				emptyWorkContentRows: emptyWorkContent,
				mismatchedByteCounts: mismatchedBytes,
				legacyTextWorkContentRows: legacyTextRows,
				orphanWorkContentRows: orphanWorkContent,
				worksMissingWorkState: worksMissingState,
				orphanWorkStateRows: orphanState,
				orphanShelfMemberships: orphanMemberships,
				annotationsMissingWork: annotationsMissingWork,
				annotationsMismatchedBookKey: annotationsMismatchedBookKey,
				unindexedWorks: unindexedWorks,
				danglingSearchRows: danglingSearch,
				orphanArticleTags: orphanTags,
				orphanWorkRevisions: orphanRevisions,
				orphanWorkMetadataRevisions: orphanMetaRevisions,
				mismatchedRevisionByteCounts: mismatchedRevBytes,
				duplicateActiveRevisionHashes: duplicateActiveRevHashes
			)
		}

		return report
	}

	private nonisolated static func singleInt(_ database: FMDatabase, sql: String) -> Int {
		guard let rs = database.executeQuery(sql, withArgumentsIn: []) else {
			return -1
		}
		defer { rs.close() }
		return rs.next() ? rs.long(forColumnIndex: 0) : -1
	}

	private nonisolated static func singleString(_ database: FMDatabase, sql: String) -> String? {
		guard let rs = database.executeQuery(sql, withArgumentsIn: []) else {
			return nil
		}
		defer { rs.close() }
		return rs.next() ? rs.string(forColumnIndex: 0) : nil
	}

	private nonisolated static func rowCount(_ database: FMDatabase, sql: String) -> Int {
		guard let rs = database.executeQuery(sql, withArgumentsIn: []) else {
			return -1
		}
		defer { rs.close() }
		var count = 0
		while rs.next() {
			count += 1
		}
		return count
	}
}
