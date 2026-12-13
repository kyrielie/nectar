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

	@Test("inferredSortOrder maps all AO3 work and bookmark sort columns")
	func inferredSortOrderMapping() {
		let cases: [(String, AO3Link.AO3SortColumn, AO3Link.AO3SortDirection)] = [
			("https://archiveofourown.org/tags/Fluff/works?work_search%5Bsort_column%5D=authors_to_sort_on", .author, .ascending),
			("https://archiveofourown.org/tags/Fluff/works?work_search%5Bsort_column%5D=title_to_sort_on", .title, .ascending),
			("https://archiveofourown.org/tags/Fluff/works?work_search%5Bsort_column%5D=created_at", .datePosted, .descending),
			("https://archiveofourown.org/tags/Fluff/works?work_search%5Bsort_column%5D=revised_at", .dateUpdated, .descending),
			("https://archiveofourown.org/tags/Fluff/works?work_search%5Bsort_column%5D=word_count", .wordCount, .descending),
			("https://archiveofourown.org/tags/Fluff/works?work_search%5Bsort_column%5D=hits", .hits, .descending),
			("https://archiveofourown.org/tags/Fluff/works?work_search%5Bsort_column%5D=kudos_count", .kudos, .descending),
			("https://archiveofourown.org/tags/Fluff/works?work_search%5Bsort_column%5D=comments_count", .comments, .descending),
			("https://archiveofourown.org/tags/Fluff/works?work_search%5Bsort_column%5D=bookmarks_count", .bookmarks, .descending),
			("https://archiveofourown.org/tags/Fluff/works?work_search%5Bsort_column%5D=word_count&work_search%5Bsort_direction%5D=asc", .wordCount, .ascending),
			("https://archiveofourown.org/users/alice/bookmarks?bookmark_search%5Bsort_column%5D=created_at", .dateBookmarked, .descending),
			("https://archiveofourown.org/users/alice/bookmarks?bookmark_search%5Bsort_column%5D=bookmarkable_date", .dateUpdated, .descending),
			("https://archiveofourown.org/tags/Fluff/works", .dateUpdated, .descending),
			("https://archiveofourown.org/users/alice/bookmarks", .dateBookmarked, .descending)
		]

		for (urlString, expectedColumn, expectedDirection) in cases {
			let url = URL(string: urlString)!
			let inferred = AO3Link.inferredSortOrder(for: url)
			#expect(inferred == AO3Link.AO3InferredSort(column: expectedColumn, direction: expectedDirection), "Mismatch for \(urlString)")
		}

		let bestMatch = URL(string: "https://archiveofourown.org/works/search?work_search%5Bsort_column%5D=best_match")!
		#expect(AO3Link.inferredSortOrder(for: bestMatch) == nil)

		let atomFeed = URL(string: "https://archiveofourown.org/tags/1234/feed.atom")!
		#expect(AO3Link.inferredSortOrder(for: atomFeed) == nil)

		let nonAO3 = URL(string: "https://daringfireball.net/feeds/main")!
		#expect(AO3Link.inferredSortOrder(for: nonAO3) == nil)
	}

	@Test("suggestedDisplayTitle extracts search tag, query, and other tags")
	func searchDisplayTitles() {
		let tagFilterURL = URL(string: "https://archiveofourown.org/works?work_search%5Bsort_column%5D=kudos_count&tag_id=Original+Work")!
		#expect(AO3Link.suggestedDisplayTitle(for: tagFilterURL) == "Original Work")

		let queryURL = URL(string: "https://archiveofourown.org/works/search?work_search%5Bquery%5D=time+loop")!
		#expect(AO3Link.suggestedDisplayTitle(for: queryURL) == "Search: time loop")

		let otherTagsURL = URL(string: "https://archiveofourown.org/works?work_search%5Bother_tag_names%5D=Slow+Burn%2CFluff")!
		#expect(AO3Link.suggestedDisplayTitle(for: otherTagsURL) == "Slow Burn")
	}

	@Test("extractPageTitle strips all AO3 Archive of Our Own suffixes")
	func pageTitleSuffixStripping() {
		let worksHTML = "<html><head><title>Fluff - Works | Archive of Our Own</title></head><body></body></html>"
		#expect(AO3SearchResultsExtractor.extractPageTitle(fromResultsPageHTML: worksHTML) == "Fluff")

		let bookmarksHTML = "<html><head><title>alice - Bookmarks | Archive of Our Own</title></head><body></body></html>"
		#expect(AO3SearchResultsExtractor.extractPageTitle(fromResultsPageHTML: bookmarksHTML) == "alice - Bookmarks")

		let seriesHTML = "<html><head><title>My Series - Author - Fandom [Archive of Our Own]</title></head><body></body></html>"
		#expect(AO3SearchResultsExtractor.extractPageTitle(fromResultsPageHTML: seriesHTML) == "My Series - Author - Fandom")
	}
}
