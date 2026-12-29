//
//  ReaderProgressCoordinator.swift
//  NetNewsWire-iOS
//
//  Owns reading-progress sampling, coalesced scroll-position persistence,
//  page-counter formatting, completion-read marking, and jump history for
//  WebViewController.
//

import UIKit
import os
import Account
import Articles
import RSCore

struct ReaderProgressStateSnapshot {
	let isRestoringScrollPosition: Bool
	let isContentProvisional: Bool
	let hasActiveInitialScrollFetch: Bool
	let hasCommittedCurrentArticleLoad: Bool
	let lastRenderedArticleID: String?
	let maxObservedScrollHeight: Double
	let windowScrollY: Int
}

@MainActor
final class ReaderProgressCoordinator: NSObject {

	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.kyrielie.nectar", category: "ReaderProgressCoordinator")

	private let jsBridge: ReaderJSBridge
	private let currentArticle: () -> Article?
	private let stateSnapshot: () -> ReaderProgressStateSnapshot
	private let updateObservedScroll: (Int, Double) -> Void
	private let updatePageCounterText: (String) -> Void
	private let markArticleReadFromScroll: () -> Void
	private let recordStatsProgress: (Double) -> Void
	private let saveScrollState: (Double, Double?, String, Account) async -> Void
	private let openExternalLink: (URL) -> Void

	let scrollPositionQueue = CoalescingQueue(name: "Article Scroll Position", interval: 1.5, maxInterval: 2.0)

	var cachedPageCounterDisplayMode: PageCounterDisplayMode = AppDefaults.shared.pageCounterDisplayMode
	private(set) var lastKnownReadingProgress: Double?
	private(set) var lastDisplayedPageCounterText: String?
	private(set) var lastScrollStatsSampleDate: Date?
	private(set) var didMarkReadFromScroll = false
	private(set) var scrollJumpHistory: [Double] = []

	init(
		jsBridge: ReaderJSBridge,
		currentArticle: @escaping () -> Article?,
		stateSnapshot: @escaping () -> ReaderProgressStateSnapshot,
		updateObservedScroll: @escaping (Int, Double) -> Void,
		updatePageCounterText: @escaping (String) -> Void,
		markArticleReadFromScroll: @escaping () -> Void,
		recordStatsProgress: @escaping (Double) -> Void = { ReadingStatsTracker.shared.recordProgress($0) },
		saveScrollState: @escaping (Double, Double?, String, Account) async -> Void = { scrollY, progress, articleID, account in
			await account.saveScrollState(scrollY, readingProgress: progress, forArticleID: articleID)
		},
		openExternalLink: @escaping (URL) -> Void
	) {
		self.jsBridge = jsBridge
		self.currentArticle = currentArticle
		self.stateSnapshot = stateSnapshot
		self.updateObservedScroll = updateObservedScroll
		self.updatePageCounterText = updatePageCounterText
		self.markArticleReadFromScroll = markArticleReadFromScroll
		self.recordStatsProgress = recordStatsProgress
		self.saveScrollState = saveScrollState
		self.openExternalLink = openExternalLink
		super.init()
	}

	/// Gate for flushLastKnownScrollState so a failed, blank, or uncommitted load
	/// never overwrites the article's saved scroll position in SQLite on teardown
	/// or backgrounding.
	static func shouldFlushScrollState(
		isRestoringScrollPosition: Bool,
		isContentProvisional: Bool,
		hasActiveInitialScrollFetch: Bool,
		hasCommittedCurrentArticleLoad: Bool,
		lastRenderedArticleID: String?,
		currentArticleID: String?,
		maxObservedScrollHeight: Double
	) -> Bool {
		guard !isRestoringScrollPosition,
		      !isContentProvisional,
		      !hasActiveInitialScrollFetch,
		      hasCommittedCurrentArticleLoad,
		      let currentArticleID,
		      lastRenderedArticleID == currentArticleID,
		      maxObservedScrollHeight.isFinite,
		      maxObservedScrollHeight > 0 else {
			return false
		}
		return true
	}

	func resetForArticleChange() {
		lastKnownReadingProgress = nil
		lastDisplayedPageCounterText = nil
		lastScrollStatsSampleDate = nil
		didMarkReadFromScroll = false
	}

	func cancelPendingSaves() {
		scrollPositionQueue.cancelPendingCalls()
	}

	func pushJumpOrigin(_ y: Double) {
		scrollJumpHistory.append(y)
	}

	var isScrollBackAvailable: Bool {
		!scrollJumpHistory.isEmpty
	}

