import AO3Kit
//
//  AO3ChapterFetcher.swift
//  Account
//
//  Nectar AO3 direct-reading support, Workstream 2 ("On-demand chapter
//  fetch and storage"). Workstream 3
//  ("optional AO3 login") is layered on top of this file: see
//  the authenticated attempt in download(...) below and
//  AO3AuthenticatedFetcher.
//
//  Fetches an AO3 work's live page (`?view_full_work=true&view_adult=true`)
//  on demand and
//  persists the extracted, workskin-preserving contentHTML for any article
//  whose bookKey identifies it as an AO3 work ("ao3-work:<id>"). Modeled
//  directly on HTMLMetadataDownloader: same anti-hammering attemptDates gate, same
//  ActivityLog start/complete/fail calls, same "leave existing content alone
//  on failure, don't retry aggressively" shape. When a session is stored
//  (AO3SessionStore.isSignedIn), the primary fetch is the authenticated
//  one (AO3AuthenticatedFetcher, which attaches a Cookie header by hand and
//  shares Downloader's rate-limit cooldown), falling back to Downloader's
//  anonymous path only for a network error, an unexpected HTTP status, an
//  unrecognized page or a possibly-missing work. A rate limit, challenge,
//  AO3 503 page, unrevealed work, permission wall or adult gate ends the
//  fetch with no fallback, and a rejected session ends the session. Both
//  attempts are classified by AO3WorkPageClassifier and, when interactive,
//  retried once (AO3RetryPolicy). When signed out, the fetch goes straight
//  to the anonymous path. Downloader still forces httpShouldSetCookies =
//  false / .never cookie policy app-wide for every anonymous request.
//
//  ParsedItem reconstruction: Account.updateAsync(feedID:parsedItems:...) is
//  the only write path for contentHTML (no single-field "update just this"
//  API exists), and Article+Database.changesFrom diffs the incoming
//  ParsedItem against the existing Article field by field. That means every
//  field the existing Article already has must be copied into the rebuilt
//  ParsedItem unchanged -- only contentHTML and chapterCurrent actually
//  change here -- or an otherwise-ordinary "just update the content" fetch
//  would blank title/summary/fandoms/etc. on that article.
//
//  ao3WorkID for the refetch URL is recovered directly from the existing
//  article's own bookKey (stripping the "ao3-work:" prefix) rather than
//  needing isAnthology/ao3SeriesID/seriesName carried through the rebuild:
//  bookKey only resolves to "ao3-work:<id>" when isAnthology wasn't true to
//  begin with (anthology series id/name takes precedence -- see
//  ParsedItem.bookKey), so reconstructing with isAnthology left nil
//  reproduces the identical bookKey.
//

import Foundation
import os
import RSCore
import RSParser
import RSWeb
import Articles
import ActivityLog
import ErrorLog

