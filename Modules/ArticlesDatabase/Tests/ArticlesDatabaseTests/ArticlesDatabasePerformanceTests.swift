//
//  ArticlesDatabasePerformanceTests.swift
//  ArticlesDatabaseTests
//
//  Synthetic library benchmark measuring shelf fetch, saved search filtering,
//  unread smart-feed SQL queries, and unread mark-all-read fetch on Schema v7.
//

import XCTest
import Foundation
import RSParser
import Articles
@testable import ArticlesDatabase

@MainActor
final class ArticlesDatabasePerformanceTests: XCTestCase {

	private var databasePath: String!
	private var database: ArticlesDatabase!
	private let feedIDs: Set<String> = ["shelf-1", "shelf-2", "shelf-3", "shelf-4", "shelf-5"]

	override func setUp() async throws {
		try await super.setUp()
		databasePath = NSTemporaryDirectory() + "nectar-perf-\(UUID().uuidString).sqlite3"
		let seedDB = ArticlesDatabase(databaseFilePath: databasePath, accountID: "perf-account", retentionStyle: .feedBased)

		// Realistic ~16 KB HTML body per work (compresses into workContent BLOBs).
		let paragraph = "<p>The rain drummed steadily against the library windows while the characters compared notes across three kingdoms and a dozen forgotten archives.</p>"
		let realisticBody = String(repeating: paragraph, count: 110)

		var readIDs: Set<String> = []
		var starredIDs: Set<String> = []
		for shelfIndex in 1...5 {
			let feedID = "shelf-\(shelfIndex)"
			var items: Set<ParsedItem> = []
			for i in 1...100 {
				let workNum = (shelfIndex - 1) * 100 + i
				let uid = "perf-\(workNum)"
				let ao3ID = "\(900_000 + workNum)"
				let fandom = workNum.isMultiple(of: 2) ? "Fandom Alpha" : "Fandom Beta"
				items.insert(TestFixtures.makeParsedItem(
					uniqueID: uid,
					feedURL: "https://example.com/\(feedID)",
					title: "Synthetic Work \(workNum)",
					contentHTML: realisticBody,
					summary: "Summary for work \(workNum)",
					wordCount: 5_000 + workNum * 250,
					fandoms: [fandom],
					ao3WorkID: ao3ID
				))
				let workID = TestFixtures.workID(feedID: feedID, uniqueID: uid, ao3WorkID: ao3ID)
				if workNum.isMultiple(of: 2) {
					readIDs.insert(workID)
				}
				if workNum.isMultiple(of: 3) {
					starredIDs.insert(workID)
				}
			}
			_ = await seedDB.updateAsync(parsedItems: items, feedID: feedID, deleteOlder: false)
		}
		_ = await seedDB.markAsync(articleIDs: readIDs, statusKey: .read, flag: true)
		_ = await seedDB.markAsync(articleIDs: starredIDs, statusKey: .starred, flag: true)

		// Reopen with a cold BoundedArticleCache so benchmarks measure SQLite fetch cost.
		database = ArticlesDatabase(databaseFilePath: databasePath, accountID: "perf-account", retentionStyle: .feedBased)
	}

	override func tearDown() async throws {
		database = nil
		if let databasePath {
			try? FileManager.default.removeItem(atPath: databasePath)
		}
		try await super.tearDown()
	}

	func testShelfFetchPerformance() {
		measure {
			let articles = database.fetchArticles(feedIDs: feedIDs)
			XCTAssertEqual(articles.count, 500)
		}
	}

	func testMarkAllUnreadFetchPerformance() {
		measure {
			let unread = database.fetchUnreadArticles(feedIDs: feedIDs, limit: nil)
			XCTAssertEqual(unread.count, 250)
		}
	}

	func testSmartFeedUnreadStarredSQLPerformance() {
		let table = database.articlesTable
		let feeds = feedIDs
		measure {
			let unreadStarred = database.queue.runInDatabaseSyncResult { db in
				table.fetchStarredArticles(feeds, nil, unreadOnly: true, db)
			}
			XCTAssertFalse(unreadStarred.isEmpty)
		}
	}

	func testSavedSearchFilterPerformance() {
		let table = database.articlesTable
		let feeds = feedIDs
		let state = LibrarySearchState(
			query: "",
			includedTags: [.fandom: ["Fandom Alpha"]],
			wordsFrom: 20_000
		)
		measure {
			let matches = database.queue.runInDatabaseSyncResult { db in
				table.fetchArticleSearchMatches(for: state, feedIDs: feeds, db)
			}
			XCTAssertFalse(matches.isEmpty)
		}
	}
}
