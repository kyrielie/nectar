//
//  WorkRevisionsAndActivityStoresTests.swift
//  ArticlesDatabaseTests
//
//  Verifies the scoped WorkRevisionsStore and ActivityHistoryStore facades
//  and protocol conformances on ArticlesDatabase.
//

import Foundation
import Testing
import Articles
@testable import ArticlesDatabase

@Suite("WorkRevisionsStore and ActivityHistoryStore")
@MainActor
struct WorkRevisionsAndActivityStoresTests {

	@Test("WorkRevisionsStore satisfies WorkRevisionsStoring for save, fetch, and delete")
	func workRevisionsStoreRoundTrip() async {
		let db = TestFixtures.makeDatabase()
		let item = TestFixtures.makeParsedItem(
			uniqueID: "store-rev-1",
			feedURL: "https://example.com/feed",
			title: "Store Test Work",
			contentHTML: "<div id=\"workskin\">v1</div>",
			ao3WorkID: "store-rev-1"
		)
		_ = await db.updateAsync(parsedItems: [item], feedID: "feed-1", deleteOlder: false)
		let workID = TestFixtures.workID(feedID: "feed-1", uniqueID: "store-rev-1", ao3WorkID: "store-rev-1")

		let store: any WorkRevisionsStoring = db.workRevisions
		let now = Date(timeIntervalSince1970: 1_700_000_000)

		await store.saveWorkRevision(
			workID: workID,
			source: "ao3",
			status: "archived",
			contentHash: "hash-a",
			firstSeenAt: now,
			lastSeenAt: now,
			wordCount: 500,
			chapterCount: 1,
			isProtected: false,
			changeSummary: "Initial archive",
			chapterHashesJSON: nil,
			contentHTML: "<div id=\"workskin\">archived</div>"
		)

		let revisions = await store.fetchWorkRevisionsAsync(workID: workID)
		#expect(revisions.count == 1)
		#expect(revisions[0].contentHash == "hash-a")

		let deleted = await store.deleteWorkRevision(workID: workID, revisionID: revisions[0].revisionID)
		#expect(deleted == true)
		#expect((await store.fetchWorkRevisionsAsync(workID: workID)).isEmpty)
	}

	@Test("ActivityHistoryStore satisfies ActivityHistoryStoring for insert, fetch, and clear")
	func activityHistoryStoreRoundTrip() async {
		let db = TestFixtures.makeDatabase()
		let store: any ActivityHistoryStoring = db.activityHistory

		let now = Date(timeIntervalSince1970: 1_700_000_000)
		store.insertActivityEvent(
			ActivityEvent(
				kind: .statusChange,
				workID: "w-1",
				occurredAt: now,
				payload: .statusChange(key: "loved", value: true, title: "Title", author: "Author")
			)
		)
		store.insertSearchEvent(
			ActivityEvent(
				kind: .search,
				workID: nil,
				occurredAt: now.addingTimeInterval(5),
				payload: .search(query: "slow burn", filterSummary: nil, resultCount: 4)
			)
		)

		let all = await store.fetchActivityEventsAsync()
		#expect(all.count == 2)

		let searches = await store.fetchActivityEventsAsync(kind: .search)
		#expect(searches.count == 1)

		store.clearSearchHistory()
		#expect((await store.fetchActivityEventsAsync(kind: .search)).isEmpty)
		#expect((await store.fetchActivityEventsAsync()).count == 1)

		store.clearAllActivityEvents()
		#expect((await store.fetchActivityEventsAsync()).isEmpty)
	}
}
