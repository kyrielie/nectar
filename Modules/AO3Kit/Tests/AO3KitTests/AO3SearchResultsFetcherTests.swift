//
//  AO3SearchResultsFetcherTests.swift
//  AO3KitTests
//
//  Unit tests for AO3SearchResultsFetcher: normal search results extraction,
//  silent unfiltered-fallback detection (.filtersNotApplied) gated on URL length,
//  429 unretried rate-limit handling, Cloudflare challenge detection and stale
//  clearance-cookie clearing, and fetchRequiringSignIn .notSignedIn scoping.
//

import XCTest
import RSWeb
@testable import AO3Kit

@MainActor final class AO3SearchResultsFetcherTests: XCTestCase {

	private static let searchFeedURL = "https://archiveofourown.org/works?work_search%5Bquery%5D=test"
	private static let searchURL = URL(string: "https://archiveofourown.org/works?work_search%5Bquery%5D=test")!
	private static let subscriptionsURL = URL(string: "https://archiveofourown.org/users/tester/subscriptions")!
	private static let tagFeedURL = URL(string: "https://archiveofourown.org/tags/Test/works")!
	private static let registrationHTML = "<html><body><div id=\"signin\"><h3 class=\"heading\">Sorry!</h3><p>This work is only available to registered users of the Archive.</p></div></body></html>"
	private static let challengeHTML = "<html><head><title>Just a moment...</title></head><body></body></html>"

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

	private func makeOverLimitFilteredURL() -> URL {
		let padding = String(repeating: "a", count: AO3FilterURLLength.limit)
		return URL(string: "https://archiveofourown.org/works?work_search%5Bquery%5D=\(padding)")!
	}

	func testNormalSearchResults200ExtractsItemsAndTotalPages() async throws {
		let workRows = htmlFixtureString("ao3-search-results.html")
		let html = "<html><head><title>Test Fandom - Works | Archive of Our Own</title></head><body>\(workRows)<ol class=\"pagination\"><li><a href=\"?page=1\">1</a></li><li><a href=\"?page=4\">4</a></li><li class=\"next\"><a href=\"?page=2\">Next</a></li></ol></body></html>"
		TestingURLProtocol.responses["/works?work_search"] = TestingURLProtocol.Response(
			statusCode: 200,
			data: Data(html.utf8)
		)

		let outcome = try await AO3SearchResultsFetcher.fetch(url: Self.searchURL, feedURL: Self.searchFeedURL)

		guard case .success(let items, let hasNextPage, let pageTitle, let totalPages) = outcome else {
			XCTFail("Expected .success, got \(outcome)")
			return
		}
		XCTAssertEqual(items.count, 2)
		XCTAssertTrue(hasNextPage)
		XCTAssertEqual(pageTitle, "Test Fandom")
		XCTAssertEqual(totalPages, 4)
	}

	func testLongFilteredURLReturningLatestWorksFallbackReturnsFiltersNotApplied() async throws {
		let longURL = makeOverLimitFilteredURL()
		XCTAssertTrue(AO3FilterURLLength.needsFallbackCheck(longURL))
		let workRows = htmlFixtureString("ao3-search-results.html")
		let fallbackHTML = "<html><head><title>Latest Works | Archive of Our Own</title></head><body>\(workRows)</body></html>"
		TestingURLProtocol.responses["/works?work_search"] = TestingURLProtocol.Response(
			statusCode: 200,
			data: Data(fallbackHTML.utf8)
		)

		let outcome = try await AO3SearchResultsFetcher.fetch(url: longURL, feedURL: longURL.absoluteString)

		guard case .filtersNotApplied = outcome else {
			XCTFail("Expected .filtersNotApplied, got \(outcome)")
			return
		}
	}

	func testShortFilteredURLReturningLatestWorksTitleIsNotFlaggedAsFallback() async throws {
		XCTAssertFalse(AO3FilterURLLength.needsFallbackCheck(Self.searchURL))
		let workRows = htmlFixtureString("ao3-search-results.html")
		let html = "<html><head><title>Latest Works | Archive of Our Own</title></head><body>\(workRows)</body></html>"
		TestingURLProtocol.responses["/works?work_search"] = TestingURLProtocol.Response(
			statusCode: 200,
			data: Data(html.utf8)
		)

		let outcome = try await AO3SearchResultsFetcher.fetch(url: Self.searchURL, feedURL: Self.searchFeedURL)

		guard case .success(let items, _, _, _) = outcome else {
			XCTFail("Expected .success for short URL, got \(outcome)")
			return
		}
		XCTAssertEqual(items.count, 2)
	}

	func test429ReturnsRateLimitedWithoutRetrying() async throws {
		TestingURLProtocol.responses["/works?work_search"] = TestingURLProtocol.Response(
			statusCode: 429,
			headers: ["Retry-After": "45"]
		)

		let outcome = try await AO3SearchResultsFetcher.fetch(url: Self.searchURL, feedURL: Self.searchFeedURL)

		guard case .rateLimited = outcome else {
			XCTFail("Expected .rateLimited, got \(outcome)")
			return
		}
		XCTAssertEqual(TestingURLProtocol.requestedURLs.count, 1)
	}

