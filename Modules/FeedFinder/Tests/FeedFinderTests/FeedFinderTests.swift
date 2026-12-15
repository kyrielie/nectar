//
//  FeedFinderTests.swift
//  FeedFinderTests
//
//  Created by Brent Simmons on 11/9/24.
//  Copyright © 2024 Ranchero Software. All rights reserved.
//

import XCTest
@testable import FeedFinder

final class FeedFinderTests: XCTestCase {

	func testExample() throws {
		let feedFinder = FeedFinder()
		XCTAssertNotNil(feedFinder)
	}

	func testHTMLFeedFinderRejectsNonFeedDomainsAndExtensions() {
		XCTAssertTrue(HTMLFeedFinder.urlStringMightBeFeed("https://example.com/feed.xml"))
		XCTAssertTrue(HTMLFeedFinder.urlStringMightBeFeed("https://example.com/blog/rss"))
		XCTAssertFalse(HTMLFeedFinder.urlStringMightBeFeed("https://x.com/feed"))
		XCTAssertFalse(HTMLFeedFinder.urlStringMightBeFeed("https://www.twitter.com/rss"))
		XCTAssertFalse(HTMLFeedFinder.urlStringMightBeFeed("https://facebook.com/feed"))
		XCTAssertFalse(HTMLFeedFinder.urlStringMightBeFeed("https://instagram.com/feed"))
		XCTAssertFalse(HTMLFeedFinder.urlStringMightBeFeed("https://example.com/feed-brochure.pdf"))
		XCTAssertFalse(HTMLFeedFinder.urlStringMightBeFeed("https://example.com/rss-icon.png"))
		XCTAssertFalse(HTMLFeedFinder.urlStringMightBeFeed("https://example.com/atom-archive.zip"))
	}
}
