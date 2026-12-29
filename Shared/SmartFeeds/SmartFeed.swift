//
//  SmartFeed.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 11/19/17.
//  Copyright © 2017 Ranchero Software. All rights reserved.
//

import Foundation
import RSCore
import Articles
import ArticlesDatabase
import Account
import Images

@MainActor final class SmartFeed: PseudoFeed {
	var account: Account?

	public var defaultReadFilterType: ReadFilterType {
		return .none
	}

	// True only for the Last Opened feed -- see SceneCoordinator.replaceArticles
	// (fixed most-recently-opened-first order, bypassing sortField/sortDirection)
	// and SceneCoordinator.currentArticle's didSet (suppresses recordBookOpened
	// when the book was opened from this feed, so opening row 4 doesn't jump it
	// to row 1 in the same list you're looking at).
	public var forcesLastOpenedSort: Bool {
		delegate is LastOpenedFeedDelegate
	}

	public var forcesSearchRelevanceSort: Bool {
		delegate is SearchFeedDelegate || delegate is LibrarySearchFeedDelegate || delegate is AO3SeriesFeedDelegate
	}

	var savedSearchID: UUID? {
		(delegate as? LibrarySearchFeedDelegate)?.savedSearchID
	}

	var librarySearchState: LibrarySearchState? {
		(delegate as? LibrarySearchFeedDelegate)?.state
	}

	var ao3SeriesDelegate: AO3SeriesFeedDelegate? {
		delegate as? AO3SeriesFeedDelegate
	}

	private(set) var orderedSearchBookKeys = [String]()
	private(set) var searchSnippetsByBookKey = [String: String]()

	var sidebarItemID: SidebarItemIdentifier? {
		delegate.sidebarItemID
	}

	var nameForDisplay: String {
		return delegate.nameForDisplay
	}

	var unreadCount = 0 {
		didSet {
			if unreadCount != oldValue {
				postUnreadCountDidChangeNotification()
			}
		}
	}

	var smallIcon: IconImage? {
		return delegate.smallIcon
	}

	private let delegate: SmartFeedDelegate
	private var unreadCounts = [String: Int]()
	private var unreadCountGenerations = [String: UInt64]()
	let bookKeyIndex = SmartFeedBookKeyIndex()

	init(delegate: SmartFeedDelegate) {
		self.delegate = delegate
		NotificationCenter.default.addObserver(self, selector: #selector(unreadCountDidChange(_:)), name: .UnreadCountDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(statusesDidChange(_:)), name: .StatusesDidChange, object: nil)
		queueFetchUnreadCounts() // Fetch unread count at startup
	}

	@objc func unreadCountDidChange(_ note: Notification) {
		if note.object is AppDelegate {
			queueFetchUnreadCounts()
		}
	}

	// Starred/loved status changes don't affect true unread counts, but
	// Read Later/Loved/All Read repurpose this badge as a total count, so
	// it needs to be recomputed whenever any status changes too.
	@objc func statusesDidChange(_ note: Notification) {
		queueFetchUnreadCounts()
	}

	@objc func fetchUnreadCounts() {
		let activeAccounts = AccountManager.shared.activeAccounts

		// Remove any accounts that are no longer active or have been deleted
		let activeAccountIDs = activeAccounts.map { $0.accountID }
		for accountID in unreadCounts.keys {
			if !activeAccountIDs.contains(accountID) {
				unreadCounts.removeValue(forKey: accountID)
			}
		}

		if activeAccounts.isEmpty {
			updateUnreadCount()
		} else {
			for account in activeAccounts {
				fetchUnreadCount(account: account)
			}
		}
	}

}

extension SmartFeed: ArticleFetcher {

	func fetchArticles() -> Set<Article> {
		let articles = delegate.fetchArticles()
		let memberships = AccountManager.shared.fetchShelfMembershipsByWorkID(workIDs: Set(articles.map(\.articleID)))
		bookKeyIndex.update(for: articles, membershipsByWorkID: memberships)
		return articles
	}

