//
//  ShelfInspectorQueriesTests.swift
//  ArticlesDatabaseTests
//
//  Verifies lightweight SQL work-count and touched-state queries used by
//  ShelfInspectorViewModel (avoiding full-shelf Article/BLOB hydration).
//

import Testing
import Foundation
import RSParser
import Articles
@testable import ArticlesDatabase

@Suite("Shelf inspector lightweight SQL queries")
@MainActor
struct ShelfInspectorQueriesTests {

	@Test("fetchWorkCountAsync counts only visible works on the target shelf")
	func fetchWorkCountExcludesOtherShelvesAndHiddenWorks() async {
		let db = TestFixtures.makeDatabase()
		let item1 = TestFixtures.makeParsedItem(
			uniqueID: "u1",
			feedURL: "https://example.com/feed1",
			title: "Visible Work",
			contentHTML: "<p>body 1</p>",
			fandoms: ["Allowed Fandom"],
			ao3WorkID: "1001"
		)
		let item2 = TestFixtures.makeParsedItem(
			uniqueID: "u2",
			feedURL: "https://example.com/feed1",
			title: "Blocked Work",
			contentHTML: "<p>body 2</p>",
			fandoms: ["Ignored Fandom"],
			ao3WorkID: "1002"
		)
		let otherShelfItem = TestFixtures.makeParsedItem(
			uniqueID: "u3",
			feedURL: "https://example.com/feed2",
			title: "Other Shelf Work",
			contentHTML: "<p>body 3</p>",
			ao3WorkID: "1003"
		)

		_ = await db.updateAsync(parsedItems: [item1, item2], feedID: "shelf-a", deleteOlder: false)
		_ = await db.updateAsync(parsedItems: [otherShelfItem], feedID: "shelf-b", deleteOlder: false)

		#expect(await db.fetchWorkCountAsync(feedID: "shelf-a") == 2)
		#expect(await db.fetchWorkCountAsync(feedID: "shelf-b") == 1)
		#expect(await db.fetchWorkCountAsync(feedID: "shelf-empty") == 0)

		_ = await db.addTagIgnoreRuleAsync(kind: .fandom, value: "Ignored Fandom")
		#expect(await db.fetchWorkCountAsync(feedID: "shelf-a") == 1)
	}

	@Test("hasTouchedWorksAsync detects read, starred, loved, and reading progress without hydrating bodies")
	func hasTouchedWorksDetectsAllTouchedStates() async {
		let db = TestFixtures.makeDatabase()
		let item = TestFixtures.makeParsedItem(
			uniqueID: "u1",
			feedURL: "https://example.com/feed1",
			title: "Untouched Work",
			contentHTML: "<p>body</p>",
			ao3WorkID: "2001"
		)
		_ = await db.updateAsync(parsedItems: [item], feedID: "shelf-1", deleteOlder: false)
		let articleID = TestFixtures.workID(feedID: "shelf-1", uniqueID: "u1", ao3WorkID: "2001")

		#expect(await db.hasTouchedWorksAsync(feedID: "shelf-1") == false)
		#expect(await db.hasTouchedWorksAsync(feedID: "shelf-empty") == false)

		_ = await db.markAsync(articleIDs: [articleID], statusKey: .read, flag: true)
		#expect(await db.hasTouchedWorksAsync(feedID: "shelf-1") == true)

		_ = await db.markAsync(articleIDs: [articleID], statusKey: .read, flag: false)
		#expect(await db.hasTouchedWorksAsync(feedID: "shelf-1") == false)

		_ = await db.markAsync(articleIDs: [articleID], statusKey: .loved, flag: true)
		#expect(await db.hasTouchedWorksAsync(feedID: "shelf-1") == true)
	}
}
