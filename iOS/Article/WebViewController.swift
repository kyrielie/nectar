import AO3Kit
//
//  WebViewController.swift
//  NetNewsWire-iOS
//
//  Created by Maurice Parker on 12/28/19.
//  Copyright © 2019 Ranchero Software. All rights reserved.
//

import UIKit
import SwiftUI
@preconcurrency import WebKit
import RSCore
import RSWeb
import Account
import Articles
import AnnotationsKit
import SafariServices
import MessageUI
import Images
import os
import ArticleTheming
import ErrorLog

struct WebContentTerminationReloadGuard: Sendable {
	let maxReloads: Int
	private(set) var consecutiveReloads: Int = 0

	init(maxReloads: Int = 3) {
		self.maxReloads = max(0, maxReloads)
	}

	mutating func recordTermination() -> Bool {
		guard consecutiveReloads < maxReloads else {
			return false
		}
		consecutiveReloads += 1
		return true
	}

	mutating func reset() {
		consecutiveReloads = 0
	}
}

final class WebViewController: UIViewController {

	static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.kyrielie.nectar", category: "WebViewController")
	static let pageCounterLeadingInset: CGFloat = 44

	private struct MessageName {
		static let imageWasClicked = "imageWasClicked"
		static let imageWasShown = "imageWasShown"
		static let debugLog = "debugLog"
		static let scrollRestoreComplete = "scrollRestoreComplete"
		static let textWasSelected = "textWasSelected"
		static let annotationWasTapped = "annotationWasTapped"
		static let imageDidFailToLoad = "imageDidFailToLoad"
	}

	var topShowBarsView: UIView!
	var bottomShowBarsView: UIView!
	var topShowBarsViewConstraint: NSLayoutConstraint!
	var bottomShowBarsViewConstraint: NSLayoutConstraint!

	// Notch mask and page counter for fullscreen reading (see
	// updateNotchAndPageCounterVisibility for the visibility rules). Unlike
	// topShowBarsView, an invisible tap target moved off-screen in fullscreen,
	// the cover is a persistent mask over the notch itself.
	var notchCoverView: UIView!
	var notchCoverViewHeightConstraint: NSLayoutConstraint!
	var pageCounterLabel: UILabel!
	var readingTimePieIndicatorView: ReadingTimePieIndicatorView!

	// The single authoritative reference to the current webview. Not derived from
	// view.subviews[0], which could return the wrong view if two were ever
	// inserted (see loadWebViewGeneration).
	var webView: PreloadedWebView?

	private lazy var loadingOverlayView: UIView = {
		let container = UIView()
		container.translatesAutoresizingMaskIntoConstraints = false
		container.isUserInteractionEnabled = false
		container.isHidden = true

		let stack = UIStackView(arrangedSubviews: [loadingActivityIndicator, loadingStatusLabel])
		stack.translatesAutoresizingMaskIntoConstraints = false
		stack.axis = .vertical
		stack.alignment = .center
		stack.spacing = 10
		container.addSubview(stack)
		NSLayoutConstraint.activate([
			stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
			stack.centerYAnchor.constraint(equalTo: container.centerYAnchor)
		])
		return container
	}()

	private let loadingActivityIndicator: UIActivityIndicatorView = {
		let indicator = UIActivityIndicatorView(style: .medium)
		indicator.hidesWhenStopped = true
		return indicator
	}()

	private let loadingStatusLabel: UILabel = {
		let label = UILabel()
		label.text = NSLocalizedString("Loading...", comment: "Reader loading overlay label")
		label.font = .preferredFont(forTextStyle: .subheadline)
		label.adjustsFontForContentSizeCategory = true
		return label
	}()

	private var webViewProcessDidTerminate = false
	private var isStartingInitialArticleLoad = false
	private var lastRequestedAO3StubArticleID: String?
	private var lastRequestedAO3StubFetching = false
	private var webContentReloadGuard = WebContentTerminationReloadGuard()
	private var mediaSourceURLs = Set<URL>()

	/// Backing storage for awaitNextPageLoad(), resumed from webView(_:didFinish:).
	/// An array so concurrent awaiters are all resumed rather than one dropped.
	let nextPageLoadContinuations = OSAllocatedUnfairLock<[UUID: CheckedContinuation<Void, Never>]>(initialState: [:])

	// Bumped on every loadWebView() call and captured by each dequeue/ready
	// completion, so a completion arriving after a newer call can detect it is
	// stale and bail out. Closes a race where viewDidLoad's loadWebView
	// (windowScrollY still 0) and setArticle's post-scroll-fetch loadWebView each
	// saw webView == nil and each inserted a webview; which one ended up on top
	// was timing-dependent.
	var loadWebViewGeneration = 0
	lazy var jsBridge = ReaderJSBridge(
		webView: { [weak self] in self?.webView },
		currentArticleID: { [weak self] in self?.article?.articleID },
		currentGeneration: { [weak self] in self?.loadWebViewGeneration ?? 0 }
	)

	lazy var progressCoordinator = ReaderProgressCoordinator(
		jsBridge: jsBridge,
		currentArticle: { [weak self] in self?.article },
		stateSnapshot: { [weak self] in
			guard let self else {
				return ReaderProgressStateSnapshot(
					isRestoringScrollPosition: true,
					isContentProvisional: true,
					hasActiveInitialScrollFetch: true,
					hasCommittedCurrentArticleLoad: false,
					lastRenderedArticleID: nil,
					maxObservedScrollHeight: 0,
					windowScrollY: 0
				)
			}
			return ReaderProgressStateSnapshot(
				isRestoringScrollPosition: self.isRestoringScrollPosition,
				isContentProvisional: self.isContentProvisional,
				hasActiveInitialScrollFetch: self.activeInitialScrollFetchGeneration != nil,
				hasCommittedCurrentArticleLoad: self.hasCommittedCurrentArticleLoad,
				lastRenderedArticleID: self.lastRenderedArticleID,
				maxObservedScrollHeight: self.maxObservedScrollHeight,
				windowScrollY: self.windowScrollY
			)
		},
		updateObservedScroll: { [weak self] scrollY, maxHeight in
			self?.windowScrollY = scrollY
			self?.maxObservedScrollHeight = maxHeight
		},
		updatePageCounterText: { [weak self] text in
			self?.pageCounterLabel.text = text
		},
		markArticleReadFromScroll: { [weak self] in
			self?.coordinator.markCurrentArticleAsReadFromScrollCompletion()
		},
		openExternalLink: { [weak self] url in
			self?.openExternalLink(url)
		}
	)

	lazy var annotationCoordinator: ReaderAnnotationCoordinator = {
		let coordinator = ReaderAnnotationCoordinator(
			jsBridge: jsBridge,
			currentArticle: { [weak self] in self?.article },
			currentGeneration: { [weak self] in self?.loadWebViewGeneration ?? 0 },
			currentWindowScrollY: { [weak self] in self?.windowScrollY ?? 0 },
			pushJumpOrigin: { [weak self] originY in self?.progressCoordinator.pushJumpOrigin(originY) },
			onTextReplacementReplacementsApplied: { [weak self] in self?.onTextReplacementReplacementsApplied }
		)
		coordinator.presentationDelegate = self
		return coordinator
	}()

	lazy var ao3LinkCoordinator: ReaderAO3LinkCoordinator = {
		let coordinator = ReaderAO3LinkCoordinator(
			jsBridge: jsBridge,
			currentArticle: { [weak self] in self?.article }
		)
		coordinator.presentationDelegate = self
		return coordinator
	}()

	lazy var contextMenuInteraction = UIContextMenuInteraction(delegate: self)
	var isFullScreenAvailable: Bool {
		return AppDefaults.shared.articleFullscreenAvailable && traitCollection.userInterfaceIdiom == .phone
	}
	private lazy var articleIconSchemeHandler = ArticleIconSchemeHandler(coordinator: coordinator)
	private lazy var transition = ImageTransition(controller: self)
	private var clickedImageCompletion: (() -> Void)?

	weak var coordinator: SceneCoordinator!

	/// Fired once per successful auto-apply pass (see applyTextReplacementRulesIfNeeded)
	/// with the number of rows written, so ArticleViewController can show the summary
	/// banner. A plain closure, matching the other WebViewController callbacks in
	/// this feature. nil means no banner host, so the pass has no visible summary.
	var onTextReplacementReplacementsApplied: ((Int) -> Void)?

	private(set) var article: Article? {
		didSet {
			// A different work has its own separate prev/next/first state --
			// don't carry over another article's in-flight/error state.
			if article?.articleID != oldValue?.articleID {
				ao3LinkCoordinator.resetSeriesNavState()
			}
		}
	}

	// Diagnostic only (traces duplicate renderPage reports); loadWebViewGeneration gates behavior.
	private var loadWebViewCallCount = 0
	// True from the start of renderPage() until page.html reports
	// (scrollRestoreComplete) that its multi-point scroll restore has settled.
	// While true, scroll samples are noise (WKWebView's native reset to (0,0), or
	// restore attempts before the document reaches final height) and must not be
	// written to windowScrollY or persisted.
	var isRestoringScrollPosition = false

	// True while the rendered content is a not-yet-fetched AO3 stub (see
	// isProvisionalAO3Stub) or a fetched chapter is being swapped in. Scroll
	// samples then don't reflect the real document and must not be recorded as
	// progress or Reading Stats credit; see scrollPositionDidChange.
	var isContentProvisional = false

	// Safety net so scroll saves aren't blocked forever if page.html's completion
	// message never arrives (JS error, print preview, etc.).
	var scrollRestoreFailsafeWorkItem: DispatchWorkItem?

	// Per-load high-water mark of document height. Defense in depth against
	// persisting a sample taken against a shorter-than-final document after
	// isRestoringScrollPosition clears (e.g. a late embed reflow). Reset in renderPage.
	var maxObservedScrollHeight: Double = 0
	private var lastLayoutWidth: CGFloat = 0

	// Set by setArticle before its async scroll-position fetch and cleared just
	// before that Task calls loadWebView. While true, viewDidLoad skips its own
	// loadWebView so the first render uses the restored windowScrollY, instead of
	// rendering at 0 and then re-rendering (where reset suppression could race and
	// save 0 over the real position).
	var activeInitialScrollFetchGeneration: UInt64?
	private var nextInitialScrollFetchGeneration: UInt64 = 0

