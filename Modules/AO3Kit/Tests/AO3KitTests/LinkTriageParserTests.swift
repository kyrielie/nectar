//
//  LinkTriageParserTests.swift
//  AO3KitTests
//

import Foundation
import Testing
@testable import AO3Kit

@Suite("LinkTriageParser")
struct LinkTriageParserTests {

	@Test("Mixed tab dump separates works, series, live shelves, and other links")
	func mixedTabDump() {
		let text = """
		https://archiveofourown.org/works/12345
		https://archiveofourown.org/series/67890
		https://archiveofourown.org/tags/Fluff/works
		https://archiveofourown.org/users/alice
		https://example.com/random-blog-post
		mailto:test@example.com
		"""
		let result = LinkTriageParser.parse(text)
		#expect(result.oneTimeItems.count == 2)
		#expect(result.liveShelves.count == 2)
		#expect(result.liveShelves.contains(where: { $0.wasNormalizedFromBareProfileOrCollection && $0.url.path == "/users/alice/works" }))
		#expect(result.ignoredLinks.count == 1)
	}

	@Test("Single non-feed URL is promoted to autodiscovery candidate")
	func singleURLPromotion() {
		let result = LinkTriageParser.parse("https://example.com/blog")
		#expect(result.oneTimeItems.isEmpty)
		#expect(result.ignoredLinks.isEmpty)
		#expect(result.liveShelves.count == 1)
		#expect(result.liveShelves.first?.isAutodiscoveryCandidate == true)
	}

	@Test("Single non-listing AO3 utility page is not promoted to autodiscovery")
	func singleAO3UtilityPageNotPromoted() {
		let result = LinkTriageParser.parse("https://archiveofourown.org/faq")
		#expect(result.liveShelves.isEmpty)
		#expect(result.ignoredLinks.count == 1)
	}

	@Test("Arbitrary JSON API URL is ignored while feed.json is recognized")
	func jsonFeedNarrowing() {
		let apiResult = LinkTriageParser.parse("https://example.com/api/v1/user.json\nhttps://example.com/other")
		#expect(apiResult.liveShelves.isEmpty)

		let feedResult = LinkTriageParser.parse("https://example.com/feed.json")
		#expect(feedResult.liveShelves.count == 1)
	}

	@Test("Fragments are stripped before deduplicating shelf URLs and long URLs are flagged")
	func fragmentDeduplicationAndLongURL() {
		let text = """
		https://example.com/feed.xml#top
		https://example.com/feed.xml#bottom
		"""
		let result = LinkTriageParser.parse(text)
		#expect(result.liveShelves.count == 1)
		#expect(result.liveShelves.first?.url.fragment == nil)

		let longQuery = String(repeating: "a", count: 4100)
		let longResult = LinkTriageParser.parse("https://example.com/feed.xml?q=\(longQuery)")
		#expect(longResult.liveShelves.first?.exceedsLongURLLimit == true)
	}
}
