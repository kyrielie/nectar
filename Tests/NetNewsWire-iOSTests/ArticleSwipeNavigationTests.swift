//
//  ArticleSwipeNavigationTests.swift
//  NetNewsWire-iOSTests
//

import Articles
import CoreGraphics
import Foundation
import Testing
@testable import Nectar

@Suite("Article Swipe Navigation")
struct ArticleSwipeNavigationTests {

	private func makeArticle(
		id: String,
		title: String,
		contentHTML: String? = "<p>Initial</p>",
		kudosCount: Int? = nil,
		lastPrefaceFetchDate: Date? = nil
	) -> Article {
		Article(
			accountID: "acct-1",
			articleID: id,
			feedID: "feed-1",
			uniqueID: id,
			title: title,
			contentHTML: contentHTML,
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/\(id)",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: nil,
			kudosCount: kudosCount,
			lastPrefaceFetchDate: lastPrefaceFetchDate,
			status: ArticleStatus(articleID: id, read: false, dateArrived: Date(timeIntervalSince1970: 1_700_000_000))
		)
	}

	@Test("Adjacent lookup matches by articleID even after in-place metadata or chapter refetch")
	func adjacentArticlesMatchesRefetchedCopyByArticleID() {
		let first = makeArticle(id: "work-1", title: "First Work")
		let second = makeArticle(id: "work-2", title: "Second Work", contentHTML: "<p>Preface</p>", kudosCount: 10)
		let third = makeArticle(id: "work-3", title: "Third Work")
		let timeline = [first, second, third]

		let refetchedSecond = makeArticle(
			id: "work-2",
			title: "Second Work",
			contentHTML: "<p>Full chapter text after fetch</p>",
			kudosCount: 42,
			lastPrefaceFetchDate: Date(timeIntervalSince1970: 1_700_000_500)
		)

		// Verify Article.== treats the refetched copy as unequal to the timeline snapshot.
		#expect(second != refetchedSecond)
		#expect(timeline.firstIndex(of: refetchedSecond) == nil)

		// Verify articleID-based lookup still resolves row and both neighbors.
		#expect(SceneCoordinator.articleRow(forArticleID: refetchedSecond.articleID, in: timeline) == 1)
		let neighbors = SceneCoordinator.adjacentArticles(for: refetchedSecond, in: timeline)
		#expect(neighbors.prev?.articleID == "work-1")
		#expect(neighbors.next?.articleID == "work-3")
	}

	@Test("Adjacent lookup handles start, end, and missing articles cleanly")
	func adjacentArticlesHandlesBoundaries() {
		let first = makeArticle(id: "work-1", title: "First Work")
		let second = makeArticle(id: "work-2", title: "Second Work")
		let missing = makeArticle(id: "work-999", title: "Missing Work")
		let timeline = [first, second]

		let atStart = SceneCoordinator.adjacentArticles(for: first, in: timeline)
		#expect(atStart.prev == nil)
		#expect(atStart.next?.articleID == "work-2")

		let atEnd = SceneCoordinator.adjacentArticles(for: second, in: timeline)
		#expect(atEnd.prev?.articleID == "work-1")
		#expect(atEnd.next == nil)

		let notFound = SceneCoordinator.adjacentArticles(for: missing, in: timeline)
		#expect(notFound.prev == nil)
		#expect(notFound.next == nil)
	}

	@Test("Left-edge paging blocker is inactive when back-swipe is disabled")
	func leftEdgeBlockerInactiveWhenBackSwipeDisabled() {
		for touchX: CGFloat in [0, 12, 40, 41, 120] {
			#expect(
				ArticleViewController.shouldBlockLeftEdgePaging(
					touchX: touchX,
					backSwipeEnabled: false,
					gesturesLocked: false
				) == false
			)
		}
	}

	@Test("Left-edge paging blocker only claims touches within 40pt when back-swipe is enabled and unlocked")
	func leftEdgeBlockerActiveOnlyWithinDeadZoneWhenBackSwipeEnabled() {
		#expect(ArticleViewController.shouldBlockLeftEdgePaging(touchX: 0, backSwipeEnabled: true, gesturesLocked: false) == true)
		#expect(ArticleViewController.shouldBlockLeftEdgePaging(touchX: 20, backSwipeEnabled: true, gesturesLocked: false) == true)
		#expect(ArticleViewController.shouldBlockLeftEdgePaging(touchX: 40, backSwipeEnabled: true, gesturesLocked: false) == true)
		#expect(ArticleViewController.shouldBlockLeftEdgePaging(touchX: 40.5, backSwipeEnabled: true, gesturesLocked: false) == false)
		#expect(ArticleViewController.shouldBlockLeftEdgePaging(touchX: 120, backSwipeEnabled: true, gesturesLocked: false) == false)
	}

	@Test("Left-edge paging blocker is inactive when article gestures are locked")
	func leftEdgeBlockerInactiveWhenGesturesLocked() {
		#expect(ArticleViewController.shouldBlockLeftEdgePaging(touchX: 10, backSwipeEnabled: true, gesturesLocked: true) == false)
		#expect(ArticleViewController.shouldBlockLeftEdgePaging(touchX: 40, backSwipeEnabled: true, gesturesLocked: true) == false)
	}
}
