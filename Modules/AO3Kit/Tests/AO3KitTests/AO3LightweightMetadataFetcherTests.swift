//
//  AO3LightweightMetadataFetcherTests.swift
//  AO3KitTests
//
//  Tests for AO3LightweightMetadataFetcher: anonymous Page-1 fetch, typed
//  failure mapping, 429 cooldown preservation (no overwrite on synthetic 429),
//  and signed-in session handling/fallback.
//

import XCTest
import RSWeb
import AO3Kit

@MainActor final class AO3LightweightMetadataFetcherTests: XCTestCase {

	private static let workID = "54120981"
	private static let workURL = URL(string: "https://archiveofourown.org/works/54120981?view_adult=true")!

	private static let registrationHTML = "<html><body><div id=\"signin\"><p>This work is only available to registered users of the Archive.</p></div></body></html>"
	private static let challengeHTML = "<html><head><title>Just a moment...</title></head><body></body></html>"

	private static let workPageHTML = """
	<html><body>
	<dl class="work meta group">
		<dt class="rating tags">Rating:</dt>
		<dd class="rating tags"><ul class="commas"><li><a class="tag" href="/tags/Teen">Teen And Up Audiences</a></li></ul></dd>
		<dt class="fandom tags">Fandom:</dt>
		<dd class="fandom tags"><ul class="commas"><li><a class="tag" href="/tags/Test">Test Fandom</a></li></ul></dd>
		<dt class="freeform tags">Additional Tags:</dt>
		<dd class="freeform tags"><ul class="commas"><li><a class="tag" href="/tags/Fluff">Fluff</a></li></ul></dd>
		<dt class="stats">Stats:</dt>
		<dd class="stats">
			<dl class="stats">
				<dt class="words">Words:</dt>
				<dd class="words">1,234</dd>
				<dt class="chapters">Chapters:</dt>
				<dd class="chapters">2/5</dd>
			</dl>
		</dd>
	</dl>
	<div class="preface group">
		<h2 class="title heading">Test Work Title</h2>
		<h3 class="byline heading"><a rel="author" href="/users/tester/pseuds/tester">tester</a></h3>
	</div>
	</body></html>
	"""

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

	func testAnonymous200ExtractsMetadataAndUsesPage1URL() async throws {
		TestingURLProtocol.responses["/works/\(Self.workID)"] = TestingURLProtocol.Response(
			statusCode: 200,
			data: Data(Self.workPageHTML.utf8)
		)

		let result = await AO3LightweightMetadataFetcher.fetchWorkMetadata(workID: Self.workID)

		guard case .success(let metadata) = result else {
			XCTFail("Expected .success, got \(result)")
			return
		}
		XCTAssertEqual(metadata.title, "Test Work Title")
		XCTAssertEqual(metadata.authors.map(\.name), ["tester"])
		XCTAssertEqual(metadata.additionalTags, ["Fluff"])
		XCTAssertEqual(metadata.wordCount, 1234)
		XCTAssertEqual(metadata.chapterCurrent, 2)
		XCTAssertEqual(metadata.chapterTotal, 5)

		let requested = try XCTUnwrap(TestingURLProtocol.requestedURLs.first)
		XCTAssertTrue(requested.absoluteString.contains("view_adult=true"))
		XCTAssertFalse(requested.absoluteString.contains("view_full_work"))
	}

	func testAnonymousRegistrationWallReturnsRegistrationRequired() async {
		TestingURLProtocol.responses["/works/\(Self.workID)"] = TestingURLProtocol.Response(
			statusCode: 200,
			data: Data(Self.registrationHTML.utf8)
		)

		let result = await AO3LightweightMetadataFetcher.fetchWorkMetadata(workID: Self.workID)

		XCTAssertEqual(result, .failure(.registrationRequired))
	}

	func test404ReturnsWorkMissingAnd403ChallengeReturnsChallenge() async {
		TestingURLProtocol.responses["/works/\(Self.workID)"] = TestingURLProtocol.Response(statusCode: 404)
		let missingResult = await AO3LightweightMetadataFetcher.fetchWorkMetadata(workID: Self.workID)
		XCTAssertEqual(missingResult, .failure(.workMissing))

		TestingURLProtocol.reset()
		DownloadCache.shared.removeAll()
		TestingURLProtocol.responses["/works/\(Self.workID)"] = TestingURLProtocol.Response(
			statusCode: 403,
			data: Data(Self.challengeHTML.utf8)
		)
		let challengeResult = await AO3LightweightMetadataFetcher.fetchWorkMetadata(workID: Self.workID)
		XCTAssertEqual(challengeResult, .failure(.challenge))
	}

