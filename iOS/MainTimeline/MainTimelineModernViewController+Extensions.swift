//
//  MainTimelineModernViewController+Extensions.swift
//  Nectar
//

import AO3Kit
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
import Images

// MARK: - AO3 "load more results" footer (Workstream D)

extension MainTimelineModernViewController {

	/// Recomputes the footer's visibility/content for the current
	/// `coordinator?.timelineFeed`. Called from `applyChanges`'s
	/// completion, which fires on every article-list reload -- including a
	/// feed switch, since switching feeds always ends in a fresh
	/// `applyChanges` call for the new feed's articles.
	func updateAO3LoadMoreFooter() {
		guard let feed = timelineFeed as? Feed, feed.isAO3SearchResultsFeed else {
			ao3LoadMoreState = .hidden
			ao3LoadMoreFooterView?.state = .hidden
			return
		}

		if isAO3LoadMoreInFlight {
			ao3LoadMoreState = .loading
		} else if ao3LoadMoreState == .hidden {
			// First time this footer is shown for this feed this session --
			// hasNextPage isn't persisted (see AO3SearchResultsPaginator's
			// own doc comment on why), so default to the enabled
			// "Load more results" state rather than guessing "no more".
			ao3LoadMoreState = .loadMore
		}
		applyAO3LoadMoreFooterVisibility()
	}

	/// Withholds the footer's real state (loadMore/loading/noMoreResults/
	/// error) from the footer view itself until the collection view is
	/// actually scrolled to (or within
	/// ao3LoadMoreBottomProximityThreshold of) its own bottom. The footer
	/// is a genuine in-flow section footer, not a floating overlay -- on a
	/// results page short enough to fit on screen without scrolling, it
	/// would otherwise render immediately below the last card with
	/// nothing to scroll past, reachable (and easy to tap by accident)
	/// before the user has actually gotten to the end of the list. This
	/// is called both from updateAO3LoadMoreFooter (state changes) and
	/// from scrollViewDidScroll (position changes), since either can flip
	/// whether the real state should be showing.
	func applyAO3LoadMoreFooterVisibility() {
		guard ao3LoadMoreState != .hidden else {
			ao3LoadMoreFooterView?.state = .hidden
			return
		}
		ao3LoadMoreFooterView?.state = isCollectionViewScrolledNearBottom ? ao3LoadMoreState : .hidden
	}

	var isCollectionViewScrolledNearBottom: Bool {
		guard let collectionView else { return false }
		let bottomEdge = collectionView.contentOffset.y + collectionView.bounds.height - collectionView.adjustedContentInset.bottom
		return bottomEdge >= collectionView.contentSize.height - ao3LoadMoreBottomProximityThreshold
	}

	func loadMoreAO3SearchResults() {
		guard let feed = timelineFeed as? Feed, let account = feed.account, !isAO3LoadMoreInFlight else {
			return
		}

		isAO3LoadMoreInFlight = true
		ao3LoadMoreState = .loading
		ao3LoadMoreFooterView?.state = .loading

		Task { @MainActor [weak self] in
			guard let self else { return }
			let outcome = await AO3SearchResultsPaginator.loadNextPage(for: feed, account: account)
			self.isAO3LoadMoreInFlight = false
			guard (self.timelineFeed as? Feed) === feed else { return }

			switch outcome {
			case .loaded(_, let hasNextPage):
				self.ao3LoadMoreState = hasNextPage ? .loadMore : .noMoreResults
			case .noResults:
				self.ao3LoadMoreState = .noMoreResults
			case .cloudflareChallenge(let challengedURL):
				// Opt-in prompt (Workstream C), same as the add-feed flow --
				// never presents the WKWebView automatically.
				self.presentAO3LoadMoreVerificationPrompt(challengedURL: challengedURL, feed: feed, account: account)
				self.ao3LoadMoreState = .error(AO3FetchFailure.challenge.localizedMessage)
			case .registrationRequired, .rateLimited, .notSignedIn, .filtersNotApplied:
				if let failure = outcome.failure {
					self.ao3LoadMoreState = .error(failure.localizedMessage)
				}
			}
			self.ao3LoadMoreFooterView?.state = self.ao3LoadMoreState
		}
	}

