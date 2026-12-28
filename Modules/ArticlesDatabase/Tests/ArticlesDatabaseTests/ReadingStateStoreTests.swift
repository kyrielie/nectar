//
//  ReadingStateStoreTests.swift
//  ArticlesDatabaseTests
//
//  Verifies the scoped ReadingStateStore facade and ReadingStateStoring
//  conformance on ArticlesDatabase.
//

import Foundation
import Testing
import RSParser
import Articles
@testable import ArticlesDatabase

@Suite("ReadingStateStore", .serialized)
@MainActor
struct ReadingStateStoreTests {

	@Test("ReadingStateStore persists scroll position and kudos attempt state")
	func scrollPositionAndKudosRoundTrip() async {
		let db = TestFixtures.makeDatabase()
		let store: any ReadingStateStoring = db.readingState

		let item = TestFixtures.makeParsedItem(
			uniqueID: "reading-state-article-1",
			feedURL: "https://example.com/reading-state.json",
			ao3WorkID: "777001"
		)
		_ = await db.updateAsync(parsedItems: [item], feedID: item.feedURL, deleteOlder: false)

		let articleID = item.articleID(feedID: item.feedURL)
		let bookKey = WorkIdentity.workID(for: item, feedID: item.feedURL)

		await store.saveScrollPositionAsync(412.5, articleID: articleID)
		let syncScroll = store.fetchScrollPositionSync(articleID: articleID)
		let asyncScroll = await store.fetchScrollPositionAsync(articleID: articleID)
		#expect(syncScroll == 412.5)
		#expect(asyncScroll == 412.5)

		let initialKudos = await store.kudosAttempt(bookKey: bookKey)
		#expect(initialKudos == nil)

		await store.setKudosAttempted(bookKey: bookKey, authenticated: true)
		let recordedKudos = await store.kudosAttempt(bookKey: bookKey)
		#expect(recordedKudos != nil)
		#expect(recordedKudos?.authenticated == true)
	}
}
