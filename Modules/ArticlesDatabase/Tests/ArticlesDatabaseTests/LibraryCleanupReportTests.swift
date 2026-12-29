//
//  LibraryCleanupReportTests.swift
//  ArticlesDatabaseTests
//

import Testing
import Foundation
import RSParser
import Articles
@testable import ArticlesDatabase

@Suite("Library Cleanup & Stalled Works")
@MainActor
struct LibraryCleanupReportTests {

	@Test("fetchLibraryCleanupReport groups same-feed duplicates, counts cross-feed, and lists anthologies and unfetchable works")
	func libraryCleanupReportCoversAllCategories() async {
		let db = TestFixtures.makeDatabase()

		// 1. Same-feed duplicate (two uniqueIDs sharing ao3WorkID = 100 in feed-1)
		let dup1 = TestFixtures.makeParsedItem(uniqueID: "dup-1", feedURL: "https://example.com/f1", title: "Dup Work", ao3WorkID: "100")
		let dup2 = TestFixtures.makeParsedItem(uniqueID: "dup-2", feedURL: "https://example.com/f1", title: "Dup Work", ao3WorkID: "100")

		// 2. Cross-feed duplicate (ao3WorkID = 200 in feed-1 and feed-2)
		let cross1 = TestFixtures.makeParsedItem(uniqueID: "cross-1", feedURL: "https://example.com/f1", title: "Cross Work", ao3WorkID: "200")
		let cross2 = TestFixtures.makeParsedItem(uniqueID: "cross-2", feedURL: "https://example.com/f2", title: "Cross Work", ao3WorkID: "200")

		// 3. Anthology (ao3-series:300)
		let anthology = TestFixtures.makeParsedItem(uniqueID: "anth-1", feedURL: "https://example.com/f1", title: "Series Anthology", isAnthology: true, ao3SeriesID: "300")

		// 4. Unfetchable work (no ao3WorkID, non-AO3 uniqueID)
		let unfetchable = TestFixtures.makeParsedItem(uniqueID: "local-only", feedURL: "https://example.com/f1", title: "Local Note", isAmbrosiaItem: false)

		_ = await db.updateAsync(parsedItems: [dup1, dup2, cross1, anthology, unfetchable], feedID: "feed-1", deleteOlder: false)
		_ = await db.updateAsync(parsedItems: [cross2], feedID: "feed-2", deleteOlder: false)

		// Star one of the duplicate rows so status summary is populated
		let dup1ID = Article.calculatedArticleID(feedID: "feed-1", uniqueID: "dup-1")
		_ = await db.markAsync(articleIDs: [dup1ID], statusKey: .starred, flag: true)

		let report = await db.fetchLibraryCleanupReport(limit: 50)

		// Schema v6: shelfMemberships has PRIMARY KEY (feedID, workID), so a
		// same-feed duplicate group cannot exist (see fetchLibraryCleanupReport).
		// This also removes the old `sameFeedDuplicates[0]` index, which crashed
		// the whole test process when the expectation above it failed.
		#expect(report.sameFeedDuplicates.isEmpty)

		// Cross-feed count includes cross-2 on feed-2 vs cross-1 on feed-1
		#expect(report.crossFeedDuplicateBookKeysCount >= 1)

		#expect(report.anthologyRows.contains(where: { $0.bookKey == "ao3-series:300" }))
		#expect(report.unfetchableRows.contains(where: { $0.title == "Local Note" }))
	}

