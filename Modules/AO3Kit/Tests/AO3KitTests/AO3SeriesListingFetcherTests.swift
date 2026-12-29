//
//  AO3SeriesListingFetcherTests.swift
//  AO3KitTests
//
//  Unit tests for AO3SeriesListingFetcher: invalid series ID rejection,
//  page-1 listing and overview extraction, 429 cooldown preservation without
//  anonymous fallback, Cloudflare challenge handling, and signed-in fallback.
//

import XCTest
import RSWeb
@testable import AO3Kit

@MainActor final class AO3SeriesListingFetcherTests: XCTestCase {

	private static let seriesID = "348731"
	private static let seriesURL = URL(string: "https://archiveofourown.org/series/348731")!
	private static let challengeHTML = "<html><head><title>Just a moment...</title></head><body></body></html>"

	override func setUp() async throws {
		TestingURLProtocol.reset()
		DownloadCache.shared.removeAll()
		for host in AO3Link.recognizedHosts {
			Downloader.shared.clearCooldown(forHost: host)
		}
		AO3SessionStore.clearSession()
	}

	override func tearDown() async throws {
		TestingURLProtocol.reset()
		DownloadCache.shared.removeAll()
		for host in AO3Link.recognizedHosts {
			Downloader.shared.clearCooldown(forHost: host)
		}
		AO3SessionStore.clearSession()
	}

	private func storeSession() throws {
		AO3SessionStore.saveSession(cookieHeaderValue: "_otwarchive_session=test")
		try XCTSkipUnless(AO3SessionStore.isSignedIn, "Keychain unavailable in this test environment")
	}

	func testInvalidSeriesIDReturnsUnrecognizedPageWithoutNetwork() async {
		let result = await AO3SeriesListingFetcher.fetchListingPage(ao3SeriesID: "not-a-number", page: 1)

		guard case .failure(.unrecognizedPage) = result else {
			XCTFail("Expected .failure(.unrecognizedPage), got \(result)")
			return
		}
		XCTAssertTrue(TestingURLProtocol.requestedURLs.isEmpty)
	}

	func testFetchSeriesListingPage200ExtractsWorksAndPagination() async {
		let html = htmlFixtureString("ao3-series-listing.html")
		TestingURLProtocol.responses["/series/\(Self.seriesID)"] = TestingURLProtocol.Response(
			statusCode: 200,
			data: Data(html.utf8)
		)

		let outcome = await AO3SeriesListingFetcher.fetchSeriesListingPage(ao3SeriesID: Self.seriesID, page: 1)

		guard case .success(let entries, let hasNextPage, let totalPages) = outcome else {
			XCTFail("Expected .success, got \(outcome)")
			return
		}
		XCTAssertEqual(entries.count, 10)
		XCTAssertEqual(entries.first?.workID, "4436639")
		XCTAssertFalse(hasNextPage)
		XCTAssertNil(totalPages)
	}

	func testFetchSeriesOverview200ExtractsTitleAndWorkCount() async {
		let html = htmlFixtureString("ao3-series-listing.html")
		TestingURLProtocol.responses["/series/\(Self.seriesID)"] = TestingURLProtocol.Response(
			statusCode: 200,
			data: Data(html.utf8)
		)

		let result = await AO3SeriesListingFetcher.fetchSeriesOverview(ao3SeriesID: Self.seriesID)

		guard case .success(let overview) = result else {
			XCTFail("Expected .success, got \(result)")
			return
		}
		XCTAssertEqual(overview.firstPageWorkCount, 10)
		XCTAssertNotNil(overview.title)
		XCTAssertNil(overview.totalPages)
	}

	func test429ReturnsRateLimitedAndPreservesSharedCooldown() async throws {
		TestingURLProtocol.responses["/series/\(Self.seriesID)"] = TestingURLProtocol.Response(
			statusCode: 429,
			headers: ["Retry-After": "90"]
		)

		let outcome = await AO3SeriesListingFetcher.fetchSeriesListingPage(ao3SeriesID: Self.seriesID, page: 1)

		guard case .rateLimited(let until) = outcome else {
			XCTFail("Expected .rateLimited, got \(outcome)")
			return
		}
		let resumeDate = try XCTUnwrap(until)
		XCTAssertEqual(resumeDate.timeIntervalSinceNow, 90, accuracy: 5)
		XCTAssertEqual(AO3RateLimit.resumeDate(for: Self.seriesURL), resumeDate)
	}

