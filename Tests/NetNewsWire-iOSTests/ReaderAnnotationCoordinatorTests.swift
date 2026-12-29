//
//  ReaderAnnotationCoordinatorTests.swift
//  NetNewsWire-iOSTests
//
//  Unit tests for ReaderAnnotationCoordinator covering JS payload decoding,
//  selection rect state transitions across creation modes, and text-edit base
//  parameter calculations.
//

import Foundation
import CoreGraphics
import Testing
import Articles
@testable import Nectar

@Suite("ReaderAnnotationCoordinator")
@MainActor
struct ReaderAnnotationCoordinatorTests {

	@MainActor
	private final class MockPresentationDelegate: ReaderAnnotationPresentationDelegate {
		var popoverRects: [CGRect] = []
		var overlapAlertCount = 0

		func convertWebViewRect(_ rect: CGRect) -> CGRect? {
			rect.offsetBy(dx: 0, dy: 44)
		}

		func presentHighlightColorPopover(sourceRect: CGRect, onSelectColor: @escaping (Annotation.Color) -> Void) {
			popoverRects.append(sourceRect)
		}

		func presentNoteEditor(
			for annotation: Annotation,
			onSave: @escaping (String?, Annotation.Color, String?, Bool) -> Void,
			onDelete: @escaping () -> Void
		) {}

		func presentTextEditOverlapAlert() {
			overlapAlertCount += 1
		}
	}

	private func makeCoordinator(
		mode: AnnotationCreationMethod,
		delegate: MockPresentationDelegate
	) -> ReaderAnnotationCoordinator {
		let bridge = ReaderJSBridge(
			webView: { nil },
			currentArticleID: { "article-1" },
			currentGeneration: { 1 }
		)
		let coordinator = ReaderAnnotationCoordinator(
			jsBridge: bridge,
			currentArticle: { nil },
			currentGeneration: { 1 },
			currentWindowScrollY: { 120 },
			pushJumpOrigin: { _ in },
			annotationCreationMethodProvider: { mode }
		)
		coordinator.presentationDelegate = delegate
		return coordinator
	}

	@Test("textWasSelected tracks and clears currentSelectionRect in nativeMenu mode")
	func nativeMenuSelectionRectLifecycle() {
		let delegate = MockPresentationDelegate()
		let coordinator = makeCoordinator(mode: .nativeMenu, delegate: delegate)

		#expect(coordinator.isSelectionHighlightable == false)

		coordinator.textWasSelected(body: ["x": 10.0, "y": 20.0, "width": 80.0, "height": 18.0])
		#expect(coordinator.isSelectionHighlightable == true)
		#expect(coordinator.currentSelectionRect == CGRect(x: 10, y: 64, width: 80, height: 18))
		#expect(delegate.popoverRects.isEmpty)

		coordinator.textWasSelected(body: ["cleared": true])
		#expect(coordinator.isSelectionHighlightable == false)
		#expect(coordinator.currentSelectionRect == nil)
	}

	@Test("textWasSelected presents highlight popover in popup mode without setting currentSelectionRect")
	func popupModePresentsPopover() {
		let delegate = MockPresentationDelegate()
		let coordinator = makeCoordinator(mode: .popup, delegate: delegate)

		coordinator.textWasSelected(body: ["x": 12.0, "y": 30.0, "width": 50.0, "height": 16.0])
		#expect(delegate.popoverRects.count == 1)
		#expect(delegate.popoverRects[0] == CGRect(x: 12, y: 74, width: 50, height: 16))
		#expect(coordinator.isSelectionHighlightable == false)
	}

	@Test("textWasSelected ignores selections in off mode")
	func offModeIgnoresSelection() {
		let delegate = MockPresentationDelegate()
		let coordinator = makeCoordinator(mode: .off, delegate: delegate)

		coordinator.textWasSelected(body: ["x": 12.0, "y": 30.0, "width": 50.0, "height": 16.0])
		#expect(delegate.popoverRects.isEmpty)
		#expect(coordinator.isSelectionHighlightable == false)
	}

