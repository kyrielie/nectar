//
//  ScrollPositionSyncTests.swift
//  ArticlesDatabaseTests
//

import Foundation
import Testing
import RSParser
import Articles
@testable import ArticlesDatabase

@MainActor
@Suite struct ScrollPositionSyncTests {

	@Test func fetchScrollPositionSyncMatchesAsyncAndSharesBookKey() async {
		let db = TestFixtures.makeDatabase()
		let itemA = TestFixtures.makeParsedItem(
			uniqueID: "work-101-feed-a",
			feedURL: "https://example.com/feed-a.json",
			ao3WorkID: "101"
		)
		let itemB = TestFixtures.makeParsedItem(
			uniqueID: "work-101-feed-b",
			feedURL: "https://example.com/feed-b.json",
			ao3WorkID: "101"
		)
		_ = await db.updateAsync(parsedItems: [itemA], feedID: itemA.feedURL, deleteOlder: false)
		_ = await db.updateAsync(parsedItems: [itemB], feedID: itemB.feedURL, deleteOlder: false)

		let articleIDA = itemA.articleID(feedID: itemA.feedURL)
		let articleIDB = itemB.articleID(feedID: itemB.feedURL)

		#expect(db.fetchScrollPositionSync(articleID: articleIDA) == 0)

		await db.saveScrollPositionAsync(1425.0, articleID: articleIDA)

		let asyncValue = await db.fetchScrollPositionAsync(articleID: articleIDA)
		#expect(db.fetchScrollPositionSync(articleID: articleIDA) == asyncValue)
		#expect(db.fetchScrollPositionSync(articleID: articleIDA) == 1425.0)
		// Sibling copy with the same bookKey resolves the shared scroll position synchronously.
		#expect(db.fetchScrollPositionSync(articleID: articleIDB) == 1425.0)
	}
}
