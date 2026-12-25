//
//  TimelineMarkAllAndScrollGuardTests.swift
//  NetNewsWire-iOSTests
//

import Articles
import Foundation
import Testing
@testable import Nectar

@Suite("Timeline Mark All & Scroll Guard")
struct TimelineMarkAllAndScrollGuardTests {

	private func makeArticle(id: String, read: Bool = false) -> Article {
		Article(
			accountID: "acct-1",
			articleID: id,
			feedID: "feed-1",
			uniqueID: id,
			title: "Work \(id)",
			contentHTML: "<p>Body</p>",
			contentText: nil,
			markdown: nil,
			url: "https://example.com/\(id)",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: nil,
			status: ArticleStatus(articleID: id, read: read, dateArrived: Date(timeIntervalSince1970: 1_700_000_000))
		)
	}

	@MainActor
	@Test func markAllAsReadActionCapturesSnapshotEvenIfCurrentArticlesChange() {
		let shelfA = [makeArticle(id: "a1"), makeArticle(id: "a2")]
		let shelfB = [makeArticle(id: "b1")]

		var liveArticles = shelfA
		var markedArticleIDs: [String] = []

		let actions = MainTimelineModernViewController.makeMarkAllSheetActions(
			snapshotArticles: liveArticles,
			markRead: { articles in
				markedArticleIDs = articles.map(\.articleID)
			},
			markLoved: { _ in },
			markReadLater: { _ in }
		)

		// Simulate switching shelves before the user taps "Mark All as Read".
		liveArticles = shelfB
		#expect(liveArticles.map(\.articleID) == ["b1"])

		guard let markReadAction = actions.first else {
			Issue.record("Expected Mark All as Read action")
			return
		}
		#expect(markReadAction.isEnabled == true)
		markReadAction.handler()

		#expect(markedArticleIDs == ["a1", "a2"])
	}

	@MainActor
	@Test func scrollRestoreGuardBlocksRestorationWhileActivelyScrolling() {
		#expect(MainTimelineModernViewController.shouldRestoreSelection(isTracking: false, isDragging: false, isDecelerating: false) == true)
		#expect(MainTimelineModernViewController.shouldRestoreSelection(isTracking: true, isDragging: false, isDecelerating: false) == false)
		#expect(MainTimelineModernViewController.shouldRestoreSelection(isTracking: false, isDragging: true, isDecelerating: false) == false)
		#expect(MainTimelineModernViewController.shouldRestoreSelection(isTracking: false, isDragging: false, isDecelerating: true) == false)
	}

	@MainActor
	@Test("shouldDeferSwipeReadToggle defers only when swiping unread non-current row while hiding read")
	func swipeReadToggleDeferral() {
		#expect(MainTimelineModernViewController.shouldDeferSwipeReadToggle(
			articleIsCurrentlyRead: false,
			isHidingReadArticles: true,
			isCurrentArticle: false
		) == true)

		#expect(MainTimelineModernViewController.shouldDeferSwipeReadToggle(
			articleIsCurrentlyRead: true,
			isHidingReadArticles: true,
			isCurrentArticle: false
		) == false)

		#expect(MainTimelineModernViewController.shouldDeferSwipeReadToggle(
			articleIsCurrentlyRead: false,
			isHidingReadArticles: false,
			isCurrentArticle: false
		) == false)

		#expect(MainTimelineModernViewController.shouldDeferSwipeReadToggle(
			articleIsCurrentlyRead: false,
			isHidingReadArticles: true,
			isCurrentArticle: true
		) == false)
	}

	@MainActor
	@Test("articlesToReconfigureOnStatusChange skips outgoing read rows when hiding read articles")
	func skipsOutgoingReadRowsOnStatusChange() {
		let outgoingRead = makeArticle(id: "outgoing-read", read: true)
		let currentRead = makeArticle(id: "current-read", read: true)
		let unread = makeArticle(id: "unread", read: false)

		let filtered = MainTimelineModernViewController.articlesToReconfigureOnStatusChange(
			[outgoingRead, currentRead, unread],
			statusKey: .read,
			isHidingReadArticles: true,
			currentArticleID: "current-read"
		)
		#expect(filtered.map(\.articleID) == ["current-read", "unread"])

		let whenShowingRead = MainTimelineModernViewController.articlesToReconfigureOnStatusChange(
			[outgoingRead, currentRead, unread],
			statusKey: .read,
			isHidingReadArticles: false,
			currentArticleID: "current-read"
		)
		#expect(whenShowingRead.map(\.articleID) == ["outgoing-read", "current-read", "unread"])

		let onStarChange = MainTimelineModernViewController.articlesToReconfigureOnStatusChange(
			[outgoingRead, currentRead],
			statusKey: .starred,
			isHidingReadArticles: true,
			currentArticleID: "current-read"
		)
		#expect(onStarChange.map(\.articleID) == ["outgoing-read", "current-read"])
	}
}