	func presentAO3LoadMoreVerificationPrompt(challengedURL: URL, feed: Feed, account: Account) {
		let alert = UIAlertController(
			title: NSLocalizedString("AO3 Needs Verification", comment: "AO3 Cloudflare challenge prompt title"),
			message: NSLocalizedString("AO3 needs you to verify you're not a bot before more results can load. Verify now?", comment: "AO3 Cloudflare challenge prompt message"),
			preferredStyle: .alert
		)
		alert.addAction(UIAlertAction(title: NSLocalizedString("Not Now", comment: "Decline AO3 verification"), style: .cancel))
		alert.addAction(UIAlertAction(title: NSLocalizedString("Verify", comment: "Accept AO3 verification"), style: .default) { [weak self] _ in
			guard let self else { return }
			self.isAO3LoadMoreInFlight = true
			self.ao3LoadMoreState = .loading
			self.ao3LoadMoreFooterView?.state = .loading
			Task { @MainActor in
				let coordinator = AO3SearchResultsFetchCoordinator()
				let nextPage = AO3SearchResultsPaginator.nextPageToFetch(fetchedPages: feed.ao3SearchFetchedPages ?? [])
				let outcome = await coordinator.presentSolverAndRetry(challengedURL: challengedURL, feedURL: feed.url, feed: feed, account: account, advancePageTo: nextPage, updatesFeedName: false, presentingViewController: self)
				self.isAO3LoadMoreInFlight = false
				guard (self.timelineFeed as? Feed) === feed else { return }
				switch outcome {
				case .imported(_, let hasNextPage, _):
					self.ao3LoadMoreState = hasNextPage ? .loadMore : .noMoreResults
				case .noResults:
					self.ao3LoadMoreState = .noMoreResults
				case .needsVerification, .cancelled:
					self.ao3LoadMoreState = .loadMore
				case .failed(let failure):
					self.ao3LoadMoreState = .error(failure.localizedMessage)
				}
				self.ao3LoadMoreFooterView?.state = self.ao3LoadMoreState
			}
		})
		present(alert, animated: true)
	}
}

/// Footer states: hidden (non-AO3-search feed), "Load more results"
/// (enabled -- hasNextPage true or unknown, since hasNextPage isn't
/// persisted across relaunches), spinner (fetch in flight), "No more
/// results" (disabled, last outcome had hasNextPage false or .noResults),
/// error (reuses the same message strings
/// LocalAccountRefresher.fetchAndImportAO3SearchResults already produces
/// for rate-limit/registration/Cloudflare, deliberately reusing that copy
/// rather than writing new strings for the same underlying failures).
final class AO3LoadMoreFooterView: UICollectionReusableView {

	enum State: Equatable {
		case hidden
		case loadMore
		case loading
		case noMoreResults
		case error(String)
	}

	var onLoadMoreTapped: (() -> Void)?

	var state: State = .hidden {
		didSet {
			guard state != oldValue else { return }
			configure(for: state)
		}
	}

	let label = UILabel()
	let spinner = UIActivityIndicatorView(style: .medium)
	let button = UIButton(type: .system)

	override init(frame: CGRect) {
		super.init(frame: frame)

		label.font = .preferredFont(forTextStyle: .footnote)
		label.textColor = .secondaryLabel
		label.textAlignment = .center

		button.setTitle(NSLocalizedString("Load more results", comment: "AO3 load more results button"), for: .normal)
		button.addTarget(self, action: #selector(tapped), for: .touchUpInside)

		spinner.hidesWhenStopped = true

		for view in [label, spinner, button] {
			view.translatesAutoresizingMaskIntoConstraints = false
			addSubview(view)
			NSLayoutConstraint.activate([
				view.centerXAnchor.constraint(equalTo: centerXAnchor),
				view.centerYAnchor.constraint(equalTo: centerYAnchor),
				view.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 8),
				view.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -8)
			])
		}

		configure(for: .hidden)
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	@objc private func tapped() {
		onLoadMoreTapped?()
	}

	func configure(for state: State) {
		label.isHidden = true
		spinner.stopAnimating()
		button.isHidden = true

		switch state {
		case .hidden:
			break
		case .loadMore:
			button.isHidden = false
			button.isEnabled = true
		case .loading:
			spinner.startAnimating()
		case .noMoreResults:
			label.isHidden = false
			label.text = NSLocalizedString("No more results", comment: "AO3 load more: no more results")
		case .error(let message):
			label.isHidden = false
			label.text = message
		}

		invalidateIntrinsicContentSize()
	}

	override var intrinsicContentSize: CGSize {
		state == .hidden ? .zero : CGSize(width: UIView.noIntrinsicMetric, height: 44)
	}
}

extension MainTimelineModernViewController {
	@objc dynamic func unreadCountDidChange(_ notification: Notification) {
		Self.logger.debug("MainTimelineModernViewController: unreadCountDidChange")
		queueUpdateUI()
	}

