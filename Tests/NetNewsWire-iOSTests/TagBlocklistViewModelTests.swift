//
//  TagBlocklistViewModelTests.swift
//  NetNewsWire-iOSTests
//

import XCTest
import ArticlesDatabase
@testable import Nectar

final class TagBlocklistViewModelTests: XCTestCase {

	func testArticleTagCategoryFilterDisplayTitlesAreNonEmpty() {
		let expected: [(ArticleTagCategory, String)] = [
			(.fandom, "Fandoms"),
			(.relationship, "Relationships"),
			(.character, "Characters"),
			(.freeform, "Additional Tags"),
			(.rating, "Ratings"),
			(.warning, "Archive Warnings"),
			(.category, "Categories"),
			(.author, "Authors"),
			(.title, "Title Keywords"),
			(.work, "Works")
		]
		for (category, title) in expected {
			XCTAssertEqual(category.filterDisplayTitle, title)
		}
	}
}
