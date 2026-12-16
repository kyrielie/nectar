//
//  ArticleViewController.swift
//  NetNewsWire
//
//  Created by Maurice Parker on 4/8/19.
//  Copyright © 2019 Ranchero Software. All rights reserved.
//

import UIKit
import SwiftUI
import os
import SafariServices
import WebKit
import RSCore
import AO3Kit
import Account
import Articles
import ArticleTheming

final class ArticleViewController: UIViewController, SurfacePaletteNavigationBarAware {

	// The only SurfacePaletteNavigationBarAware adopter with an actual article
	// on screen to blend the bar with -- see supportsBlendToolbarStyle's own
	// doc comment. MainFeed/MainTimeline stay on the protocol's default false.
	var supportsBlendToolbarStyle: Bool { true }

	// Strong (see comment on the block below): conditionally left out of
	// toolbarItems by bottomToolbarItems() same as the other four.
	@IBOutlet var nextUnreadBarButtonItem: UIBarButtonItem!
	// Strong, unlike a plain @IBOutlet weak var: these five are now
	// conditionally placed into either bar's items by toolbarItems(for:)
	// (see ToolbarFunction/AppDefaults.isToolbarFunctionEnabled(_:on:)),
	// and nothing else retains them when they're not currently in
	// whichever bar's array is being returned.
	// Weak outlets with no other owner get deallocated, which crashed
	// updateUI()'s isEnabled assignments below when a toggle was off
	// (Fatally unwrapped Optional value) -- same failure mode
	// prevArticleBarButtonItem/nextArticleBarButtonItem already guard
	// against below for the top-toolbar prevNext toggle, now needed here
	// too since these five are no longer unconditionally in toolbarItems.
	@IBOutlet var prevArticleBarButtonItem: UIBarButtonItem!
	@IBOutlet var nextArticleBarButtonItem: UIBarButtonItem!
	@IBOutlet var readBarButtonItem: UIBarButtonItem!
	@IBOutlet var starBarButtonItem: UIBarButtonItem!
	@IBOutlet var actionBarButtonItem: UIBarButtonItem!