	func fetchArticlesAsync() async -> Set<Article> {
		if let matches = await delegate.fetchArticleSearchMatchesOrderedAsync() {
			let ordered = matches.map(\.article)
			orderedSearchBookKeys = ordered.map(\.bookKey)
			var snippets = [String: String]()
			for match in matches {
				if let snippet = match.snippet, snippets[match.article.bookKey] == nil {
					snippets[match.article.bookKey] = snippet
				}
			}
			searchSnippetsByBookKey = snippets
			let articles = Set(ordered)
			let memberships = await AccountManager.shared.fetchShelfMembershipsByWorkIDAsync(workIDs: Set(articles.map(\.articleID)))
			bookKeyIndex.update(for: articles, membershipsByWorkID: memberships)
			return articles
		}
		searchSnippetsByBookKey = [:]
		if let ordered = await delegate.fetchArticlesOrderedAsync() {
			orderedSearchBookKeys = ordered.map(\.bookKey)
			let articles = Set(ordered)
			let memberships = await AccountManager.shared.fetchShelfMembershipsByWorkIDAsync(workIDs: Set(articles.map(\.articleID)))
			bookKeyIndex.update(for: articles, membershipsByWorkID: memberships)
			return articles
		}
		orderedSearchBookKeys = []
		let articles = await delegate.fetchArticlesAsync()
		let memberships = await AccountManager.shared.fetchShelfMembershipsByWorkIDAsync(workIDs: Set(articles.map(\.articleID)))
		bookKeyIndex.update(for: articles, membershipsByWorkID: memberships)
		return articles
	}

	// Unread counts intentionally keep counting every occurrence, not just
	// deduplicated books -- collapsing duplicates here would make the badge
	// disagree with what "mark all as read" actually walks through. Dedup is
	// a timeline *display* concern (see fetchArticles/fetchArticlesAsync
	// above), not a counting one.
	func fetchUnreadArticles() -> Set<Article> {
		delegate.fetchUnreadArticles()
	}

	func fetchUnreadArticlesAsync() async -> Set<Article> {
		await delegate.fetchUnreadArticlesAsync()
	}
}

extension SmartFeed: SmartFeedArticleGroupProviding {
}

private extension SmartFeed {

	func queueFetchUnreadCounts() {
		CoalescingQueue.standard.add(self, #selector(fetchUnreadCounts))
	}

	func fetchUnreadCount(account: Account) {
		let accountID = account.accountID
		let generation = (unreadCountGenerations[accountID] ?? 0) &+ 1
		unreadCountGenerations[accountID] = generation
		Task { @MainActor [weak self] in
			guard let self else { return }
			let unreadCount = await self.delegate.fetchUnreadCount(account: account)
			guard self.unreadCountGenerations[accountID] == generation else { return }
			self.unreadCounts[accountID] = unreadCount
			self.updateUnreadCount()
		}
	}

	func updateUnreadCount() {
		var updatedUnreadCount = 0
		for account in AccountManager.shared.activeAccounts {
			if let oneUnreadCount = unreadCounts[account.accountID] {
				updatedUnreadCount += oneUnreadCount
			}
		}

		unreadCount = updatedUnreadCount
	}
}

struct HiddenArticlesFeedDelegate: SmartFeedDelegate {

	var sidebarItemID: SidebarItemIdentifier? {
		SidebarItemIdentifier.smartFeed("HiddenArticlesFeedDelegate")
	}

	var nameForDisplay: String {
		NSLocalizedString("Hidden Works", comment: "Hidden Works timeline title")
	}

	let fetchType: FetchType = .today(nil)
	var smallIcon: IconImage? = Assets.Images.searchFeed

	func fetchArticles() -> Set<Article> {
		Set()
	}

	func fetchArticlesAsync() async -> Set<Article> {
		var result = Set<Article>()
		for account in AccountManager.shared.activeAccounts {
			let hidden = await account.tagRules.fetchHiddenArticlesAsync()
			result.formUnion(hidden)
		}
		return result
	}

	func fetchUnreadArticlesAsync() async -> Set<Article> {
		(await fetchArticlesAsync()).unreadArticles()
	}

	func fetchUnreadCount(account: Account) async -> Int {
		await account.tagRules.hiddenArticleCountAsync()
	}
}