	@objc func statusesDidChange(_ note: Notification) {
		Self.logger.debug("MainTimelineModernViewController: statusesDidChange")

		guard isViewLoaded, let collectionView, let dataSource else {
			return
		}
		guard let articleIDs = note.userInfo?[Account.UserInfoKey.articleIDs] as? Set<String>, !articleIDs.isEmpty else {
			return
		}
		let indexPaths = collectionView.indexPathsForVisibleItems
		if indexPaths.count == 0 {
			return
		}

		let statusKey = note.userInfo?[Account.UserInfoKey.statusKey] as? ArticleStatus.Key
		let visibleArticles = indexPaths.compactMap { dataSource.itemIdentifier(for: $0) }
		let visibleUpdatedArticles = visibleArticles.filter { articleIDs.contains($0.articleID) }
		let articlesToReconfigure = Self.articlesToReconfigureOnStatusChange(
			visibleUpdatedArticles,
			statusKey: statusKey,
			isHidingReadArticles: isHidingReadArticles,
			currentArticleID: currentArticle?.articleID
		)
		reloadCells(articlesToReconfigure)
	}

	// Reading progress is saved on every scroll tick (throttled upstream in
	// WebViewController), so this goes through the coalescing updateQueue rather than
	// reloading synchronously the way statusesDidChange does for infrequent read/starred
	// changes -- reloading a cell on every tick while the user is actively scrolling the
	// currently-open article would be wasteful.
	@objc func readingProgressDidChange(_ note: Notification) {
		guard isViewLoaded, let dataSource, let collectionView else {
			return
		}
		guard let articleIDs = note.userInfo?[Account.UserInfoKey.articleIDs] as? Set<String>, !articleIDs.isEmpty else {
			return
		}
		let indexPaths = collectionView.indexPathsForVisibleItems
		guard !indexPaths.isEmpty else {
			return
		}
		let visibleArticles = indexPaths.compactMap { dataSource.itemIdentifier(for: $0) }
		guard visibleArticles.contains(where: { articleIDs.contains($0.articleID) }) else {
			return
		}
		queueReloadAvailableCells()
	}

	@objc func feedIconDidBecomeAvailable(_ note: Notification) {
		Self.logger.debug("MainTimelineModernViewController: feedIconDidBecomeAvailable")

		guard isViewLoaded else {
			return
		}
		queueReloadAvailableCells()
	}

	@objc func avatarDidBecomeAvailable(_ note: Notification) {
		Self.logger.debug("MainTimelineModernViewController: avatarDidBecomeAvailable")

		guard isViewLoaded else {
			return
		}
		queueReloadAvailableCells()
	}

	@objc func faviconDidBecomeAvailable(_ note: Notification) {
		Self.logger.debug("MainTimelineModernViewController: faviconDidBecomeAvailable")

		guard isViewLoaded else {
			return
		}
		queueReloadAvailableCells()
	}

	@objc func timelineIconSizeDidChange(_ note: Notification) {
		Self.logger.debug("MainTimelineModernViewController: timelineIconSizeDidChange")
		if iconSize != AppDefaults.shared.timelineIconSize {
			iconSize = AppDefaults.shared.timelineIconSize
			reloadVisibleCells()
		}
	}

	@objc func timelineNumberOfLinesDidChange(_ note: Notification) {
		Self.logger.debug("MainTimelineModernViewController: timelineNumberOfLinesDidChange")
		if numberOfTextLines != AppDefaults.shared.timelineNumberOfLines {
			numberOfTextLines = AppDefaults.shared.timelineNumberOfLines
			reloadVisibleCells()
		}
	}

	@objc func timelineTagDisplayModeDidChange(_ note: Notification) {
		Self.logger.debug("MainTimelineModernViewController: timelineTagDisplayModeDidChange")
		if tagDisplayMode != AppDefaults.shared.timelineTagDisplayMode {
			tagDisplayMode = AppDefaults.shared.timelineTagDisplayMode
			reloadVisibleCells()
		}
	}

	@objc func timelineIndicatorsDidChange(_ note: Notification) {
		Self.logger.debug("MainTimelineModernViewController: timelineIndicatorsDidChange")
		reloadVisibleCells()
	}

	@objc func badgeColorModeDidChange(_ note: Notification) {
		Self.logger.debug("MainTimelineModernViewController: badgeColorModeDidChange")
		if let dataSource {
			dataSource.applySnapshotUsingReloadData(dataSource.snapshot())
		}
	}

	@objc func accentColorDidChange(_ note: Notification) {
		Self.logger.debug("MainTimelineModernViewController: accentColorDidChange")
		if let dataSource {
			dataSource.applySnapshotUsingReloadData(dataSource.snapshot())
		}
		applySurfacePaletteNavigationBarAppearance()
		applySurfacePaletteBottomToolbarStyle()
		if isReadArticlesFiltered {
			filterButton.tintColor = Assets.Colors.primaryAccent
		}
		if (coordinator?.timelineFeed as? SmartFeed)?.librarySearchState != nil {
			librarySearchFilterButton.tintColor = Assets.Colors.primaryAccent
		}
	}