	// Phase 5/6 fork additions. Code-constructed rather than @IBOutlet like the
	// items above -- toolbarItems/navigationItem are already fully assembled in
	// code in viewDidLoad, so there's no need to touch the storyboard for these.
	// heartOpen/heartClosed/theme are SF Symbols (Assets.swift), not custom
	// asset catalog entries -- no catalog work was ever needed here.
	lazy var heartBarButtonItem = UIBarButtonItem(image: Assets.Images.heartOpen, style: .plain, target: self, action: #selector(toggleLoved(_:)))
	lazy var themeBarButtonItem = UIBarButtonItem(image: Assets.Images.theme, style: .plain, target: self, action: #selector(showThemePicker(_:)))
	lazy var findInArticleBarButtonItem = UIBarButtonItem(image: Assets.Images.findInArticle, style: .plain, target: self, action: #selector(beginFind(_:)))
	lazy var tableOfContentsBarButtonItem = UIBarButtonItem(image: Assets.Images.tableOfContents, style: .plain, target: self, action: #selector(showTableOfContents(_:)))
	// Optional gesture-lock toggle, placement governed by the unified
	// ToolbarFunction model (see .lock's placement checks below). SF
	// Symbol rather than an Assets.Images entry, unlike the other three bar
	// buttons above -- see toggleGesturesLocked(_:), which flips the image
	// between "lock"/"lock.open" in place, the same way toggleLoved(_:)
	// flips heartBarButtonItem's image, rather than rebuilding
	// rightBarButtonItems() on every tap.
	lazy var lockBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "lock.open"), style: .plain, target: self, action: #selector(toggleGesturesLocked(_:)))
	// Direct action, like tableOfContentsBarButtonItem above -- this used
	// to open a two-item menu (This Chapter / All of This Book), but
	// showAnnotationsList now always shows one grouped, whole-book view
	// (see showAnnotationsList's own doc comment), so there's no longer a
	// choice to present a menu for.
	lazy var annotationsBarButtonItem = UIBarButtonItem(image: Assets.Images.annotations, style: .plain, target: self, action: #selector(showAnnotationsList(_:)))
	// Opens Settings scrolled to the Articles section -- independent of
	// whatever's on screen in the reader, so safe to call regardless of
	// the reader's own presentation state. See showSettingsFromToolbar(_:).
	lazy var settingsBarButtonItem = UIBarButtonItem(image: Assets.Images.settings, style: .plain, target: self, action: #selector(showSettingsFromToolbar(_:)))
	// Per-article eligibility (AO3FetchPolicy.canCheckForUpdates(for:))
	// is not evaluated here -- this item is always constructed; updateUI()
	// toggles isEnabled per-article each time `article` changes. See
	// updateUI()'s checkForUpdatesBarButtonItem handling.
	lazy var checkForUpdatesBarButtonItem = UIBarButtonItem(image: Assets.Images.checkForUpdates, style: .plain, target: self, action: #selector(checkForUpdatesFromToolbar(_:)))
	// In-article back/top/bottom navigation (docs/reading-progress.md,
	// "In-article jump history"). scrollBackBarButtonItem's isEnabled tracks
	// WebViewController.isScrollBackAvailable -- see updateUI() -- the same
	// dynamic-state pattern checkForUpdatesBarButtonItem already uses for
	// per-article eligibility, not a static icon/title.
	lazy var scrollBackBarButtonItem = UIBarButtonItem(image: Assets.Images.scrollBack, style: .plain, target: self, action: #selector(scrollBack(_:)))
	lazy var scrollToTopBarButtonItem = UIBarButtonItem(image: Assets.Images.scrollToTop, style: .plain, target: self, action: #selector(scrollToTop(_:)))
	lazy var scrollToBottomBarButtonItem = UIBarButtonItem(image: Assets.Images.scrollToBottom, style: .plain, target: self, action: #selector(scrollToBottom(_:)))
	lazy var readingTimeRemainingBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "timer"), style: .plain, target: nil, action: nil)
	lazy var readingStatsBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "chart.bar"), style: .plain, target: self, action: #selector(showReadingStatsFromToolbar(_:)))
	// Tapping shows a menu of ArticleIgnoreActions for the current article. The
	// menu and isEnabled are set per article by updateIgnoreItems(), not here.
	lazy var ignoreBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "eye.slash"), menu: nil)
	lazy var workInfoBarButtonItem: UIBarButtonItem = {
		let item = UIBarButtonItem(image: UIImage(systemName: "info.circle"), style: .plain, target: self, action: #selector(showWorkInfo(_:)))
		item.accLabelText = ToolbarFunction.workInfo.title
		return item
	}()
	lazy var hideAuthorStyleBarButtonItem: UIBarButtonItem = {
		let item = UIBarButtonItem(image: UIImage(systemName: "doc.richtext"), style: .plain, target: self, action: #selector(toggleHideAuthorStyle(_:)))
		item.accLabelText = ToolbarFunction.hideAuthorStyle.title
		return item
	}()
	// Optional collapsed-toolbar mode, independently per bar
	// (AppDefaults.toolbarTopUseOverflowMenu/toolbarBottomUseOverflowMenu).
	// Menu is rebuilt in place by rebuildOverflowMenu(for:) rather than
	// this item being recreated -- same shape as
	// MainTimelineModernViewController's markAllAsReadButton/
	// rebuildMarkAllAsReadMenu(). Two separate items (top and bottom can
	// each independently be in overflow mode).
	lazy var topOverflowBarButtonItem = UIBarButtonItem(image: Assets.Images.command, menu: nil)
	lazy var bottomOverflowBarButtonItem = UIBarButtonItem(image: Assets.Images.command, menu: nil)

	// MARK: Cross-bar duplicate support
	//
	// A UIBarButtonItem instance can only sit in one bar's item array at
	// a time -- navigationItem.rightBarButtonItems and toolbarItems are
	// built independently and neither knows about the other's contents,
	// so if the same instance were handed to both, whichever bar builds
	// last silently "wins" it and the other bar drops it. Since
	// AppDefaults.isToolbarFunctionEnabled(_:on:) allows the same
	// ToolbarFunction to be inline on .top and .bottom simultaneously
	// (see ToolbarFunction's own doc comment), every one of the 13
	// functions needs an independent instance per bar, not one shared
	// instance -- not just the ones that happened to have a bottom-bar
	// storyboard outlet already.
	//
	// The six @IBOutlet items above (prevArticleBarButtonItem,
	// nextArticleBarButtonItem, readBarButtonItem, starBarButtonItem,
	// actionBarButtonItem, nextUnreadBarButtonItem) carry storyboard-only
	// state -- Main.storyboard's userDefinedRuntimeAttributes
	// (accLabelText, accEnabled) and action-selector wiring -- that a
	// freshly code-constructed sibling has to reproduce manually rather
	// than inherit. Each is kept as the instance for the bar it was
	// already storyboard-wired for (prev/next: top; read/star/action/
	// nextUnread: bottom); the eight lazy-var items below them
	// (heartBarButtonItem, themeBarButtonItem, etc.) were always
	// code-constructed for top. Every one of these 13 gets a plain
	// code-constructed sibling below for the *other* bar, sharing the
	// same image/target/action and accLabelText starting value.
	lazy var prevArticleBottomBarButtonItem = UIBarButtonItem(image: Assets.Images.prevArticle, style: .plain, target: self, action: #selector(prevArticle(_:)))
	lazy var nextArticleBottomBarButtonItem = UIBarButtonItem(image: Assets.Images.nextArticle, style: .plain, target: self, action: #selector(nextArticle(_:)))
	lazy var readTopBarButtonItem: UIBarButtonItem = {
		let item = UIBarButtonItem(image: Assets.Images.circleOpen, style: .plain, target: self, action: #selector(toggleRead(_:)))
		item.accLabelText = NSLocalizedString("Mark Work Unread", comment: "Mark Article Unread")
		return item
	}()
	lazy var starTopBarButtonItem: UIBarButtonItem = {
		let item = UIBarButtonItem(image: Assets.Images.starOpen, style: .plain, target: self, action: #selector(toggleStar(_:)))
		item.accLabelText = NSLocalizedString("Read Later", comment: "Read Later")
		return item
	}()
	lazy var actionTopBarButtonItem: UIBarButtonItem = {
		let item = UIBarButtonItem(image: UIImage(systemName: "square.and.arrow.up"), style: .plain, target: self, action: #selector(showActivityDialog(_:)))
		item.accLabelText = NSLocalizedString("Share", comment: "Share")
		return item
	}()
	lazy var nextUnreadTopBarButtonItem: UIBarButtonItem = {
		let item = UIBarButtonItem(image: Assets.Images.nextUnread, style: .plain, target: self, action: #selector(nextUnread(_:)))
		item.accLabelText = NSLocalizedString("Next Unread", comment: "Next Unread")
		return item
	}()
	// Bottom siblings for the eight functions that were previously a
	// single top-only lazy var each.
	lazy var heartBottomBarButtonItem = UIBarButtonItem(image: Assets.Images.heartOpen, style: .plain, target: self, action: #selector(toggleLoved(_:)))
	lazy var themeBottomBarButtonItem = UIBarButtonItem(image: Assets.Images.theme, style: .plain, target: self, action: #selector(showThemePicker(_:)))
	lazy var findInArticleBottomBarButtonItem = UIBarButtonItem(image: Assets.Images.findInArticle, style: .plain, target: self, action: #selector(beginFind(_:)))
	lazy var tableOfContentsBottomBarButtonItem = UIBarButtonItem(image: Assets.Images.tableOfContents, style: .plain, target: self, action: #selector(showTableOfContents(_:)))
	lazy var lockBottomBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "lock.open"), style: .plain, target: self, action: #selector(toggleGesturesLocked(_:)))
	lazy var annotationsBottomBarButtonItem = UIBarButtonItem(image: Assets.Images.annotations, style: .plain, target: self, action: #selector(showAnnotationsList(_:)))
	lazy var settingsBottomBarButtonItem = UIBarButtonItem(image: Assets.Images.settings, style: .plain, target: self, action: #selector(showSettingsFromToolbar(_:)))
	lazy var checkForUpdatesBottomBarButtonItem = UIBarButtonItem(image: Assets.Images.checkForUpdates, style: .plain, target: self, action: #selector(checkForUpdatesFromToolbar(_:)))
	lazy var scrollBackBottomBarButtonItem = UIBarButtonItem(image: Assets.Images.scrollBack, style: .plain, target: self, action: #selector(scrollBack(_:)))
	lazy var scrollToTopBottomBarButtonItem = UIBarButtonItem(image: Assets.Images.scrollToTop, style: .plain, target: self, action: #selector(scrollToTop(_:)))
	lazy var scrollToBottomBottomBarButtonItem = UIBarButtonItem(image: Assets.Images.scrollToBottom, style: .plain, target: self, action: #selector(scrollToBottom(_:)))
	lazy var readingTimeRemainingBottomBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "timer"), style: .plain, target: nil, action: nil)
	lazy var readingStatsBottomBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "chart.bar"), style: .plain, target: self, action: #selector(showReadingStatsFromToolbar(_:)))
	lazy var ignoreBottomBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "eye.slash"), menu: nil)
	lazy var workInfoBottomBarButtonItem: UIBarButtonItem = {
		let item = UIBarButtonItem(image: UIImage(systemName: "info.circle"), style: .plain, target: self, action: #selector(showWorkInfo(_:)))
		item.accLabelText = ToolbarFunction.workInfo.title
		return item
	}()
	lazy var hideAuthorStyleBottomBarButtonItem: UIBarButtonItem = {
		let item = UIBarButtonItem(image: UIImage(systemName: "doc.richtext"), style: .plain, target: self, action: #selector(toggleHideAuthorStyle(_:)))
		item.accLabelText = ToolbarFunction.hideAuthorStyle.title
		return item
	}()

	@IBOutlet private var searchBar: ArticleSearchBar!
	@IBOutlet private var searchBarBottomConstraint: NSLayoutConstraint!

	private var pageViewController: UIPageViewController!
	private var isPageTransitionInProgress = false
	private var pendingSetViewController: WebViewController?
	private var leftEdgePagingBlockerGesture: UIPanGestureRecognizer?
	private var lastKnownPrevArticleID: String?
	private var lastKnownNextArticleID: String?

	var currentWebViewController: WebViewController? {
		return pageViewController?.viewControllers?.first as? WebViewController
	}

	/// Determines whether `viewWillAppear(_:)` should animate navigation/bottom toolbar
	/// visibility transitions. Suppressed during non-animated transitions and cold-launch
	/// state restoration so the bottom toolbar does not slide in on reopen.
	static func shouldAnimateBarVisibilityChange(viewWillAppearAnimated: Bool, isRestoringState: Bool) -> Bool {
		return viewWillAppearAnimated && !isRestoringState
	}

	func applyResolvedArticleBackground() {
		let isDark = traitCollection.userInterfaceStyle == .dark
		let background = ArticleResolvedColors.current(isDark: isDark).background
		view.backgroundColor = background
		pageViewController?.view.backgroundColor = background
	}

	weak var coordinator: SceneCoordinator!

	private let poppableDelegate = PoppableGestureRecognizerDelegate()
	private weak var originalPopGestureRecognizerDelegate: UIGestureRecognizerDelegate?
	private weak var originalContentPopGestureRecognizerDelegate: UIGestureRecognizerDelegate?
	// nonisolated: userDefaultsDidChange(_:) below is itself `nonisolated`
	// (it can arrive off the main thread via UserDefaults.didChangeNotification)
	// and logs through this before hopping to @MainActor -- Logger is Sendable,
	// so there's no isolation reason for the property itself to be MainActor-only.
	nonisolated private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.kyrielie.nectar", category: "ArticleViewController")

	// Set once require(toFail:) has been established between the paging
	// scroll view's pan gesture and interactiveContentPopGestureRecognizer,
	// so repeated viewDidAppear calls don't keep re-adding the dependency.
	private var hasConfiguredContentPopFailureRequirement = false

	/// The nav-bar tap-to-hide-bars recognizer while this screen is the visible one. It lives on the
	/// shared navigation bar, so it is added in viewDidAppear (once, repeated calls do not re-add it)
	/// and removed in viewWillDisappear; left in place it would also fire over a screen pushed on top
	/// of the article (the theme picker, for example).
	private var navigationBarTapGesture: UITapGestureRecognizer?

	/// One-shot pre-fetched scroll position for synchronous cold-launch restoration.
	var pendingInitialScrollPosition: Double?

	private func consumePendingInitialScrollPosition() -> Double? {
		defer { pendingInitialScrollPosition = nil }
		return pendingInitialScrollPosition
	}

	var article: Article? {
		didSet {
			Self.logger.debug("ArticleViewController: article didSet: \(self.article?.accountID ?? "nil") \(self.article?.articleID ?? "nil") \(self.article?.title ?? "nil")")

			if let controller = currentWebViewController, controller.article != article {
				controller.setArticle(article, initialScrollPosition: consumePendingInitialScrollPosition())
				if isPageTransitionInProgress {
					// Calling setViewControllers during an active page transition trips a UIPageViewController
					// internal assertion (NSInternalInconsistencyException) and crashes the app. Stash the
					// controller and flush it from didFinishAnimating once the transition has ended.
					pendingSetViewController = controller
				} else {
					DispatchQueue.main.async {
						// You have to set the view controller to clear out the UIPageViewController child controller cache.
						// You also have to do it in an async call or you will get a strange assertion error.
						// Re-check the transition state: a user swipe between enqueue and execution can flip
						// isPageTransitionInProgress to true, and calling setViewControllers then would crash.
						if self.isPageTransitionInProgress {
							self.pendingSetViewController = controller
						} else {
							self.pageViewController.setViewControllers([controller], direction: .forward, animated: false, completion: nil)
						}
					}
				}
			}
			syncLastKnownNeighborArticleIDs(for: article)
			updateUI()
		}
	}

	private let keyboardManager = KeyboardManager(type: .detail)
	override var keyCommands: [UIKeyCommand]? {
		return keyboardManager.keyCommands
	}

	override func viewDidLoad() {
		super.viewDidLoad()

		NotificationCenter.default.addObserver(self, selector: #selector(unreadCountDidChange(_:)), name: .UnreadCountDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(statusesDidChange(_:)), name: .StatusesDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(contentSizeCategoryDidChange(_:)), name: UIContentSizeCategory.didChangeNotification, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(willEnterForeground(_:)), name: UIApplication.willEnterForegroundNotification, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(userDefaultsDidChange(_:)), name: .toolbarConfigurationDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(articleNavigationGesturesDidChange(_:)), name: .articleNavigationGesturesDidChange, object: nil)
		// Top-toolbar-colors-wrong-on-live-switch bug: this screen used to rely
		// solely on the generic UserDefaults.didChangeNotification observer
		// above to repaint the nav bar on a Surface Palette change, unlike
		// every other SurfacePaletteNavigationBarAware-adopting screen (see
		// app-chrome-palette.md, "Live-update pipeline shape" -- its own
		// observer list never included ArticleViewController). That generic
		// notification carries none of the same-thread, synchronous-before-
		// the-setter-returns guarantee .surfaceTintDidChange/.accentColorDidChange
		// do, and is dispatched via a Task { @MainActor } hop here on top of
		// that, so the nav bar's repaint had no ordering guarantee relative to
		// the palette actually changing -- reliably correct after a fresh
		// viewDidLoad (exiting and re-entering the article), unreliable on a
		// live switch while this screen stayed on screen. Observing the
		// dedicated notifications directly closes that gap; matches
		// MainFeedCollectionViewController/MainTimelineModernViewController.
		NotificationCenter.default.addObserver(self, selector: #selector(surfaceTintDidChange(_:)), name: .surfaceTintDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(accentColorDidChange(_:)), name: .accentColorDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(readingTimeUsageDidChange(_:)), name: .readingTimeUsageDidChange, object: nil)

		observeTraits([.userInterfaceStyle]) { (self: ArticleViewController, previousTraitCollection: UITraitCollection) in
			guard self.traitCollection.userInterfaceStyle != previousTraitCollection.userInterfaceStyle else { return }
			self.applyToolbarStyle()
		}

		// .blend's top-nav-bar color and both toolbarStyle branches' bottom-
		// toolbar color depend on the current article theme and any theme
		// override, neither of which .surfaceTintDidChange/.accentColorDidChange
		// cover -- without these, switching themes or editing an override color
		// with an article already open would leave a stale toolbar color
		// showing until the article is re-entered. See app-chrome-palette.md,
		// "Live-update pipeline shape."
		NotificationCenter.default.addObserver(self, selector: #selector(articleThemeDidChange(_:)), name: .CurrentArticleThemeDidChangeNotification, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(articleThemeOverridesDidChange(_:)), name: .articleThemeOverridesDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(ao3UpdateCheckDidFinish(_:)), name: .ao3UpdateCheckDidFinish, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(ao3KudosDidSucceed(_:)), name: .ao3KudosDidSucceed, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(ao3KudosDidFail(_:)), name: .ao3KudosDidFail, object: nil)

		// The opaque baseline this screen always wants, regardless of
		// toolbarStyle's scroll-edge behavior, now lives entirely inside
		// SurfacePaletteNavigationBarAware.resetToSystemNavigationBarAppearance()
		// (wantsTransparentScrollEdgeAppearance == false, the default this
		// screen doesn't override) -- setting it here too used to immediately
		// get wiped out by that same reset path running one line below,
		// which was the top-nav-bar-transparent-at-scroll-edge bug. One
		// definition of the baseline now, not two that can drift.
		applyToolbarStyle()

		// The nav-bar tap-to-hide-bars target used to live in a fullScreenTapZone
		// UIView set as navigationItem.titleView, width-capped at <= 150pt. That
		// cap only bounded the view's max width -- the actual width came from the
		// system's _UINavigationBarTitleControl, which was observed squeezing the
		// title area down to ~83pt independent of our constraint, with no public
		// way to force it wider even when fewer right bar buttons were showing.
		// As long as the tap target lived inside titleView its size couldn't
		// track button count. Replaced with a gesture recognizer on the bar
		// itself (added in configureNavigationBarTapGestureIfNeeded(on:), called
		// from viewDidAppear) plus an exclusion-zone delegate check in
		// gestureRecognizer(_:shouldReceive:) below, which recomputes the
		// excluded bands from rightBarButtonItems().count on every touch. No
		// title text is ever set on this screen, so titleView is simply left nil.
		navigationItem.rightBarButtonItems = rightBarButtonItems()
		toolbarItems = bottomToolbarItems()

		pageViewController = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal, options: [:])
		pageViewController.delegate = self
		pageViewController.dataSource = self

		// This code is to disallow paging if we scroll from the left edge.  If this code is removed
		// PoppableGestureRecognizerDelegate will allow us to both navigate back and page back at the
		// same time. That is really weird when it happens.
		let panGestureRecognizer = UIPanGestureRecognizer()
		panGestureRecognizer.delegate = self
		pageViewController.scrollViewInsidePageControl?.addGestureRecognizer(panGestureRecognizer)
		leftEdgePagingBlockerGesture = panGestureRecognizer

		pageViewController.view.translatesAutoresizingMaskIntoConstraints = false
		view.addSubview(pageViewController.view)
		addChild(pageViewController!)
		NSLayoutConstraint.activate([
			view.leadingAnchor.constraint(equalTo: pageViewController.view.leadingAnchor),
			view.trailingAnchor.constraint(equalTo: pageViewController.view.trailingAnchor),
			view.topAnchor.constraint(equalTo: pageViewController.view.topAnchor),
			view.bottomAnchor.constraint(equalTo: pageViewController.view.bottomAnchor)
		])

		let shouldUpdateInitialView = article != nil || traitCollection.horizontalSizeClass == .regular
		let controller = createWebViewController(
			article,
			initialScrollPosition: consumePendingInitialScrollPosition(),
			updateView: shouldUpdateInitialView
		)

		self.pageViewController.setViewControllers([controller], direction: .forward, animated: false, completion: nil)
		syncLastKnownNeighborArticleIDs(for: article)
		pageViewController.scrollViewInsidePageControl?.isScrollEnabled = AppDefaults.shared.articlePagingSwipeEnabled && !coordinator.isArticleGesturesLocked
		applyResolvedArticleBackground()
		if AppDefaults.shared.logicalArticleFullscreenEnabled {
			controller.hideBars(animated: false)
		}

		// Search bar
		searchBar.translatesAutoresizingMaskIntoConstraints = false
		NotificationCenter.default.addObserver(self, selector: #selector(beginFind(_:)), name: .FindInArticle, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(endFind(_:)), name: .EndFindInArticle, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillChangeFrame(_:)), name: UIWindow.keyboardWillChangeFrameNotification, object: nil)
		searchBar.delegate = self
		view.bringSubviewToFront(searchBar)

		updateUI()
	}

	/// Re-applies the current or target article if the embedded WebViewController
	/// missed the assignment (e.g., before viewDidLoad or after re-entering from a widget).
	func reloadCurrentArticleIfBlank(_ targetArticle: Article? = nil) {
		let resolved = targetArticle ?? self.article
		guard let resolved else { return }
		loadViewIfNeeded()
		if self.article != resolved {
			self.article = resolved
			return
		}
		if let controller = currentWebViewController, controller.article != resolved {
			controller.setArticle(resolved)
			if !isPageTransitionInProgress {
				DispatchQueue.main.async {
					if !self.isPageTransitionInProgress {
						self.pageViewController.setViewControllers([controller], direction: .forward, animated: false, completion: nil)
					}
				}
			}
		}
	}

	override func viewWillAppear(_ animated: Bool) {
		if let article = self.article, let controller = currentWebViewController, controller.article != article {
			controller.setArticle(article)
		}
		let shouldAnimateBars = Self.shouldAnimateBarVisibilityChange(
			viewWillAppearAnimated: animated,
			isRestoringState: coordinator?.isRestoringState ?? false
		)
		let hideToolbars = AppDefaults.shared.logicalArticleFullscreenEnabled
		if hideToolbars {
			currentWebViewController?.hideBars(animated: shouldAnimateBars)
		} else {
			currentWebViewController?.showBars(animated: shouldAnimateBars)
		}
		// Home-indicator auto-hide (system fade-after-inactivity, reappear-on-touch) is
		// independent of the fullscreen bars toggle above -- it should be available
		// whenever an article is on screen at all, not only once the person has
		// explicitly hidden the toolbars. Previously this was only set from
		// WebViewController.showBars()/hideBars(), so it never took effect unless
		// fullscreen reading mode was in use.
		coordinator.hideHomeIndicator()
		pageViewController.scrollViewInsidePageControl?.isScrollEnabled = AppDefaults.shared.articlePagingSwipeEnabled && !coordinator.isArticleGesturesLocked
		super.viewWillAppear(animated)
	}

	override func viewDidAppear(_ animated: Bool) {
		super.viewDidAppear(true)
		applyResolvedArticleBackground()
		registerGuideAnchors()
		if #available(iOS 26, *) {
			navigationController?.navigationBar.topItem?.subtitle = nil
		}
		coordinator.isArticleViewControllerPending = false
		searchBar.shouldBeginEditing = true
		if let parentNavController = navigationController?.parent as? UINavigationController {
			poppableDelegate.navigationController = parentNavController
			// ArticleViewController's own navigationController is an inner,
			// per-column wrapper that UISplitViewController creates around
			// each column's bare content controller; it only ever contains
			// the article itself (viewControllers.count == 1), even when
			// Feed and Timeline are visually behind it. The navigation
			// controller that actually performs the push/pop when the split
			// view is collapsed is reached via .parent -- this is also how
			// upstream NetNewsWire resolves it, and it's what makes canGoBack
			// able to fall back to the default viewControllers.count > 1
			// check instead of needing an override.
			// Scoped to the article screen -- restored in viewDidDisappear, matching
			// upstream's fix for a stuck delegate blocking timeline row taps.
			if let gestureRecognizer = parentNavController.interactivePopGestureRecognizer {
				if gestureRecognizer.delegate !== poppableDelegate {
					originalPopGestureRecognizerDelegate = gestureRecognizer.delegate
				}
				gestureRecognizer.delegate = poppableDelegate
			}
			// iOS 26 splits the pop gesture in two: interactivePopGestureRecognizer stays
			// edge-only, while the new interactiveContentPopGestureRecognizer recognizes
			// swipe-to-pop anywhere in the content area. poppableDelegate needs to be
			// installed on both so canGoBack applies consistently; actually enabling/
			// disabling the back-swipe setting itself is done via isEnabled in
			// coordinator.applyArticleBackSwipeGating(), since Apple documents
			// interactiveContentPopGestureRecognizer's delegate as only being for
			// setting up failure requirements, not vetoing recognition.
			if #available(iOS 26, *) {
				if let contentGestureRecognizer = parentNavController.interactiveContentPopGestureRecognizer {
					if contentGestureRecognizer.delegate !== poppableDelegate {
						originalContentPopGestureRecognizerDelegate = contentGestureRecognizer.delegate
					}
					contentGestureRecognizer.delegate = poppableDelegate
				}
			}
			coordinator.applyArticleBackSwipeGating()
			configureContentPopFailureRequirementIfNeeded(on: parentNavController)
			configureNavigationBarTapGestureIfNeeded(on: parentNavController)
		}
	}

	private func registerGuideAnchors() {
		GuideAnchorRegistry.shared.register(.readerThemeButton) { [weak self] targetView in
			guard let self else { return nil }
			return self.guideRect(forBarButtonItems: [self.themeBarButtonItem, self.themeBottomBarButtonItem], in: targetView)
		}
		GuideAnchorRegistry.shared.register(.readerTocButton) { [weak self] targetView in
			guard let self else { return nil }
			return self.guideRect(forBarButtonItems: [self.tableOfContentsBarButtonItem, self.tableOfContentsBottomBarButtonItem], in: targetView)
		}
		GuideAnchorRegistry.shared.register(.readerBody) { [weak self] targetView in
			guard let self, self.view.window != nil else { return nil }
			let safe = self.view.safeAreaLayoutGuide.layoutFrame
			guard safe.width > 40, safe.height > 80 else { return nil }
			let spotlightHeight = min(safe.height * 0.44, 300)
			let rect = CGRect(x: safe.minX + 12, y: safe.minY + 12, width: safe.width - 24, height: spotlightHeight)
			return self.view.convert(rect, to: targetView)
		}
	}

	private func guideRect(forBarButtonItems items: [UIBarButtonItem], in targetView: UIView) -> CGRect? {
		for item in items {
			guard let itemView = (item.customView ?? (item.value(forKey: "view") as? UIView)),
			      itemView.window != nil, !itemView.isHidden, itemView.alpha > 0.01 else {
				continue
			}
			let rect = itemView.convert(itemView.bounds, to: targetView)
			if !rect.isNull, !rect.isEmpty, rect.intersects(targetView.bounds) {
				return rect
			}
		}
		return nil
	}

	override func viewDidDisappear(_ animated: Bool) {
		super.viewDidDisappear(animated)
		restoreOriginalPopGestureRecognizerDelegates()
	}

	override func viewWillDisappear(_ animated: Bool) {
		super.viewWillDisappear(animated)
		if searchBar != nil && !searchBar.isHidden {
			endFind()
			searchBar.shouldBeginEditing = false
		}
		coordinator.showHomeIndicator()
		// A screen pushed over the article (theme picker, annotations list) shares this navigation
		// bar. Without this, tapping the bar there hid it and took the back button with it.
		removeNavigationBarTapGesture()
		// Pass animated: false — animating the nav bar / toolbar visibility change during the
		// disappear transition triggers an Auto Layout assertion (NSISEngine) and crashes.
		currentWebViewController?.showBars(animated: false)
	}

	override func viewSafeAreaInsetsDidChange() {
		// This will animate if the show/hide bars animation is happening.
		view.layoutIfNeeded()
	}

	// MARK: Notifications

	@objc dynamic func unreadCountDidChange(_ notification: Notification) {
		updateUI()
	}

	@objc func statusesDidChange(_ note: Notification) {
		guard let articleIDs = note.userInfo?[Account.UserInfoKey.articleIDs] as? Set<String> else {
			return
		}
		guard let article = article else {
			return
		}
		if articleIDs.contains(article.articleID) {
			updateUI()
		}
	}

	@objc func contentSizeCategoryDidChange(_ note: Notification) {
		currentWebViewController?.fullReload()
	}

	/// Order each ToolbarFunction renders in within a bar, when enabled
	/// on that bar -- mirrors the pre-unification fixed orderings exactly
	/// Reads the person's persisted per-bar order (AppDefaults.toolbarFunctionOrder(for:))
	/// rather than a hardcoded literal -- this is the one of three former
	/// independent hardcoded-order copies (this one, ToolbarPreviewCell.configure(bar:),
	/// and ToolbarsCustomizerViewController's functions table) that is the
	/// live reader, so a drag-reorder in the settings screen takes effect
	/// here immediately via the same UserDefaults.didChangeNotification
	/// path userDefaultsDidChange() already uses to repaint the bars.
	@objc nonisolated func articleNavigationGesturesDidChange(_ note: Notification) {
		Task { @MainActor in
			coordinator.applyArticleBackSwipeGating()
			pageViewController.scrollViewInsidePageControl?.isScrollEnabled = AppDefaults.shared.articlePagingSwipeEnabled && !coordinator.isArticleGesturesLocked
		}
	}

	@objc nonisolated func userDefaultsDidChange(_ note: Notification) {
		Task { @MainActor in
			coordinator.applyArticleBackSwipeGating()
			navigationItem.rightBarButtonItems = rightBarButtonItems()
			// A live change from BottomToolbarCustomizerViewController must
			// repaint the open article's bottom bar immediately, matching
			// how the top bar already behaves via rightBarButtonItems()
			// just above.
			toolbarItems = bottomToolbarItems()
		}
	}

	@objc func surfaceTintDidChange(_ note: Notification) {
		applyToolbarStyle()
	}

	@objc func accentColorDidChange(_ note: Notification) {
		// Accent Color doesn't currently drive anything in
		// applySurfacePaletteNavigationBarAppearance() (that reads surfaceTint
		// only, per app-chrome-palette.md's own table), but this screen's
		// bar-button icons render via the system tint cascade same as
		// everywhere else, so observing this too keeps
		// ArticleViewController's story consistent with the documented
		// observer list rather than silently only covering Surface Palette.
		applyToolbarStyle()
	}

	// toolbarStyle == .blend reads the current article theme and any
	// per-theme override for its color -- see applyBottomToolbarStyle()/
	// SurfacePaletteNavigationBarAware.applyBlendNavigationBarAppearance().
	// Neither of these notifications existed on this screen's observer list
	// before .blend needed them.
	@objc func articleThemeDidChange(_ note: Notification) {
		applyToolbarStyle()
	}

	@objc func articleThemeOverridesDidChange(_ note: Notification) {
		applyToolbarStyle()
		updateUI()
	}

	@objc func toggleHideAuthorStyle(_ sender: Any?) {
		var overrides = AppDefaults.shared.articleThemeOverrides
		overrides.hideAuthorStyle = (overrides.hideAuthorStyle == true) ? nil : true
		AppDefaults.shared.articleThemeOverrides = overrides
	}

	/// Single call site for both halves of toolbarStyle: the shared top nav
	/// bar appearance (SurfacePaletteNavigationBarAware, also adopted by
	/// MainFeed/MainTimeline) and this screen's own bottom UIToolbar, which
	/// has no equivalent shared protocol -- MainFeed/MainTimeline don't have
	/// a bottom toolbar at all. Called together, always, from every place
	/// either one used to be called alone, so the two bars can't drift out
	/// of sync with each other, which is the entire point of this setting.
	@objc func willEnterForeground(_ note: Notification) {
		// The toolbar will come back on you if you don't hide it again
		if AppDefaults.shared.logicalArticleFullscreenEnabled {
			currentWebViewController?.hideBars(animated: false)
		}
	}

	// MARK: Actions

	@objc func didTapNavigationBar() {
		// Defense in depth: the recognizer is removed in viewWillDisappear, but a tap during the
		// push transition must not hide the bar of the screen that is arriving.
		guard view.window != nil else {
			return
		}
		if let top = navigationController?.topViewController, top !== self {
			return
		}
		currentWebViewController?.hideBars()
	}

	@objc func showBars(_ sender: Any) {
		currentWebViewController?.showBars()
	}

	@IBAction func nextUnread(_ sender: Any) {
		coordinator.selectNextUnread()
	}

	@IBAction func prevArticle(_ sender: Any) {
		coordinator.selectPrevArticle()
	}

	@IBAction func nextArticle(_ sender: Any) {
		coordinator.selectNextArticle()
	}

	@IBAction func toggleRead(_ sender: Any) {
		coordinator.toggleReadForCurrentArticle()
	}

	@IBAction func toggleStar(_ sender: Any) {
		// Flip the icon immediately so the tap feels instant -- the real
		// mark still round-trips through the DB and posts
		// .StatusesDidChange, which calls updateUI() again and confirms
		// (or corrects) this optimistic state. article.status itself is
		// left untouched here, so MarkStatusCommand's diffing is unaffected.
		if let article {
			let newFlag = !article.status.starred
			allBarButtonItemInstances(for: .star).forEach {
				$0.image = newFlag ? Assets.Images.starClosed : Assets.Images.starOpen
				$0.accLabelText = newFlag
					? NSLocalizedString("Selected - Read Later", comment: "Selected - Read Later")
					: NSLocalizedString("Read Later", comment: "Read Later")
			}
		}
		coordinator.toggleStarredForCurrentArticle()
	}

	@objc func toggleLoved(_ sender: Any) {
		if let article {
			let newFlag = !article.status.loved
			allBarButtonItemInstances(for: .heart).forEach {
				$0.image = newFlag ? Assets.Images.heartClosed : Assets.Images.heartOpen
				$0.accLabelText = newFlag
					? NSLocalizedString("Selected - Loved", comment: "Selected - Loved")
					: NSLocalizedString("Loved", comment: "Loved")
			}
		}
		coordinator.toggleLovedForCurrentArticle()
	}

	// In-article back/top/bottom navigation (docs/reading-progress.md,
	// "In-article jump history"). All three delegate straight to currentWebViewController --
	// see WebViewController.scrollBack()/scrollToTop()/scrollToBottom().
	@IBAction func scrollBack(_ sender: Any) {
		currentWebViewController?.scrollBack()
		updateUI()
	}

	@IBAction func scrollToTop(_ sender: Any) {
		currentWebViewController?.scrollToTop()
	}

	@IBAction func scrollToBottom(_ sender: Any) {
		currentWebViewController?.scrollToBottom()
	}

	/// Flips the transient, session-only SceneCoordinator.isArticleGesturesLocked
	/// flag and immediately re-applies both gates it feeds: back-swipe (via
	/// applyArticleBackSwipeGating(), same call viewDidAppear/
	/// userDefaultsDidChange(_:) already make) and paging (isScrollEnabled,
	/// set directly here since nothing else re-derives it outside
	/// viewDidLoad/viewWillAppear). Locked always wins over whichever swipe
	/// settings the person has chosen; unlocking simply falls back to
	/// AppDefaults.shared.articlePagingSwipeEnabled/articleBackSwipeEnabled,
	/// unchanged.
	@objc func toggleGesturesLocked(_ sender: Any) {
		Haptics.impact(.medium)
		let newFlag = !coordinator.isArticleGesturesLocked
		coordinator.isArticleGesturesLocked = newFlag
		allBarButtonItemInstances(for: .lock).forEach {
			$0.image = UIImage(systemName: newFlag ? "lock" : "lock.open")
			$0.accLabelText = newFlag
				? NSLocalizedString("Selected - Lock Gestures", comment: "Selected - Lock Gestures")
				: NSLocalizedString("Lock Gestures", comment: "Lock Gestures")
		}
		coordinator.applyArticleBackSwipeGating()
		pageViewController.scrollViewInsidePageControl?.isScrollEnabled = AppDefaults.shared.articlePagingSwipeEnabled && !newFlag
		rebuildOverflowMenu(for: .top)
		rebuildOverflowMenu(for: .bottom)
	}

	@objc func showThemePicker(_ sender: Any) {
		let hostingController = UIHostingController(rootView: ArticleThemeListView())
		navigationController?.pushViewController(hostingController, animated: true)
	}

	@objc func showReadingStatsFromToolbar(_ sender: Any) {
		coordinator.showReadingStats()
	}

	@objc func showWorkInfo(_ sender: Any) {
		guard let article else { return }
		let hostingController = UIHostingController(
			rootView: AO3WorkInfoSheet(
				article: article,
				coordinator: coordinator,
				onOpenURL: { [weak self] url in
					guard let self else { return }
					self.dismiss(animated: true) {
						InAppLinkRouter.open(url, from: self, mode: .respectSetting, tryUniversalLinks: true)
					}
				},
				onOpenSeries: { [weak self] entry in
					guard let self else { return }
					self.dismiss(animated: true) {
						Task { @MainActor [weak self] in
							await self?.coordinator?.openAO3SeriesTimeline(for: entry, article: article)
						}
					}
				}
			)
		)
		hostingController.modalPresentationStyle = UIModalPresentationStyle.pageSheet
		if let sheet = hostingController.sheetPresentationController {
			sheet.detents = [UISheetPresentationController.Detent.large()]
			sheet.prefersGrabberVisible = true
		}
		present(hostingController, animated: true)
	}

	@objc func showTableOfContents(_ sender: Any) {
		guard let webViewController = currentWebViewController else { return }
		webViewController.fetchTableOfContents { [weak self] entries, currentTocIndex in
			guard let self else { return }
			guard !entries.isEmpty else {
				Self.logger.error("showTableOfContents: fetchTableOfContents returned no entries; see WebViewController's log for the underlying cause")
				return
			}
			let tocViewController = TableOfContentsViewController(entries: entries, currentTocIndex: currentTocIndex) { [weak self] tocIndex in
				Haptics.selection()
				self?.currentWebViewController?.scrollToHeading(tocIndex: tocIndex)
				self?.updateUI()
			}
			let navController = UINavigationController(rootViewController: tocViewController)
			navController.modalPresentationStyle = .fullScreen
			self.present(navController, animated: true)
		}
	}

	/// Always shows the whole book's annotations, grouped by chapter --
	/// there used to be a menu here choosing between "This Chapter" and
	/// "All of This Book" as two separate screens, but a whole-book view
	/// grouped by chapter (mirroring how TableOfContentsViewController
	/// groups an anthology's chapters under each book heading) makes that
	/// choice unnecessary: the chapter you were already reading is just
	/// one of the groups in the same list. `article` is re-read here at
	/// call time, not captured earlier, so this stays correct even if the
	/// person paged to a different article before tapping the button.
	/// One presenter per ArticleViewController instance (this app pages
	/// between articles by mutating one ArticleViewController's `article`
	/// in place -- see navigateToAnnotation's own doc comment -- rather
	/// than creating a new one per article), so paging to a second
	/// article with its own fresh auto-apply matches replaces any
	/// still-showing banner from the previous one instead of stacking a
	/// second banner on top of it.
	private let notificationBannerPresenter = NotificationBannerPresenter()

	/// Presents the plan's one-time "N replacements made -- review in
	/// Edit History" summary (see WebViewController.
	/// onTextReplacementReplacementsApplied's own doc comment for why this
	/// lives here rather than in WebViewController itself: this view
	/// controller owns the view worth overlaying a banner onto, and is
	/// also the one that knows how to open Edit History). Tapping the
	/// banner opens the unscoped "All Highlights" screen -- not the
	/// per-chapter/per-book screen showAnnotationsList above opens by
	/// default -- since a rule-driven edit row could belong to any
	/// chapter, and the bubble's own "review in Edit History" copy
	/// promises the full, unscoped list (docs/annotations.md's
	/// "Consolidated viewer").
	private func presentTextReplacementSummaryBanner(replacementCount: Int) {
		let message = String(
			format: NSLocalizedString("%d replacement(s) made, review in Edit History", comment: "Text replacement summary banner"),
			replacementCount
		)
		notificationBannerPresenter.show(
			message: message,
			style: .info,
			systemImage: "wand.and.stars",
			accessibilityHint: NSLocalizedString("Opens Edit History.", comment: "Text replacement summary banner: accessibility hint"),
			in: view
		) { [weak self] in
			self?.showAllHighlights()
		}
	}

	private func showAllHighlights() {
		guard let article, let account = article.account else { return }

		let listView = AnnotationsListView(account: account, scope: .everything, onDeleteAnnotation: { [weak self] annotation in
			self?.revertAnnotationDOMIfCurrentlyOpen(annotation)
		}, onNavigateToAnnotation: { [weak self] annotation in
			self?.navigateToAnnotation(annotation, account: account)
		})
		let hostingController = UIHostingController(rootView: listView)
		navigationController?.pushViewController(hostingController, animated: true)
	}

	@objc func showAnnotationsList(_ sender: Any) {
		guard let article, let account = article.account else { return }

		let listView = AnnotationsListView(account: account, scope: .chapter(articleID: article.articleID, bookKey: article.bookKey), title: article.title, onDeleteAnnotation: { [weak self] annotation in
			self?.revertAnnotationDOMIfCurrentlyOpen(annotation)
		}, onNavigateToAnnotation: { [weak self] annotation in
			self?.navigateToAnnotation(annotation, account: account)
		})
		// Pushed directly onto this controller's own navigation stack
		// (same pattern as showThemePicker/showTableOfContents elsewhere
		// in this file) rather than presented modally -- a modal
		// present/dismiss here left the person on the article's screen
		// with no way back to the annotations list, since dismissing a
		// modal and popping a nav stack are different operations and
		// navigateToAnnotation's cross-article path relies on the latter
		// (see that method's own doc comment). listView is NOT wrapped in
		// its own NavigationStack -- it's going straight onto a UIKit
		// UINavigationController (this one), and SwiftUI's
		// navigationTitle/toolbar already propagate to the nearest
		// UINavigationController's navigationItem without one. Wrapping it
		// in a NavigationStack first used to create a second, independent
		// nav bar (SwiftUI's own) nested inside the UIKit one, so the
		// title -- and only the inner bar's close button -- rendered
		// twice, stacked on top of each other.
		let hostingController = UIHostingController(rootView: listView)
		navigationController?.pushViewController(hostingController, animated: true)
	}

	@objc func showSettingsFromToolbar(_ sender: Any) {
		coordinator.showSettings(scrollToArticlesSection: true)
	}

	@objc func checkForUpdatesFromToolbar(_ sender: Any) {
		guard let article else { return }
		guard AO3FetchPolicy.isNetworkRequestAllowed(for: article) else {
			return
		}
		let startResult = AO3ChapterFetcher.shared.checkForUpdatesWithResult(for: article)
		if let message = AO3UpdateCheckMessaging.message(for: startResult) {
			notificationBannerPresenter.show(message: message, style: .error, in: view)
		}
	}

	@objc func ao3UpdateCheckDidFinish(_ note: Notification) {
		guard presentedViewController == nil,
		      let isExplicit = note.userInfo?[AO3ChapterFetchUserInfoKey.isExplicit] as? Bool, isExplicit,
		      let articleID = note.userInfo?[AO3ChapterFetchUserInfoKey.articleID] as? String,
		      article?.articleID == articleID,
		      let outcome = note.userInfo?[AO3ChapterFetchUserInfoKey.outcome] as? AO3UpdateCheckOutcome else {
			return
		}
		let message = AO3UpdateCheckMessaging.message(for: outcome)
		let isError = AO3UpdateCheckMessaging.isError(outcome)
		notificationBannerPresenter.show(
			message: message,
			style: isError ? .error : .info,
			systemImage: isError ? nil : "arrow.clockwise.circle.fill",
			in: view
		)
	}

	@objc private func ao3KudosDidSucceed(_ note: Notification) {
		guard view.window != nil,
		      presentedViewController == nil,
		      let articleID = note.userInfo?[AO3KudosUserInfoKey.articleID] as? String,
		      article?.articleID == articleID else {
			return
		}
		let alreadyKudosed = (note.userInfo?[AO3KudosUserInfoKey.alreadyKudosed] as? Bool) ?? false
		if alreadyKudosed {
			Haptics.selection()
		} else {
			Haptics.notification(.success)
		}
		let message = alreadyKudosed
			? NSLocalizedString("Already left kudos on AO3", comment: "AO3 kudos banner: already left")
			: NSLocalizedString("Left kudos on AO3", comment: "AO3 kudos banner: succeeded")
		notificationBannerPresenter.show(
			message: message,
			style: .success,
			systemImage: "heart.fill",
			duration: .seconds(2.5),
			in: view
		)
	}

	@objc private func ao3KudosDidFail(_ note: Notification) {
		guard view.window != nil,
		      presentedViewController == nil,
		      let articleID = note.userInfo?[AO3KudosUserInfoKey.articleID] as? String,
		      article?.articleID == articleID else {
			return
		}
		Haptics.notification(.warning)
		let rawMessage = (note.userInfo?[AO3KudosUserInfoKey.message] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
		let message = (rawMessage?.isEmpty == false)
			? rawMessage!
			: NSLocalizedString("Couldn’t leave kudos on AO3", comment: "AO3 kudos banner: generic failure")
		notificationBannerPresenter.show(
			message: message,
			style: .error,
			in: view
		)
	}

	/// Shared by both the toolbar-button list (showAnnotationsList above)
	/// and the Settings unscoped list -- tapping a row either scrolls the
	/// already-open article (same articleID) or navigates there first via
	/// SceneCoordinator.selectArticleDirectly, then scrolls, mirroring the
	/// direct-navigation pattern that method's own doc comment describes
	/// for "open a specific article and land in a specific spot." Takes
	/// `account` explicitly rather than re-deriving it, since Annotation
	/// doesn't store an accountID -- account is whatever AnnotationsListView
	/// itself fetched the annotation from.
	///
	/// The toolbar-button list is pushed onto this controller's own
	/// navigation stack (see showAnnotationsList), so returning to the
	/// article here means popping that stack, not dismissing a modal --
	/// selectArticleDirectly mutates this same ArticleViewController
	/// instance's `article` property in place (SceneCoordinator.swift's
	/// selectArticleDirectly) rather than pushing a new view controller,
	/// so the stack underneath the pushed AnnotationsListView is still
	/// exactly [ArticleViewController] regardless of which annotation was
	/// tapped -- popping always reveals the right thing, for both the
	/// same-article and cross-article paths below. The Settings unscoped
	/// list (AnnotationsSettingsView) is reached by an entirely different
	/// presentation chain owned by SettingsViewController, not this one,
	/// so popViewController(animated:) here only ever affects the
	/// toolbar-button path's own stack.
	func navigateToAnnotation(_ annotation: Annotation, account: Account, popAfterNavigating: Bool = true, waitForPageLoad: Bool = false) {
		if article?.articleID == annotation.articleID && !waitForPageLoad {
			currentWebViewController?.scrollToAnnotation(annotationID: annotation.annotationID)
			updateUI()
			if popAfterNavigating {
				navigationController?.popToViewController(self, animated: true)
			}
			return
		}

		Task { [weak self] in
			guard let self else { return }
			if self.article?.articleID != annotation.articleID {
				let selected = await self.coordinator.selectArticleDirectly(annotation.articleID, account: account)
				guard selected else { return }
			}
			// selectArticleDirectly resolves once the Article model is
			// selected, not once the new WebViewController has actually
			// finished loading that content -- scrollToAnnotation would
			// find nothing yet if fired immediately. awaitNextPageLoad
			// resolves off WebViewController's own didFinish navigation
			// callback (loadAndRenderAnnotations' own hook point), so
			// this waits for the real signal rather than guessing at a
			// delay.
			await self.currentWebViewController?.awaitNextPageLoad()
			self.currentWebViewController?.scrollToAnnotation(annotationID: annotation.annotationID)
			if popAfterNavigating {
				self.navigationController?.popToViewController(self, animated: true)
			}
		}
	}

	func revertAnnotationDOMIfCurrentlyOpen(_ annotation: Annotation) {
		guard let currentArticle = article,
			currentArticle.articleID == annotation.articleID else { return }
		Task {
			await currentWebViewController?.revertOrUnwrapAnnotationDOM(annotation)
		}
	}

	/// Anchors the share popover to whichever UIBarButtonItem was
	/// actually tapped (`sender`), rather than always
	/// `actionBarButtonItem` -- now that .action has an independent
	/// instance per bar (actionBarButtonItem for .bottom,
	/// actionTopBarButtonItem for .top; see the "Cross-bar duplicate
	/// support" section above), the function could be showing on either
	/// bar, or both, and only `sender` reliably identifies the one the
	/// person actually touched. Falls back to actionBarButtonItem for
	/// any non-bar-button caller (there are none today, but `sender` is
	/// typed `Any` for the @IBAction signature Main.storyboard already
	/// expects).
	@IBAction func showActivityDialog(_ sender: Any) {
		currentWebViewController?.showActivityDialog(popOverBarButtonItem: sender as? UIBarButtonItem ?? actionBarButtonItem)
	}

	// MARK: Keyboard Shortcuts

	@objc func navigateToTimeline(_ sender: Any?) {
		coordinator.navigateToTimeline()
	}

	// MARK: API

	func focus() {
		currentWebViewController?.focus()
	}

	func canScrollDown() -> Bool {
		return currentWebViewController?.canScrollDown() ?? false
	}

	func canScrollUp() -> Bool {
		return currentWebViewController?.canScrollUp() ?? false
	}

	func scrollPageDown() {
		currentWebViewController?.scrollPageDown()
	}

	func scrollPageUp() {
		currentWebViewController?.scrollPageUp()
	}

	func openInAppBrowser() {
		currentWebViewController?.openInAppBrowser()
	}
}

// MARK: Find in Article
public extension Notification.Name {
	static let FindInArticle = Notification.Name("FindInArticle")
	static let EndFindInArticle = Notification.Name("EndFindInArticle")
}

extension ArticleViewController: SearchBarDelegate {

	func searchBar(_ searchBar: ArticleSearchBar, textDidChange searchText: String) {
		currentWebViewController?.searchText(searchText) { found in
			searchBar.resultsCount = found.count

			if let index = found.index {
				searchBar.selectedResult = index + 1
			}
		}
	}

	func doneWasPressed(_ searchBar: ArticleSearchBar) {
		NotificationCenter.default.post(name: .EndFindInArticle, object: nil)
	}

	func nextWasPressed(_ searchBar: ArticleSearchBar) {
		if searchBar.selectedResult < searchBar.resultsCount {
			currentWebViewController?.selectNextSearchResult()
			searchBar.selectedResult += 1
		}
	}

	func previousWasPressed(_ searchBar: ArticleSearchBar) {
		if searchBar.selectedResult > 1 {
			currentWebViewController?.selectPreviousSearchResult()
			searchBar.selectedResult -= 1
		}
	}
}

extension ArticleViewController {

	@objc func beginFind(_ _: Any? = nil) {
		searchBar.isHidden = false
		navigationController?.setToolbarHidden(true, animated: true)
		currentWebViewController?.additionalSafeAreaInsets.bottom = searchBar.frame.height
		searchBar.becomeFirstResponder()
	}

	@objc func endFind(_ _: Any? = nil) {
		searchBar.resignFirstResponder()
		searchBar.isHidden = true
		navigationController?.setToolbarHidden(false, animated: true)
		currentWebViewController?.additionalSafeAreaInsets.bottom = 0
		currentWebViewController?.endSearch()
	}

	@objc func keyboardWillChangeFrame(_ notification: Notification) {
		if !searchBar.isHidden,
			let duration = notification.userInfo?[UIWindow.keyboardAnimationDurationUserInfoKey] as? Double,
			let curveRaw = notification.userInfo?[UIWindow.keyboardAnimationCurveUserInfoKey] as? UInt,
			let frame = notification.userInfo?[UIWindow.keyboardFrameEndUserInfoKey] as? CGRect {

			let curve = UIView.AnimationOptions(rawValue: curveRaw)
			let newHeight = view.safeAreaLayoutGuide.layoutFrame.maxY - frame.minY
			currentWebViewController?.additionalSafeAreaInsets.bottom = newHeight + searchBar.frame.height + 10
			self.searchBarBottomConstraint.constant = newHeight
			UIView.animate(withDuration: duration, delay: 0, options: curve, animations: {
				self.view.layoutIfNeeded()
			})
		}
	}

}

// MARK: UIPageViewControllerDataSource

extension ArticleViewController: UIPageViewControllerDataSource {

	func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
		guard let webViewController = viewController as? WebViewController,
			let currentArticle = webViewController.article,
			let article = coordinator.findPrevArticle(currentArticle) else {
			return nil
		}
		return createWebViewController(article)
	}

	func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
		guard let webViewController = viewController as? WebViewController,
			let currentArticle = webViewController.article,
			let article = coordinator.findNextArticle(currentArticle) else {
			return nil
		}
		return createWebViewController(article)
	}

}

// MARK: UIPageViewControllerDelegate

extension ArticleViewController: UIPageViewControllerDelegate {

	func pageViewController(_ pageViewController: UIPageViewController, willTransitionTo pendingViewControllers: [UIViewController]) {
		isPageTransitionInProgress = true
	}

	func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
		isPageTransitionInProgress = false

		if let pending = pendingSetViewController {
			pendingSetViewController = nil
			pageViewController.setViewControllers([pending], direction: .forward, animated: false, completion: nil)
		}

		guard finished, completed else { return }
		guard let article = currentWebViewController?.article else { return }

		syncLastKnownNeighborArticleIDs(for: article)
		coordinator.selectArticle(article, animations: [.select, .scroll, .navigation])

		for viewController in previousViewControllers {
			if let webViewController = viewController as? WebViewController {
				webViewController.stopWebViewActivity()
			}
		}
	}
}

// MARK: UIGestureRecognizerDelegate

extension ArticleViewController {

	nonisolated static let leftEdgeBackSwipeDeadZoneWidth: CGFloat = 40

	nonisolated static func shouldBlockLeftEdgePaging(touchX: CGFloat, backSwipeEnabled: Bool, gesturesLocked: Bool) -> Bool {
		backSwipeEnabled && !gesturesLocked && touchX <= leftEdgeBackSwipeDeadZoneWidth
	}

	func refreshPageViewControllerNeighborsIfNeeded() {
		guard isViewLoaded,
			let coordinator,
			let controller = currentWebViewController,
			let currentArticle = controller.article else {
			return
		}
		let prevID = coordinator.findPrevArticle(currentArticle)?.articleID
		let nextID = coordinator.findNextArticle(currentArticle)?.articleID
		guard prevID != lastKnownPrevArticleID || nextID != lastKnownNextArticleID else {
			return
		}
		lastKnownPrevArticleID = prevID
		lastKnownNextArticleID = nextID

		if isPageTransitionInProgress {
			pendingSetViewController = controller
		} else {
			DispatchQueue.main.async { [weak self] in
				guard let self, let current = self.currentWebViewController, current === controller else {
					return
				}
				if self.isPageTransitionInProgress {
					self.pendingSetViewController = current
				} else {
					self.pageViewController.setViewControllers([current], direction: .forward, animated: false, completion: nil)
				}
			}
		}
		updateUI()
	}

	private func syncLastKnownNeighborArticleIDs(for article: Article?) {
		guard let article, let coordinator else {
			lastKnownPrevArticleID = nil
			lastKnownNextArticleID = nil
			return
		}
		lastKnownPrevArticleID = coordinator.findPrevArticle(article)?.articleID
		lastKnownNextArticleID = coordinator.findNextArticle(article)?.articleID
	}

}

extension ArticleViewController: UIGestureRecognizerDelegate {

	func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
		// This gates the extra edge-detection pan added to
		// pageViewController.scrollViewInsidePageControl in viewDidLoad, used only
		// to prevent simultaneous interactive back-swipe + page-back at the left edge.
		// When back-swipe is disabled or gestures are locked, do not claim left-edge
		// touches so swiping from the left edge can still page to the previous article.
		if gestureRecognizer === leftEdgePagingBlockerGesture {
			let point = gestureRecognizer.location(in: nil)
			return Self.shouldBlockLeftEdgePaging(
				touchX: point.x,
				backSwipeEnabled: AppDefaults.shared.articleBackSwipeEnabled,
				gesturesLocked: coordinator?.isArticleGesturesLocked ?? false
			)
		}
		return true
	}

	func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
		guard gestureRecognizer === leftEdgePagingBlockerGesture else {
			return false
		}
		let point = gestureRecognizer.location(in: nil)
		return !Self.shouldBlockLeftEdgePaging(
			touchX: point.x,
			backSwipeEnabled: AppDefaults.shared.articleBackSwipeEnabled,
			gesturesLocked: coordinator?.isArticleGesturesLocked ?? false
		)
	}

	// Tap-passthrough with an exclusion zone: the nav-bar tap gesture added in
	// configureNavigationBarTapGestureIfNeeded(on:) covers the whole bar, so
	// this rejects touches that fall over the back button or the visible right
	// bar button items and lets those controls handle them instead. Both
	// exclusion widths below are estimates, not measured -- same category of
	// approximation the old titleView <= 150pt cap already was, just now
	// correctly tracking button count instead of a fixed number:
	//   - trailing: 44pt per visible right bar button item, matching the
	//     standard system tap-target width used elsewhere in the app.
	//   - leading: a conservative 80pt constant for the back button. Its actual
	//     width varies with chevron-only vs. chevron+label, which depends on
	//     the previous screen's title and available space, and there's no
	//     public API to read its real frame.
	// If bug 5 turns out to be a hit-testing problem (the gesture never
	// receiving touches at all) rather than an undersized tap zone, this
	// change won't fix that on its own -- but it removes titleView layout as a
	// variable, which was one of the two live hypotheses in that
	// investigation. isFullScreenAvailable (and this whole flow) is
	// phone-only, so no iPad-specific exclusion logic is needed here.
	func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
		guard gestureRecognizer === navigationBarTapGesture else {
			return true
		}
		// Same parentNavController resolution used in viewDidAppear/
		// configureNavigationBarTapGestureIfNeeded(on:): this is the nav bar the
		// gesture was actually installed on.
		guard let parentNavController = navigationController?.parent as? UINavigationController else {
			return true
		}
		let navigationBar = parentNavController.navigationBar

		let location = touch.location(in: navigationBar)

		let backButtonExclusionWidth: CGFloat = 80
		if location.x < backButtonExclusionWidth {
			return false
		}

		let perButtonWidth: CGFloat = 44
		let rightButtonCount = navigationItem.rightBarButtonItems?.count ?? 0
		let trailingExclusionWidth = CGFloat(rightButtonCount) * perButtonWidth
		if location.x > navigationBar.bounds.width - trailingExclusionWidth {
			return false
		}

		return true
	}

}

// MARK: Private

private extension ArticleViewController {

	func createWebViewController(_ article: Article?, initialScrollPosition: Double? = nil, updateView: Bool = true) -> WebViewController {
		let controller = WebViewController()
		controller.coordinator = coordinator
		controller.onTextReplacementReplacementsApplied = { [weak self] count in
			self?.presentTextReplacementSummaryBanner(replacementCount: count)
		}
		controller.setArticle(article, initialScrollPosition: initialScrollPosition, updateView: updateView)
		return controller
	}

	/// Requires interactiveContentPopGestureRecognizer to fail before the
	/// article pager's own pan gesture is preempted by it, so that when both
	/// paging and back-swipe are enabled, a content-area swipe pages the
	/// article instead of racing to pop it. This is the explicit failure
	/// requirement Apple's iOS 26 UIKit guidance calls for when a view's own
	/// gesture recognizers compete with content-area swipe-back.
	func configureContentPopFailureRequirementIfNeeded(on navigationController: UINavigationController) {
		guard !hasConfiguredContentPopFailureRequirement else { return }
		guard #available(iOS 26, *),
			  let contentPopGesture = navigationController.interactiveContentPopGestureRecognizer,
			  let pagingPanGesture = pageViewController.scrollViewInsidePageControl?.panGestureRecognizer else {
			return
		}
		contentPopGesture.require(toFail: pagingPanGesture)
		hasConfiguredContentPopFailureRequirement = true
	}

	/// Adds the tap-to-hide-bars gesture recognizer directly to the nav bar,
	/// replacing the old titleView-hosted tap zone. No subview is added to the
	/// bar and no private view internals are touched; gestureRecognizer(_:
	/// shouldReceive:) below rejects touches that land in the back-button or
	/// right-bar-button-item bands so taps on those controls still reach them
	/// normally.
	func configureNavigationBarTapGestureIfNeeded(on parentNavController: UINavigationController) {
		guard navigationBarTapGesture == nil else { return }
		let tapGesture = UITapGestureRecognizer(target: self, action: #selector(didTapNavigationBar))
		tapGesture.delegate = self
		parentNavController.navigationBar.addGestureRecognizer(tapGesture)
		navigationBarTapGesture = tapGesture
	}

	/// Takes the tap-to-hide-bars recognizer off the shared navigation bar. viewDidAppear adds it
	/// again, which also covers an interactive back swipe that is cancelled.
	func removeNavigationBarTapGesture() {
		guard let tapGesture = navigationBarTapGesture else { return }
		tapGesture.view?.removeGestureRecognizer(tapGesture)
		navigationBarTapGesture = nil
	}

	/// Restores whatever delegate(s) were installed on the shared navigation
	/// controller's pop gesture recognizer(s) before this screen took them over
	/// in viewDidAppear. Without this, poppableDelegate stays installed after the
	/// article is popped and can end up vetoing gesture recognition elsewhere --
	/// e.g. blocking timeline row taps -- matching upstream's fix.
	func restoreOriginalPopGestureRecognizerDelegates() {
		if let gestureRecognizer = poppableDelegate.navigationController?.interactivePopGestureRecognizer,
			gestureRecognizer.delegate === poppableDelegate {
			gestureRecognizer.delegate = originalPopGestureRecognizerDelegate
		}
		if #available(iOS 26, *) {
			if let contentGestureRecognizer = poppableDelegate.navigationController?.interactiveContentPopGestureRecognizer,
				contentGestureRecognizer.delegate === poppableDelegate {
				contentGestureRecognizer.delegate = originalContentPopGestureRecognizerDelegate
			}
		}
	}

}
