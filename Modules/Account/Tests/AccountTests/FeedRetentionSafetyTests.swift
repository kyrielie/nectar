//
//  FeedRetentionSafetyTests.swift
//  AccountTests
//

import XCTest
import RSParser
import Articles
import ArticlesDatabase
import RSDatabaseObjC
@testable import Account

@MainActor final class FeedRetentionSafetyTests: XCTestCase {

	private var account: Account!

	override func setUp() async throws {
		account = TestAccountManager.shared.createAccount(type: .onMyMac)
	}

	override func tearDown() async throws {
		TestAccountManager.shared.deleteAccount(account)
		account = nil
	}

	func testAmbrosiaFeedPreservesOlderArticlesOnFullRefresh() async throws {
		let feedURL = "http://localhost:8080/feed/index.json"
		let feed = account.createFeed(with: "Test Feed", url: feedURL, feedID: feedURL, homePageURL: nil)
		account.addFeedToTreeAtTopLevel(feed)
		let oldDate = Date().addingTimeInterval(-60 * 60 * 24 * 45)

		let initialItem = makeParsedItem(
			feedURL: feedURL,
			uniqueID: "work-1",
			url: "https://archiveofourown.org/works/111",
			title: "Kept Ambrosia Work",
			datePublished: oldDate,
			isAmbrosiaItem: true,
			ao3WorkID: "111"
		)
		let replacementItem = makeParsedItem(
			feedURL: feedURL,
			uniqueID: "work-2",
			url: "https://archiveofourown.org/works/222",
			title: "Newer Ambrosia Work",
			datePublished: Date(),
			isAmbrosiaItem: true,
			ao3WorkID: "222"
		)

		_ = await account.updateAsync(
			feed: feed,
			parsedFeed: makeParsedFeed(url: feedURL, items: [initialItem]),
			isPartial: false
		)
		try backdateAllStatuses(to: oldDate)

		_ = await account.updateAsync(
			feed: feed,
			parsedFeed: makeParsedFeed(url: feedURL, items: [replacementItem]),
			isPartial: false
		)

		let articles = await account.fetchArticlesAsync(.feed(feed))
		let uniqueIDs = Set(articles.map(\.uniqueID))
		XCTAssertTrue(uniqueIDs.contains("work-1"), "Ambrosia feeds must never delete older articles missing from a later full refresh")
		XCTAssertTrue(uniqueIDs.contains("work-2"))
	}

	func testAO3FeedPreservesOlderArticlesOnFullRefresh() async throws {
		let feedURL = "https://archiveofourown.org/tags/Testing/feed.atom"
		let feed = account.createFeed(with: "Test Feed", url: feedURL, feedID: feedURL, homePageURL: nil)
		account.addFeedToTreeAtTopLevel(feed)
		let oldDate = Date().addingTimeInterval(-60 * 60 * 24 * 45)

		let initialItem = makeParsedItem(
			feedURL: feedURL,
			uniqueID: "ao3-1",
			url: "https://archiveofourown.org/works/333",
			title: "Old AO3 Work",
			datePublished: oldDate,
			isAmbrosiaItem: false,
			ao3WorkID: nil
		)
		let replacementItem = makeParsedItem(
			feedURL: feedURL,
			uniqueID: "ao3-2",
			url: "https://archiveofourown.org/works/444",
			title: "New AO3 Work",
			datePublished: Date(),
			isAmbrosiaItem: false,
			ao3WorkID: nil
		)

		_ = await account.updateAsync(
			feed: feed,
			parsedFeed: makeParsedFeed(url: feedURL, items: [initialItem]),
			isPartial: false
		)
		try backdateAllStatuses(to: oldDate)

		_ = await account.updateAsync(
			feed: feed,
			parsedFeed: makeParsedFeed(url: feedURL, items: [replacementItem]),
			isPartial: false
		)

		let articles = await account.fetchArticlesAsync(.feed(feed))
		let uniqueIDs = Set(articles.map(\.uniqueID))
		XCTAssertTrue(uniqueIDs.contains("ao3-1"), "AO3 feeds must never delete older articles missing from a later full refresh")
		XCTAssertTrue(uniqueIDs.contains("ao3-2"))
	}

