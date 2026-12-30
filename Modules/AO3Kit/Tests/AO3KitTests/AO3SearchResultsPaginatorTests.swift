//
//  AO3SearchResultsPaginatorTests.swift
//  AO3KitTests
//
//  Unit tests for AO3SearchResultsPaginator: gap-filling nextPageToFetch,
//  validate(page:against:), out-of-range network skip, and fetchSpecificPage
//  page-1 discovery before targeting an arbitrary page.
//

import XCTest
import Articles
import RSParser
import RSWeb
@testable import AO3Kit

@MainActor private final class MockSearchFeed: AO3SearchFeedPageTracking {
	let feedID: String
	let url: String
	var ao3SearchFetchedPages: Set<Int>?
	var ao3SearchTotalPages: Int?

	init(feedID: String = "feed-1", url: String = "https://archiveofourown.org/tags/Test/works", fetchedPages: Set<Int>? = nil, totalPages: Int? = nil) {
		self.feedID = feedID
		self.url = url
		self.ao3SearchFetchedPages = fetchedPages
		self.ao3SearchTotalPages = totalPages
	}
}

@MainActor private final class MockArticleUpdater: AO3ArticleUpdating {
	var updatedBatches: [(feedID: String, count: Int)] = []
	var notificationCount = 0

	func updateAsync(feedID: String, parsedItems: Set<ParsedItem>, deleteOlder: Bool) async -> ArticleChanges {
		updatedBatches.append((feedID: feedID, count: parsedItems.count))
		return ArticleChanges()
	}

	func sendNotificationAbout(_ articleChanges: ArticleChanges) {
		notificationCount += 1
	}
}

@MainActor final class AO3SearchResultsPaginatorTests: XCTestCase {

	override func setUp() async throws {
		TestingURLProtocol.reset()
		DownloadCache.shared.removeAll()
		for host in AO3Link.recognizedHosts {
			Downloader.shared.clearCooldown(forHost: host)
		}
		AO3SessionStore.clearSession()
		AO3ChallengeSessionStore.clearSession()
	}

	override func tearDown() async throws {
		TestingURLProtocol.reset()
		DownloadCache.shared.removeAll()
		for host in AO3Link.recognizedHosts {
			Downloader.shared.clearCooldown(forHost: host)
		}
		AO3SessionStore.clearSession()
		AO3ChallengeSessionStore.clearSession()
	}

	private func makeListingHTML(totalPages: Int, hasNext: Bool) -> Data {
		let rows = htmlFixtureString("ao3-search-results.html")
		let nextLI = hasNext ? "<li class=\"next\"><a href=\"?page=2\">Next</a></li>" : ""
		let html = "<html><head><title>Test - Works | Archive of Our Own</title></head><body>\(rows)<ol class=\"pagination\"><li><a href=\"?page=1\">1</a></li><li><a href=\"?page=\(totalPages)\">\(totalPages)</a></li>\(nextLI)</ol></body></html>"
		return Data(html.utf8)
	}

	func testNextPageToFetchHandlesEmptyContiguousAndGaps() {
		XCTAssertEqual(AO3SearchResultsPaginator.nextPageToFetch(fetchedPages: []), 1)
		XCTAssertEqual(AO3SearchResultsPaginator.nextPageToFetch(fetchedPages: [1, 2]), 3)
		XCTAssertEqual(AO3SearchResultsPaginator.nextPageToFetch(fetchedPages: [1, 3]), 2)
		XCTAssertEqual(AO3SearchResultsPaginator.nextPageToFetch(fetchedPages: [2, 3]), 1)
	}

	func testValidateAgainstKnownAndUnknownTotalPages() {
		let unknownFeed = MockSearchFeed(totalPages: nil)
		XCTAssertEqual(AO3SearchResultsPaginator.validate(page: 10, against: unknownFeed), .valid)

		let knownFeed = MockSearchFeed(totalPages: 5)
		XCTAssertEqual(AO3SearchResultsPaginator.validate(page: 1, against: knownFeed), .valid)
		XCTAssertEqual(AO3SearchResultsPaginator.validate(page: 5, against: knownFeed), .valid)
		XCTAssertEqual(AO3SearchResultsPaginator.validate(page: 6, against: knownFeed), .outOfRange(totalPages: 5))
	}

	func testFetchSpecificPageWithKnownTotalOutOfRangeSkipsNetwork() async {
		let feed = MockSearchFeed(fetchedPages: [1], totalPages: 3)
		let account = MockArticleUpdater()

		let outcome = await AO3SearchResultsPaginator.fetchSpecificPage(4, for: feed, account: account)

		guard case .noResults = outcome else {
			XCTFail("Expected .noResults for out-of-range page, got \(outcome)")
			return
		}
		XCTAssertTrue(TestingURLProtocol.requestedURLs.isEmpty)
		XCTAssertTrue(account.updatedBatches.isEmpty)
	}

