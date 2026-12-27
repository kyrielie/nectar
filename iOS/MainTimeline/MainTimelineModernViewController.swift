import AO3Kit
//
//  MainTimelineModernViewController.swift
//  NetNewsWire-iOS
//
//  Created by Stuart Breckenridge on 25/01/2026.
//  Copyright © 2026 Ranchero Software. All rights reserved.
//

import UIKit
import SwiftUI
import SafariServices
import os
import WebKit
import RSCore
import RSWeb
import HTMLMetadata
import Account
import Articles
import ArticlesDatabase
import Images

final class MainTimelineModernViewController: UIViewController, UndoableCommandRunner, SurfacePaletteNavigationBarAware {

	// This screen's large title collapses over a scrolling timeline of
	// cards -- keep the scroll-edge bar transparent so the cards' own color
	// shows through instead of an opaque bar fill (see
	// SurfacePaletteNavigationBarAware's doc comment).
	var wantsTransparentScrollEdgeAppearance: Bool { true }

	// MARK: Private Variables
	var numberOfTextLines = 0
	var iconSize = IconSize.medium
	var tagDisplayMode = TagDisplayMode.compact
	lazy var feedTapGestureRecognizer = UITapGestureRecognizer(target: self, action: #selector(showFeedInspector(_:)))
	lazy var filterButton = UIBarButtonItem(image: Assets.Images.filter, style: .plain, target: self, action: #selector(toggleFilter(_:)))
	lazy var librarySearchFilterButton = UIBarButtonItem(
		image: UIImage(systemName: "slider.horizontal.3"),
		style: .plain,
		target: self,
		action: #selector(editLibrarySearchFilters(_:))
	)
	lazy var saveLibrarySearchButton = UIBarButtonItem(
		image: UIImage(systemName: "bookmark"),
		style: .plain,
		target: self,
		action: #selector(saveCurrentLibrarySearch(_:))
	)
	lazy var nextUnreadButton = UIBarButtonItem(image: Assets.Images.nextUnread, style: .plain, target: self, action: #selector(nextUnread(_:)))
	var dataSource: UICollectionViewDiffableDataSource<Int, Article>?
	var didPushArticleViewController = false
	let notificationBannerPresenter = NotificationBannerPresenter()

	// MARK: - AO3 "load more results" footer (Workstream D)

	weak var ao3LoadMoreFooterView: AO3LoadMoreFooterView?
	var ao3LoadMoreState: AO3LoadMoreFooterView.State = .hidden
	var isAO3LoadMoreInFlight = false
	// Slop so "at the bottom" doesn't require pixel-perfect scrolling.
	let ao3LoadMoreBottomProximityThreshold: CGFloat = 24

	var timelineFeed: SidebarItem? {
		assert(coordinator != nil)
		return coordinator?.timelineFeed
	}

	var showIcons: Bool {
		assert(coordinator != nil)
		return coordinator?.showIcons ?? false
	}

	var currentArticle: Article? {
		assert(coordinator != nil)
		return coordinator?.currentArticle
	}

	var timelineMiddleIndexPath: IndexPath? {
		get {
			coordinator?.timelineMiddleIndexPath
		}
		set {
			coordinator?.timelineMiddleIndexPath = newValue
		}
	}

	var isTimelineViewControllerPending: Bool {
		get {
			coordinator?.isTimelineViewControllerPending ?? false
		}
		set {
			coordinator?.isTimelineViewControllerPending = newValue
		}
	}

	var timelineIconImage: IconImage? {
		assert(coordinator != nil)
		return coordinator?.timelineIconImage
	}

	var timelineDefaultReadFilterType: ReadFilterType {
		return timelineFeed?.defaultReadFilterType ?? .none
	}

	var isReadArticlesFiltered: Bool {
		assert(coordinator != nil)
		return coordinator?.isReadArticlesFiltered ?? false
	}

	var isHidingReadArticles: Bool {
		timelineDefaultReadFilterType == .alwaysRead || isReadArticlesFiltered
	}

	var isTimelineUnreadAvailable: Bool {
		assert(coordinator != nil)
		return coordinator?.isTimelineUnreadAvailable ?? false
	}

	var articles: ArticleArray? {
		assert(coordinator != nil)
		return coordinator?.articles
	}

	lazy var navigationBarTitleLabel: UILabel = {
		let label = UILabel()
		label.font = UIFont.preferredFont(forTextStyle: .subheadline).bold()
		label.isUserInteractionEnabled = true
		label.numberOfLines = 1
		label.textAlignment = .center
		label.adjustsFontForContentSizeCategory = false
		let tap = UITapGestureRecognizer(target: self, action: #selector(showFeedInspector(_:)))
		label.addGestureRecognizer(tap)
		let pointerInteraction = UIPointerInteraction(delegate: nil)
		label.addInteraction(pointerInteraction)
		label.text = " " // Placeholder avoids iOS 26 UINavigationBar crash.
		label.sizeToFit()
		return label
	}()

	lazy var navigationBarSubtitleTitleLabel: UILabel = {
		let label = UILabel()
		label.font = .systemFont(ofSize: 12)
		// textColor is set by applyPaletteTintToCustomTitleViews(_:), called
		// from applySurfacePaletteNavigationBarAppearance() in viewDidLoad
		// before this label is ever shown.
		label.textAlignment = .center
		label.isUserInteractionEnabled = true
		label.adjustsFontForContentSizeCategory = false
		let tap = UITapGestureRecognizer(target: self, action: #selector(showFeedInspector(_:)))
		label.addGestureRecognizer(tap)
		label.text = " " // Placeholder avoids iOS 26 UINavigationBar crash.
		label.sizeToFit()
		return label
	}()

	// MARK: Variables
	weak var coordinator: SceneCoordinator?
	var undoableCommands = [UndoableCommand]()
	override var keyCommands: [UIKeyCommand]? {
		// If the first responder is the WKWebView (PreloadedWebView) we don't want to supply any keyboard
		// commands that the system is looking for by going up the responder chain. They will interfere with
		// the WKWebViews built in hardware keyboard shortcuts, specifically the up and down arrow keys.
		guard let current = UIResponder.currentFirstResponder, !(current is PreloadedWebView) else { return nil }

		return keyboardManager.keyCommands
	}
	override var canBecomeFirstResponder: Bool {
		true
	}

	// MARK: Private Constants
	let searchController = UISearchController(searchResultsController: nil)
	var searchDebounceTask: Task<Void, Never>?
	let keyboardManager = KeyboardManager(type: .timeline)
	static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.kyrielie.nectar", category: "MainTimelineModernViewController")

	// MARK: Constants
	let updateQueue = CoalescingQueue(name: "Timeline Update Queue", interval: 0.5, maxInterval: 1.0)

	// MARK: - IBOutlets
	@IBOutlet var markAllAsReadButton: UIBarButtonItem?
	@IBOutlet var collectionView: UICollectionView?

    override func viewDidLoad() {
        super.viewDidLoad()

		assert(collectionView != nil)
		dataSource = makeDataSource(collectionView!)

		addNotificationObservers()

		assert(dataSource != nil)
		configureCollectionView(dataSource!)
		applyListBackground()
		applySurfacePaletteNavigationBarAppearance()
		applySurfacePaletteBottomToolbarStyle()
		observeTraits([.userInterfaceStyle]) { (self: MainTimelineModernViewController, previousTraitCollection: UITraitCollection) in
			guard self.traitCollection.userInterfaceStyle != previousTraitCollection.userInterfaceStyle else { return }
			self.applyListBackground()
			self.applySurfacePaletteNavigationBarAppearance()
			self.applySurfacePaletteBottomToolbarStyle()
			if let dataSource = self.dataSource {
				dataSource.applySnapshotUsingReloadData(dataSource.snapshot())
			}
		}

		configureSearchController()
		definesPresentationContext = true

		numberOfTextLines = AppDefaults.shared.timelineNumberOfLines
		iconSize = AppDefaults.shared.timelineIconSize
		tagDisplayMode = AppDefaults.shared.timelineTagDisplayMode

		assert(collectionView?.refreshControl != nil)

		configureToolbar()
		resetUI(resetScroll: true)

		// Load the table and then scroll to the saved position if available
		applyChanges(animated: false) {
			if let restoreIndexPath = self.timelineMiddleIndexPath {
				self.collectionView?.scrollToItem(at: restoreIndexPath, at: .centeredVertically, animated: false)
			}
		}

		// Disable swipe back on iPad Mice
		guard let gesture = self.navigationController?.interactivePopGestureRecognizer as? UIPanGestureRecognizer else {
			return
		}
		gesture.allowedScrollTypesMask = []

		navigationItem.title = nil // Don’t let "Timeline" accidentally show
		navigationItem.largeTitleDisplayMode = .never
		navigationItem.titleView = navigationBarTitleLabel
		// Chevron-only back button on the article screen this timeline pushes
		// to. UIKit derives the pushed screen's default back-button label from
		// this screen's navigationItem.title, which we intentionally leave nil
		// above -- but without this, iOS still falls back to a wider default
		// label. A wide label can exceed
		// ArticleViewController.configureNavigationBarTapGestureIfNeeded(on:)'s
		// fixed 80pt back-button exclusion estimate, causing taps meant for the
		// label to be misattributed to the fullscreen-toggle gesture instead.
		navigationItem.backButtonDisplayMode = .minimal
		if #available(iOS 26, *) {
			navigationItem.subtitleView = navigationBarSubtitleTitleLabel
		}
        // Do any additional setup after loading the view.
    }

	override func viewWillAppear(_ animated: Bool) {
		Self.logger.debug("MainTimelineModernViewController: viewWillAppear")

		super.viewWillAppear(animated)
		self.navigationController?.isToolbarHidden = false
		applySurfacePaletteBottomToolbarStyle()

		// If the nav bar is hidden, fade it in to avoid it showing stuff as it is getting laid out
		if navigationController?.navigationBar.isHidden ?? false {
			navigationController?.navigationBar.alpha = 0
		}

		updateNavigationBarTitle(coordinator?.timelineFeed?.nameForDisplay ?? "")
		coordinator?.updateNavigationBarSubtitles(nil)
	}

	override func viewDidAppear(_ animated: Bool) {
		Self.logger.debug("MainTimelineModernViewController: viewDidAppear")

		super.viewDidAppear(true)
		registerGuideAnchors()
		isTimelineViewControllerPending = false
		if navigationController?.navigationBar.alpha == 0 {
			UIView.animate(withDuration: 0.5) {
				self.navigationController?.navigationBar.alpha = 1
			}
		}

		// Deselect only when returning from article navigation
		if coordinator?.isRootSplitCollapsed ?? true, didPushArticleViewController {
			didPushArticleViewController = false
			self.deselectIfNecessary()
		}
	}

	private func registerGuideAnchors() {
		GuideAnchorRegistry.shared.register(.timelineFilter, barButtonItem: filterButton)
		GuideAnchorRegistry.shared.register(.firstTimelineRow) { [weak self] targetView in
			guard let self, let collectionView = self.collectionView, collectionView.window != nil else { return nil }
			if let cell = collectionView.cellForItem(at: IndexPath(item: 0, section: 0)) {
				return cell.convert(cell.bounds, to: targetView)
			}
			let firstVisible = collectionView.indexPathsForVisibleItems
				.sorted()
				.first
				.flatMap { collectionView.cellForItem(at: $0) }
			return firstVisible.map { $0.convert($0.bounds, to: targetView) }
		}
	}

	func deselectIfNecessary() {
		guard traitCollection.userInterfaceIdiom == .phone else {
			return
		}
		guard let coordinator, coordinator.isRootSplitCollapsed else {
			return
		}

		if coordinator.currentArticle != nil {
			if let indexPath = collectionView?.indexPathsForSelectedItems?.first {
				collectionView?.deselectItem(at: indexPath, animated: true)
			}
			coordinator.selectArticle(nil)
		}
	}

	static func shouldRestoreSelection(isTracking: Bool, isDragging: Bool, isDecelerating: Bool) -> Bool {
		!(isTracking || isDragging || isDecelerating)
	}

	func restoreSelectionIfNecessary(adjustScroll: Bool) {
		Self.logger.debug("MainTimelineModernViewController: restoreSelectionIfNecessary")
		guard let collectionView else {
			return
		}
		guard Self.shouldRestoreSelection(
			isTracking: collectionView.isTracking,
			isDragging: collectionView.isDragging,
			isDecelerating: collectionView.isDecelerating
		) else {
			return
		}
		if let article = currentArticle, let dataSource, let indexPath = dataSource.indexPath(for: article) {
			if adjustScroll {
				Self.logger.debug("MainTimelineModernViewController: restoreSelectionIfNecessary selecting item and adjusting scroll")
				collectionView.selectItemAndScrollIfNotVisible(at: indexPath, animations: [])
			} else {
				let indexPaths = collectionView.indexPathsForSelectedItems ?? []
				if !indexPaths.contains(indexPath) {
					Self.logger.debug("MainTimelineModernViewController: restoreSelectionIfNecessary does not contain selected index path")
					collectionView.selectItem(at: indexPath, animated: false, scrollPosition: .centeredVertically)
				}
			}
		}
	}

	/// `applySurfacePaletteNavigationBarAppearance()` sets
	/// `UINavigationBarAppearance.titleTextAttributes`/`largeTitleTextAttributes`,
	/// but this screen's title and subtitle are custom `UILabel`s installed as
	/// `navigationItem.titleView`/`subtitleView` (`navigationBarTitleLabel`/
	/// `navigationBarSubtitleTitleLabel` above) -- a custom titleView bypasses
	/// UINavigationBarAppearance's text-attribute rendering entirely, so
	/// those two labels never picked up `navigationBarTint` from a non-default
	/// SurfacePalette. `tintColor` is nil for `.default` (system palette,
	/// meaning "use the normal dynamic label colors").
	func applyPaletteTintToCustomTitleViews(_ tintColor: UIColor?) {
		navigationBarTitleLabel.textColor = tintColor ?? .label
		navigationBarSubtitleTitleLabel.textColor = tintColor ?? .secondaryLabel
	}

	func updateNavigationBarTitle(_ text: String) {
		navigationItem.title = text
		if let label = navigationItem.titleView as? UILabel {
			label.text = text
			label.isUserInteractionEnabled = ((coordinator?.timelineFeed as? PseudoFeed) == nil)
			label.sizeToFit()
		}
	}

	func updateNavigationBarSubtitle(_ text: String) {
		if #available(iOS 26, *), let label = navigationItem.subtitleView as? UILabel {
			label.text = text
			label.isUserInteractionEnabled = ((coordinator?.timelineFeed as? PseudoFeed) == nil)
			label.sizeToFit()
		}
	}

	func reinitializeArticles(resetScroll: Bool) {
		Self.logger.debug("MainTimelineModernViewController: reinitializeArticles")
		guard isViewLoaded else {
			return
		}
		resetUI(resetScroll: resetScroll)
		restoreSelectionIfNecessary(adjustScroll: false)
	}

	func reloadArticles(animated: Bool) {
		Self.logger.debug("MainTimelineModernViewController: reloadArticles")
		guard isViewLoaded else {
			return
		}
		applyChanges(animated: animated)
	}

	func updateArticleSelection(animations: Animations) {
		Self.logger.debug("MainTimelineModernViewController: updateArticleSelection")
		guard isViewLoaded, let collectionView, let dataSource else {
			return
		}

		if let article = currentArticle,
		   let indexPath = dataSource.indexPath(for: article), let indexPaths = collectionView.indexPathsForSelectedItems {
			if indexPaths.contains(indexPath) {
				return
			}
			collectionView.selectItemAndScrollIfNotVisible(at: indexPath, animations: animations)
		} else {
			collectionView.selectItem(at: nil, animated: animations.contains(.select), scrollPosition: .centeredVertically)
		}

		queueUpdateUI()
	}

	func queueUpdateUI() {
		updateQueue.add(self, #selector(updateUI))
	}

	@objc func updateUI() {
		Self.logger.debug("MainTimelineModernViewController: updateUI")

		updateToolbar()
	}

	func hideSearch(completion: (() -> Void)? = nil) {
		guard let searchController = navigationItem.searchController, searchController.isActive else {
			completion?()
			return
		}
		searchController.isActive = false
		guard let transitionCoordinator = searchController.transitionCoordinator else {
			completion?()
			return
		}
		transitionCoordinator.animate(alongsideTransition: nil) { _ in
			completion?()
		}
	}

	func showSearchAll(query: String? = nil, scope: SearchScope = .global) {
		let scopeIndex = (scope == .global) ? 1 : 0
		navigationItem.searchController?.isActive = true
		navigationItem.searchController?.searchBar.selectedScopeButtonIndex = scopeIndex
		let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
		if !trimmed.isEmpty {
			navigationItem.searchController?.searchBar.text = trimmed
			coordinator?.beginSearching()
			searchArticles(trimmed, scope)
			if trimmed.count >= 3 {
				navigationItem.searchController?.searchBar.resignFirstResponder()
			} else {
				navigationItem.searchController?.searchBar.becomeFirstResponder()
			}
		} else {
			navigationItem.searchController?.searchBar.becomeFirstResponder()
		}
	}

	func focus() {
		Self.logger.debug("MainTimelineModernViewController: focus")
		becomeFirstResponder()
	}

	// MARK: - Reloading

	func queueReloadAvailableCells() {
		updateQueue.add(self, #selector(reloadVisibleCells))
	}

	@objc func reloadVisibleCells() {
		Self.logger.debug("MainTimelineModernViewController: reloadVisibleCells")
		guard isViewLoaded, let collectionView, let dataSource else {
			return
		}
		let indexPaths = collectionView.indexPathsForVisibleItems

		let visibleArticles = indexPaths.compactMap { dataSource.itemIdentifier(for: $0) }
		reloadCells(visibleArticles)
	}

	static func survivingItems(_ articles: [Article], in snapshotIdentifiers: [Article]) -> [Article] {
		let validIDs = Set(snapshotIdentifiers)
		return articles.filter { validIDs.contains($0) }
	}

	/// Excludes newly-read rows that are about to be removed by `SceneCoordinator.statusesDidChange`
	/// (`refreshTimeline` -> `applyChanges(animated: true)`). Reconfiguring those rows with
	/// `animatingDifferences: false` races the animated deletion and causes a visual flash/snap.
	static func articlesToReconfigureOnStatusChange(
		_ visibleUpdatedArticles: [Article],
		statusKey: ArticleStatus.Key?,
		isHidingReadArticles: Bool,
		currentArticleID: String?
	) -> [Article] {
		guard statusKey == .read && isHidingReadArticles else {
			return visibleUpdatedArticles
		}
		return visibleUpdatedArticles.filter { article in
			!article.status.read || article.articleID == currentArticleID
		}
	}

	/// Returns true when a swipe-to-mark-read action will remove the row from the filtered
	/// timeline, so we let UIKit finish closing the swipe drawer before collapsing the row.
	static func shouldDeferSwipeReadToggle(
		articleIsCurrentlyRead: Bool,
		isHidingReadArticles: Bool,
		isCurrentArticle: Bool
	) -> Bool {
		!articleIsCurrentlyRead && isHidingReadArticles && !isCurrentArticle
	}

	func reloadCells(_ articles: [Article]) {
		Self.logger.debug("MainTimelineModernViewController: reloadCells")
		guard !articles.isEmpty, dataSource != nil else {
			return
		}

		DispatchQueue.main.asyncAfter(wallDeadline: .now() + 0.0, execute: { [weak self] in
			guard let self, let dataSource = self.dataSource else {
				return
			}
			var snapshot = dataSource.snapshot()
			let validArticles = Self.survivingItems(articles, in: snapshot.itemIdentifiers)
			guard !validArticles.isEmpty else {
				return
			}
			snapshot.reconfigureItems(validArticles)
			dataSource.apply(snapshot, animatingDifferences: false) { [weak self] in
				self?.restoreSelectionIfNecessary(adjustScroll: false)
			}
		})

	}

	func reconfigureArticles(withIDs articleIDs: Set<String>) {
		guard !articleIDs.isEmpty, let dataSource else { return }
		let matches = dataSource.snapshot().itemIdentifiers.filter { articleIDs.contains($0.articleID) }
		guard !matches.isEmpty else { return }
		reloadCells(matches)
	}

	@objc func refreshAccounts(_ sender: Any) {
		collectionView?.refreshControl?.endRefreshing()

		// This is a hack to make sure that an error dialog doesn't interfere with dismissing the refreshControl.
		// If the error dialog appears too closely to the call to endRefreshing, then the refreshControl never disappears.
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
			appDelegate.manualRefresh(errorHandler: ErrorHandler.present(self))
		}
	}

	// MARK: - Keyboard shortcuts

	@objc func selectNextUp(_ sender: Any?) {
		assert(coordinator != nil)
		coordinator?.selectPrevArticle()
	}

	@objc func selectNextDown(_ sender: Any?) {
		assert(coordinator != nil)
		coordinator?.selectNextArticle()
	}

	@objc func navigateToSidebar(_ sender: Any?) {
		assert(coordinator != nil)
		coordinator?.navigateToFeeds()
	}

	@objc func navigateToDetail(_ sender: Any?) {
		assert(coordinator != nil)
		coordinator?.navigateToDetail()
	}

	@objc func showFeedInspector(_ sender: Any?) {
		assert(coordinator != nil)
		coordinator?.showFeedInspector()
	}

	// MARK: - IBActions

	@objc func openInBrowser(_ sender: Any?) {
		assert(coordinator != nil)
		coordinator?.showBrowserForCurrentArticle()
	}

	@objc func openInAppBrowser(_ sender: Any?) {
		assert(coordinator != nil)
		coordinator?.showInAppBrowser()
	}

	@IBAction func toggleFilter(_ sender: Any) {
		assert(coordinator != nil)
		coordinator?.toggleReadArticlesFilter()
	}

	@objc private func editLibrarySearchFilters(_ sender: Any) {
		guard let smartFeed = coordinator?.timelineFeed as? SmartFeed,
			  let state = smartFeed.librarySearchState else {
			return
		}
		let editingSavedSearch = smartFeed.savedSearchID.flatMap { SavedSearchStore.shared.savedSearch(id: $0) }
		coordinator?.presentLibrarySearch(initialState: state, editingSavedSearch: editingSavedSearch)
	}

	@objc private func saveCurrentLibrarySearch(_ sender: Any?) {
		guard let smartFeed = coordinator?.timelineFeed as? SmartFeed,
			  let state = smartFeed.librarySearchState else {
			return
		}
		let existing = smartFeed.savedSearchID.flatMap { SavedSearchStore.shared.savedSearch(id: $0) }
		let title = existing == nil
			? NSLocalizedString("Save Search", comment: "Save Search alert title")
			: NSLocalizedString("Rename Saved Search", comment: "Rename Saved Search alert title")
		let alert = UIAlertController(
			title: title,
			message: NSLocalizedString("Saved searches appear in the Saved Searches shelf on the main menu.", comment: "Save Search alert message"),
			preferredStyle: .alert
		)
		alert.addTextField { textField in
			textField.placeholder = NSLocalizedString("Name", comment: "Saved search name placeholder")
			textField.text = existing?.name ?? LibrarySearchFeedDelegate.displayTitle(for: state)
			textField.clearButtonMode = .whileEditing
		}
		alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Cancel"), style: .cancel))
		alert.addAction(UIAlertAction(title: NSLocalizedString("Save", comment: "Save"), style: .default) { [weak self] _ in
			guard let self, let coordinator = self.coordinator else { return }
			let rawName = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
			let finalName = rawName.isEmpty ? LibrarySearchFeedDelegate.displayTitle(for: state) : rawName
			let saved = SavedSearch(
				id: existing?.id ?? UUID(),
				name: finalName,
				state: state,
				createdAt: existing?.createdAt ?? Date(),
				updatedAt: Date()
			)
			SavedSearchStore.shared.save(saved)
			coordinator.markExpanded(SavedSearchesController.shared)
			coordinator.rebuildBackingStores()
			let savedItemID = SidebarItemIdentifier.smartFeed("\(LibrarySearchFeedDelegate.savedSearchPrefix)\(saved.id.uuidString)")
			if let node = coordinator.nodeFor(sidebarItemID: savedItemID),
			   let indexPath = coordinator.indexPathFor(node) {
				coordinator.selectSidebarItem(indexPath: indexPath)
			} else {
				coordinator.setTimelineFeed(SmartFeed(delegate: LibrarySearchFeedDelegate(savedSearch: saved)), animated: true)
			}
		})
		present(alert, animated: true)
	}

	private func updateLibrarySearchTitleMenu(for smartFeed: SmartFeed?) {
		guard let smartFeed, let state = smartFeed.librarySearchState else {
			navigationItem.titleMenuProvider = nil
			return
		}
		let isSaved = smartFeed.savedSearchID != nil
		navigationItem.titleMenuProvider = { [weak self] _ in
			var actions: [UIAction] = [
				UIAction(
					title: NSLocalizedString("Edit Search Filters…", comment: "Edit Search Filters menu action"),
					image: UIImage(systemName: "slider.horizontal.3")
				) { [weak self] _ in
					self?.editLibrarySearchFilters(self as Any)
				},
				UIAction(
					title: isSaved
						? NSLocalizedString("Rename Saved Search…", comment: "Rename Saved Search menu action")
						: NSLocalizedString("Save Search…", comment: "Save Search menu action"),
					image: UIImage(systemName: "bookmark")
				) { [weak self] _ in
					self?.saveCurrentLibrarySearch(nil)
				}
			]
			if state.hasActiveFilters {
				actions.append(UIAction(
					title: NSLocalizedString("New Blank Search…", comment: "Reset Search menu action"),
					image: UIImage(systemName: "arrow.counterclockwise"),
					attributes: .destructive
				) { [weak self] _ in
					self?.coordinator?.presentLibrarySearch()
				})
			}
			return UIMenu(children: actions)
		}
	}

	func markAllAsReadInTimeline(_ articlesToMark: [Article]? = nil) {
		assert(coordinator != nil)
		let snapshot = articlesToMark ?? articles ?? []
		coordinator?.markAllAsReadInTimeline(snapshot)
	}

	@IBAction func markAllAsRead(_ sender: Any?) {
		presentMarkAllSheet(sourceType: sender)
	}

	struct MarkAllSheetAction {
		let title: String
		let isEnabled: Bool
		let handler: () -> Void
	}

	static func makeMarkAllSheetActions(
		snapshotArticles: [Article]?,
		markRead: @escaping ([Article]) -> Void,
		markLoved: @escaping ([Article]) -> Void,
		markReadLater: @escaping ([Article]) -> Void
	) -> [MarkAllSheetAction] {
		let capturedArticles = snapshotArticles ?? []
		return [
			MarkAllSheetAction(
				title: NSLocalizedString("Mark All as Read", comment: "Command"),
				isEnabled: snapshotArticles?.canMarkAllAsRead() ?? false,
				handler: { markRead(capturedArticles) }
			),
			MarkAllSheetAction(
				title: NSLocalizedString("Mark All as Loved", comment: "Command"),
				isEnabled: snapshotArticles?.canMarkAllAsLoved() ?? false,
				handler: { markLoved(capturedArticles) }
			),
			MarkAllSheetAction(
				title: NSLocalizedString("Mark All as Read Later", comment: "Command"),
				isEnabled: snapshotArticles?.canMarkAllAsReadLater() ?? false,
				handler: { markReadLater(capturedArticles) }
			)
		]
	}

	func presentMarkAllSheet(sourceType: Any?) {
		let currentArticles = articles

		let actions = Self.makeMarkAllSheetActions(
			snapshotArticles: currentArticles,
			markRead: { [weak self] articlesToMark in
				self?.markAllAsReadInTimeline(articlesToMark)
			},
			markLoved: { [weak self] articlesToMark in
				self?.coordinator?.markAllAsLoved(articlesToMark)
			},
			markReadLater: { [weak self] articlesToMark in
				self?.coordinator?.markAllAsReadLater(articlesToMark)
			}
		)

		let alert = UIAlertController(
			title: NSLocalizedString("Mark All In This Timeline As…", comment: "Mark all sheet title"),
			message: nil,
			preferredStyle: .actionSheet
		)

		for action in actions {
			let alertAction = UIAlertAction(title: action.title, style: .default) { _ in action.handler() }
			alertAction.isEnabled = action.isEnabled
			alert.addAction(alertAction)
		}

		alert.addAction(UIAlertAction(title: NSLocalizedString("Open Settings", comment: "Open Settings button"), style: .default) { [weak self] _ in
			Task { @MainActor in
				self?.coordinator?.showSettings(scrollToArticlesSection: true)
			}
		})

		alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Cancel button"), style: .cancel))

		// iPad popover anchor -- match the existing `MarkAsReadAlertController.alert(sourceType:)`
		// pattern (it accepts UIBarButtonItem/UIView/CGRect via a small protocol) rather than
		// reinventing anchor logic; iPad is supported at functional parity
		// (TARGETED_DEVICE_FAMILY = 1,2; see docs/module-layout.md, "Platform scope"), so every
		// action sheet needs a popover anchor to avoid a crash on iPad.
		if let barButtonItem = sourceType as? UIBarButtonItem {
			alert.popoverPresentationController?.barButtonItem = barButtonItem
		} else if let markAllAsReadButton {
			alert.popoverPresentationController?.barButtonItem = markAllAsReadButton
		} else {
			alert.popoverPresentationController?.sourceView = view
			alert.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
		}

		present(alert, animated: true)
	}

	func confirmAndPerform(title: String, action: @escaping () -> Void) {
		let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
		alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Cancel button"), style: .cancel))
		alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "OK button"), style: .destructive) { _ in action() })
		present(alert, animated: true)
	}

	func rebuildMarkAllAsReadMenu() {
		guard let markAllAsReadButton, let currentArticles = articles else {
			markAllAsReadButton?.menu = nil
			return
		}

		let candidates: [(canPerform: Bool, title: String, confirmTitle: String, perform: (ArticleArray) -> Void)] = [
			(currentArticles.anyArticleIsReadAndCanMarkUnread(),
			 NSLocalizedString("Mark All as Unread", comment: "Command"),
			 NSLocalizedString("Mark All as Unread?", comment: "Confirm title"),
			 { [weak self] articles in self?.coordinator?.markAllAsUnread(articles) }),
			(currentArticles.canMarkAllAsUnloved(),
			 NSLocalizedString("Remove All from Loved", comment: "Command"),
			 NSLocalizedString("Remove All from Loved?", comment: "Confirm title"),
			 { [weak self] articles in self?.coordinator?.markAllAsUnloved(articles) }),
			(currentArticles.canMarkAllAsNotReadLater(),
			 NSLocalizedString("Remove All from Read Later", comment: "Command"),
			 NSLocalizedString("Remove All from Read Later?", comment: "Confirm title"),
			 { [weak self] articles in self?.coordinator?.markAllAsNotReadLater(articles) })
		]

		let inverseActions: [UIAction] = candidates.compactMap { candidate in
			guard candidate.canPerform else { return nil }
			return UIAction(title: candidate.title) { [weak self] _ in
				self?.confirmAndPerform(title: candidate.confirmTitle) {
					guard let self, let articles = self.articles else { return }
					candidate.perform(articles)
				}
			}
		}

		markAllAsReadButton.menu = inverseActions.isEmpty ? nil : UIMenu(title: "", children: inverseActions)
	}

	@IBAction func nextUnread(_ sender: Any) {
		assert(coordinator != nil)
		coordinator?.selectNextUnread()
	}

    /*
    // MARK: - Navigation

    // In a storyboard-based application, you will often want to do a little preparation before navigation
    override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
        // Get the new view controller using segue.destination.
        // Pass the selected object to the new view controller.
    }
    */

}

// MARK: - UICollectionViewDelegate

extension MainTimelineModernViewController: UICollectionViewDelegate {
	// Re-derives the AO3 "load more" footer's visibility on every scroll
	// tick -- see applyAO3LoadMoreFooterVisibility's doc comment. Cheap:
	// no work happens unless ao3LoadMoreState != .hidden (non-AO3-search
	// feeds bail out immediately).
	func scrollViewDidScroll(_ scrollView: UIScrollView) {
		applyAO3LoadMoreFooterVisibility()
	}

