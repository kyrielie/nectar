//
//  AppDefaults+ReadingAndLibrary.swift
//  Nectar
//
//  Browser/cache, timeline behavior and layout, article reader fullscreen and
//  gestures, article theme overrides, and split view/refresh preferences.
//

import UIKit
import Account
import Images
import ArticleTheming

extension AppDefaults {

	// MARK: - Browser and image cache

	var useSystemBrowser: Bool {
		get {
			return AppDefaults.store.bool(forKey: Key.useSystemBrowser)
		}
		set {
			AppDefaults.store.setValue(newValue, forKey: Key.useSystemBrowser)
		}
	}

	var lastImageCacheFlushDate: Date? {
		get {
			return AppDefaults.date(for: Key.lastImageCacheFlushDate)
		}
		set {
			AppDefaults.setDate(for: Key.lastImageCacheFlushDate, newValue)
		}
	}

	// MARK: - Timeline behavior

	var timelineGroupByFeed: Bool {
		get {
			return AppDefaults.bool(for: Key.timelineGroupByFeed)
		}
		set {
			AppDefaults.setBool(for: Key.timelineGroupByFeed, newValue)
			NotificationCenter.default.post(name: .timelineSortDidChange, object: self)
		}
	}

	var refreshClearsReadArticles: Bool {
		get {
			return AppDefaults.bool(for: Key.refreshClearsReadArticles)
		}
		set {
			AppDefaults.setBool(for: Key.refreshClearsReadArticles, newValue)
		}
	}

	var timelineSortDirection: ComparisonResult {
		get {
			return AppDefaults.sortDirection(for: Key.timelineSortDirection)
		}
		set {
			AppDefaults.setSortDirection(for: Key.timelineSortDirection, newValue)
			NotificationCenter.default.post(name: .timelineSortDidChange, object: self)
		}
	}

	var timelineSortField: ArticleSorter.SortField {
		get {
			let rawValue = AppDefaults.int(for: Key.timelineSortField)
			return ArticleSorter.SortField(rawValue: rawValue) ?? .date
		}
		set {
			AppDefaults.setInt(for: Key.timelineSortField, newValue.rawValue)
			NotificationCenter.default.post(name: .timelineSortDidChange, object: self)
		}
	}

	// MARK: - Article reader: fullscreen, gestures, and legacy toolbar keys

	var articleFullscreenAvailable: Bool {
		get {
			return AppDefaults.bool(for: Key.articleFullscreenAvailable)
		}
		set {
			AppDefaults.setBool(for: Key.articleFullscreenAvailable, newValue)
		}
	}

	var articleFullscreenEnabled: Bool {
		get {
			return articleFullscreenAvailable && AppDefaults.bool(for: Key.articleFullscreenEnabled)
		}
		set {
			AppDefaults.setBool(for: Key.articleFullscreenEnabled, newValue)
		}
	}

	var logicalArticleFullscreenEnabled: Bool {
		articleFullscreenAvailable && articleFullscreenEnabled
	}

	/// Controls the article view's edge-swipe-back-to-timeline gesture (the
	/// standard interactive pop gesture). Independent of fullscreen state.
	/// Default: true.
	var articleBackSwipeEnabled: Bool {
		get {
			return AppDefaults.bool(for: Key.articleBackSwipeEnabled)
		}
		set {
			AppDefaults.setBool(for: Key.articleBackSwipeEnabled, newValue)
			NotificationCenter.default.post(name: .articleNavigationGesturesDidChange, object: self)
		}
	}

	/// Controls whether long-pressing the article webview while fullscreen
	/// shows Nectar's custom context menu (prev/next article, read/star/loved,
	/// next-unread, check-for-updates, share) or falls through to WKWebView's
	/// native long-press-to-select-text gesture. The two are mutually
	/// exclusive -- see WebViewController.configureContextMenuInteraction().
	/// Default: true (custom menu), matching pre-existing behavior for
	/// everyone until they opt out.
	var articleFullscreenContextMenuEnabled: Bool {
		get {
			return AppDefaults.bool(for: Key.articleFullscreenContextMenuEnabled)
		}
		set {
			AppDefaults.setBool(for: Key.articleFullscreenContextMenuEnabled, newValue)
		}
	}

