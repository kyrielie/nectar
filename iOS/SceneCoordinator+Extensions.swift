//
//  SceneCoordinator+Extensions.swift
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

// MARK: UISplitViewControllerDelegate

extension SceneCoordinator: UISplitViewControllerDelegate {

	func splitViewController(_ svc: UISplitViewController, topColumnForCollapsingToProposedTopColumn proposedTopColumn: UISplitViewController.Column) -> UISplitViewController.Column {
		switch proposedTopColumn {
		case .supplementary:
			if currentFeedIndexPath != nil {
				return .supplementary
			} else {
				return .primary
			}
		case .secondary:
			if currentArticle != nil {
				return .secondary
			} else {
				if currentFeedIndexPath != nil {
					return .supplementary
				} else {
					return .primary
				}
			}
		default:
			return .primary
		}
	}

	func splitViewController(_ svc: UISplitViewController, willChangeTo displayMode: UISplitViewController.DisplayMode) {
		AppDefaults.shared.splitViewPreferredDisplayMode = displayMode.rawValue
	}

}

// MARK: UINavigationControllerDelegate

extension SceneCoordinator: UINavigationControllerDelegate {

	func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
		guard UIApplication.shared.applicationState != .background else {
			return
		}

		guard rootSplitViewController.isCollapsed else {
			return
		}

		// If we are showing the Feeds and only the feeds start clearing stuff
		if viewController === mainFeedCollectionViewController && !isTimelineViewControllerPending {
			activityManager.invalidateCurrentActivities()
			selectFeed(nil, animations: [.scroll, .select, .navigation])
			return
		}

		// If we are using a phone and navigate away from the detail, clear up the article resources (including activity).
		// Don't clear it if we have pushed an ArticleViewController, but don't yet see it on the navigation stack.
		// This happens when we are going to the next unread and we need to grab another timeline to continue.  The
		// ArticleViewController will be pushed, but we will briefly show the Timeline.  Don't clear things out when that happens.
		// Also skip during state restoration so we don't clear the restored article.
		if viewController === mainTimelineViewController && rootSplitViewController.isCollapsed && !isArticleViewControllerPending && !isRestoringState {
			currentArticle = nil
			mainTimelineViewController?.updateArticleSelection(animations: [.scroll, .select, .navigation])
			activityManager.invalidateReading()

			// Restore any bars hidden by the article controller
			showStatusBar()
			navigationController.setNavigationBarHidden(false, animated: true)
			navigationController.setToolbarHidden(false, animated: true)
			return
		}
	}

}

// MARK: Private

extension SceneCoordinator {

	func markArticlesWithUndo(_ articles: [Article], statusKey: ArticleStatus.Key, flag: Bool, completion: (() -> Void)? = nil) {
		guard let undoManager else {
			Self.logger.error("markArticlesWithUndo: undoManager is nil (rootSplitViewController not in responder chain?); dropping \(articles.count) status write(s) for statusKey \(statusKey.rawValue, privacy: .public)")
			completion?()
			return
		}
		guard let markReadCommand = MarkStatusCommand(initialArticles: articles, statusKey: statusKey, flag: flag, undoManager: undoManager, completion: completion) else {
			Self.logger.debug("markArticlesWithUndo: no-op, \(articles.count) article(s) already at statusKey \(statusKey.rawValue, privacy: .public) == \(flag)")
			completion?()
			return
		}
		runCommand(markReadCommand)
	}

	func updateUnreadCount() {
		var count = 0
		for article in articles {
			if !article.status.read {
				count += 1
			}
		}
		timelineUnreadCount = count
	}

	func rebuildArticleDictionaries() {
		var idDictionary = [String: Article]()

		for article in articles {
			idDictionary[article.articleID] = article
		}

		_idToArticleDictionary = idDictionary
		articleDictionaryNeedsUpdate = false
	}

	func ensureFeedIsAvailableToSelect(_ sidebarItem: SidebarItem, completion: @escaping () -> Void) {
		Self.logger.debug("SceneCoordinator: ensureFeedIsAvailableToSelect")

		addToFilterExceptionsIfNecessary(sidebarItem)
		addVisibleSidebarItemsToFilterExceptions()

		rebuildBackingStores(completion: {
			self.treeControllerDelegate.resetFilterExceptions()
			completion()
		})
	}

	func addToFilterExceptionsIfNecessary(_ sidebarItem: SidebarItem?) {
		if isReadFeedsFiltered, let sidebarItemID = sidebarItem?.sidebarItemID {
			if sidebarItem is SmartFeed {
				treeControllerDelegate.addFilterException(sidebarItemID)
			} else if let folderFeed = sidebarItem as? Folder {
				if folderFeed.account?.existingFolder(withID: folderFeed.folderID) != nil {
					treeControllerDelegate.addFilterException(sidebarItemID)
				}
			} else if let feed = sidebarItem as? Feed {
				if feed.account?.existingFeed(withFeedID: feed.feedID) != nil {
					treeControllerDelegate.addFilterException(sidebarItemID)
					addParentFolderToFilterExceptions(feed)
				}
			}
		}
	}