	/// URL the current page was loaded with (set in renderPage). nil when the article has no
	/// usable base URL. Used to recognise links that only change the fragment (same-document).
	private var renderedDocumentURL: URL?
	private(set) var lastRenderedArticleID: String?
	private(set) var finishedLoadingArticleID: String?
	var didFinishNavigationForCurrentLoad = false
	var didReceiveValidScrollRestoreForCurrentLoad = false

	var hasCommittedCurrentArticleLoad: Bool {
		didFinishNavigationForCurrentLoad || didReceiveValidScrollRestoreForCurrentLoad
	}

	var needsReloadForCurrentArticle: Bool {
		guard let article else { return false }
		if webView == nil || webViewProcessDidTerminate {
			return true
		}
		if lastRenderedArticleID != article.articleID && activeInitialScrollFetchGeneration == nil {
			return true
		}
		return false
	}

	func forceReloadCurrentArticle() {
		guard article != nil, activeInitialScrollFetchGeneration == nil else { return }
		loadWebView(reason: "reloadCurrentArticleIfBlank", replaceExistingWebView: webViewProcessDidTerminate)
	}

	var windowScrollY = 0
	let notificationBannerPresenter = NotificationBannerPresenter()
	deinit {
		resumeAwaitingPageLoads()
	}

	override func viewDidLoad() {
		super.viewDidLoad()

		NotificationCenter.default.addObserver(self, selector: #selector(feedIconDidBecomeAvailable(_:)), name: .feedIconDidBecomeAvailable, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(avatarDidBecomeAvailable(_:)), name: .AvatarDidBecomeAvailable, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(faviconDidBecomeAvailable(_:)), name: .FaviconDidBecomeAvailable, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(currentArticleThemeDidChangeNotification(_:)), name: .CurrentArticleThemeDidChangeNotification, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(articleThemeOverridesDidChangeNotification(_:)), name: .articleThemeOverridesDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(handleSceneDidEnterBackground(_:)), name: UIScene.didEnterBackgroundNotification, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(ao3ChapterFetchDidStart(_:)), name: .ao3ChapterFetchDidStart, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(ao3ChapterFetchDidComplete(_:)), name: .ao3ChapterFetchDidComplete, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(ao3ChapterFetchDidFail(_:)), name: .ao3ChapterFetchDidFail, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(statusesDidChange(_:)), name: .StatusesDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(accountDidDownloadArticles(_:)), name: .AccountDidDownloadArticles, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(highlightPaletteDidChange(_:)), name: .highlightPaletteDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(readingTimeUsageDidChange(_:)), name: .readingTimeUsageDidChange, object: nil)

		// Re-resolve the native colors (webView background, notchCoverView,
		// pageCounterLabel) on an Appearance change while an article is open. The
		// article CSS repaints itself via prefers-color-scheme, but these colors
		// otherwise only re-resolved on the next renderPage.
		observeTraits([.userInterfaceStyle]) { (self: WebViewController, previousTraitCollection: UITraitCollection) in
			guard self.traitCollection.userInterfaceStyle != previousTraitCollection.userInterfaceStyle else {
				return
			}
			self.applyResolvedBackgroundColors()
		}

		// Configure the tap zones
		configureTopShowBarsView()
		configureBottomShowBarsView()
		configureNotchCoverView()
		// Without this, notchCoverView stays hidden (its default) until the first
		// showBars()/hideBars(), which for a freshly paged-in article can land a frame
		// or more after the view is on screen, flashing the bare notch on every page turn.
		//
		// Pass the resolved colors explicitly: renderPage() hasn't run and webView is
		// still nil, so updateNotchAndPageCounterVisibility has nothing to reuse and
		// the cover would show the surrounding chrome instead of the theme background.
		// Reading self.traitCollection is safe here since the view is loaded (see
		// article-color-pipeline.md).
		configureLoadingOverlayView()
		let initialColors = Self.resolvedArticleColors(isDark: traitCollection.userInterfaceStyle == .dark)
		view.backgroundColor = initialColors.background
		applyLoadingOverlayColors(background: initialColors.background, text: initialColors.text)
		updateNotchAndPageCounterVisibility(resolvedBackground: initialColors.background, resolvedText: initialColors.text)
		if article != nil && finishedLoadingArticleID != article?.articleID {
			showLoadingOverlay()
		}

		if activeInitialScrollFetchGeneration == nil && (article != nil || traitCollection.horizontalSizeClass == .regular) {
			loadWebView(reason: "viewDidLoad")
		}
		if isFullScreenAvailable && AppDefaults.shared.logicalArticleFullscreenEnabled {
			updateBottomSafeAreaForFullScreen()
		}
	}

	// Self-heals a cold-launch background inversion. viewDidLoad's initialColors
	// read and applyResolvedBackgroundColors() (from renderPage) both resolve
	// against self's traitCollection, which during state restoration may not have
	// settled: the restored article is pushed from
	// SceneDelegate.scene(_:willConnectTo:options:) before the window is key. A wrong
	// read disagrees with WKWebView's own prefers-color-scheme and nothing corrects
	// it, since observeTraits only fires on a change. Most visible on
	// themes with no explicit body background (e.g. Broadsheet), whose light and
	// dark fallbacks are opposites; see article-color-pipeline.md.
	//
	// viewDidAppear is the first point guaranteed to run with the view on screen in
	// a key window. Re-resolving here is a no-op when the earlier read was right.
	override func viewDidAppear(_ animated: Bool) {
		super.viewDidAppear(animated)
		progressCoordinator.cachedPageCounterDisplayMode = AppDefaults.shared.pageCounterDisplayMode
		applyResolvedBackgroundColors()
	}

	override func viewDidLayoutSubviews() {
		super.viewDidLayoutSubviews()
		if abs(view.bounds.width - lastLayoutWidth) > 0.5 {
			lastLayoutWidth = view.bounds.width
			maxObservedScrollHeight = 0
		}
	}

	// notchCoverView's height is the top safe-area inset. The top inset is no longer
	// cancelled in full-screen reading (matching upstream NetNewsWire), so the page
	// starts directly below the cover at scroll position 0 and themes need no
	// clearance padding. additionalSafeAreaInsets.top is always 0 now; the subtraction
	// is kept as a harmless guard. UIKit also calls this on the first safe-area
	// establishment, so viewDidLoad needs no separate call.
	override func viewSafeAreaInsetsDidChange() {
		super.viewSafeAreaInsetsDidChange()
		let rawTop = view.safeAreaInsets.top - additionalSafeAreaInsets.top
		notchCoverViewHeightConstraint?.constant = rawTop
	}

	override func viewWillDisappear(_ animated: Bool) {
		super.viewWillDisappear(animated)
		// Flush the final scroll position/reading progress before the view goes away.
		// Don't re-enter the JS bridge: performCallsImmediately() only fires the timer
		// early, and scrollPositionDidChange() still does an async evaluateJavaScript,
		// so a fast pop (or the pooled webView being dequeued for the next article)
		// could drop the save or land it on the wrong article. windowScrollY and
		// lastKnownReadingProgress already hold the last confirmed values, so save
		// those synchronously and drop whatever is pending in the queue.
		progressCoordinator.cancelPendingSaves()
		flushLastKnownScrollState()
		// Pause media before dismissal: a playing video can trigger a RELEASE_ASSERT in
		// WebFullScreenManagerProxy on iOS 26 when full-screen entry fires on a stale hierarchy.
		stopWebViewActivity()
		// Stop Reading Stats accruing against this book while the person is elsewhere in the app.
		ReadingStatsTracker.shared.setArticle(nil)
	}

	// MARK: Notifications

	@objc func handleSceneDidEnterBackground(_ notification: Notification) {
		if let scene = notification.object as? UIScene,
		   let myScene = view.window?.windowScene,
		   scene !== myScene {
			return
		}
		flushLastKnownScrollState(useBackgroundTask: true)
		// A share sheet popover on iPad is orphaned if opening another browser
		// backgrounds the app mid-presentation; dismiss it on backgrounding. (#4269)
		if presentedViewController is UIActivityViewController {
			dismiss(animated: false)
		}
	}

	@objc func feedIconDidBecomeAvailable(_ note: Notification) {
		reloadArticleImage()
	}

	@objc func avatarDidBecomeAvailable(_ note: Notification) {
		reloadArticleImage()
	}

	@objc func faviconDidBecomeAvailable(_ note: Notification) {
		reloadArticleImage()
	}

	@objc func currentArticleThemeDidChangeNotification(_ note: Notification) {
		loadWebView(reason: "themeChanged")
	}

	@objc func articleThemeOverridesDidChangeNotification(_ note: Notification) {
		loadWebView(reason: "themeOverridesChanged")
	}

	@objc func ao3ChapterFetchDidComplete(_ note: Notification) {
		guard let fetchedArticleID = note.userInfo?[AO3ChapterFetchUserInfoKey.articleID] as? String,
		      let article, article.articleID == fetchedArticleID, let account = article.account else {
			return
		}
		let generation = loadWebViewGeneration
		Task { @MainActor [weak self] in
			// Re-fetch rather than mutate: Article's stored properties are immutable.
			let refetchedArticles = await account.fetchArticlesAsync(.articleIDs([fetchedArticleID]))
			guard let self,
			      self.loadWebViewGeneration == generation,
			      let refetchedArticle = refetchedArticles.first,
			      self.article?.articleID == fetchedArticleID else {
				return
			}
			let alreadyRenderedSameContent = self.article?.contentHTML == refetchedArticle.contentHTML && refetchedArticle.contentHTML != nil
			self.article = refetchedArticle
			if !alreadyRenderedSameContent {
				// Provisional until scrollRestoreComplete confirms the new content settled.
				self.isContentProvisional = true
				self.loadWebView(reason: "ao3ChapterFetchDidComplete(\(fetchedArticleID))")
			}
			// Also fires when the result was a regression stashed as a pending update;
			// offer the review prompt in that case.
			self.presentPendingContentUpdateAlertIfNeeded()
		}
	}

	/// Re-anchoring's second hook point (the first is ao3ChapterFetchDidComplete).
	/// Any ordinary content update (feed refresh, Ambrosia re-export, a chapter fetch
	/// that didn't trip the regression guard) skips the pending-confirmation UI and
	/// carries no notification of its own. All of them fire AccountDidDownloadArticles,
	/// so this catches them generically.
	///
	/// Re-anchoring itself runs in loadAndRenderAnnotations once loadWebView
	/// re-renders. This only notices that the displayed article's contentHTML changed
	/// and reloads it. Articles not currently open re-anchor the next time they open.
	@objc func accountDidDownloadArticles(_ note: Notification) {
		guard let article, let updatedArticles = note.userInfo?[Account.UserInfoKey.updatedArticles] as? Set<Article>,
		      let updatedArticle = updatedArticles.first(where: { $0.articleID == article.articleID }) else {
			return
		}
		// Under Schema v7 lazy body loading, ArticleChanges from bulk imports can carry
		// metadata-only Article values (isBodyLoaded == false). Only refetch when either
		// a loaded body differs or a metadata-only update signals stored content/new dateModified.
		let shouldRefetch: Bool
		if updatedArticle.isBodyLoaded {
			shouldRefetch = updatedArticle.contentHTML != nil && updatedArticle.contentHTML != article.contentHTML
		} else {
			shouldRefetch = updatedArticle.hasContent || updatedArticle.dateModified != article.dateModified
		}
		guard shouldRefetch else {
			return
		}
		let articleID = article.articleID
		guard let account = article.account else { return }
		let generation = loadWebViewGeneration
		Task { @MainActor [weak self] in
			let refetchedArticles = await account.fetchArticlesAsync(.articleIDs([articleID]))
			guard let self,
			      self.loadWebViewGeneration == generation,
			      let refetchedArticle = refetchedArticles.first,
			      self.article?.articleID == articleID,
			      refetchedArticle.contentHTML != self.article?.contentHTML else {
				return
			}
			self.article = refetchedArticle
			self.loadWebView(reason: "accountDidDownloadArticles(\(articleID))")
		}
	}

	/// The full-screen context menu's toggle actions persist asynchronously, so
	/// rebuilding the menu right after firing them would read `self.article` before
	/// the write lands and show the pre-toggle state. Rebuild from .StatusesDidChange,
	/// which fires once the write is done (as ArticleViewController's toolbar does).
	@objc func statusesDidChange(_ note: Notification) {
		guard let articleIDs = note.userInfo?[Account.UserInfoKey.articleIDs] as? Set<String> else {
			return
		}
		guard let article else {
			return
		}
		if articleIDs.contains(article.articleID) {
			refreshVisibleContextMenu()
			// Push star/love to the page's #nectarState marker; a re-render would lose
			// scroll position and annotation overlays. `restricted` has no live path:
			// it only changes via a chapter fetch, which re-renders.
			webView?.evaluateJavaScript("setNectarState({starred: \(article.status.starred), loved: \(article.status.loved)})")
		}
	}

	@objc func ao3ChapterFetchDidStart(_ note: Notification) {
		guard let fetchedArticleID = note.userInfo?[AO3ChapterFetchUserInfoKey.articleID] as? String,
			  let article,
			  Self.shouldReloadForAO3ChapterFetchStart(
				fetchedArticleID: fetchedArticleID,
				currentArticleID: article.articleID,
				articleHasContent: article.hasContent,
				isStartingInitialArticleLoad: isStartingInitialArticleLoad,
				lastRequestedAO3StubArticleID: lastRequestedAO3StubArticleID,
				lastRequestedAO3StubFetching: lastRequestedAO3StubFetching
			  ) else {
			return
		}
		loadWebView(reason: "ao3ChapterFetchDidStart(\(fetchedArticleID))")
	}

	@objc func ao3ChapterFetchDidFail(_ note: Notification) {
		// The Article itself hasn't changed (contentHTML is left alone on failure), so
		// just re-render; ArticleRenderer reads the failure message from AO3ChapterFetcher.
		guard let fetchedArticleID = note.userInfo?[AO3ChapterFetchUserInfoKey.articleID] as? String,
		      let article, article.articleID == fetchedArticleID else {
			return
		}
		loadWebView(reason: "ao3ChapterFetchDidFail(\(fetchedArticleID))")
	}

	// MARK: API

	/// True for an AO3-sourced or Ambrosia summary-mode article still on a stub
	/// (`contentHTML` nil/empty). Scroll/progress samples are withheld until the
	/// real content swaps in (see ao3ChapterFetchDidComplete).
	static func isProvisionalStub(_ article: Article?) -> Bool {
		guard let article else { return false }
		guard AO3Link.workID(fromBookKey: article.bookKey) != nil || article.ambrosiaContentURL != nil else {
			return false
		}
		return !article.hasContent
	}

	static func isProvisionalAO3Stub(_ article: Article?) -> Bool {
		isProvisionalStub(article)
	}

	/// Returns true when `.ao3ChapterFetchDidStart` should trigger a stub reload.
	/// Skips redundant reloads when `setArticle` is already starting the initial load
	/// or when the last requested load for this stub already rendered the fetching state.
	static func shouldReloadForAO3ChapterFetchStart(
		fetchedArticleID: String,
		currentArticleID: String?,
		articleHasContent: Bool,
		isStartingInitialArticleLoad: Bool,
		lastRequestedAO3StubArticleID: String?,
		lastRequestedAO3StubFetching: Bool
	) -> Bool {
		guard !isStartingInitialArticleLoad,
		      let currentArticleID,
		      currentArticleID == fetchedArticleID,
		      !articleHasContent else {
			return false
		}
		if lastRequestedAO3StubArticleID == fetchedArticleID && lastRequestedAO3StubFetching {
			return false
		}
		return true
	}

	/// Accepts a JS scrollRestoreComplete report only when it matches the active
	/// load generation and reports a positive document height. Rejecting zero-height
	/// reports keeps an empty or failed document from clearing isRestoringScrollPosition
	/// and overwriting windowScrollY with 0.
	static func shouldAcceptScrollRestoreCompletion(
		generation: Int,
		currentGeneration: Int,
		reportedScrollHeight: Double
	) -> Bool {
		generation == currentGeneration && reportedScrollHeight.isFinite && reportedScrollHeight > 0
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
		ReaderProgressCoordinator.shouldFlushScrollState(
			isRestoringScrollPosition: isRestoringScrollPosition,
			isContentProvisional: isContentProvisional,
			hasActiveInitialScrollFetch: hasActiveInitialScrollFetch,
			hasCommittedCurrentArticleLoad: hasCommittedCurrentArticleLoad,
			lastRenderedArticleID: lastRenderedArticleID,
			currentArticleID: currentArticleID,
			maxObservedScrollHeight: maxObservedScrollHeight
		)
	}

	/// Extracts `<video>`, `<audio>`, and `<source>` `src` URLs from article HTML so
	/// tapping controls on an unloaded media element does not open the URL in a browser.
	static func extractMediaSourceURLs(from html: String, baseURL: URL?) -> Set<URL> {
		guard let regex = try? NSRegularExpression(
			pattern: #"<(?:video|audio|source)\b[^>]*\bsrc\s*=\s*(?:"([^"]+)"|'([^']+)')"#,
			options: [.caseInsensitive]
		) else {
			return []
		}
		let nsHTML = html as NSString
		let range = NSRange(location: 0, length: nsHTML.length)
		var urls = Set<URL>()
		for match in regex.matches(in: html, options: [], range: range) {
			let captureRange = match.range(at: 1).location != NSNotFound ? match.range(at: 1) : match.range(at: 2)
			guard captureRange.location != NSNotFound else { continue }
			let raw = nsHTML.substring(with: captureRange).trimmingCharacters(in: .whitespacesAndNewlines)
			guard !raw.isEmpty else { continue }
			if let url = URL(string: raw, relativeTo: baseURL)?.absoluteURL {
				urls.insert(url)
			}
		}
		return urls
	}

	func setArticle(_ article: Article?, initialScrollPosition: Double? = nil, updateView: Bool = true) {
		if article != self.article {
			webContentReloadGuard.reset()
		}
		if article != self.article || webViewProcessDidTerminate {
			webViewProcessDidTerminate = false
			if self.article != nil {
				flushLastKnownScrollState()
			}
			progressCoordinator.resetForArticleChange()
			self.article = article
			finishedLoadingArticleID = nil
			didFinishNavigationForCurrentLoad = false
			didReceiveValidScrollRestoreForCurrentLoad = false
			ReadingStatsTracker.shared.setArticle(article)
			isContentProvisional = Self.isProvisionalAO3Stub(article)
			if updateView {
				guard let article = article, let account = article.account else {
					hideLoadingOverlay(animated: false)
					windowScrollY = 0
					loadWebView(reason: "setArticle(nil)")
					return
				}
				showLoadingOverlay()
				let articleID = article.articleID
				if let initialScrollPosition, article.isBodyLoaded {
					nextInitialScrollFetchGeneration &+= 1
					activeInitialScrollFetchGeneration = nil
					windowScrollY = Int(initialScrollPosition)
					isStartingInitialArticleLoad = true
					AO3ChapterFetcher.shared.fetchIfNeeded(for: article)
					loadWebView(reason: "setArticle(\(articleID)) synchronous restore")
					isStartingInitialArticleLoad = false
					presentPendingContentUpdateAlertIfNeeded()
					return
				}
				// Tell viewDidLoad not to render at windowScrollY == 0 while this
				// fetch is in flight -- see activeInitialScrollFetchGeneration.
				nextInitialScrollFetchGeneration &+= 1
				let fetchGeneration = nextInitialScrollFetchGeneration
				activeInitialScrollFetchGeneration = fetchGeneration
				Task {
					let scrollPosition: Double
					let hydratedArticle: Article
					if !article.isBodyLoaded {
						async let scrollTask = account.fetchScrollPosition(forArticleID: articleID)
						async let articleTask = account.fetchArticlesAsync(.articleIDs([articleID]))
						scrollPosition = await scrollTask
						hydratedArticle = await articleTask.first ?? article
					} else {
						scrollPosition = await account.fetchScrollPosition(forArticleID: articleID)
						hydratedArticle = article
					}
					Self.logger.debug("setArticle: fetched scrollPosition=\(scrollPosition, privacy: .public) for articleID=\(articleID, privacy: .public)")
					// The user may have already navigated elsewhere by the time this
					// resolves; only apply it if we're still the active fetch for the same article.
					guard self.activeInitialScrollFetchGeneration == fetchGeneration, self.article?.articleID == articleID else {
						Self.logger.debug("setArticle: article changed before scrollPosition fetch resolved, discarding for articleID=\(articleID, privacy: .public)")
						if self.activeInitialScrollFetchGeneration == fetchGeneration {
							self.activeInitialScrollFetchGeneration = nil
						}
						return
					}
					self.article = hydratedArticle
					self.isContentProvisional = Self.isProvisionalAO3Stub(hydratedArticle)
					self.windowScrollY = Int(scrollPosition)
					self.activeInitialScrollFetchGeneration = nil
					// Start any on-demand AO3 fetch before the first render so an unfetched
					// stub renders directly in its fetching state without a double-reload flash.
					self.isStartingInitialArticleLoad = true
					AO3ChapterFetcher.shared.fetchIfNeeded(for: hydratedArticle)
					self.loadWebView(reason: "setArticle(\(articleID)) after scroll fetch")
					self.isStartingInitialArticleLoad = false
					// Also offer the pending-update prompt on open, not just after a fresh fetch.
					self.presentPendingContentUpdateAlertIfNeeded()
				}
			}
		}
	}

	func focus() {
		webView?.becomeFirstResponder()
	}

	func canScrollDown() -> Bool {
		guard let webView = webView else { return false }
		return webView.scrollView.contentOffset.y < finalScrollPosition(scrollingUp: false)
	}

	func canScrollUp() -> Bool {
		guard let webView = webView else { return false }
		return webView.scrollView.contentOffset.y > finalScrollPosition(scrollingUp: true)
	}

	private func scrollPage(up scrollingUp: Bool) {
		guard let webView, let windowScene = webView.window?.windowScene else {
			return
		}

		let overlap = 2 * UIFont.systemFont(ofSize: UIFont.systemFontSize).lineHeight * windowScene.screen.scale
		let scrollToY: CGFloat = {
			let scrollDistance = webView.scrollView.layoutMarginsGuide.layoutFrame.height - overlap
			let fullScroll = webView.scrollView.contentOffset.y + (scrollingUp ? -scrollDistance : scrollDistance)
			let final = finalScrollPosition(scrollingUp: scrollingUp)
			return (scrollingUp ? fullScroll > final : fullScroll < final) ? fullScroll : final
		}()

		let convertedPoint = self.view.convert(CGPoint(x: 0, y: 0), to: webView.scrollView)
		let scrollToPoint = CGPoint(x: convertedPoint.x, y: scrollToY)
		webView.scrollView.setContentOffset(scrollToPoint, animated: true)
	}

	func scrollPageDown() {
		scrollPage(up: false)
	}

	func scrollPageUp() {
		scrollPage(up: true)
	}

	func hideClickedImage() {
		webView?.evaluateJavaScript("hideClickedImage();")
	}

	func showClickedImage(completion: @escaping () -> Void) {
		clickedImageCompletion = completion
		webView?.evaluateJavaScript("showClickedImage();")
	}

	func fullReload() {
		loadWebView(reason: "fullReload", replaceExistingWebView: true)
	}

	func stopWebViewActivity() {
		if let webView = webView {
			stopMediaPlayback(webView)
			cancelImageLoad(webView)
		}
	}

	/// Prompt shown when the article has an unresolved pendingUpdateContentHTML (a newer
	/// version that looks smaller). Accepting promotes it to contentHTML, keeping discards
	/// it, both via Account.resolvePendingContentUpdateAsync, which also re-enables the
	/// AO3FetchPolicy.isStale auto-fetch gate.
	func presentPendingContentUpdateAlertIfNeeded() {
		guard let article, article.hasPendingUpdate, let account = article.account else {
			return
		}
		let articleID = article.articleID
		let alert = UIAlertController(
			title: NSLocalizedString("Possible Content Change", comment: "Title"),
			message: NSLocalizedString("A newer version of this work was fetched, but it looks smaller than what's archived -- this can happen on a real edit, or on a deleted/shrunk chapter. Use the new version, or keep what's archived?", comment: "Message"),
			preferredStyle: .alert
		)
		alert.addAction(UIAlertAction(title: NSLocalizedString("Use New Version", comment: "Command"), style: .default) { [weak self] _ in
			self?.resolvePendingContentUpdate(accept: true, account: account, articleID: articleID)
		})
		alert.addAction(UIAlertAction(title: NSLocalizedString("Keep Archived Version", comment: "Command"), style: .default) { [weak self] _ in
			self?.resolvePendingContentUpdate(accept: false, account: account, articleID: articleID)
		})
		alert.addAction(UIAlertAction(title: NSLocalizedString("Later", comment: "Command"), style: .cancel))
		present(alert, animated: true)
	}

	private func resolvePendingContentUpdate(accept: Bool, account: Account, articleID: String) {
		Task {
			await account.resolvePendingContentUpdateAsync(forArticleID: articleID, accept: accept)
			let refetchedArticles = await account.fetchArticlesAsync(.articleIDs([articleID]))
			guard let refetchedArticle = refetchedArticles.first, self.article?.articleID == articleID else {
				return
			}
			self.article = refetchedArticle
			self.loadWebView(reason: "resolvePendingContentUpdate(\(articleID))")
		}
	}

	func showActivityDialog(popOverBarButtonItem: UIBarButtonItem? = nil) {
		guard let url = article?.preferredURL else { return }
		let activityViewController = UIActivityViewController(
			url: url,
			title: article?.title,
			applicationActivities: [
				FindInArticleActivity(),
				OpenInBrowserActivity(),
				ShareAO3SeriesLinkActivity(seriesURL: article?.ao3SeriesURL),
				ShareEPUBActivity(article: article, account: article?.account, presentingViewController: self)
			]
		)
		activityViewController.popoverPresentationController?.barButtonItem = popOverBarButtonItem
		present(activityViewController, animated: true)
	}

	func openInAppBrowser() {
		guard let url = article?.preferredURL else { return }
		InAppLinkRouter.open(url, from: self, mode: .respectSetting, tryUniversalLinks: false)
	}
}

// MARK: WKNavigationDelegate

extension WebViewController: WKNavigationDelegate {

