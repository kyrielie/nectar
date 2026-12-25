//
//  WorkContentSchemaV7Tests.swift
//  ArticlesDatabaseTests
//
//  Verifies Schema v7 `workContent` layout, row invariants, cascade deletes,
//  v6-to-v7 and v7-to-v7 backup restore, and SQLite export mirroring.
//

import Testing
import Foundation
import RSParser
import RSDatabase
import RSDatabaseObjC
import Articles
@testable import ArticlesDatabase

@Suite("Schema v7 workContent split, invariants, and backup restore")
@MainActor
struct WorkContentSchemaV7Tests {

	private func tempSQLitePath(prefix: String) -> String {
		FileManager.default.temporaryDirectory
			.appendingPathComponent("\(prefix)-\(UUID().uuidString).sqlite")
			.path
	}

	private func workContentRowCount(in db: ArticlesDatabase) -> Int {
		nonisolated(unsafe) var count = -1
		db.queue.runInDatabaseSync { database in
			if let rs = database.executeQuery("SELECT COUNT(*) FROM workContent;", withArgumentsIn: []) {
				if rs.next() {
					count = Int(rs.longLongInt(forColumnIndex: 0))
				}
				rs.close()
			}
		}
		return count
	}

	@Test("fresh v7 database stores byte counters before BLOBs and omits BLOBs from works")
	func schemaLayoutHasExpectedColumnOrder() throws {
		let db = TestFixtures.makeDatabase()
		nonisolated(unsafe) var workColumns = [String]()
		nonisolated(unsafe) var workContentColumns = [String]()
		nonisolated(unsafe) var version: UInt32 = 0

		db.queue.runInDatabaseSync { database in
			version = database.userVersion()
			if let rs = database.executeQuery("PRAGMA table_info(works);", withArgumentsIn: []) {
				while rs.next() {
					if let name = rs.string(forColumn: "name") {
						workColumns.append(name)
					}
				}
				rs.close()
			}
			if let rs = database.executeQuery("PRAGMA table_info(workContent);", withArgumentsIn: []) {
				while rs.next() {
					if let name = rs.string(forColumn: "name") {
						workContentColumns.append(name)
					}
				}
				rs.close()
			}
		}

		#expect(version == 7)
		#expect(!workColumns.contains("contentHTML"))
		#expect(!workColumns.contains("pendingUpdateContentHTML"))
		#expect(workContentColumns == ["workID", "contentBytes", "pendingUpdateBytes", "contentHTML", "pendingUpdateContentHTML", "chapterHashesJSON"])
	}

	@Test("stubs create no workContent row and rejecting a pending update on a stub prunes the row")
	func workContentRowInvariant() async {
		let db = TestFixtures.makeDatabase()
		let stub = TestFixtures.makeParsedItem(
			uniqueID: "stub-1",
			feedURL: "https://example.com/feed",
			title: "Stub Work",
			contentHTML: nil,
			ao3WorkID: "7001"
		)
		_ = await db.updateAsync(parsedItems: [stub], feedID: "feed-1", deleteOlder: false)
		let workID = TestFixtures.workID(feedID: "feed-1", uniqueID: "stub-1", ao3WorkID: "7001")

		#expect(workContentRowCount(in: db) == 0)

		await db.setPendingContentUpdateAsync("<p>pending body</p>", detectedAt: Date(), articleID: workID)
		#expect(workContentRowCount(in: db) == 1)
		#expect(await db.fetchTotalContentHTMLSize() > 0)

		await db.resolvePendingContentUpdateAsync(articleID: workID, accept: false)
		#expect(workContentRowCount(in: db) == 0)
		#expect(await db.fetchTotalContentHTMLSize() == 0)
	}

