import RSParser
//
//  AO3SearchResultsExtractorTests.swift
//  RSParser
//
//  Created for the Nectar fork.
//

import Foundation
import Testing
@testable import AO3Kit

@Suite struct AO3SearchResultsExtractorTests {

	private let feedURL = "https://archiveofourown.org/works?work_search%5Bquery%5D=test"

	@Test func noResultsOnPageWithNoWorkRows() {
		let outcome = AO3SearchResultsExtractor.extract(fromResultsPageHTML: "<html><body><p>No results found.</p></body></html>", feedURL: feedURL)
		guard case .noResults(let pageTitle, _) = outcome else {
			Issue.record("Expected .noResults, got \(outcome)")
			return
		}
		// No <title> element in this fixture at all -- pageTitle should
		// come back nil, not crash or return an empty string.
		#expect(pageTitle == nil)
	}

	@Test func noResultsPageStillCarriesPageTitle() {
		// AO3 serves a real, titled page even for a zero-result search
		// (see LocalAccountDelegate.createFeed's AO3 branch and the
		// investigation doc's open question on #1 -- a zero-result feed
		// shouldn't be left "Untitled" either).
		let html = "<html><head><title>Some Rare Fandom - Works | Archive of Our Own</title></head><body><p>No results found. Try again with fewer options.</p></body></html>"
		let outcome = AO3SearchResultsExtractor.extract(fromResultsPageHTML: html, feedURL: feedURL)
		guard case .noResults(let pageTitle, _) = outcome else {
			Issue.record("Expected .noResults, got \(outcome)")
			return
		}
		#expect(pageTitle == "Some Rare Fandom")
	}

	@Test func totalPagesReadFromPaginationWidgetOnSuccess() throws {
		// ao3-search-results.html itself has no pagination widget (see
		// extractsBothRowsInDocumentOrder's own comment) -- this wraps the
		// same two work rows with a minimal ol.pagination widget appended,
		// matching the shape AO3ListingPagination.totalPages(_:) reads
		// (already confirmed against real markup for series listings).
		let workRowsHTML = htmlFixtureString("ao3-search-results.html")
		let html = workRowsHTML + "<ol class=\"pagination\"><li><a href=\"?page=1\">1</a></li><li><a href=\"?page=2\">2</a></li><li class=\"next\"><a href=\"?page=2\">Next</a></li></ol>"
		let outcome = AO3SearchResultsExtractor.extract(fromResultsPageHTML: html, feedURL: feedURL)
		guard case .success(_, _, _, let totalPages) = outcome else {
			Issue.record("Expected .success, got \(outcome)")
			return
		}
		#expect(totalPages == 2)
	}

	@Test func totalPagesNilWhenNoPaginationWidget() throws {
		let outcome = AO3SearchResultsExtractor.extract(fromResultsPageHTML: htmlFixtureString("ao3-search-results.html"), feedURL: feedURL)
		guard case .success(_, _, _, let totalPages) = outcome else {
			Issue.record("Expected .success, got \(outcome)")
			return
		}
		#expect(totalPages == nil)
	}

	@Test func totalPagesCarriedOnNoResultsToo() {
		// A zero-result response for an otherwise-nonempty search can
		// still render a pagination widget with the true total -- see
		// AO3SearchResultsOutcome.noResults's own doc comment on why this
		// lets a caller self-correct a stale cached total.
		let html = "<html><head><title>Some Rare Fandom - Works | Archive of Our Own</title></head><body><p>No results found.</p><ol class=\"pagination\"><li><a href=\"?page=1\">1</a></li><li><a href=\"?page=9\">9</a></li></ol></body></html>"
		let outcome = AO3SearchResultsExtractor.extract(fromResultsPageHTML: html, feedURL: feedURL)
		guard case .noResults(_, let totalPages) = outcome else {
			Issue.record("Expected .noResults, got \(outcome)")
			return
		}
		#expect(totalPages == 9)
	}