	/// Synchronous scroll-view sampling path. Never performs SQLite writes or
	/// UserDefaults JSON encoding on raw scroll callbacks.
	func handleDidScroll(scrollY: Int, scrollHeight: Double, viewportHeight: Double, now: Date = Date()) {
		let snapshot = stateSnapshot()
		guard !snapshot.isRestoringScrollPosition,
		      !snapshot.isContentProvisional,
		      snapshot.hasCommittedCurrentArticleLoad else {
			return
		}
		guard scrollHeight > 0 else {
			return
		}
		if scrollHeight < snapshot.maxObservedScrollHeight - 1 {
			return
		}
		let newMaxHeight = max(snapshot.maxObservedScrollHeight, scrollHeight)
		updateObservedScroll(scrollY, newMaxHeight)

		if let sample = ReadingProgressEvaluator.sample(scrollY: Double(scrollY), scrollHeight: scrollHeight, viewportHeight: viewportHeight) {
			lastKnownReadingProgress = sample.fraction
			if lastScrollStatsSampleDate == nil || now.timeIntervalSince(lastScrollStatsSampleDate!) >= 1.0 {
				lastScrollStatsSampleDate = now
				recordStatsProgress(sample.rawFraction)
			}
			if sample.isComplete && !didMarkReadFromScroll {
				didMarkReadFromScroll = true
				markArticleReadFromScroll()
			}
			updatePageCounter(for: sample)
		}
	}