nonisolated public final class AO3ChapterFetcher: Sendable {

	public static let shared = AO3ChapterFetcher()

	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Nectar", category: "AO3ChapterFetcher")

	// Was a flat 3-hour anti-hammering floor on retry attempts. Lowered to 1
	// minute once AO3PrefaceRefetchPreference's .always cadence existed --
	// 3 hours would have silently defeated "always" for any article reopened
	// sooner than that, and this floor's job is only to stop rapid re-opens
	// from firing the same request twice, not to pace legitimate refetches
	// (that's the cadence preference's job now).
	private static let secondsBetweenAttempts: TimeInterval = 60

	/// bookKey prefixes `ParsedItem.bookKey` uses for an anthology
	/// (`isAnthology == true`) -- see the doc comment on `bookKey` there.
	/// Neither ever resolves to an `ao3WorkID`, and never will: there's no
	/// single AO3 work URL to fetch for a Calibre-merged compilation of
	/// several separate works.
	private static let anthologyBookKeyPrefixes = [BookKeyPrefix.ao3Series, BookKeyPrefix.calibreSeries]

	// internal, not private -- AO3SeriesNavigator's bounded two-fetch
	// series-listing walk (Phase 4c of the inline series navigation plan)
	// reuses this exact pacing value between its page-1 and second-page
	// fetches, rather than inventing a second "don't hammer AO3" constant
	// for the same concern.
	static let secondsBetweenAO3PagedRequests: TimeInterval = 5

	private let attemptDates = OSAllocatedUnfairLock(initialState: [String: Date]())

	/// Human-readable reason the most recent fetch for an article didn't
	/// persist new content, keyed by articleID. Cleared on a subsequent
	/// success. Exists so a view showing the article can explain why full
	/// text isn't loading (see `lastFetchFailureMessage(forArticleID:)`)
	/// instead of the failure being visible only in the Activity Log.
	private let failures = OSAllocatedUnfairLock(initialState: [String: AO3FetchFailure]())

	/// Article IDs with a fetch currently in progress (update gate or full download).
	private let inFlightArticleIDs = OSAllocatedUnfairLock(initialState: Set<String>())

	/// Article IDs whose current fetch was initiated explicitly via `checkForUpdatesWithResult(for:)`.
	private let explicitCheckArticleIDs = OSAllocatedUnfairLock(initialState: Set<String>())

	private struct FetchWaiter: Sendable {
		let id: UUID
		let continuation: CheckedContinuation<Result<Void, AO3FetchFailure>, Never>
	}

	/// Coalesced async continuations waiting on `downloadAndWait`, keyed by `articleID`.
	private let waiters = OSAllocatedUnfairLock(initialState: [String: [FetchWaiter]]())

	private init() {
		NotificationCenter.default.addObserver(forName: .lowMemory, object: nil, queue: nil) { [weak self] _ in
			self?.pruneTransientState()
		}
		NotificationCenter.default.addObserver(forName: .appDidGoToBackground, object: nil, queue: nil) { [weak self] _ in
			self?.pruneTransientState()
		}
	}

	private func pruneTransientState() {
		let cutoff = Date().addingTimeInterval(-Self.secondsBetweenAttempts)
		attemptDates.withLock { dates in
			dates = dates.filter { $0.value > cutoff }
		}
		failures.withLock { $0.removeAll() }
	}

	/// True while a chapter fetch or update check is actively running for `articleID`.
	public func isFetching(articleID: String) -> Bool {
		inFlightArticleIDs.withLock { $0.contains(articleID) } || AmbrosiaContentFetcher.shared.isFetching(articleID: articleID)
	}

	/// The reason the most recent fetch attempt for this article failed, if
	/// any -- `nil` if the article has never had a failed fetch, or if its
	/// last fetch succeeded. Callers needing to react live to a new failure
	/// (rather than polling this after the fact) should observe
	/// `.ao3ChapterFetchDidFail` instead, which carries the same message.
	public func lastFetchFailureMessage(forArticleID articleID: String) -> String? {
		lastFetchFailure(forArticleID: articleID)?.localizedMessage
	}

	/// The typed reason the most recent fetch attempt for this article
	/// failed, or nil under the same conditions as
	/// `lastFetchFailureMessage(forArticleID:)`.
	public func lastFetchFailure(forArticleID articleID: String) -> AO3FetchFailure? {
		failures.withLock { $0[articleID] }
	}

	/// Who is waiting on a fetch. Only `.interactive` fetches retry (see
	/// `AO3RetryPolicy`).
	public enum Priority: Sendable {
		case interactive
		case background
	}

	/// Kicks off a fetch if `article` is an AO3-sourced article (per its
	/// bookKey) whose stored content looks stale or missing, and enough time
	/// has passed since the last attempt for this article. No-op for any
	/// other article -- including one with no resolvable ao3WorkID at all.
	/// Fire-and-forget; callers observe `.ao3ChapterFetchDidComplete` to know
	/// when to reload.
	///
	/// Read state is irrelevant here by design: this only ever runs from
	/// WebViewController.setArticle, i.e. the user has this article open
	/// right now, which is reason enough to honor the refetch cadence
	/// (AO3PrefaceRefetchPreference) regardless of whether it was marked
	/// read on a previous visit. `AO3FetchPolicy.isStale` and the anti-hammering floor in
	/// downloadIfNeeded are what actually decide whether a request goes out
	/// -- this function's only job is "the user opened this."
	///
	/// An anthology/combined-series bookKey (`ao3-series:`/
	/// `calibre-series:` -- see `ParsedItem.bookKey`) never resolves to an
	/// `ao3WorkID` at all: a Calibre-merged anthology isn't one AO3 work,
	/// so there's no single live page to refetch from (fetching and
	/// merging every member work was scoped out of Workstream 2 -- see
	/// docs/ao3-preface-rendering.md, "Anthology/combined-series
	/// articles"). That's out of scope to
	/// fix here, but leaving it a bare no-op made it indistinguishable
	/// from "nothing needed checking" -- `noteAnthologyUnsupportedIfNeeded`
	/// logs it once per article instead, so it shows up in the Activity
	/// Log rather than silently doing nothing forever.
	public func fetchIfNeeded(for article: Article, priority: Priority = .interactive) {
		if case .ambrosia = AmbrosiaContentFetcher.resolveSource(for: article),
		   !article.hasContent || article.ambrosiaContentHash != nil {
			Task {
				let result = await AmbrosiaContentFetcher.shared.fetch(for: article, forceUpdateCheck: false)
				if case .failure(let error) = result,
				   error.isConnectionFailure,
				   !article.hasContent,
				   let fallbackWorkID = AO3FetchPolicy.workID(fromBookKey: article.bookKey),
				   AO3FetchPolicy.isNetworkRequestAllowed(for: article) {
					self.downloadIfNeeded(workID: fallbackWorkID, articleID: article.articleID, accountID: article.accountID, feedID: article.feedID, priority: priority)
				}
			}
			if !article.hasContent {
				return
			}
		}

		guard let workID = AO3FetchPolicy.workID(fromBookKey: article.bookKey) else {
			Self.logger.debug("fetchIfNeeded: skipped articleID=\(article.articleID, privacy: .public) bookKey=\(article.bookKey, privacy: .public) -- no ao3WorkID")
			noteAnthologyUnsupportedIfNeeded(for: article)
			return
		}
		guard AO3FetchPolicy.isStale(article) else {
			Self.logger.debug("fetchIfNeeded: skipped articleID=\(article.articleID, privacy: .public) workID=\(workID, privacy: .public) -- not stale (hasContent=\(article.hasContent), pendingUpdate=\(article.hasPendingUpdate), regressionFlagged=\(article.wordCountRegressionFlaggedAt != nil), confirmedMissing=\(article.ao3ConfirmedMissingAt != nil), lastPrefaceFetch=\(article.lastPrefaceFetchDate?.description ?? "nil", privacy: .public))")
			return
		}
		guard AO3FetchPolicy.isNetworkRequestAllowed(for: article) else {
			Self.logger.debug("fetchIfNeeded: skipped articleID=\(article.articleID, privacy: .public) workID=\(workID, privacy: .public) -- network disallowed (isAmbrosia=\(article.isAmbrosiaItem))")
			return
		}
		Self.logger.debug("fetchIfNeeded: requesting articleID=\(article.articleID, privacy: .public) workID=\(workID, privacy: .public) priority=\(String(describing: priority), privacy: .public)")
		downloadIfNeeded(workID: workID, articleID: article.articleID, accountID: article.accountID, feedID: article.feedID, priority: priority)
	}

	/// Explicit "Check for updates" action -- always available per-article
	/// regardless of read state, unlike `fetchIfNeeded`'s automatic paths.
	/// There is deliberately no bulk "check all" equivalent: an unbounded
	/// bulk refetch across every subscribed AO3 work would be exactly the
	/// kind of unthrottled, server-unfriendly bulk fetch this fetcher's
	/// cadence-only staleness check (see docs/ao3-preface-rendering.md)
	/// exists to avoid; per-article is deliberate, not an oversight.
	/// Still a no-op for an anthology/combined-series bookKey (same as
	/// `fetchIfNeeded`), and still blocked while an unresolved
	/// `pendingUpdateContentHTML` diff exists for this article -- a second
	/// edit landing before the first pending diff is resolved must not
	/// silently overwrite the pending slot, so re-checking is blocked
	/// entirely until the person resolves it (see
	/// `Account.resolvePendingContentUpdateAsync`). Unlike `fetchIfNeeded`,
	/// this does not consult `AO3FetchPolicy.isStale`'s settled-cadence/regression-flag
	/// checks -- the whole point of an explicit user action is to check
	/// regardless of whether the article "looks" settled.
	/// Returns whether a request started: false when the article is not an
	/// individually refreshable AO3 work, a pending update is unresolved,
	/// or the network gate refused. Explicit manual update checks bypass
	/// the 60-second automatic-fetch floor so a user can retry immediately
	/// after an outage or error.
	@discardableResult
	public func checkForUpdates(for article: Article) -> Bool {
		checkForUpdatesWithResult(for: article) == .started
	}

	@discardableResult
	public func checkForUpdatesWithResult(for article: Article) -> AO3UpdateCheckStart {
		guard let workID = AO3FetchPolicy.workID(fromBookKey: article.bookKey) else {
			if case .ambrosia = AmbrosiaContentFetcher.resolveSource(for: article) {
				if AmbrosiaContentFetcher.shared.isFetching(articleID: article.articleID) {
					return .inFlight
				}
				let articleID = article.articleID
				let chapterCurrent = article.chapterCurrent
				let chapterTotal = article.chapterTotal
				explicitCheckArticleIDs.withLock { _ = $0.insert(articleID) }
				Task {
					let result = await AmbrosiaContentFetcher.shared.fetch(for: article, forceUpdateCheck: true)
					let outcome: AO3UpdateCheckOutcome
					switch result {
					case .success(.updated):
						outcome = .refreshed
					case .success(.notModified), .success(.skipped):
						outcome = .upToDate(chapterCurrent: chapterCurrent, chapterTotal: chapterTotal)
					case .failure(let error):
						let reason: String
						switch error {
						case .invalidURL:
							reason = NSLocalizedString("Invalid Ambrosia URL", comment: "Ambrosia update check error: invalid URL")
						case .missingAccount:
							reason = NSLocalizedString("Account unavailable", comment: "Ambrosia update check error: missing account")
						case .httpStatus(let code):
							reason = String(format: NSLocalizedString("HTTP %d", comment: "Ambrosia update check error: HTTP status"), code)
						case .connectionFailed(let message):
							reason = message
						case .emptyBody:
							reason = NSLocalizedString("Empty response", comment: "Ambrosia update check error: empty body")
						}
						outcome = .failed(message: reason, workMissing: false)
					}
					self.postUpdateCheckDidFinish(articleID: articleID, outcome: outcome)
				}
				return .started
			}
			if Self.anthologyBookKeyPrefixes.contains(where: { article.bookKey.hasPrefix($0) }) {
				noteAnthologyUnsupportedIfNeeded(for: article)
				return .anthologyUnsupported
			}
			return .noWorkID
		}
		guard !article.hasPendingUpdate else {
			return .pendingUpdate
		}
		guard AO3FetchPolicy.isNetworkRequestAllowed(for: article) else {
			return .updatesDisabled
		}
		if inFlightArticleIDs.withLock({ $0.contains(article.articleID) }) {
			return .inFlight
		}
		let ao3SeriesIDs = article.series?.compactMap(\.ao3ID) ?? []
		if !ao3SeriesIDs.isEmpty {
			AO3SeriesNavigator.invalidateWalk(feedID: article.feedID, ao3SeriesIDs: ao3SeriesIDs)
		}
		explicitCheckArticleIDs.withLock { _ = $0.insert(article.articleID) }
		let started = downloadIfNeeded(workID: workID, articleID: article.articleID, accountID: article.accountID, feedID: article.feedID, priority: .interactive, isUpdateCheck: true)
		if !started {
			explicitCheckArticleIDs.withLock { _ = $0.remove(article.articleID) }
			return inFlightArticleIDs.withLock({ $0.contains(article.articleID) }) ? .inFlight : .throttled
		}
		return .started
	}

	/// Downloads `workID` for `articleID` and awaits completion or failure via
	/// coalesced waiter continuations (replacing NotificationCenter bridging).
	public func downloadAndWait(
		workID: String,
		articleID: String,
		accountID: String,
		feedID: String,
		timeout: Duration = .seconds(60)
	) async -> Result<Void, AO3FetchFailure> {
		guard AO3Link.workURL(id: workID) != nil else {
			return .failure(.network(NSLocalizedString("Invalid AO3 work ID", comment: "AO3 fetch invalid work ID")))
		}
		return await awaitDownload(articleID: articleID, timeout: timeout) {
			let started = self.downloadIfNeeded(workID: workID, articleID: articleID, accountID: accountID, feedID: feedID, priority: .interactive)
			if !started {
				let isInFlight = self.inFlightArticleIDs.withLock { $0.contains(articleID) }
				if !isInFlight {
					self.resolveWaiters(for: articleID, result: .failure(.network(NSLocalizedString("Recently attempted loading work", comment: "AO3 fetch throttled"))))
				}
			}
		}
	}

	/// Testable core for `downloadAndWait`: registers a coalesced waiter before
	/// invoking `startDownload`, handling pre-suspension cancellation, mid-flight
	/// cancellation, timeout, and concurrent waiters cleanly.
	internal func awaitDownload(
		articleID: String,
		timeout: Duration = .seconds(60),
		startDownload: @escaping @Sendable () -> Void
	) async -> Result<Void, AO3FetchFailure> {
		if Task.isCancelled {
			return .failure(.network(NSLocalizedString("Cancelled", comment: "AO3 fetch cancelled")))
		}
		let waiterID = UUID()
		let timeoutTaskBox = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)
		defer {
			timeoutTaskBox.withLock { task in
				task?.cancel()
				task = nil
			}
		}

		return await withTaskCancellationHandler {
			await withCheckedContinuation { continuation in
				enum EnqueueOutcome {
					case cancelled
					case startDownload
					case waiting
				}
				let outcome = waiters.withLock { map -> EnqueueOutcome in
					if Task.isCancelled {
						return .cancelled
					}
					let isFirst = map[articleID]?.isEmpty ?? true
					map[articleID, default: []].append(FetchWaiter(id: waiterID, continuation: continuation))
					return isFirst ? .startDownload : .waiting
				}
				switch outcome {
				case .cancelled:
					continuation.resume(returning: .failure(.network(NSLocalizedString("Cancelled", comment: "AO3 fetch cancelled"))))
				case .startDownload, .waiting:
					let task = Task {
						try? await Task.sleep(for: timeout)
						guard !Task.isCancelled else { return }
						self.resolveSingleWaiter(
							articleID: articleID,
							waiterID: waiterID,
							result: .failure(.network(NSLocalizedString("Timed out loading work", comment: "AO3 fetch timeout")))
						)
					}
					timeoutTaskBox.withLock { $0 = task }
					if outcome == .startDownload {
						startDownload()
					}
				}
			}
		} onCancel: {
			self.resolveSingleWaiter(
				articleID: articleID,
				waiterID: waiterID,
				result: .failure(.network(NSLocalizedString("Cancelled", comment: "AO3 fetch cancelled")))
			)
		}
	}

	internal func resolveWaitersForTesting(articleID: String, result: Result<Void, AO3FetchFailure>) {
		resolveWaiters(for: articleID, result: result)
	}

}

