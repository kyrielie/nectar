//
//  AO3AuthenticatedFetcherTests.swift
//  AO3KitTests
//
//  AO3AuthenticatedFetcher shares Downloader's per-host cooldown. Responses
//  come from TestingURLProtocol, which the fetcher's session installs under
//  unit tests. The cases that need a stored session skip when the Keychain
//  refuses the write (an unhosted test bundle can), since they cannot run
//  without one.
//
import XCTest
import os
import RSWeb
import AO3Kit

@MainActor final class AO3AuthenticatedFetcherTests: XCTestCase {

	private static let host = "archiveofourown.org"
	private static let workURL = URL(string: "https://archiveofourown.org/works/424242")!

	override func setUp() async throws {
		TestingURLProtocol.reset()
		Downloader.shared.clearCooldown(forHost: Self.host)
		AO3SessionStore.clearSession()
	}

	override func tearDown() async throws {
		TestingURLProtocol.reset()
		Downloader.shared.clearCooldown(forHost: Self.host)
		AO3SessionStore.clearSession()
	}

	private func storeSession() throws {
		AO3SessionStore.saveSession(cookieHeaderValue: "_otwarchive_session=test")
		try XCTSkipUnless(AO3SessionStore.isSignedIn, "Keychain unavailable in this test environment")
	}

	func testNoSessionStoredReturnsNoSessionWithoutARequest() async throws {
		let result = try await AO3AuthenticatedFetcher.fetch(Self.workURL)

		guard case .noSession = result else {
			XCTFail("expected .noSession, got \(result)")
			return
		}
		XCTAssertTrue(TestingURLProtocol.requestedURLs.isEmpty)
	}

	func testNonCredentialHostReturnsNoSessionWithoutARequest() async throws {
		try storeSession()

		let result = try await AO3AuthenticatedFetcher.fetch(URL(string: "https://evil.example/works/1")!)

		guard case .noSession = result else {
			XCTFail("expected .noSession, got \(result)")
			return
		}
		XCTAssertTrue(TestingURLProtocol.requestedURLs.isEmpty)
	}

	func testSuccessfulResponseIsReturnedAsIs() async throws {
		try storeSession()
		TestingURLProtocol.responses["/works/424242"] = TestingURLProtocol.Response(statusCode: 200, data: Data("<html>ok</html>".utf8))

		let result = try await AO3AuthenticatedFetcher.fetch(Self.workURL)

		guard case .response(let data, let response) = result else {
			XCTFail("expected .response, got \(result)")
			return
		}
		XCTAssertEqual(response.statusCode, 200)
		XCTAssertEqual(String(data: data, encoding: .utf8), "<html>ok</html>")
	}

	func test429StartsTheSharedCooldownAndIsReturnedAsRateLimited() async throws {
		try storeSession()
		TestingURLProtocol.responses["/works/424242"] = TestingURLProtocol.Response(statusCode: 429, headers: ["Retry-After": "30"])

		let result = try await AO3AuthenticatedFetcher.fetch(Self.workURL)

		guard case .rateLimited(let until) = result else {
			XCTFail("expected .rateLimited, got \(result)")
			return
		}
		XCTAssertEqual(until.timeIntervalSinceNow, 30, accuracy: 5)
		let sharedResume = try XCTUnwrap(Downloader.shared.cooldownResumeDate(forHost: Self.host))
		XCTAssertEqual(sharedResume.timeIntervalSinceNow, 30, accuracy: 5)
	}

	func test429PostsRateLimitNotificationOnce() async throws {
		try storeSession()
		TestingURLProtocol.responses["/works/424242"] = TestingURLProtocol.Response(statusCode: 429, headers: ["Retry-After": "30"])
		let expectedHost = Self.host
		let notificationCount = OSAllocatedUnfairLock(initialState: 0)
		let token = NotificationCenter.default.addObserver(forName: .hostRateLimitDidChange, object: nil, queue: .main) { note in
			if note.userInfo?[HostRateLimitUserInfoKey.host] as? String == expectedHost {
				notificationCount.withLock { $0 += 1 }
			}
		}
		defer { NotificationCenter.default.removeObserver(token) }

		_ = try await AO3AuthenticatedFetcher.fetch(Self.workURL)
		XCTAssertEqual(notificationCount.withLock { $0 }, 1)
	}

	func testActiveCooldownSkipsTheRequest() async throws {
		try storeSession()
		Downloader.shared.recordRateLimit(url: Self.workURL, response: nil)

		let result = try await AO3AuthenticatedFetcher.fetch(Self.workURL)

		guard case .rateLimited = result else {
			XCTFail("expected .rateLimited, got \(result)")
			return
		}
		XCTAssertTrue(TestingURLProtocol.requestedURLs.isEmpty)
	}

	func testCooldownFromADownloaderRequestBlocksTheAuthenticatedPath() async throws {
		try storeSession()
		TestingURLProtocol.responses["/works/424242"] = TestingURLProtocol.Response(statusCode: 429, headers: ["Retry-After": "20"])
		_ = try await Downloader.shared.download(Self.workURL)
		TestingURLProtocol.requestedURLs = []

		let result = try await AO3AuthenticatedFetcher.fetch(Self.workURL)

		guard case .rateLimited = result else {
			XCTFail("expected .rateLimited, got \(result)")
			return
		}
		XCTAssertTrue(TestingURLProtocol.requestedURLs.isEmpty)
	}

	func testHTTPCredentialHostIsUpgradedToHTTPSBeforeSendingCookie() async throws {
		try storeSession()
		let httpURL = URL(string: "http://archiveofourown.org/works/12345")!
		let expectedHTTPSURL = URL(string: "https://archiveofourown.org/works/12345")!
		TestingURLProtocol.responses["/works/12345"] = TestingURLProtocol.Response(statusCode: 200, data: Data("ok".utf8))

		let result = try await AO3AuthenticatedFetcher.fetch(httpURL)

		guard case .response(let data, let response) = result else {
			XCTFail("expected .response after HTTPS upgrade, got \(result)")
			return
		}
		XCTAssertEqual(response.statusCode, 200)
		XCTAssertEqual(String(data: data, encoding: .utf8), "ok")
		XCTAssertEqual(TestingURLProtocol.requestedURLs, [expectedHTTPSURL])
	}

	func testHTTPCredentialHostWithExplicitPortReturnsNoSessionWithoutARequest() async throws {
		try storeSession()
		let httpWithPort = URL(string: "http://archiveofourown.org:8080/works/12345")!

		let result = try await AO3AuthenticatedFetcher.fetch(httpWithPort)

		guard case .noSession = result else {
			XCTFail("expected .noSession for explicit-port HTTP URL, got \(result)")
			return
		}
		XCTAssertTrue(TestingURLProtocol.requestedURLs.isEmpty)
	}
}
