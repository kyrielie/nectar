//
//  BackupSQLiteIntegrityTests.swift
//  ArticlesDatabaseTests
//
//  End-to-end Schema v7 integrity and v6-to-v7 legacy text re-compression tests.
//

import Foundation
import Testing
import Articles
import RSParser
import RSDatabase
import RSDatabaseObjC
@testable import ArticlesDatabase

@Suite("Backup SQLite Schema v7 integrity")
@MainActor
struct BackupSQLiteIntegrityTests {

	private func tempPath(prefix: String = "backup-integrity") -> String {
		FileManager.default.temporaryDirectory
			.appendingPathComponent("\(prefix)-\(UUID().uuidString).sqlite")
			.path
	}

	@Test("v7 export to clean v7 restore satisfies all 8 SQLite invariants and restores FTS5 search")
	func v7RoundTripSatisfiesAllInvariants() async throws {
		let sourceDB = TestFixtures.makeDatabase(accountID: "source")
		let targetDB = TestFixtures.makeDatabase(accountID: "target")

		let item = TestFixtures.makeParsedItem(
			uniqueID: "work-1",
			feedURL: "https://example.com/shelf-a",
			title: "Starlight Archive",
			contentHTML: "<p>Distinctive nebula phrase for search verification.</p>",
			fandoms: ["Original Work"],
			ao3WorkID: "777001"
		)
		_ = await sourceDB.updateAsync(parsedItems: [item], feedID: "https://example.com/shelf-a", deleteOlder: false)

		let workID = TestFixtures.workID(feedID: "https://example.com/shelf-a", uniqueID: "work-1", ao3WorkID: "777001")
		_ = await sourceDB.markAsync(articleIDs: [workID], statusKey: .starred, flag: true)

		let backupPath = tempPath(prefix: "v7-roundtrip")
		defer { try? FileManager.default.removeItem(atPath: backupPath) }
		try sourceDB.exportFullSnapshot(toPath: backupPath)
		try targetDB.importBackupSnapshot(backupDatabasePath: backupPath)

		targetDB.articlesTable.indexUnindexedArticles()
		try await TestFixtures.waitForIndexing(targetDB, workID: workID)

		let report = DatabaseIntegrityVerifier.verify(targetDB)
		#expect(report.integrityCheckResult.lowercased() == "ok")
		#expect(report.foreignKeyViolationCount == 0)
		#expect(report.userVersion == 7)
		#expect(report.emptyWorkContentRows == 0)
		#expect(report.mismatchedByteCounts == 0)
		#expect(report.legacyTextWorkContentRows == 0)
		#expect(report.orphanWorkContentRows == 0)
		#expect(report.worksMissingWorkState == 0)
		#expect(report.orphanWorkStateRows == 0)
		#expect(report.orphanShelfMemberships == 0)
		#expect(report.annotationsMissingWork == 0)
		#expect(report.annotationsMismatchedBookKey == 0)
		#expect(report.unindexedWorks == 0)
		#expect(report.danglingSearchRows == 0)
		#expect(report.orphanArticleTags == 0)

		let matches = await targetDB.fetchArticlesMatchingAsync(searchString: "nebula", feedIDs: ["https://example.com/shelf-a"])
		#expect(matches.contains { $0.articleID == workID })
	}