	func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
		webContentReloadGuard.reset()
		didFinishNavigationForCurrentLoad = true
		Self.logger.debug("webView didFinish navigation for articleID=\(self.article?.articleID ?? "nil", privacy: .public)")
		for (index, view) in view.subviews.enumerated() {
			if index != 0, let oldWebView = view as? PreloadedWebView {
				oldWebView.removeFromSuperview()
			}
		}
		hideLoadingOverlay(animated: true)
		annotationCoordinator.initAnnotations()
		annotationCoordinator.applyHighlightPaletteColors()
		let expectedArticleID = self.article?.articleID
		let expectedGeneration = self.loadWebViewGeneration
		Task { [weak self] in
			guard let self else { return }
			await self.annotationCoordinator.loadAndRenderAnnotations()
			await self.annotationCoordinator.applyTextReplacementRulesIfNeeded(showBanner: true)
			guard self.loadWebViewGeneration == expectedGeneration,
			      self.article?.articleID == expectedArticleID else {
				return
			}
			self.finishedLoadingArticleID = expectedArticleID
			self.resumeAwaitingPageLoads()
		}
	}

	func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
		didFinishNavigationForCurrentLoad = false
		hideLoadingOverlay(animated: false)
		Self.logger.debug("webView didFail navigation for articleID=\(self.article?.articleID ?? "nil", privacy: .public) error=\(error.localizedDescription, privacy: .public)")
		resumeAwaitingPageLoads()
	}

	func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
		didFinishNavigationForCurrentLoad = false
		hideLoadingOverlay(animated: false)
		Self.logger.debug("webView didFailProvisionalNavigation for articleID=\(self.article?.articleID ?? "nil", privacy: .public) error=\(error.localizedDescription, privacy: .public)")
		resumeAwaitingPageLoads()
	}

	func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {

		if navigationAction.navigationType != .linkActivated {
			let sourceFrame: WKFrameInfo? = navigationAction.sourceFrame
			if let targetFrame = navigationAction.targetFrame,
			   targetFrame.isMainFrame,
			   let sourceFrame,
			   !sourceFrame.isMainFrame {
				decisionHandler(.cancel)
				return
			}
			decisionHandler(.allow)
			return
		}

		if navigationAction.navigationType == .linkActivated {
			let url = navigationAction.request.url

			// nectar-series: links are app-internal navigation, not what disableArticleLinks
			// guards, so handle them before that early return.
			if url?.scheme == ReaderAO3LinkCoordinator.nectarSeriesScheme {
				decisionHandler(.cancel)
				if let url {
					ao3LinkCoordinator.handleNectarSeriesLink(url)
				}
				return
			}

			if url?.scheme == ReaderAO3LinkCoordinator.nectarAO3FetchScheme {
				decisionHandler(.cancel)
				ao3LinkCoordinator.handleNectarAO3Fetch()
				return
			}

			// Links that only change the fragment (AO3's "more notes" pointer, footnote-style
			// anchors) are navigation inside the article, not what disableArticleLinks guards.
			// WebKit hands them over as absolute URLs equal to the base URL plus a fragment, so
			// without this they would match the http(s) branch below and open the browser.
			if let url, Self.isSameDocumentFragmentNavigation(url: url, documentURL: renderedDocumentURL) {
				decisionHandler(.cancel)
				handleSameDocumentAnchor(url)
				return
			}

			if let url, mediaSourceURLs.contains(url) {
				decisionHandler(.cancel)
				return
			}

			if AppDefaults.shared.disableArticleLinks {
				decisionHandler(.cancel)
				return
			}

			guard let url else {
				decisionHandler(.allow)
				return
			}

			let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
			if components?.scheme == "http" || components?.scheme == "https" {
				decisionHandler(.cancel)
				ao3LinkCoordinator.handleArticleHTTPLinkTap(url)

			} else if components?.scheme == "mailto" {
				decisionHandler(.cancel)

				guard let emailAddress = url.percentEncodedEmailAddress else {
					return
				}

				if UIApplication.shared.canOpenURL(emailAddress) {
					UIApplication.shared.open(emailAddress, options: [.universalLinksOnly: false], completionHandler: nil)
				} else {
					let alert = UIAlertController(title: NSLocalizedString("Error", comment: "Error"), message: NSLocalizedString("This device cannot send emails.", comment: "This device cannot send emails."), preferredStyle: .alert)
					alert.addAction(.init(title: NSLocalizedString("Dismiss", comment: "Dismiss"), style: .cancel, handler: nil))
					self.present(alert, animated: true, completion: nil)
				}
			} else if components?.scheme == "tel" {
				decisionHandler(.cancel)

				if UIApplication.shared.canOpenURL(url) {
					UIApplication.shared.open(url, options: [.universalLinksOnly: false], completionHandler: nil)
				}

			} else {
				decisionHandler(.cancel)
			}
		} else {
			decisionHandler(.allow)
		}
	}

	func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
		webViewProcessDidTerminate = true
		lastRenderedArticleID = nil
		finishedLoadingArticleID = nil
		didFinishNavigationForCurrentLoad = false
		didReceiveValidScrollRestoreForCurrentLoad = false
		if webContentReloadGuard.recordTermination() {
			fullReload()
		} else {
			Self.logger.error("WebViewController: suppressed reload after reaching web content termination cap (articleID=\(self.article?.articleID ?? "nil", privacy: .public))")
		}
	}

}