	/// Controls the article view's swipe-to-next/previous-article gesture
	/// (paging on ArticleViewController's UIPageViewController). Independent
	/// of fullscreen state. Default: true.
	var articlePagingSwipeEnabled: Bool {
		get {
			return AppDefaults.bool(for: Key.articlePagingSwipeEnabled)
		}
		set {
			AppDefaults.setBool(for: Key.articlePagingSwipeEnabled, newValue)
			NotificationCenter.default.post(name: .articleNavigationGesturesDidChange, object: self)
		}
	}

	/// Off by default: a book's feed name becomes ambiguous once smart-feed
	/// deduplication can surface it from more than one feed (see
	/// SmartFeedArticleGrouping), so the reader view hides it by default
	/// rather than showing only one of several feeds it happens to belong to.
	/// When turned on, ArticleRenderer shows the single feed name for
	/// articles opened from a real feed, or every feed a book appeared in
	/// (comma-separated) for articles opened from a smart feed where it was
	/// deduplicated across more than one.
	var showFeedNameInReaderView: Bool {
		get {
			return AppDefaults.bool(for: Key.showFeedNameInReaderView)
		}
		set {
			AppDefaults.setBool(for: Key.showFeedNameInReaderView, newValue)
		}
	}

	var includeAnnotationsInEPUBExport: Bool {
		get {
			AppDefaults.bool(for: Key.includeAnnotationsInEPUBExport)
		}
		set {
			AppDefaults.setBool(for: Key.includeAnnotationsInEPUBExport, newValue)
		}
	}

	var includeChapterCommentLinksInEPUB: Bool {
		get {
			AppDefaults.bool(for: Key.includeChapterCommentLinksInEPUB)
		}
		set {
			AppDefaults.setBool(for: Key.includeChapterCommentLinksInEPUB, newValue)
		}
	}

	var showChapterCommentLinksInReader: Bool {
		get {
			AppDefaults.bool(for: Key.showChapterCommentLinksInReader)
		}
		set {
			AppDefaults.setBool(for: Key.showChapterCommentLinksInReader, newValue)
		}
	}

	var hapticsEnabled: Bool {
		get {
			AppDefaults.bool(for: Key.hapticsEnabled)
		}
		set {
			AppDefaults.setBool(for: Key.hapticsEnabled, newValue)
		}
	}

	/// Off by default -- an opt-in display mode, not something existing
	/// users should suddenly see change. Explicitly registered false in
	/// registerDefaults().
	///
	/// No live property here anymore -- replaced by
	/// toolbarTopUseOverflowMenu/toolbarBottomUseOverflowMenu below (see
	/// ToolbarFunction).

	// MARK: - Article theme overrides

	/// layered on top of whichever theme (default or imported) is active. See
	/// ArticleThemeOverrides.cssOverrideBlock and ArticleRenderer.styleString().
	var articleThemeOverrides: ArticleThemeOverrides {
		get {
			guard let json = AppDefaults.string(for: Key.articleThemeOverrides),
				  let data = json.data(using: .utf8),
				  let decoded = try? JSONDecoder().decode(ArticleThemeOverrides.self, from: data) else {
				return ArticleThemeOverrides()
			}
			return decoded
		}
		set {
			if let data = try? JSONEncoder().encode(newValue), let json = String(data: data, encoding: .utf8) {
				AppDefaults.setString(for: Key.articleThemeOverrides, json)
			}
			NotificationCenter.default.post(name: .articleThemeOverridesDidChange, object: self)
		}
	}

	// MARK: - Split view and last refresh

