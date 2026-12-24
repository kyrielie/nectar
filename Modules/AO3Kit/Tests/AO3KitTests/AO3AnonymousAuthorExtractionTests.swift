//
//  AO3AnonymousAuthorExtractionTests.swift
//  AO3KitTests
//

import XCTest
@testable import AO3Kit

final class AO3AnonymousAuthorExtractionTests: XCTestCase {

	func testChapterExtractorExtractsAnonymousAuthor() {
		let html = """
		<html><body>
		  <dl class="work meta group">
		    <dt class="fandom tags">Fandom:</dt>
		    <dd class="fandom tags"><ul class="commas"><li><a class="tag" href="/tags/Test">Test Fandom</a></li></ul></dd>
		  </dl>
		  <div id="workskin">
		    <div class="preface group">
		      <h2 class="title heading">Masked Work</h2>
		      <h3 class="byline heading">Anonymous</h3>
		    </div>
		    <div id="chapters"><div class="userstuff"><p>Story body.</p></div></div>
		  </div>
		</body></html>
		"""
		let result = AO3ChapterHTMLExtractor.extract(fromWorkPageHTML: html)
		guard case .success(let extraction) = result else {
			XCTFail("Expected successful extraction, got \(result)")
			return
		}
		XCTAssertEqual(extraction.metadata.authors.count, 1)
		let author = extraction.metadata.authors.first
		XCTAssertEqual(author?.name, "Anonymous")
		XCTAssertNil(author?.url)
	}

	func testSearchResultsExtractorExtractsAnonymousAuthor() {
		let html = """
		<html><body>
		  <ol class="work index group">
		    <li id="work_999999" class="work blurb group work-999999">
		      <div class="header module">
		        <h4 class="heading">
		          <a href="/works/999999">Hidden Fic</a>
		          by Anonymous
		        </h4>
		        <h5 class="fandoms heading"><a class="tag" href="/tags/Test">Test Fandom</a></h5>
		      </div>
		      <dl class="stats"><dd class="words">1,000</dd><dd class="chapters">1/1</dd></dl>
		    </li>
		  </ol>
		</body></html>
		"""
		let outcome = AO3SearchResultsExtractor.extract(
			fromResultsPageHTML: html,
			feedURL: "https://archiveofourown.org/works/search"
		)
		guard case .success(let items, _, _, _) = outcome else {
			XCTFail("Expected .success, got \(outcome)")
			return
		}
		XCTAssertEqual(items.count, 1)
		let author = items.first?.authors?.first
		XCTAssertEqual(author?.name, "Anonymous")
		XCTAssertNil(author?.url)
	}
}