	@Test("deleting a work cascades and removes its workContent row")
	func deletingWorkCascadesToWorkContent() async {
		let db = TestFixtures.makeDatabase()
		let item = TestFixtures.makeParsedItem(
			uniqueID: "del-1",
			feedURL: "https://example.com/feed",
			title: "Deletable Work",
			contentHTML: "<p>chapter body</p>",
			ao3WorkID: "7002"
		)
		_ = await db.updateAsync(parsedItems: [item], feedID: "feed-1", deleteOlder: false)
		let workID = TestFixtures.workID(feedID: "feed-1", uniqueID: "del-1", ao3WorkID: "7002")

		#expect(workContentRowCount(in: db) == 1)

		await db.deleteAsync(articleIDs: [workID])
		#expect(workContentRowCount(in: db) == 0)
	}

	@Test("BackupSQLiteImportTable restores a legacy v6 backup into a v7 database and backfills stubs")
	func restoresV6BackupIntoV7Database() async throws {
		let db = TestFixtures.makeDatabase()

		// Seed an existing local stub in the live v7 DB to verify backfill.
		let localStub = TestFixtures.makeParsedItem(
			uniqueID: "u-stub",
			feedURL: "https://example.com/feed",
			title: "Local Stub",
			contentHTML: nil,
			ao3WorkID: "8001"
		)
		_ = await db.updateAsync(parsedItems: [localStub], feedID: "feed-1", deleteOlder: false)
		let stubWorkID = TestFixtures.workID(feedID: "feed-1", uniqueID: "u-stub", ao3WorkID: "8001")
		#expect(workContentRowCount(in: db) == 0)

		// Build a synthetic v6 backup file with contentHTML inline in `works`.
		let v6Path = tempSQLitePath(prefix: "v6-backup")
		defer { try? FileManager.default.removeItem(atPath: v6Path) }

		let v6DB = try #require(FMDatabase(path: v6Path))
		try #require(v6DB.open())
		defer { v6DB.close() }

		let v6DDL = """
		CREATE TABLE works (workID TEXT NOT NULL PRIMARY KEY, uniqueID TEXT NOT NULL, title TEXT, contentHTML BLOB, contentText TEXT, markdown TEXT, url TEXT, externalURL TEXT, summary TEXT, imageURL TEXT, bannerImageURL TEXT, datePublished DATE, dateModified DATE, searchRowID INTEGER, authors TEXT, wordCount INTEGER, chapterCurrent INTEGER, chapterTotal INTEGER, isComplete BOOL, fandoms TEXT, relationships TEXT, characters TEXT, ratings TEXT, warnings TEXT, categories TEXT, additionalTags TEXT, series TEXT, commentCount INTEGER, kudosCount INTEGER, bookmarkCount INTEGER, hitCount INTEGER, isRestricted BOOL, language TEXT, collections TEXT, dateBookmarked DATE, lastPrefaceFetchDate DATE, isAmbrosiaItem BOOL NOT NULL DEFAULT 0, bookKey TEXT NOT NULL, firstAddedAt DATE NOT NULL DEFAULT 0, pendingUpdateContentHTML BLOB, pendingUpdateDetectedAt DATE, wordCountRegressionFlaggedAt DATE, ao3ConfirmedMissingAt DATE);
		CREATE TABLE workState (workID TEXT NOT NULL PRIMARY KEY, read BOOL NOT NULL DEFAULT 0, starred BOOL NOT NULL DEFAULT 0, loved BOOL NOT NULL DEFAULT 0, scrollPosition REAL NOT NULL DEFAULT 0, readingProgress REAL, lastOpenedAt DATE, updatedAt DATE NOT NULL DEFAULT 0, kudosAttemptedAt DATE, kudosAttemptedAuthenticated BOOL NOT NULL DEFAULT 0);
		CREATE TABLE shelfMemberships (feedID TEXT NOT NULL, workID TEXT NOT NULL, dateAdded DATE NOT NULL DEFAULT 0, sourceUniqueID TEXT, isAmbrosiaSource BOOL NOT NULL DEFAULT 0, PRIMARY KEY (feedID, workID));
		CREATE TABLE annotations (annotationID TEXT NOT NULL PRIMARY KEY, articleID TEXT NOT NULL, bookKey TEXT, quoteExact TEXT NOT NULL, quotePrefix TEXT NOT NULL DEFAULT '', quoteSuffix TEXT NOT NULL DEFAULT '', rootSelector TEXT NOT NULL DEFAULT '.articleBody', startOffset INTEGER NOT NULL, endOffset INTEGER NOT NULL, color TEXT NOT NULL DEFAULT 'yellow', note TEXT, createdAt DATE NOT NULL, updatedAt DATE NOT NULL, orphanedAt DATE, lastReanchoredAt DATE, chapterTitle TEXT, hasHighlight BOOL NOT NULL DEFAULT 1, originalText TEXT, replacementText TEXT);
		CREATE TABLE ignoreRules (ruleID TEXT PRIMARY KEY, kind TEXT NOT NULL, value TEXT NOT NULL, normalizedValue TEXT NOT NULL, label TEXT, createdAt REAL NOT NULL, UNIQUE(kind, normalizedValue));
		CREATE TABLE allowlistRules (ruleID TEXT PRIMARY KEY, kind TEXT NOT NULL, value TEXT NOT NULL, normalizedValue TEXT NOT NULL, label TEXT, createdAt REAL NOT NULL, UNIQUE(kind, normalizedValue));
		"""
		try #require(v6DB.executeStatements(v6DDL))

		let compressedStubBody = try #require(ContentHTMLCompression.compress("<p>Backfilled from v6</p>"))
		let compressedNewBody = try #require(ContentHTMLCompression.compress("<p>Brand new v6 work</p>"))
		let newWorkID = "ao3-work:8002"

		try #require(v6DB.executeUpdate(
			"INSERT INTO works (workID, uniqueID, title, contentHTML, contentText, bookKey, firstAddedAt) VALUES (?, ?, ?, ?, ?, ?, ?);",
			withArgumentsIn: [stubWorkID, "u-stub", "Local Stub", compressedStubBody, "plain stub text", "ao3-work:8001", 1000.0]
		))
		try #require(v6DB.executeUpdate(
			"INSERT INTO works (workID, uniqueID, title, contentHTML, contentText, bookKey, firstAddedAt) VALUES (?, ?, ?, ?, ?, ?, ?);",
			withArgumentsIn: [newWorkID, "u-new", "New V6 Work", compressedNewBody, "plain new text", "ao3-work:8002", 1000.0]
		))
		try #require(v6DB.executeUpdate(
			"INSERT INTO workState (workID, read, starred, loved, updatedAt) VALUES (?, 1, 1, 0, 1000.0);",
			withArgumentsIn: [stubWorkID]
		))
		try #require(v6DB.executeUpdate(
			"INSERT INTO workState (workID, read, starred, loved, updatedAt) VALUES (?, 0, 0, 1, 1000.0);",
			withArgumentsIn: [newWorkID]
		))
		try #require(v6DB.executeUpdate(
			"INSERT INTO shelfMemberships (feedID, workID, dateAdded) VALUES ('feed-1', ?, 1000.0);",
			withArgumentsIn: [newWorkID]
		))
		v6DB.close()

		try db.importBackupSnapshot(backupDatabasePath: v6Path)

		let fetched = await db.fetchArticlesAsync(articleIDs: [stubWorkID, newWorkID])
		let byID = Dictionary(uniqueKeysWithValues: fetched.map { ($0.articleID, $0) })

		#expect(byID[stubWorkID]?.contentHTML == "<p>Backfilled from v6</p>")
		#expect(byID[stubWorkID]?.contentText == "plain stub text")
		#expect(byID[newWorkID]?.contentHTML == "<p>Brand new v6 work</p>")
		#expect(byID[newWorkID]?.status.loved == true)
		#expect(workContentRowCount(in: db) == 2)
		#expect(await db.fetchTotalContentHTMLSize() > 0)
	}

	@Test("ArticleSQLiteExportTable mirrors workContent with story text")
	func exportMirrorsWorkContent() async throws {
		let db = TestFixtures.makeDatabase()
		let item = TestFixtures.makeParsedItem(
			uniqueID: "exp-1",
			feedURL: "https://example.com/feed",
			title: "Exported Work",
			contentHTML: "<p>exported body</p>",
			ao3WorkID: "8003"
		)
		_ = await db.updateAsync(parsedItems: [item], feedID: "feed-1", deleteOlder: false)

		let exportPath = tempSQLitePath(prefix: "v7-export")
		defer { try? FileManager.default.removeItem(atPath: exportPath) }

		try db.exportArticlesSQLite(feedIDs: nil, toPath: exportPath)

		let exported = try #require(FMDatabase(path: exportPath))
		try #require(exported.open())
		defer { exported.close() }

		let rs = try #require(exported.executeQuery("SELECT contentBytes, contentHTML FROM workContent;", withArgumentsIn: []))
		defer { rs.close() }
		#expect(rs.next())
		#expect(rs.longLongInt(forColumn: "contentBytes") > 0)
		let decompressed = ContentHTMLCompression.decompressAny(rs.object(forColumnName: "contentHTML"))
		#expect(decompressed == "<p>exported body</p>")
	}

	@Test("Overwriting contentHTML clears stale chapterHashesJSON")
	func overwritingContentHTMLClearsStaleChapterHashesJSON() async throws {
		let db = TestFixtures.makeDatabase()
		let item = TestFixtures.makeParsedItem(
			uniqueID: "ch-stale-1",
			feedURL: "https://archiveofourown.org/works/8004",
			title: "Chapter Hash Work",
			contentHTML: "<p>v1 body</p>",
			ao3WorkID: "8004"
		)
		_ = await db.updateAsync(parsedItems: [item], feedID: "feed-1", deleteOlder: false)
		let workID = "ao3-work:8004"

		db.queue.runInDatabaseSync { database in
			_ = database.executeUpdate(
				"UPDATE workContent SET chapterHashesJSON = ? WHERE workID = ?;",
				withArgumentsIn: ["[{\"id\":\"1\",\"hash\":\"old\"}]", workID]
			)
		}

		let replacement = try #require(ContentHTMLCompression.compress("<p>v2 body</p>"))
		let articlesTable = db.articlesTable
		db.queue.runInDatabaseSync { database in
			articlesTable.upsertWorkContentHTML(replacement, forWorkID: workID, preserveExisting: false, in: database)
		}

		let storedHashes: String? = db.queue.runInDatabaseSyncResult { database in
			guard let rs = database.executeQuery("SELECT chapterHashesJSON FROM workContent WHERE workID = ?;", withArgumentsIn: [workID]), rs.next() else {
				return "missing"
			}
			defer { rs.close() }
			return rs.string(forColumn: "chapterHashesJSON")
		}
		#expect(storedHashes == nil)
	}

	@Test("ensureAllColumns recreates dropped v7 fresh-install indexes")
	func ensureAllColumnsRecreatesFreshInstallIndexes() async throws {
		let db = TestFixtures.makeDatabase()
		let expectedIndexes = [
			"workState_read_index",
			"shelfMemberships_workID_index",
			"annotations_articleID_index"
		]

		db.queue.runInDatabaseSync { database in
			for indexName in expectedIndexes {
				_ = database.executeUpdate("DROP INDEX IF EXISTS \(indexName);", withArgumentsIn: [])
			}
			ArticlesDatabase.ensureAllColumns(in: database)
		}

		let recreated: Set<String> = db.queue.runInDatabaseSyncResult { database in
			var names = Set<String>()
			if let rs = database.executeQuery("SELECT name FROM sqlite_master WHERE type = 'index';", withArgumentsIn: []) {
				while rs.next() {
					if let name = rs.string(forColumnIndex: 0) {
						names.insert(name)
					}
				}
				rs.close()
			}
			return names
		}

		for indexName in expectedIndexes {
			#expect(recreated.contains(indexName))
		}
	}
}
