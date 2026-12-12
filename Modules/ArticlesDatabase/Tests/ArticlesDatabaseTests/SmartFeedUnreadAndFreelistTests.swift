//
//  SmartFeedUnreadAndFreelistTests.swift
//  ArticlesDatabaseTests
//
//  Verifies Pass 14 SQL unread pushdown for smart-feed queries (starred, loved,
//  today, lastOpened, orphaned) and PRAGMA freelist space reporting.
//

import Testing
import Foundation
import RSParser
import Articles
@testable import ArticlesDatabase

@Suite("Smart-feed SQL unread queries and freelist reporting")
@MainActor
struct SmartFeedUnreadAndFreelistTests {

	@Test("unread smart-feed queries filter read=0 in SQL across starred, loved, today, lastOpened, and orphaned")
	func unreadSmartFeedQueriesFilterReadInSQL() async throws {
		let db = TestFixtures.makeDatabase()
		let items: Set<ParsedItem> = [
			TestFixtures.makeParsedItem(uniqueID: "u-unread", feedURL: "https://example.com/feed", title: "Unread Work", contentHTML: "<p>Body 1</p>", ao3WorkID: "4001"),
			TestFixtures.makeParsedItem(uniqueID: "u-read", feedURL: "https://example.com/feed", title: "Read Work", contentHTML: "<p>Body 2</p>", ao3WorkID: "4002")
		]
		_ = await db.updateAsync(parsedItems: items, feedID: "feed-1", deleteOlder: false)

		let unreadID = TestFixtures.workID(feedID: "feed-1", uniqueID: "u-unread", ao3WorkID: "4001")
		let readID = TestFixtures.workID(feedID: "feed-1", uniqueID: "u-read", ao3WorkID: "4002")

		_ = await db.markAsync(articleIDs: [readID], statusKey: .read, flag: true)
		_ = await db.markAsync(articleIDs: [unreadID, readID], statusKey: .starred, flag: true)
		_ = await db.markAsync(articleIDs: [unreadID, readID], statusKey: .loved, flag: true)
		await db.recordBookOpenedAsync(articleID: unreadID)
		await db.recordBookOpenedAsync(articleID: readID)

		let feedIDs: Set<String> = ["feed-1"]
		let unreadToday = await db.fetchUnreadTodayArticlesAsync(feedIDs: feedIDs)
		let unreadStarred = await db.fetchUnreadStarredArticlesAsync(feedIDs: feedIDs)
		let unreadLoved = await db.fetchUnreadLovedArticlesAsync(feedIDs: feedIDs)
		let unreadLastOpened = await db.fetchUnreadLastOpenedArticlesAsync(feedIDs: feedIDs)

		#expect(Set(unreadToday.map(\.articleID)) == [unreadID])
		#expect(Set(unreadStarred.map(\.articleID)) == [unreadID])
		#expect(Set(unreadLoved.map(\.articleID)) == [unreadID])
		#expect(Set(unreadLastOpened.map(\.articleID)) == [unreadID])
		#expect(unreadStarred.first?.hasContent == true)

		// Remove shelf memberships so both works become orphaned, then verify unread orphan query.
		db.queue.runInDatabaseSync { database in
			_ = database.executeUpdate("DELETE FROM shelfMemberships WHERE feedID = ?;", withArgumentsIn: ["feed-1"])
		}
		let unreadOrphaned = await db.fetchUnreadOrphanedArticlesAsync()
		#expect(Set(unreadOrphaned.map(\.articleID)) == [unreadID])
	}

	@Test("fetchFreelistInfoAsync reports reclaimable pages after clearing large content and drops to zero after vacuum")
	func freelistInfoTracksReclaimableSpace() async throws {
		let db = TestFixtures.makeDatabase()
		let largeBody = "<p>" + String(repeating: "Chapter text for freelist measurement. ", count: 2_500) + "</p>"
		var items: Set<ParsedItem> = []
		var workIDs: Set<String> = []
		for i in 1...10 {
			let uid = "free-\(i)"
			let ao3ID = "\(5000 + i)"
			items.insert(TestFixtures.makeParsedItem(uniqueID: uid, feedURL: "https://example.com/feed", title: "Work \(i)", contentHTML: largeBody, ao3WorkID: ao3ID))
			workIDs.insert(TestFixtures.workID(feedID: "feed-1", uniqueID: uid, ao3WorkID: ao3ID))
		}
		_ = await db.updateAsync(parsedItems: items, feedID: "feed-1", deleteOlder: false)

		await db.clearContentHTMLAsync(articleIDs: workIDs)
		let afterClear = await db.fetchFreelistInfoAsync()
		#expect(afterClear.pageSize > 0)
		#expect(afterClear.pageCount > 0)
		#expect(afterClear.freelistCount > 0)
		#expect(afterClear.reclaimableBytes > 0)

		await db.vacuum()
		let afterVacuum = await db.fetchFreelistInfoAsync()
		#expect(afterVacuum.freelistCount == 0)
		#expect(afterVacuum.reclaimableBytes == 0)
	}
}