	func scheduleScrollPositionSave() {
		scrollPositionQueue.add(self, #selector(scrollPositionDidChange))
	}

	@objc func scrollPositionDidChange() {
		let targetArticleID = currentArticle()?.articleID
		jsBridge.evaluate("({ scrollY: window.scrollY, scrollHeight: document.body.scrollHeight, innerHeight: window.innerHeight })") { [weak self] result, error in
			guard let self else { return }
			guard error == nil, let result = result as? [String: Any] else {
				Self.logger.debug("scrollPositionDidChange: evaluateJavaScript failed, error=\(String(describing: error), privacy: .public)")
				return
			}
			self.processScrollPositionPayload(result, targetArticleID: targetArticleID)
		}
	}

	func processScrollPositionPayload(_ result: [String: Any], targetArticleID: String?, now: Date = Date()) {
		guard currentArticle()?.articleID == targetArticleID else {
			Self.logger.debug("scrollPositionDidChange: discarding sample, article changed during JS evaluation")
			return
		}
		let javascriptScrollY = result["scrollY"] as? Int ?? 0
		guard javascriptScrollY != 33554432 else {
			Self.logger.debug("scrollPositionDidChange: discarding known-bad sentinel scrollY value")
			return
		}
		let snapshot = stateSnapshot()
		guard !snapshot.isRestoringScrollPosition, snapshot.hasCommittedCurrentArticleLoad else {
			Self.logger.debug("scrollPositionDidChange: discarding sample during restore settling or uncommitted load (scrollY=\(javascriptScrollY, privacy: .public))")
			return
		}
		var newMaxHeight = snapshot.maxObservedScrollHeight
		if let scrollHeight = result["scrollHeight"] as? Double, scrollHeight > 0 {
			if scrollHeight < snapshot.maxObservedScrollHeight - 1 {
				Self.logger.debug("scrollPositionDidChange: discarding sample, scrollHeight shrank (observed=\(scrollHeight, privacy: .public) max=\(snapshot.maxObservedScrollHeight, privacy: .public))")
				return
			}
			newMaxHeight = max(snapshot.maxObservedScrollHeight, scrollHeight)
		}
		guard !snapshot.isContentProvisional else {
			Self.logger.debug("scrollPositionDidChange: discarding sample, content is provisional (scrollY=\(javascriptScrollY, privacy: .public))")
			return
		}
		updateObservedScroll(javascriptScrollY, newMaxHeight)

		if let scrollHeight = result["scrollHeight"] as? Double,
		   let innerHeight = result["innerHeight"] as? Double,
		   let sample = ReadingProgressEvaluator.sample(scrollY: Double(javascriptScrollY), scrollHeight: scrollHeight, viewportHeight: innerHeight) {
			lastScrollStatsSampleDate = now
			recordStatsProgress(sample.rawFraction)
			if sample.isComplete && !didMarkReadFromScroll {
				didMarkReadFromScroll = true
				markArticleReadFromScroll()
			}
			updatePageCounter(for: sample)

			if let article = currentArticle(), let account = article.account {
				let articleID = article.articleID
				let readingProgress = sample.fraction
				lastKnownReadingProgress = readingProgress
				let persist = saveScrollState
				Task {
					await persist(Double(javascriptScrollY), readingProgress, articleID, account)
				}
			}
		} else if let article = currentArticle(), let account = article.account {
			let articleID = article.articleID
			let persist = saveScrollState
			Task {
				await persist(Double(javascriptScrollY), nil, articleID, account)
			}
		}
	}

	/// Synchronously persists the last known scroll position/progress (no JS evaluation,
	/// so nothing races view teardown).
	func flushLastKnownScrollState(useBackgroundTask: Bool = false) {
		guard let article = currentArticle(), let account = article.account else { return }
		let snapshot = stateSnapshot()
		guard Self.shouldFlushScrollState(
			isRestoringScrollPosition: snapshot.isRestoringScrollPosition,
			isContentProvisional: snapshot.isContentProvisional,
			hasActiveInitialScrollFetch: snapshot.hasActiveInitialScrollFetch,
			hasCommittedCurrentArticleLoad: snapshot.hasCommittedCurrentArticleLoad,
			lastRenderedArticleID: snapshot.lastRenderedArticleID,
			currentArticleID: article.articleID,
			maxObservedScrollHeight: snapshot.maxObservedScrollHeight
		) else {
			return
		}
		let articleID = article.articleID
		let scrollY = snapshot.windowScrollY
		let readingProgress = lastKnownReadingProgress
		let backgroundTaskLock = OSAllocatedUnfairLock<UIBackgroundTaskIdentifier>(initialState: .invalid)
		let endBackgroundTaskOnce: @Sendable () -> Void = {
			let idToEnd = backgroundTaskLock.withLock { current -> UIBackgroundTaskIdentifier in
				let id = current
				current = .invalid
				return id
			}
			if idToEnd != .invalid {
				Task { @MainActor in
					UIApplication.shared.endBackgroundTask(idToEnd)
				}
			}
		}
		if useBackgroundTask {
			let startedID = UIApplication.shared.beginBackgroundTask(withName: "SaveScrollState") {
				endBackgroundTaskOnce()
			}
			backgroundTaskLock.withLock { $0 = startedID }
		}
		let persist = saveScrollState
		Task {
			await persist(Double(scrollY), readingProgress, articleID, account)
			endBackgroundTaskOnce()
		}
	}

	func handleSameDocumentAnchor(_ url: URL) {
		guard let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.fragment,
			  let json = try? JSONEncoder().encode(["id": id]) else {
			return
		}
		let encoded = json.base64EncodedString()
		let originY = Double(stateSnapshot().windowScrollY)
		jsBridge.evaluate("scrollToAnchor(\"\(encoded)\")") { [weak self] result, _ in
			guard let self else { return }
			if (result as? Bool) == true {
				self.scrollJumpHistory.append(originY)
			} else if !AppDefaults.shared.disableArticleLinks {
				self.openExternalLink(url)
			}
		}
	}

	func scrollToHeading(tocIndex: Int) {
		scrollJumpHistory.append(Double(stateSnapshot().windowScrollY))
		guard let json = try? JSONEncoder().encode(["tocIndex": tocIndex]) else { return }
		let encoded = json.base64EncodedString()
		jsBridge.evaluate("scrollToHeading(\"\(encoded)\")")
	}

	func scrollBack() {
		guard let previousY = scrollJumpHistory.popLast() else { return }
		let payload = ["y": previousY]
		guard let json = try? JSONEncoder().encode(payload) else { return }
		let encoded = json.base64EncodedString()
		jsBridge.evaluate("scrollToWindowY(\"\(encoded)\")")
	}

	func scrollToTop() {
		jsBridge.evaluate("window.scrollTo({ top: 0, behavior: 'instant' });")
	}

	func scrollToBottom() {
		jsBridge.evaluate("window.scrollTo({ top: document.body.scrollHeight, behavior: 'instant' });")
	}

	private func updatePageCounter(for sample: ReadingProgressSample) {
		switch cachedPageCounterDisplayMode {
		case .off:
			break
		case .percentage:
			updatePageCounterTextIfNeeded("\(sample.percentRounded)%")
		case .pageCount:
			if let page = ReadingProgressEvaluator.pageCounter(for: sample) {
				updatePageCounterTextIfNeeded("\(page.current)/\(page.total)")
			}
		}
	}

	private func updatePageCounterTextIfNeeded(_ text: String) {
		guard text != lastDisplayedPageCounterText else { return }
		lastDisplayedPageCounterText = text
		updatePageCounterText(text)
	}
}