	func testCloudflareChallengeReturnsChallenge() async throws {
		TestingURLProtocol.responses["/works?work_search"] = TestingURLProtocol.Response(
			statusCode: 200,
			data: Data(Self.challengeHTML.utf8)
		)

		let outcome = try await AO3SearchResultsFetcher.fetch(url: Self.searchURL, feedURL: Self.searchFeedURL)

		guard case .cloudflareChallenge(let challengedURL) = outcome else {
			XCTFail("Expected .cloudflareChallenge, got \(outcome)")
			return
		}
		XCTAssertEqual(challengedURL, Self.searchURL)
	}

	func testCloudflareChallengeClearsStaleClearanceCookie() async throws {
		AO3ChallengeSessionStore.saveSession(cookieHeaderValue: "cf_clearance=stale")
		try XCTSkipUnless(AO3ChallengeSessionStore.cookieHeaderValueIfFresh != nil, "Keychain unavailable in this test environment")

		TestingURLProtocol.responses["/works?work_search"] = TestingURLProtocol.Response(
			statusCode: 200,
			data: Data(Self.challengeHTML.utf8)
		)

		let outcome = try await AO3SearchResultsFetcher.fetch(url: Self.searchURL, feedURL: Self.searchFeedURL)

		guard case .cloudflareChallenge = outcome else {
			XCTFail("Expected .cloudflareChallenge, got \(outcome)")
			return
		}
		XCTAssertNil(AO3ChallengeSessionStore.cookieHeaderValueIfFresh)
	}

	func testFetchRequiringSignInReturnsNotSignedInForAlwaysAuthenticatedListingWhenSignedOut() async throws {
		TestingURLProtocol.responses["/users/tester/subscriptions"] = TestingURLProtocol.Response(
			statusCode: 200,
			data: Data(Self.registrationHTML.utf8)
		)

		let outcome = try await AO3SearchResultsFetcher.fetchRequiringSignIn(
			url: Self.subscriptionsURL,
			feedURL: Self.subscriptionsURL.absoluteString,
			isAlwaysAuthenticatedListing: true
		)

		guard case .notSignedIn = outcome else {
			XCTFail("Expected .notSignedIn for always-authenticated listing when signed out, got \(outcome)")
			return
		}
	}

	func testFetchRequiringSignInReturnsRegistrationRequiredForGeneralListingWhenSignedOut() async throws {
		TestingURLProtocol.responses["/tags/Test/works"] = TestingURLProtocol.Response(
			statusCode: 200,
			data: Data(Self.registrationHTML.utf8)
		)

		let outcome = try await AO3SearchResultsFetcher.fetchRequiringSignIn(
			url: Self.tagFeedURL,
			feedURL: Self.tagFeedURL.absoluteString,
			isAlwaysAuthenticatedListing: false
		)

		guard case .registrationRequired = outcome else {
			XCTFail("Expected .registrationRequired for general listing when signed out, got \(outcome)")
			return
		}
	}

	func testHTTP403CloudflareChallengeReturnsChallenge() async throws {
		TestingURLProtocol.responses["/works?work_search"] = TestingURLProtocol.Response(
			statusCode: 403,
			data: Data(Self.challengeHTML.utf8)
		)

		let outcome = try await AO3SearchResultsFetcher.fetch(url: Self.searchURL, feedURL: Self.searchFeedURL)

		guard case .cloudflareChallenge(let challengedURL) = outcome else {
			XCTFail("Expected .cloudflareChallenge on HTTP 403 challenge, got \(outcome)")
			return
		}
		XCTAssertEqual(challengedURL, Self.searchURL)
	}

	func testHTTP403NonChallengeThrowsExhaustedRetries() async {
		TestingURLProtocol.responses["/works?work_search"] = TestingURLProtocol.Response(
			statusCode: 403,
			data: Data("<html><body>Forbidden</body></html>".utf8)
		)

		do {
			_ = try await AO3SearchResultsFetcher.fetch(url: Self.searchURL, feedURL: Self.searchFeedURL)
			XCTFail("Expected exhaustedRetries for non-challenge HTTP 403")
		} catch let error as AO3SearchResultsFetchError {
			XCTAssertEqual(error, .exhaustedRetries)
		} catch {
			XCTFail("Unexpected error: \(error)")
		}
	}

	func testSignedInHTTP403CloudflareChallengeReturnsChallengeWithoutAnonymousFallback() async throws {
		AO3SessionStore.saveSession(cookieHeaderValue: "_otwarchive_session=test")
		try XCTSkipUnless(AO3SessionStore.isSignedIn, "Keychain unavailable in this test environment")

		let challengeData = Data(Self.challengeHTML.utf8)
		TestingURLProtocol.requestHandler = { request in
			if request.value(forHTTPHeaderField: "Cookie") != nil {
				return TestingURLProtocol.Response(statusCode: 403, data: challengeData)
			}
			return TestingURLProtocol.Response(statusCode: 200, data: Data("<html><body>Should not fall back</body></html>".utf8))
		}

		let outcome = try await AO3SearchResultsFetcher.fetchRequiringSignIn(
			url: Self.searchURL,
			feedURL: Self.searchFeedURL,
			isAlwaysAuthenticatedListing: false
		)

		guard case .cloudflareChallenge(let challengedURL) = outcome else {
			XCTFail("Expected .cloudflareChallenge on signed-in HTTP 403 challenge, got \(outcome)")
			return
		}
		XCTAssertEqual(challengedURL, Self.searchURL)
		XCTAssertEqual(TestingURLProtocol.requestedURLs.count, 1)
	}
}