	var splitViewPreferredDisplayMode: Int {
		get {
			return AppDefaults.int(for: Key.splitViewPreferredDisplayMode)
		}
		set {
			AppDefaults.setInt(for: Key.splitViewPreferredDisplayMode, newValue)
		}
	}

	var lastRefresh: Date? {
		get {
			return AppDefaults.date(for: Key.lastRefresh)
		}
		set {
			AppDefaults.setDate(for: Key.lastRefresh, newValue)
		}
	}

	// MARK: - Timeline layout and appearance settings

	var timelineNumberOfLines: Int {
		get {
			return AppDefaults.int(for: Key.timelineNumberOfLines)
		}
		set {
			AppDefaults.setInt(for: Key.timelineNumberOfLines, newValue)
			NotificationCenter.default.post(name: .timelineNumberOfLinesDidChange, object: nil)
		}
	}

	var timelineIconSize: IconSize {
		get {
			let rawValue = AppDefaults.store.integer(forKey: Key.timelineIconDimension)
			return IconSize(rawValue: rawValue) ?? IconSize.medium
		}
		set {
			AppDefaults.store.set(newValue.rawValue, forKey: Key.timelineIconDimension)
			NotificationCenter.default.post(name: .timelineIconSizeDidChange, object: nil)
		}
	}

	var timelineTagDisplayMode: TagDisplayMode {
		get {
			let rawValue = AppDefaults.store.integer(forKey: Key.timelineTagDisplayMode)
			return TagDisplayMode(rawValue: rawValue) ?? .compact
		}
		set {
			AppDefaults.store.set(newValue.rawValue, forKey: Key.timelineTagDisplayMode)
			NotificationCenter.default.post(name: .timelineTagDisplayModeDidChange, object: nil)
		}
	}

	var timelineStatusIndicatorMode: TimelineStatusIndicatorMode {
		get {
			let rawValue = AppDefaults.store.integer(forKey: Key.timelineStatusIndicatorMode)
			return TimelineStatusIndicatorMode(rawValue: rawValue) ?? .single
		}
		set {
			AppDefaults.store.set(newValue.rawValue, forKey: Key.timelineStatusIndicatorMode)
			NotificationCenter.default.post(name: .timelineIndicatorsDidChange, object: nil)
		}
	}

	var timelineShowLastOpenedIndicator: Bool {
		get {
			if AppDefaults.store.object(forKey: Key.timelineShowLastOpenedIndicator) == nil {
				return true
			}
			return AppDefaults.store.bool(forKey: Key.timelineShowLastOpenedIndicator)
		}
		set {
			AppDefaults.store.set(newValue, forKey: Key.timelineShowLastOpenedIndicator)
			NotificationCenter.default.post(name: .timelineIndicatorsDidChange, object: nil)
		}
	}

	func lastOpenedArticleID(forShelfKey shelfKey: String) -> String? {
		let map = AppDefaults.store.dictionary(forKey: Key.lastOpenedArticleIDsByShelf) as? [String: String]
		return map?[shelfKey]
	}

	@discardableResult
	func setLastOpenedArticleID(_ articleID: String, forShelfKey shelfKey: String) -> String? {
		var map = (AppDefaults.store.dictionary(forKey: Key.lastOpenedArticleIDsByShelf) as? [String: String]) ?? [:]
		let previous = map[shelfKey]
		guard previous != articleID else { return previous }
		map[shelfKey] = articleID
		AppDefaults.store.set(map, forKey: Key.lastOpenedArticleIDsByShelf)
		return previous
	}

	@MainActor
	static func shelfKey(for sidebarItem: SidebarItem?) -> String? {
		guard let sidebarItem else { return nil }
		if let id = sidebarItem.sidebarItemID {
			let parts = id.userInfo.keys.sorted().compactMap { key in
				id.userInfo[key].map { "\(key)=\($0)" }
			}
			if !parts.isEmpty {
				return parts.joined(separator: "&")
			}
		}
		return sidebarItem.nameForDisplay
	}
}
