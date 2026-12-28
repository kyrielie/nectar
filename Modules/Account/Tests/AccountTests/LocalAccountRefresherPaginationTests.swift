//
//  LocalAccountRefresherPaginationTests.swift
//  AccountTests
//

import XCTest
@testable import Account

@MainActor final class LocalAccountRefresherPaginationTests: XCTestCase {

	private let originalURL = URL(string: "https://feeds.example.test/feed.json")!

	func testAcceptsSameHostHTTPOrHTTPSUnvisitedURL() {
		let visited: Set<String> = [originalURL.absoluteString]
		let next = LocalAccountRefresher.validatedNextPageURL(
			"https://FEEDS.EXAMPLE.TEST/feed.json?page=2",
			originalURL: originalURL,
			visited: visited
		)
		XCTAssertEqual(next?.absoluteString, "https://FEEDS.EXAMPLE.TEST/feed.json?page=2")
	}

	func testRejectsDifferentHost() {
		let visited: Set<String> = [originalURL.absoluteString]
		let next = LocalAccountRefresher.validatedNextPageURL(
			"https://evil.example.test/feed.json?page=2",
			originalURL: originalURL,
			visited: visited
		)
		XCTAssertNil(next)
	}

	func testRejectsNonHTTPScheme() {
		let visited: Set<String> = [originalURL.absoluteString]
		let next = LocalAccountRefresher.validatedNextPageURL(
			"file:///etc/passwd",
			originalURL: originalURL,
			visited: visited
		)
		XCTAssertNil(next)
	}

	func testRejectsAlreadyVisitedURL() {
		let page2 = "https://feeds.example.test/feed.json?page=2"
		let visited: Set<String> = [originalURL.absoluteString, page2]
		let next = LocalAccountRefresher.validatedNextPageURL(
			page2,
			originalURL: originalURL,
			visited: visited
		)
		XCTAssertNil(next)
	}
}
