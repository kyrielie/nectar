//
//  AO3LinkClassificationTests.swift
//  AO3KitTests
//

import Foundation
import Testing
@testable import AO3Kit

@Suite("AO3LinkClassification")
struct AO3LinkClassificationTests {

	@Test("isListingFeed handles trailing slashes and /works/search")
	func trailingSlashesAndSearch() {
		let urls = [
			"https://archiveofourown.org/tags/Fluff/works/",
			"https://archiveofourown.org/users/alice/works/",
			"https://archiveofourown.org/users/alice/bookmarks/",
			"https://archiveofourown.org/users/alice/readings/?show=to-read",
			"https://archiveofourown.org/collections/yuletide/works/",
			"https://archiveofourown.org/works/search?work_search%5Bquery%5D=magic"
		]
		for urlString in urls {
			let url = URL(string: urlString)!
			#expect(AO3Link.isListingFeed(url), "Expected listing feed for \(urlString)")
		}
	}

	@Test("seriesID extracts numeric series IDs only on AO3 hosts")
	func seriesIDExtraction() {
		#expect(AO3Link.seriesID(from: URL(string: "https://archiveofourown.org/series/12345/")!) == "12345")
		#expect(AO3Link.seriesID(from: URL(string: "https://example.com/series/12345")!) == nil)
		#expect(AO3Link.seriesID(from: URL(string: "https://archiveofourown.org/series/abc")!) == nil)
	}

	@Test("normalizedListingSuggestion converts bare user and collection URLs")
	func normalizedSuggestions() {
		let userSuggestion = AO3Link.normalizedListingSuggestion(for: URL(string: "https://archiveofourown.org/users/bob")!)
		#expect(userSuggestion?.path == "/users/bob/works")

		let collectionSuggestion = AO3Link.normalizedListingSuggestion(for: URL(string: "https://archiveofourown.org/collections/fest2026")!)
		#expect(collectionSuggestion?.path == "/collections/fest2026/works")
	}

	@Test("listingKind and suggestedDisplayTitle classify shelf URLs offline")
	func listingKindAndTitles() {
		let tagURL = URL(string: "https://archiveofourown.org/tags/Time*s*Travel/works")!
		#expect(AO3Link.listingKind(for: tagURL) == .tag("Time*s*Travel"))
		#expect(AO3Link.suggestedDisplayTitle(for: tagURL) == "Time/Travel")

		let mflURL = URL(string: "https://archiveofourown.org/users/alice/readings?show=to-read")!
		#expect(AO3Link.listingKind(for: mflURL) == .markedForLater)
		#expect(AO3Link.suggestedDisplayTitle(for: mflURL) == "Marked for Later")
	}
}