	func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
		becomeFirstResponder()
		if let dataSource {
			let article = dataSource.itemIdentifier(for: indexPath)
			coordinator?.selectArticle(article, animations: [.scroll, .select, .navigation])
		}
	}

		private func workInfoAction(_ article: Article) -> UIAction {
		UIAction(
			title: NSLocalizedString("Work Info", comment: "Timeline context menu: open work info"),
			image: UIImage(systemName: "info.circle")
		) { [weak self] _ in
			guard let self else { return }
			self.coordinator?.presentWorkInfo(for: article, from: self)
		}
	}

	func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
		guard let firstIndex = indexPaths.first, let dataSource, let article = dataSource.itemIdentifier(for: firstIndex) else { return nil }

		return UIContextMenuConfiguration(identifier: firstIndex.row as NSCopying, previewProvider: nil, actionProvider: { [weak self] _ in

			guard let self = self else { return nil }

			var menuElements = [UIMenuElement]()

			var workActions = [UIMenuElement]()
			workActions.append(self.workInfoAction(article))
			if let seriesMenu = self.viewSeriesMenuElement(article) {
				workActions.append(seriesMenu)
			}
			if let action = self.checkForUpdatesAction(article) {
				workActions.append(action)
			}
			if let shelfElement = self.manualShelfMenuElement(for: article) {
				workActions.append(shelfElement)
			}
			if let action = self.discloseFeedAction(article) {
				workActions.append(action)
			}
			if !workActions.isEmpty {
				menuElements.append(UIMenu(title: "", options: .displayInline, children: workActions))
			}

			var externalActions = [UIMenuElement]()
			if let action = self.openInBrowserAction(article) {
				externalActions.append(action)
			}
			if let action = self.shareAction(article, indexPath: firstIndex) {
				externalActions.append(action)
			}
			if !externalActions.isEmpty {
				menuElements.append(UIMenu(title: "", options: .displayInline, children: externalActions))
			}

			return UIMenu(title: "", children: menuElements)

		})
	}

	func collectionView(_ collectionView: UICollectionView, contextMenuConfiguration configuration: UIContextMenuConfiguration, highlightPreviewForItemAt indexPath: IndexPath) -> UITargetedPreview? {
		guard let row = configuration.identifier as? Int,
			  let cell = collectionView.cellForItem(at: IndexPath(row: row, section: 0)),
			  cell.window != nil else {
			return nil
		}

		let previewView = cell.contentView
		var bounds = previewView.bounds
		let parameters = UIPreviewParameters()
		parameters.backgroundColor = cell.isSelected ? cell.backgroundConfiguration?.backgroundColor : Assets.Colors.listBackground(for: traitCollection)
		if let insets = cell.backgroundConfiguration?.backgroundInsets {
			bounds = bounds.inset(by: UIEdgeInsets(top: insets.top,
												   left: -insets.leading - 4,
												   bottom: insets.bottom,
												   right: -insets.trailing - 4))
		}
		parameters.visiblePath = UIBezierPath(roundedRect: bounds,
											  cornerRadius: 20)
		return UITargetedPreview(view: cell, parameters: parameters)
	}

	func collectionView(_ collectionView: UICollectionView, contextMenuConfiguration configuration: UIContextMenuConfiguration, dismissalPreviewForItemAt indexPath: IndexPath) -> UITargetedPreview? {
		guard let row = configuration.identifier as? Int,
			  let cell = collectionView.cellForItem(at: IndexPath(row: row, section: 0)),
			  cell.window != nil else {
			return nil
		}

		let previewView = cell.contentView
		var bounds = previewView.bounds
		let parameters = UIPreviewParameters()
		parameters.backgroundColor = cell.isSelected ? cell.backgroundConfiguration?.backgroundColor : Assets.Colors.listBackground(for: traitCollection)
		if let insets = cell.backgroundConfiguration?.backgroundInsets {
			bounds = bounds.inset(by: UIEdgeInsets(top: insets.top,
												   left: -insets.leading - 4,
												   bottom: insets.bottom,
												   right: -insets.trailing - 4))
		}
		parameters.visiblePath = UIBezierPath(roundedRect: bounds,
											  cornerRadius: 20)
		return UITargetedPreview(view: cell, parameters: parameters)
	}

}

