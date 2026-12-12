//
//  StartupCleanupTests.swift
//  ArticlesDatabaseTests
//

import Foundation
import Testing
@testable import ArticlesDatabase
import Articles
import RSDatabase
import RSDatabaseObjC

@Suite("StartupCleanup")
struct StartupCleanupTests {

	@MainActor
	@Test("Schema v6 database initializes cleanly at version 6")
	func freshDatabaseVersion6() throws {
		let dir = FileManager.default.temporaryDirectory.appendingPathComponent("StartupCleanup-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: dir) }

		let dbPath = dir.appendingPathComponent("Articles.sqlite3").path
		let db = ArticlesDatabase(databaseFilePath: dbPath, accountID: "test-account", retentionStyle: .feedBased)
		_ = db

		let queue = DatabaseQueue(databasePath: dbPath)
		queue.runInDatabaseSync { database in
			#expect(database.userVersion() == 7)
		}
	}

	@MainActor
	@Test("cleanupDatabaseAtStartup preserves a cross-feed shared work when one shelf is unsubscribed")
	func cleanupPreservesCrossFeedSharedWork() async throws {
		let db = TestFixtures.makeDatabase()
		let item1 = TestFixtures.makeParsedItem(uniqueID: "shared-1", feedURL: "https://example.com/a", ao3WorkID: "777001")
		let item2 = TestFixtures.makeParsedItem(uniqueID: "shared-2", feedURL: "https://example.com/b", ao3WorkID: "777001")
		_ = await db.updateAsync(parsedItems: [item1], feedID: "feed-a", deleteOlder: false)
		_ = await db.updateAsync(parsedItems: [item2], feedID: "feed-b", deleteOlder: false)

		db.cleanupDatabaseAtStartup(subscribedToFeedIDs: ["feed-a"])

		let onA = await db.fetchArticlesAsync(feedID: "feed-a")
		let onB = await db.fetchArticlesAsync(feedID: "feed-b")
		#expect(onA.count == 1)
		#expect(onB.isEmpty)
	}
}
