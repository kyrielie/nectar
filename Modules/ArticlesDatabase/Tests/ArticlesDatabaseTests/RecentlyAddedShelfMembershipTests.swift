//
//  RecentlyAddedShelfMembershipTests.swift
//  ArticlesDatabaseTests
//
//  Schema v6 has no `dateArrived` column: Recently Added and the SQL
//  effective-date fallback key off shelfMemberships.dateAdded. A query that
//  still names `dateArrived` fails to prepare and returns an empty set.
//

import Testing
import Foundation
import RSParser
import Articles
@testable import ArticlesDatabase

@Suite("Recently Added and effective-date SQL use shelfMemberships.dateAdded")
@MainActor
struct RecentlyAddedShelfMembershipTests {

	private func makeSeededDatabase() async -> ArticlesDatabase {
		let db = TestFixtures.makeDatabase()
		let a1 = TestFixtures.makeParsedItem(uniqueID: "a1", feedURL: "https://example.com/a", title: "A One")
		let a2 = TestFixtures.makeParsedItem(uniqueID: "a2", feedURL: "https://example.com/a", title: "A Two")
		let b1 = TestFixtures.makeParsedItem(uniqueID: "b1", feedURL: "https://example.com/b", title: "B One")
		_ = await db.updateAsync(parsedItems: [a1, a2], feedID: "feed-a", deleteOlder: false)
		_ = await db.updateAsync(parsedItems: [b1], feedID: "feed-b", deleteOlder: false)
		return db
	}

	@Test("recently added returns freshly added works of the requested feed only")
	func recentlyAddedIsScopedToTheRequestedFeed() async {
		let db = await makeSeededDatabase()
		let a = await db.fetchTodayArticlesAsync(feedIDs: ["feed-a"])
		#expect(Set(a.map(\.title)) == ["A One", "A Two"])

		let both = await db.fetchTodayArticlesAsync(feedIDs: ["feed-a", "feed-b"])
		#expect(both.count == 3)

		let none = await db.fetchTodayArticlesAsync(feedIDs: ["feed-unknown"])
		#expect(none.isEmpty)
	}

	@Test("recently added honors the limit")
	func recentlyAddedHonorsTheLimit() async {
		let db = await makeSeededDatabase()
		let limited = await db.fetchTodayArticlesAsync(feedIDs: ["feed-a", "feed-b"], limit: 2)
		#expect(limited.count == 2)
	}

	// Items from makeParsedItem carry no datePublished/dateModified, so ordering
	// by logicalDatePublishedSQL exercises the dateAdded fallback.
	@Test("limit-bounded unread fetch resolves the effective-date fallback")
	func unreadFetchWithLimitUsesEffectiveDateFallback() async {
		let db = await makeSeededDatabase()
		let unread = await db.fetchUnreadArticlesAsync(feedIDs: ["feed-a"], limit: 5)
		#expect(Set(unread.map(\.title)) == ["A One", "A Two"])
	}
}