	@objc func surfaceTintDidChange(_ note: Notification) {
		Self.logger.debug("MainTimelineModernViewController: surfaceTintDidChange")
		applyListBackground()
		applySurfacePaletteNavigationBarAppearance()
		applySurfacePaletteBottomToolbarStyle()
		// Rows paint their own settingsCellBackground fill in the default
		// (non-selected/non-preview) state -- see
		// MainTimelineCell.updateConfiguration(using:) -- so a palette
		// change requires repainting the rows too, not just the container.
		reloadVisibleCells()
	}

	func applyListBackground() {
		collectionView?.backgroundColor = Assets.Colors.listBackground(for: traitCollection)
	}

	@objc func statsVisibilityDidChange(_ note: Notification) {
		Self.logger.debug("MainTimelineModernViewController: statsVisibilityDidChange")
		// Same shape as badgeColorModeDidChange: MainTimelineCellData reads
		// AppDefaults.shared.statsVisible fresh on each init, so there's no
		// local cached value to compare here. reloadVisibleCells() is the
		// same call timelineTagDisplayModeDidChange uses above, which also
		// changes row count/height, so it's already known to handle layout
		// invalidation correctly, not just a repaint.
		reloadVisibleCells()
	}

	@objc func contentSizeCategoryDidChange(_ note: Notification) {
		Self.logger.debug("MainTimelineModernViewController: contentSizeCategoryDidChange")
		reloadVisibleCells()
	}

	@objc func displayNameDidChange(_ note: Notification) {
		Self.logger.debug("MainTimelineModernViewController: displayNameDidChange")
		updateNavigationBarTitle(timelineFeed?.nameForDisplay ?? "")
	}

	@objc func willEnterForeground(_ note: Notification) {
		Self.logger.debug("MainTimelineModernViewController: willEnterForeground")
		queueUpdateUI()
	}

	@objc func handleLowMemory(_ note: Notification) {
		emptyTextSizerCaches()
	}

	func emptyTextSizerCaches() {
		MultilineUILabelSizer.emptyCache()
		SingleLineUILabelSizer.emptyCache()
	}

	@objc func scrollPositionDidChange() {
		Self.logger.debug("MainTimelineModernViewController: scrollPositionDidChange")
		timelineMiddleIndexPath = collectionView?.middleVisibleRow()
	}

}

extension MainTimelineModernViewController: UISearchControllerDelegate {

	func willPresentSearchController(_ searchController: UISearchController) {
		coordinator?.beginSearching()
		searchController.searchBar.showsScopeBar = true
	}

	func willDismissSearchController(_ searchController: UISearchController) {
		searchDebounceTask?.cancel()
		searchDebounceTask = nil
		coordinator?.endSearching()
		searchController.searchBar.showsScopeBar = false
		// Async to avoid an iOS 26 UINavigationBar crash during the search-bar dismissal transition.
		DispatchQueue.main.async {
			self.updateToolbar()
		}
	}

}

extension MainTimelineModernViewController: UISearchResultsUpdating {

	func updateSearchResults(for searchController: UISearchController) {
		searchDebounceTask?.cancel()
		let query = searchController.searchBar.text ?? ""
		let searchScope = SearchScope(rawValue: searchController.searchBar.selectedScopeButtonIndex) ?? .timeline
		if query.count < 3 {
			searchArticles(query, searchScope)
			return
		}
		searchDebounceTask = Task { @MainActor [weak self] in
			try? await Task.sleep(nanoseconds: 150_000_000)
			guard !Task.isCancelled, let self else {
				return
			}
			self.searchArticles(query, searchScope)
		}
	}

}

extension MainTimelineModernViewController: UISearchBarDelegate {
	func searchBar(_ searchBar: UISearchBar, selectedScopeButtonIndexDidChange selectedScope: Int) {
		searchDebounceTask?.cancel()
		let searchScope = SearchScope(rawValue: selectedScope) ?? .timeline
		searchArticles(searchBar.text ?? "", searchScope)
	}
}

// MARK: Article Actions
extension MainTimelineModernViewController {
	func toggleRead(_ article: Article) {
		assert(coordinator != nil)
		coordinator?.toggleRead(article)
	}

