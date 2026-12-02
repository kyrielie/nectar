//
//  NavigationModelController.swift
//  NetNewsWire-iOS
//
//  Created by Maurice Parker on 4/21/19.
//  Copyright © 2019 Ranchero Software. All rights reserved.
//

import UIKit
import os
import UserNotifications
import Account
import Articles
import ArticlesDatabase
import RSCore
import RSTree
import SafariServices
import SwiftUI
import Images

enum SearchScope: Int {
	case timeline = 0
	case global = 1
}

enum ShowFeedName {
	case none
	case byline
	case feed
}

struct SidebarItemNode: Hashable, Sendable {
	let node: Node
	let sidebarItemID: SidebarItemIdentifier
	let folderID: Int? // Identifies this folder (nil if not a folder)
	let parentFolderID: Int?

	@MainActor init(_ node: Node) {
		self.node = node
		self.sidebarItemID = (node.representedObject as! SidebarItem).sidebarItemID!
		self.folderID = (node.representedObject as? Folder)?.folderID
		self.parentFolderID = (node.parent?.representedObject as? Folder)?.folderID
	}

	nonisolated func hash(into hasher: inout Hasher) {
		hasher.combine(sidebarItemID)
		hasher.combine(folderID)
		hasher.combine(parentFolderID)
	}

	nonisolated static func == (lhs: SidebarItemNode, rhs: SidebarItemNode) -> Bool {
		lhs.sidebarItemID == rhs.sidebarItemID && lhs.folderID == rhs.folderID && lhs.parentFolderID == rhs.parentFolderID
	}
}

@MainActor final class SceneCoordinator: NSObject, UndoableCommandRunner {
	var undoableCommands = [UndoableCommand]()
	var undoManager: UndoManager? {
		return rootSplitViewController.undoManager
	}

	lazy var webViewProvider = WebViewProvider(coordinator: self)

	private var activityManager = ActivityManager()

	private var rootSplitViewController: RootSplitViewController!

	private var mainFeedCollectionViewController: MainFeedCollectionViewController!
	private var mainTimelineViewController: MainTimelineModernViewController?
	private var articleViewController: ArticleViewController?

	/// Read-only access to the currently pushed ArticleViewController, for
	/// callers outside the article column that need to hand off to its own
	/// navigation methods (e.g. SettingsViewController's unscoped
	/// annotations list, which has no ArticleViewController of its own to
	/// call navigateToAnnotation(_:account:) on directly).
	var currentArticleViewController: ArticleViewController? { articleViewController }

	// The article column's own navigationController only ever contains the
	// article itself; in collapsed mode, mainTimelineViewController's
	// navigationController is the one that actually owns the shared pushed
	// stack (Feed -> Timeline -> Article) and its pop gesture, so back-swipe
	// gating has to be applied there too, not just on articleViewController's.
	private let timelinePoppableDelegate = PoppableGestureRecognizerDelegate()

