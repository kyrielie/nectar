//
//  ReaderProgressCoordinatorTests.swift
//  NetNewsWire-iOSTests
//
//  Unit tests for ReaderProgressCoordinator covering restore gating,
//  threshold completion, sentinel rejection, page counter formatting, and
//  jump history without requiring a live WKWebView.
//

import Foundation
import Testing
@testable import Nectar

@Suite("ReaderProgressCoordinator")
@MainActor
struct ReaderProgressCoordinatorTests {

	private func makeCoordinator(
		isRestoring: Bool = false,
		isProvisional: Bool = false,
		hasCommitted: Bool = true,
		maxObservedHeight: Double = 0,
		windowScrollY: Int = 0,
		pageCounterMode: PageCounterDisplayMode = .percentage,
		onObserved: @escaping (Int, Double) -> Void = { _, _ in },
		onPageCounter: @escaping (String) -> Void = { _ in },
		onMarkRead: @escaping () -> Void = {},
		onStats: @escaping (Double) -> Void = { _ in }
	) -> ReaderProgressCoordinator {
		let bridge = ReaderJSBridge(
			webView: { nil },
			currentArticleID: { nil },
			currentGeneration: { 0 }
		)
		let coordinator = ReaderProgressCoordinator(
			jsBridge: bridge,
			currentArticle: { nil },
			stateSnapshot: {
				ReaderProgressStateSnapshot(
					isRestoringScrollPosition: isRestoring,
					isContentProvisional: isProvisional,
					hasActiveInitialScrollFetch: false,
					hasCommittedCurrentArticleLoad: hasCommitted,
					lastRenderedArticleID: "article-1",
					maxObservedScrollHeight: maxObservedHeight,
					windowScrollY: windowScrollY
				)
			},
			updateObservedScroll: onObserved,
			updatePageCounterText: onPageCounter,
			markArticleReadFromScroll: onMarkRead,
			recordStatsProgress: onStats,
			openExternalLink: { _ in }
		)
		coordinator.cachedPageCounterDisplayMode = pageCounterMode
		return coordinator
	}

	@Test("handleDidScroll ignores samples while restoring scroll position")
	func ignoresSamplesDuringRestore() {
		var observedCount = 0
		var markReadCount = 0
		let coordinator = makeCoordinator(
			isRestoring: true,
			onObserved: { _, _ in observedCount += 1 },
			onMarkRead: { markReadCount += 1 }
		)

		coordinator.handleDidScroll(scrollY: 900, scrollHeight: 1000, viewportHeight: 100)
		#expect(observedCount == 0)
		#expect(markReadCount == 0)
		#expect(coordinator.lastKnownReadingProgress == nil)
	}

	@Test("handleDidScroll ignores shrinking scrollHeight reflows")
	func ignoresShrinkingScrollHeight() {
		var observedCount = 0
		let coordinator = makeCoordinator(
			maxObservedHeight: 2000,
			onObserved: { _, _ in observedCount += 1 }
		)

		coordinator.handleDidScroll(scrollY: 500, scrollHeight: 1500, viewportHeight: 500)
		#expect(observedCount == 0)
	}

	@Test("handleDidScroll marks article read once upon reaching completion threshold")
	func marksReadOnceAtCompletionThreshold() {
		var markReadCount = 0
		var pageLabels: [String] = []
		let coordinator = makeCoordinator(
			pageCounterMode: .percentage,
			onPageCounter: { pageLabels.append($0) },
			onMarkRead: { markReadCount += 1 }
		)

		let t0 = Date(timeIntervalSince1970: 1_000)
		coordinator.handleDidScroll(scrollY: 100, scrollHeight: 1000, viewportHeight: 200, now: t0)
		#expect(markReadCount == 0)

		coordinator.handleDidScroll(scrollY: 800, scrollHeight: 1000, viewportHeight: 200, now: t0.addingTimeInterval(2))
		#expect(markReadCount == 1)
		#expect(pageLabels.last == "100%")

		coordinator.handleDidScroll(scrollY: 800, scrollHeight: 1000, viewportHeight: 200, now: t0.addingTimeInterval(4))
		#expect(markReadCount == 1)

		coordinator.resetForArticleChange()
		#expect(coordinator.didMarkReadFromScroll == false)
		#expect(coordinator.lastKnownReadingProgress == nil)
	}

	@Test("processScrollPositionPayload discards bad sentinel scrollY 33554432")
	func discardsBadSentinelScrollY() {
		var observedCount = 0
		let coordinator = makeCoordinator(
			onObserved: { _, _ in observedCount += 1 }
		)

		coordinator.processScrollPositionPayload(
			["scrollY": 33554432, "scrollHeight": 1000.0, "innerHeight": 500.0],
			targetArticleID: nil
		)
		#expect(observedCount == 0)
	}

	@Test("shouldFlushScrollState rejects uncommitted or provisional loads")
	func shouldFlushScrollStateGating() {
		#expect(ReaderProgressCoordinator.shouldFlushScrollState(
			isRestoringScrollPosition: false,
			isContentProvisional: false,
			hasActiveInitialScrollFetch: false,
			hasCommittedCurrentArticleLoad: true,
			lastRenderedArticleID: "a1",
			currentArticleID: "a1",
			maxObservedScrollHeight: 1200
		) == true)

		#expect(ReaderProgressCoordinator.shouldFlushScrollState(
			isRestoringScrollPosition: true,
			isContentProvisional: false,
			hasActiveInitialScrollFetch: false,
			hasCommittedCurrentArticleLoad: true,
			lastRenderedArticleID: "a1",
			currentArticleID: "a1",
			maxObservedScrollHeight: 1200
		) == false)

		#expect(ReaderProgressCoordinator.shouldFlushScrollState(
			isRestoringScrollPosition: false,
			isContentProvisional: false,
			hasActiveInitialScrollFetch: false,
			hasCommittedCurrentArticleLoad: false,
			lastRenderedArticleID: "a1",
			currentArticleID: "a1",
			maxObservedScrollHeight: 1200
		) == false)
	}

	@Test("jump history tracks availability and clears on pop")
	func jumpHistoryLifecycle() {
		let coordinator = makeCoordinator()
		#expect(coordinator.isScrollBackAvailable == false)

		coordinator.pushJumpOrigin(240)
		#expect(coordinator.isScrollBackAvailable == true)

		coordinator.scrollBack()
		#expect(coordinator.isScrollBackAvailable == false)
	}

	@Test("processScrollPositionPayload preserves fractional Retina scrollY instead of collapsing to zero")
	func fractionalScrollYIsPreserved() {
		var observedScrollY: Int?
		let coordinator = makeCoordinator(
			onObserved: { scrollY, _ in observedScrollY = scrollY }
		)

		coordinator.processScrollPositionPayload(
			["scrollY": 1234.5, "scrollHeight": 4000.0, "innerHeight": 800.0],
			targetArticleID: nil
		)
		#expect(observedScrollY == 1235)
	}
}