	func toggleArticleReadStatusAction(_ article: Article) -> UIAction? {
		guard !article.status.read || article.isAvailableToMarkUnread else { return nil }

		let title = article.status.read ?
			NSLocalizedString("Mark as Unread", comment: "Command") :
			NSLocalizedString("Mark as Read", comment: "Command")
		let image = article.status.read ? Assets.Images.circleClosed : Assets.Images.circleOpen

		let action = UIAction(title: title, image: image) { [weak self] _ in
			// Post the accessibility announcement immediately so VoiceOver
			// doesn't lag behind user actions.
			let announcement = article.status.read ?
				NSLocalizedString("Marked as Unread", comment: "Accessibility announcement") :
				NSLocalizedString("Marked as Read", comment: "Accessibility announcement")
			UIAccessibility.post(notification: .announcement, argument: announcement)

			DispatchQueue.main.asyncAfter(wallDeadline: .now() + 1.0) {
				self?.toggleRead(article)
			}
		}

		return action
	}

	func toggleStar(_ article: Article) {
		assert(coordinator != nil)
		coordinator?.toggleStar(article)
	}

	func toggleArticleStarStatusAction(_ article: Article) -> UIAction {

		let title = article.status.starred ?
			NSLocalizedString("Remove from Read Later", comment: "Command") :
			NSLocalizedString("Add to Read Later", comment: "Command")
		let image = article.status.starred ? Assets.Images.starOpen : Assets.Images.starClosed

		let action = UIAction(title: title, image: image) { [weak self] _ in
			// Post the accessibility announcement immediately so VoiceOver
			// doesn't lag behind user actions.
			let announcement = article.status.starred ?
				NSLocalizedString("Removed from Read Later", comment: "Accessibility announcement") :
				NSLocalizedString("Added to Read Later", comment: "Read Later")
			UIAccessibility.post(notification: .announcement, argument: announcement)

			DispatchQueue.main.asyncAfter(wallDeadline: .now() + 1.0) {
				self?.toggleStar(article)
			}
		}

		return action
	}

	func markAboveAsRead(_ article: Article) {
		assert(coordinator != nil)
		coordinator?.markAboveAsRead(article)
	}

	func canMarkAboveAsRead(for article: Article) -> Bool {
		assert(coordinator != nil)
		return coordinator?.canMarkAboveAsRead(for: article) ?? false
	}

	func markAboveAsReadAction(_ article: Article, indexPath: IndexPath) -> UIAction? {
		guard canMarkAboveAsRead(for: article), let collectionView, let contentView = collectionView.cellForItem(at: indexPath)?.contentView else {
			return nil
		}

		let title = NSLocalizedString("Mark Above as Read", comment: "Command")
		let image = Assets.Images.markAboveAsRead
		let action = UIAction(title: title, image: image) { [weak self] _ in
			MarkAsReadAlertController.confirm(self, coordinator: self?.coordinator, confirmTitle: title, sourceType: contentView) { [weak self] in
				self?.markAboveAsRead(article)
			}
		}
		return action
	}

	func markBelowAsRead(_ article: Article) {
		assert(coordinator != nil)
		coordinator?.markBelowAsRead(article)
	}

	func canMarkBelowAsRead(for article: Article) -> Bool {
		assert(coordinator != nil)
		return coordinator?.canMarkBelowAsRead(for: article) ?? false
	}

	func markBelowAsReadAction(_ article: Article, indexPath: IndexPath) -> UIAction? {
		guard canMarkBelowAsRead(for: article), let collectionView, let contentView = collectionView.cellForItem(at: indexPath)?.contentView else {
			return nil
		}

		let title = NSLocalizedString("Mark Below as Read", comment: "Command")
		let image = Assets.Images.markBelowAsRead
		let action = UIAction(title: title, image: image) { [weak self] _ in
			MarkAsReadAlertController.confirm(self, coordinator: self?.coordinator, confirmTitle: title, sourceType: contentView) { [weak self] in
				self?.markBelowAsRead(article)
			}
		}
		return action
	}

	func markAboveAsReadAlertAction(_ article: Article, indexPath: IndexPath, completion: @escaping (Bool) -> Void) -> UIAlertAction? {
		guard canMarkAboveAsRead(for: article), let collectionView, let contentView = collectionView.cellForItem(at: indexPath)?.contentView else {
			return nil
		}

		let title = NSLocalizedString("Mark Above as Read", comment: "Command")
		let cancel = {
			completion(true)
		}

		let action = UIAlertAction(title: title, style: .default) { [weak self] _ in
			MarkAsReadAlertController.confirm(self, coordinator: self?.coordinator, confirmTitle: title, sourceType: contentView, cancelCompletion: cancel) { [weak self] in
				self?.markAboveAsRead(article)
				completion(true)
			}
		}
		return action
	}