	private let fetchAndMergeArticlesQueue = CoalescingQueue(name: "Fetch and Merge Articles", interval: 0.5)
	private let rebuildBackingStoresQueue = CoalescingQueue(name: "Rebuild The Backing Stores", interval: 0.5)
	private var fetchSerialNumber = 0
	private let fetchRequestQueue = FetchRequestQueue()
	private nonisolated(unsafe) var userDefaultsObserver: NSObjectProtocol?
	private var subtitleRefreshWorkItem: DispatchWorkItem?
	private lazy var relativeDateTimeFormatter: RelativeDateTimeFormatter = {
		let f = RelativeDateTimeFormatter(); f.dateTimeStyle = .named; return f
	}()

	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier!, category: "SceneCoordinator")

	// Which Containers are expanded
	private var expandedContainers = Set<ContainerIdentifier>()

	// Which Containers used to be expanded. Reset by rebuilding the sidebar.
	private var lastExpandedContainers = Set<ContainerIdentifier>()

	private let hidingReadArticlesState = HidingReadArticlesState()

	private(set) var preSearchTimelineFeed: SidebarItem?
	private var lastSearchString = ""
	private var lastSearchScope: SearchScope?
	private var isSearching: Bool = false
	private var savedSearchArticles: ArticleArray?
	private var savedSearchArticleIDs: Set<String>?
	private var isRestoringState = false

	var isTimelineViewControllerPending = false
	var isArticleViewControllerPending = false

	/// Temporary, in-memory session lock on both article paging and
	/// back-swipe, toggled from ArticleViewController's optional lock
	/// bar-button item (its placement governed by the unified
	/// ToolbarFunction model). Not
	/// persisted to AppDefaults/UserDefaults on purpose -- this is meant
	/// as a momentary "don't let a stray swipe move me off this article"
	/// guard for the current session, not a standing preference, so it
	/// always starts unlocked on a fresh launch and unlocking here just
	/// falls back to whatever articleBackSwipeEnabled/
	/// articlePagingSwipeEnabled already say. See
	/// applyArticleBackSwipeGating() below and the two
	/// scrollViewInsidePageControl?.isScrollEnabled sites in
	/// ArticleViewController.
	var isArticleGesturesLocked = false

	/// `Bool` to track whether a refresh is scheduled.
	private var isNavigationBarSubtitleRefreshScheduled: Bool = false

	private(set) var sortDirection = AppDefaults.shared.timelineSortDirection {
		didSet {
			if sortDirection != oldValue {
				sortParametersDidChange()
			}
		}
	}

	private(set) var groupByFeed = AppDefaults.shared.timelineGroupByFeed {
		didSet {
			if groupByFeed != oldValue {
				sortParametersDidChange()
			}
		}
	}

	private(set) var sortField = AppDefaults.shared.timelineSortField {
		didSet {
			if sortField != oldValue {
				sortParametersDidChange()
			}
		}
	}

	var prefersStatusBarHidden = false
	var prefersHomeIndicatorAutoHidden = false

	private let treeControllerDelegate = SidebarTreeControllerDelegate()
	private let treeController: TreeController

	var stateRestorationActivity: NSUserActivity {
		activityManager.stateRestorationActivity
	}

	var isNavigationDisabled = false

	var isRootSplitCollapsed: Bool {
		return rootSplitViewController.isCollapsed
	}

	var isReadFeedsFiltered: Bool {
		return treeControllerDelegate.isReadFiltered
	}

	var isReadArticlesFiltered: Bool {
		guard let sidebarItemID = timelineFeed?.sidebarItemID else {
			return false
		}
		return hidingReadArticlesState.isHidingReadArticles(for: sidebarItemID)
	}

	var timelineDefaultReadFilterType: ReadFilterType {
		return timelineFeed?.defaultReadFilterType ?? .none
	}

	var rootNode: Node {
		return treeController.rootNode
	}

	// At some point we should refactor the current Feed IndexPath out and only use the timeline feed
	private(set) var currentFeedIndexPath: IndexPath?

	var timelineIconImage: IconImage? {
		guard let timelineFeed = timelineFeed else {
			return nil
		}
		return IconImageCache.shared.imageForFeed(timelineFeed)
	}

	private var exceptionArticleFetcher: ArticleFetcher?
	private(set) var timelineFeed: SidebarItem? {
		didSet {
			mainTimelineViewController?.updateNavigationBarTitle(timelineFeed?.nameForDisplay ?? "")
			updateNavigationBarSubtitles(nil)
		}
	}

	var timelineMiddleIndexPath: IndexPath?

	private(set) var showFeedNames = ShowFeedName.none
	private(set) var showIcons = false

	var prevFeedIndexPath: IndexPath? {
		guard let indexPath = currentFeedIndexPath else {
			return nil
		}

		let snapshot = mainFeedCollectionViewController.currentSidebarSnapshot

		let prevIndexPath: IndexPath? = {
			if indexPath.row - 1 < 0 {
				for i in (0..<indexPath.section).reversed() {
					let numberOfItems = snapshot.numberOfItems(inSection: snapshot.sectionIdentifiers[i])
					if numberOfItems > 0 {
						return IndexPath(row: numberOfItems - 1, section: i)
					}
				}
				return nil
			} else {
				return IndexPath(row: indexPath.row - 1, section: indexPath.section)
			}
		}()

		return prevIndexPath
	}

	var nextFeedIndexPath: IndexPath? {
		guard let indexPath = currentFeedIndexPath else {
			return nil
		}

		let snapshot = mainFeedCollectionViewController.currentSidebarSnapshot
		let numberOfSections = snapshot.numberOfSections

		let nextIndexPath: IndexPath? = {
			let numberOfItems = snapshot.numberOfItems(inSection: snapshot.sectionIdentifiers[indexPath.section])
			if indexPath.row + 1 >= numberOfItems {
				for i in indexPath.section + 1..<numberOfSections {
					let count = snapshot.numberOfItems(inSection: snapshot.sectionIdentifiers[i])
					if count > 0 {
						return IndexPath(row: 0, section: i)
					}
				}
				return nil
			} else {
				return IndexPath(row: indexPath.row + 1, section: indexPath.section)
			}
		}()

		return nextIndexPath
	}

	var isPrevArticleAvailable: Bool {
		guard let articleRow = currentArticleRow else {
			return false
		}
		return articleRow > 0
	}

	var isNextArticleAvailable: Bool {
		guard let articleRow = currentArticleRow else {
			return false
		}
		return articleRow + 1 < articles.count
	}

	var prevArticle: Article? {
		guard isPrevArticleAvailable, let articleRow = currentArticleRow else {
			return nil
		}
		return articles[articleRow - 1]
	}

	var nextArticle: Article? {
		guard isNextArticleAvailable, let articleRow = currentArticleRow else {
			return nil
		}
		return articles[articleRow + 1]
	}

	var firstUnreadArticleIndexPath: IndexPath? {
		for (row, article) in articles.enumerated() {
			if !article.status.read {
				return IndexPath(row: row, section: 0)
			}
		}
		return nil
	}

	var currentArticle: Article? {
		didSet {
			if let article = currentArticle {
				AppDefaults.shared.selectedArticle = ArticleSpecifier(article: article)

				// Opening a book from the Last Opened feed itself must not
				// reorder that feed -- e.g. opening row 4 becoming row 1 the
				// next time you glance at it is disorienting, and defeats the
				// point of a stable "what did I last read" list. Every other
				// entry point (a real feed, Unread, Starred, Loved, Read,
				// search, etc.) still records normally.
				if timelineFeed?.forcesLastOpenedSort != true, let account = article.account {
					Task {
						await account.recordBookOpened(articleID: article.articleID)
					}
				}
			} else {
				AppDefaults.shared.selectedArticle = nil
			}
		}
	}

	private(set) var articles = ArticleArray() {
		didSet {
			timelineMiddleIndexPath = nil
			articleDictionaryNeedsUpdate = true
		}
	}

	private var articleDictionaryNeedsUpdate = true
	private var _idToArticleDictionary = [String: Article]()
	private var idToArticleDictionary: [String: Article] {
		if articleDictionaryNeedsUpdate {
			rebuildArticleDictionaries()
		}
		return _idToArticleDictionary
	}

	private var currentArticleRow: Int? {
		guard let article = currentArticle else {
			return nil
		}
		return articles.firstIndex(of: article)
	}

	var isTimelineUnreadAvailable: Bool {
		return timelineUnreadCount > 0
	}

	var isNextUnreadAvailable: Bool {
		// Return false when the only unread article is the selected article.
		// With nothing selected — e.g. the collapsed timeline — this falls through to "is there any unread at all".
		// <https://github.com/Ranchero-Software/NetNewsWire/issues/5008>
		if AccountManager.shared.unreadCount == 1, let article = currentArticle, !article.status.read {
			return false
		}
		return AccountManager.shared.unreadCount > 0
	}

	var timelineUnreadCount: Int = 0 {
		didSet {
			updateNavigationBarSubtitles(nil)
		}
	}

	init(rootSplitViewController: RootSplitViewController) {
		self.rootSplitViewController = rootSplitViewController
		self.rootSplitViewController.minimumPrimaryColumnWidth = 300
		self.rootSplitViewController.maximumPrimaryColumnWidth = 500
		self.rootSplitViewController.minimumSupplementaryColumnWidth = 300
		self.rootSplitViewController.preferredSupplementaryColumnWidth = 320
		self.rootSplitViewController.maximumSupplementaryColumnWidth = 360
		self.rootSplitViewController.preferredSplitBehavior = .tile

		self.treeController = TreeController(delegate: treeControllerDelegate)

		super.init()

		self.mainFeedCollectionViewController = rootSplitViewController.viewController(for: .primary) as? MainFeedCollectionViewController
		self.mainFeedCollectionViewController.coordinator = self
		self.mainFeedCollectionViewController?.navigationController?.delegate = self
		updateNavigationBarSubtitles(nil)

		self.mainTimelineViewController = rootSplitViewController.viewController(for: .supplementary) as? MainTimelineModernViewController
		self.mainTimelineViewController?.coordinator = self
		self.mainTimelineViewController?.navigationController?.delegate = self

		self.articleViewController = rootSplitViewController.viewController(for: .secondary) as? ArticleViewController
		self.articleViewController?.coordinator = self
		self.articleViewController?.navigationController?.delegate = self

		for sectionNode in treeController.rootNode.childNodes {
			markExpanded(sectionNode)
		}

		NotificationCenter.default.addObserver(self, selector: #selector(unreadCountDidInitialize(_:)), name: .UnreadCountDidInitialize, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(unreadCountDidChange(_:)), name: .UnreadCountDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(statusesDidChange(_:)), name: .StatusesDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(containerChildrenDidChange(_:)), name: .ChildrenDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(displayNameDidChange(_:)), name: .DisplayNameDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(accountStateDidChange(_:)), name: .AccountStateDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(userDidAddAccount(_:)), name: .UserDidAddAccount, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(userDidDeleteAccount(_:)), name: .UserDidDeleteAccount, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(userDidAddFeed(_:)), name: .UserDidAddFeed, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(accountDidDownloadArticles(_:)), name: .AccountDidDownloadArticles, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(willEnterForeground(_:)), name: UIApplication.willEnterForegroundNotification, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(importDownloadedTheme(_:)), name: .didEndDownloadingTheme, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(themeDownloadDidFail(_:)), name: .didFailToImportThemeWithError, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(updateNavigationBarSubtitles(_:)), name: .progressInfoDidChange, object: CombinedRefreshProgress.shared)
		NotificationCenter.default.addObserver(self, selector: #selector(updateNavigationBarSubtitles(_:)), name: .AccountLibraryReachabilityDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(savedSearchesDidChange(_:)), name: .SavedSearchesDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(tagIgnoreRulesDidChange(_:)), name: .TagIgnoreRulesDidChange, object: nil)

		userDefaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
			Task { @MainActor in
				self?.userDefaultsDidChange()
			}
		}
	}

	deinit { if let userDefaultsObserver { NotificationCenter.default.removeObserver(userDefaultsObserver) } }

	func restoreWindowState() {
		if Platform.isUITestingWithSeedDemoData {
			// Screenshot runs must start at the sidebar. The previous run ends
			// inside the article reader, and UserDefaults-backed restoration
			// would reopen it, leaving no sidebar for the UI test to find.
			restoreWindowState(StateRestorationInfo(hideReadFeeds: false,
													expandedContainers: AppDefaults.shared.expandedContainers,
													selectedSidebarItem: nil,
													smartFeedsHidingReadArticles: [],
													feedsHidingReadArticles: [:],
													foldersShowingReadArticles: [:],
													selectedArticle: nil))
			return
		}
		restoreWindowState(StateRestorationInfo())
	}

	private func restoreWindowState(_ stateInfo: StateRestorationInfo) {
		Self.logger.debug("SceneCoordinator: restoreWindowState")

		isRestoringState = true

		if AppDefaults.shared.isFirstRun {
			// Expand top-level items on first run.
			for sectionNode in treeController.rootNode.childNodes {
				markExpanded(sectionNode)
			}
			saveExpandedContainers()
		} else {
			expandedContainers = stateInfo.expandedContainers
		}

		hidingReadArticlesState.copy(from: stateInfo)

		// Ensure the view is loaded so dataSource is initialized before rebuilding
		_ = mainFeedCollectionViewController.view

		rebuildBackingStores(initialLoad: true)

		// You can't assign the Feeds Read Filter until we've built the backing stores at least once or there is nothing
		// for state restoration to work with while we are waiting for the unread counts to initialize.
		treeControllerDelegate.isReadFiltered = stateInfo.hideReadFeeds

		restoreSelectedSidebarItemAndArticle(stateInfo)
	}

	private func restoreSelectedSidebarItemAndArticle(_ stateInfo: StateRestorationInfo) {
		guard let selectedSidebarItem = stateInfo.selectedSidebarItem else {
			isRestoringState = false
			return
		}

		guard let sidebarItemNode = nodeFor(sidebarItemID: selectedSidebarItem),
			  let indexPath = indexPathFor(sidebarItemNode),
			  let sidebarItem = sidebarItemNode.representedObject as? SidebarItem else {
			isRestoringState = false
			return
		}

		// Resolve the article synchronously, if any, up front. AccountManager.fetchArticle is a
		// synchronous, main-thread DB read (see AccountManager.fetchArticle) and does not need the
		// timeline's `articles` array -- which isn't populated yet at this point in restoration --
		// to be built first. Resolving this now, instead of inside fetchAndReplaceArticlesAsync's
		// completion below, is what lets both the timeline and the article (if any) get pushed in
		// the same run-loop turn, before the first frame is ever drawn, rather than leaving the
		// timeline visible and tappable for the duration of that async fetch.
		let article = stateInfo.selectedArticle.flatMap { articleSpecifier in
			AccountManager.shared.fetchArticle(accountID: articleSpecifier.accountID,
											   articleID: articleSpecifier.articleID)
		}

		currentFeedIndexPath = indexPath
		mainFeedCollectionViewController.updateFeedSelection(animations: [])
		activityManager.selecting(sidebarItem: sidebarItem)
		timelineFeed = sidebarItem

		if let article {
			// The previous fix here (removing a redundant show(.supplementary) call
			// immediately before this one) turned out to be necessary but not
			// sufficient. The real problem: restoreWindowState runs from
			// SceneDelegate.scene(_:willConnectTo:options:), which fires before the
			// window is ever key/visible -- i.e. before UIKit's very first commit/
			// layout pass. Calling rootSplitViewController.show(.secondary)
			// (inside selectArticle, below) this early means it runs *before* the
			// split view has ever resolved its own adaptive column layout even
			// once. When the window later actually becomes key and UIKit performs
			// that real first layout, the split view's own internal
			// _prepareTransitionToLayout: machinery collides with the
			// already-in-flight state our early call left behind -- same
			// "attempt to nest wrapped navigation controllers" crash as before,
			// just from a single call landing too early rather than from two
			// calls landing back-to-back.
			//
			// Fix: defer to the next run-loop turn, so this runs after scene
			// connection finishes and the window/split view have had their first
			// layout pass, instead of nested inside it.
			//
			// Disable animation since this runs only during state restoration on launch.
			// Scroll position restoration comes from the article's own saved position (see
			// selectArticle), not from stateInfo.articleWindowScrollY -- that field is a single
			// value shared across every article and is no longer used as a restore source.
			DispatchQueue.main.async { [weak self] in
				UIView.performWithoutAnimation {
					self?.selectArticle(article)
				}
			}
		} else {
			// Same fix as the selectArticle(article) call above, and for the same
			// reason: this runs synchronously from
			// SceneDelegate.scene(_:willConnectTo:options:), before the window is
			// key/visible and before the split view's first layout pass. Calling
			// show(.supplementary) here means it runs before the split view has
			// ever resolved its own adaptive column layout -- when the window
			// later actually becomes key and UIKit performs that real first
			// layout, the split view's own internal _prepareTransitionToLayout:
			// machinery collides with the already-in-flight state this early call
			// left behind, causing the same "attempt to nest wrapped navigation
			// controllers" crash as the article-restoration case.
			DispatchQueue.main.async { [weak self] in
				self?.rootSplitViewController.show(.supplementary)
			}
		}

		// The timeline's row data is still fetched asynchronously here, same as before -- but it
		// now happens underneath the already-pushed supplementary/secondary columns instead of
		// gating them, so there's nothing left for the user to see or tap while it's in flight.
		// MainTimelineModernViewController.restoreSelectionIfNecessary (invoked via
		// reinitializeArticles below) picks up currentArticle, set above via selectArticle, once
		// the data source is populated, so row highlighting still ends up correct.
		fetchAndReplaceArticlesAsync(animated: false) {
			self.mainTimelineViewController?.reinitializeArticles(resetScroll: true)
			if self.isReadFeedsFiltered {
				self.rebuildBackingStores()
			}
			AppDefaults.shared.selectedSidebarItem = sidebarItem.sidebarItemID
			self.isRestoringState = false
		}
	}

	func handle(_ activity: NSUserActivity) {
		selectSidebarItem(indexPath: nil) {
			guard let activityType = ActivityType(rawValue: activity.activityType) else {
				return
			}
			switch activityType {
			case .restoration:
				break
			case .selectFeed:
				self.handleSelectFeed(activity.userInfo)
			case .nextUnread:
				self.selectFirstUnreadInAllUnread()
			case .readArticle:
				self.handleReadArticle(activity.userInfo)
			case .addFeedIntent:
				self.showAddFeed()
			}
		}
	}

	func handle(_ response: UNNotificationResponse) {
		let userInfo = response.notification.request.content.userInfo
		handleReadArticle(userInfo)
	}

	func resetFocus() {
		installNavigationDelegates()

		if currentArticle != nil {
			mainTimelineViewController?.focus()
		} else {
			mainFeedCollectionViewController?.focus()
		}
	}

	/// `init()` assigns `self` as each column's `navigationController.delegate` and
	/// installs `timelinePoppableDelegate` on the timeline's pop gestures, but at
	/// that point `navigationController` is still nil for every column -- the view
	/// hierarchy isn't established until RootSplitViewController's own view loads.
	/// Both installs are therefore silent no-ops at init time. This method re-does
	/// them once the columns are guaranteed to have a live navigationController;
	/// it's idempotent, so calling it repeatedly from resetFocus() (itself called
	/// from RootSplitViewController.viewDidAppear) is safe and cheap.
	private func installNavigationDelegates() {
		if mainFeedCollectionViewController?.navigationController?.delegate !== self {
			mainFeedCollectionViewController?.navigationController?.delegate = self
		}
		if mainTimelineViewController?.navigationController?.delegate !== self {
			mainTimelineViewController?.navigationController?.delegate = self
		}
		if articleViewController?.navigationController?.delegate !== self {
			articleViewController?.navigationController?.delegate = self
		}

		guard let timelineNavigationController = mainTimelineViewController?.navigationController else {
			return
		}
		if timelinePoppableDelegate.navigationController !== timelineNavigationController {
			timelinePoppableDelegate.navigationController = timelineNavigationController
			timelinePoppableDelegate.canGoBack = { [weak self] in
				self?.currentArticle != nil
			}
			timelineNavigationController.interactivePopGestureRecognizer?.delegate = timelinePoppableDelegate
			if #available(iOS 26, *) {
				timelineNavigationController.interactiveContentPopGestureRecognizer?.delegate = timelinePoppableDelegate
			}
		}
		applyArticleBackSwipeGating()
	}

	/// Applies `AppDefaults.shared.articleBackSwipeEnabled` to every pop gesture
	/// recognizer currently in play for the article view -- both the timeline's
	/// and the article column's navigationController (which may or may not be
	/// the same instance, depending on split-view collapse state), and both the
	/// edge (`interactivePopGestureRecognizer`) and content-area
	/// (`interactiveContentPopGestureRecognizer`, iOS 26+) recognizers on each.
	/// isEnabled is the single source of truth for this setting -- Apple's own
	/// documentation says delegate-only vetoing isn't supported for
	/// interactiveContentPopGestureRecognizer, so PoppableGestureRecognizerDelegate
	/// no longer tries to gate on the setting itself; it only answers "is there
	/// something to go back to" (falling back to its default
	/// viewControllers.count > 1 check).
	///
	/// mainTimelineViewController?.navigationController and
	/// articleViewController?.navigationController are each column's own
	/// inner navigation-controller wrapper, which UISplitViewController
	/// creates around bare column content and which only ever contains that
	/// column's single view controller. The navigation controller that
	/// actually performs the push/pop when the split view is collapsed --
	/// and whose interactivePopGestureRecognizer is the one the person
	/// actually swipes -- is each of those wrappers' .parent. Gate that one.
	///
	/// This needs to be called any time the setting could have taken effect
	/// without a view appearing/reappearing: when the Settings switch changes
	/// (via userDefaultsDidChange()), whenever WebViewController shows/hides
	/// the toolbars, since setNavigationBarHidden/setToolbarHidden reset
	/// isEnabled back to true as a side effect, and whenever
	/// isArticleGesturesLocked flips (from ArticleViewController's lock
	/// bar-button action), since that's ANDed into `allowed` below.
	func applyArticleBackSwipeGating() {
		let allowed = AppDefaults.shared.articleBackSwipeEnabled && !isArticleGesturesLocked
		let navigationControllers = Set([mainTimelineViewController?.navigationController?.parent as? UINavigationController,
										  articleViewController?.navigationController?.parent as? UINavigationController].compactMap { $0 })
		for navigationController in navigationControllers {
			navigationController.interactivePopGestureRecognizer?.isEnabled = allowed
			if #available(iOS 26, *) {
				navigationController.interactiveContentPopGestureRecognizer?.isEnabled = allowed
			}
		}
	}

	func selectFirstUnreadInAllUnread() {
		markExpanded(SmartFeedsController.shared)
		self.ensureFeedIsAvailableToSelect(SmartFeedsController.shared.unreadFeed) {
			self.selectFeed(SmartFeedsController.shared.unreadFeed) {
				self.selectFirstUnreadArticleInTimeline()
			}
		}
	}

	func showSearch() {
		selectSidebarItem(indexPath: nil) {
			self.rootSplitViewController.show(.supplementary)
			DispatchQueue.main.asyncAfter(deadline: .now()) {
				self.mainTimelineViewController!.showSearchAll()
			}
		}
	}

	// MARK: Notifications

	@objc func unreadCountDidInitialize(_ notification: Notification) {
		Self.logger.debug("SceneCoordinator: unreadCountDidInitialize")

		guard notification.object is AccountManager else {
			return
		}

		if isReadFeedsFiltered {
			rebuildBackingStores()
		}
	}

	@objc func unreadCountDidChange(_ note: Notification) {
		// We will handle the filtering of unread feeds in unreadCountDidInitialize after they have all be calculated
		guard AccountManager.shared.areUnreadCountsInitialized else {
			return
		}
		queueRebuildBackingStores()
	}

	@objc func tagIgnoreRulesDidChange(_ note: Notification) {
		queueRebuildBackingStores()
		refreshTimeline(resetScroll: false)
	}

	@objc func statusesDidChange(_ note: Notification) {
		updateUnreadCount()

		// Read-status changes can make articles disappear from (or reappear in) the
		// current timeline -- e.g. marking read while viewing All Unread, or while
		// Hide Read Articles is on for this feed. Neither case is caught by cell
		// reloads alone, since a cell reload can't remove/insert rows; only a
		// refetch reapplies the read filter. Other status changes (starred, loved)
		// never change filtered membership, so they're deliberately excluded.
		guard let statusKey = note.userInfo?[Account.UserInfoKey.statusKey] as? ArticleStatus.Key,
			  statusKey == .read,
			  timelineDefaultReadFilterType == .alwaysRead || isReadArticlesFiltered else {
			return
		}
		refreshTimeline(resetScroll: false)
	}

	@objc func containerChildrenDidChange(_ note: Notification) {
		Self.logger.debug("SceneCoordinator: containerChildrenDidChange")
		if timelineFetcherContainsAnyPseudoFeed() || timelineFetcherContainsAnyFolder() {
			fetchAndMergeArticlesAsync(animated: true) {
				self.mainTimelineViewController?.reinitializeArticles(resetScroll: false)
				self.queueRebuildBackingStores()
			}
		} else {
			queueRebuildBackingStores()
		}
	}

	@objc func displayNameDidChange(_ note: Notification) {
		Self.logger.debug("SceneCoordinator: displayNameDidChange")

		if let sidebarItem = note.object as? SidebarItem {
			reconfigureSidebarItem(sidebarItem)
		}
		queueRebuildBackingStores()
	}

	@objc func accountStateDidChange(_ note: Notification) {
		Self.logger.debug("SceneCoordinator: accountStateDidChange")

		if timelineFetcherContainsAnyPseudoFeed() {
			fetchAndMergeArticlesAsync(animated: true) {
				self.mainTimelineViewController?.reinitializeArticles(resetScroll: false)
				self.rebuildBackingStores()
			}
		} else {
			self.rebuildBackingStores()
		}
	}

	@objc func userDidAddAccount(_ note: Notification) {
		Self.logger.debug("SceneCoordinator: userDidAddAccount")

		let expandNewAccount = {
			if let account = note.userInfo?[Account.UserInfoKey.account] as? Account,
				let node = self.treeController.rootNode.childNodeRepresentingObject(account) {
				self.markExpanded(node)
			}
		}

		if timelineFetcherContainsAnyPseudoFeed() {
			fetchAndMergeArticlesAsync(animated: true) {
				self.mainTimelineViewController?.reinitializeArticles(resetScroll: false)
				self.rebuildBackingStores(updateExpandedNodes: expandNewAccount)
			}
		} else {
			self.rebuildBackingStores(updateExpandedNodes: expandNewAccount)
		}
	}

	@objc func userDidDeleteAccount(_ note: Notification) {
		Self.logger.debug("SceneCoordinator: userDidDeleteAccount")

		undoManager?.removeAllActions() // Undo stack may contain actions for the deleted account.

		let cleanupAccount = {
			if let account = note.userInfo?[Account.UserInfoKey.account] as? Account,
				let node = self.treeController.rootNode.childNodeRepresentingObject(account) {
				self.unmarkExpanded(node)
			}
		}

		if timelineFetcherContainsAnyPseudoFeed() {
			fetchAndMergeArticlesAsync(animated: true) {
				self.mainTimelineViewController?.reinitializeArticles(resetScroll: false)
				self.rebuildBackingStores(updateExpandedNodes: cleanupAccount)
			}
		} else {
			self.rebuildBackingStores(updateExpandedNodes: cleanupAccount)
		}
	}

	@objc func userDidAddFeed(_ notification: Notification) {
		guard let feed = notification.userInfo?[UserInfoKey.feed] as? Feed else {
			return
		}
		discloseFeed(feed, animations: [.scroll, .navigation])
	}

	func userDefaultsDidChange() {
		applyArticleBackSwipeGating()
		sortDirection = AppDefaults.shared.timelineSortDirection
		groupByFeed = AppDefaults.shared.timelineGroupByFeed
		sortField = AppDefaults.shared.timelineSortField
	}

	@objc func accountDidDownloadArticles(_ note: Notification) {
		guard let feeds = note.userInfo?[Account.UserInfoKey.feeds] as? Set<Feed> else {
			return
		}

		let shouldFetchAndMergeArticles = timelineFetcherContainsAnyFeed(feeds) || timelineFetcherContainsAnyPseudoFeed()
		if shouldFetchAndMergeArticles {
			queueFetchAndMergeArticles()
		}
	}

	@objc func willEnterForeground(_ note: Notification) {
		// Don't interfere with any fetch requests that we may have initiated before the app was returned to the foreground.
		// For example if you select Next Unread from the Home Screen Quick actions, you can start a request before we are
		// in the foreground.
		if !fetchRequestQueue.isAnyCurrentRequest {
			queueFetchAndMergeArticles()
		}
		AccountManager.shared.repairStatusesIfNeeded()
	}

	@objc func importDownloadedTheme(_ note: Notification) {
		guard let userInfo = note.userInfo,
			let url = userInfo["url"] as? URL else {
			return
		}

		DispatchQueue.main.async {
			self.importTheme(filename: url.path)
		}
	}

	@objc func themeDownloadDidFail(_ note: Notification) {
		guard let userInfo = note.userInfo,
			  let error = userInfo["error"] as? Error else {
				  return
			  }
		DispatchQueue.main.async {
			self.rootSplitViewController.presentError(error, dismiss: nil)
		}
	}

	/// Updates navigation bar subtitles in response to feed selection, unread count changes,
	/// `progressInfoDidChange` notifications, and a timed refresh every
	/// 60s.
	///
	/// Subtitles are handled differently on iPhone and iPad.
	///
	/// `MainFeedViewController`
	/// - When refreshing: Feeds will display "Updating..." on both iPhone and iPad.
	/// - When refreshed: Feeds will display "Updated <#relative_time#>" on both iPhone and iPad.
	///
	/// `MainTimelineViewController`
	/// - Where the unread count for the timeline is > 0, this is displayed on both iPhone and iPad.
	/// - If the timeline count is 0, the iPhone follows the same logic as `MainFeedViewController`
	/// - Specific to iPad, if the unread count is 0, the iPad will not display a subtitle. The refresh text
	/// will generally be visible in the sidebar and there's no need to display it twice.
	///
	/// - Parameter note: Optional `Notification`
	@objc func updateNavigationBarSubtitles(_ note: Notification?) {
		if let unreachableAccount = AccountManager.shared.accounts.first(where: { $0.endpointURL != nil && !$0.isLibraryReachable }) {
			let localizedFormat = NSLocalizedString("Can't reach %@ right now", comment: "Can't reach library right now")
			let message = NSString.localizedStringWithFormat(localizedFormat as NSString, unreachableAccount.nameForDisplay) as String
			if #available(iOS 26, *) {
				self.mainFeedCollectionViewController?.navigationItem.subtitle = message
			}
			self.mainTimelineViewController?.updateNavigationBarSubtitle(UIDevice.current.userInterfaceIdiom == .phone ? message : "")
			scheduleNavigationBarSubtitleUpdate()
			return
		}

		let progressInfo = CombinedRefreshProgress.shared.progressInfo

		if progressInfo.isComplete {
			if let accountLastArticleFetchEndTime = AccountManager.shared.lastRefreshCompletedDate {
				if Date.now > accountLastArticleFetchEndTime.addingTimeInterval(60) {
					let refreshed = relativeDateTimeFormatter.localizedString(for: accountLastArticleFetchEndTime, relativeTo: Date())
					let localizedRefreshText = NSLocalizedString("Updated %@", comment: "Updated")
					let refreshText = NSString.localizedStringWithFormat(localizedRefreshText as NSString, refreshed) as String

					// Update Feeds with Updated text
					if #available(iOS 26, *) {
						self.mainFeedCollectionViewController?.navigationItem.subtitle = refreshText
					}

					// If unread count > 0, add unread string to timeline
					if timelineFeed != nil, timelineUnreadCount > 0 {
						let localizedUnreadCount = NSLocalizedString("%i Unread", comment: "14 Unread")
						let unreadCount = NSString.localizedStringWithFormat(localizedUnreadCount as NSString, timelineUnreadCount) as String
						self.mainTimelineViewController?.updateNavigationBarSubtitle(unreadCount)
					} else {
						// When unread count == 0, iPhone timeline displays Updated Just Now; iPad is blank
						if UIDevice.current.userInterfaceIdiom == .phone {
							self.mainTimelineViewController?.updateNavigationBarSubtitle(refreshText)
						} else {
							self.mainTimelineViewController?.updateNavigationBarSubtitle("")
						}
					}
				} else {
					// Use 'Updated Just Now' while <60s have passed since refresh.
					if #available(iOS 26, *) {
						self.mainFeedCollectionViewController?.navigationItem.subtitle = NSLocalizedString("Updated Just Now", comment: "Updated Just Now")
					}

					// If unread count > 0, add unread string to timeline
					if timelineFeed != nil, timelineUnreadCount > 0 {
						let localizedUnreadCount = NSLocalizedString("%i Unread", comment: "14 Unread")
						let refreshTextWithUnreadCount = NSString.localizedStringWithFormat(localizedUnreadCount as NSString, timelineUnreadCount) as String
						self.mainTimelineViewController?.updateNavigationBarSubtitle(refreshTextWithUnreadCount)
					} else {
						// When unread count == 0, iPhone timeline displays Updated Just Now; iPad is blank
						if UIDevice.current.userInterfaceIdiom == .phone {
							self.mainTimelineViewController?.updateNavigationBarSubtitle(NSLocalizedString("Updated Just Now", comment: "Updated Just Now"))
						} else {
							self.mainTimelineViewController?.updateNavigationBarSubtitle("")
						}
					}
				}
			} else {
				if #available(iOS 26, *) {
					self.mainFeedCollectionViewController?.navigationItem.subtitle = ""
				}
				// If unread count > 0, add unread string to timeline
				if timelineFeed != nil, timelineUnreadCount > 0 {
					let localizedUnreadCount = NSLocalizedString("%i Unread", comment: "14 Unread")
					let refreshTextWithUnreadCount = NSString.localizedStringWithFormat(localizedUnreadCount as NSString, timelineUnreadCount) as String
					self.mainTimelineViewController?.updateNavigationBarSubtitle(refreshTextWithUnreadCount)
				} else {
					// When unread count == 0, iPhone timeline displays Updated Just Now; iPad is blank
					if UIDevice.current.userInterfaceIdiom == .phone {
						self.mainTimelineViewController?.updateNavigationBarSubtitle(NSLocalizedString("Updated Just Now", comment: "Updated Just Now"))
					} else {
						self.mainTimelineViewController?.updateNavigationBarSubtitle("")
					}
				}
			}
		} else {
			// Updating in progress, apply to both iPhone and iPad Feeds.
			if #available(iOS 26, *) {
				self.mainFeedCollectionViewController?.navigationItem.subtitle = NSLocalizedString("Updating…", comment: "Updating…")
			}
		}

		scheduleNavigationBarSubtitleUpdate()
	}

	func scheduleNavigationBarSubtitleUpdate() {
		guard UIApplication.shared.applicationState != .background, !isNavigationBarSubtitleRefreshScheduled else { return }
		isNavigationBarSubtitleRefreshScheduled = true
		let workItem = DispatchWorkItem { [weak self] in
			self?.isNavigationBarSubtitleRefreshScheduled = false
			self?.subtitleRefreshWorkItem = nil
			self?.updateNavigationBarSubtitles(nil)
		}
		subtitleRefreshWorkItem = workItem
		DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: workItem)
	}

	// MARK: API

	func didEnterBackground() {
		subtitleRefreshWorkItem?.cancel()
		subtitleRefreshWorkItem = nil
		isNavigationBarSubtitleRefreshScheduled = false
		hidingReadArticlesState.save()
		saveExpandedContainers()
	}

	func suspend() {
		fetchAndMergeArticlesQueue.performCallsImmediately()
		rebuildBackingStoresQueue.performCallsImmediately()
		fetchRequestQueue.cancelAllRequests()
	}

	func saveExpandedContainers() {
		AppDefaults.shared.expandedContainers = expandedContainers
	}

	func cleanUp(conditional: Bool) {
		Self.logger.debug("SceneCoordinator: cleanUp: conditional \(conditional ? "true" : "false")")
		if isReadFeedsFiltered {
			rebuildBackingStores()
		}
		if isReadArticlesFiltered && (AppDefaults.shared.refreshClearsReadArticles || !conditional) {
			refreshTimeline(resetScroll: false)
		}
	}

	func toggleReadFeedsFilter() {
		Self.logger.debug("SceneCoordinator: toggleReadFeedsFilter")

		let newValue = !isReadFeedsFiltered
		treeControllerDelegate.isReadFiltered = newValue
		AppDefaults.shared.hideReadFeeds = newValue
		rebuildBackingStores()
		mainFeedCollectionViewController?.updateUI()
	}

	func shouldShowFilterButton() -> Bool {
		guard let sidebarItemID = timelineFeed?.sidebarItemID else {
			return false
		}
		return hidingReadArticlesState.canToggleHidingReadArticles(for: sidebarItemID)
	}

	func toggleReadArticlesFilter() {
		guard let sidebarItemID = timelineFeed?.sidebarItemID else {
			return
		}
		hidingReadArticlesState.toggleHidingReadArticles(for: sidebarItemID)
		refreshTimeline(resetScroll: false)
	}

	func nodeFor(sidebarItemID: SidebarItemIdentifier) -> Node? {
		return treeController.rootNode.descendantNode(where: { node in
			if let sidebarItem = node.representedObject as? SidebarItem {
				return sidebarItem.sidebarItemID == sidebarItemID
			} else {
				return false
			}
		})
	}

	func nodeFor(_ indexPath: IndexPath) -> Node? {
		guard let sidebarItemNode = mainFeedCollectionViewController.sidebarItemNode(for: indexPath) else {
			return nil
		}
		return sidebarItemNode.node
	}

	func indexPathFor(_ node: Node) -> IndexPath? {
		let sidebarItemNode = SidebarItemNode(node)
		return mainFeedCollectionViewController.indexPath(for: sidebarItemNode)
	}

	func articleFor(_ articleID: String) -> Article? {
		// Check if it's the currently displayed article
		if let currentArticle, currentArticle.articleID == articleID {
			return currentArticle
		}
		return idToArticleDictionary[articleID]
	}

	func unreadCountFor(_ node: Node) -> Int {
		// The coordinator supplies the unread count for the currently selected feed
		if node.representedObject === timelineFeed as AnyObject {
			return timelineUnreadCount
		}
		if let unreadCountProvider = node.representedObject as? UnreadCountProvider {
			return unreadCountProvider.unreadCount
		}
		assertionFailure("This method should only be called for nodes that have an UnreadCountProvider as the represented object.")
		return 0
	}

	func refreshTimeline(resetScroll: Bool) {
		if let article = self.currentArticle, let account = article.account {
			exceptionArticleFetcher = SingleArticleFetcher(account: account, articleID: article.articleID)
		}
		fetchAndReplaceArticlesAsync(animated: true, emptyFirst: false) {
			self.mainTimelineViewController?.reinitializeArticles(resetScroll: resetScroll)
		}
	}

	func isExpanded(_ containerID: ContainerIdentifier) -> Bool {
		return expandedContainers.contains(containerID)
	}

	func isExpanded(_ containerIdentifiable: ContainerIdentifiable) -> Bool {
		if let containerID = containerIdentifiable.containerID {
			return isExpanded(containerID)
		}
		return false
	}

	func isExpanded(_ node: Node) -> Bool {
		if let containerIdentifiable = node.representedObject as? ContainerIdentifiable {
			return isExpanded(containerIdentifiable)
		}
		return false
	}

	func expand(_ containerID: ContainerIdentifier) {
		Self.logger.debug("SceneCoordinator: expand")

		markExpanded(containerID)
		rebuildBackingStores()
		saveExpandedContainers()
	}

	/// This is a special function that expects the caller to change the disclosure arrow state outside this function.
	/// Failure to do so will get the Sidebar into an invalid state.
	func expand(_ node: Node) {
		guard let containerID = (node.representedObject as? ContainerIdentifiable)?.containerID else {
			return
		}
		lastExpandedContainers.insert(containerID)
		expand(containerID)
	}

	func expandAllSectionsAndFolders() {
		Self.logger.debug("SceneCoordinator: expandAllSectionsAndFolders")

		for sectionNode in treeController.rootNode.childNodes {
			markExpanded(sectionNode)
			setFoldersExpanded(in: sectionNode.childNodes, expanded: true)
		}
		rebuildBackingStores()
		saveExpandedContainers()
	}

	func collapse(_ containerID: ContainerIdentifier) {
		Self.logger.debug("SceneCoordinator: collapse")
		unmarkExpanded(containerID)
		rebuildBackingStores()
		clearTimelineIfNoLongerAvailable()
		saveExpandedContainers()
	}

	/// This is a special function that expects the caller to change the disclosure arrow state outside this function.
	/// Failure to do so will get the Sidebar into an invalid state.
	func collapse(_ node: Node) {
		guard let containerID = (node.representedObject as? ContainerIdentifiable)?.containerID else {
			return
		}
		lastExpandedContainers.remove(containerID)
		collapse(containerID)
	}

	func collapseAllFolders() {
		Self.logger.debug("SceneCoordinator: collapseAllFolders")
		for sectionNode in treeController.rootNode.childNodes {
			setFoldersExpanded(in: sectionNode.childNodes, expanded: false)
		}
		rebuildBackingStores()
		clearTimelineIfNoLongerAvailable()
		saveExpandedContainers()
	}

	private func setFoldersExpanded(in nodes: [Node], expanded: Bool, depth: Int = 0) {
		guard depth < 3 else { return }
		for node in nodes where node.representedObject is Folder {
			if expanded {
				markExpanded(node)
			} else {
				unmarkExpanded(node)
			}
			setFoldersExpanded(in: node.childNodes, expanded: expanded, depth: depth + 1)
		}
	}

	func mainFeedIndexPathForCurrentTimeline() -> IndexPath? {
		guard let node = treeController.rootNode.descendantNodeRepresentingObject(timelineFeed as AnyObject) else {
			return nil
		}
		return indexPathFor(node)
	}

	func selectFeed(_ sidebarItem: SidebarItem?, animations: Animations = [], deselectArticle: Bool = true, completion: (() -> Void)? = nil) {
		let indexPath: IndexPath? = {
			if let sidebarItem, let indexPath = indexPathFor(sidebarItem as AnyObject) {
				return indexPath
			} else {
				return nil
			}
		}()
		selectSidebarItem(indexPath: indexPath, animations: animations, deselectArticle: deselectArticle, completion: completion)
		updateNavigationBarSubtitles(nil)
	}

	func selectSidebarItem(indexPath: IndexPath?, animations: Animations = [], deselectArticle: Bool = true, completion: (() -> Void)? = nil) {
		Self.logger.debug("SceneCoordinator: selectSidebarItem")

		// Compare by feed identity, not indexPath — indexPath can change when feeds are added/removed
		var tappedFeed: AnyObject?
		if let indexPath {
			tappedFeed = nodeFor(indexPath)?.representedObject as AnyObject?
		}
		guard tappedFeed !== timelineFeed as AnyObject? else {
			completion?()
			return
		}

		currentFeedIndexPath = indexPath
		mainFeedCollectionViewController.updateFeedSelection(animations: animations)

		if deselectArticle {
			selectArticle(nil)
		}

		if let ip = indexPath, let node = nodeFor(ip), let sidebarItem = node.representedObject as? SidebarItem {

			self.activityManager.selecting(sidebarItem: sidebarItem)
			self.rootSplitViewController.show(.supplementary)
			setTimelineFeed(sidebarItem, animated: false) {
				if self.isReadFeedsFiltered {
					self.rebuildBackingStores()
				}
				AppDefaults.shared.selectedSidebarItem = sidebarItem.sidebarItemID
				completion?()
			}

		} else {

			setTimelineFeed(nil, animated: false) {
				if self.isReadFeedsFiltered {
					self.rebuildBackingStores()
				}
				self.activityManager.invalidateSelecting()
				self.rootSplitViewController.show(.primary)
				AppDefaults.shared.selectedSidebarItem = nil
				completion?()
			}

		}
		updateNavigationBarSubtitles(nil)
	}

	func selectPrevFeed() {
		if let indexPath = prevFeedIndexPath {
			selectSidebarItem(indexPath: indexPath, animations: [.navigation, .scroll])
		}
	}

	func selectNextFeed() {
		if let indexPath = nextFeedIndexPath {
			selectSidebarItem(indexPath: indexPath, animations: [.navigation, .scroll])
		}
	}

	func selectTodayFeed(completion: (() -> Void)? = nil) {
		markExpanded(SmartFeedsController.shared)
		self.ensureFeedIsAvailableToSelect(SmartFeedsController.shared.todayFeed) {
			self.selectFeed(SmartFeedsController.shared.todayFeed, animations: [.navigation, .scroll], completion: completion)
		}
	}

	func selectAllUnreadFeed(completion: (() -> Void)? = nil) {
		markExpanded(SmartFeedsController.shared)
		self.ensureFeedIsAvailableToSelect(SmartFeedsController.shared.unreadFeed) {
			self.selectFeed(SmartFeedsController.shared.unreadFeed, animations: [.navigation, .scroll], completion: completion)
		}
	}

	func selectStarredFeed(completion: (() -> Void)? = nil) {
		markExpanded(SmartFeedsController.shared)
		self.ensureFeedIsAvailableToSelect(SmartFeedsController.shared.starredFeed) {
			self.selectFeed(SmartFeedsController.shared.starredFeed, animations: [.navigation, .scroll], completion: completion)
		}
	}

	func selectArticle(_ article: Article?, animations: Animations = []) {
		guard article != currentArticle else {
			return
		}

		// If a full-screen modal (e.g. TableOfContentsViewController, presented
		// from ArticleViewController) is still up or mid-dismissal when a new
		// article gets selected -- e.g. via the long-press context menu's
		// prev/next actions, which stay available even while the TOC/Find
		// toolbar replaces the prev/next buttons, see §3/§4 -- performing a
		// rootSplitViewController.show(...) column transition at the same time
		// re-parents articleViewController's navigationItem while its old
		// navigation controller is still tearing down, producing
		// "Layout requested for visible navigation bar ... top item belongs to
		// a different navigation bar ... attempt to nest wrapped navigation
		// controllers." Dismiss first, synchronously, so the two transitions
		// never overlap.
		if let presentedViewController = articleViewController?.presentedViewController {
			presentedViewController.dismiss(animated: false)
		}

		currentArticle = article
		activityManager.reading(feed: timelineFeed, article: article)

		if article == nil {
			articleViewController?.article = nil
			rootSplitViewController.show(.supplementary)
			mainTimelineViewController?.updateArticleSelection(animations: animations)
			return
		}

		rootSplitViewController.show(.secondary)
		mainTimelineViewController?.didPushArticleViewController = true

		// Read status is no longer set here on selection -- WebViewController marks it
		// read once scroll position crosses the completion threshold. See
		// markCurrentArticleAsReadFromScrollCompletion().

		mainTimelineViewController?.updateArticleSelection(animations: animations)
		// Scroll position restoration is handled entirely by ArticleViewController.article's
		// didSet -> WebViewController.setArticle, which fetches this article's own saved
		// position from the database. Do not pass a scroll position in here -- an earlier
		// version threaded AppDefaults.shared.articleWindowScrollY (a single value shared by
		// every article) through to ArticleViewController.restoreScrollPosition, which forced
		// whichever article was scrolled last, anywhere in the app, onto whatever article was
		// being restored here.
		articleViewController?.article = article
	}

	func beginSearching() {
		isSearching = true
		preSearchTimelineFeed = timelineFeed
		savedSearchArticles = articles
		savedSearchArticleIDs = Set(articles.map { $0.articleID })
		setTimelineFeed(nil, animated: true)
		selectArticle(nil)
	}

	func endSearching() {
		if let oldTimelineFeed = preSearchTimelineFeed {
			emptyTheTimeline()
			timelineFeed = oldTimelineFeed
			mainTimelineViewController?.reinitializeArticles(resetScroll: true)
			replaceArticles(with: savedSearchArticles!, animated: true)
		} else {
			setTimelineFeed(nil, animated: true)
		}

		lastSearchString = ""
		lastSearchScope = nil
		preSearchTimelineFeed = nil
		savedSearchArticleIDs = nil
		savedSearchArticles = nil
		isSearching = false
		selectArticle(nil)
		mainTimelineViewController?.focus()
	}

	@objc func savedSearchesDidChange(_ note: Notification) {
		queueRebuildBackingStores()
	}

	func presentLibrarySearch(initialState: LibrarySearchState = LibrarySearchState(), editingSavedSearch: SavedSearch? = nil) {
		guard let presenter = rootSplitViewController?.presentedViewController ?? rootSplitViewController else { return }
		let view = LibrarySearchSheetView(
			initialState: initialState,
			editingSavedSearch: editingSavedSearch,
			onSearch: { [weak self, weak presenter] state in
				presenter?.dismiss(animated: true)
				guard let self else { return }
				self.currentFeedIndexPath = nil
				self.mainFeedCollectionViewController.updateFeedSelection(animations: [])
				self.activityManager.invalidateSelecting()
				self.rootSplitViewController.show(.supplementary)
				self.setTimelineFeed(SmartFeed(delegate: LibrarySearchFeedDelegate(state: state)), animated: true)
			},
			onSave: { [weak self, weak presenter] savedSearch in
				SavedSearchStore.shared.save(savedSearch)
				self?.markExpanded(SavedSearchesController.shared)
				presenter?.dismiss(animated: true)
				guard let self else { return }
				self.rebuildBackingStores()
				let savedItemID = SidebarItemIdentifier.smartFeed("\(LibrarySearchFeedDelegate.savedSearchPrefix)\(savedSearch.id.uuidString)")
				if let node = self.nodeFor(sidebarItemID: savedItemID),
				   let indexPath = self.indexPathFor(node) {
					self.selectSidebarItem(indexPath: indexPath)
				} else {
					self.rootSplitViewController.show(.supplementary)
					self.setTimelineFeed(SmartFeed(delegate: LibrarySearchFeedDelegate(savedSearch: savedSearch)), animated: true)
				}
			},
			onCancel: { [weak presenter] in
				presenter?.dismiss(animated: true)
			}
		)
		let hostingController = UIHostingController(rootView: view)
		hostingController.sheetPresentationController?.prefersGrabberVisible = true
		presenter.present(hostingController, animated: true)
	}

	func searchArticles(_ searchString: String, _ searchScope: SearchScope) {

		guard isSearching else {
			return
		}

		if searchString.count < 3 {
			setTimelineFeed(nil, animated: true)
			return
		}

		if searchString != lastSearchString || searchScope != lastSearchScope {

			switch searchScope {
			case .global:
				setTimelineFeed(SmartFeed(delegate: SearchFeedDelegate(searchString: searchString)), animated: true)
			case .timeline:
				setTimelineFeed(SmartFeed(delegate: SearchFeedDelegate(searchString: searchString, articleIDs: savedSearchArticleIDs!)), animated: true)
			}

			lastSearchString = searchString
			lastSearchScope = searchScope
		}

	}

	func findPrevArticle(_ article: Article) -> Article? {
		guard let index = articles.firstIndex(of: article), index > 0 else {
			return nil
		}
		return articles[index - 1]
	}

	func findNextArticle(_ article: Article) -> Article? {
		guard let index = articles.firstIndex(of: article), index + 1 != articles.count else {
			return nil
		}
		return articles[index + 1]
	}

	func selectPrevArticle() {
		if let article = prevArticle {
			selectArticle(article, animations: [.navigation, .scroll])
		}
	}

	func selectNextArticle() {
		if let article = nextArticle {
			selectArticle(article, animations: [.navigation, .scroll])
		}
	}

	func selectPrevUnread() {

		// This should never happen, but I don't want to risk throwing us
		// into an infinite loop searching for an unread that isn't there.
		if AccountManager.shared.unreadCount < 1 {
			return
		}

		isNavigationDisabled = true
		defer {
			isNavigationDisabled = false
		}

		if selectPrevUnreadArticleInTimeline() {
			return
		}

		selectPrevUnreadFeedFetcher()
		selectPrevUnreadArticleInTimeline()
	}

	func selectNextUnread() {

		// This should never happen, but I don't want to risk throwing us
		// into an infinite loop searching for an unread that isn't there.
		if AccountManager.shared.unreadCount < 1 {
			return
		}

		isNavigationDisabled = true
		defer {
			isNavigationDisabled = false
		}

		if selectNextUnreadArticleInTimeline() {
			return
		}

		if self.isSearching {
			self.mainTimelineViewController?.hideSearch()
		}

		selectNextUnreadFeed {
			// The supplementary push from selectSidebarItem may still be animating when
			// this completion fires — the async data fetch can outrun the push animation
			// in compact mode. Wait for the in-flight transition before pushing the
			// article view controller, or UIKit aborts with NSInternalInconsistencyException
			// from -[UINavigationController pushViewController:transition:forceImmediate:].
			if let coordinator = self.mainTimelineViewController?.navigationController?.transitionCoordinator {
				coordinator.animate(alongsideTransition: nil) { _ in
					self.selectNextUnreadArticleInTimeline()
				}
			} else {
				self.selectNextUnreadArticleInTimeline()
			}
		}
	}

	func scrollOrGoToNextUnread() {
		if articleViewController?.canScrollDown() ?? false {
			articleViewController?.scrollPageDown()
		} else {
			selectNextUnread()
		}
	}

	func scrollUp() {
		if articleViewController?.canScrollUp() ?? false {
			articleViewController?.scrollPageUp()
		}
	}

	func markAllAsRead(_ articles: [Article], completion: (() -> Void)? = nil) {
		markArticlesWithUndo(articles, statusKey: .read, flag: true, completion: completion)
	}

	func markAllAsReadInTimeline(completion: (() -> Void)? = nil) {
		// Previously also set preferredDisplayMode = .twoBesideSecondary and called
		// show(.primary) here, which forced navigation back to the feed list on every
		// mark-all-as-read -- nothing about marking articles read should change which
		// split-view column is visible. markAllAsRead(_:completion:) already drives
		// status changes through the normal .StatusesDidChange notification the
		// timeline diffing observes, so no manual navigation call is needed for the UI
		// to update.
		markAllAsRead(articles, completion: completion)
	}

	func markAllAsUnread(_ articles: [Article], completion: (() -> Void)? = nil) {
		markArticlesWithUndo(articles, statusKey: .read, flag: false, completion: completion)
	}

	func markAllAsLoved(_ articles: [Article], completion: (() -> Void)? = nil) {
		markArticlesWithUndo(articles, statusKey: .loved, flag: true) {
			completion?()
			// Task 6 (kudos-on-like), list-view trigger: loving from a
			// list-view action (swipe/context menu) rather than by
			// opening the article -- see the doc comment on
			// AO3KudosManager.attemptImmediateKudosIfNeeded for why this
			// needs its own dedicated fetch rather than piggybacking.
			// Fire-and-forget; a no-op for anything not eligible.
			AO3KudosManager.attemptImmediateKudosIfNeeded(for: articles)
		}
	}

	func markAllAsUnloved(_ articles: [Article], completion: (() -> Void)? = nil) {
		markArticlesWithUndo(articles, statusKey: .loved, flag: false, completion: completion)
	}

	func markAllAsReadLater(_ articles: [Article], completion: (() -> Void)? = nil) {
		markArticlesWithUndo(articles, statusKey: .starred, flag: true, completion: completion)
	}

	func markAllAsNotReadLater(_ articles: [Article], completion: (() -> Void)? = nil) {
		markArticlesWithUndo(articles, statusKey: .starred, flag: false, completion: completion)
	}

	func canMarkAboveAsRead(for article: Article) -> Bool {
		let articlesAboveArray = articles.articlesAbove(article: article)
		return articlesAboveArray.canMarkAllAsRead()
	}

	func markAboveAsRead() {
		guard let currentArticle = currentArticle else {
			return
		}

		markAboveAsRead(currentArticle)
	}

	func markAboveAsRead(_ article: Article) {
		let articlesAboveArray = articles.articlesAbove(article: article)
		markAllAsRead(articlesAboveArray)
	}

	func canMarkBelowAsRead(for article: Article) -> Bool {
		let articleBelowArray = articles.articlesBelow(article: article)
		return articleBelowArray.canMarkAllAsRead()
	}

	func markBelowAsRead() {
		guard let currentArticle = currentArticle else {
			return
		}

		markBelowAsRead(currentArticle)
	}

	func markBelowAsRead(_ article: Article) {
		let articleBelowArray = articles.articlesBelow(article: article)
		markAllAsRead(articleBelowArray)
	}

	func markAsReadForCurrentArticle() {
		if let article = currentArticle {
			markArticlesWithUndo([article], statusKey: .read, flag: true)
		}
	}

	/// Called by WebViewController once the article's scroll position crosses the
	/// completion threshold (99%). Replaces the old mark-on-open behavior from
	/// selectArticle(_:animations:) -- read status now reflects actually having
	/// scrolled through the article, not just having opened it.
	/// Deliberately not the WithUndo variant: this fires silently as a side effect of
	/// scrolling, not as an explicit user action, so it shouldn't create an undo step.
	func markCurrentArticleAsReadFromScrollCompletion() {
		guard let article = currentArticle, !article.status.read else {
			return
		}
		markArticles(Set([article]), statusKey: .read, flag: true)
	}

	func markAsUnreadForCurrentArticle() {
		if let article = currentArticle {
			markArticlesWithUndo([article], statusKey: .read, flag: false)
		}
	}

	func toggleReadForCurrentArticle() {
		if let article = currentArticle {
			toggleRead(article)
		}
	}

	func toggleRead(_ article: Article) {
		guard !article.status.read || article.isAvailableToMarkUnread else {
			return
		}
		markArticlesWithUndo([article], statusKey: .read, flag: !article.status.read)
	}

	func toggleStarredForCurrentArticle() {
		if let article = currentArticle {
			toggleStar(article)
		}
	}

	func toggleStar(_ article: Article) {
		markArticlesWithUndo([article], statusKey: .starred, flag: !article.status.starred)
	}

	func toggleLovedForCurrentArticle() {
		if let article = currentArticle {
			toggleLoved(article)
		}
	}

	func toggleLoved(_ article: Article) {
		markArticlesWithUndo([article], statusKey: .loved, flag: !article.status.loved)
	}

	func timelineFeedIsEqualTo(_ feed: Feed) -> Bool {
		guard let timelineFeed = timelineFeed as? Feed else {
			return false
		}

		return timelineFeed == feed
	}

	func discloseFeed(_ feed: Feed, initialLoad: Bool = false, animations: Animations = [], completion: (() -> Void)? = nil) {
		Self.logger.debug("SceneCoordinator: discloseFeed")

		if isSearching {
			mainTimelineViewController?.hideSearch()
		}

		guard let account = feed.account else {
			completion?()
			return
		}

		let parentFolder = account.sortedFolders?.first(where: { $0.objectIsChild(feed) })

		markExpanded(account)
		if let parentFolder = parentFolder {
			markExpanded(parentFolder)
		}

		if let feedSidebarItemID = feed.sidebarItemID {
			self.treeControllerDelegate.addFilterException(feedSidebarItemID)
		}
		if let parentFolderSidebarItemID = parentFolder?.sidebarItemID {
			self.treeControllerDelegate.addFilterException(parentFolderSidebarItemID)
		}

		rebuildBackingStores(initialLoad: initialLoad, completion: {
			self.treeControllerDelegate.resetFilterExceptions()
			self.selectFeed(nil) {
				if self.rootSplitViewController.traitCollection.horizontalSizeClass == .compact {
					DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
						self.selectFeed(feed, animations: animations, completion: completion)
					}
				} else {
					self.selectFeed(feed, animations: animations, completion: completion)
				}
			}
		})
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
		let feedInspectorNavController =
			UIStoryboard.inspector.instantiateViewController(identifier: "FeedInspectorNavigationViewController") as! UINavigationController
		let feedInspectorController = feedInspectorNavController.topViewController as! FeedInspectorViewController
		feedInspectorNavController.modalPresentationStyle = .formSheet
		feedInspectorNavController.preferredContentSize = FeedInspectorViewController.preferredContentSizeForFormSheetDisplay
		feedInspectorController.feed = feed
		rootSplitViewController.present(feedInspectorNavController, animated: true)
	}

	func showAddFeed(initialFeed: String? = nil, initialFeedName: String? = nil) {

		// Since Add Feed can be opened from anywhere with a keyboard shortcut, we have to deselect any currently selected feeds
		selectFeed(nil)

		let addNavViewController = UIStoryboard.add.instantiateViewController(withIdentifier: "AddFeedViewControllerNav") as! UINavigationController

		let addViewController = addNavViewController.topViewController as! AddFeedViewController
		addViewController.initialFeed = initialFeed
		addViewController.initialFeedName = initialFeedName

		addNavViewController.modalPresentationStyle = .formSheet
		addNavViewController.preferredContentSize = AddFeedViewController.preferredContentSizeForFormSheetDisplay

		guard let mainTimelineViewController else {
			mainFeedCollectionViewController.present(addNavViewController, animated: true)
			return
		}
		mainTimelineViewController.hideSearch {
			self.mainFeedCollectionViewController.present(addNavViewController, animated: true)
		}
	}

	func showAddFolder() {
		let addNavViewController = UIStoryboard.add.instantiateViewController(withIdentifier: "AddFolderViewControllerNav") as! UINavigationController
		addNavViewController.modalPresentationStyle = .formSheet
		addNavViewController.preferredContentSize = AddFolderViewController.preferredContentSizeForFormSheetDisplay
		mainFeedCollectionViewController.present(addNavViewController, animated: true)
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
			let homePageURL = feed.homePageURL,
			let url = URL(string: homePageURL) else {
				return nil
		}
		return url
	}

	func showBrowserForCurrentFeed() {
		if let ip = currentFeedIndexPath, let url = homePageURLForFeed(ip) {
			UIApplication.shared.open(url, options: [:])
		}
	}

	func showBrowserForArticle(_ article: Article) {
		guard let url = article.preferredURL else {
			return
		}
		UIApplication.shared.open(url, options: [:])
	}

	func showBrowserForCurrentArticle() {
		guard let url = currentArticle?.preferredURL else {
			return
		}
		UIApplication.shared.open(url, options: [:])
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
	func selectArticleDirectly(_ articleID: String, account: Account) async {
		let fetchedArticles = await account.fetchArticlesAsync(.articleIDs([articleID]))
		guard let article = fetchedArticles.first(where: { $0.articleID == articleID }) else {
			Self.logger.debug("SceneCoordinator: selectArticleDirectly did not find articleID=\(articleID, privacy: .public) in account after fetch")
			return
		}
		selectArticle(article)
		queueFetchAndMergeArticles()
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
	///
	/// The dismiss is only applicable if the view controller is a
	/// `SFSafariViewController` or `SettingsViewController`,
	/// otherwise, this function does nothing.
	func dismissIfLaunchingFromExternalAction() {
		guard let presentedController = mainFeedCollectionViewController.presentedViewController else {
			return
		}

		if presentedController.isKind(of: SFSafariViewController.self) {
			presentedController.dismiss(animated: true, completion: nil)
		}
		guard presentedController is SettingsHostingController else {
			return
		}
		presentedController.dismiss(animated: true, completion: nil)
	}

	func showHiddenWorksTimeline() {
		rootSplitViewController.show(.supplementary)
		setTimelineFeed(SmartFeed(delegate: HiddenArticlesFeedDelegate()), animated: true)
	}
}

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

private extension SceneCoordinator {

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

	private func createSidebarSnapshot() -> NSDiffableDataSourceSnapshot<String, SidebarItemNode> {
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

	private func appendSidebarNodes(from nodes: [Node], to siNodes: inout [SidebarItemNode], depth: Int) {
		guard depth <= 3 else { return }
		for node in nodes {
			siNodes.append(SidebarItemNode(node))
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
			sortedArticles = Array(unsortedArticles).sorted(by: sortField, sortDirection: sortDirection, groupByFeed: groupByFeed)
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
				if article.account?.existingFeed(withFeedID: article.feedID) == nil {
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
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: {
				self.selectArticleInCurrentFeed(articleID)
			})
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
}