	@Test func registrationRequiredDetected() {
		let html = "<html><body><div id=\"signin\"><h3 class=\"heading\">Sorry!</h3><p>This work is only available to registered users of the Archive.</p></div></body></html>"
		let outcome = AO3SearchResultsExtractor.extract(fromResultsPageHTML: html, feedURL: feedURL)
		guard case .registrationRequired = outcome else {
			Issue.record("Expected .registrationRequired, got \(outcome)")
			return
		}
	}

	@Test func extractsBothRowsInDocumentOrder() throws {
		let html = htmlFixtureString("ao3-search-results.html")
		let outcome = AO3SearchResultsExtractor.extract(fromResultsPageHTML: html, feedURL: feedURL)
		guard case .success(let items, _, let pageTitle, _) = outcome else {
			Issue.record("Expected .success, got \(outcome)")
			return
		}
		#expect(items.count == 2)
		#expect(items.map(\.ao3WorkID) == ["11111111", "22222222"])
		// This fixture is a synthetic <body>-only fragment with no <title>
		// at all (see its own header comment) -- pageTitle should come
		// back nil here, not crash.
		#expect(pageTitle == nil)
	}

	@Test func pageTitleSuffixStrippedAndTrimmed() {
		// Exact suffix AO3 renders on every search/tag-listing page --
		// confirmed against the real ao3-search-results-tdwp.html fixture
		// (Account module) used by AO3SeriesNavigatorTests, which has
		// <title>The Devil Wears Prada (2006) - Works | Archive of Our
		// Own</title>.
		let html = "<html><head><title>The Devil Wears Prada (2006) - Works | Archive of Our Own</title></head><body></body></html>"
		#expect(AO3SearchResultsExtractor.extractPageTitle(fromResultsPageHTML: html) == "The Devil Wears Prada (2006)")
	}

	@Test func pageTitleWithoutExpectedSuffixPassedThroughAsIs() {
		// A title that doesn't carry the expected suffix (future AO3
		// markup change, or an untested page shape) is still passed
		// through rather than discarded -- see extractPageTitle's own
		// doc comment.
		let html = "<html><head><title>Something Unexpected</title></head><body></body></html>"
		#expect(AO3SearchResultsExtractor.extractPageTitle(fromResultsPageHTML: html) == "Something Unexpected")
	}

	@Test func emptyPageTitleReturnsNil() {
		let html = "<html><head><title></title></head><body></body></html>"
		#expect(AO3SearchResultsExtractor.extractPageTitle(fromResultsPageHTML: html) == nil)
	}

	// MARK: - Row 1: single author, single series-free work

	@Test func singleAuthorRowFields() throws {
		let item = try extractedItem(workID: "11111111")
		#expect(item.title == "A Single Work")
		#expect(item.url == "https://archiveofourown.org/works/11111111")
		#expect(item.authors?.count == 1)
		#expect(item.authors?.first?.name == "onlyauthor")
		#expect(item.authors?.first?.url == "https://archiveofourown.org/users/onlyauthor/pseuds/onlyauthor")
		#expect(item.fandoms == ["Some Fandom"])
		#expect(item.warnings == ["No Archive Warnings Apply"])
		#expect(item.tags == Set(["Fluff", "One Shot"]))
		#expect(item.wordCount == 1234)
		#expect(item.chapterCurrent == 1)
		#expect(item.chapterTotal == 1)
		#expect(item.isComplete == true)
		#expect(item.series == nil)
		#expect(item.summary?.contains("Two paragraphs of summary.") == true)
		#expect(item.language == "English")
		#expect(item.kudosCount == 10)
		#expect(item.hitCount == 200)
		// Row 1's stats block has no Comments/Bookmarks rows -- confirms
		// their absence stays nil rather than crashing or picking up
		// row 2's values.
		#expect(item.commentCount == nil)
		#expect(item.bookmarkCount == nil)
	}

