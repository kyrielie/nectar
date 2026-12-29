//
//  TimelineArticleLoader.swift
//  Nectar
//

import UIKit
import SwiftUI
import UserNotifications
import SafariServices
import os
import RSCore
import RSWeb
import RSTree
import Account
import Articles
import ArticlesDatabase
import AO3Kit

@MainActor enum TimelineArticleLoader {}

extension SceneCoordinator {

	// MARK: Fetching Articles

	func emptyTheTimeline() {
		if !articles.isEmpty {
			replaceArticles(with: Set<Article>(), animated: false)
		}
	}

	func sortParametersDidChange() {
		replaceArticles(with: Set(articles), animated: true)
	}

	@objc func feedSettingDidChange(_ note: Notification) {
		guard let feed = note.object as? Feed,
		      let activeFeed = timelineFeed as? Feed,
		      feed === activeFeed,
		      let key = note.userInfo?[Feed.SettingUserInfoKey] as? Feed.SettingKey,
		      key == .timelineSortField || key == .timelineSortDirection else {
			return
		}
		sortParametersDidChange()
	}

	@objc func shelfMembershipsDidChange(_ note: Notification) {
		if let activeFeed = timelineFeed as? Feed {
			let affectedFeeds = note.userInfo?[Account.UserInfoKey.feeds] as? Set<Feed>
			if affectedFeeds == nil || affectedFeeds?.contains(activeFeed) == true {
				refreshTimeline(resetScroll: false)
			}
		} else if timelineFeed is PseudoFeed || timelineFeed is Folder {
			refreshTimeline(resetScroll: false)
		}
	}

	static func unexpandedSeriesID(for article: Article) -> String? {
		guard !article.hasContent,
		      article.uniqueID.hasPrefix("series-placeholder-"),
		      let rawLink = article.rawLink,
		      let url = URL(string: rawLink),
		      AO3Link.workID(fromPermalink: rawLink) == nil else {
			return nil
		}
		return AO3Link.seriesID(from: url)
	}

