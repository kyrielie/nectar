//
//  ArticleCountsShelfMembershipTests.swift
//  ArticlesDatabaseTests
//
//  The synchronous count helpers (`fetchReadArticlesCount`, `fetchStarredArticlesCount`,
//  `fetchLovedArticlesCount`, and `articleCounts` behind `fetchArticleCountsAsync`) must
//  scope feeds through `shelfMemberships`: `works` has no `feedID` column under Schema v6,
//  and a work on two requested shelves counts once.
//

import Testing
import Foundation
import Articles
@testable import ArticlesDatabase

@Suite("Article counts via shelfMemberships")
@MainActor
struct ArticleCountsShelfMembershipTests {

	private static let feedA = "feed-a"
	private static let feedB = "feed-b"

	/// Inserts four works into `feedA` (titles "read", "starred", "loved", "plain"), sets an
	/// explicit baseline of unread/unstarred/unloved, then flags one work per state.
	private func makeSeededDatabase() async throws -> ArticlesDatabase {
		let db = TestFixtures.makeDatabase()
		let items = ["read", "starred", "loved", "plain"].map {
			TestFixtures.makeParsedItem(uniqueID: $0, feedURL: "https://example.com/a", title: $0)
		}
		_ = await db.updateAsync(parsedItems: Set(items), feedID: Self.feedA, deleteOlder: false)

		let fetched = await db.fetchArticlesAsync(feedID: Self.feedA)
		let idsByTitle = Dictionary(uniqueKeysWithValues: fetched.map { ($0.title ?? "", $0.articleID) })
		try #require(idsByTitle.count == 4, "expected four works in \(Self.feedA)")

		let allIDs = Set(idsByTitle.values)
		_ = await db.markAsync(articleIDs: allIDs, statusKey: .read, flag: false)
		_ = await db.markAsync(articleIDs: allIDs, statusKey: .starred, flag: false)
		_ = await db.markAsync(articleIDs: allIDs, statusKey: .loved, flag: false)

		let readID = try #require(idsByTitle["read"])
		let starredID = try #require(idsByTitle["starred"])
		let lovedID = try #require(idsByTitle["loved"])
		_ = await db.markAsync(articleIDs: [readID], statusKey: .read, flag: true)
		_ = await db.markAsync(articleIDs: [starredID], statusKey: .starred, flag: true)
		_ = await db.markAsync(articleIDs: [lovedID], statusKey: .loved, flag: true)
		return db
	}

	@Test("sync read/starred/loved counts are non-zero and scoped to the requested shelf")
	func syncCountsReflectFlaggedWorks() async throws {
		let db = try await makeSeededDatabase()
		let feedIDs: Set<String> = [Self.feedA]

		#expect(db.fetchReadArticlesCount(feedIDs: feedIDs) == 1)
		#expect(db.fetchStarredArticlesCount(feedIDs: feedIDs) == 1)
		#expect(db.fetchLovedArticlesCount(feedIDs: feedIDs) == 1)

		let otherShelf: Set<String> = [Self.feedB]
		#expect(db.fetchReadArticlesCount(feedIDs: otherShelf) == 0)
		#expect(db.fetchStarredArticlesCount(feedIDs: otherShelf) == 0)
		#expect(db.fetchLovedArticlesCount(feedIDs: otherShelf) == 0)

		#expect(db.fetchReadArticlesCount(feedIDs: []) == 0)
	}

	@Test("fetchArticleCountsAsync reports total, unread, and starred for a shelf")
	func aggregateCountsReflectFlaggedWorks() async throws {
		let db = try await makeSeededDatabase()

		let counts = await db.fetchArticleCountsAsync(feedIDs: [Self.feedA])
		#expect(counts.totalCount == 4)
		#expect(counts.unreadCount == 3)
		#expect(counts.starredCount == 1)

		let empty = await db.fetchArticleCountsAsync(feedIDs: [Self.feedB])
		#expect(empty.totalCount == 0)
		#expect(empty.unreadCount == 0)
		#expect(empty.starredCount == 0)
	}

	@Test("a work on two requested shelves is counted once")
	func sharedWorkCountsOnce() async throws {
		let db = TestFixtures.makeDatabase()
		_ = await db.updateAsync(
			parsedItems: [TestFixtures.makeParsedItem(uniqueID: "shared", feedURL: "https://example.com/a", title: "shared")],
			feedID: Self.feedA,
			deleteOlder: false
		)
		let fetchedWorks = await db.fetchArticlesAsync(feedID: Self.feedA)
		let work = try #require(fetchedWorks.first)
		_ = await db.markAsync(articleIDs: [work.articleID], statusKey: .read, flag: true)
		_ = await db.markAsync(articleIDs: [work.articleID], statusKey: .starred, flag: true)
		_ = await db.markAsync(articleIDs: [work.articleID], statusKey: .loved, flag: true)
		await db.addMembership(workID: work.articleID, toFeedID: Self.feedB)

		let bothShelves: Set<String> = [Self.feedA, Self.feedB]
		#expect(db.fetchReadArticlesCount(feedIDs: bothShelves) == 1)
		#expect(db.fetchStarredArticlesCount(feedIDs: bothShelves) == 1)
		#expect(db.fetchLovedArticlesCount(feedIDs: bothShelves) == 1)

		let counts = await db.fetchArticleCountsAsync(feedIDs: bothShelves)
		#expect(counts.totalCount == 1)
		#expect(counts.starredCount == 1)

		// The second shelf alone also sees the work.
		#expect(db.fetchReadArticlesCount(feedIDs: [Self.feedB]) == 1)
	}
}