	func testFetchSpecificPageWithKnownTotalInRangeFetchesTargetAndAdvancesFetchedPages() async {
		let feed = MockSearchFeed(fetchedPages: [1], totalPages: 5)
		let account = MockArticleUpdater()
		TestingURLProtocol.responses["/tags/Test/works?page=3"] = TestingURLProtocol.Response(
			statusCode: 200,
			data: makeListingHTML(totalPages: 5, hasNext: true)
		)

		let outcome = await AO3SearchResultsPaginator.fetchSpecificPage(3, for: feed, account: account)

		guard case .loaded(let newWorkCount, let hasNextPage) = outcome else {
			XCTFail("Expected .loaded, got \(outcome)")
			return
		}
		XCTAssertEqual(newWorkCount, 2)
		XCTAssertTrue(hasNextPage)
		XCTAssertEqual(feed.ao3SearchFetchedPages, [1, 3])
		XCTAssertEqual(account.updatedBatches.count, 1)
		XCTAssertEqual(account.notificationCount, 1)
		XCTAssertEqual(TestingURLProtocol.requestedURLs.map(\.absoluteString), ["https://archiveofourown.org/tags/Test/works?page=3"])
	}

	func testFetchSpecificPageWithUnknownTotalFetchesPage1FirstThenTargetPage() async {
		let feed = MockSearchFeed(fetchedPages: nil, totalPages: nil)
		let account = MockArticleUpdater()
		let page1Data = makeListingHTML(totalPages: 5, hasNext: true)
		let page3Data = makeListingHTML(totalPages: 5, hasNext: true)
		TestingURLProtocol.requestHandler = { request in
			if request.url?.query?.contains("page=3") == true {
				return TestingURLProtocol.Response(statusCode: 200, data: page3Data)
			}
			return TestingURLProtocol.Response(statusCode: 200, data: page1Data)
		}

		let outcome = await AO3SearchResultsPaginator.fetchSpecificPage(3, for: feed, account: account)

		guard case .loaded(let newWorkCount, _) = outcome else {
			XCTFail("Expected .loaded, got \(outcome)")
			return
		}
		XCTAssertEqual(newWorkCount, 2)
		XCTAssertEqual(feed.ao3SearchTotalPages, 5)
		XCTAssertEqual(feed.ao3SearchFetchedPages, [1, 3])
		XCTAssertEqual(TestingURLProtocol.requestedURLs.map(\.absoluteString), [
			"https://archiveofourown.org/tags/Test/works",
			"https://archiveofourown.org/tags/Test/works?page=3"
		])
	}

	func testFetchSpecificPageWithUnknownTotalReturnsNoResultsWhenPageExceedsDiscoveredTotal() async {
		let feed = MockSearchFeed(fetchedPages: nil, totalPages: nil)
		let account = MockArticleUpdater()
		TestingURLProtocol.responses["/tags/Test/works"] = TestingURLProtocol.Response(
			statusCode: 200,
			data: makeListingHTML(totalPages: 2, hasNext: true)
		)

		let outcome = await AO3SearchResultsPaginator.fetchSpecificPage(4, for: feed, account: account)

		guard case .noResults = outcome else {
			XCTFail("Expected .noResults when page 4 exceeds discovered total of 2, got \(outcome)")
			return
		}
		XCTAssertEqual(feed.ao3SearchTotalPages, 2)
		XCTAssertEqual(feed.ao3SearchFetchedPages, [1])
		XCTAssertEqual(TestingURLProtocol.requestedURLs.map(\.absoluteString), [
			"https://archiveofourown.org/tags/Test/works"
		])
	}

	func testLoadNextPageFillsFirstGap() async {
		let feed = MockSearchFeed(fetchedPages: [1, 3], totalPages: 5)
		let account = MockArticleUpdater()
		TestingURLProtocol.responses["/tags/Test/works?page=2"] = TestingURLProtocol.Response(
			statusCode: 200,
			data: makeListingHTML(totalPages: 5, hasNext: true)
		)

		let outcome = await AO3SearchResultsPaginator.loadNextPage(for: feed, account: account)

		guard case .loaded(let newWorkCount, _) = outcome else {
			XCTFail("Expected .loaded, got \(outcome)")
			return
		}
		XCTAssertEqual(newWorkCount, 2)
		XCTAssertEqual(feed.ao3SearchFetchedPages, [1, 2, 3])
		XCTAssertEqual(TestingURLProtocol.requestedURLs.map(\.absoluteString), [
			"https://archiveofourown.org/tags/Test/works?page=2"
		])
	}

	func testNetworkErrorOutcomeMapsToNetworkFailureInsteadOfNoResults() {
		let outcome = AO3SearchResultsPaginator.PageOutcome.networkError("The Internet connection appears to be offline.")
		XCTAssertEqual(outcome.failure, .network("The Internet connection appears to be offline."))
		XCTAssertEqual(outcome.failure?.localizedMessage, "The Internet connection appears to be offline.")
	}

	func testRefreshFirstPageStripsStoredPageParameter() async {
		let feed = MockSearchFeed(url: "https://archiveofourown.org/tags/Test/works?page=3", fetchedPages: [], totalPages: nil)
		let account = MockArticleUpdater()
		TestingURLProtocol.responses["/tags/Test/works"] = TestingURLProtocol.Response(
			statusCode: 200,
			data: makeListingHTML(totalPages: 5, hasNext: true)
		)

		let outcome = await AO3SearchResultsPaginator.refreshFirstPage(for: feed, account: account)

		guard case .loaded = outcome else {
			XCTFail("Expected .loaded, got \(outcome)")
			return
		}
		XCTAssertEqual(TestingURLProtocol.requestedURLs.map(\.absoluteString), [
			"https://archiveofourown.org/tags/Test/works"
		])
	}
}