// MARK: Internal Extension API
extension MainTimelineModernViewController {

	func addNotificationObservers() {
		NotificationCenter.default.addObserver(self, selector: #selector(unreadCountDidChange(_:)), name: .UnreadCountDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(statusesDidChange(_:)), name: .StatusesDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(readingProgressDidChange(_:)), name: .ReadingProgressDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(feedIconDidBecomeAvailable(_:)), name: .feedIconDidBecomeAvailable, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(avatarDidBecomeAvailable(_:)), name: .AvatarDidBecomeAvailable, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(faviconDidBecomeAvailable(_:)), name: .FaviconDidBecomeAvailable, object: nil)

		// TODO: fix this temporary hack, which will probably require refactoring image handling.
		// We want to know when to possibly reconfigure our cells with a new image, and we don’t
		// always know when an image is available — but watching the .htmlMetadataAvailable Notification
		// lets us know that it’s time to request an image.
		NotificationCenter.default.addObserver(self, selector: #selector(faviconDidBecomeAvailable(_:)), name: .htmlMetadataAvailable, object: nil)

		NotificationCenter.default.addObserver(self, selector: #selector(timelineIconSizeDidChange(_:)), name: .timelineIconSizeDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(timelineNumberOfLinesDidChange(_:)), name: .timelineNumberOfLinesDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(timelineTagDisplayModeDidChange(_:)), name: .timelineTagDisplayModeDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(timelineIndicatorsDidChange(_:)), name: .timelineIndicatorsDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(badgeColorModeDidChange(_:)), name: .badgeColorModeDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(accentColorDidChange(_:)), name: .accentColorDidChange, object: nil)
		// Bug fix: this collection view's background was never set from
		// Assets.Colors.listBackground(for:) at all -- it stayed the plain
		// system background regardless of SurfacePalette, which is why a
		// non-default palette (e.g. Slate) never colored the timeline. See
		// MainFeedCollectionViewController's applyListBackground()/
		// surfaceTintDidChange(_:), the working reference this mirrors.
		NotificationCenter.default.addObserver(self, selector: #selector(surfaceTintDidChange(_:)), name: .surfaceTintDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(statsVisibilityDidChange(_:)), name: .statsVisibilityDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(contentSizeCategoryDidChange), name: UIContentSizeCategory.didChangeNotification, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(displayNameDidChange), name: .DisplayNameDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(willEnterForeground(_:)), name: UIApplication.willEnterForegroundNotification, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(handleLowMemory(_:)), name: .lowMemory, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(handleLowMemory(_:)), name: .appDidGoToBackground, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(fullTextSearchSettingDidChange(_:)), name: .fullTextSearchSettingDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(ao3KudosDidSucceed(_:)), name: .ao3KudosDidSucceed, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(ao3KudosDidFail(_:)), name: .ao3KudosDidFail, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(ao3UpdateCheckDidFinish(_:)), name: .ao3UpdateCheckDidFinish, object: nil)
	}

	func configureSearchController() {
		// Setup the Search Controller
		searchController.delegate = self
		searchController.searchResultsUpdater = self
		searchController.obscuresBackgroundDuringPresentation = false
		searchController.searchBar.delegate = self
		updateSearchBarPlaceholder()
		searchController.searchBar.scopeButtonTitles = [
			NSLocalizedString("Here", comment: "Here"),
			NSLocalizedString("All Works", comment: "All Articles")
		]
		searchController.searchBar.barTintColor = .clear
		searchController.searchBar.scopeBarBackgroundImage = UIImage()
		searchController.searchBar.autocapitalizationType = .none
		navigationItem.searchController = searchController

		if traitCollection.userInterfaceIdiom == .pad {
			searchController.searchBar.selectedScopeButtonIndex = 1
			if #available(iOS 26, *) {
				navigationItem.searchBarPlacementAllowsExternalIntegration = true
			}
		}
	}

	private func updateSearchBarPlaceholder() {
		if FullTextSearchPreference.isEnabled {
			searchController.searchBar.placeholder = NSLocalizedString("Search Works", comment: "Search Articles")
		} else {
			searchController.searchBar.placeholder = NSLocalizedString("Search Titles & Summaries", comment: "Search titles and summaries when full-text search is off")
		}
	}

	@objc private func fullTextSearchSettingDidChange(_ note: Notification) {
		updateSearchBarPlaceholder()
	}

	@objc private func ao3UpdateCheckDidFinish(_ note: Notification) {
		guard view.window != nil,
		      presentedViewController == nil,
		      navigationController?.topViewController === self,
		      let isExplicit = note.userInfo?[AO3ChapterFetchUserInfoKey.isExplicit] as? Bool, isExplicit,
		      let articleID = note.userInfo?[AO3ChapterFetchUserInfoKey.articleID] as? String,
		      let outcome = note.userInfo?[AO3ChapterFetchUserInfoKey.outcome] as? AO3UpdateCheckOutcome else {
			return
		}
		// Avoid duplicating the banner on iPad split view when the open reader already handles it.
		if coordinator?.currentArticle?.articleID == articleID,
		   coordinator?.currentArticleViewController?.view.window != nil {
			return
		}
		let message = AO3UpdateCheckMessaging.message(for: outcome)
		let isError = AO3UpdateCheckMessaging.isError(outcome)
		if isError {
			Haptics.notification(.warning)
		} else if case .upToDate = outcome {
			Haptics.selection()
		} else {
			Haptics.notification(.success)
		}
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
		      navigationController?.topViewController === self else {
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
		      navigationController?.topViewController === self else {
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

	func configureCollectionView(_ dataSource: UICollectionViewDiffableDataSource<Int, Article>) {
		var config = UICollectionLayoutListConfiguration(appearance: .plain)
		config.showsSeparators = false
		config.headerMode = .none
		// Always set, not conditional on the current feed -- the footer
		// registered below (see makeDataSource's supplementaryViewProvider)
		// decides for itself whether to render "load more" content or
		// collapse to zero height, based on whether coordinator?.timelineFeed
		// is an AO3 search-results feed. See AO3LoadMoreFooterView.
		config.footerMode = .supplementary
		config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
			guard let self else {
				return nil
			}
			guard let article = dataSource.itemIdentifier(for: indexPath) else { return nil }
			var actions = [UIContextualAction]()

			// Set up the read-later action
			let starTitle = article.status.starred ?
				NSLocalizedString("Unsave", comment: "Remove from Read Later") :
				NSLocalizedString("Read Later", comment: "Read Later")

			let starAction = UIContextualAction(style: .normal, title: starTitle) { [weak self] _, _, completion in
				let announcement = article.status.starred ?
					NSLocalizedString("Removed from Read Later", comment: "Accessibility announcement") :
					NSLocalizedString("Added to Read Later", comment: "Read Later")
				UIAccessibility.post(notification: .announcement, argument: announcement)

				self?.toggleStar(article)
				completion(true)
			}

			starAction.image = article.status.starred ? Assets.Images.starOpen : Assets.Images.starClosed
			starAction.backgroundColor = Assets.Colors.star

			// Set up the love / kudos action
			let loveTitle = article.status.loved ?
				NSLocalizedString("Unlove", comment: "Remove from Loved") :
				NSLocalizedString("Love", comment: "Add to Loved")

			let loveAction = UIContextualAction(style: .normal, title: loveTitle) { [weak self] _, _, completion in
				let announcement = article.status.loved ?
					NSLocalizedString("Removed from Loved", comment: "Accessibility announcement") :
					NSLocalizedString("Added to Loved", comment: "Accessibility announcement")
				UIAccessibility.post(notification: .announcement, argument: announcement)

				self?.coordinator?.toggleLoved(article)
				completion(true)
			}

			loveAction.image = article.status.loved ? Assets.Images.heartOpen : Assets.Images.heartClosed
			loveAction.backgroundColor = Assets.Colors.iconColor(\.loved, fallback: .systemRed)

			actions.append(starAction)
			actions.append(loveAction)

			let config = UISwipeActionsConfiguration(actions: actions)
			config.performsFirstActionWithFullSwipe = true

			return config
		}
		config.leadingSwipeActionsConfigurationProvider = { [weak self] indexPath in
			guard let self else {
				return nil
			}
			guard let article = dataSource.itemIdentifier(for: indexPath) else { return nil }
			guard !article.status.read || article.isAvailableToMarkUnread else { return nil }
			var actions = [UIContextualAction]()

			// Set up the read action
			let readTitle = article.status.read ?
				NSLocalizedString("Mark as Unread", comment: "Command") :
				NSLocalizedString("Mark as Read", comment: "Command")

			let readAction = UIContextualAction(style: .normal, title: readTitle) { [weak self] _, _, completion in

				// Post the accessibility announcement immediately so VoiceOver
				// doesn't lag behind user actions.
				let announcement = article.status.read ?
					NSLocalizedString("Marked as Unread", comment: "Accessibility announcement") :
					NSLocalizedString("Marked as Read", comment: "Accessibility announcement")
				UIAccessibility.post(notification: .announcement, argument: announcement)

				let shouldDefer = self.map {
					Self.shouldDeferSwipeReadToggle(
						articleIsCurrentlyRead: article.status.read,
						isHidingReadArticles: $0.isHidingReadArticles,
						isCurrentArticle: $0.currentArticle?.articleID == article.articleID
					)
				} ?? false
				completion(true)
				if shouldDefer {
					DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
						self?.toggleRead(article)
					}
				} else {
					self?.toggleRead(article)
				}
			}

			readAction.image = article.status.read ? Assets.Images.circleClosed : Assets.Images.circleOpen
			readAction.backgroundColor = Assets.Colors.primaryAccent
			actions.append(readAction)

			let config = UISwipeActionsConfiguration(actions: actions)
			config.performsFirstActionWithFullSwipe = true
			return config
		}

		collectionView?.refreshControl = UIRefreshControl()
		collectionView?.refreshControl?.addTarget(self, action: #selector(refreshAccounts(_:)), for: .valueChanged)
		collectionView?.contentInsetAdjustmentBehavior = .automatic

		let layout = UICollectionViewCompositionalLayout { _, layoutEnvironment in
			let listConfig = config

			let section = NSCollectionLayoutSection.list(using: listConfig, layoutEnvironment: layoutEnvironment)

			/// Note to future self: apply insets that affect cell width
			/// calculations (leading swipe actions with sidebar visible)
			section.contentInsets = NSDirectionalEdgeInsets(
				top: 0,
				leading: layoutEnvironment.container.contentInsets.leading, // Sidebar width
				bottom: 0,
				trailing: 0
			)

			return section
		}
		layout.configuration.contentInsetsReference = .safeArea
		collectionView?.collectionViewLayout = layout
	}

	func makeDataSource(_ collectionView: UICollectionView) -> UICollectionViewDiffableDataSource<Int, Article> {
		collectionView.register(MainTimelineCell.self, forCellWithReuseIdentifier: MainTimelineCell.reuseIdentifier)

		let footerRegistration = UICollectionView.SupplementaryRegistration<AO3LoadMoreFooterView>(elementKind: UICollectionView.elementKindSectionFooter) { [weak self] footerView, _, _ in
			self?.ao3LoadMoreFooterView = footerView
			footerView.onLoadMoreTapped = { [weak self] in
				self?.loadMoreAO3SearchResults()
			}
			self?.updateAO3LoadMoreFooter()
		}

		let dataSource: UICollectionViewDiffableDataSource<Int, Article> =
			MainTimelineCollectionViewDataSource(collectionView: collectionView, cellProvider: { [weak self] collectionView, indexPath, article in
				guard let self else {
					return nil
				}
				let cell = collectionView.dequeueReusableCell(withReuseIdentifier: MainTimelineCell.reuseIdentifier, for: indexPath) as! MainTimelineCell
				cell.cellData = self.configure(article: article)
				return cell
			})
		dataSource.supplementaryViewProvider = { collectionView2, _, indexPath in
			collectionView2.dequeueConfiguredReusableSupplementary(using: footerRegistration, for: indexPath)
		}

		return dataSource
	}

	@discardableResult
	func configure(article: Article) -> MainTimelineCellData {
		let iconImage = iconImageFor(article)
		let showFeedNames = coordinator?.showFeedNames ?? ShowFeedName.none
		let showIcon = showIcons && iconImage != nil
		let searchSnippet = (coordinator?.timelineFeed as? SmartFeed)?.searchSnippetsByBookKey[article.bookKey]
		let shelfKey = AppDefaults.shelfKey(for: coordinator?.timelineFeed)
		let isLastOpened = shelfKey.flatMap { AppDefaults.shared.lastOpenedArticleID(forShelfKey: $0) } == article.articleID
		let cellData = MainTimelineCellData(article: article, showFeedName: showFeedNames, feedName: ArticleFeedNaming.displayName(for: article, timelineFeed: coordinator?.timelineFeed), byline: article.byline(), iconImage: iconImage, showIcon: showIcon, numberOfLines: numberOfTextLines, iconSize: iconSize, tagDisplayMode: tagDisplayMode, searchSnippet: searchSnippet, isLastOpened: isLastOpened)
		return cellData
	}

	func iconImageFor(_ article: Article) -> IconImage? {
		if !showIcons {
			return nil
		}
		return article.iconImage()
	}

	func searchArticles(_ searchString: String, _ searchScope: SearchScope) {
		assert(coordinator != nil)
		coordinator?.searchArticles(searchString, searchScope)
	}

	private func presentSeriesOmnibusExport(for seriesDelegate: AO3SeriesFeedDelegate) {
		let account = AccountManager.shared.existingAccount(accountID: seriesDelegate.accountID)
		let sheet = SeriesOmnibusExportSheet(
			seriesName: seriesDelegate.seriesName,
			ao3SeriesID: seriesDelegate.ao3SeriesID,
			preferredFeedID: seriesDelegate.preferredFeedID ?? "",
			account: account
		)
		let hosting = UIHostingController(rootView: sheet)
		present(hosting, animated: true)
	}

	func configureToolbar() {
		if traitCollection.userInterfaceIdiom == .phone {
			if #available(iOS 26, *) {
				if let markAllAsRead = toolbarItems?.first {
					toolbarItems = [
						markAllAsRead,
						.flexibleSpace(),
						navigationItem.searchBarPlacementBarButtonItem,
						.flexibleSpace(),
						nextUnreadButton
					]
				}
			} else {
				// Remove storyboard placeholder flex spaces so rebuildToolbarItems starts clean.
				if let markAllAsRead = toolbarItems?.first {
					toolbarItems = [markAllAsRead]
				}
			}
		}
	}

	func resetUI(resetScroll: Bool) {
		let smartFeed = coordinator?.timelineFeed as? SmartFeed
		let isLibrarySearch = smartFeed?.librarySearchState != nil
		let seriesDelegate = smartFeed?.ao3SeriesDelegate
		let shouldShowFilterButton = (seriesDelegate == nil) && (coordinator?.shouldShowFilterButton() ?? false)

		var rightItems = [UIBarButtonItem]()
		if let seriesDelegate {
			let exportItem = UIBarButtonItem(
				image: UIImage(systemName: "books.vertical"),
				primaryAction: UIAction(title: NSLocalizedString("Export Omnibus", comment: "Export Series Omnibus")) { [weak self] _ in
					self?.presentSeriesOmnibusExport(for: seriesDelegate)
				}
			)
			exportItem.accessibilityLabel = NSLocalizedString("Export Series Omnibus", comment: "Export Series Omnibus")
			rightItems.append(exportItem)
		}
		if shouldShowFilterButton {
			rightItems.append(filterButton)
		}
		if isLibrarySearch {
			if smartFeed?.savedSearchID == nil {
				saveLibrarySearchButton.tintColor = Assets.Colors.primaryAccent
				saveLibrarySearchButton.accLabelText = NSLocalizedString("Save Search", comment: "Save Search")
				rightItems.append(saveLibrarySearchButton)
			} else {
				librarySearchFilterButton.tintColor = Assets.Colors.primaryAccent
				librarySearchFilterButton.accLabelText = NSLocalizedString("Edit Search Filters", comment: "Edit Search Filters")
				rightItems.append(librarySearchFilterButton)
			}
		}
		navigationItem.rightBarButtonItems = rightItems.isEmpty ? nil : rightItems
		updateLibrarySearchTitleMenu(for: isLibrarySearch ? smartFeed : nil)

		if isReadArticlesFiltered {
			filterButton.tintColor = Assets.Colors.primaryAccent
			filterButton.accLabelText = NSLocalizedString("Selected - Filter Read Works", comment: "Selected - Filter Read Articles")
		} else {
			if AppDefaults.shared.toolbarStyle == .tinted {
				filterButton.tintColor = Assets.Colors.navigationBarTint(for: traitCollection) ?? .label
			} else {
				filterButton.tintColor = .label
			}
			filterButton.accLabelText = NSLocalizedString("Filter Read Works", comment: "Filter Read Articles")
		}

		collectionView?.selectItem(at: nil, animated: false, scrollPosition: .top)

		if resetScroll {
			if let dataSource {
				let snapshot = dataSource.snapshot()
				if snapshot.sectionIdentifiers.count > 0 && snapshot.itemIdentifiers(inSection: 0).count > 0 {
					// collectionView.selectItem(at: IndexPath(item: 0, section: 0), animated: false, scrollPosition: .top)
				}
			}
		}

		updateToolbar()
	}

	func updateToolbar() {
		markAllAsReadButton?.isEnabled = true
		rebuildMarkAllAsReadMenu()
		nextUnreadButton.isEnabled = coordinator?.isNextUnreadAvailable ?? false
		if #unavailable(iOS 26) {
			rebuildToolbarItems()
		}
	}

	/// Rebuilds toolbar items from scratch based on current state.
	func rebuildToolbarItems() {
		guard let markAllAsReadButton else {
			return
		}

		var items = [UIBarButtonItem]()
		items.append(markAllAsReadButton)

		items.append(.flexibleSpace())
		items.append(nextUnreadButton)

		setToolbarItems(items, animated: false)
	}

	func applyChanges(animated: Bool, completion: (() -> Void)? = nil) {
		Self.logger.debug("MainTimelineModernViewController: applyChanges")
		guard let dataSource else {
			return
		}

		var snapshot = NSDiffableDataSourceSnapshot<Int, Article>()
		snapshot.appendSections([0])
		snapshot.appendItems(articles ?? ArticleArray(), toSection: 0)

		dataSource.apply(snapshot, animatingDifferences: animated) { [weak self] in
			self?.restoreSelectionIfNecessary(adjustScroll: false)
			// Re-derive footer visibility/state on every snapshot apply --
			// this fires on ordinary article updates as well as on a feed
			// switch (traced here rather than assumed -- verified against
			// where updateUI() vs applyChanges actually gets called when
			// timelineFeed changes). A feed
			// switch always ends in an applyChanges call (the new feed's
			// articles are re-fetched and re-applied), so this is the
			// single reliable hook rather than duplicating the check in
			// updateUI() too.
			self?.updateAO3LoadMoreFooter()
			completion?()
		}
	}

}