	func markBelowAsReadAlertAction(_ article: Article, indexPath: IndexPath, completion: @escaping (Bool) -> Void) -> UIAlertAction? {
		guard canMarkBelowAsRead(for: article), let collectionView, let contentView = collectionView.cellForItem(at: indexPath)?.contentView else {
			return nil
		}

		let title = NSLocalizedString("Mark Below as Read", comment: "Command")
		let cancel = {
			completion(true)
		}

		let action = UIAlertAction(title: title, style: .default) { [weak self] _ in
			MarkAsReadAlertController.confirm(self, coordinator: self?.coordinator, confirmTitle: title, sourceType: contentView, cancelCompletion: cancel) { [weak self] in
				self?.markBelowAsRead(article)
				completion(true)
			}
		}
		return action
	}

	func timelineFeedIsEqualTo(_ feed: Feed) -> Bool {
		assert(coordinator != nil)
		return coordinator?.timelineFeedIsEqualTo(feed) ?? false
	}

	func discloseFeed(_ feed: Feed, animations: Animations = []) {
		assert(coordinator != nil)
		coordinator?.discloseFeed(feed, animations: animations)
	}

	func discloseFeedAction(_ article: Article) -> UIAction? {
		guard let feed = article.feed,
			!timelineFeedIsEqualTo(feed) else { return nil }

		let title = NSLocalizedString("Go to Shelf", comment: "Go to Feed")
		let action = UIAction(title: title, image: Assets.Images.openInSidebar) { [weak self] _ in
			self?.discloseFeed(feed, animations: [.scroll, .navigation])
		}
		return action
	}

	func discloseFeedAlertAction(_ article: Article, completion: @escaping (Bool) -> Void) -> UIAlertAction? {
		guard let feed = article.feed,
			!timelineFeedIsEqualTo(feed) else { return nil }

		let title = NSLocalizedString("Go to Shelf", comment: "Go to Feed")
		let action = UIAlertAction(title: title, style: .default) { [weak self] _ in
			self?.discloseFeed(feed, animations: [.scroll, .navigation])
			completion(true)
		}
		return action
	}

	func markAllAsRead(_ articles: ArticleArray) {
		assert(coordinator != nil)
		coordinator?.markAllAsRead(articles)
	}

	func markAllInFeedAsReadAction(_ article: Article, indexPath: IndexPath) -> UIAction? {
		guard let feed = article.feed,
		      feed.unreadCount > 0,
		      let collectionView,
		      let contentView = collectionView.cellForItem(at: indexPath)?.contentView else {
			return nil
		}

		let localizedMenuText = NSLocalizedString("Mark All as Read in “%@”", comment: "Command")
		let title = NSString.localizedStringWithFormat(localizedMenuText as NSString, feed.nameForDisplay) as String

		let action = UIAction(title: title, image: Assets.Images.markAllAsRead) { [weak self] _ in
			MarkAsReadAlertController.confirm(self, coordinator: self?.coordinator, confirmTitle: title, sourceType: contentView) { [weak self] in
				Task { @MainActor [weak self] in
					let fetchedArticles = await feed.fetchArticlesAsync()
					self?.markAllAsRead(Array(fetchedArticles))
				}
			}
		}
		return action
	}

	func markAllInFeedAsReadAlertAction(_ article: Article, indexPath: IndexPath, completion: @escaping (Bool) -> Void) -> UIAlertAction? {
		guard let feed = article.feed,
		      feed.unreadCount > 0,
		      let collectionView,
		      let contentView = collectionView.cellForItem(at: indexPath)?.contentView else {
			return nil
		}

		let localizedMenuText = NSLocalizedString("Mark All as Read in “%@”", comment: "Command")
		let title = NSString.localizedStringWithFormat(localizedMenuText as NSString, feed.nameForDisplay) as String
		let cancel = {
			completion(true)
		}

		let action = UIAlertAction(title: title, style: .default) { [weak self] _ in
			MarkAsReadAlertController.confirm(self, coordinator: self?.coordinator, confirmTitle: title, sourceType: contentView, cancelCompletion: cancel) { [weak self] in
				Task { @MainActor [weak self] in
					let fetchedArticles = await feed.fetchArticlesAsync()
					self?.markAllAsRead(Array(fetchedArticles))
					completion(true)
				}
			}
		}
		return action
	}

	func copyArticleURLAction(_ article: Article) -> UIAction? {
		guard let url = article.preferredURL else { return nil }
		let title = NSLocalizedString("Copy Work Link", comment: "Command")
		let action = UIAction(title: title, image: Assets.Images.copy) { _ in
			UIPasteboard.general.url = url
			Haptics.notification(.success)
		}
		return action
	}

	func copyExternalURLAction(_ article: Article) -> UIAction? {
		guard let externalLink = article.externalLink, externalLink != article.preferredLink, let url = URL(string: externalLink) else { return nil }
		let title = NSLocalizedString("Copy External URL", comment: "Command")
		let action = UIAction(title: title, image: Assets.Images.copy) { _ in
			UIPasteboard.general.url = url
			Haptics.notification(.success)
		}
		return action
	}