	func addParentFolderToFilterExceptions(_ sidebarItem: SidebarItem) {
		guard let node = treeController.rootNode.descendantNodeRepresentingObject(sidebarItem as AnyObject),
			  let folder = node.parent?.representedObject as? Folder,
			  let folderSidebarItemID = folder.sidebarItemID else {
			return
		}

		treeControllerDelegate.addFilterException(folderSidebarItemID)
	}

	func addVisibleSidebarItemsToFilterExceptions() {
		let snapshot = mainFeedCollectionViewController.currentSidebarSnapshot
		for sidebarItemNode in snapshot.itemIdentifiers {
			if let feed = sidebarItemNode.node.representedObject as? SidebarItem, let sidebarItemID = feed.sidebarItemID {
				treeControllerDelegate.addFilterException(sidebarItemID)
			}
		}
	}

	func queueRebuildBackingStores() {
		rebuildBackingStoresQueue.add(self, #selector(rebuildBackingStoresWithDefaults))
	}

	@objc func rebuildBackingStoresWithDefaults() {
		Self.logger.debug("SceneCoordinator: rebuildBackingStoresWithDefaults")

		rebuildBackingStores()
	}

	static var rebuildCount = 0

	func rebuildBackingStores(initialLoad: Bool = false, updateExpandedNodes: (() -> Void)? = nil, completion: (() -> Void)? = nil) {
#if DEBUG
		if initialLoad {
			Self.logger.debug("SceneCoordinator: rebuildBackingStores: #\(Self.rebuildCount) initialLoad == true")
		} else {
			Self.logger.debug("SceneCoordinator: rebuildBackingStores: #\(Self.rebuildCount)")
		}
		Self.rebuildCount += 1
#endif

		addToFilterExceptionsIfNecessary(timelineFeed)
		treeController.rebuild()
		treeControllerDelegate.resetFilterExceptions()

		updateExpandedNodes?()

		lastExpandedContainers = expandedContainers

		let snapshot = createSidebarSnapshot()
		mainFeedCollectionViewController.applySnapshot(snapshot, animatingDifferences: !initialLoad) { [weak self] in
			guard let self else {
				return
			}
			// The data source reflects the new snapshot only after the apply
			// completes -- recomputing earlier would read the old layout.
			if self.currentFeedIndexPath != nil {
				self.currentFeedIndexPath = self.indexPathFor(self.timelineFeed as AnyObject)
			}
			completion?()
		}
	}

	func createSidebarSnapshot() -> NSDiffableDataSourceSnapshot<String, SidebarItemNode> {
		var snapshot = NSDiffableDataSourceSnapshot<String, SidebarItemNode>()

		for i in 0..<treeController.rootNode.numberOfChildNodes {
			let sectionNode = treeController.rootNode.childAtIndex(i)!
			let sectionID: String
			if let account = sectionNode.representedObject as? Account {
				sectionID = account.accountID
			} else if sectionNode.representedObject is SavedSearchesController {
				sectionID = SavedSearchesController.sectionID
			} else {
				sectionID = ""
			}

			snapshot.appendSections([sectionID])

			if isExpanded(sectionNode) {
				var siNodes = [SidebarItemNode]()
				appendSidebarNodes(from: sectionNode.childNodes, to: &siNodes, depth: 0)
				snapshot.appendItems(siNodes, toSection: sectionID)
			}
		}

		return snapshot
	}

	func appendSidebarNodes(from nodes: [Node], to siNodes: inout [SidebarItemNode], depth: Int) {
		guard depth <= 3 else { return }
		for node in nodes {
			if let itemNode = SidebarItemNode(node) {
				siNodes.append(itemNode)
			}
			if isExpanded(node) { appendSidebarNodes(from: node.childNodes, to: &siNodes, depth: depth + 1) }
		}
	}

	func reconfigureSidebarItem(_ sidebarItem: SidebarItem) {
		let snapshot = mainFeedCollectionViewController.currentSidebarSnapshot

		// Find all nodes that represent this sidebar item
		var nodesToReconfigure: [SidebarItemNode] = []
		for sidebarItemNode in snapshot.itemIdentifiers {
			if let nodeSidebarItem = sidebarItemNode.node.representedObject as? SidebarItem,
			   nodeSidebarItem.sidebarItemID == sidebarItem.sidebarItemID {
				nodesToReconfigure.append(sidebarItemNode)
			}
		}

		guard !nodesToReconfigure.isEmpty else {
			return
		}

		mainFeedCollectionViewController.reconfigureItems(nodesToReconfigure)
	}

	func sidebarContains(_ sidebarItem: SidebarItem) -> Bool {
		let snapshot = mainFeedCollectionViewController.currentSidebarSnapshot
		for sidebarItemNode in snapshot.itemIdentifiers {
			if let nodeSidebarItem = sidebarItemNode.node.representedObject as? SidebarItem, nodeSidebarItem.sidebarItemID == sidebarItem.sidebarItemID {
				return true
			}
		}
		return false
	}

	func clearTimelineIfNoLongerAvailable() {
		if let feed = timelineFeed, !sidebarContains(feed) {
			selectFeed(nil, deselectArticle: true)
		}
	}

	func indexPathFor(_ object: AnyObject) -> IndexPath? {
		guard let node = treeController.rootNode.descendantNodeRepresentingObject(object) else {
			return nil
		}
		return indexPathFor(node)
	}

	func setTimelineFeed(_ sidebarItem: SidebarItem?, animated: Bool, completion: (() -> Void)? = nil) {
		timelineFeed = sidebarItem

		fetchAndReplaceArticlesAsync(animated: animated) {
			self.mainTimelineViewController?.reinitializeArticles(resetScroll: true)
			completion?()
		}
	}

	func updateShowNamesAndIcons() {

		if timelineFeed is Feed {
			showFeedNames = {
				for article in articles {
					if !article.byline().isEmpty {
						return .byline
					}
				}
				return .none
			}()
		} else {
			showFeedNames = .feed
		}

		// Icons are never shown in article lists, regardless of feed name display mode.
		self.showIcons = false
	}

	func markExpanded(_ containerID: ContainerIdentifier) {
		expandedContainers.insert(containerID)
	}

	func markExpanded(_ containerIdentifiable: ContainerIdentifiable) {
		if let containerID = containerIdentifiable.containerID {
			markExpanded(containerID)
		}
	}

	func markExpanded(_ node: Node) {
		if let containerIdentifiable = node.representedObject as? ContainerIdentifiable {
			markExpanded(containerIdentifiable)
		}
	}

	func unmarkExpanded(_ containerID: ContainerIdentifier) {
		expandedContainers.remove(containerID)
	}

	func unmarkExpanded(_ containerIdentifiable: ContainerIdentifiable) {
		if let containerID = containerIdentifiable.containerID {
			unmarkExpanded(containerID)
		}
	}

	func unmarkExpanded(_ node: Node) {
		if let containerIdentifiable = node.representedObject as? ContainerIdentifiable {
			unmarkExpanded(containerIdentifiable)
		}
	}

	// MARK: Select Prev Unread

	@discardableResult
	func selectPrevUnreadArticleInTimeline() -> Bool {
		let startingRow: Int = {
			if let articleRow = currentArticleRow {
				return articleRow
			} else {
				return articles.count - 1
			}
		}()

		return selectPrevArticleInTimeline(startingRow: startingRow)
	}

	func selectPrevArticleInTimeline(startingRow: Int) -> Bool {

		guard startingRow >= 0 else {
			return false
		}

		for i in (0...startingRow).reversed() {
			let article = articles[i]
			if !article.status.read {
				selectArticle(article)
				return true
			}
		}

		return false

	}

	func selectPrevUnreadFeedFetcher() {

		let indexPath: IndexPath = {
			if currentFeedIndexPath == nil {
				return IndexPath(row: 0, section: 0)
			} else {
				return currentFeedIndexPath!
			}
		}()

		// Increment or wrap around the IndexPath
		let snapshot = mainFeedCollectionViewController.currentSidebarSnapshot
		let numberOfSections = snapshot.numberOfSections
		guard numberOfSections > 0, indexPath.section >= 0, indexPath.section < numberOfSections else {
			return
		}
		let nextIndexPath: IndexPath = {
			if indexPath.row - 1 < 0 {
				if indexPath.section - 1 < 0 {
					let lastSection = numberOfSections - 1
					let count = snapshot.numberOfItems(inSection: snapshot.sectionIdentifiers[lastSection])
					return IndexPath(row: count - 1, section: lastSection)
				} else {
					let count = snapshot.numberOfItems(inSection: snapshot.sectionIdentifiers[indexPath.section - 1])
					return IndexPath(row: count - 1, section: indexPath.section - 1)
				}
			} else {
				return IndexPath(row: indexPath.row - 1, section: indexPath.section)
			}
		}()

		if selectPrevUnreadFeedFetcher(startingWith: nextIndexPath) {
			return
		}
		let lastSection = numberOfSections - 1
		let count = snapshot.numberOfItems(inSection: snapshot.sectionIdentifiers[lastSection])
		let maxIndexPath = IndexPath(row: count - 1, section: lastSection)
		selectPrevUnreadFeedFetcher(startingWith: maxIndexPath)

	}

	@discardableResult
	func selectPrevUnreadFeedFetcher(startingWith indexPath: IndexPath) -> Bool {
		let snapshot = mainFeedCollectionViewController.currentSidebarSnapshot
		let numberOfSections = snapshot.numberOfSections
		guard numberOfSections > 0, indexPath.section >= 0 else { return false }
		let startSection = min(indexPath.section, numberOfSections - 1)
		for i in (0...startSection).reversed() {
			let count = snapshot.numberOfItems(inSection: snapshot.sectionIdentifiers[i])
			guard count > 0 else { continue }
			let startingRow = (indexPath.section == i) ? min(indexPath.row, count - 1) : (count - 1)
			guard startingRow >= 0 else { continue }
			for j in (0...startingRow).reversed() {
				let prevIndexPath = IndexPath(row: j, section: i)
				guard let node = nodeFor(prevIndexPath), let unreadCountProvider = node.representedObject as? UnreadCountProvider else {
					assertionFailure()
					return true
				}

				if isExpanded(node) {
					continue
				}

				if unreadCountProvider.unreadCount > 0 {
					selectSidebarItem(indexPath: prevIndexPath, animations: [.scroll, .navigation])
					return true
				}

			}

		}

		return false

	}

	// MARK: Select Next Unread

	@discardableResult
	func selectFirstUnreadArticleInTimeline() -> Bool {
		return selectNextArticleInTimeline(startingRow: 0, animated: true)
	}

	@discardableResult
	func selectNextUnreadArticleInTimeline() -> Bool {
		let startingRow: Int = {
			if let articleRow = currentArticleRow {
				return articleRow + 1
			} else {
				return 0
			}
		}()

		return selectNextArticleInTimeline(startingRow: startingRow, animated: false)
	}

	func selectNextArticleInTimeline(startingRow: Int, animated: Bool) -> Bool {

		guard startingRow < articles.count else {
			return false
		}

		for i in startingRow..<articles.count {
			let article = articles[i]
			if !article.status.read {
				selectArticle(article, animations: [.scroll, .navigation])
				return true
			}
		}

		return false

	}

	func selectNextUnreadFeed(completion: @escaping () -> Void) {

		let indexPath: IndexPath = {
			if currentFeedIndexPath == nil {
				return IndexPath(row: -1, section: 0)
			} else {
				return currentFeedIndexPath!
			}
		}()

		// Increment or wrap around the IndexPath
		let snapshot = mainFeedCollectionViewController.currentSidebarSnapshot
		let numberOfSections = snapshot.numberOfSections
		guard numberOfSections > 0, indexPath.section >= 0, indexPath.section < numberOfSections else {
			return
		}
		let nextIndexPath: IndexPath = {
			let count = snapshot.numberOfItems(inSection: snapshot.sectionIdentifiers[indexPath.section])
			if indexPath.row + 1 >= count {
				if indexPath.section + 1 >= numberOfSections {
					return IndexPath(row: 0, section: 0)
				} else {
					return IndexPath(row: 0, section: indexPath.section + 1)
				}
			} else {
				return IndexPath(row: indexPath.row + 1, section: indexPath.section)
			}
		}()

		selectNextUnreadFeed(startingWith: nextIndexPath) { found in
			if !found {
				self.selectNextUnreadFeed(startingWith: IndexPath(row: 0, section: 0)) { _ in
					completion()
				}
			} else {
				completion()
			}
		}

	}

	func selectNextUnreadFeed(startingWith indexPath: IndexPath, completion: @escaping (Bool) -> Void) {
		let snapshot = mainFeedCollectionViewController.currentSidebarSnapshot
		let numberOfSections = snapshot.numberOfSections
		guard numberOfSections > 0, indexPath.section >= 0, indexPath.section < numberOfSections else {
			completion(false); return
		}
		for i in indexPath.section..<numberOfSections {
			let startingRow = (indexPath.section == i) ? max(0, indexPath.row) : 0
			let count = snapshot.numberOfItems(inSection: snapshot.sectionIdentifiers[i])
			guard count > 0, startingRow < count else { continue }
			for j in startingRow..<count {
				let nextIndexPath = IndexPath(row: j, section: i)
				guard let node = nodeFor(nextIndexPath), let unreadCountProvider = node.representedObject as? UnreadCountProvider else {
					assertionFailure(); completion(false); return
				}

				if isExpanded(node) {
					continue
				}

				if unreadCountProvider.unreadCount > 0 {
					selectSidebarItem(indexPath: nextIndexPath, animations: [.scroll, .navigation], deselectArticle: false) {
						self.currentArticle = nil
						completion(true)
					}
					return
				}

			}

		}

		completion(false)

	}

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
			var updatedArticles = unsortedArticles
			for article in strongSelf.articles {
				if !unsortedArticleIDs.contains(article.articleID) {
					updatedArticles.insert(article)
				}
				if !article.feedID.isEmpty, article.account?.existingFeed(withFeedID: article.feedID) == nil {
					updatedArticles.remove(article)
				}
			}

			strongSelf.replaceArticles(with: updatedArticles, animated: animated)
			completion?()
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

	// MARK: NSUserActivity

	func handleSelectFeed(_ userInfo: [AnyHashable: Any]?) {
		Self.logger.debug("SceneCoordinator: handleSelectFeed")

		guard let userInfo = userInfo,
			let sidebarItemIDUserInfo = userInfo[UserInfoKey.sidebarItemID] as? [String: String],
			let sidebarItemID = SidebarItemIdentifier(userInfo: sidebarItemIDUserInfo) else {
				return
		}

		treeControllerDelegate.addFilterException(sidebarItemID)

		switch sidebarItemID {

		case .smartFeed:
			guard let smartFeed = SmartFeedsController.shared.find(by: sidebarItemID) ?? SavedSearchesController.shared.find(by: sidebarItemID) else { return }

			if (smartFeed as? SmartFeed)?.savedSearchID != nil {
				markExpanded(SavedSearchesController.shared)
			} else {
				markExpanded(SmartFeedsController.shared)
			}
			rebuildBackingStores(initialLoad: true, completion: {
				self.treeControllerDelegate.resetFilterExceptions()
				if let indexPath = self.indexPathFor(smartFeed) {
					self.selectSidebarItem(indexPath: indexPath) {
						self.mainFeedCollectionViewController.focus()
					}
				}
			})

		case .folder(let accountID, let path):
			guard let accountNode = self.findAccountNode(accountID: accountID),
				let account = accountNode.representedObject as? Account else {
				return
			}

			markExpanded(account)

			rebuildBackingStores(initialLoad: true, completion: {
				self.treeControllerDelegate.resetFilterExceptions()

				if let folderNode = self.findFolderNode(path: path, beginningAt: accountNode), let indexPath = self.indexPathFor(folderNode) {
					self.selectSidebarItem(indexPath: indexPath) {
						self.mainFeedCollectionViewController.focus()
					}
				}
			})

		case .feed(let accountID, let feedID):
			guard let accountNode = findAccountNode(accountID: accountID),
				let account = accountNode.representedObject as? Account,
				let feed = account.existingFeed(withFeedID: feedID) else {
				return
			}

			self.discloseFeed(feed, initialLoad: true) {
				self.mainFeedCollectionViewController.focus()
			}
		}
	}

	func handleReadArticle(_ userInfo: [AnyHashable: Any]?) {
		guard let userInfo = userInfo else {
			return
		}

		guard let articlePathUserInfo = userInfo[UserInfoKey.articlePath] as? [AnyHashable: Any],
			  let accountID = articlePathUserInfo[ArticlePathKey.accountID] as? String,
			  let accountName = articlePathUserInfo[ArticlePathKey.accountName] as? String,
			  let feedID = articlePathUserInfo[ArticlePathKey.feedID] as? String,
			  let articleID = articlePathUserInfo[ArticlePathKey.articleID] as? String,
			  let accountNode = findAccountNode(accountID: accountID, accountName: accountName),
			  let account = accountNode.representedObject as? Account else {
				  return
			  }

		exceptionArticleFetcher = SingleArticleFetcher(account: account, articleID: articleID)

		if restoreFeedSelection(userInfo, accountID: accountID, feedID: feedID, articleID: articleID) {
			return
		}

		guard let feed = account.existingFeed(withFeedID: feedID) else {
			return
		}

		discloseFeed(feed) {
			self.selectArticleInCurrentFeed(articleID)
		}
	}

	func restoreFeedSelection(_ userInfo: [AnyHashable: Any], accountID: String, feedID: String, articleID: String) -> Bool {
		guard let sidebarItemIDUserInfo = (userInfo[UserInfoKey.sidebarItemID] ?? userInfo[UserInfoKey.feedIdentifier]) as? [String: String],
			  let sidebarItemID = SidebarItemIdentifier(userInfo: sidebarItemIDUserInfo) else {
			return false
		}

		switch sidebarItemID {

		case .smartFeed, .folder:
			let found = selectSidebarItemAndArticle(sidebarItemID: sidebarItemID, articleID: articleID)
			if found {
				treeControllerDelegate.addFilterException(sidebarItemID)
			}
			return found

		case .feed:
			let found = selectSidebarItemAndArticle(sidebarItemID: sidebarItemID, articleID: articleID)
			if found {
				treeControllerDelegate.addFilterException(sidebarItemID)
				if let sidebarItemNode = nodeFor(sidebarItemID: sidebarItemID), let folder = sidebarItemNode.parent?.representedObject as? Folder, let folderSidebarItemID = folder.sidebarItemID {
					treeControllerDelegate.addFilterException(folderSidebarItemID)
				}
			}
			return found

		}
	}

	func findAccountNode(accountID: String, accountName: String? = nil) -> Node? {
		if let node = treeController.rootNode.descendantNode(where: { ($0.representedObject as? Account)?.accountID == accountID }) {
			return node
		}

		if let accountName = accountName, let node = treeController.rootNode.descendantNode(where: { ($0.representedObject as? Account)?.nameForDisplay == accountName }) {
			return node
		}

		return nil
	}

	func findFolderNode(path: [String], beginningAt startingNode: Node) -> Node? {
		if let node = startingNode.descendantNode(where: { ($0.representedObject as? Folder)?.pathNames == path }) {
			return node
		}
		return nil
	}

	func findSidebarItemNode(feedID: String, beginningAt startingNode: Node) -> Node? {
		if let node = startingNode.descendantNode(where: { ($0.representedObject as? Feed)?.feedID == feedID }) {
			return node
		}
		return nil
	}

	func selectSidebarItemAndArticle(sidebarItemID: SidebarItemIdentifier, articleID: String) -> Bool {
		guard let sidebarItemNode = nodeFor(sidebarItemID: sidebarItemID), let sidebarItemIndexPath = indexPathFor(sidebarItemNode) else {
			return false
		}

		selectSidebarItem(indexPath: sidebarItemIndexPath) {
			self.selectArticleInCurrentFeed(articleID)
		}

		return true
	}

	func openOrphanedWorksShelf() {
		currentFeedIndexPath = nil
		mainFeedCollectionViewController.updateFeedSelection(animations: [])
		activityManager.invalidateSelecting()
		rootSplitViewController.show(.supplementary)
		setTimelineFeed(SmartFeed(delegate: OrphanedWorksFeedDelegate()), animated: true)
	}

	func openAO3SeriesTimeline(for entry: ArticleSeriesEntry, article: Article) async {
		guard let account = article.account else { return }
		let smartFeed = SmartFeed(delegate: AO3SeriesFeedDelegate(seriesEntry: entry, account: account, preferredFeedID: article.feedID))
		rootSplitViewController.show(.supplementary)
		setTimelineFeed(smartFeed, animated: true)
		if let ao3ID = entry.ao3ID, !ao3ID.isEmpty {
			_ = await AO3SeriesNavigator.stubImportSeries(ao3SeriesID: ao3ID, seriesName: entry.name, feedID: article.feedID, account: account)
			guard timelineFeed?.sidebarItemID == smartFeed.sidebarItemID else { return }
			setTimelineFeed(smartFeed, animated: false)
		}
	}

	func importTheme(filename: String) {
		do {
			try ArticleThemeImporter.importTheme(controller: rootSplitViewController, url: URL(fileURLWithPath: filename))
		} catch {
			NotificationCenter.default.post(name: .didFailToImportThemeWithError, object: nil, userInfo: ["error": error])
		}
	}

	/// This will dismiss the foremost view controller if the user
	/// has launched from an external action (i.e., selecting an
	/// article via a notification).
	func dismissIfLaunchingFromExternalAction() {
		let presentedController = rootSplitViewController.presentedViewController ?? mainFeedCollectionViewController.presentedViewController
		guard let presentedController else {
			return
		}

		if InAppLinkRouter.isInAppBrowser(presentedController) {
			presentedController.dismiss(animated: true, completion: nil)
			return
		}
		if presentedController is SettingsHostingController {
			presentedController.dismiss(animated: true, completion: nil)
		}
	}

	func showHiddenWorksTimeline() {
		rootSplitViewController.show(.supplementary)
		setTimelineFeed(SmartFeed(delegate: HiddenArticlesFeedDelegate()), animated: true)
	}

	/// Presents the Add Links sheet modally from the reader without clearing the
	/// active timeline or article selection.
	func presentSmartAddFromReader(initialText: String, preferredManualShelf: Feed?, from presenter: UIViewController) {
		guard let account = AccountManager.shared.sortedActiveAccounts.first else {
			return
		}
		let hosting = SmartAddSheetView.makeHostingController(
			account: account,
			initialText: initialText,
			preferredManualShelf: preferredManualShelf
		) { [weak self] feed in
			self?.selectFeed(feed)
		}
		presenter.topmostPresentedViewController.present(hosting, animated: true)
	}

	/// Presents the Add Links sheet from an external URL handoff (such as the
	/// iOS Share Extension) without clearing the active timeline or article.
	func presentSmartAddFromExternalURL(initialText: String) {
		guard let account = AccountManager.shared.sortedActiveAccounts.first else {
			return
		}
		let preferredManualShelf: Feed? = {
			guard let feed = timelineFeed as? Feed, feed.isManualImportShelf else {
				return nil
			}
			return feed
		}()
		let hosting = SmartAddSheetView.makeHostingController(
			account: account,
			initialText: initialText,
			preferredManualShelf: preferredManualShelf
		) { [weak self] feed in
			self?.selectFeed(feed)
		}
		rootSplitViewController.topmostPresentedViewController.present(hosting, animated: true)
	}

	func navigateToTimeline() {
		if currentArticle == nil && articles.count > 0 {
			selectArticle(articles[0])
		}
		mainTimelineViewController?.focus()
	}

	func navigateToDetail() {
		articleViewController?.focus()
	}

	func selectArticleInCurrentFeed(_ articleID: String) {
		guard let article = articles.first(where: { $0.articleID == articleID }) else {
			Self.logger.debug("SceneCoordinator: selectArticleInCurrentFeed did not find articleID=\(articleID, privacy: .public) in self.articles (count=\(self.articles.count))")
			return
		}
		selectArticle(article)
	}

	/// Inline-series-navigation plan, Phase 4d (revised): switches straight
	/// to `articleID` in the article reader -- no visible detour through the
	/// timeline first.
	///
	/// This replaces an earlier `navigateToTimelineAndSelectArticle`, which
	/// called `selectArticle(nil)` (pop to timeline) before re-selecting the
	/// real target once it was fetched. That produced a visible flash back
	/// to the timeline before the new article opened, most noticeable on
	/// `.previous`, since a cache hit there tends to complete fast enough
	/// for the flash to actually register before the re-select lands.
	/// `selectArticle(_:)` itself never pops to the timeline for a non-nil
	/// article -- it goes straight to `rootSplitViewController.show(.secondary)`
	/// -- so the flash was entirely a side effect of that intermediate nil
	/// step, not something `selectArticle` requires.
	///
	/// The old flow also routed selection through `self.articles`, which is
	/// scoped to whatever feed/filter the timeline happens to be showing --
	/// a freshly-imported series-nav target might not be in it (wrong feed,
	/// or filtered out by the current read-status/sort settings), which is
	/// what the old `timelineFeed == nil` guard and 1.5s fallback existed
	/// to work around. Fetching the article directly from the account by ID
	/// sidesteps that dependency entirely: no timeline-feed race to guard
	/// against, since this never asks the timeline for anything.
	///
	/// `queueFetchAndMergeArticles()` is still kicked off so the timeline
	/// list reflects the new article whenever the person does return to it,
	/// but selection itself doesn't wait on that.
	@discardableResult
	func selectArticleDirectly(_ articleID: String, account: Account, ensureTimeline: Bool = false) async -> Bool {
		let fetchedArticles = await account.fetchArticlesAsync(.articleIDs([articleID]))
		guard let article = fetchedArticles.first(where: { $0.articleID == articleID }) else {
			Self.logger.debug("SceneCoordinator: selectArticleDirectly did not find articleID=\(articleID, privacy: .public) in account after fetch")
			return false
		}
		if ensureTimeline {
			await ensureBackingTimeline(for: article)
		}
		currentArticleViewController?.loadViewIfNeeded()
		if currentArticle == article {
			rootSplitViewController.show(.secondary)
			currentArticleViewController?.reloadCurrentArticleIfBlank(article)
		} else {
			selectArticle(article)
		}
		queueFetchAndMergeArticles()
		return true
	}

	@discardableResult
	func openArticleAndNavigateToAnnotation(articleID: String, annotationID: String?, account: Account, ensureTimeline: Bool = false) async -> Bool {
		let alreadyOpen = currentArticleViewController?.article?.articleID == articleID
		if !alreadyOpen {
			let selected = await selectArticleDirectly(articleID, account: account, ensureTimeline: ensureTimeline)
			guard selected else { return false }
		} else {
			if ensureTimeline, let current = currentArticleViewController?.article {
				await ensureBackingTimeline(for: current)
			}
			rootSplitViewController.show(.secondary)
			currentArticleViewController?.reloadCurrentArticleIfBlank()
		}
		if let annotationID, !annotationID.isEmpty {
			let annotations = await account.fetchAnnotations(forArticleID: articleID)
			if let annotation = annotations.first(where: { $0.annotationID == annotationID }) {
				currentArticleViewController?.navigateToAnnotation(
					annotation,
					account: account,
					popAfterNavigating: false,
					waitForPageLoad: !alreadyOpen
				)
			}
		}
		return true
	}

	func showStatusBar() {
		prefersStatusBarHidden = false
		UIView.animate(withDuration: 0.15) {
			self.rootSplitViewController.setNeedsStatusBarAppearanceUpdate()
		}
	}

	func hideStatusBar() {
		prefersStatusBarHidden = true
		UIView.animate(withDuration: 0.15) {
			self.rootSplitViewController.setNeedsStatusBarAppearanceUpdate()
		}
	}

	func showHomeIndicator() {
		prefersHomeIndicatorAutoHidden = false
		rootSplitViewController.setNeedsUpdateOfHomeIndicatorAutoHidden()
	}

	func hideHomeIndicator() {
		prefersHomeIndicatorAutoHidden = true
		rootSplitViewController.setNeedsUpdateOfHomeIndicatorAutoHidden()
	}

	func showSettings(scrollToArticlesSection: Bool = false) {
		let settingsController = SettingsView.makeHostingController(
			presentingParentController: rootSplitViewController,
			scrollToArticlesSection: scrollToArticlesSection
		)
		rootSplitViewController.present(settingsController, animated: true)
	}

	func showReadingStats() {
		let hostingController = UIHostingController(rootView: NavigationStack { ReadingStatsView() })
		if let sheet = hostingController.sheetPresentationController {
			sheet.detents = [.medium(), .large()]
			sheet.prefersGrabberVisible = true
		}
		rootSplitViewController.present(hostingController, animated: true)
	}

	func showAccountInspector(for account: Account) {
		let accountInspectorNavController =
			UIStoryboard.inspector.instantiateViewController(identifier: "AccountInspectorNavigationViewController") as! UINavigationController
		let accountInspectorController = accountInspectorNavController.topViewController as! AccountInspectorViewController
		accountInspectorNavController.modalPresentationStyle = .formSheet
		accountInspectorNavController.preferredContentSize = AccountInspectorViewController.preferredContentSizeForFormSheetDisplay
		accountInspectorController.isModal = true
		accountInspectorController.account = account
		rootSplitViewController.present(accountInspectorNavController, animated: true)
	}

	func showNotificationInspector(for account: Account) {
		let hostingController = UIHostingController(rootView: AccountNotificationInspectorView(account: account))
		hostingController.modalPresentationStyle = .formSheet
		rootSplitViewController.present(hostingController, animated: true)
	}

	func showFeedInspector() {
		guard let feed = timelineFeed as? Feed ?? currentArticle?.feed else {
			return
		}
		showFeedInspector(for: feed)
	}

	func showFeedInspector(for feed: Feed) {
		let hostingController = ShelfInspectorView.makeHostingController(feed: feed, coordinator: self)
		rootSplitViewController.present(hostingController, animated: true)
	}

	func showAddFeed(initialFeed: String? = nil, initialFeedName: String? = nil) {
		selectFeed(nil)

		guard let account = AccountManager.shared.sortedActiveAccounts.first else {
			return
		}
		let hosting = SmartAddSheetView.makeHostingController(account: account, initialText: initialFeed) { [weak self] feed in
			self?.selectFeed(feed)
		}

		guard let mainTimelineViewController else {
			mainFeedCollectionViewController.present(hosting, animated: true)
			return
		}
		mainTimelineViewController.hideSearch {
			self.mainFeedCollectionViewController.present(hosting, animated: true)
		}
	}

	func showAddFolder() {
		guard let account = AccountManager.shared.sortedActiveAccounts.first else {
			return
		}
		let hosting = UIHostingController(rootView: NewFolderSheetView(initialAccount: account))
		hosting.modalPresentationStyle = .formSheet
		mainFeedCollectionViewController.present(hosting, animated: true)
	}

	func showFullScreenImage(image: UIImage, imageTitle: String?, transitioningDelegate: UIViewControllerTransitioningDelegate) {
		let imageVC = UIStoryboard.main.instantiateController(ofType: ImageViewController.self)
		imageVC.image = image
		imageVC.imageTitle = imageTitle
		let navController = UINavigationController(rootViewController: imageVC)
		navController.modalPresentationStyle = .currentContext
		navController.transitioningDelegate = transitioningDelegate
		rootSplitViewController.present(navController, animated: true)
	}

	func homePageURLForFeed(_ indexPath: IndexPath) -> URL? {
		guard let node = nodeFor(indexPath),
			let feed = node.representedObject as? Feed,
			!feed.isManualImportShelf,
			let urlString = feed.homePageURL ?? Optional(feed.url),
			let url = URL(string: urlString) else {
				return nil
		}
		return url
	}

	func showBrowserForCurrentFeed() {
		if let ip = currentFeedIndexPath, let url = homePageURLForFeed(ip) {
			InAppLinkRouter.open(url, from: rootSplitViewController, mode: .respectSetting, tryUniversalLinks: true)
		}
	}

	func showBrowserForArticle(_ article: Article) {
		guard let url = article.preferredURL else {
			return
		}
		InAppLinkRouter.open(url, from: rootSplitViewController, mode: .respectSetting, tryUniversalLinks: true)
	}

	func showBrowserForCurrentArticle() {
		guard let url = currentArticle?.preferredURL else {
			return
		}
		InAppLinkRouter.open(url, from: rootSplitViewController, mode: .respectSetting, tryUniversalLinks: true)
	}

	func showInAppBrowser() {
		if currentArticle != nil {
			articleViewController?.openInAppBrowser()
		} else {
			mainFeedCollectionViewController.openInAppBrowser()
		}
	}

	func navigateToFeeds() {
		mainFeedCollectionViewController?.focus()
		selectArticle(nil)
	}
}