// MARK: WKUIDelegate

extension WebViewController: WKUIDelegate {

	func webView(_ webView: WKWebView, contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo, completionHandler: @escaping @MainActor @Sendable (UIContextMenuConfiguration?) -> Void) {
		guard let url = elementInfo.linkURL,
			  let menuLink = AO3ArticleLinkImportPolicy.contextMenuLink(for: url, currentArticle: article) else {
			completionHandler(nil)
			return
		}

		// Omit previewProvider so long-pressing an AO3 link does not trigger an
		// unpaced background WebKit preview fetch against AO3.
		switch menuLink {
		case .memberSeries(let entry, let originalURL):
			let anchorArticle = article
			let configuration = UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
				self?.makeAO3MemberSeriesContextMenu(for: entry, url: originalURL, anchorArticle: anchorArticle)
			}
			completionHandler(configuration)

		case .nonMemberSeries(let seriesID, let originalURL):
			let importableLink = AO3ArticleImportableLink.series(id: seriesID, url: originalURL)
			Task { @MainActor [weak self] in
				let existingSeries = await self?.ao3LinkCoordinator.existingSeriesTarget(forSeriesID: seriesID)
				let configuration = UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
					self?.makeAO3LinkContextMenu(for: importableLink, existingSeriesTarget: existingSeries)
				}
				completionHandler(configuration)
			}