	@Test func datetimeParsedAsUTCDayGranularity() throws {
		// "01 Jan 2026" -- fixed to UTC by the extractor's own formatter
		// (see AO3SearchResultsExtractor.datetimeFormatter's doc comment
		// for why), so this is deterministic across machines/timezones.
		let item = try extractedItem(workID: "11111111")
		var expected = DateComponents()
		expected.year = 2026
		expected.month = 1
		expected.day = 1
		var utcCalendar = Calendar(identifier: .gregorian)
		utcCalendar.timeZone = try #require(TimeZone(identifier: "UTC"))
		#expect(item.dateModified == utcCalendar.date(from: expected))
		// datePublished is never set from a search-results row -- AO3
		// doesn't expose original publish date on this page at all, only
		// "last updated" -- so Article.logicalDatePublished's fallback
		// chain reaches dateModified for these items.
		#expect(item.datePublished == nil)
	}

	// MARK: - Row 2: co-authored, multi-series, WIP with unknown chapter total

	@Test func coAuthoredRowHasBothAuthors() throws {
		let item = try extractedItem(workID: "22222222")
		let names = Set(item.authors?.compactMap(\.name) ?? [])
		#expect(names == ["firstauthor", "secondauthor"])
	}

	@Test func multiSeriesRowHasBothMemberships() throws {
		let item = try extractedItem(workID: "22222222")
		let series = try #require(item.series)
		#expect(series.count == 2)
		#expect(series.contains { $0.name == "The First Series" && $0.index == 2 && $0.ao3ID == "333333" })
		#expect(series.contains { $0.name == "The Second Series" && $0.index == 7 && $0.ao3ID == "444444" })
	}

	@Test func unknownChapterTotalLeavesTotalNilAndNotComplete() throws {
		let item = try extractedItem(workID: "22222222")
		#expect(item.chapterCurrent == 3)
		#expect(item.chapterTotal == nil)
		#expect(item.isComplete == false)
	}

	@Test func multipleWarningTagsAndCategorySpansCollected() throws {
		let item = try extractedItem(workID: "22222222")
		#expect(item.warnings == ["Rape/Non-Con", "Major Character Death"])
		#expect(item.categories == ["F/M", "Other"])
		#expect(item.relationships == ["Character A/Character B"])
		#expect(item.characters == ["Character A", "Character B"])
	}

	@Test func allFourStatsCountsPresentOnRow2() throws {
		// Row 2's stats block has Comments/Kudos/Bookmarks/Hits all
		// present (unlike row 1, which only has Kudos/Hits) -- confirms
		// all four selectors independently, not just their absence.
		let item = try extractedItem(workID: "22222222")
		#expect(item.commentCount == 5)
		#expect(item.kudosCount == 99)
		#expect(item.bookmarkCount == 3)
		#expect(item.hitCount == 1000)
		#expect(item.language == "English")
	}

	// MARK: - dateBookmarked (div.user p.datetime)

	@Test func dateBookmarkedReadsUserDivNotHeaderDiv() throws {
		// ao3-bookmarks.html's row carries two different p.datetime values --
		// div.header's (10 Feb 2026, the work's own last-updated date) and
		// div.user's (15 Feb 2026, when this bookmark was made). Confirms
		// dateBookmarked(fromLI:) reads div.user's specifically, not just
		// whichever p.datetime happens to come first in document order.
		let html = htmlFixtureString("ao3-bookmarks.html")
		let outcome = AO3SearchResultsExtractor.extract(fromResultsPageHTML: html, feedURL: feedURL)
		guard case .success(let items, _, _, _) = outcome else {
			Issue.record("Expected .success, got \(outcome)")
			return
		}
		let item = try #require(items.first { $0.ao3WorkID == "33333333" })

		var expectedBookmarked = DateComponents()
		expectedBookmarked.year = 2026
		expectedBookmarked.month = 2
		expectedBookmarked.day = 15
		var utcCalendar = Calendar(identifier: .gregorian)
		utcCalendar.timeZone = try #require(TimeZone(identifier: "UTC"))
		#expect(item.dateBookmarked == utcCalendar.date(from: expectedBookmarked))

		// dateModified stays div.header's date, unaffected by div.user's
		// presence -- the two selectors must not cross-contaminate.
		var expectedModified = DateComponents()
		expectedModified.year = 2026
		expectedModified.month = 2
		expectedModified.day = 10
		#expect(item.dateModified == utcCalendar.date(from: expectedModified))
	}