	func showBrowserForArticle(_ article: Article) {
		assert(coordinator != nil)
		coordinator?.showBrowserForArticle(article)
	}

	func openInBrowserAction(_ article: Article) -> UIAction? {
		guard let url = article.preferredURL else {
			return nil
		}
		let title = AO3Link.isAO3Host(url) ?
			NSLocalizedString("Open on AO3", comment: "Command") :
			NSLocalizedString("Open in Browser", comment: "Command")
		let action = UIAction(title: title, image: Assets.Images.safari) { [weak self] _ in
			self?.showBrowserForArticle(article)
		}
		return action
	}

	func checkForUpdatesAction(_ article: Article) -> UIAction? {
		if article.hasPendingUpdate, article.account != nil {
			let title = NSLocalizedString("Review Pending Update", comment: "Command: a fetched AO3 update is waiting for the person to accept or keep")
			return UIAction(title: title, image: Assets.Images.checkForUpdates) { [weak self] _ in
				self?.coordinator?.selectArticle(article, animations: [.scroll, .select, .navigation])
			}
		}
		guard AO3FetchPolicy.canCheckForUpdates(for: article) else {
			return nil
		}
		guard AO3FetchPolicy.isNetworkRequestAllowed(for: article) else {
			let title = NSLocalizedString("Check for Updates (Enable AO3 Updates in Settings)", comment: "Command, disabled: Ambrosia article with the AO3 network toggle off")
			return UIAction(title: title, image: Assets.Images.checkForUpdates, attributes: .disabled) { _ in }
		}
		let title = NSLocalizedString("Check for Updates", comment: "Command")
		return UIAction(title: title, image: Assets.Images.checkForUpdates) { [weak self] _ in
			let startResult = AO3ChapterFetcher.shared.checkForUpdatesWithResult(for: article)
			guard let self else { return }
			if let message = AO3UpdateCheckMessaging.message(for: startResult) {
				self.notificationBannerPresenter.show(message: message, style: .error, in: self.view)
			} else if startResult == .started {
				self.notificationBannerPresenter.show(
					message: NSLocalizedString("Checking for updates...", comment: "AO3 update check started banner"),
					style: .info,
					systemImage: "arrow.clockwise.circle.fill",
					in: self.view
				)
			}
		}
	}

	func viewSeriesMenuElement(_ article: Article) -> UIMenuElement? {
		guard let series = article.series, !series.isEmpty else {
			return nil
		}
		let icon = UIImage(systemName: "books.vertical")
		if series.count == 1, let entry = series.first {
			let title = NSLocalizedString("View Series", comment: "Context menu: open ephemeral series timeline")
			return UIAction(title: title, image: icon) { [weak self] _ in
				self?.presentSeriesTimeline(for: entry, article: article)
			}
		}
		let children = series.map { entry in
			let itemTitle = String(format: NSLocalizedString("%@ (Part %d)", comment: "Series submenu item"), entry.name, entry.index)
			return UIAction(title: itemTitle) { [weak self] _ in
				self?.presentSeriesTimeline(for: entry, article: article)
			}
		}
		let title = NSLocalizedString("View Series", comment: "Context menu: open ephemeral series timeline submenu")
		return UIMenu(title: title, image: icon, children: children)
	}

	func presentSeriesTimeline(for entry: ArticleSeriesEntry, article: Article) {
		Task { @MainActor [weak self] in
			await self?.coordinator?.openAO3SeriesTimeline(for: entry, article: article)
		}
	}

	func openInBrowserAlertAction(_ article: Article, completion: @escaping (Bool) -> Void) -> UIAlertAction? {
		guard article.preferredURL != nil else {
			return nil
		}

		let title = NSLocalizedString("Open in Browser", comment: "Command")
		let action = UIAlertAction(title: title, style: .default) { [weak self] _ in
			self?.showBrowserForArticle(article)
			completion(true)
		}
		return action
	}

	func shareDialogForTableCell(indexPath: IndexPath, article: Article, url: URL, title: String?) {
		let applicationActivities: [UIActivity] = [
			OpenInBrowserActivity(),
			ShareAO3SeriesLinkActivity(seriesURL: article.ao3SeriesURL),
			ShareEPUBActivity(article: article, account: article.account, presentingViewController: self)
		]
		let activityViewController = UIActivityViewController(url: url, title: title, applicationActivities: applicationActivities)

		let popoverController = activityViewController.popoverPresentationController
		if let collectionView, let cell = collectionView.cellForItem(at: indexPath) {
			popoverController?.sourceView = cell
			popoverController?.sourceRect = CGRect(x: 0, y: 0, width: cell.frame.size.width, height: cell.frame.size.height)
		} else {
			popoverController?.sourceView = view
			popoverController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
		}

		present(activityViewController, animated: true)
	}