		case .work(let workID, let originalURL):
			let importableLink = AO3ArticleImportableLink.work(id: workID, url: originalURL)
			Task { @MainActor [weak self] in
				let existing = await self?.ao3LinkCoordinator.existingArticle(for: importableLink)
				let configuration = UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
					self?.makeAO3LinkContextMenu(for: importableLink, existingArticle: existing)
				}
				completionHandler(configuration)
			}
		}
	}

	func webView(_ webView: WKWebView, contextMenuForElement elementInfo: WKContextMenuElementInfo, willCommitWithAnimator animator: UIContextMenuInteractionCommitAnimating) {
		// An unimplemented WKUIDelegate must be assigned so tapping a link preview
		// launches Safari. elementInfo's link is always nil, so SFSafariViewController
		// isn't an option.
	}

	func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
		// nectar-series: links are never target="_blank", so this shouldn't be reachable;
		// block anyway. Taps are handled only in decidePolicyFor navigationAction.
		if navigationAction.request.url?.scheme == ReaderAO3LinkCoordinator.nectarSeriesScheme {
			return nil
		}

		if AppDefaults.shared.disableArticleLinks {
			return nil
		}

		guard let url = navigationAction.request.url,
		      Self.isAllowedExternalLinkURL(url) else {
			return nil
		}

		ao3LinkCoordinator.handleArticleHTTPLinkTap(url)
		return nil
	}

}

// MARK: WKScriptMessageHandler

extension WebViewController {

	static func isAllowedExternalLinkURL(_ url: URL) -> Bool {
		guard let scheme = url.scheme?.lowercased() else {
			return false
		}
		return scheme == "http" || scheme == "https"
	}
}

extension WebViewController: WKScriptMessageHandler {

	func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
		switch message.name {
		case MessageName.imageWasShown:
			clickedImageCompletion?()
		case MessageName.imageWasClicked:
			imageWasClicked(body: message.body as? String)
		case MessageName.imageDidFailToLoad:
			if let src = message.body as? String, !src.isEmpty {
				ErrorLogNotification.post(
					sourceName: "Reader",
					sourceID: .reader,
					operation: "Loading article image",
					errorMessage: "Failed to load image: \(src)"
				)
			}
		case MessageName.debugLog:
			// Bridges page.html's console output to os.Logger, which console.log doesn't reach.
			Self.logger.debug("page.html: \(message.body as? String ?? "")")
		case MessageName.scrollRestoreComplete:
			guard let body = message.body as? [String: Any],
				  let generation = body["generation"] as? Int,
				  let reportedScrollY = body["scrollY"] as? Int else {
				return
			}
			let reportedScrollHeight = (body["scrollHeight"] as? NSNumber)?.doubleValue ?? 0
			guard Self.shouldAcceptScrollRestoreCompletion(
				generation: generation,
				currentGeneration: loadWebViewGeneration,
				reportedScrollHeight: reportedScrollHeight
			) else {
				Self.logger.debug("scrollRestoreComplete: discarding report, generation=\(generation, privacy: .public) currentGeneration=\(self.loadWebViewGeneration, privacy: .public) scrollHeight=\(reportedScrollHeight, privacy: .public)")
				return
			}
			scrollRestoreFailsafeWorkItem?.cancel()
			didReceiveValidScrollRestoreForCurrentLoad = true
			isRestoringScrollPosition = false
			maxObservedScrollHeight = max(maxObservedScrollHeight, reportedScrollHeight)
			Self.logger.debug("scrollRestoreComplete: settled scrollY=\(reportedScrollY, privacy: .public) scrollHeight=\(reportedScrollHeight, privacy: .public) articleID=\(self.article?.articleID ?? "nil", privacy: .public)")
			// Reconcile with where the page settled (e.g. clamped to max scroll if the
			// article got shorter than the saved position).
			windowScrollY = reportedScrollY
			// Content settled: clear the provisional guard and refresh Reading Stats' snapshot
			// so an AO3 stub-to-chapter swap uses the real word count/tags and restarts the
			// session from the restored position.
			isContentProvisional = Self.isProvisionalAO3Stub(article)
			if let article {
				ReadingStatsTracker.shared.setArticle(article)
			}
		case MessageName.textWasSelected:
			annotationCoordinator.textWasSelected(body: message.body as? [String: Any])
		case MessageName.annotationWasTapped:
			annotationCoordinator.annotationWasTapped(body: message.body as? [String: Any])
		default:
			return
		}
	}

}

// MARK: UIViewControllerTransitioningDelegate

extension WebViewController: UIViewControllerTransitioningDelegate {

	func animationController(forPresented presented: UIViewController, presenting: UIViewController, source: UIViewController) -> UIViewControllerAnimatedTransitioning? {
		transition.presenting = true
		return transition
	}

	func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
		transition.presenting = false
		return transition
	}
}

// MARK: JSON

private struct ImageClickMessage: Codable {
	let x: Float
	let y: Float
	let width: Float
	let height: Float
	let imageTitle: String?
	let imageURL: String
}

// MARK: Private

private extension WebViewController {