	func testAnonymousCloudflareChallengeReturnsChallenge() async {
		TestingURLProtocol.responses["/series/\(Self.seriesID)"] = TestingURLProtocol.Response(
			statusCode: 200,
			data: Data(Self.challengeHTML.utf8)
		)

		let outcome = await AO3SeriesListingFetcher.fetchSeriesListingPage(ao3SeriesID: Self.seriesID, page: 1)

		guard case .challenge = outcome else {
			XCTFail("Expected .challenge, got \(outcome)")
			return
		}
	}

	func testSignedIn429DoesNotFallBackAnonymously() async throws {
		try storeSession()
		TestingURLProtocol.responses["/series/\(Self.seriesID)"] = TestingURLProtocol.Response(
			statusCode: 429,
			headers: ["Retry-After": "60"]
		)

		let outcome = await AO3SeriesListingFetcher.fetchSeriesListingPage(ao3SeriesID: Self.seriesID, page: 1)

		guard case .rateLimited = outcome else {
			XCTFail("Expected .rateLimited, got \(outcome)")
			return
		}
		XCTAssertEqual(TestingURLProtocol.requestedURLs.count, 1)
	}

	func testSignedIn500FallsBackToAnonymousAndSucceeds() async throws {
		try storeSession()
		let htmlData = Data(htmlFixtureString("ao3-series-listing.html").utf8)
		TestingURLProtocol.requestHandler = { request in
			if request.value(forHTTPHeaderField: "Cookie") != nil {
				return TestingURLProtocol.Response(statusCode: 500)
			}
			return TestingURLProtocol.Response(statusCode: 200, data: htmlData)
		}

		let outcome = await AO3SeriesListingFetcher.fetchSeriesListingPage(ao3SeriesID: Self.seriesID, page: 1)

		guard case .success(let entries, _, _) = outcome else {
			XCTFail("Expected .success after anonymous fallback, got \(outcome)")
			return
		}
		XCTAssertEqual(entries.count, 10)
		XCTAssertEqual(TestingURLProtocol.requestedURLs.count, 2)
	}

	func testSignedInCloudflareReturnsChallengeWithoutAnonymousFallback() async throws {
		try storeSession()
		let challengeData = Data(Self.challengeHTML.utf8)
		let htmlData = Data(htmlFixtureString("ao3-series-listing.html").utf8)
		TestingURLProtocol.requestHandler = { request in
			if request.value(forHTTPHeaderField: "Cookie") != nil {
				return TestingURLProtocol.Response(statusCode: 200, data: challengeData)
			}
			return TestingURLProtocol.Response(statusCode: 200, data: htmlData)
		}

		let outcome = await AO3SeriesListingFetcher.fetchSeriesListingPage(ao3SeriesID: Self.seriesID, page: 1)

		guard case .challenge = outcome else {
			XCTFail("Expected .challenge without anonymous fallback, got \(outcome)")
			return
		}
		XCTAssertEqual(TestingURLProtocol.requestedURLs.count, 1)
	}

	func testAnonymousHTTP403CloudflareChallengeReturnsChallenge() async {
		TestingURLProtocol.responses["/series/\(Self.seriesID)"] = TestingURLProtocol.Response(
			statusCode: 403,
			data: Data(Self.challengeHTML.utf8)
		)

		let outcome = await AO3SeriesListingFetcher.fetchSeriesListingPage(ao3SeriesID: Self.seriesID, page: 1)

		guard case .challenge = outcome else {
			XCTFail("Expected .challenge on anonymous HTTP 403 challenge, got \(outcome)")
			return
		}
	}

	func testSignedInHTTP403CloudflareReturnsChallengeWithoutAnonymousFallback() async throws {
		try storeSession()
		let challengeData = Data(Self.challengeHTML.utf8)
		TestingURLProtocol.requestHandler = { request in
			if request.value(forHTTPHeaderField: "Cookie") != nil {
				return TestingURLProtocol.Response(statusCode: 403, data: challengeData)
			}
			return TestingURLProtocol.Response(statusCode: 200, data: Data("<html><body>Fallback</body></html>".utf8))
		}

		let outcome = await AO3SeriesListingFetcher.fetchSeriesListingPage(ao3SeriesID: Self.seriesID, page: 1)

		guard case .challenge = outcome else {
			XCTFail("Expected .challenge on signed-in HTTP 403 challenge, got \(outcome)")
			return
		}
		XCTAssertEqual(TestingURLProtocol.requestedURLs.count, 1)
	}
}
