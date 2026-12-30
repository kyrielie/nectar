//
//  SceneActivityController.swift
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

@MainActor enum SceneActivityController {}

extension SceneCoordinator {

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

	func openOrphanedWorksShelf(columnPolicy: ColumnPresentationPolicy = .animated) {
		currentFeedIndexPath = nil
		mainFeedCollectionViewController.updateFeedSelection(animations: [])
		selectArticle(nil, columnPolicy: .deferred)
		activityManager.invalidateSelecting()
		showColumn(.supplementary, policy: columnPolicy)
		setTimelineFeed(SmartFeed(delegate: OrphanedWorksFeedDelegate()), animated: columnPolicy == .animated)
	}

	@discardableResult
	func showAO3SeriesTimelineImmediate(for entry: ArticleSeriesEntry, article: Article, columnPolicy: ColumnPresentationPolicy = .animated) -> SmartFeed? {
		guard let account = article.account else { return nil }
		let smartFeed = SmartFeed(delegate: AO3SeriesFeedDelegate(seriesEntry: entry, account: account, preferredFeedID: article.feedID))
		selectArticle(nil, columnPolicy: .deferred)
		showColumn(.supplementary, policy: columnPolicy)
		setTimelineFeed(smartFeed, animated: columnPolicy == .animated)
		return smartFeed
	}

	func openAO3SeriesTimeline(for entry: ArticleSeriesEntry, article: Article, columnPolicy: ColumnPresentationPolicy = .animated) async {
		guard let account = article.account,
		      let smartFeed = showAO3SeriesTimelineImmediate(for: entry, article: article, columnPolicy: columnPolicy) else {
			return
		}
		await refreshAO3SeriesTimelineIfNeeded(for: entry, article: article, account: account, smartFeed: smartFeed)
	}

	func refreshAO3SeriesTimelineIfNeeded(for entry: ArticleSeriesEntry, article: Article, account: Account, smartFeed: SmartFeed) async {
		if let ao3ID = entry.ao3ID, !ao3ID.isEmpty {
			_ = await AO3SeriesNavigator.stubImportSeries(ao3SeriesID: ao3ID, seriesName: entry.name, feedID: article.feedID, account: account)
			guard timelineFeed?.sidebarItemID == smartFeed.sidebarItemID else { return }
			setTimelineFeed(smartFeed, animated: false)
		}
	}

	func importTheme(url: URL) {
		ArticleThemeImporter.importTheme(controller: rootSplitViewController, url: url)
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

	func showHiddenWorksTimeline(columnPolicy: ColumnPresentationPolicy = .animated) {
		selectArticle(nil, columnPolicy: .deferred)
		showColumn(.supplementary, policy: columnPolicy)
		setTimelineFeed(SmartFeed(delegate: HiddenArticlesFeedDelegate()), animated: columnPolicy == .animated)
	}

	/// Presents the Add Links sheet modally from the reader without clearing the
	/// active timeline or article selection. Owned by rootSplitViewController so
	/// "Open Shelf" can swap columns underneath cleanly before dismissing.
	func presentSmartAddFromReader(initialText: String, preferredManualShelf: Feed?, from presenter: UIViewController) {
		guard let account = AccountManager.shared.sortedActiveAccounts.first else {
			return
		}
		weak var weakHosting: SmartAddHostingController?
		let hosting = SmartAddSheetView.makeHostingController(
			account: account,
			initialText: initialText,
			preferredManualShelf: preferredManualShelf
		) { [weak self] feed in
			self?.openFeedFromModal(feed, dismissing: weakHosting)
		}
		weakHosting = hosting
		modalPresenterController().present(hosting, animated: true)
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
		weak var weakHosting: SmartAddHostingController?
		let hosting = SmartAddSheetView.makeHostingController(
			account: account,
			initialText: initialText,
			preferredManualShelf: preferredManualShelf
		) { [weak self] feed in
			self?.openFeedFromModal(feed, dismissing: weakHosting)
		}
		weakHosting = hosting
		modalPresenterController().present(hosting, animated: true)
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
	func selectArticleDirectly(
		_ articleID: String,
		account: Account,
		ensureTimeline: Bool = false,
		columnPolicy: ColumnPresentationPolicy = .animated,
		preloadedArticle: Article? = nil
	) async -> Bool {
		let article: Article
		if let preloadedArticle, preloadedArticle.articleID == articleID {
			article = preloadedArticle
		} else {
			let fetchedArticles = await account.fetchArticlesAsync(.articleIDs([articleID]))
			guard let fetched = fetchedArticles.first(where: { $0.articleID == articleID }) else {
				Self.logger.debug("SceneCoordinator: selectArticleDirectly did not find articleID=\(articleID, privacy: .public) in account after fetch")
				return false
			}
			article = fetched
		}
		if ensureTimeline {
			isArticleViewControllerPending = true
			await ensureBackingTimeline(for: article, columnPolicy: .deferred)
		}
		if currentArticle == article {
			showColumn(.secondary, policy: columnPolicy)
			currentArticleViewController?.reloadCurrentArticleIfBlank(article)
		} else {
			selectArticle(article, columnPolicy: columnPolicy)
			if currentArticleViewController?.isViewLoaded == true {
				currentArticleViewController?.reloadCurrentArticleIfBlank(article)
			}
		}
		if currentArticleViewController?.viewIfLoaded?.window != nil {
			isArticleViewControllerPending = false
		}
		queueFetchAndMergeArticles()
		return true
	}

	@discardableResult
	func openArticleAndNavigateToAnnotation(
		articleID: String,
		annotationID: String?,
		account: Account,
		ensureTimeline: Bool = false,
		columnPolicy: ColumnPresentationPolicy = .animated
	) async -> Bool {
		let alreadyOpen = currentArticle?.articleID == articleID
			&& currentArticleViewController?.article?.articleID == articleID
		if !alreadyOpen {
			let selected = await selectArticleDirectly(
				articleID,
				account: account,
				ensureTimeline: ensureTimeline,
				columnPolicy: columnPolicy
			)
			guard selected else { return false }
		} else {
			if ensureTimeline, let current = currentArticleViewController?.article {
				isArticleViewControllerPending = true
				await ensureBackingTimeline(for: current, columnPolicy: .deferred)
			}
			showColumn(.secondary, policy: columnPolicy)
			currentArticleViewController?.reloadCurrentArticleIfBlank()
			if currentArticleViewController?.viewIfLoaded?.window != nil {
				isArticleViewControllerPending = false
			}
		}
		if let annotationID, !annotationID.isEmpty {
			let annotations = await account.annotations.fetchAnnotations(forArticleID: articleID)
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

	func showSettings(scrollToArticlesSection: Bool = false, initialDestination: SettingsDestination? = nil) {
		let settingsController = SettingsView.makeHostingController(
			presentingParentController: rootSplitViewController,
			scrollToArticlesSection: scrollToArticlesSection,
			initialDestination: initialDestination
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
		guard let account = AccountManager.shared.sortedActiveAccounts.first else {
			return
		}
		weak var weakHosting: SmartAddHostingController?
		let hosting = SmartAddSheetView.makeHostingController(account: account, initialText: initialFeed) { [weak self] feed in
			self?.openFeedFromModal(feed, dismissing: weakHosting)
		}
		weakHosting = hosting

		let presentSheet: () -> Void = { [weak self] in
			self?.modalPresenterController().present(hosting, animated: true)
		}

		if isSearching, let mainTimelineViewController {
			mainTimelineViewController.hideSearch {
				presentSheet()
			}
		} else {
			presentSheet()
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