	func loadWebView(reason: String, replaceExistingWebView: Bool = false) {
		guard isViewLoaded else {
			Self.logger.debug("loadWebView: skipped, view not loaded yet (reason=\(reason, privacy: .public))")
			return
		}

		loadWebViewCallCount += 1
		loadWebViewGeneration += 1
		lastRequestedAO3StubArticleID = article?.articleID
		if let article, !article.hasContent {
			lastRequestedAO3StubFetching = AO3ChapterFetcher.shared.isFetching(articleID: article.articleID)
		} else {
			lastRequestedAO3StubFetching = false
		}
		let generation = loadWebViewGeneration
		Self.logger.debug("loadWebView: call #\(self.loadWebViewCallCount, privacy: .public) generation=\(generation, privacy: .public) reason=\(reason, privacy: .public) articleID=\(self.article?.articleID ?? "nil", privacy: .public) windowScrollY=\(self.windowScrollY, privacy: .public) reusingExistingWebView=\(!replaceExistingWebView && self.webView != nil, privacy: .public)")

		if !replaceExistingWebView, let webView = webView {
			self.renderPage(webView)
			return
		}

		if replaceExistingWebView, let previousWebView = self.webView {
			detachHandlers(from: previousWebView)
			previousWebView.removeFromSuperview()
			self.webView = nil
		}

		coordinator.webViewProvider.dequeueWebView { [weak self] webView in
			webView.ready { [weak self] in
				guard let self else { return }

				// A newer loadWebView() has started (typically viewDidLoad's call losing the race
				// with setArticle's post-scroll-fetch call): discard this webview rather than
				// insert a second one. The winning generation's completion renders the page.
				guard generation == self.loadWebViewGeneration else {
					Self.logger.debug("loadWebView: discarding stale completion, generation=\(generation, privacy: .public) currentGeneration=\(self.loadWebViewGeneration, privacy: .public) reason=\(reason, privacy: .public)")
					return
				}

				// Remove any older webview (e.g. replaceExistingWebView) so only one is ever in the hierarchy.
				if let previousWebView = self.webView, previousWebView !== webView {
					self.detachHandlers(from: previousWebView)
					previousWebView.removeFromSuperview()
				}

				// Add the webview
				webView.translatesAutoresizingMaskIntoConstraints = false
				self.webView = webView
				self.view.insertSubview(webView, at: 0)
				NSLayoutConstraint.activate([
					self.view.leadingAnchor.constraint(equalTo: webView.leadingAnchor),
					self.view.trailingAnchor.constraint(equalTo: webView.trailingAnchor),
					self.view.topAnchor.constraint(equalTo: webView.topAnchor),
					self.view.bottomAnchor.constraint(equalTo: webView.bottomAnchor)
				])

				// UISplitViewController reports the wrong size to WKWebView, causing horizontal
				// rubberbanding on iPad that interferes with the UIPageViewController swipe.
				webView.scrollView.contentInset = UIEdgeInsets(top: 0, left: -1, bottom: 0, right: 0)

				webView.scrollView.setZoomScale(1.0, animated: false)

				// Tapping the status bar would scrollsToTop and discard the reader's place. The
				// webview is pooled, so this is reasserted on every dequeue, as are the settings below.
				webView.scrollView.scrollsToTop = false

				// updateScrollbarVisibility() reads articleScrollbarVisibility fresh, so a Settings
				// change applies on the next open, and .whenNotFullScreen re-evaluates live in
				// showBars()/hideBars().
				self.updateScrollbarVisibility()

				// Belt-and-suspenders alongside page.html's viewport-meta zoom restriction, which
				// is inconsistent across WKWebView versions/content types.
				webView.scrollView.pinchGestureRecognizer?.isEnabled = false

				self.view.setNeedsLayout()
				self.view.layoutIfNeeded()

				// Configure the webview
				webView.navigationDelegate = self
				webView.uiDelegate = self
				webView.scrollView.delegate = self
				// Reasserted per dequeue (the webview is shared across controllers). Backs
				// buildMenu(with:)'s native-menu "Highlight" action; see PreloadedWebView.swift.
				webView.annotationMenuDelegate = self
				self.configureContextMenuInteraction()

				// Remove possible existing message handlers
				webView.configuration.userContentController.removeScriptMessageHandler(forName: MessageName.imageWasClicked)
				webView.configuration.userContentController.removeScriptMessageHandler(forName: MessageName.imageWasShown)
				webView.configuration.userContentController.removeScriptMessageHandler(forName: MessageName.debugLog)
				webView.configuration.userContentController.removeScriptMessageHandler(forName: MessageName.scrollRestoreComplete)
				webView.configuration.userContentController.removeScriptMessageHandler(forName: MessageName.textWasSelected)
				webView.configuration.userContentController.removeScriptMessageHandler(forName: MessageName.annotationWasTapped)
				webView.configuration.userContentController.removeScriptMessageHandler(forName: MessageName.imageDidFailToLoad)

				// Add handlers
				webView.configuration.userContentController.add(WrapperScriptMessageHandler(self), name: MessageName.imageWasClicked)
				webView.configuration.userContentController.add(WrapperScriptMessageHandler(self), name: MessageName.imageWasShown)
				webView.configuration.userContentController.add(WrapperScriptMessageHandler(self), name: MessageName.debugLog)
				webView.configuration.userContentController.add(WrapperScriptMessageHandler(self), name: MessageName.scrollRestoreComplete)
				webView.configuration.userContentController.add(WrapperScriptMessageHandler(self), name: MessageName.textWasSelected)
				webView.configuration.userContentController.add(WrapperScriptMessageHandler(self), name: MessageName.annotationWasTapped)
				webView.configuration.userContentController.add(WrapperScriptMessageHandler(self), name: MessageName.imageDidFailToLoad)

				self.renderPage(webView)
			}
		}
	}

	func renderPage(_ webView: PreloadedWebView?) {
		guard let webView = webView else { return }

		// New HTML means no selection: clear any tracked rect so a stale one doesn't make
		// isSelectionHighlightable offer "Highlight" with nothing live to resolve against.
		annotationCoordinator.resetSelectionState()
		lastRenderedArticleID = article?.articleID
		finishedLoadingArticleID = nil
		didFinishNavigationForCurrentLoad = false
		didReceiveValidScrollRestoreForCurrentLoad = false

		let theme = ArticleThemesManager.shared.currentTheme
		let rendering: ArticleRenderer.Rendering

		if let article = article {
			rendering = ArticleRenderer.articleHTML(article: article, theme: theme, timelineFeed: coordinator?.timelineFeed)
		} else if activeInitialScrollFetchGeneration != nil {
			rendering = ArticleRenderer.loadingHTML(theme: theme)
		} else {
			rendering = ArticleRenderer.noSelectionHTML(theme: theme)
		}

		Self.logger.debug("renderPage: articleID=\(self.article?.articleID ?? "nil", privacy: .public) windowScrollY=\(self.windowScrollY, privacy: .public) bodyLength=\(rendering.html.count, privacy: .public)")
		// WKWebView fires scrollViewDidScroll with contentOffset reset to (0,0) while
		// committing loadHTMLString, before the scroll-restore script
		// (WebViewConfiguration.installArticleScripts) settles. Without this guard that
		// reset, or a restore attempt sampled before the document reaches final height,
		// overwrites the restored position (the cause of "reopening resets to the top").
		// Discard samples until scrollRestoreComplete arrives; the failsafe below clears
		// it if that message never does.
		isRestoringScrollPosition = true
		maxObservedScrollHeight = 0
		scrollRestoreFailsafeWorkItem?.cancel()
		let failsafeGeneration = loadWebViewGeneration
		let failsafe = DispatchWorkItem { [weak self] in
			guard let self else { return }
			guard self.loadWebViewGeneration == failsafeGeneration, self.hasCommittedCurrentArticleLoad else {
				Self.logger.debug("scrollRestoreComplete: failsafe ignored because load did not commit or was superseded")
				return
			}
			Self.logger.debug("scrollRestoreComplete: failsafe fired after committed load, clearing isRestoringScrollPosition")
			self.isRestoringScrollPosition = false
			self.isContentProvisional = Self.isProvisionalAO3Stub(self.article)
		}
		scrollRestoreFailsafeWorkItem = failsafe
		DispatchQueue.main.asyncAfter(deadline: .now() + 5.0, execute: failsafe)

		var html: String
		do {
			html = try ArticlePageComposer.compose(
				pageHTML: ArticleRenderer.page.html,
				title: rendering.title,
				importStyle: rendering.importStyle,
				style: rendering.style,
				baseURL: rendering.baseURL,
				body: rendering.html,
				lang: ArticlePageComposer.defaultLang
			)
		} catch {
			Self.logger.error("WebViewController: failed to render article template: \(error.localizedDescription, privacy: .public)")
			ErrorLogNotification.post(sourceName: "Reader", sourceID: .reader, operation: "Rendering article template", error: error)
			html = rendering.html
		}
		html = ArticleRenderingSpecialCases.filterHTMLIfNeeded(baseURL: rendering.baseURL, html: html)

		// To debug article HTML/CSS, write `html` to a file (e.g. under AppConfig.dataSubfolder(named: "debug")).

		WebViewConfiguration.addContentBlockingRules(to: webView)
		WebViewConfiguration.installArticleScripts(in: webView, windowScrollY: windowScrollY, generation: loadWebViewGeneration)

		applyResolvedBackgroundColors()

		webViewProcessDidTerminate = false
		let baseURL = rendering.baseURL.isEmpty ? nil : URL(string: rendering.baseURL)
		renderedDocumentURL = baseURL
		mediaSourceURLs = Self.extractMediaSourceURLs(from: rendering.html, baseURL: baseURL)
		webView.loadHTMLString(html, baseURL: baseURL)
	}

	// Resolve the theme's background before loadHTMLString commits, so there is no
	// flash of the default .systemBackground (near-black in dark mode; see
	// PreloadedWebView.init). Precedence: override background, then the theme's
	// background from ArticleThemeColorStore (measured value if cached, else the
	// legacy scanner, whose black/white fallback applies last).
	//
	// Also re-run on its own (no reload) from the observeTraits handler in
	// viewDidLoad, since these native colors otherwise go stale until the next
	// renderPage. See article-color-pipeline.md.
	private func configureLoadingOverlayView() {
		guard loadingOverlayView.superview == nil else { return }
		view.addSubview(loadingOverlayView)
		NSLayoutConstraint.activate([
			loadingOverlayView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
			loadingOverlayView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
			loadingOverlayView.topAnchor.constraint(equalTo: view.topAnchor),
			loadingOverlayView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
		])
	}

	private func applyLoadingOverlayColors(background: UIColor, text: UIColor) {
		loadingOverlayView.backgroundColor = background
		loadingActivityIndicator.color = text.withAlphaComponent(0.75)
		loadingStatusLabel.textColor = text.withAlphaComponent(0.75)
	}

	private func showLoadingOverlay() {
		guard isViewLoaded else { return }
		configureLoadingOverlayView()
		let colors = Self.resolvedArticleColors(isDark: traitCollection.userInterfaceStyle == .dark)
		applyLoadingOverlayColors(background: colors.background, text: colors.text)
		view.bringSubviewToFront(loadingOverlayView)
		loadingOverlayView.alpha = 1
		loadingOverlayView.isHidden = false
		loadingActivityIndicator.startAnimating()
	}

	private func hideLoadingOverlay(animated: Bool) {
		guard !loadingOverlayView.isHidden else { return }
		let finish = {
			self.loadingActivityIndicator.stopAnimating()
			self.loadingOverlayView.isHidden = true
			self.loadingOverlayView.alpha = 1
		}
		if animated {
			UIView.animate(withDuration: 0.16, animations: {
				self.loadingOverlayView.alpha = 0
			}, completion: { _ in
				finish()
			})
		} else {
			finish()
		}
	}