	@Test("v6 backup with legacy plain-text and Base64 contentHTML re-compresses into raw LZFSE BLOBs in v7")
	func v6LegacyTextRecompressesToBlobs() async throws {
		let targetDB = TestFixtures.makeDatabase(accountID: "v7-target")
		let v6Path = tempPath(prefix: "v6-legacy")
		defer { try? FileManager.default.removeItem(atPath: v6Path) }

		let plainHTML = "<p>Plain uncompressed v6 HTML chapter text.</p>"
		let base64HTML = "<p>Base64 encoded LZFSE v6 chapter text.</p>"
		let base64Stored = try #require(ContentHTMLCompression.compressBase64(base64HTML))
		let pendingPlainHTML = "<p>Pending chapter update stored as plain text.</p>"

		do {
			let v6Queue = DatabaseQueue(databasePath: v6Path)
			v6Queue.runInDatabaseSync { db in
			db.executeStatements("""
			CREATE TABLE works (
				workID TEXT NOT NULL PRIMARY KEY,
				uniqueID TEXT NOT NULL,
				title TEXT,
				contentHTML TEXT,
				pendingUpdateContentHTML TEXT,
				contentText TEXT,
				markdown TEXT,
				bookKey TEXT
			);
			CREATE TABLE workState (
				workID TEXT NOT NULL PRIMARY KEY,
				read INTEGER NOT NULL DEFAULT 0,
				starred INTEGER NOT NULL DEFAULT 0,
				loved INTEGER NOT NULL DEFAULT 0,
				scrollPosition REAL NOT NULL DEFAULT 0,
				readingProgress REAL,
				lastOpenedAt REAL,
				updatedAt REAL NOT NULL DEFAULT 0,
				kudosAttemptedAt REAL,
				kudosAttemptedAuthenticated INTEGER NOT NULL DEFAULT 0
			);
			CREATE TABLE shelfMemberships (
				feedID TEXT NOT NULL,
				workID TEXT NOT NULL,
				dateAdded REAL NOT NULL DEFAULT 0,
				sourceUniqueID TEXT,
				isAmbrosiaSource INTEGER NOT NULL DEFAULT 0,
				PRIMARY KEY (feedID, workID)
			);
			CREATE TABLE annotations (
				annotationID TEXT NOT NULL PRIMARY KEY,
				articleID TEXT NOT NULL,
				bookKey TEXT,
				quoteExact TEXT NOT NULL DEFAULT '',
				quotePrefix TEXT NOT NULL DEFAULT '',
				quoteSuffix TEXT NOT NULL DEFAULT '',
				rootSelector TEXT NOT NULL DEFAULT '',
				startOffset INTEGER NOT NULL DEFAULT 0,
				endOffset INTEGER NOT NULL DEFAULT 0,
				color TEXT NOT NULL DEFAULT 'yellow',
				note TEXT,
				createdAt REAL NOT NULL DEFAULT 0,
				updatedAt REAL NOT NULL DEFAULT 0,
				orphanedAt REAL,
				lastReanchoredAt REAL,
				chapterTitle TEXT,
				hasHighlight INTEGER NOT NULL DEFAULT 1,
				originalText TEXT,
				replacementText TEXT
			);
			""")
			db.setUserVersion(6)

			_ = db.executeUpdate(
				"INSERT INTO works (workID, uniqueID, title, contentHTML, pendingUpdateContentHTML, bookKey) VALUES (?, ?, ?, ?, ?, ?);",
				withArgumentsIn: ["w-plain", "u-plain", "Plain Work", plainHTML, pendingPlainHTML, "ao3-work:101"]
			)
			_ = db.executeUpdate(
				"INSERT INTO works (workID, uniqueID, title, contentHTML, pendingUpdateContentHTML, bookKey) VALUES (?, ?, ?, ?, ?, ?);",
				withArgumentsIn: ["w-b64", "u-b64", "Base64 Work", base64Stored, NSNull(), "ao3-work:102"]
			)
			_ = db.executeUpdate("INSERT INTO workState (workID, read) VALUES (?, 0);", withArgumentsIn: ["w-plain"])
			_ = db.executeUpdate("INSERT INTO workState (workID, read) VALUES (?, 1);", withArgumentsIn: ["w-b64"])
			_ = db.executeUpdate("INSERT INTO shelfMemberships (feedID, workID) VALUES (?, ?);", withArgumentsIn: ["feed-1", "w-plain"])
			_ = db.executeUpdate("INSERT INTO shelfMemberships (feedID, workID) VALUES (?, ?);", withArgumentsIn: ["feed-1", "w-b64"])
			}
		}

		try targetDB.importBackupSnapshot(backupDatabasePath: v6Path)

		let report = DatabaseIntegrityVerifier.verify(targetDB)
		#expect(report.hasStructuralViolations == false)
		#expect(report.legacyTextWorkContentRows == 0)
		#expect(report.mismatchedByteCounts == 0)

		let fetched = await targetDB.fetchArticlesAsync(articleIDs: ["w-plain", "w-b64"], includeContent: true)
		let plainArticle = try #require(fetched.first { $0.articleID == "w-plain" })
		let b64Article = try #require(fetched.first { $0.articleID == "w-b64" })
		#expect(plainArticle.contentHTML == plainHTML)
		#expect(plainArticle.pendingUpdateContentHTML == nil)
		#expect(b64Article.contentHTML == base64HTML)

		let revisions = await targetDB.fetchWorkRevisionsAsync(workID: "w-plain")
		#expect(revisions.count == 1)
		#expect(revisions[0].status == "regressed")

		nonisolated(unsafe) var restoredPendingHTML: String?
		targetDB.queue.runInDatabaseSync { database in
			if let rs = database.executeQuery(
				"SELECT contentHTML FROM workRevisions WHERE workID = ? AND revisionID = ?;",
				withArgumentsIn: ["w-plain", revisions[0].revisionID]
			) {
				if rs.next(), let blob = rs.data(forColumn: "contentHTML") {
					restoredPendingHTML = ContentHTMLCompression.decompress(blob)
				}
				rs.close()
			}
		}
		#expect(restoredPendingHTML == pendingPlainHTML)
	}
}
