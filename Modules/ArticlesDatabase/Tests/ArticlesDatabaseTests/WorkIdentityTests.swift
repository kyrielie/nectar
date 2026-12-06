//
//  WorkIdentityTests.swift
//  ArticlesDatabaseTests
//

import Testing
@testable import ArticlesDatabase
import Articles

@Suite("WorkIdentity")
struct WorkIdentityTests {

	@Test("AO3 work uses ao3-work:<id> from ao3WorkID or bookKey")
	func ao3WorkBranch() {
		let fromWorkID = WorkIdentity.workID(
			feedID: "feed-1",
			uniqueID: "https://archiveofourown.org/works/12345",
			ao3WorkID: "12345",
			bookKey: nil,
			isAmbrosiaItem: false
		)
		#expect(fromWorkID == "ao3-work:12345")

		let fromBookKey = WorkIdentity.workID(
			feedID: "feed-2",
			uniqueID: "item-2",
			ao3WorkID: nil,
			bookKey: "ao3-work:99999",
			isAmbrosiaItem: true
		)
		#expect(fromBookKey == "ao3-work:99999")
	}

	@Test("Unfetched series placeholder preserves series-placeholder-<id>")
	func seriesPlaceholderBranch() {
		let id = WorkIdentity.workID(
			feedID: "feed-1",
			uniqueID: "series-placeholder-54321",
			ao3WorkID: nil,
			bookKey: nil,
			isAmbrosiaItem: false
		)
		#expect(id == "series-placeholder-54321")
	}

	@Test("Ambrosia non-AO3 book uses ambrosia:<uniqueID>")
	func ambrosiaNonAO3Branch() {
		let id = WorkIdentity.workID(
			feedID: "ambrosia-feed",
			uniqueID: "calibre-book-42",
			ao3WorkID: nil,
			bookKey: nil,
			isAmbrosiaItem: true
		)
		#expect(id == "ambrosia:calibre-book-42")
	}

	@Test("Generic RSS/Atom/JSON feed item namespaces by feedID + uniqueID")
	func genericFeedItemBranch() {
		let id1 = WorkIdentity.workID(feedID: "feed-a", uniqueID: "1")
		let id2 = WorkIdentity.workID(feedID: "feed-b", uniqueID: "1")
		#expect(id1.hasPrefix("feed-item:"))
		#expect(id2.hasPrefix("feed-item:"))
		#expect(id1 != id2)
		#expect(id1 == "feed-item:\(Article.calculatedArticleID(feedID: "feed-a", uniqueID: "1"))")
	}
}
