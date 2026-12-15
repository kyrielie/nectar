//
//  AmbrosiaTransferRefresher.swift
//  Account
//
//  Ambrosia SQLite transfer walk and serial AO3 search-results refresh paths
//  for LocalAccountRefresher.
//

import Foundation
import os
import AO3Kit
import ActivityLog

extension LocalAccountRefresher {

	/// Fetches and imports every page of an Ambrosia `.sqlite` transfer walk
	/// for `feed`, bypassing DownloadSession entirely (see the routing
	/// comment in refreshFeeds). Tracked the same way a JSON parse Task is
	/// (outstandingParseTasks + completeRefreshIfReady), so the refresh pass
	/// doesn't report itself done while a walk is still in flight.
	///
	/// `.incomplete` is reported via `didComplete`, not
	/// `reportFeedRefreshError` -- it's a distinct, visible state, not a feed
	/// error: the walk is retried automatically starting from wherever it
	/// left off (AmbrosiaSQLiteTransferWalkStateStore) on the next scheduled
	/// refresh, so surfacing it as an "error" would overstate how much
	/// attention it needs while understating that it's already self-healing.
	///
	/// Posts `.AccountDidDownloadArticles` via `account.sendNotificationAbout(_:)`
	/// with the new/updated Article values accumulated across every page of the
	/// walk (see AmbrosiaSQLiteTransferFetcher.fetchAndImportWalk), the same
	/// notification the JSON path's account.updateAsync(feed:parsedFeed:) posts
	/// and the timeline observes to insert new articles -- this import path
	/// previously wrote straight into ArticlesTable/StatusesTable without ever
	/// constructing Article/ArticleChanges values, so the notification never
	/// fired for it.
	///
	/// NOT YET RESOLVED: `.incomplete` is currently surfaced only through the
	/// ActivityLog completion message (visible in Settings > Activity Log).
	/// A distinct status in the feed list itself (not just logs) is also
	/// called for -- wiring that into MainFeedCollectionViewCell/
	/// MainFeedRowIdentifier needs a closer look at how that cell already
	/// surfaces per-feed state (if at all) before adding to it; flagged
	/// rather than guessed at here.
	@MainActor func fetchAndImportAmbrosiaSQLiteTransfer(feed: Feed) {
		guard let url = Self.url(for: feed), let account = feed.account else {
			return
		}

		let activityKind = ActivityKind.refreshFeedContent(feedURL: feed.url)
		let activityOwner = self.activityOwner

		trackParseTask { [weak self] in
			guard let self else { return }

			feed.lastCheckDate = Date()
			if let activityOwner {
				ActivityLog.shared.didStart(activityOwner, kind: activityKind)
			}

			do {
				let result = try await AmbrosiaSQLiteTransferFetcher.fetchAndImportWalk(baseURL: url, feedID: feed.feedID, into: account.database)
				switch result {
				case .complete(let pagesImported, let rowsImported, let articleChanges):
					self.newArticlesCount += articleChanges.new?.count ?? 0
					self.updatedArticlesCount += articleChanges.updated?.count ?? 0
					account.sendNotificationAbout(articleChanges)
					Self.logger.notice("LocalAccountRefresher: SQLite transfer walk complete for \(feed.url) -- \(rowsImported) rows across \(pagesImported) page(s)")
					if let activityOwner {
						ActivityLog.shared.didComplete(activityOwner, kind: activityKind, message: "SQLite transfer: \(rowsImported) book\(rowsImported == 1 ? "" : "s") across \(pagesImported) page\(pagesImported == 1 ? "" : "s")")
					}
				case .incomplete(let pagesImported, let rowsImported, let expectedTotal, let lastPageAttempted, let articleChanges):
					self.newArticlesCount += articleChanges.new?.count ?? 0
					self.updatedArticlesCount += articleChanges.updated?.count ?? 0
					if articleChanges.new?.isEmpty != false && articleChanges.updated?.isEmpty != false {
						// sendNotificationAbout(_:) is a no-op for an empty ArticleChanges
						// (see Account.sendNotificationAbout), so fall back to the old
						// best-effort nudge for the case where this pass imported nothing
						// at all before giving up (e.g. every attempt for page 1 failed).
						account.updateUnreadCounts(feeds: [feed])
					} else {
						account.sendNotificationAbout(articleChanges)
					}
					Self.logger.notice("LocalAccountRefresher: SQLite transfer walk incomplete for \(feed.url) -- imported \(rowsImported) of \(expectedTotal) rows across \(pagesImported) page(s) this pass, stopped at page \(lastPageAttempted)")
					if let activityOwner {
						let progressDetail = expectedTotal > 0 ? "\(rowsImported) of \(expectedTotal) books" : "\(rowsImported) books"
						ActivityLog.shared.didComplete(activityOwner, kind: activityKind, message: "Sync incomplete -- \(progressDetail) imported so far, will resume next refresh", durationIsSignificant: false)
					}
				}
			} catch is CancellationError {
				if let activityOwner {
					ActivityLog.shared.didComplete(activityOwner, kind: activityKind, message: "Cancelled", durationIsSignificant: false)
				}
				return
			} catch let error as URLError where error.code == .cancelled {
				if let activityOwner {
					ActivityLog.shared.didComplete(activityOwner, kind: activityKind, message: "Cancelled", durationIsSignificant: false)
				}
				return
			} catch {
				Self.logger.error("LocalAccountRefresher: Ambrosia SQLite transfer failed for \(url.absoluteString): \(error.localizedDescription)")
				self.reportFeedRefreshError(feed: feed, error: error, activityKind: activityKind)
			}
		}
	}