	@Test("decodeAnnotationSelector and decodeReanchorReport parse base64-encoded JSON payloads")
	func bridgePayloadDecoding() throws {
		let selector = AnnotationSelector(
			annotationID: "a-1",
			color: "yellow",
			quoteExact: "hello",
			quotePrefix: "say ",
			quoteSuffix: " world",
			rootSelector: ".articleBody",
			startOffset: 4,
			endOffset: 9,
			chapterTitle: "Chapter 1"
		)
		let selectorB64 = try JSONEncoder().encode(selector).base64EncodedString()
		let decodedSelector = ReaderAnnotationCoordinator.decodeAnnotationSelector(base64: selectorB64)
		#expect(decodedSelector?.annotationID == "a-1")
		#expect(decodedSelector?.quoteExact == "hello")

		let report = ReanchorReport(
			moved: [
				ReanchorReport.Moved(
					annotationID: "a-1",
					startOffset: 10,
					endOffset: 15,
					quoteExact: "hello",
					quotePrefix: "say ",
					quoteSuffix: " world",
					chapterTitle: "Chapter 1"
				)
			],
			orphanedIDs: ["a-2"]
		)
		let reportB64 = try JSONEncoder().encode(report).base64EncodedString()
		let decodedReport = ReaderAnnotationCoordinator.decodeReanchorReport(base64: reportB64)
		#expect(decodedReport?.moved.count == 1)
		#expect(decodedReport?.orphanedIDs == ["a-2"])
	}

	@Test("scrollToAnnotation pushes current scroll origin before delegating to JS bridge")
	func scrollToAnnotationPushesJumpOrigin() {
		var pushedOrigins: [Double] = []
		let bridge = ReaderJSBridge(webView: { nil }, currentArticleID: { nil }, currentGeneration: { 0 })
		let coordinator = ReaderAnnotationCoordinator(
			jsBridge: bridge,
			currentArticle: { nil },
			currentGeneration: { 0 },
			currentWindowScrollY: { 340 },
			pushJumpOrigin: { pushedOrigins.append($0) }
		)

		coordinator.scrollToAnnotation(annotationID: "annot-99")
		#expect(pushedOrigins == [340.0])
	}

	@Test("ReaderJSBridge isCurrent rejects stale articleID or generation")
	func bridgeIsCurrentRejectsStaleLoad() {
		var activeArticleID = "art-1"
		var activeGeneration = 1
		let bridge = ReaderJSBridge(
			webView: { nil },
			currentArticleID: { activeArticleID },
			currentGeneration: { activeGeneration }
		)
		#expect(bridge.isCurrent(articleID: "art-1", generation: 1))
		activeGeneration = 2
		#expect(!bridge.isCurrent(articleID: "art-1", generation: 1))
		activeArticleID = "art-2"
		#expect(!bridge.isCurrent(articleID: "art-1", generation: 2))
	}

	@Test("deletedAnnotationMetadata ignores mismatched currentArticle and falls back to annotation bookKey")
	func deletedAnnotationMetadataMatchesArticleID() {
		let now = Date()
		let annotation = Annotation(
			annotationID: "ann-1",
			articleID: "art-original",
			bookKey: "ao3-work:100",
			quoteExact: "selected quote",
			quotePrefix: "",
			quoteSuffix: "",
			startOffset: 0,
			endOffset: 14,
			color: .yellow,
			note: nil,
			createdAt: now,
			updatedAt: now
		)

		let mismatchedArticle = Article(
			accountID: "acct-1",
			articleID: "art-other",
			feedID: "feed-1",
			uniqueID: "200",
			title: "Other Work",
			contentHTML: nil,
			contentText: nil,
			markdown: nil,
			url: nil,
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: nil,
			bookKey: "ao3-work:200",
			status: ArticleStatus(articleID: "art-other", read: false, starred: false, dateArrived: now)
		)
		let mismatchedMeta = ReaderAnnotationCoordinator.deletedAnnotationMetadata(for: annotation, currentArticle: mismatchedArticle)
		#expect(mismatchedMeta.title == nil)
		#expect(mismatchedMeta.bookKey == "ao3-work:100")

		let matchingArticle = Article(
			accountID: "acct-1",
			articleID: "art-original",
			feedID: "feed-1",
			uniqueID: "100",
			title: "Original Work",
			contentHTML: nil,
			contentText: nil,
			markdown: nil,
			url: nil,
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: nil,
			bookKey: "ao3-work:100-updated",
			status: ArticleStatus(articleID: "art-original", read: false, starred: false, dateArrived: now)
		)
		let matchingMeta = ReaderAnnotationCoordinator.deletedAnnotationMetadata(for: annotation, currentArticle: matchingArticle)
		#expect(matchingMeta.title == "Original Work")
		#expect(matchingMeta.bookKey == "ao3-work:100-updated")
	}
}
