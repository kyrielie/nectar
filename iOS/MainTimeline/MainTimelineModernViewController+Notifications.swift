//
//  MainTimelineModernViewController+Notifications.swift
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
