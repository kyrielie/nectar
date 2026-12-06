//
//  FeedScopedSearchShelfMembershipTests.swift
//  ArticlesDatabaseTests
//
//  Feed-scoped full-text search must scope through shelfMemberships under
//  Schema v6 (`works` has no feedID column, and there is no `articles` table).
//

import Testing
import Foundation
import RSParser
import Articles
@testable import ArticlesDatabase

@Suite("Feed-scoped search via shelfMemberships")
@MainActor
struct FeedScopedSearchShelfMembershipTests {

	@Test("search scoped to one feed returns only that feed's matches")
	func searchIsScopedToTheRequestedFeed() async throws {
		let db = TestFixtures.makeDatabase()
		let inFeedA = TestFixtures.makeParsedItem(uniqueID: "a1", feedURL: "https://example.com/a", title: "Zephyr Chronicle")
		let inFeedB = TestFixtures.makeParsedItem(uniqueID: "b1", feedURL: "https://example.com/b", title: "Zephyr Almanac")
		_ = await db.updateAsync(parsedItems: [inFeedA], feedID: "feed-a", deleteOlder: false)
		_ = await db.updateAsync(parsedItems: [inFeedB], feedID: "feed-b", deleteOlder: false)

		let aOnly = await db.fetchArticlesMatchingAsync(searchString: "Zephyr", feedIDs: ["feed-a"])
		#expect(aOnly.map(\.title) == ["Zephyr Chronicle"])

		let both = await db.fetchArticlesMatchingAsync(searchString: "Zephyr", feedIDs: ["feed-a", "feed-b"])
		#expect(both.count == 2)

		let none = await db.fetchArticlesMatchingAsync(searchString: "Zephyr", feedIDs: ["feed-unknown"])
		#expect(none.isEmpty)
	}
}
