//
//  ColdLaunchScrollRestoreTests.swift
//  NetNewsWire-iOSTests
//
//  Regression coverage for cold-launch WebView loading and reading progress
//  preservation (WebViewPool dequeue selection, scrollRestoreComplete
//  validation, and flushLastKnownScrollState commit guards).
//

import Testing
@testable import Nectar

@Suite struct ColdLaunchScrollRestoreTests {

	@Test @MainActor func webViewPoolSkipsUnreadyWarmingEntries() {
		#expect(WebViewPool.readyIndexToDequeue(readyFlags: []) == nil)
		#expect(WebViewPool.readyIndexToDequeue(readyFlags: [false]) == nil)
		#expect(WebViewPool.readyIndexToDequeue(readyFlags: [false, false]) == nil)
	}

	@Test @MainActor func webViewPoolPicksLastReadyEntry() {
		#expect(WebViewPool.readyIndexToDequeue(readyFlags: [true]) == 0)
		#expect(WebViewPool.readyIndexToDequeue(readyFlags: [true, false]) == 0)
		#expect(WebViewPool.readyIndexToDequeue(readyFlags: [false, true, false]) == 1)
		#expect(WebViewPool.readyIndexToDequeue(readyFlags: [true, false, true]) == 2)
	}

	@Test @MainActor func scrollRestoreCompletionRequiresMatchingGenAndHeight() {
		#expect(WebViewController.shouldAcceptScrollRestoreCompletion(
			generation: 3,
			currentGeneration: 3,
			reportedScrollHeight: 4200
		) == true)

		// Stale generation is rejected even with valid height.
		#expect(WebViewController.shouldAcceptScrollRestoreCompletion(
			generation: 2,
			currentGeneration: 3,
			reportedScrollHeight: 4200
		) == false)

		// Zero, negative, or non-finite height is rejected so a blank/failed
		// load cannot clear isRestoringScrollPosition or overwrite windowScrollY.
		#expect(WebViewController.shouldAcceptScrollRestoreCompletion(
			generation: 3,
			currentGeneration: 3,
			reportedScrollHeight: 0
		) == false)

		#expect(WebViewController.shouldAcceptScrollRestoreCompletion(
			generation: 3,
			currentGeneration: 3,
			reportedScrollHeight: -10
		) == false)

		#expect(WebViewController.shouldAcceptScrollRestoreCompletion(
			generation: 3,
			currentGeneration: 3,
			reportedScrollHeight: .nan
		) == false)

		#expect(WebViewController.shouldAcceptScrollRestoreCompletion(
			generation: 3,
			currentGeneration: 3,
			reportedScrollHeight: .infinity
		) == false)
	}

	@Test @MainActor func flushScrollStateAllowsCommittedRenderedArticle() {
		#expect(WebViewController.shouldFlushScrollState(
			isRestoringScrollPosition: false,
			isContentProvisional: false,
			hasActiveInitialScrollFetch: false,
			hasCommittedCurrentArticleLoad: true,
			lastRenderedArticleID: "art-1",
			currentArticleID: "art-1",
			maxObservedScrollHeight: 3200
		) == true)
	}

	@Test @MainActor func flushScrollStateBlocksUncommittedOrBlankLoad() {
		// Failed or uncommitted navigation must not overwrite saved scroll position.
		#expect(WebViewController.shouldFlushScrollState(
			isRestoringScrollPosition: false,
			isContentProvisional: false,
			hasActiveInitialScrollFetch: false,
			hasCommittedCurrentArticleLoad: false,
			lastRenderedArticleID: "art-1",
			currentArticleID: "art-1",
			maxObservedScrollHeight: 3200
		) == false)

		// Zero observed scrollHeight blocks persisting 0 over a saved position.
		#expect(WebViewController.shouldFlushScrollState(
			isRestoringScrollPosition: false,
			isContentProvisional: false,
			hasActiveInitialScrollFetch: false,
			hasCommittedCurrentArticleLoad: true,
			lastRenderedArticleID: "art-1",
			currentArticleID: "art-1",
			maxObservedScrollHeight: 0
		) == false)

		// Mismatched or nil article ID blocks cross-article flush.
		#expect(WebViewController.shouldFlushScrollState(
			isRestoringScrollPosition: false,
			isContentProvisional: false,
			hasActiveInitialScrollFetch: false,
			hasCommittedCurrentArticleLoad: true,
			lastRenderedArticleID: "art-old",
			currentArticleID: "art-1",
			maxObservedScrollHeight: 3200
		) == false)

		#expect(WebViewController.shouldFlushScrollState(
			isRestoringScrollPosition: false,
			isContentProvisional: false,
			hasActiveInitialScrollFetch: false,
			hasCommittedCurrentArticleLoad: true,
			lastRenderedArticleID: nil,
			currentArticleID: nil,
			maxObservedScrollHeight: 3200
		) == false)

		// Existing restore, provisional, and initial-fetch guards remain enforced.
		#expect(WebViewController.shouldFlushScrollState(
			isRestoringScrollPosition: true,
			isContentProvisional: false,
			hasActiveInitialScrollFetch: false,
			hasCommittedCurrentArticleLoad: true,
			lastRenderedArticleID: "art-1",
			currentArticleID: "art-1",
			maxObservedScrollHeight: 3200
		) == false)

		#expect(WebViewController.shouldFlushScrollState(
			isRestoringScrollPosition: false,
			isContentProvisional: true,
			hasActiveInitialScrollFetch: false,
			hasCommittedCurrentArticleLoad: true,
			lastRenderedArticleID: "art-1",
			currentArticleID: "art-1",
			maxObservedScrollHeight: 3200
		) == false)

		#expect(WebViewController.shouldFlushScrollState(
			isRestoringScrollPosition: false,
			isContentProvisional: false,
			hasActiveInitialScrollFetch: true,
			hasCommittedCurrentArticleLoad: true,
			lastRenderedArticleID: "art-1",
			currentArticleID: "art-1",
			maxObservedScrollHeight: 3200
		) == false)
	}
}