	func test429WithRetryAfterSetsSharedCooldown() async throws {
		TestingURLProtocol.responses["/works/\(Self.workID)"] = TestingURLProtocol.Response(
			statusCode: 429,
			headers: ["Retry-After": "120"]
		)

		let result = await AO3LightweightMetadataFetcher.fetchWorkMetadata(workID: Self.workID)

		guard case .failure(.rateLimited(let until)) = result else {
			XCTFail("Expected .rateLimited, got \(result)")
			return
		}
		let resumeDate = try XCTUnwrap(until)
		XCTAssertEqual(resumeDate.timeIntervalSinceNow, 120, accuracy: 5)
		XCTAssertEqual(AO3RateLimit.resumeDate(for: Self.workURL), resumeDate)
	}

	func testActiveCooldownSkipsRequestAndReturnsExistingDate() async throws {
		TestingURLProtocol.responses["/works/\(Self.workID)"] = TestingURLProtocol.Response(
			statusCode: 429,
			headers: ["Retry-After": "90"]
		)
		_ = try await Downloader.shared.download(Self.workURL)
		let existingResume = try XCTUnwrap(AO3RateLimit.resumeDate(for: Self.workURL))
		TestingURLProtocol.requestedURLs = []

		let result = await AO3LightweightMetadataFetcher.fetchWorkMetadata(workID: Self.workID)

		guard case .failure(.rateLimited(let until)) = result else {
			XCTFail("Expected .rateLimited, got \(result)")
			return
		}
		XCTAssertTrue(TestingURLProtocol.requestedURLs.isEmpty)
		XCTAssertEqual(until, existingResume)
	}

	func testSecondCallDuringCooldownDoesNotOverwriteResumeDate() async throws {
		TestingURLProtocol.responses["/works/\(Self.workID)"] = TestingURLProtocol.Response(
			statusCode: 429,
			headers: ["Retry-After": "120"]
		)

		_ = await AO3LightweightMetadataFetcher.fetchWorkMetadata(workID: Self.workID)
		let firstResume = try XCTUnwrap(AO3RateLimit.resumeDate(for: Self.workURL))

		let secondResult = await AO3LightweightMetadataFetcher.fetchWorkMetadata(workID: Self.workID)

		guard case .failure(.rateLimited(let secondUntil)) = secondResult else {
			XCTFail("Expected .rateLimited, got \(secondResult)")
			return
		}
		XCTAssertEqual(secondUntil, firstResume)
		XCTAssertEqual(AO3RateLimit.resumeDate(for: Self.workURL), firstResume)
	}

	func testSignedIn200Succeeds() async throws {
		try storeSession()
		TestingURLProtocol.responses["/works/\(Self.workID)"] = TestingURLProtocol.Response(
			statusCode: 200,
			data: Data(Self.workPageHTML.utf8)
		)

		let result = await AO3LightweightMetadataFetcher.fetchWorkMetadata(workID: Self.workID)

		guard case .success(let metadata) = result else {
			XCTFail("Expected .success, got \(result)")
			return
		}
		XCTAssertEqual(metadata.title, "Test Work Title")
	}

	func testSignedInRegistrationWallEndsSession() async throws {
		try storeSession()
		TestingURLProtocol.responses["/works/\(Self.workID)"] = TestingURLProtocol.Response(
			statusCode: 200,
			data: Data(Self.registrationHTML.utf8)
		)

		let result = await AO3LightweightMetadataFetcher.fetchWorkMetadata(workID: Self.workID)

		XCTAssertEqual(result, .failure(.sessionEnded))
		XCTAssertFalse(AO3SessionStore.isSignedIn)
	}

	func testSignedIn500FallsBackToAnonymousAndSucceeds() async throws {
		try storeSession()
		let htmlData = Data(Self.workPageHTML.utf8)
		TestingURLProtocol.requestHandler = { request in
			if request.value(forHTTPHeaderField: "Cookie") != nil {
				return TestingURLProtocol.Response(statusCode: 500)
			}
			return TestingURLProtocol.Response(statusCode: 200, data: htmlData)
		}

		let result = await AO3LightweightMetadataFetcher.fetchWorkMetadata(workID: Self.workID)

		guard case .success(let metadata) = result else {
			XCTFail("Expected .success after anonymous fallback, got \(result)")
			return
		}
		XCTAssertEqual(metadata.title, "Test Work Title")
		XCTAssertEqual(TestingURLProtocol.requestedURLs.count, 2)
	}
}