	private func applyResolvedBackgroundColors() {
		// Read isDark from self, not webView: the pooled PreloadedWebView is reused and
		// reattached outside the normal lifecycle, so its traitCollection can lag one
		// trait-change cycle behind. The observeTraits handler has already
		// confirmed self's is fresh. A stale read applies exactly one toggle behind (dark
		// to light shows the dark override, then back shows the light one) until a third
		// toggle resyncs.
		let isDark = Self.isDarkForColorResolution(selfTraitCollection: traitCollection, webViewTraitCollection: webView?.traitCollection ?? traitCollection)
		let colors = Self.resolvedArticleColors(isDark: isDark)

		// Paint the host view and notch cover even before webView is attached so
		// cold-launch restoration never exposes ArticleViewController's systemBackground.
		view.backgroundColor = colors.background
		applyLoadingOverlayColors(background: colors.background, text: colors.text)
		updateNotchAndPageCounterVisibility(resolvedBackground: colors.background, resolvedText: colors.text)

		guard let webView else { return }

		// Pin the web view's own interface style to the same value, so its prefers-color-scheme
		// CSS and the native colors below come from one source instead of the pooled web view's
		// inherited trait (docs/article-color-pipeline.md). Re-applied on every call, so a reused
		// pooled web view is re-pinned.
		webView.overrideUserInterfaceStyle = isDark ? .dark : .light
		webView.backgroundColor = colors.background
		webView.underPageBackgroundColor = colors.background
		webView.scrollView.backgroundColor = colors.background

		// Derive indicatorStyle from the resolved background's luminance. Left at its
		// default it tracks the system trait, so a dark theme in Light Mode (or a light
		// theme in Dark Mode via a per-theme override) got an indicator invisible
		// against its own track.
		webView.scrollView.indicatorStyle = Self.isPerceptuallyDark(colors.background) ? .white : .black

		updateScrollbarVisibility()
	}

	/// Same 0.299/0.587/0.114 luminance weighting as BadgeColorTable.textColor(against:).
	private static func isPerceptuallyDark(_ color: UIColor) -> Bool {
		var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
		color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
		let luminance = (0.299 * red) + (0.587 * green) + (0.114 * blue)
		return luminance <= 0.6
	}

	/// Precedence: override background, then the theme's background from
	/// ArticleThemeColorStore (measured if cached, else the legacy scanner, whose
	/// black/white fallback applies last). Shared by
	/// applyResolvedBackgroundColors() and viewDidLoad's initial notch-cover resolution
	/// (before webView exists) so both agree. Static; the caller supplies isDark from
	/// whichever trait collection is valid at its call site.
	private static func resolvedArticleColors(isDark: Bool) -> (background: UIColor, text: UIColor) {
		return ArticleResolvedColors.current(isDark: isDark)
	}

	func finalScrollPosition(scrollingUp: Bool) -> CGFloat {
		guard let webView = webView else { return 0 }

		if scrollingUp {
			return -webView.scrollView.safeAreaInsets.top
		} else {
			return webView.scrollView.contentSize.height - webView.scrollView.bounds.height + webView.scrollView.safeAreaInsets.bottom
		}
	}

	func reloadArticleImage() {
		guard let article = article else { return }

		var components = URLComponents()
		components.scheme = ArticleRenderer.imageIconScheme
		components.path = article.articleID

		if let imageSrc = components.string,
		   let encoded = try? JSONEncoder().encode(imageSrc),
		   let jsLiteral = String(data: encoded, encoding: .utf8) {
			webView?.evaluateJavaScript("reloadArticleImage(\(jsLiteral))")
		}
	}

	func imageWasClicked(body: String?) {
		guard let webView, let body else { return }

		let data = Data(body.utf8)
		guard let clickMessage = try? JSONDecoder().decode(ImageClickMessage.self, from: data) else {
			return
		}

		guard let imageURL = URL(string: clickMessage.imageURL) else { return }

		Downloader.shared.download(imageURL) { [weak self, weak webView] downloadResponse, error in
			guard let self, let webView, self.webView === webView,
				  let data = downloadResponse.data, error == nil, !data.isEmpty,
				  let image = UIImage(data: data) else {
				return
			}
			self.showFullScreenImage(image: image, clickMessage: clickMessage, webView: webView)
		}
	}

	private func showFullScreenImage(image: UIImage, clickMessage: ImageClickMessage, webView: WKWebView) {

		let y = CGFloat(clickMessage.y) + webView.safeAreaInsets.top
		let rect = CGRect(x: CGFloat(clickMessage.x), y: y, width: CGFloat(clickMessage.width), height: CGFloat(clickMessage.height))
		transition.originFrame = webView.convert(rect, to: nil)

		if navigationController?.navigationBar.isHidden ?? false {
			transition.maskFrame = webView.convert(webView.frame, to: nil)
		} else {
			transition.maskFrame = webView.convert(webView.safeAreaLayoutGuide.layoutFrame, to: nil)
		}

		transition.originImage = image

		coordinator.showFullScreenImage(image: image, imageTitle: clickMessage.imageTitle, transitioningDelegate: self)
	}

	func stopMediaPlayback(_ webView: WKWebView) {
		webView.evaluateJavaScript("stopMediaPlayback();")
	}

	func cancelImageLoad(_ webView: WKWebView) {
		webView.evaluateJavaScript("cancelImageLoad();")
	}

	// Opens an http(s) link via the unified link router (honoring useSystemBrowser).
	func openURL(_ url: URL) {
		InAppLinkRouter.open(url, from: self, mode: .respectSetting, tryUniversalLinks: true)
	}

	/// Routes an in-app link open to the AO3-authenticated browser for AO3 domains, or
	/// SFSafariViewController otherwise. Every in-app "open this URL" path in this file
	/// should call this rather than openURLInSafariViewController(_:) directly.
	func openURLInAppBrowser(_ url: URL) {
		InAppLinkRouter.open(url, from: self, mode: .forceInApp, tryUniversalLinks: false)
	}

	func openURLInSafariViewController(_ url: URL) {
		guard let viewController = SFSafariViewController.safeSafariViewController(url) else {
			return
		}
		present(viewController, animated: true)
	}
}

extension WebViewController {

	/// True when `url` points at a fragment of the document the page was loaded from: same
	/// URL once fragments are removed, and a non-empty fragment on the target. Pure so it can
	/// be unit tested without a web view.
	nonisolated static func isSameDocumentFragmentNavigation(url: URL, documentURL: URL?) -> Bool {
		guard let documentURL,
			  var target = URLComponents(url: url, resolvingAgainstBaseURL: false),
			  var document = URLComponents(url: documentURL, resolvingAgainstBaseURL: false),
			  let fragment = target.fragment, !fragment.isEmpty else {
			return false
		}
		target.fragment = nil
		document.fragment = nil
		return target.string == document.string
	}

	/// Isolates the "which trait collection is authoritative" decision behind
	/// applyResolvedBackgroundColors() as a dependency-free function, so tests can
	/// reproduce the self-vs-webView divergence without a live view hierarchy. Ignores
	/// webViewTraitCollection on purpose; it stays a parameter so call sites show which
	/// value was considered and rejected. Lives in this internal extension, not the
	/// private one, because members of a `private extension` can't be more accessible
	/// than it. `nonisolated` because it touches no actor-isolated state; otherwise it
	/// inherits @MainActor and can't be called from a synchronous test. See
	/// article-color-pipeline.md.
	nonisolated static func isDarkForColorResolution(selfTraitCollection: UITraitCollection, webViewTraitCollection: UITraitCollection) -> Bool {
		return selfTraitCollection.userInterfaceStyle == .dark
	}

}

struct TableOfContentsEntry: Codable, Hashable {
	let tocIndex: Int
	let id: String
	let text: String
	let tagName: String
	/// True for Calibre's "Afterword" closer and a one-shot's repeated title heading. Not
	/// used for book/chapter grouping (tagName does that; see
	/// TableOfContentsViewController.chaptersByBook); currently unread elsewhere.
	let isTocHeading: Bool
}

private struct TableOfContentsResponse: Codable {
	let entries: [TableOfContentsEntry]
	let currentTocIndex: Int
}

extension WebViewController {

	/// Entries are addressed by `tocIndex` (position among all h1/h2.heading/h2.toc-heading
	/// elements in document order), not `id`: anthology content reuses ids (e.g.
	/// "calibre_toc_3") across concatenated books. See main_ios.js's tocNodes()/
	/// getTableOfContents/scrollToHeading.
	///
	/// `currentTocIndex` is the entry nearest the current scroll position (last heading
	/// scrolled past the top edge), computed in the same JS call rather than from
	/// `windowScrollY`. `nil` means above the first heading (e.g. in a preface), so
	/// nothing is highlighted.
	func fetchTableOfContents(completionHandler: @escaping ([TableOfContentsEntry], _ currentTocIndex: Int?) -> Void) {
		webView?.evaluateJavaScript("getTableOfContents(\"e30=\")") { result, error in   // "e30=" == base64("{}")
			if let error {
				Self.logger.error("fetchTableOfContents: getTableOfContents() JS call failed: \(error.localizedDescription, privacy: .public)")
				completionHandler([], nil)
				return
			}
			guard let b64 = result as? String, let data = Data(base64Encoded: b64) else {
				Self.logger.error("fetchTableOfContents: getTableOfContents() returned an unexpected result type or invalid base64")
				completionHandler([], nil)
				return
			}
			guard let response = try? JSONDecoder().decode(TableOfContentsResponse.self, from: data) else {
				Self.logger.error("fetchTableOfContents: failed to decode TableOfContentsResponse from getTableOfContents() result")
				completionHandler([], nil)
				return
			}
			completionHandler(response.entries, response.currentTocIndex == -1 ? nil : response.currentTocIndex)
		}
	}

	/// Opens an http(s) link in the system browser, a universal-link app, or the in-app
	/// browser, per the useSystemBrowser setting.
	func openExternalLink(_ url: URL) {
		InAppLinkRouter.open(url, from: self, mode: .respectSetting, tryUniversalLinks: true)
	}

}

// MARK: - Annotations Forwarding & Presentation

extension WebViewController {

	nonisolated static func textEditBaseParameters(for annotation: Annotation) -> (originalText: String, liveEndOffset: Int) {
		ReaderAnnotationCoordinator.textEditBaseParameters(for: annotation)
	}

	@objc func highlightPaletteDidChange(_ note: Notification) {
		annotationCoordinator.applyHighlightPaletteColors()
	}