	@Test func dateBookmarkedNilOnPlainSearchResultsRow() throws {
		// ao3-search-results.html rows have no div.user block at all --
		// dateBookmarked(fromLI:) should return nil rather than falling
		// back to some other p.datetime on the row.
		let item = try extractedItem(workID: "11111111")
		#expect(item.dateBookmarked == nil)
	}

	// MARK: - Helpers

	private func extractedItem(workID: String) throws -> ParsedItem {
		let html = htmlFixtureString("ao3-search-results.html")
		let outcome = AO3SearchResultsExtractor.extract(fromResultsPageHTML: html, feedURL: feedURL)
		guard case .success(let items, _, _, _) = outcome else {
			Issue.record("Expected .success, got \(outcome)")
			throw TestError.unexpectedOutcome
		}
		return try #require(items.first { $0.ao3WorkID == workID })
	}

	private enum TestError: Error {
		case unexpectedOutcome
	}

	// MARK: - Archive lock (isRestricted)

	@Test func restrictedRowReportsTrueAndOthersFalse() throws {
		// Real capture: exactly one row in this page carries the lock icon
		// (work 15082802).
		let html = htmlFixtureString("ao3-search-results-tdwp.html")
		let outcome = AO3SearchResultsExtractor.extract(fromResultsPageHTML: html, feedURL: feedURL)
		guard case .success(let items, _, _, _) = outcome else {
			Issue.record("Expected .success, got \(outcome)")
			return
		}
		#expect(items.allSatisfy { $0.isRestricted != nil })
		#expect(items.filter { $0.isRestricted == true }.map(\.ao3WorkID) == ["15082802"])
		#expect(items.filter { $0.isRestricted == false }.count == items.count - 1)
	}

	@Test func rowWithoutLockMarkupReportsFalse() throws {
		let html = htmlFixtureString("ao3-search-results.html")
		let outcome = AO3SearchResultsExtractor.extract(fromResultsPageHTML: html, feedURL: feedURL)
		guard case .success(let items, _, _, _) = outcome else {
			Issue.record("Expected .success, got \(outcome)")
			return
		}
		#expect(!items.isEmpty)
		#expect(items.allSatisfy { $0.isRestricted == false })
	}

	@Test func anonymousBlurbExtractsAnonymousAuthor() throws {
		let html = """
		<html><body>
		<ol class="work index group">
		  <li id="work_999123" class="work blurb group work-999123">
		    <div class="header module">
		      <h4 class="heading">
		        <a href="/works/999123">Anonymous Blurb Work</a>
		        by Anonymous
		        for <a href="/users/recipient">recipient</a>
		      </h4>
		      <h5 class="fandoms heading"><a class="tag" href="/tags/Test">Test Fandom</a></h5>
		    </div>
		    <dl class="stats"><dd class="words">2,500</dd><dd class="chapters">1/1</dd></dl>
		  </li>
		</ol>
		</body></html>
		"""
		let outcome = AO3SearchResultsExtractor.extract(fromResultsPageHTML: html, feedURL: feedURL)
		guard case .success(let items, _, _, _) = outcome else {
			Issue.record("Expected .success, got \(outcome)")
			return
		}
		#expect(items.count == 1)
		#expect(items.first?.authors?.first?.name == "Anonymous")
		#expect(items.first?.authors?.first?.url == nil)
	}
}