	func shareEPUBAction(_ article: Article, indexPath: IndexPath) -> UIAction? {
		let title = NSLocalizedString("Export as EPUB", comment: "Export as EPUB")
		let action = UIAction(title: title, image: UIImage(systemName: "book.pages")) { [weak self] _ in
			guard let self else { return }
			Task { @MainActor in
				do {
					let account = article.account
					let epubURL = try await EPUB3Generator.generateEPUB(for: article, account: account)
					let activityVC = UIActivityViewController(activityItems: [epubURL], applicationActivities: nil)
					activityVC.completionWithItemsHandler = { _, _, _, _ in
						try? FileManager.default.removeItem(at: epubURL)
					}
					if let collectionView = self.collectionView,
					   let cell = collectionView.cellForItem(at: indexPath) {
						activityVC.popoverPresentationController?.sourceView = cell
						activityVC.popoverPresentationController?.sourceRect = cell.bounds
					} else {
						activityVC.popoverPresentationController?.sourceView = self.view
						activityVC.popoverPresentationController?.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 0, height: 0)
					}
					self.present(activityVC, animated: true)
				} catch {
					let alert = UIAlertController(
						title: NSLocalizedString("EPUB Export Failed", comment: "Alert title"),
						message: error.localizedDescription,
						preferredStyle: .alert
					)
					alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Dismiss"), style: .default))
					self.present(alert, animated: true)
				}
			}
		}
		return action
	}

	func shareAction(_ article: Article, indexPath: IndexPath) -> UIAction? {
		guard let url = article.preferredURL else { return nil }
		let title = NSLocalizedString("Share…", comment: "Share button")
		let action = UIAction(title: title, image: Assets.Images.share) { [weak self] _ in
			self?.shareDialogForTableCell(indexPath: indexPath, article: article, url: url, title: article.title)
		}
		return action
	}

	func shareAlertAction(_ article: Article, indexPath: IndexPath, completion: @escaping (Bool) -> Void) -> UIAlertAction? {
		guard let url = article.preferredURL else { return nil }
		let title = NSLocalizedString("Share", comment: "Share button")
		let action = UIAlertAction(title: title, style: .default) { [weak self] _ in
			completion(true)
			self?.shareDialogForTableCell(indexPath: indexPath, article: article, url: url, title: article.title)
		}
		return action
	}
}

// MARK: - Manual Shelf Move / Copy

extension MainTimelineModernViewController {

	func manualShelfMenuElement(for article: Article) -> UIMenuElement? {
		let actions = manualShelfActions(for: article)
		guard !actions.isEmpty else { return nil }
		if actions.count == 1 {
			return actions[0]
		}
		return UIMenu(
			title: NSLocalizedString("Shelves…", comment: "Work context menu: submenu for moving or adding to manual shelves"),
			image: UIImage(systemName: "folder"),
			children: actions
		)
	}

	func manualShelfActions(for article: Article) -> [UIAction] {
		guard let account = article.account else { return [] }
		if let activeFeed = coordinator?.timelineFeed as? Feed, activeFeed.isManualImportShelf {
			return [
				UIAction(
					title: NSLocalizedString("Move to Shelf…", comment: "Work context menu: move to another manual shelf"),
					image: UIImage(systemName: "folder")
				) { [weak self] _ in
					self?.presentManualShelfPicker(article: article, account: account, mode: .move(from: activeFeed))
				},
				UIAction(
					title: NSLocalizedString("Add to Shelf…", comment: "Work context menu: copy to another manual shelf"),
					image: UIImage(systemName: "plus.rectangle.on.folder")
				) { [weak self] _ in
					self?.presentManualShelfPicker(article: article, account: account, mode: .copy)
				}
			]
		}
		return [
			UIAction(
				title: NSLocalizedString("Add to Manual Shelf…", comment: "Work context menu: add to a manual shelf"),
				image: UIImage(systemName: "plus.rectangle.on.folder")
			) { [weak self] _ in
				self?.presentManualShelfPicker(article: article, account: account, mode: .copy)
			}
		]
	}

	private func presentManualShelfPicker(article: Article, account: Account, mode: ManualShelfPickerSheet.Mode) {
		let hostingController = UIHostingController(rootView: ManualShelfPickerSheet(article: article, account: account, mode: mode))
		hostingController.modalPresentationStyle = .formSheet
		present(hostingController, animated: true)
	}
}