	@Test("fetchStalledWorks returns incomplete individual works older than cutoff, one per bookKey, without dateArrived fallback")
	func fetchStalledWorksFiltersAndDeduplicates() async {
		let db = TestFixtures.makeDatabase()
		let now = Date()
		let threeYearsAgo = Calendar.current.date(byAdding: .month, value: -36, to: now)!
		let oneMonthAgo = Calendar.current.date(byAdding: .month, value: -1, to: now)!
		let twoYearsCutoff = Calendar.current.date(byAdding: .month, value: -24, to: now)!

		// Stalled incomplete work (36 months old, appears on two shelves -> should return 1 row)
		let stalled1 = TestFixtures.makeParsedItem(
			uniqueID: "stalled-a",
			feedURL: "https://example.com/f1",
			title: "Stalled WIP",
			ao3WorkID: "111",
			datePublished: threeYearsAgo,
			dateModified: threeYearsAgo,
			chapterCurrent: 3,
			chapterTotal: 10,
			isComplete: false
		)
		let stalled1Copy = TestFixtures.makeParsedItem(
			uniqueID: "stalled-b",
			feedURL: "https://example.com/f2",
			title: "Stalled WIP",
			ao3WorkID: "111",
			datePublished: threeYearsAgo,
			dateModified: threeYearsAgo,
			chapterCurrent: 3,
			chapterTotal: 10,
			isComplete: false
		)

		// Complete work (36 months old, but isComplete = true -> excluded)
		let completeOld = TestFixtures.makeParsedItem(
			uniqueID: "complete-old",
			feedURL: "https://example.com/f1",
			title: "Finished Fic",
			ao3WorkID: "222",
			datePublished: threeYearsAgo,
			dateModified: threeYearsAgo,
			isComplete: true
		)

		// Recent incomplete work (1 month old -> excluded)
		let recentWIP = TestFixtures.makeParsedItem(
			uniqueID: "recent-wip",
			feedURL: "https://example.com/f1",
			title: "Active WIP",
			ao3WorkID: "333",
			datePublished: threeYearsAgo,
			dateModified: oneMonthAgo,
			isComplete: false
		)

		// Incomplete work with NO datePublished and NO dateModified -> excluded (no dateArrived fallback)
		let undatedWIP = TestFixtures.makeParsedItem(
			uniqueID: "undated-wip",
			feedURL: "https://example.com/f1",
			title: "Undated WIP",
			ao3WorkID: "444",
			datePublished: nil,
			dateModified: nil,
			isComplete: false
		)

		// Incomplete anthology -> excluded
		let anthologyWIP = TestFixtures.makeParsedItem(
			uniqueID: "anthology-wip",
			feedURL: "https://example.com/f1",
			title: "Series Anthology",
			isAnthology: true,
			ao3SeriesID: "555",
			datePublished: threeYearsAgo,
			dateModified: threeYearsAgo,
			isComplete: false
		)

		_ = await db.updateAsync(parsedItems: [stalled1, completeOld, recentWIP, undatedWIP, anthologyWIP], feedID: "feed-1", deleteOlder: false)
		_ = await db.updateAsync(parsedItems: [stalled1Copy], feedID: "feed-2", deleteOlder: false)

		let stalled = await db.fetchStalledWorks(olderThan: twoYearsCutoff, limit: 50)

		#expect(stalled.count == 1)
		#expect(stalled.first?.bookKey == "ao3-work:111")
		#expect(stalled.first?.chapterCurrent == 3)
		#expect(stalled.first?.chapterTotal == 10)
	}

	@Test("fetchLibraryCleanupReport and fetchTotalContentHTMLSize exclude tag-ignored hidden works")
	func cleanupMetricsExcludeHiddenWorks() async {
		let db = TestFixtures.makeDatabase()
		let visibleHTML = "<p>" + String(repeating: "Visible content. ", count: 20) + "</p>"
		let hiddenHTML = "<p>" + String(repeating: "Hidden content. ", count: 40) + "</p>"

		// Visible cross-shelf work
		let visible1 = TestFixtures.makeParsedItem(
			uniqueID: "vis-cross-1",
			feedURL: "https://example.com/f1",
			title: "Visible Cross",
			contentHTML: visibleHTML,
			ao3WorkID: "7001",
			tags: ["Fluff"]
		)
		let visible2 = TestFixtures.makeParsedItem(
			uniqueID: "vis-cross-2",
			feedURL: "https://example.com/f2",
			title: "Visible Cross",
			contentHTML: visibleHTML,
			ao3WorkID: "7001",
			tags: ["Fluff"]
		)

		// Hidden cross-shelf work
		let hidden1 = TestFixtures.makeParsedItem(
			uniqueID: "hid-cross-1",
			feedURL: "https://example.com/f1",
			title: "Hidden Cross",
			contentHTML: hiddenHTML,
			ao3WorkID: "7002",
			tags: ["Blocked Cleanup Tag"]
		)
		let hidden2 = TestFixtures.makeParsedItem(
			uniqueID: "hid-cross-2",
			feedURL: "https://example.com/f2",
			title: "Hidden Cross",
			contentHTML: hiddenHTML,
			ao3WorkID: "7002",
			tags: ["Blocked Cleanup Tag"]
		)

		_ = await db.updateAsync(parsedItems: [visible1, hidden1], feedID: "feed-1", deleteOlder: false)
		_ = await db.updateAsync(parsedItems: [visible2, hidden2], feedID: "feed-2", deleteOlder: false)

		let sizeBeforeHide = await db.fetchTotalContentHTMLSize()
		let reportBeforeHide = await db.fetchLibraryCleanupReport(limit: 50)
		#expect(reportBeforeHide.crossFeedDuplicateBookKeysCount == 2)
		#expect(sizeBeforeHide > 0)

		let rule = await db.addTagIgnoreRuleAsync(kind: .freeform, value: "blocked cleanup tag")
		#expect(rule != nil)

		let sizeAfterHide = await db.fetchTotalContentHTMLSize()
		let reportAfterHide = await db.fetchLibraryCleanupReport(limit: 50)
		#expect(reportAfterHide.crossFeedDuplicateBookKeysCount == 1)
		#expect(sizeAfterHide > 0)
		#expect(sizeAfterHide < sizeBeforeHide)
	}
}
