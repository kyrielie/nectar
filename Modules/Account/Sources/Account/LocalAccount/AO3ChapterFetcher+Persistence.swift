//
//  AO3ChapterFetcher+Persistence.swift
//  Account
//
//  SQLite persistence execution, regression archival, waiter resolution, and
//  failure reporting for AO3ChapterFetcher.
//

import Foundation
import os
import RSParser
import Articles
import AO3Kit
import ActivityLog
import ErrorLog

nonisolated extension AO3ChapterFetcher {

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
	func finishSuccessfulFetch(extraction: AO3ChapterExtractionResult, workID: String, articleID: String, accountID: String, feedID: String, activityLog: ActivityLog, activityID: Int, dataSizeMessage: String, returnedFromCache: Bool) async {
		guard let account = self.accountLookup(accountID) else {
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
		let freshness = await account.workRevisions.fetchWorkFreshnessAsync(forArticleID: articleID)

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

		let plan = AO3FetchPolicy.planPersistence(
			existingHasContent: existingArticle.hasContent,
			isAmbrosiaItem: existingArticle.isAmbrosiaItem,
			activeContentSource: freshness?.activeContentSource,
			isRevisionPinned: freshness?.isRevisionPinned == true,
			storedContentHash: storedHash,
			storedChapterFingerprints: storedFingerprints,
			storedWordCount: storedWordCount,
			incoming: extraction
		)

		switch plan {
		case .saveRegressedRevision(let reason, let isAmbrosiaItem):
			await account.workRevisions.saveWorkRevision(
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
			await account.workRevisions.recordWorkCheckTimestamps(
				forArticleID: articleID,
				metadataCheckedAt: now,
				contentCheckedAt: now,
				contentFetchedAt: now
			)
			let sourceTag = isAmbrosiaItem ? "Ambrosia item hit regression guard: " : ""
			activityLog.didComplete(id: activityID, message: "\(sourceTag)Shorter AO3 version saved to Work History (\(reason)) -- kept most complete copy active", returnedFromCache: returnedFromCache)
			inFlightArticleIDs.withLock { _ = $0.remove(articleID) }
			failures.withLock { $0[articleID] = nil }
			resolveWaiters(for: articleID, result: .success(()))
			postNotification(name: .ao3ChapterFetchDidComplete, articleID: articleID)
			postUpdateCheckDidFinish(articleID: articleID, outcome: .heldForReview)
			AO3KudosManager.attemptKudosIfNeeded(article: existingArticle, workID: workID, csrfToken: extraction.csrfToken)
			return

		case .updateUnchanged(let activeContentSource):
			let parsedItem = AO3FetchPolicy.rebuildParsedItem(from: existingArticle, workID: workID, extraction: extraction, applyStatsUpdate: applyStatsUpdate)
			_ = await account.updateAsync(feedID: feedID, parsedItems: [parsedItem], deleteOlder: false)
			await account.workRevisions.recordWorkCheckTimestamps(
				forArticleID: articleID,
				metadataCheckedAt: now,
				contentCheckedAt: now,
				contentFetchedAt: now,
				activeContentHash: incomingContentHash,
				activeContentSource: activeContentSource,
				chapterHashesJSON: incomingChapterHashesJSON
			)

		case .applyChapterAppend(let archiveAmbrosiaBaseline):
			if archiveAmbrosiaBaseline {
				await account.workRevisions.archiveCurrentContentAsRevision(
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
			await account.workRevisions.recordWorkCheckTimestamps(
				forArticleID: articleID,
				metadataCheckedAt: now,
				contentCheckedAt: now,
				contentFetchedAt: now,
				contentChangedAt: now,
				activeContentHash: incomingContentHash,
				activeContentSource: "ao3",
				chapterHashesJSON: incomingChapterHashesJSON
			)

		case .savePinnedEditRevision(let changeSummary):
			await account.workRevisions.saveWorkRevision(
				forArticleID: articleID,
				source: "ao3",
				status: "archived",
				contentHash: incomingContentHash,
				firstSeenAt: now,
				lastSeenAt: now,
				wordCount: extraction.wordCount,
				chapterCount: extraction.chapters.count,
				isProtected: false,
				changeSummary: changeSummary,
				chapterHashesJSON: incomingChapterHashesJSON,
				contentHTML: extraction.contentHTML
			)
			await account.workRevisions.recordWorkCheckTimestamps(
				forArticleID: articleID,
				metadataCheckedAt: now,
				contentCheckedAt: now,
				contentFetchedAt: now
			)

		case .archiveAndApplyEdit(let outgoingChangeSummary, let outgoingIsProtected):
			await account.workRevisions.archiveCurrentContentAsRevision(
				forArticleID: articleID,
				outgoingStatus: "archived",
				outgoingChangeSummary: outgoingChangeSummary,
				outgoingIsProtected: outgoingIsProtected,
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
			await account.workRevisions.recordWorkCheckTimestamps(
				forArticleID: articleID,
				metadataCheckedAt: now,
				contentCheckedAt: now,
				contentFetchedAt: now,
				contentChangedAt: now,
				activeContentHash: incomingContentHash,
				activeContentSource: "ao3",
				chapterHashesJSON: incomingChapterHashesJSON
			)

		case .applyInitialFetch:
			let parsedItem = AO3FetchPolicy.rebuildParsedItem(from: existingArticle, workID: workID, extraction: extraction, applyStatsUpdate: applyStatsUpdate)
			_ = await account.updateAsync(feedID: feedID, parsedItems: [parsedItem], deleteOlder: false)
			await account.workRevisions.recordWorkCheckTimestamps(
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
	func fail(articleID: String, activityID: Int, activityLog: ActivityLog, failure: AO3FetchFailure) {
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

	func postUpdateCheckDidFinish(articleID: String, outcome: AO3UpdateCheckOutcome) {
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

	func resolveWaiters(for articleID: String, result: Result<Void, AO3FetchFailure>) {
		let pending = waiters.withLock { $0.removeValue(forKey: articleID) } ?? []
		for waiter in pending {
			waiter.continuation.resume(returning: result)
		}
	}

	func resolveSingleWaiter(articleID: String, waiterID: UUID, result: Result<Void, AO3FetchFailure>) {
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

	func postNotification(name: Notification.Name, articleID: String, message: String? = nil) {
		var userInfo: [String: Any] = [AO3ChapterFetchUserInfoKey.articleID: articleID]
		if let message {
			userInfo[AO3ChapterFetchUserInfoKey.message] = message
		}
		NotificationCenter.default.postOnMainThread(
			name: name, object: self, userInfo: userInfo
		)
	}
}