	func expandSeriesPlaceholderIfNeeded(for article: Article) -> Bool {
		guard let seriesID = Self.unexpandedSeriesID(for: article), let account = article.account else {
			return false
		}
		let feedID = article.feedID
		let placeholderWorkID = article.articleID
		guard !inFlightSeriesExpansions.contains(placeholderWorkID) else {
			return true
		}
		inFlightSeriesExpansions.insert(placeholderWorkID)
		Task { @MainActor [weak self] in
			defer { self?.inFlightSeriesExpansions.remove(placeholderWorkID) }
			let result = await AO3SeriesNavigator.importSeriesOneTime(ao3SeriesID: seriesID, feedID: feedID, account: account)
			if result.newWorkCount + result.existingWorkCount > 0 {
				await account.delete(articleIDs: [placeholderWorkID])
				self?.refreshTimeline(resetScroll: false)
			} else {
				let message = result.failure?.localizedMessage ?? NSLocalizedString("No works were found in this series.", comment: "Empty series expansion message")
				let alert = UIAlertController(
					title: NSLocalizedString("Couldn't Expand Series", comment: "Series placeholder expansion failure title"),
					message: message,
					preferredStyle: .alert
				)
				alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "OK"), style: .default))
				self?.rootSplitViewController.topmostPresentedViewController.present(alert, animated: true)
			}
		}
		return true
	}

	func replaceArticles(with unsortedArticles: Set<Article>, animated: Bool) {
		let sortedArticles: ArticleArray
		if timelineFeed?.forcesLastOpenedSort == true {
			// Fixed order, ignoring AppDefaults.shared.timelineSortField/
			// timelineSortDirection entirely -- this feed's entire reason to
			// exist is "most recently opened first," regardless of whatever
			// the user has the Timeline Layout sort set to elsewhere.
			sortedArticles = Array(unsortedArticles).sorted {
				($0.status.lastOpenedAt ?? .distantPast) > ($1.status.lastOpenedAt ?? .distantPast)
			}
		} else if let smartFeed = timelineFeed as? SmartFeed, smartFeed.forcesSearchRelevanceSort, !smartFeed.orderedSearchBookKeys.isEmpty {
			var rankByBookKey = [String: Int](minimumCapacity: smartFeed.orderedSearchBookKeys.count)
			for (index, bookKey) in smartFeed.orderedSearchBookKeys.enumerated() where rankByBookKey[bookKey] == nil {
				rankByBookKey[bookKey] = index
			}
			sortedArticles = Array(unsortedArticles).sorted {
				let lhsRank = rankByBookKey[$0.bookKey] ?? .max
				let rhsRank = rankByBookKey[$1.bookKey] ?? .max
				if lhsRank != rhsRank {
					return lhsRank < rhsRank
				}
				return $0.articleID < $1.articleID
			}
		} else {
			let activeFeed = timelineFeed as? Feed
			let (effectiveSortField, effectiveSortDirection) = activeFeed?.effectiveTimelineSort(
				globalField: sortField,
				globalDirection: sortDirection
			) ?? (sortField, sortDirection)
			sortedArticles = Array(unsortedArticles).sorted(by: effectiveSortField, sortDirection: effectiveSortDirection, groupByFeed: groupByFeed)
		}
		replaceArticles(with: sortedArticles, animated: animated)
	}

	func replaceArticles(with sortedArticles: ArticleArray, animated: Bool) {
		if articles != sortedArticles {
			articles = sortedArticles

			// Update currentArticle to the new instance if it's still in the timeline.
			// If the article is no longer in the timeline, keep showing it anyway -
			// don't blank the user's screen just because the article filtered out.
			// Skip during state restoration so the restored article stays open.
			if !isRestoringState, let currentArticle {
				if let newArticle = sortedArticles.first(where: { $0.articleID == currentArticle.articleID && $0.accountID == currentArticle.accountID }) {
					self.currentArticle = newArticle
				}
			}

			updateShowNamesAndIcons()
			if showIcons {
				IconImageCache.shared.prefetchImagesForArticles(articles)
			}
			updateUnreadCount()
			mainTimelineViewController?.reloadArticles(animated: animated)
		}
	}

	func queueFetchAndMergeArticles() {
		fetchAndMergeArticlesQueue.add(self, #selector(fetchAndMergeArticlesAsync))
	}

	@objc func fetchAndMergeArticlesAsync() {
		fetchAndMergeArticlesAsync(animated: true) {
			self.mainTimelineViewController?.reinitializeArticles(resetScroll: false)
			self.mainTimelineViewController?.restoreSelectionIfNecessary(adjustScroll: false)
		}
	}

	static func filteringHiddenArticles(_ articles: ArticleArray) async -> ArticleArray {
		var idsByAccount: [String: (account: Account, ids: Set<String>)] = [:]
		for article in articles {
			guard let account = article.account else { continue }
			var entry = idsByAccount[account.accountID] ?? (account, Set<String>())
			entry.ids.insert(article.articleID)
			idsByAccount[account.accountID] = entry
		}
		guard !idsByAccount.isEmpty else { return articles }

		var hiddenByAccount: [String: Set<String>] = [:]
		for (accountID, entry) in idsByAccount {
			let hidden = await entry.account.tagRules.hiddenArticleIDsAsync(among: entry.ids)
			if !hidden.isEmpty {
				hiddenByAccount[accountID] = hidden
			}
		}
		guard !hiddenByAccount.isEmpty else { return articles }

		return articles.filter { article in
			guard let accountID = article.account?.accountID,
			      let hidden = hiddenByAccount[accountID] else {
				return true
			}
			return !hidden.contains(article.articleID)
		}
	}

	func fetchAndMergeArticlesAsync(animated: Bool = true, completion: (() -> Void)? = nil) {

		// completion is never called if timelineFeed is nil -- callers that need
		// a guaranteed callback must not rely on this alone.
		guard let timelineFeed = timelineFeed else {
			return
		}

		fetchUnsortedArticlesAsync(for: [timelineFeed]) { [weak self] (unsortedArticles) in
			// Merge articles by articleID. For any unique articleID in current articles, add to unsortedArticles.
			guard let strongSelf = self else {
				return
			}
			let unsortedArticleIDs = unsortedArticles.articleIDs()
			let candidateRetained = strongSelf.articles.filter { article in
				guard !unsortedArticleIDs.contains(article.articleID) else { return false }
				if !article.feedID.isEmpty, article.account?.existingFeed(withFeedID: article.feedID) == nil {
					return false
				}
				return true
			}

			if candidateRetained.isEmpty {
				strongSelf.replaceArticles(with: unsortedArticles, animated: animated)
				completion?()
				return
			}

			let capturedSerial = strongSelf.fetchSerialNumber
			Task { @MainActor [weak strongSelf] in
				guard let strongSelf else { return }
				let visibleRetained = await Self.filteringHiddenArticles(candidateRetained)
				guard strongSelf.fetchSerialNumber == capturedSerial else { return }
				var updatedArticles = unsortedArticles
				for article in visibleRetained {
					updatedArticles.insert(article)
				}
				strongSelf.replaceArticles(with: updatedArticles, animated: animated)
				completion?()
			}
		}

	}

	func cancelPendingAsyncFetches() {
		// Every call site of fetchUnsortedArticlesAsync routes through here,
		// bumping fetchSerialNumber and canceling fetchRequestQueue -- an
		// unrelated call landing here while another fetch is still in flight
		// makes that fetch's own completion find operation.id != fetchSerialNumber
		// and silently never call back. See fetchAndMergeArticlesAsync's callers
		// that need a guaranteed callback.
		fetchSerialNumber += 1
		fetchRequestQueue.cancelAllRequests()
	}

	func fetchAndReplaceArticlesAsync(animated: Bool, emptyFirst: Bool = true, completion: @escaping () -> Void) {
		// To be called when we need to do an entire fetch, but an async delay is okay.
		// Example: we have the Today feed selected, and the calendar day just changed.
		cancelPendingAsyncFetches()
		if emptyFirst {
			emptyTheTimeline()
		}
		guard let timelineFeed = timelineFeed else {
			completion()
			return
		}

		var fetchers = [ArticleFetcher]()
		fetchers.append(timelineFeed)
		if exceptionArticleFetcher != nil {
			fetchers.append(exceptionArticleFetcher!)
			exceptionArticleFetcher = nil
		}

		fetchUnsortedArticlesAsync(for: fetchers) { [weak self] (articles) in
			self?.replaceArticles(with: articles, animated: animated)
			completion()
		}

	}

	func fetchUnsortedArticlesAsync(for representedObjects: [Any], completion: @escaping ArticleSetBlock) {
		// The callback will *not* be called if the fetch is no longer relevant — that is,
		// if it’s been superseded by a newer fetch, or the timeline was emptied, etc., it won’t get called.
		precondition(Thread.isMainThread)
		cancelPendingAsyncFetches()

		let fetchers = representedObjects.compactMap { $0 as? ArticleFetcher }
		let assignedSerialNumber = fetchSerialNumber
		Self.logger.debug("SceneCoordinator: fetchUnsortedArticlesAsync queuing operation id=\(assignedSerialNumber, privacy: .public) for \(fetchers.count, privacy: .public) fetcher(s)")
		let fetchOperation = FetchRequestOperation(id: fetchSerialNumber, hidingReadArticlesState: hidingReadArticlesState, fetchers: fetchers) { [weak self] (articles, operation) in
			precondition(Thread.isMainThread)
			// If isCanceled is true or the id mismatches (superseded by a newer
			// fetch bumping fetchSerialNumber while this one was in flight),
			// completion(articles) -- and everything downstream of it, including
			// selectArticleInCurrentFeed -- never runs. See
			// fetchAndMergeArticlesAsync's callers that need a guaranteed callback.
			guard !operation.isCanceled, let strongSelf = self, operation.id == strongSelf.fetchSerialNumber else {
				self?.isRestoringState = false
				return
			}
			completion(articles)
		}

		fetchRequestQueue.add(fetchOperation)
	}

	func timelineFetcherContainsAnyPseudoFeed() -> Bool {
		if timelineFeed is PseudoFeed {
			return true
		}
		return false
	}

	func timelineFetcherContainsAnyFolder() -> Bool {
		if timelineFeed is Folder {
			return true
		}
		return false
	}

	func timelineFetcherContainsAnyFeed(_ feeds: Set<Feed>) -> Bool {

		// Return true if there’s a match or if a folder contains (recursively) one of feeds

		if let feed = timelineFeed as? Feed {
			for oneFeed in feeds {
				if feed.feedID == oneFeed.feedID || feed.url == oneFeed.url {
					return true
				}
			}
		} else if let folder = timelineFeed as? Folder {
			for oneFeed in feeds {
				if folder.hasFeed(with: oneFeed.feedID) || folder.hasFeed(withURL: oneFeed.url) {
					return true
				}
			}
		}

		return false

	}

}