	/// Fetches page 1 of an AO3 search-results feed and imports whatever
	/// works it lists, via `AO3SearchResultsFetcher` (retry/backoff for 5xx
	/// and timeouts, plus Cloudflare-challenge detection -- see that type's
	/// own doc comments).
	///
	/// `deleteOlder: false` on the `updateAsync` call below, deliberately --
	/// page 1 is a partial view of the search, not the whole feed (pagination
	/// is lazy), so treating it as authoritative for pruning
	/// would delete every work that only shows up on page 2+.
	@MainActor func fetchAndImportAO3SearchResultsSerially(feeds: [Feed]) {
		trackParseTask { [weak self] in
			guard let self else { return }
			for (index, feed) in feeds.enumerated() {
				if Task.isCancelled { break }
				if let resumeDate = AO3RateLimit.activeResumeDate(), resumeDate > Date() {
					Self.logger.info("LocalAccountRefresher: stopping AO3 listing batch due to active rate-limit cooldown until \(resumeDate, privacy: .public)")
					break
				}
				guard let url = Self.url(for: feed), let account = feed.account else {
					continue
				}
				let activityKind = ActivityKind.refreshFeedContent(feedURL: feed.url)
				feed.lastCheckDate = Date()

				let result = await AO3SearchFeedRefresher.refresh(url: url, feedURL: feed.url, feedID: feed.feedID, tracker: feed, updater: account, activity: self.activityOwner.map { ($0, activityKind) })
				switch result {
				case .imported, .noResults:
					break
				case .failure(let failure):
					if case .network = failure {
						Self.logger.error("LocalAccountRefresher: AO3 search-results fetch failed for \(url.absoluteString): \(failure.localizedMessage)")
					}
					self.reportFeedRefreshError(feed: feed, error: NSError(domain: "Nectar", code: -1, userInfo: [NSLocalizedDescriptionKey: failure.localizedMessage]), activityKind: activityKind)
				}

				if index + 1 < feeds.count && !Task.isCancelled {
					try? await Task.sleep(nanoseconds: 3_500_000_000)
				}
			}
		}
	}

}