// MARK: - Internal, directly testable

extension AO3ChapterFetcher {

	/// Logs the anthology/combined-series case to the Activity Log once
	/// per article (reusing `attemptDates` as the "already noted" gate, so
	/// reopening the same article repeatedly doesn't spam the log) instead
	/// of `fetchIfNeeded` silently doing nothing. Also records a
	/// `failures` entry for API consistency with the real-failure
	/// path, though it currently has nowhere to surface in the reader:
	/// `ArticleRenderer`'s inline notice only shows when `contentHTML ==
	/// nil`, which is never true for an Ambrosia-sourced article (see
	/// `ao3SyntheticPrefaceHTML`'s doc comment).
	///
	/// Nonisolated, like `fetchIfNeeded` itself -- the "already noted"
	/// check runs synchronously against the lock-protected `attemptDates`
	/// dictionary, and only the actual ActivityLog/notification work hops
	/// to the main actor, mirroring `downloadIfNeeded`/`download` below.
	func noteAnthologyUnsupportedIfNeeded(for article: Article) {
		guard Self.anthologyBookKeyPrefixes.contains(where: { article.bookKey.hasPrefix($0) }) else {
			return
		}
		let alreadyNoted = attemptDates.withLock { dates in
			if dates[article.articleID] != nil {
				return true
			}
			dates[article.articleID] = .distantPast
			return false
		}
		guard !alreadyNoted else {
			return
		}

		let articleID = article.articleID
		let bookKey = article.bookKey
		Task { @MainActor in
			let activityLog = ActivityLog.shared
			let kind = ActivityKind.skipAO3SeriesFetch(bookKey: bookKey)
			let activityID = activityLog.createActivity(owner: .ao3ChapterFetcher, kind: kind, detail: nil)
			activityLog.didStart(id: activityID)
			self.fail(articleID: articleID, activityID: activityID, activityLog: activityLog, failure: .anthologyNotRefreshable)
		}
	}
}

// MARK: - Private