	func testStandardRSSFeedStillDeletesOlderArticlesOnFullRefresh() async throws {
		let feedURL = "https://example.com/feed.xml"
		let feed = account.createFeed(with: "Test Feed", url: feedURL, feedID: feedURL, homePageURL: nil)
		account.addFeedToTreeAtTopLevel(feed)
		let oldDate = Date().addingTimeInterval(-60 * 60 * 24 * 45)

		let initialItem = makeParsedItem(
			feedURL: feedURL,
			uniqueID: "rss-1",
			url: "https://example.com/posts/1",
			title: "Old Blog Post",
			datePublished: oldDate,
			isAmbrosiaItem: false,
			ao3WorkID: nil
		)
		let replacementItem = makeParsedItem(
			feedURL: feedURL,
			uniqueID: "rss-2",
			url: "https://example.com/posts/2",
			title: "New Blog Post",
			datePublished: Date(),
			isAmbrosiaItem: false,
			ao3WorkID: nil
		)

		_ = await account.updateAsync(
			feed: feed,
			parsedFeed: makeParsedFeed(url: feedURL, items: [initialItem]),
			isPartial: false
		)
		try backdateAllStatuses(to: oldDate)

		let replacementFeed = makeParsedFeed(url: feedURL, items: [replacementItem])
		XCTAssertFalse(Account.shouldPreserveAllArticles(feed: feed, parsedFeed: replacementFeed))

		_ = await account.updateAsync(
			feed: feed,
			parsedFeed: replacementFeed,
			isPartial: false
		)

		let articles = await account.fetchArticlesAsync(.feed(feed))
		let uniqueIDs = Set(articles.map(\.uniqueID))
		XCTAssertFalse(uniqueIDs.contains("rss-1"), "Ordinary RSS/Atom feeds should still prune >30-day-old items missing from a full refresh")
		XCTAssertTrue(uniqueIDs.contains("rss-2"))
	}

	func testStarredOldWorkSurvivesStandardRSSPrune() async throws {
		let feedURL = "https://example.com/feed.xml"
		let feed = account.createFeed(with: "Test Feed", url: feedURL, feedID: feedURL, homePageURL: nil)
		account.addFeedToTreeAtTopLevel(feed)
		let oldDate = Date().addingTimeInterval(-60 * 60 * 24 * 45)

		let starredOldItem = makeParsedItem(
			feedURL: feedURL,
			uniqueID: "rss-starred-old",
			url: "https://example.com/posts/starred",
			title: "Starred Old Post",
			datePublished: oldDate,
			isAmbrosiaItem: false,
			ao3WorkID: nil
		)
		let replacementItem = makeParsedItem(
			feedURL: feedURL,
			uniqueID: "rss-new",
			url: "https://example.com/posts/new",
			title: "New Blog Post",
			datePublished: Date(),
			isAmbrosiaItem: false,
			ao3WorkID: nil
		)

		_ = await account.updateAsync(
			feed: feed,
			parsedFeed: makeParsedFeed(url: feedURL, items: [starredOldItem]),
			isPartial: false
		)
		let fetchedBefore = await account.fetchArticlesAsync(.feed(feed))
		let starredArticle = try XCTUnwrap(fetchedBefore.first(where: { $0.uniqueID == "rss-starred-old" }))
		_ = await account.database.markAsync(articleIDs: [starredArticle.articleID], statusKey: .starred, flag: true)
		try backdateAllStatuses(to: oldDate)

		_ = await account.updateAsync(
			feed: feed,
			parsedFeed: makeParsedFeed(url: feedURL, items: [replacementItem]),
			isPartial: false
		)

		let articles = await account.fetchArticlesAsync(.feed(feed))
		let uniqueIDs = Set(articles.map(\.uniqueID))
		XCTAssertTrue(uniqueIDs.contains("rss-starred-old"), "Starred works must survive >30-day RSS pruning")
		XCTAssertTrue(uniqueIDs.contains("rss-new"))
	}

	private func backdateAllStatuses(to date: Date) throws {
		let databasePath = (account.dataFolder as NSString).appendingPathComponent("DB.sqlite3")
		let database = try XCTUnwrap(FMDatabase(path: databasePath))
		XCTAssertTrue(database.open(), "could not open test database")
		defer { database.close() }
		XCTAssertTrue(database.executeUpdate("UPDATE shelfMemberships SET dateAdded = ?;", withArgumentsIn: [date]), "failed to backdate shelfMemberships.dateAdded")
		account.database.emptyCaches(clearStatusesCache: true)
	}

	private func makeParsedFeed(url: String, items: Set<ParsedItem>) -> ParsedFeed {
		ParsedFeed(
			type: .jsonFeed,
			title: "Test Feed",
			homePageURL: nil,
			feedURL: url,
			language: nil,
			feedDescription: nil,
			nextURL: nil,
			iconURL: nil,
			faviconURL: nil,
			authors: nil,
			expired: false,
			hubs: nil,
			items: items
		)
	}

	private func makeParsedItem(
		feedURL: String,
		uniqueID: String,
		url: String,
		title: String,
		datePublished: Date,
		isAmbrosiaItem: Bool,
		ao3WorkID: String?
	) -> ParsedItem {
		ParsedItem(
			syncServiceID: nil,
			uniqueID: uniqueID,
			feedURL: feedURL,
			url: url,
			externalURL: url,
			title: title,
			language: nil,
			contentHTML: "<p>Body</p>",
			contentText: "Body",
			markdown: nil,
			summary: nil,
			imageURL: nil,
			bannerImageURL: nil,
			datePublished: datePublished,
			dateModified: nil,
			authors: nil,
			tags: nil,
			attachments: nil,
			isAmbrosiaItem: isAmbrosiaItem,
			ao3WorkID: ao3WorkID
		)
	}
}