	func scrollToAnnotation(annotationID: String) {
		annotationCoordinator.scrollToAnnotation(annotationID: annotationID)
	}

	func revertOrUnwrapAnnotationDOM(_ annotation: Annotation) async {
		await annotationCoordinator.revertOrUnwrapAnnotationDOM(annotation)
	}

	private func detachHandlers(from webView: PreloadedWebView) {
		webView.navigationDelegate = nil
		webView.uiDelegate = nil
		webView.scrollView.delegate = nil
		webView.annotationMenuDelegate = nil
		let userContentController = webView.configuration.userContentController
		userContentController.removeScriptMessageHandler(forName: MessageName.imageWasClicked)
		userContentController.removeScriptMessageHandler(forName: MessageName.imageWasShown)
		userContentController.removeScriptMessageHandler(forName: MessageName.debugLog)
		userContentController.removeScriptMessageHandler(forName: MessageName.scrollRestoreComplete)
		userContentController.removeScriptMessageHandler(forName: MessageName.textWasSelected)
		userContentController.removeScriptMessageHandler(forName: MessageName.annotationWasTapped)
		userContentController.removeScriptMessageHandler(forName: MessageName.imageDidFailToLoad)
	}

	func awaitNextPageLoad(forArticleID articleID: String? = nil) async {
		if let articleID, finishedLoadingArticleID == articleID, !needsReloadForCurrentArticle {
			return
		}
		if Task.isCancelled {
			return
		}
		let waiterID = UUID()
		await withTaskCancellationHandler {
			await withCheckedContinuation { continuation in
				let shouldResumeImmediately = nextPageLoadContinuations.withLock { map -> Bool in
					if Task.isCancelled {
						return true
					}
					map[waiterID] = continuation
					return false
				}
				if shouldResumeImmediately {
					continuation.resume()
				}
			}
		} onCancel: { [weak self] in
			let removed = self?.nextPageLoadContinuations.withLock { $0.removeValue(forKey: waiterID) }
			removed?.resume()
		}
	}

	nonisolated func resumeAwaitingPageLoads() {
		let continuations = nextPageLoadContinuations.withLock { map -> [CheckedContinuation<Void, Never>] in
			let current = Array(map.values)
			map.removeAll()
			return current
		}
		for continuation in continuations {
			continuation.resume()
		}
	}
}

extension WebViewController: ReaderAnnotationPresentationDelegate {

	func convertWebViewRect(_ rect: CGRect) -> CGRect? {
		guard let webView else { return nil }
		let adjustedRect = CGRect(
			x: rect.origin.x,
			y: rect.origin.y + webView.safeAreaInsets.top,
			width: rect.width,
			height: rect.height
		)
		return webView.convert(adjustedRect, to: view)
	}

	func presentHighlightColorPopover(sourceRect: CGRect, onSelectColor: @escaping (Annotation.Color) -> Void) {
		if let existing = presentedViewController {
			guard existing is UIHostingController<HighlightColorPopover> else { return }
			dismiss(animated: false) { [weak self] in
				self?.performPresentHighlightColorPopover(sourceRect: sourceRect, animated: false, onSelectColor: onSelectColor)
			}
			return
		}
		performPresentHighlightColorPopover(sourceRect: sourceRect, animated: true, onSelectColor: onSelectColor)
	}

	private func performPresentHighlightColorPopover(
		sourceRect: CGRect,
		animated: Bool,
		onSelectColor: @escaping (Annotation.Color) -> Void
	) {
		let popover = HighlightColorPopover(
			onSelectColor: { [weak self] color in
				self?.dismiss(animated: true)
				onSelectColor(color)
			}
		)
		let hostingController = UIHostingController(rootView: popover)
		hostingController.modalPresentationStyle = .popover
		hostingController.preferredContentSize = CGSize(width: 144, height: 56)
		if let presentationController = hostingController.popoverPresentationController {
			presentationController.sourceView = view
			presentationController.sourceRect = sourceRect.intersects(view.bounds)
				? sourceRect
				: sourceRect.clamped(toBounds: view.bounds)
			presentationController.permittedArrowDirections = [.up, .down]
			presentationController.delegate = self
		}
		present(hostingController, animated: animated)
	}

	func presentNoteEditor(
		for annotation: Annotation,
		onSave: @escaping (String?, Annotation.Color, String?, Bool) -> Void,
		onDelete: @escaping () -> Void
	) {
		let editorView = AnnotationEditorView(
			annotation: annotation,
			onSave: onSave,
			onDelete: onDelete
		)
		let hostingController = UIHostingController(rootView: editorView)
		if let sheet = hostingController.sheetPresentationController {
			sheet.detents = [.medium(), .large()]
			sheet.prefersGrabberVisible = true
		}
		present(hostingController, animated: true)
	}

	func presentTextEditOverlapAlert() {
		let alert = UIAlertController(
			title: NSLocalizedString("Can't Edit This Text", comment: "Text-edit overlap alert title"),
			message: NSLocalizedString("This text is part of an existing highlight or edit. Remove or resize it first.", comment: "Text-edit overlap alert message"),
			preferredStyle: .alert
		)
		alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "OK button"), style: .default))
		present(alert, animated: true)
	}
}

extension WebViewController: UIPopoverPresentationControllerDelegate {

	func adaptivePresentationStyle(for controller: UIPresentationController) -> UIModalPresentationStyle {
		.none
	}
}

extension WebViewController: PreloadedWebViewAnnotationDelegate {

	var isSelectionHighlightable: Bool {
		annotationCoordinator.isSelectionHighlightable
	}

	func nativeMenuHighlightWasTapped() {
		annotationCoordinator.nativeMenuHighlightWasTapped()
	}

	func nativeMenuReplaceWasTapped() {
		guard let webView, let article else { return }
		let bookKey = article.bookKey
		let workTitle = article.title
		Task { @MainActor [weak self] in
			guard let self else { return }
			let js = "window.getSelection ? window.getSelection().toString() : ''"
			guard let raw = try? await webView.evaluateJavaScript(js) as? String else { return }
			let selectedText = raw.trimmingCharacters(in: .whitespacesAndNewlines)
			guard !selectedText.isEmpty else { return }

			let editorView = TextReplacementRuleEditorSheet(
				initialInput: selectedText,
				showScopePicker: true,
				initialScope: .thisWork,
				onSave: { input, output, scope in
					let defaults = AppDefaults.shared
					switch scope {
					case .thisWork:
						var override = defaults.textReplacementPerWorkOverride
						var table = override.table(forBookKey: bookKey) ?? TextReplacementRuleTable()
						table.rules.append(TextReplacementRule(input: input, output: output))
						override.setTable(table, forBookKey: bookKey, title: workTitle)
						defaults.textReplacementPerWorkOverride = override
						if defaults.textReplacementMode != .off && !defaults.effectiveTextReplacementEnabled(forBookKey: bookKey) {
							defaults.setTextReplacementEnabledForWork(true, bookKey: bookKey)
						}
					case .globalCustom:
						var table = defaults.textReplacementCustomTable
						table.rules.append(TextReplacementRule(input: input, output: output))
						defaults.textReplacementCustomTable = table
					}
				}
			)
			let hostingController = UIHostingController(rootView: editorView)
			hostingController.modalPresentationStyle = .pageSheet
			self.present(hostingController, animated: true)
		}
	}
}

// MARK: - ReaderAO3LinkPresentationDelegate

extension WebViewController: ReaderAO3LinkPresentationDelegate {

	typealias ExistingAO3SeriesTarget = ReaderAO3LinkCoordinator.ExistingAO3SeriesTarget

	var currentTimelineFeed: Feed? {
		coordinator?.timelineFeed as? Feed
	}

	func selectArticleDirectly(_ articleID: String, account: Account) async {
		await coordinator?.selectArticleDirectly(articleID, account: account)
	}

	func selectPreloadedArticle(_ article: Article, account: Account) async {
		await coordinator?.selectArticleDirectly(article.articleID, account: account, preloadedArticle: article)
	}

	func openAO3SeriesTimeline(for entry: ArticleSeriesEntry, article: Article) async {
		await coordinator?.openAO3SeriesTimeline(for: entry, article: article)
	}

	func presentSmartAdd(initialText: String, preferredManualShelf: Feed?) {
		coordinator?.presentSmartAddFromReader(
			initialText: initialText,
			preferredManualShelf: preferredManualShelf,
			from: self
		)
	}

	func presentViewController(_ viewController: UIViewController, animated: Bool) {
		present(viewController, animated: animated)
	}

	func presentShareSheet(for url: URL) {
		let activityViewController = UIActivityViewController(activityItems: [url], applicationActivities: nil)
		activityViewController.popoverPresentationController?.sourceView = view
		activityViewController.popoverPresentationController?.sourceRect = CGRect(
			x: view.bounds.midX,
			y: view.bounds.midY,
			width: 1,
			height: 1
		)
		present(activityViewController, animated: true)
	}

	func showBanner(message: String, style: NotificationBannerStyle, systemImage: String?) {
		notificationBannerPresenter.show(message: message, style: style, systemImage: systemImage, in: view)
	}

	nonisolated static func directImportBannerMessage(
		for link: AO3ArticleImportableLink,
		result: Account.AO3BatchImportResult,
		shelfName: String
	) -> (text: String, isError: Bool) {
		ReaderAO3LinkCoordinator.directImportBannerMessage(for: link, result: result, shelfName: shelfName)
	}

	func makeAO3LinkContextMenu(
		for link: AO3ArticleImportableLink,
		existingArticle: Article? = nil,
		existingSeriesTarget: ExistingAO3SeriesTarget? = nil
	) -> UIMenu {
		ao3LinkCoordinator.makeAO3LinkContextMenu(
			for: link,
			existingArticle: existingArticle,
			existingSeriesTarget: existingSeriesTarget
		)
	}

	func makeAO3MemberSeriesContextMenu(
		for entry: ArticleSeriesEntry,
		url: URL,
		anchorArticle: Article?
	) -> UIMenu {
		ao3LinkCoordinator.makeAO3MemberSeriesContextMenu(for: entry, url: url, anchorArticle: anchorArticle)
	}
}
