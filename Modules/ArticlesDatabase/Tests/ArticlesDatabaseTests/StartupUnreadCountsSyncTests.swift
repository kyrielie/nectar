//
//  StartupUnreadCountsSyncTests.swift
//  ArticlesDatabaseTests
//

import Foundation
import Testing
import RSParser
import Articles
@testable import ArticlesDatabase

@MainActor
@Suite struct StartupUnreadCountsSyncTests {

	@Test func fetchAllUnreadCountsSyncMatchesAsyncForPopulatedShelves() async {
		let db = TestFixtures.makeDatabase()
		let feedA = "https://example.com/shelf-a.json"
		let feedB = "https://example.com/shelf-b.json"

		let itemA1 = TestFixtures.makeParsedItem(uniqueID: "a-1", feedURL: feedA)
		let itemA2 = TestFixtures.makeParsedItem(uniqueID: "a-2", feedURL: feedA)
		let itemB1 = TestFixtures.makeParsedItem(uniqueID: "b-1", feedURL: feedB)

		_ = await db.updateAsync(parsedItems: [itemA1, itemA2], feedID: feedA, deleteOlder: false)
		_ = await db.updateAsync(parsedItems: [itemB1], feedID: feedB, deleteOlder: false)

		let syncCounts = db.fetchAllUnreadCountsSync()
		let asyncCounts = await db.fetchAllUnreadCountsAsync()

		#expect(syncCounts == asyncCounts)
		#expect(syncCounts?[feedA] == 2)
		#expect(syncCounts?[feedB] == 1)
	}
}
