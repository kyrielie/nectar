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
}
