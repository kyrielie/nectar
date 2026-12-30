//
//  LinkTriageParserTests.swift
//  AO3KitTests
//

import Foundation
import Testing
@testable import AO3Kit

@Suite("LinkTriageParser")
struct LinkTriageParserTests {

	private static func paddedURLString(prefix: String, totalLength: Int) -> String {
		let padding = totalLength - prefix.utf8.count
		precondition(padding >= 0)
		let urlString = prefix + String(repeating: "a", count: padding)
		precondition(urlString.utf8.count == totalLength)
		return urlString
	}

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

	@Test("Fragments are stripped before deduplicating shelf URLs and non-AO3 long URLs are not flagged")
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
		#expect(longResult.liveShelves.first?.exceedsLongURLLimit == false)
	}

	@Test("AO3 filtered listing URLs flag strictly above 4096 bytes")
	func ao3FilteredListingLongURLBoundary() {
		let prefix = "https://archiveofourown.org/works?work_search%5Bquery%5D="
		let atLimit = LinkTriageParser.parse(Self.paddedURLString(prefix: prefix, totalLength: 4096))
		#expect(atLimit.liveShelves.count == 1)
		#expect(atLimit.liveShelves.first?.exceedsLongURLLimit == false)

		let overLimit = LinkTriageParser.parse(Self.paddedURLString(prefix: prefix, totalLength: 4097))
		#expect(overLimit.liveShelves.count == 1)
		#expect(overLimit.liveShelves.first?.exceedsLongURLLimit == true)
	}

	@Test("Unfiltered AO3 URLs over 4096 bytes are not flagged")
	func unfilteredAO3LongURLNotFlagged() {
		let prefix = "https://archiveofourown.org/tags/Fluff/works?query="
		let result = LinkTriageParser.parse(Self.paddedURLString(prefix: prefix, totalLength: 4200))
		#expect(result.liveShelves.count == 1)
		#expect(result.liveShelves.first?.exceedsLongURLLimit == false)
	}

	@Test("Filtered non-listing AO3 URLs stay in ignoredLinks and flag exceedsLongURLLimit")
	func ignoredFilteredAO3LongURLFlagged() {
		let prefix = "https://archiveofourown.org/faq?work_search%5Bquery%5D="
		let result = LinkTriageParser.parse(Self.paddedURLString(prefix: prefix, totalLength: 4097))
		#expect(result.liveShelves.isEmpty)
		#expect(result.ignoredLinks.count == 1)
		#expect(result.ignoredLinks.first?.exceedsLongURLLimit == true)
	}

	@Test("OneTimeItem canonicalDisplayString normalizes work, collection work, and series URLs")
	func oneTimeCanonicalDisplayString() {
		let text = """
		https://archiveofourown.org/works/12345/chapters/999#workskin
		https://archiveofourown.org/collections/trek_exchange/works/67890
		https://archiveofourown.org/series/24680?page=2
		"""
		let result = LinkTriageParser.parse(text)
		#expect(result.oneTimeItems.map(\.canonicalDisplayString) == [
			"archiveofourown.org/works/12345",
			"archiveofourown.org/works/67890",
			"archiveofourown.org/series/24680"
		])
	}

	@Test("Splits concatenated URLs pasted without whitespace")
	func splitsConcatenatedURLs() {
		let text = "https://archiveofourown.org/works/34915879https://archiveofourown.org/series/1015569"
		let result = LinkTriageParser.parse(text)
		#expect(result.oneTimeItems.map(\.canonicalDisplayString) == [
			"archiveofourown.org/works/34915879",
			"archiveofourown.org/series/1015569"
		])
	}

	@Test("Mixed-encoding AO3 search URL with page=2 canonicalizes cleanly without double-encoding")
	func mixedEncodingSearchURLCanonicalizes() {
		let text = "https://archiveofourown.org/works?commit=Sort+and+Filter&work_search[sort_column]=kudos_count&tag_id=Hakoda+*a*+Sokka+%28Avatar%29&page=2"
		let result = LinkTriageParser.parse(text)
		#expect(result.liveShelves.count == 1)
		let shelf = result.liveShelves[0]
		#expect(!shelf.url.absoluteString.contains("page="))
		#expect(!shelf.url.absoluteString.contains("%2528"))
		#expect(shelf.suggestedTitle == "Hakoda & Sokka (Avatar)")
	}

	@Test("Strips trailing sentence punctuation from pasted URLs")
	func stripsTrailingPunctuation() {
		let text = "Check this out (https://archiveofourown.org/works/12345)."
		let result = LinkTriageParser.parse(text)
		#expect(result.oneTimeItems.map(\.canonicalDisplayString) == ["archiveofourown.org/works/12345"])
	}
}