nonisolated extension AO3ChapterFetcher {

	/// Returns whether a request actually started: false when the 60-second
	/// floor swallowed an automatic attempt. Manual update checks bypass
	/// the floor so users can immediately retry after a network or AO3 outage.
	@discardableResult
	private func downloadIfNeeded(workID: String, articleID: String, accountID: String, feedID: String, priority: Priority, isUpdateCheck: Bool = false) -> Bool {
		let alreadyInFlight = inFlightArticleIDs.withLock { !$0.insert(articleID).inserted }
		if alreadyInFlight {
			Self.logger.debug("downloadIfNeeded: skipped already in-flight articleID=\(articleID, privacy: .public) workID=\(workID, privacy: .public)")
			return false
		}

		let shouldDownload = attemptDates.withLock { dates in
			let currentDate = Date()
			if !isUpdateCheck, let attemptDate = dates[articleID], attemptDate > currentDate.addingTimeInterval(-Self.secondsBetweenAttempts) {
				return false
			}
			dates[articleID] = currentDate
			return true
		}

		if shouldDownload {
			postNotification(name: .ao3ChapterFetchDidStart, articleID: articleID)
			if isUpdateCheck {
				downloadWithUpdateGate(workID: workID, articleID: articleID, accountID: accountID, feedID: feedID, priority: priority)
			} else {
				download(workID: workID, articleID: articleID, accountID: accountID, feedID: feedID, priority: priority)
			}
		} else {
			inFlightArticleIDs.withLock { _ = $0.remove(articleID) }
			Self.logger.debug("downloadIfNeeded: throttled by 60s floor for articleID=\(articleID, privacy: .public) workID=\(workID, privacy: .public)")
		}
		return shouldDownload
	}

	/// Two-Step WIP Update Detection:
	/// Step 1: Fetches Page 1 / Preface metadata (~30 KB) without view_full_work=true.
	/// Compares chapter count, dateModified, and isComplete against the stored article.
	/// If nothing has changed, updates metadata and marks the check complete without downloading full work HTML.
	/// Step 2: If new chapters or modified dates are detected, executes a full monolithic download.
	internal func downloadWithUpdateGate(workID: String, articleID: String, accountID: String, feedID: String, priority: Priority = .interactive) {
		guard let page1URL = AO3Link.workURL(id: workID, fullWork: false, adultView: true) else {
			download(workID: workID, articleID: articleID, accountID: accountID, feedID: feedID, priority: priority)
			return
		}

		Task { @MainActor in
			let activityLog = ActivityLog.shared
			let kind = ActivityKind.fetchAO3Chapter(workID: workID)
			let interactive = priority == .interactive

			let activityID = activityLog.createActivity(owner: .ao3ChapterFetcher, kind: kind, detail: nil)
			activityLog.didStart(id: activityID)

			guard let account = AccountManager.shared.existingAccount(accountID: accountID),
			      let article = (await account.fetchArticlesAsync(.articleIDs([articleID]))).first else {
				await self.performDownload(workID: workID, articleID: articleID, accountID: accountID, feedID: feedID, priority: priority, activityLog: activityLog, activityID: activityID)
				return
			}

			// If the work has no stored content yet, skip the gate and do full fetch directly
			guard article.hasContent else {
				await self.performDownload(workID: workID, articleID: articleID, accountID: accountID, feedID: feedID, priority: priority, activityLog: activityLog, activityID: activityID)
				return
			}

			activityLog.updateProgress(id: activityID, message: "Checking work header metadata...")

			let signedIn = AO3SessionStore.isSignedIn
			var authenticatedAttemptMade = signedIn
			var authenticatedAttemptSawMissing = false
			var effectiveFetchResult: AO3WorkPageFetch

			if signedIn {
				let authResult = await AO3RetryPolicy.perform(interactive: interactive, url: page1URL) {
					try await Self.authenticatedFetch(url: page1URL)
				}
				switch authResult.result {
				case .success:
					effectiveFetchResult = authResult
				case .failure(let failure):
					switch failure {
					case .registrationRequired:
						AO3SessionStore.endSession(reason: .rejectedByAO3)
						fail(articleID: articleID, activityID: activityID, activityLog: activityLog, failure: .sessionEnded)
						return
					case .rateLimited, .challenge, .serviceUnavailable, .hiddenUntilRevealed, .permissionDenied, .adultGate:
						fail(articleID: articleID, activityID: activityID, activityLog: activityLog, failure: failure)
						return
					case .workMissing:
						authenticatedAttemptSawMissing = true
						activityLog.updateProgress(id: activityID, message: "AO3 authenticated metadata check found nothing -- retrying anonymously")
					case .signInRequired:
						authenticatedAttemptMade = false
						activityLog.updateProgress(id: activityID, message: "AO3 authenticated fetch reported no session unexpectedly -- retrying anonymously")
					default:
						activityLog.updateProgress(id: activityID, message: "AO3 authenticated metadata check failed (\(failure.localizedMessage)) -- retrying anonymously")
					}

					let anonymous = await AO3RetryPolicy.perform(interactive: interactive, url: page1URL) {
						try await Self.anonymousFetch(url: page1URL)
					}
					switch anonymous.result {
					case .success:
						effectiveFetchResult = anonymous
					case .failure(let anonFailure):
						if anonFailure.evidencesMissing, !authenticatedAttemptMade || authenticatedAttemptSawMissing {
							await account.setAO3ConfirmedMissingAsync(forArticleID: articleID)
						}
						fail(articleID: articleID, activityID: activityID, activityLog: activityLog, failure: anonFailure)
						return
					}
				}
			} else {
				let anonymous = await AO3RetryPolicy.perform(interactive: interactive, url: page1URL) {
					try await Self.anonymousFetch(url: page1URL)
				}
				switch anonymous.result {
				case .success:
					effectiveFetchResult = anonymous
				case .failure(let failure):
					if failure.evidencesMissing {
						await account.setAO3ConfirmedMissingAsync(forArticleID: articleID)
					}
					fail(articleID: articleID, activityID: activityID, activityLog: activityLog, failure: failure)
					return
				}
			}

			guard let data = effectiveFetchResult.data,
			      let metadata = await Self.extractLightweightMetadata(from: data) else {
				// Fall through to full work download only when lightweight metadata extraction is inconclusive on a 200 page
				await self.performDownload(workID: workID, articleID: articleID, accountID: accountID, feedID: feedID, priority: priority, activityLog: activityLog, activityID: activityID)
				return
			}

			// Compare metadata against existing article:
			let existingTotal = article.chapterTotal
			let newTotal = metadata.chapterTotal
			let existingCurrent = article.chapterCurrent
			let newCurrent = metadata.chapterCurrent

			let chapterCountChanged: Bool = {
				if let newTotal, let existingTotal, newTotal != existingTotal { return true }
				if let newCurrent, let existingCurrent, newCurrent != existingCurrent { return true }
				return false
			}()

			let hasNewerDate = AO3FetchPolicy.hasNewerModifiedDate(existingModified: article.dateModified, existingPublished: article.datePublished, fetchedModified: metadata.dateModified)

			let completionChanged = (metadata.isComplete != nil && metadata.isComplete != article.isComplete)
			let wordCountChanged = (metadata.wordCount != nil && article.wordCount != nil && metadata.wordCount! != article.wordCount!)

			if chapterCountChanged || hasNewerDate || completionChanged || wordCountChanged {
				// New content detected -- proceed to Step 2: full work download
				activityLog.updateProgress(id: activityID, message: "New chapter/updates detected -- downloading full work...")
				await self.performDownload(workID: workID, articleID: articleID, accountID: accountID, feedID: feedID, priority: priority, activityLog: activityLog, activityID: activityID)
			} else {
				// Up to date! Update metadata & stats without downloading chapter bodies
				let additionalTags: Set<String>? = {
					if !metadata.additionalTags.isEmpty {
						return Set(metadata.additionalTags)
					}
					if let existing = article.additionalTags {
						return Set(existing)
					}
					return nil
				}()

				let preservedAuthors: Set<ParsedAuthor>? = metadata.authors.isEmpty
					? article.authors.map { Set($0.map { ParsedAuthor(name: $0.name, url: $0.url, avatarURL: $0.avatarURL, emailAddress: $0.emailAddress) }) }
					: metadata.authors
				let preservedSeries: [ParsedSeriesEntry]? = article.series?.map {
					ParsedSeriesEntry(name: $0.name, index: $0.index, ao3ID: $0.ao3ID, previousWorkURL: $0.previousWorkURL, nextWorkURL: $0.nextWorkURL)
				}
				let preservedCollections: [ParsedCollectionEntry]? = metadata.collections
					?? article.collections.map { $0.map { ParsedCollectionEntry(name: $0.name, slug: $0.slug) } }

				let updatedItem = ParsedItem(
					syncServiceID: article.articleID,
					uniqueID: article.uniqueID,
					feedURL: article.feedID,
					url: article.rawLink ?? "https://archiveofourown.org/works/\(workID)",
					externalURL: article.rawExternalLink,
					title: metadata.title ?? article.title,
					language: nil,
					contentHTML: nil, // Retains existing contentHTML
					contentText: nil,
					markdown: nil,
					summary: metadata.summary ?? article.summary,
					imageURL: article.rawImageLink,
					bannerImageURL: nil,
					datePublished: metadata.datePublished ?? article.datePublished,
					dateModified: metadata.dateModified ?? article.dateModified,
					authors: preservedAuthors,
					tags: additionalTags,
					attachments: nil,
					isAmbrosiaItem: article.isAmbrosiaItem,
					wordCount: metadata.wordCount ?? article.wordCount,
					chapterCurrent: metadata.chapterCurrent ?? article.chapterCurrent,
					chapterTotal: metadata.chapterTotal ?? article.chapterTotal,
					isComplete: metadata.isComplete ?? article.isComplete,
					fandoms: metadata.fandoms.isEmpty ? article.fandoms : metadata.fandoms,
					relationships: metadata.relationships.isEmpty ? article.relationships : metadata.relationships,
					characters: metadata.characters.isEmpty ? article.characters : metadata.characters,
					ratings: metadata.ratings.isEmpty ? article.ratings : metadata.ratings,
					warnings: metadata.warnings.isEmpty ? article.warnings : metadata.warnings,
					categories: metadata.categories.isEmpty ? article.categories : metadata.categories,
					series: preservedSeries,
					commentCount: metadata.commentCount ?? article.commentCount,
					kudosCount: metadata.kudosCount ?? article.kudosCount,
					bookmarkCount: metadata.bookmarkCount ?? article.bookmarkCount,
					hitCount: metadata.hitCount ?? article.hitCount,
					isRestricted: metadata.isRestricted ?? article.isRestricted,
					ao3Language: metadata.language ?? article.language,
					collections: preservedCollections,
					lastPrefaceFetchDate: Date(),
					ao3WorkID: workID
				)
				let now = Date()
				let incomingMetaSnapshot = AO3ArchivalMetadataSnapshot.from(lightweight: metadata, fallbackArticle: article)
				await Self.recordMetadataSnapshotIfChanged(
					account: account,
					articleID: articleID,
					existingArticle: article,
					incomingSnapshot: incomingMetaSnapshot,
					source: "ao3",
					now: now
				)
				_ = await account.updateAsync(feedID: article.feedID, parsedItems: [updatedItem], deleteOlder: false)
				await account.recordWorkCheckTimestamps(
					forArticleID: articleID,
					metadataCheckedAt: now,
					contentCheckedAt: now
				)
				await account.clearAO3ConfirmedMissingAsync(forArticleID: articleID)
				if !article.hasPendingUpdate {
					await account.clearWordCountRegressionFlagAsync(forArticleID: articleID)
				}
				let currentChapterStr = article.chapterCurrent.map(String.init) ?? "1"
				let totalChapterStr = article.chapterTotal.map(String.init) ?? "?"
				activityLog.didComplete(id: activityID, message: "Work is up to date (Ch. \(currentChapterStr)/\(totalChapterStr)) -- no new content", returnedFromCache: effectiveFetchResult.returnedFromCache)
				inFlightArticleIDs.withLock { _ = $0.remove(articleID) }
				self.failures.withLock { $0[articleID] = nil }
				postUpdateCheckDidFinish(
					articleID: articleID,
					outcome: .upToDate(
						chapterCurrent: metadata.chapterCurrent ?? article.chapterCurrent,
						chapterTotal: metadata.chapterTotal ?? article.chapterTotal
					)
				)
			}
		}
	}

	/// The shared fetch flow. Signed in: an authenticated attempt first,
	/// classified by `AO3WorkPageClassifier`. A rate limit, a Cloudflare
	/// challenge, AO3's 503 page, an unrevealed work, a permission wall and
	/// the adult gate end the fetch with no anonymous fallback; a rejected
	/// session ends the session; anything else falls back to one anonymous
	/// attempt. The missing flag is set only on positive evidence from the
	/// anonymous attempt, plus the same evidence from the authenticated one
	/// when signed in. Each attempt gets one retry when interactive.
	internal func download(workID: String, articleID: String, accountID: String, feedID: String, priority: Priority = .interactive) {
		guard let url = AO3Link.workURL(id: workID, fullWork: true, adultView: true) else {
			inFlightArticleIDs.withLock { _ = $0.remove(articleID) }
			return
		}

		Task { @MainActor in
			let activityLog = ActivityLog.shared
			let kind = ActivityKind.fetchAO3Chapter(workID: workID)
			let activityID = activityLog.createActivity(owner: .ao3ChapterFetcher, kind: kind, detail: nil)
			activityLog.didStart(id: activityID)
			await self.performDownload(url: url, workID: workID, articleID: articleID, accountID: accountID, feedID: feedID, priority: priority, activityLog: activityLog, activityID: activityID)
		}
	}

	@MainActor
	private func performDownload(url: URL? = nil, workID: String, articleID: String, accountID: String, feedID: String, priority: Priority, activityLog: ActivityLog, activityID: Int) async {
		guard let url = url ?? AO3Link.workURL(id: workID, fullWork: true, adultView: true) else {
			fail(articleID: articleID, activityID: activityID, activityLog: activityLog, failure: .unrecognizedPage)
			return
		}

		let interactive = priority == .interactive
		let signedIn = AO3SessionStore.isSignedIn
		Self.logger.debug("performDownload: starting articleID=\(articleID, privacy: .public) workID=\(workID, privacy: .public) signedIn=\(signedIn) interactive=\(interactive)")
		// True once an authenticated request actually went out. A
		// signed-in fetch that found no session to send (concurrent
		// sign-out) made no attempt, so it cannot be required to
		// confirm a missing work.
		var authenticatedAttemptMade = signedIn
		var authenticatedAttemptSawMissing = false

		if signedIn {
			let attempt = await AO3RetryPolicy.perform(interactive: interactive, url: url) {
				try await Self.authenticatedFetch(url: url)
			}
			switch attempt.result {
			case .success(let extraction):
				await self.finishSuccessfulFetch(extraction: extraction, workID: workID, articleID: articleID, accountID: accountID, feedID: feedID, activityLog: activityLog, activityID: activityID, dataSizeMessage: ActivityLog.dataSizeMessage(attempt.data ?? Data()), returnedFromCache: false)
				return
			case .failure(let failure):
				switch failure {
				case .registrationRequired:
					// The stored session itself is what AO3 rejected,
					// which is distinct from never having signed in.
					// Ending it makes the next fetch and the Settings
					// sign-in row reflect reality, and records why.
					AO3SessionStore.endSession(reason: .rejectedByAO3)
					fail(articleID: articleID, activityID: activityID, activityLog: activityLog, failure: .sessionEnded)
					return
				case .rateLimited, .challenge, .serviceUnavailable, .hiddenUntilRevealed, .permissionDenied, .adultGate:
					// Terminal: an anonymous request would meet the
					// same limit, challenge or wall.
					fail(articleID: articleID, activityID: activityID, activityLog: activityLog, failure: failure)
					return
				case .workMissing:
					// Not enough alone to confirm the work is gone;
					// remembered for the dual-confirmation rule below.
					authenticatedAttemptSawMissing = true
					activityLog.updateProgress(id: activityID, message: "AO3 authenticated fetch found nothing -- retrying anonymously before confirming missing")
				case .signInRequired:
					// The session was cleared between the isSignedIn
					// check and the request.
					authenticatedAttemptMade = false
					activityLog.updateProgress(id: activityID, message: "AO3 authenticated fetch reported no session unexpectedly -- retrying anonymously")
				default:
					// Network error, unexpected HTTP status or an
					// unrecognized page: not a login problem, so the
					// session is left alone.
					activityLog.updateProgress(id: activityID, message: "AO3 authenticated fetch failed (\(failure.localizedMessage)) -- retrying anonymously")
				}
			}
		}

		let anonymous = await AO3RetryPolicy.perform(interactive: interactive, url: url) {
			try await Self.anonymousFetch(url: url)
		}
		switch anonymous.result {
		case .success(let extraction):
			await self.finishSuccessfulFetch(extraction: extraction, workID: workID, articleID: articleID, accountID: accountID, feedID: feedID, activityLog: activityLog, activityID: activityID, dataSizeMessage: ActivityLog.dataSizeMessage(anonymous.data ?? Data()), returnedFromCache: anonymous.returnedFromCache)
		case .failure(let failure):
			// Only positive evidence (HTTP 404/410 or AO3's explicit
			// not-found copy) sets ao3ConfirmedMissingAt, and when an
			// authenticated attempt was made it must have seen the same
			// evidence. Every other failure is transient.
			if failure.evidencesMissing, !authenticatedAttemptMade || authenticatedAttemptSawMissing,
			   let account = AccountManager.shared.existingAccount(accountID: accountID) {
				await account.setAO3ConfirmedMissingAsync(forArticleID: articleID)
			}
			if failure == .unrecognizedPage {
				// Logged on its own so real deleted-work page shapes
				// can be learned from the Activity Log.
				activityLog.updateProgress(id: activityID, message: "AO3 returned a page Nectar does not recognize -- not treating the work as missing")
			}
			fail(articleID: articleID, activityID: activityID, activityLog: activityLog, failure: failure)
		}
	}

	@concurrent
	private static func detectRegression(existingArticle: Article, extraction: AO3ChapterExtractionResult) async -> String? {
		AO3FetchPolicy.detectRegression(existingArticle: existingArticle, extraction: extraction)
	}

	@concurrent
	private static func computeFingerprints(storedContentHTML: String) async -> (contentHash: String, chapterFingerprints: [AO3ChapterFingerprint], wordCount: Int?)? {
		AO3WorkFingerprinting.fingerprint(storedContentHTML: storedContentHTML)
	}

	@MainActor
	private static func recordMetadataSnapshotIfChanged(
		account: Account,
		articleID: String,
		existingArticle: Article,
		incomingSnapshot: AO3ArchivalMetadataSnapshot,
		source: String,
		now: Date
	) async {
		let incomingHash = incomingSnapshot.archivalHash()
		guard let incomingJSON = incomingSnapshot.encodedJSON() else {
			return
		}

		let latestRecord = await account.fetchLatestWorkMetadataRevisionAsync(forArticleID: articleID)
		var previousSnapshot = latestRecord.flatMap { AO3ArchivalMetadataSnapshot.decode(from: $0.metadataJSON) }

		// Seed the pre-existing metadata row once before recording the first change so
		// the reader never loses the original metadata state.
		if latestRecord == nil {
			let baselineSnapshot = AO3ArchivalMetadataSnapshot.from(article: existingArticle)
			let baselineHash = baselineSnapshot.archivalHash()
			if baselineHash != incomingHash, let baselineJSON = baselineSnapshot.encodedJSON() {
				let baselineDate = existingArticle.dateModified ?? existingArticle.datePublished ?? now
				let baselineSource = existingArticle.isAmbrosiaItem ? "ambrosia" : "ao3"
				let baselineSummary = AO3ArchivalMetadataSnapshot.changeSummary(from: nil, to: baselineSnapshot)
				_ = await account.recordMetadataRevision(
					forArticleID: articleID,
					source: baselineSource,
					metadataHash: baselineHash,
					changeSummary: baselineSummary,
					metadataJSON: baselineJSON,
					observedAt: baselineDate
				)
				previousSnapshot = baselineSnapshot
			}
		}

		let changeSummary = AO3ArchivalMetadataSnapshot.changeSummary(from: previousSnapshot, to: incomingSnapshot)
		_ = await account.recordMetadataRevision(
			forArticleID: articleID,
			source: source,
			metadataHash: incomingHash,
			changeSummary: changeSummary,
			metadataJSON: incomingJSON,
			observedAt: now
		)
	}

	@concurrent
	private static func extractLightweightMetadata(from data: Data) async -> AO3LightweightMetadata? {
		guard let html = String(data: data, encoding: .utf8) else {
			return nil
		}
		return AO3ChapterHTMLExtractor.extractLightweightMetadata(fromWorkPageHTML: html)
	}

	@concurrent
	private static func authenticatedFetch(url: URL) async throws -> AO3WorkPageFetch {
		switch try await AO3AuthenticatedFetcher.fetch(url) {
		case .noSession:
			return .failure(.signInRequired)
		case .rateLimited(let until):
			return .failure(.rateLimited(until: until))
		case .response(let data, let response):
			return AO3WorkPageFetch(result: AO3WorkPageClassifier.classify(data: data, statusCode: response.statusCode), data: data)
		}
	}

	/// Goes through `Downloader`, which holds the shared per-host cooldown. An
	/// interstitial body (Cloudflare challenge, AO3's 503 page) is vetoed from
	/// its cache so a transient block is never replayed.
	@concurrent
	private static func anonymousFetch(url: URL) async throws -> AO3WorkPageFetch {
		let downloadResponse = try await AO3RequestCoordinator.shared.execute(
			key: AO3RequestKey(url: url, method: .get, sessionScope: .guest),
			policy: .defaultPaced
		) {
			try await Downloader.shared.download(url, shouldCache: { data, _ in
				guard let data, let html = String(data: data, encoding: .utf8) else {
					return true
				}
				return !AO3WorkPageClassifier.isInterstitial(html)
			})
		}
		let statusCode = downloadResponse.response?.forcedStatusCode
		return AO3WorkPageFetch(result: AO3WorkPageClassifier.classify(data: downloadResponse.data, statusCode: statusCode), data: downloadResponse.data, returnedFromCache: downloadResponse.returnedFromCache)
	}

	/// Shared success tail for both the authenticated-first path and the
	/// anonymous fallback path in `download` -- persists `extraction`,
	/// completes the Activity Log entry, clears any stale failure/missing
	/// state, and fires the kudos-on-like piggyback. Factored out so the
	/// two call sites (authenticated success, anonymous success) can't
	/// drift apart; `dataSizeMessage`/`returnedFromCache` are threaded
	/// through rather than recomputed here since each path's underlying
	/// `Data`/cache-hit info comes from a different fetch primitive
	/// (`Downloader.shared` vs. `AO3AuthenticatedFetcher`, the latter never
	/// cached).
	@MainActor
	private func finishSuccessfulFetch(extraction: AO3ChapterExtractionResult, workID: String, articleID: String, accountID: String, feedID: String, activityLog: ActivityLog, activityID: Int, dataSizeMessage: String, returnedFromCache: Bool) async {
		guard let account = AccountManager.shared.existingAccount(accountID: accountID) else {
			fail(articleID: articleID, activityID: activityID, activityLog: activityLog, failure: .accountMissing)
			return
		}
		let existingArticles = await account.fetchArticlesAsync(.articleIDs([articleID]))
		guard let existingArticle = existingArticles.first else {
			fail(articleID: articleID, activityID: activityID, activityLog: activityLog, failure: .articleMissing)
			return
		}

		// Task 8's Ambrosia local-only toggle: gates whether this
		// fetch happened at all (AO3FetchPolicy.isNetworkRequestAllowed, above
		// download), not what gets applied from it -- content and
		// stats are always applied together from a fetch that was
		// allowed to happen. Always true for a non-Ambrosia
		// article. Content is still protected independently by the
		// regression guard directly below, same as before this
		// flag was collapsed to one.
		let applyStatsUpdate = !existingArticle.isAmbrosiaItem || AmbrosiaAO3NetworkPreference.updatesEnabled

		let now = Date()
		let incomingMetaSnapshot = AO3ArchivalMetadataSnapshot.from(extraction: extraction, fallbackArticle: existingArticle)
		await Self.recordMetadataSnapshotIfChanged(
			account: account,
			articleID: articleID,
			existingArticle: existingArticle,
			incomingSnapshot: incomingMetaSnapshot,
			source: "ao3",
			now: now
		)

		let incomingChapterHashesJSON = AO3WorkFingerprinting.encodeChapterFingerprints(extraction.chapterFingerprints)
		let incomingContentHash = extraction.contentHash ?? AO3WorkFingerprinting.sha256Hex(extraction.contentHTML)
		let freshness = await account.fetchWorkFreshnessAsync(forArticleID: articleID)

		var storedHash = freshness?.activeContentHash
		var storedFingerprints = AO3WorkFingerprinting.decodeChapterFingerprints(freshness?.activeChapterHashesJSON) ?? []
		var storedWordCount = existingArticle.wordCount
		if existingArticle.hasContent && (storedHash == nil || storedFingerprints.isEmpty),
		   let storedHTML = existingArticle.contentHTML,
		   let lazy = await Self.computeFingerprints(storedContentHTML: storedHTML) {
			storedHash = storedHash ?? lazy.contentHash
			if storedFingerprints.isEmpty {
				storedFingerprints = lazy.chapterFingerprints
			}
			storedWordCount = lazy.wordCount ?? storedWordCount
		}

		if existingArticle.hasContent && !storedFingerprints.isEmpty {
			let comparison = AO3FetchPolicy.compareContent(
				storedContentHash: storedHash,
				storedChapterFingerprints: storedFingerprints,
				storedWordCount: storedWordCount,
				incoming: extraction
			)

			switch comparison {
			case .regressed(let reason, _, _):
				await account.saveWorkRevision(
					forArticleID: articleID,
					source: "ao3",
					status: "regressed",
					contentHash: incomingContentHash,
					firstSeenAt: now,
					lastSeenAt: now,
					wordCount: extraction.wordCount,
					chapterCount: extraction.chapters.count,
					isProtected: false,
					changeSummary: reason,
					chapterHashesJSON: incomingChapterHashesJSON,
					contentHTML: extraction.contentHTML
				)
				await account.recordWorkCheckTimestamps(
					forArticleID: articleID,
					metadataCheckedAt: now,
					contentCheckedAt: now,
					contentFetchedAt: now
				)
				let sourceTag = existingArticle.isAmbrosiaItem ? "Ambrosia item hit regression guard: " : ""
				activityLog.didComplete(id: activityID, message: "\(sourceTag)Shorter AO3 version saved to Work History (\(reason)) -- kept most complete copy active", returnedFromCache: returnedFromCache)
				inFlightArticleIDs.withLock { _ = $0.remove(articleID) }
				failures.withLock { $0[articleID] = nil }
				resolveWaiters(for: articleID, result: .success(()))
				postNotification(name: .ao3ChapterFetchDidComplete, articleID: articleID)
				postUpdateCheckDidFinish(articleID: articleID, outcome: .heldForReview)
				AO3KudosManager.attemptKudosIfNeeded(article: existingArticle, workID: workID, csrfToken: extraction.csrfToken)
				return

			case .unchanged:
				let parsedItem = AO3FetchPolicy.rebuildParsedItem(from: existingArticle, workID: workID, extraction: extraction, applyStatsUpdate: applyStatsUpdate)
				_ = await account.updateAsync(feedID: feedID, parsedItems: [parsedItem], deleteOlder: false)
				await account.recordWorkCheckTimestamps(
					forArticleID: articleID,
					metadataCheckedAt: now,
					contentCheckedAt: now,
					contentFetchedAt: now,
					activeContentHash: incomingContentHash,
					activeContentSource: freshness?.activeContentSource ?? (existingArticle.isAmbrosiaItem ? "ambrosia" : "ao3"),
					chapterHashesJSON: incomingChapterHashesJSON
				)

			case .pureChapterAppend:
				let isAmbrosiaBaseline = (freshness?.activeContentSource == "ambrosia")
					|| (freshness?.activeContentSource == nil && existingArticle.isAmbrosiaItem)
				if isAmbrosiaBaseline {
					await account.archiveCurrentContentAsRevision(
						forArticleID: articleID,
						outgoingStatus: "archived",
						outgoingChangeSummary: "Original Ambrosia import",
						outgoingIsProtected: true,
						outgoingWordCount: storedWordCount,
						outgoingChapterCount: storedFingerprints.count,
						incomingContentHTML: extraction.contentHTML,
						incomingContentHash: incomingContentHash,
						incomingSource: "ao3",
						incomingChapterHashesJSON: incomingChapterHashesJSON,
						incomingWordCount: extraction.wordCount,
						incomingChapterCount: extraction.chapters.count,
						now: now
					)
				}
				let parsedItem = AO3FetchPolicy.rebuildParsedItem(from: existingArticle, workID: workID, extraction: extraction, applyStatsUpdate: applyStatsUpdate)
				_ = await account.updateAsync(feedID: feedID, parsedItems: [parsedItem], deleteOlder: false)
				await account.recordWorkCheckTimestamps(
					forArticleID: articleID,
					metadataCheckedAt: now,
					contentCheckedAt: now,
					contentFetchedAt: now,
					contentChangedAt: now,
					activeContentHash: incomingContentHash,
					activeContentSource: "ao3",
					chapterHashesJSON: incomingChapterHashesJSON
				)

			case .existingChaptersEdited(let changedChapters, let addedCount, let wordDelta):
				if freshness?.isRevisionPinned == true {
					let summary = AO3FetchPolicy.editChangeSummary(
						changedChapterNumbers: changedChapters,
						addedCount: addedCount,
						wordDelta: wordDelta,
						prefix: "Newer AO3 version:"
					)
					await account.saveWorkRevision(
						forArticleID: articleID,
						source: "ao3",
						status: "archived",
						contentHash: incomingContentHash,
						firstSeenAt: now,
						lastSeenAt: now,
						wordCount: extraction.wordCount,
						chapterCount: extraction.chapters.count,
						isProtected: false,
						changeSummary: summary,
						chapterHashesJSON: incomingChapterHashesJSON,
						contentHTML: extraction.contentHTML
					)
					await account.recordWorkCheckTimestamps(
						forArticleID: articleID,
						metadataCheckedAt: now,
						contentCheckedAt: now,
						contentFetchedAt: now
					)
				} else {
					let summary = AO3FetchPolicy.editChangeSummary(
						changedChapterNumbers: changedChapters,
						addedCount: addedCount,
						wordDelta: wordDelta
					)
					let outgoingIsAmbrosia = (freshness?.activeContentSource == "ambrosia")
						|| (freshness?.activeContentSource == nil && existingArticle.isAmbrosiaItem)
					await account.archiveCurrentContentAsRevision(
						forArticleID: articleID,
						outgoingStatus: "archived",
						outgoingChangeSummary: outgoingIsAmbrosia ? "Original Ambrosia import" : summary,
						outgoingIsProtected: outgoingIsAmbrosia,
						outgoingWordCount: storedWordCount,
						outgoingChapterCount: storedFingerprints.count,
						incomingContentHTML: extraction.contentHTML,
						incomingContentHash: incomingContentHash,
						incomingSource: "ao3",
						incomingChapterHashesJSON: incomingChapterHashesJSON,
						incomingWordCount: extraction.wordCount,
						incomingChapterCount: extraction.chapters.count,
						now: now
					)
					let parsedItem = AO3FetchPolicy.rebuildParsedItem(from: existingArticle, workID: workID, extraction: extraction, applyStatsUpdate: applyStatsUpdate)
					_ = await account.updateAsync(feedID: feedID, parsedItems: [parsedItem], deleteOlder: false)
					await account.recordWorkCheckTimestamps(
						forArticleID: articleID,
						metadataCheckedAt: now,
						contentCheckedAt: now,
						contentFetchedAt: now,
						contentChangedAt: now,
						activeContentHash: incomingContentHash,
						activeContentSource: "ao3",
						chapterHashesJSON: incomingChapterHashesJSON
					)
				}
			}
		} else {
			let parsedItem = AO3FetchPolicy.rebuildParsedItem(from: existingArticle, workID: workID, extraction: extraction, applyStatsUpdate: applyStatsUpdate)
			_ = await account.updateAsync(feedID: feedID, parsedItems: [parsedItem], deleteOlder: false)
			await account.recordWorkCheckTimestamps(
				forArticleID: articleID,
				metadataCheckedAt: now,
				contentCheckedAt: now,
				contentFetchedAt: now,
				contentChangedAt: now,
				activeContentHash: incomingContentHash,
				activeContentSource: "ao3",
				chapterHashesJSON: incomingChapterHashesJSON
			)
		}

		Self.logger.debug("finishSuccessfulFetch: persisted articleID=\(articleID, privacy: .public) workID=\(workID, privacy: .public) chapters=\(extraction.chapters.count) contentHTMLLength=\(extraction.contentHTML.count) returnedFromCache=\(returnedFromCache)")

		activityLog.didComplete(id: activityID, message: dataSizeMessage, returnedFromCache: returnedFromCache)
		inFlightArticleIDs.withLock { _ = $0.remove(articleID) }
		failures.withLock { $0[articleID] = nil }
		// A successful fetch means the work is reachable again --
		// either it was a false-positive gate/404, or the author
		// restored it. Clear so AO3FetchPolicy.isStale can consider this article
		// for auto-fetch again instead of being permanently
		// skipped from a stale confirmed-missing flag.
		await account.clearAO3ConfirmedMissingAsync(forArticleID: articleID)
		// Same reasoning for the feed-derived regression flag: this
		// fetch passed the content-level guard, so the flag no longer
		// has a reason to block auto-fetch. Not cleared on the
		// regression path above -- that path stashes a pending update
		// and the flag clears when the reader resolves it.
		await account.clearWordCountRegressionFlagAsync(forArticleID: articleID)
		resolveWaiters(for: articleID, result: .success(()))
		postNotification(name: .ao3ChapterFetchDidComplete, articleID: articleID)
		let outcome: AO3UpdateCheckOutcome = {
			if let previousChapters = existingArticle.chapterCurrent, extraction.chapters.count > previousChapters {
				return .newChapters(added: extraction.chapters.count - previousChapters)
			}
			return .refreshed
		}()
		postUpdateCheckDidFinish(articleID: articleID, outcome: outcome)

		// Task 6 (kudos-on-like), piggyback path: this fetch's
		// response already carried a CSRF token (extraction.csrfToken),
		// so if this book is loved and hasn't had a kudos landed
		// for it yet, leave one now instead of firing a second,
		// dedicated request. existingArticle.status.loved is read
		// before rebuildParsedItem/updateAsync above, but loved
		// isn't a field either of those touch, so it still
		// reflects the book's current state. No-op (including
		// when the feature is off) -- see
		// AO3KudosManager.attemptKudosIfNeeded's own eligibility
		// checks.
		AO3KudosManager.attemptKudosIfNeeded(article: existingArticle, workID: workID, csrfToken: extraction.csrfToken)
	}

	/// Records `failure` as the article's current failure reason, logs it to
	/// the Activity Log, and posts `.ao3ChapterFetchDidFail` (whose `message`
	/// is the failure's localized text) so an already-visible article view can
	/// react immediately rather than waiting for the next fetch attempt.
	@MainActor
	private func fail(articleID: String, activityID: Int, activityLog: ActivityLog, failure: AO3FetchFailure) {
		let message = failure.localizedMessage
		Self.logger.error("fail: articleID=\(articleID, privacy: .public) failure=\(String(describing: failure), privacy: .public) message=\(message, privacy: .public)")
		ErrorLogNotification.post(sourceName: "AO3", sourceID: .ao3, operation: "Fetching work \(articleID)", errorMessage: message)
		let loggedError = NSError(domain: "Nectar", code: -1, userInfo: [NSLocalizedDescriptionKey: message])
		activityLog.didFail(id: activityID, error: loggedError)
		inFlightArticleIDs.withLock { _ = $0.remove(articleID) }
		failures.withLock { $0[articleID] = failure }
		resolveWaiters(for: articleID, result: .failure(failure))
		postNotification(name: .ao3ChapterFetchDidFail, articleID: articleID, message: message)
		postUpdateCheckDidFinish(articleID: articleID, outcome: .failed(message: message, workMissing: failure.evidencesMissing))
	}

	private func postUpdateCheckDidFinish(articleID: String, outcome: AO3UpdateCheckOutcome) {
		let isExplicit = explicitCheckArticleIDs.withLock { $0.remove(articleID) != nil }
		let userInfo: [String: Any] = [
			AO3ChapterFetchUserInfoKey.articleID: articleID,
			AO3ChapterFetchUserInfoKey.outcome: outcome,
			AO3ChapterFetchUserInfoKey.isExplicit: isExplicit
		]
		NotificationCenter.default.postOnMainThread(
			name: .ao3UpdateCheckDidFinish, object: self, userInfo: userInfo
		)
	}

	private func resolveWaiters(for articleID: String, result: Result<Void, AO3FetchFailure>) {
		let pending = waiters.withLock { $0.removeValue(forKey: articleID) } ?? []
		for waiter in pending {
			waiter.continuation.resume(returning: result)
		}
	}

	private func resolveSingleWaiter(articleID: String, waiterID: UUID, result: Result<Void, AO3FetchFailure>) {
		let removed: FetchWaiter? = waiters.withLock { map in
			guard var list = map[articleID],
			      let index = list.firstIndex(where: { $0.id == waiterID }) else {
				return nil
			}
			let waiter = list.remove(at: index)
			if list.isEmpty {
				map.removeValue(forKey: articleID)
			} else {
				map[articleID] = list
			}
			return waiter
		}
		removed?.continuation.resume(returning: result)
	}

	private func postNotification(name: Notification.Name, articleID: String, message: String? = nil) {
		var userInfo: [String: Any] = [AO3ChapterFetchUserInfoKey.articleID: articleID]
		if let message {
			userInfo[AO3ChapterFetchUserInfoKey.message] = message
		}
		NotificationCenter.default.postOnMainThread(
			name: name, object: self, userInfo: userInfo
		)
	}
}
