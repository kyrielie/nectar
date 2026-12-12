//
//  LazyBodyLoadingAndCacheIsolationTests.swift
//  ArticlesDatabaseTests
//
//  Verifies Pass 11 lazy body loading on timeline/search fetches, cache isolation
//  between metadata-only and full-body Article entries, hasContent/hasPendingUpdate
//  flags, and non-destructive feed refresh diffing.
//

import Testing
import Foundation
import RSParser
import Articles
@testable import ArticlesDatabase

@Suite("Lazy body loading and cache isolation")
@MainActor
struct LazyBodyLoadingAndCacheIsolationTests {

	@Test("timeline fetch omits contentHTML while reporting hasContent and never poisons full-body fetch")
	func metadataFetchDoesNotPoisonFullBodyFetch() async throws {
		let path = NSTemporaryDirectory() + "lazy-body-cold-cache-\(UUID().uuidString).sqlite3"
		defer { try? FileManager.default.removeItem(atPath: path) }

		let workID = TestFixtures.workID(feedID: "feed-1", uniqueID: "lazy-1", ao3WorkID: "9101")
		do {
			let seedDB = ArticlesDatabase(databaseFilePath: path, accountID: "test-account", retentionStyle: .feedBased)
			let item = TestFixtures.makeParsedItem(
				uniqueID: "lazy-1",
				feedURL: "https://example.com/feed",
				title: "Downloaded Work",
				contentHTML: "<p>Full chapter HTML</p>",
				summary: "Short summary",
				ao3WorkID: "9101"
			)
			_ = await seedDB.updateAsync(parsedItems: [item], feedID: "feed-1", deleteOlder: false)
		}

		// Cold-cache reopen so the timeline fetch executes SQL without hitting the write-warmed cache.
		let db = ArticlesDatabase(databaseFilePath: path, accountID: "test-account", retentionStyle: .feedBased)

		// Timeline fetch is metadata-only.
		let timelineArticles = await db.fetchArticlesAsync(feedID: "feed-1")
		let timelineArticle = try #require(timelineArticles.first)
		#expect(timelineArticle.isBodyLoaded == false)
		#expect(timelineArticle.contentHTML == nil)
		#expect(timelineArticle.hasContent == true)
		#expect(timelineArticle.hasPendingUpdate == false)
		#expect(timelineArticle.summary == "Short summary")

		// Subsequent full-body fetch by articleID must bypass the metadata-only cache entry.
		let fullArticles = await db.fetchArticlesAsync(articleIDs: [workID])
		let fullArticle = try #require(fullArticles.first)
		#expect(fullArticle.isBodyLoaded == true)
		#expect(fullArticle.contentHTML == "<p>Full chapter HTML</p>")
		#expect(fullArticle.hasContent == true)
	}

	@Test("hasPendingUpdate stays accurate on metadata-only timeline fetches")
	func hasPendingUpdateExposedOnMetadataFetch() async throws {
		let db = TestFixtures.makeDatabase()
		let item = TestFixtures.makeParsedItem(
			uniqueID: "lazy-2",
			feedURL: "https://example.com/feed",
			title: "Work With Pending Update",
			contentHTML: "<p>Original body</p>",
			ao3WorkID: "9102"
		)
		_ = await db.updateAsync(parsedItems: [item], feedID: "feed-1", deleteOlder: false)
		let workID = TestFixtures.workID(feedID: "feed-1", uniqueID: "lazy-2", ao3WorkID: "9102")

		await db.setPendingContentUpdateAsync("<p>Shorter pending body</p>", detectedAt: Date(), articleID: workID)

		let timelineArticle = try #require(await db.fetchArticlesAsync(feedID: "feed-1").first)
		#expect(timelineArticle.isBodyLoaded == false)
		#expect(timelineArticle.pendingUpdateContentHTML == nil)
		#expect(timelineArticle.hasPendingUpdate == true)

		await db.resolvePendingContentUpdateAsync(articleID: workID, accept: false)
		let afterResolve = try #require(await db.fetchArticlesAsync(feedID: "feed-1").first)
		#expect(afterResolve.hasPendingUpdate == false)
		#expect(afterResolve.hasContent == true)
	}

	@Test("ordinary feed refresh with nil contentHTML preserves workContent body")
	func feedRefreshPreservesWorkContent() async throws {
		let db = TestFixtures.makeDatabase()
		let initial = TestFixtures.makeParsedItem(
			uniqueID: "lazy-3",
			feedURL: "https://example.com/feed",
			title: "Refreshed Work",
			contentHTML: "<p>Downloaded body</p>",
			wordCount: 5000,
			ao3WorkID: "9103"
		)
		_ = await db.updateAsync(parsedItems: [initial], feedID: "feed-1", deleteOlder: false)
		let workID = TestFixtures.workID(feedID: "feed-1", uniqueID: "lazy-3", ao3WorkID: "9103")

		let refreshStub = TestFixtures.makeParsedItem(
			uniqueID: "lazy-3",
			feedURL: "https://example.com/feed",
			title: "Refreshed Work",
			contentHTML: nil,
			wordCount: 5200,
			ao3WorkID: "9103"
		)
		_ = await db.updateAsync(parsedItems: [refreshStub], feedID: "feed-1", deleteOlder: false)

		let fullArticle = try #require(await db.fetchArticlesAsync(articleIDs: [workID]).first)
		#expect(fullArticle.contentHTML == "<p>Downloaded body</p>")
		#expect(fullArticle.wordCount == 5200)
	}

	@Test("BoundedArticleCache requires loaded body when requireBody is true and does not downgrade")
	func boundedCacheIsolatesMetadataAndFullBodyEntries() {
		var cache = BoundedArticleCache(maxEntries: 10, maxContentBytes: 1024 * 1024)
		let key = ArticlesTable.ArticleCacheKey(workID: "w1", feedID: "feed")
		let status = ArticleStatus(articleID: "w1", read: false, starred: false, dateArrived: Date())

		let metadataOnly = Article(
			accountID: "acct", articleID: "w1", feedID: "feed", uniqueID: "w1",
			title: "Work", contentHTML: nil, contentText: nil, markdown: nil,
			url: nil, externalURL: nil, summary: nil, imageURL: nil,
			datePublished: nil, dateModified: nil, authors: nil,
			hasContent: true, hasPendingUpdate: false, isBodyLoaded: false,
			status: status
		)
		let fullBody = Article(
			accountID: "acct", articleID: "w1", feedID: "feed", uniqueID: "w1",
			title: "Work", contentHTML: "<p>body</p>", contentText: nil, markdown: nil,
			url: nil, externalURL: nil, summary: nil, imageURL: nil,
			datePublished: nil, dateModified: nil, authors: nil,
			hasContent: true, hasPendingUpdate: false, isBodyLoaded: true,
			status: status
		)

		cache.insert(metadataOnly, for: key)
		#expect(cache.value(for: key, requireBody: false) != nil)
		#expect(cache.value(for: key, requireBody: true) == nil)

		cache.insert(fullBody, for: key)
		#expect(cache.value(for: key, requireBody: true)?.contentHTML == "<p>body</p>")

		// Re-inserting a metadata-only entry must not downgrade the cached full body.
		cache.insert(metadataOnly, for: key)
		#expect(cache.value(for: key, requireBody: true)?.contentHTML == "<p>body</p>")
	}
}
