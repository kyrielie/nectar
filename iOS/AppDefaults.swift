//
//  AppDefaults.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 9/22/17.
//  Copyright © 2017 Ranchero Software. All rights reserved.
//

import UIKit
import os
import Account
import AO3Kit
import Articles
import AnnotationsKit
import Images
import ArticleTheming
import AppChrome
import ReadingStats

extension Notification.Name {
	public static let userInterfaceColorPaletteDidUpdate = Notification.Name("UserInterfaceColorPaletteDidUpdateNotification")
	public static let timelineIconSizeDidChange = Notification.Name("TimelineIconSizeDidChangeNotification")
	public static let timelineNumberOfLinesDidChange = Notification.Name("TimelineNumberOfLinesDidChangeNotification")
	public static let timelineTagDisplayModeDidChange = Notification.Name("TimelineTagDisplayModeDidChangeNotification")
	public static let timelineIndicatorsDidChange = Notification.Name("TimelineIndicatorsDidChangeNotification")
	public static let badgeColorModeDidChange = Notification.Name("BadgeColorModeDidChangeNotification")
	public static let accentColorDidChange = Notification.Name("AccentColorDidChangeNotification")
	public static let surfaceTintDidChange = Notification.Name("SurfaceTintDidChangeNotification")
	public static let highlightPaletteDidChange = Notification.Name("HighlightPaletteDidChangeNotification")
	public static let statsVisibilityDidChange = Notification.Name("StatsVisibilityDidChangeNotification")
	public static let articleThemeOverridesDidChange = Notification.Name("ArticleThemeOverridesDidChangeNotification")
	public static let timelineSortDidChange = Notification.Name("TimelineSortDidChangeNotification")
	public static let articleNavigationGesturesDidChange = Notification.Name("ArticleNavigationGesturesDidChangeNotification")
	public static let readingTimeUsageDidChange = Notification.Name("ReadingTimeUsageDidChangeNotification")
	public static let readingTimeLimitReached = Notification.Name("ReadingTimeLimitReachedNotification")
	public static let readingTimeEnforcementDidClear = Notification.Name("ReadingTimeEnforcementDidClearNotification")
	public static let readingTimeBreakReached = Notification.Name("ReadingTimeBreakReachedNotification")
	public static let readingTimeBreakDidClear = Notification.Name("ReadingTimeBreakDidClearNotification")
	public static let readingStatsDidChange = Notification.Name("ReadingStatsDidChangeNotification")
	public static let readingGoalDidChange = Notification.Name("ReadingGoalDidChangeNotification")
	public static let readingTimeSettingsDidChange = Notification.Name("ReadingTimeSettingsDidChangeNotification")
}

final class AppDefaults: Sendable {
	static let shared = AppDefaults()
	static let defaultThemeName = ArticleThemesManager.defaultThemeName
	fileprivate static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.kyrielie.nectar", category: "AppDefaults")

	/// Separator used when persisting a folder path (`[String]`) as a
	/// single string in `UserDefaults`-backed storage that only holds
	/// flat string/array-of-string values -- see `foldersShowingReadArticles`
	/// and `expandedContainers`. Matches `ContainerIdentifier`'s and
	/// `SidebarItemIdentifier`'s own path-separator encoding.
	fileprivate static let folderPathSeparator = "\u{1}"

	private init() {}

	nonisolated(unsafe) static var store: UserDefaults = .standard

	struct Key {
		// MARK: - Appearance, timeline layout, and reader behavior
		static let userInterfaceColorPalette = "userInterfaceColorPalette"
		static let keepProtectedWorksVisible = "tagBlacklistKeepProtectedWorksVisible"
		static let folderCustomIcons = "folderCustomIcons"
		static let lastImportManualShelfFeedID = "lastImportManualShelfFeedID"
		static let savedLibrarySearches = "savedLibrarySearches"
		static let includeOrphanedWorksInSearch = "includeOrphanedWorksInSearch"
		static let dismissedStaleWIPBookKeys = "dismissedStaleWIPBookKeys"
		static let lastImageCacheFlushDate = "lastImageCacheFlushDate"
		static let firstRunDate = "firstRunDate"
		static let timelineGroupByFeed = "timelineGroupByFeed"
		static let refreshClearsReadArticles = "refreshClearsReadArticles"
		static let timelineNumberOfLines = "timelineNumberOfLines"
		static let timelineIconDimension = "timelineIconSize"
		static let timelineTagDisplayMode = "timelineTagDisplayMode"
		static let timelineStatusIndicatorMode = "timelineStatusIndicatorMode"
		static let timelineShowLastOpenedIndicator = "timelineShowLastOpenedIndicator"
		static let lastOpenedArticleIDsByShelf = "lastOpenedArticleIDsByShelf"
		static let badgeColorMode = "badgeColorMode"
		static let accentColor = "accentColor"
		static let surfaceTint = "surfaceTint"
		static let surfaceSeedHue = "surfaceSeedHue"
		static let surfaceTintStrength = "surfaceTintStrength"
		static let accentMode = "accentMode"
		static let accentHarmony = "accentHarmony"
		static let customAccentHex = "customAccentHex"
		static let badgeHarmony = "badgeHarmony"
		static let badgePillStyle = "badgePillStyle"
		static let didMigrateOKLCHAppearance = "didMigrateOKLCHAppearance"
		static let highlightPalette = "highlightPalette"
		/// Backs AnnotationsListView.SortOrder -- see that type's doc
		/// comment (Part 11, "Title by Author" grouping + sort orders).
		static let annotationsSortOrder = "annotationsSortOrder"
		static let includeAnnotationsInEPUBExport = "includeAnnotationsInEPUBExport"
		static let includeChapterCommentLinksInEPUB = "includeChapterCommentLinksInEPUB"
		static let showChapterCommentLinksInReader = "showChapterCommentLinksInReader"
		static let hapticsEnabled = "hapticsEnabled"
		static let toolbarStyle = "toolbarStyle"
		static let statsVisible = "statsVisible"
		static let timelineSortDirection = "timelineSortDirection"
		static let timelineSortField = "timelineSortField"
		static let articleFullscreenAvailable = "articleFullscreenAvailable"
		static let articleFullscreenEnabled = "articleFullscreenEnabled"
		static let articleBackSwipeEnabled = "articleBackSwipeEnabled"
		static let articleFullscreenContextMenuEnabled = "articleFullscreenContextMenuEnabled"
		static let articlePagingSwipeEnabled = "articlePagingSwipeEnabled"
		static let showFeedNameInReaderView = "showFeedNameInReaderView"
		// MARK: - Toolbar customization
		/// Unified toolbar-customization keys. One Bool per (ToolbarFunction,
		/// ToolbarBar, inline-or-overflow) triple -- see
		/// isToolbarFunctionEnabled(_:on:)/setToolbarFunctionEnabled(_:on:_:)
		/// and isToolbarFunctionInOverflow(_:on:)/setToolbarFunctionInOverflow(_:on:_:)
		/// for the dispatch. Named toolbarFn{Function}{Bar}/
		/// toolbarFn{Function}{Bar}Overflow.
		static let toolbarFnThemeTop = "toolbarFnThemeTop"
		static let toolbarFnThemeTopOverflow = "toolbarFnThemeTopOverflow"
		static let toolbarFnThemeBottom = "toolbarFnThemeBottom"
		static let toolbarFnThemeBottomOverflow = "toolbarFnThemeBottomOverflow"
		static let toolbarFnTableOfContentsTop = "toolbarFnTableOfContentsTop"
		static let toolbarFnTableOfContentsTopOverflow = "toolbarFnTableOfContentsTopOverflow"
		static let toolbarFnTableOfContentsBottom = "toolbarFnTableOfContentsBottom"
		static let toolbarFnTableOfContentsBottomOverflow = "toolbarFnTableOfContentsBottomOverflow"
		static let toolbarFnFindTop = "toolbarFnFindTop"
		static let toolbarFnFindTopOverflow = "toolbarFnFindTopOverflow"
		static let toolbarFnFindBottom = "toolbarFnFindBottom"
		static let toolbarFnFindBottomOverflow = "toolbarFnFindBottomOverflow"
		static let toolbarFnPrevNextTop = "toolbarFnPrevNextTop"
		static let toolbarFnPrevNextTopOverflow = "toolbarFnPrevNextTopOverflow"
		static let toolbarFnPrevNextBottom = "toolbarFnPrevNextBottom"
		static let toolbarFnPrevNextBottomOverflow = "toolbarFnPrevNextBottomOverflow"
		static let toolbarFnLockTop = "toolbarFnLockTop"
		static let toolbarFnLockTopOverflow = "toolbarFnLockTopOverflow"
		static let toolbarFnLockBottom = "toolbarFnLockBottom"
		static let toolbarFnLockBottomOverflow = "toolbarFnLockBottomOverflow"
		static let toolbarFnAnnotationsTop = "toolbarFnAnnotationsTop"
		static let toolbarFnAnnotationsTopOverflow = "toolbarFnAnnotationsTopOverflow"
		static let toolbarFnAnnotationsBottom = "toolbarFnAnnotationsBottom"
		static let toolbarFnAnnotationsBottomOverflow = "toolbarFnAnnotationsBottomOverflow"
		static let toolbarFnSettingsTop = "toolbarFnSettingsTop"
		static let toolbarFnSettingsTopOverflow = "toolbarFnSettingsTopOverflow"
		static let toolbarFnSettingsBottom = "toolbarFnSettingsBottom"
		static let toolbarFnSettingsBottomOverflow = "toolbarFnSettingsBottomOverflow"
		static let toolbarFnCheckForUpdatesTop = "toolbarFnCheckForUpdatesTop"
		static let toolbarFnCheckForUpdatesTopOverflow = "toolbarFnCheckForUpdatesTopOverflow"
		static let toolbarFnCheckForUpdatesBottom = "toolbarFnCheckForUpdatesBottom"
		static let toolbarFnCheckForUpdatesBottomOverflow = "toolbarFnCheckForUpdatesBottomOverflow"
		static let toolbarFnReadTop = "toolbarFnReadTop"
		static let toolbarFnReadTopOverflow = "toolbarFnReadTopOverflow"
		static let toolbarFnReadBottom = "toolbarFnReadBottom"
		static let toolbarFnReadBottomOverflow = "toolbarFnReadBottomOverflow"
		static let toolbarFnStarTop = "toolbarFnStarTop"
		static let toolbarFnStarTopOverflow = "toolbarFnStarTopOverflow"
		static let toolbarFnStarBottom = "toolbarFnStarBottom"
		static let toolbarFnStarBottomOverflow = "toolbarFnStarBottomOverflow"
		static let toolbarFnHeartTop = "toolbarFnHeartTop"
		static let toolbarFnHeartTopOverflow = "toolbarFnHeartTopOverflow"
		static let toolbarFnHeartBottom = "toolbarFnHeartBottom"
		static let toolbarFnHeartBottomOverflow = "toolbarFnHeartBottomOverflow"
		static let toolbarFnNextUnreadTop = "toolbarFnNextUnreadTop"
		static let toolbarFnNextUnreadTopOverflow = "toolbarFnNextUnreadTopOverflow"
		static let toolbarFnNextUnreadBottom = "toolbarFnNextUnreadBottom"
		static let toolbarFnNextUnreadBottomOverflow = "toolbarFnNextUnreadBottomOverflow"
		static let toolbarFnActionTop = "toolbarFnActionTop"
		static let toolbarFnActionTopOverflow = "toolbarFnActionTopOverflow"
		static let toolbarFnActionBottom = "toolbarFnActionBottom"
		static let toolbarFnActionBottomOverflow = "toolbarFnActionBottomOverflow"
		static let toolbarFnScrollBackTop = "toolbarFnScrollBackTop"
		static let toolbarFnScrollBackTopOverflow = "toolbarFnScrollBackTopOverflow"
		static let toolbarFnScrollBackBottom = "toolbarFnScrollBackBottom"
		static let toolbarFnScrollBackBottomOverflow = "toolbarFnScrollBackBottomOverflow"
		static let toolbarFnScrollToTopTop = "toolbarFnScrollToTopTop"
		static let toolbarFnScrollToTopTopOverflow = "toolbarFnScrollToTopTopOverflow"
		static let toolbarFnScrollToTopBottom = "toolbarFnScrollToTopBottom"
		static let toolbarFnScrollToTopBottomOverflow = "toolbarFnScrollToTopBottomOverflow"
		static let toolbarFnScrollToBottomTop = "toolbarFnScrollToBottomTop"
		static let toolbarFnScrollToBottomTopOverflow = "toolbarFnScrollToBottomTopOverflow"
		static let toolbarFnScrollToBottomBottom = "toolbarFnScrollToBottomBottom"
		static let toolbarFnScrollToBottomBottomOverflow = "toolbarFnScrollToBottomBottomOverflow"
		static let toolbarFnReadingTimeRemainingTop = "toolbarFnScreenTimeRemainingTop"
		static let toolbarFnReadingTimeRemainingTopOverflow = "toolbarFnScreenTimeRemainingTopOverflow"
		static let toolbarFnReadingTimeRemainingBottom = "toolbarFnScreenTimeRemainingBottom"
		static let toolbarFnReadingTimeRemainingBottomOverflow = "toolbarFnScreenTimeRemainingBottomOverflow"
		static let toolbarFnReadingStatsTop = "toolbarFnReadingStatsTop"
		static let toolbarFnReadingStatsTopOverflow = "toolbarFnReadingStatsTopOverflow"
		static let toolbarFnReadingStatsBottom = "toolbarFnReadingStatsBottom"
		static let toolbarFnReadingStatsBottomOverflow = "toolbarFnReadingStatsBottomOverflow"
		static let toolbarFnIgnoreTop = "toolbarFnIgnoreTop"
		static let toolbarFnIgnoreTopOverflow = "toolbarFnIgnoreTopOverflow"
		static let toolbarFnIgnoreBottom = "toolbarFnIgnoreBottom"
		static let toolbarFnIgnoreBottomOverflow = "toolbarFnIgnoreBottomOverflow"
		static let toolbarFnWorkInfoTop = "toolbarFnWorkInfoTop"
		static let toolbarFnWorkInfoTopOverflow = "toolbarFnWorkInfoTopOverflow"
		static let toolbarFnWorkInfoBottom = "toolbarFnWorkInfoBottom"
		static let toolbarFnWorkInfoBottomOverflow = "toolbarFnWorkInfoBottomOverflow"
		static let toolbarFnHideAuthorStyleTop = "toolbarFnHideAuthorStyleTop"
		static let toolbarFnHideAuthorStyleTopOverflow = "toolbarFnHideAuthorStyleTopOverflow"
		static let toolbarFnHideAuthorStyleBottom = "toolbarFnHideAuthorStyleBottom"
		static let toolbarFnHideAuthorStyleBottomOverflow = "toolbarFnHideAuthorStyleBottomOverflow"
		/// Whether each bar collapses its overflow-flagged functions into
		/// a single trailing menu icon. Two independent switches (top and
		/// bottom no longer share one Bool) -- replaces the pre-unification
		/// articleToolbarUseOverflowMenu, which only existed for the top
		/// bar.
		static let toolbarTopConfiguration = "toolbarTopConfiguration"
		static let toolbarBottomConfiguration = "toolbarBottomConfiguration"
		static let toolbarConfigurationMigratedV1 = "toolbarConfigurationMigratedV1"
		static let toolbarTopUseOverflowMenu = "toolbarTopUseOverflowMenu"
		static let toolbarBottomUseOverflowMenu = "toolbarBottomUseOverflowMenu"
		/// Persisted per-bar display order -- an array of ToolbarFunction.rawValue
		/// strings. See AppDefaults.toolbarFunctionOrder(for:)/
		/// setToolbarFunctionOrder(_:for:). Registered in registerDefaults()
		/// to the same order the three pre-persisted-order call sites
		/// (ArticleViewController.displayOrder(for:), ToolbarPreviewCell.configure(bar:),
		/// ToolbarsCustomizerViewController's functions table) used to
		/// hardcode independently, so a fresh install's rendering is
		/// unchanged from before this key existed.
		static let toolbarTopFunctionOrder = "toolbarTopFunctionOrder"
		static let toolbarBottomFunctionOrder = "toolbarBottomFunctionOrder"
		// MARK: - Annotations
		static let defaultAnnotationColor = "defaultAnnotationColor"
		static let annotationCreationMethod = "annotationCreationMethod"
		// MARK: - Article display
		static let hideNotchInFullScreen = "hideNotchInFullScreen"
		static let pageCounterDisplayMode = "pageCounterDisplayMode"
		static let disableArticleLinks = "disableArticleLinks"
		static let ao3WorkLinkTapBehavior = "ao3WorkLinkTapBehavior"
		static let showArticleScrollbar = "showArticleScrollbar"
		static let articleThemeOverrides = "articleThemeOverrides"
		// Reading Time and Reading Stats keys live with their features, as
		// `extension AppDefaults.Key` in iOS/ReadingTime/AppDefaults+ReadingTime.swift
		// and iOS/ReadingStats/AppDefaults+ReadingStats.swift.
		// MARK: - Text replacement
		/// Text Replacement feature (docs/annotations.md's "Storage shape";
		/// see the feature's own implementation plan, "Confirmation policy"
		/// and "Settings screen"). One master toggle plus three
		/// Codable-in-UserDefaults tables, same pattern as
		/// articleThemeOverrides above.
		static let textReplacementApplyAutomatically = "textReplacementApplyAutomatically"
		static let textReplacementTypoFixesEnabled = "textReplacementTypoFixesEnabled"
		static let textReplacementQuoteConversionEnabled = "textReplacementQuoteConversionEnabled"
		static let textReplacementTypoTable = "textReplacementTypoTable"
		static let textReplacementReaderInsertTable = "textReplacementReaderInsertTable"
		static let textReplacementCustomTable = "textReplacementCustomTable"
		/// Step 7's per-work override (TextReplacementPerWorkOverride),
		/// scoped to category 3 (reader-insert names) only -- see that
		/// type's own header comment.
		static let textReplacementPerWorkOverride = "textReplacementPerWorkOverride"
		// MARK: - Refresh, add-feed sheet, theme, and state restoration
		static let lastRefresh = "lastRefresh"
		static let addFeedAccountID = "addFeedAccountID"
		static let addFeedFolderPath = "addFeedFolderPath"
		static let addFolderAccountID = "addFolderAccountID"
		static let useSystemBrowser = "useSystemBrowser"
		static let currentThemeName = "currentThemeName"
		static let hideReadFeeds = "hideReadFeeds"
		static let expandedContainers = "expandedContainers"
		static let smartFeedsHidingReadArticles = "smartFeedsHidingReadArticles"
		static let feedsHidingReadArticles = "feedsHidingReadArticles"
		static let foldersShowingReadArticles = "foldersShowingReadArticles"
		static let selectedSidebarItem = "selectedSidebarItem"
		static let lastOpenedSmartShelf = "lastOpenedSmartShelf"
		static let selectedArticle = "selectedArticle"
		static let splitViewPreferredDisplayMode = "splitViewPreferredDisplayMode"
	}

	// MARK: - Backup allowlist

	/// Backup/restore plan: the explicit allowlist of `Key.*` entries that
	/// are person-facing preferences, safe to write into a backup's
	/// `Settings.plist` and safe to replay onto another device (or back
	/// onto this one, on restore) if the person opts in.
	///
	/// This is deliberately an allowlist, not "every Key minus known
	/// system/migration keys" -- `Key` is a plain struct of `static let`
	/// strings, not a `CaseIterable` enum, so there's no `allCases` to
	/// subtract from, and a subtraction approach would silently include
	/// any new bookkeeping key added later unless someone remembered to
	/// also add it to an exclusion list. An allowlist fails safe: a key
	/// added to `Key` and forgotten here is simply never backed up, never
	/// wrongly replayed onto a fresh install.
	///
	/// This array requires manual maintenance. `AppDefaultsBackupTests` verifies
	/// that every declared key is either included here or explicitly excluded.
	///
	/// Excluded, and why (not merely omitted -- see the corresponding
	/// named test in AppDefaultsBackupTests for each):
	/// - `firstRunDate`: one-time onboarding
	///   gate. Replaying `true` onto a fresh install would skip
	///   onboarding that install actually needs to run.
	/// - `lastImageCacheFlushDate`, `lastRefresh`: bookkeeping timestamps,
	///   not preferences a person set.
	/// - `selectedArticle`, `selectedSidebarItem`: state restoration, not
	///   a preference -- a stale value from a different device points at
	///   nothing on this one.
	/// - `hideReadFeeds`, `expandedContainers`, `smartFeedsHidingReadArticles`,
	///   `feedsHidingReadArticles`, `foldersShowingReadArticles`,
	///   `splitViewPreferredDisplayMode`: back `StateRestorationInfo`
	///   (sidebar/timeline UI state), not a Settings-screen row.
	/// - `addFeedAccountID`, `addFeedFolderPath`, `addFolderAccountID`:
	///   ephemeral last-used-account/folder state for the "Add Feed"
	///   sheet, not something a person thinks of as a setting to back up.
	/// - `readingTimeRecurringBreakEndDate`, `readingTimeSecondsSinceLastBreak`,
	///   `readingTimeLastResignDate`: live Take a Break runtime state
	///   (an in-progress enforced break, a running counter, a last-resign
	///   timestamp). Replaying them onto another device could start or
	///   end a lockout there for no reason the person chose. The Take a
	///   Break settings themselves are included below.
	/// - `lastImportManualShelfFeedID`: last-used shelf for the Smart Add
	///   import sheet. Ephemeral, like `addFeedAccountID`, and a feedID
	///   from another device points at nothing on this one.
	/// - `toolbarConfigurationMigratedV1`, `toolbarTopUseOverflowMenu`,
	///   `toolbarBottomUseOverflowMenu`, `toolbarTopFunctionOrder`,
	///   `toolbarBottomFunctionOrder`: legacy inputs read only by
	///   `migrateLegacyToolbarConfigurationIfNeeded()`. Their content now
	///   lives in `toolbarTopConfiguration`/`toolbarBottomConfiguration`,
	///   which are included below, and the migrated flag is per-install.
	static let backupEligibleKeys: [String] = [
		Key.userInterfaceColorPalette,
		Key.folderCustomIcons,
		Key.timelineGroupByFeed,
		Key.refreshClearsReadArticles,
		Key.timelineNumberOfLines,
		Key.timelineIconDimension,
		Key.timelineTagDisplayMode,
		Key.timelineStatusIndicatorMode,
		Key.timelineShowLastOpenedIndicator,
		Key.badgeColorMode,
		Key.accentColor,
		Key.surfaceTint,
		Key.surfaceSeedHue,
		Key.surfaceTintStrength,
		Key.accentMode,
		Key.accentHarmony,
		Key.customAccentHex,
		Key.badgeHarmony,
		Key.badgePillStyle,
		Key.highlightPalette,
		Key.toolbarStyle,
		Key.statsVisible,
		Key.timelineSortDirection,
		Key.timelineSortField,
		Key.articleFullscreenAvailable, // the "Show full screen articles" switch in Settings
		Key.articleFullscreenEnabled,
		Key.articleBackSwipeEnabled,
		Key.articleFullscreenContextMenuEnabled,
		Key.articlePagingSwipeEnabled,
		Key.showFeedNameInReaderView,
		Key.toolbarTopConfiguration,
		Key.toolbarBottomConfiguration,
		Key.defaultAnnotationColor,
		Key.annotationCreationMethod,
		Key.annotationsSortOrder,
		Key.includeAnnotationsInEPUBExport,
		Key.includeChapterCommentLinksInEPUB,
		Key.showChapterCommentLinksInReader,
		Key.hapticsEnabled,
		Key.textReplacementApplyAutomatically,
		Key.textReplacementTypoFixesEnabled,
		Key.textReplacementQuoteConversionEnabled,
		Key.textReplacementTypoTable,
		Key.textReplacementReaderInsertTable,
		Key.textReplacementCustomTable,
		Key.textReplacementPerWorkOverride,
		Key.hideNotchInFullScreen,
		Key.pageCounterDisplayMode,
		Key.disableArticleLinks,
		Key.ao3WorkLinkTapBehavior,
		Key.showArticleScrollbar,
		Key.articleThemeOverrides,
		Key.readingTimeEnabled, Key.readingTimeDailyLimitMinutesByWeekday,
		Key.readingTimeDailyLimitEnabled,
		Key.readingTimeBedtimeEnabled, Key.readingTimeBedtimeStartMinutesFromMidnight,
		Key.readingTimeBedtimeEndMinutesFromMidnight, Key.readingTimeMinutesUsedTodaySeconds,
		Key.readingTimeUsageDate, Key.readingTimeDailyUsageHistory,
		Key.readingTimeIndicatorDisplayMode,
		Key.readingTimeTakeABreakEnabled, Key.readingTimeTakeABreakMode,
		Key.readingTimeBreakReadingMinutes, Key.readingTimeBreakEnforcedMinutes,
		Key.readingStatsTrackingEnabled, Key.readingStatsDailyHistory, Key.readingStatsDailyWords,
		Key.readingStatsProgressByBookKey, Key.readingStatsAllTimeWords,
		Key.readingGoalTargetWorks, Key.readingGoalTargetWords,
		Key.useSystemBrowser,
		Key.currentThemeName,
		Key.savedLibrarySearches,
		Key.includeOrphanedWorksInSearch,
		Key.dismissedStaleWIPBookKeys,
		Key.keepProtectedWorksVisible
	]

	func postBackupRestoreNotifications() {
		let center = NotificationCenter.default
		center.post(name: .userInterfaceColorPaletteDidUpdate, object: AppDefaults.self)
		center.post(name: .timelineIconSizeDidChange, object: self)
		center.post(name: .timelineNumberOfLinesDidChange, object: self)
		center.post(name: .timelineTagDisplayModeDidChange, object: self)
		center.post(name: .timelineIndicatorsDidChange, object: self)
		center.post(name: .badgeColorModeDidChange, object: self)
		center.post(name: .accentColorDidChange, object: self)
		center.post(name: .surfaceTintDidChange, object: self)
		center.post(name: .highlightPaletteDidChange, object: self)
		center.post(name: .statsVisibilityDidChange, object: self)
		center.post(name: .articleThemeOverridesDidChange, object: self)
		center.post(name: .toolbarConfigurationDidChange, object: self)
		center.post(name: .timelineSortDidChange, object: self)
		center.post(name: .articleNavigationGesturesDidChange, object: self)
		center.post(name: .CurrentArticleThemeDidChangeNotification, object: self)
		center.post(name: .folderCustomIconsDidChange, object: nil)
		center.post(name: .TagIgnoreRulesDidChange, object: nil)
		center.post(name: .readingStatsDidChange, object: nil)
		center.post(name: .readingTimeUsageDidChange, object: nil)
		center.post(name: .fullTextSearchSettingDidChange, object: nil)
	}

	// MARK: - Build and first-run info

	let isDeveloperBuild: Bool = {
		if let dev = Bundle.main.object(forInfoDictionaryKey: "DeveloperEntitlements") as? String, dev == "-dev" {
			return true
		}
		return false
	}()

	let isFirstRun: Bool = {
		if AppDefaults.store.object(forKey: Key.firstRunDate) is Date {
			return false
		}
		firstRunDate = Date()
		return true
	}()

	var includeOrphanedWorksInSearch: Bool {
		get {
			Self.bool(for: Key.includeOrphanedWorksInSearch)
		}
		set {
			Self.setBool(for: Key.includeOrphanedWorksInSearch, newValue)
		}
	}

	var dismissedStaleWIPBookKeys: Set<String> {
		get {
			Set(AppDefaults.store.stringArray(forKey: Key.dismissedStaleWIPBookKeys) ?? [])
		}
		set {
			AppDefaults.store.set(Array(newValue).sorted(), forKey: Key.dismissedStaleWIPBookKeys)
		}
	}

	// MARK: - Interface color palette

	static var userInterfaceColorPalette: UserInterfaceColorPalette {
		get {
			if let result = UserInterfaceColorPalette(rawValue: int(for: Key.userInterfaceColorPalette)) {
				return result
			}
			return .automatic
		}
		set {
			setInt(for: Key.userInterfaceColorPalette, newValue.rawValue)
			NotificationCenter.default.post(name: .userInterfaceColorPaletteDidUpdate, object: self)
		}
	}

	// MARK: - Add Feed / Add Folder sheet, browser, and image cache

	var addFeedAccountID: String? {
		get {
			return AppDefaults.string(for: Key.addFeedAccountID)
		}
		set {
			AppDefaults.setString(for: Key.addFeedAccountID, newValue)
		}
	}

	var addFeedFolderPath: [String]? {
		get {
			return AppDefaults.store.array(forKey: Key.addFeedFolderPath) as? [String]
		}
		set {
			AppDefaults.store.set(newValue, forKey: Key.addFeedFolderPath)
		}
	}

	var addFolderAccountID: String? {
		get {
			return AppDefaults.string(for: Key.addFolderAccountID)
		}
		set {
			AppDefaults.setString(for: Key.addFolderAccountID, newValue)
		}
	}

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

	var badgeColorMode: BadgeColorPalette {
		get {
			let rawValue = AppDefaults.store.integer(forKey: Key.badgeColorMode)
			return BadgeColorPalette(rawValue: rawValue) ?? .monochrome
		}
		set {
			AppDefaults.store.set(newValue.rawValue, forKey: Key.badgeColorMode)
			NotificationCenter.default.post(name: .badgeColorModeDidChange, object: nil)
		}
	}

	var accentColor: AccentColor {
		get {
			let rawValue = AppDefaults.store.integer(forKey: Key.accentColor)
			return AccentColor(rawValue: rawValue) ?? .default
		}
		set {
			AppDefaults.store.set(newValue.rawValue, forKey: Key.accentColor)
			NotificationCenter.default.post(name: .accentColorDidChange, object: nil)
		}
	}

	var surfaceTint: SurfacePalette {
		get {
			let rawValue = AppDefaults.store.integer(forKey: Key.surfaceTint)
			return SurfacePalette(rawValue: rawValue) ?? .default
		}
		set {
			AppDefaults.store.set(newValue.rawValue, forKey: Key.surfaceTint)
			NotificationCenter.default.post(name: .surfaceTintDidChange, object: nil)
		}
	}

	var surfaceSeedHue: Double {
		get {
			if AppDefaults.store.object(forKey: Key.surfaceSeedHue) == nil {
				return OKLCHColorEngine.defaultSeedHue
			}
			return OKLCHColorEngine.normalizeHue(AppDefaults.store.double(forKey: Key.surfaceSeedHue))
		}
		set {
			AppDefaults.store.set(OKLCHColorEngine.normalizeHue(newValue), forKey: Key.surfaceSeedHue)
			NotificationCenter.default.post(name: .surfaceTintDidChange, object: nil)
			NotificationCenter.default.post(name: .accentColorDidChange, object: nil)
		}
	}

	var surfaceTintStrength: Double {
		get {
			OKLCHColorEngine.clampTintStrength(AppDefaults.store.double(forKey: Key.surfaceTintStrength))
		}
		set {
			AppDefaults.store.set(OKLCHColorEngine.clampTintStrength(newValue), forKey: Key.surfaceTintStrength)
			NotificationCenter.default.post(name: .surfaceTintDidChange, object: nil)
			NotificationCenter.default.post(name: .accentColorDidChange, object: nil)
		}
	}

	var hasCustomOKLCHSurface: Bool {
		surfaceTintStrength > 1.0
	}

	var accentMode: AccentSelectionMode {
		get {
			AccentSelectionMode(rawValue: AppDefaults.store.integer(forKey: Key.accentMode)) ?? .harmony
		}
		set {
			AppDefaults.store.set(newValue.rawValue, forKey: Key.accentMode)
			NotificationCenter.default.post(name: .accentColorDidChange, object: nil)
		}
	}

	var accentHarmony: AccentHarmony {
		get {
			AccentHarmony(rawValue: AppDefaults.store.integer(forKey: Key.accentHarmony)) ?? .matched
		}
		set {
			AppDefaults.store.set(newValue.rawValue, forKey: Key.accentHarmony)
			NotificationCenter.default.post(name: .accentColorDidChange, object: nil)
		}
	}

	var customAccentHex: String {
		get {
			let stored = AppDefaults.store.string(forKey: Key.customAccentHex)
			return (stored.flatMap { OKLCHColorEngine.parseHex($0) != nil ? $0 : nil }) ?? OKLCHColorEngine.defaultCustomAccentHex
		}
		set {
			AppDefaults.store.set(newValue, forKey: Key.customAccentHex)
			NotificationCenter.default.post(name: .accentColorDidChange, object: nil)
		}
	}

	var badgeHarmony: AccentHarmony {
		get {
			AccentHarmony(rawValue: AppDefaults.store.integer(forKey: Key.badgeHarmony)) ?? .matched
		}
		set {
			AppDefaults.store.set(newValue.rawValue, forKey: Key.badgeHarmony)
			NotificationCenter.default.post(name: .badgeColorModeDidChange, object: nil)
		}
	}

	var badgePillStyle: BadgePillStyle {
		get {
			BadgePillStyle(rawValue: AppDefaults.store.integer(forKey: Key.badgePillStyle)) ?? .solid
		}
		set {
			AppDefaults.store.set(newValue.rawValue, forKey: Key.badgePillStyle)
			NotificationCenter.default.post(name: .badgeColorModeDidChange, object: nil)
		}
	}

	/// Resolves the active OKLCH surface and Light/Dark-adapted accent tokens.
	func resolvedOKLCHSurface(isDark: Bool) -> OKLCHDerivedSurface {
		OKLCHColorEngine.deriveSurface(
			hue: surfaceSeedHue,
			tintStrength: surfaceTintStrength,
			harmony: accentHarmony,
			accentMode: accentMode,
			customAccentHex: customAccentHex,
			isDark: isDark
		)
	}

	/// Applies a linked Mood Pin atomically (hue + tintStrength + accentHarmony, and badgeHarmony if surface-linked).
	func applyMoodPin(_ pin: MoodPin) {
		AppDefaults.store.set(OKLCHColorEngine.normalizeHue(pin.hue), forKey: Key.surfaceSeedHue)
		AppDefaults.store.set(OKLCHColorEngine.clampTintStrength(pin.tint), forKey: Key.surfaceTintStrength)
		AppDefaults.store.set(AccentSelectionMode.harmony.rawValue, forKey: Key.accentMode)
		AppDefaults.store.set(pin.harmony.rawValue, forKey: Key.accentHarmony)
		if badgeColorMode == .harmony {
			AppDefaults.store.set(pin.harmony.rawValue, forKey: Key.badgeHarmony)
			NotificationCenter.default.post(name: .badgeColorModeDidChange, object: nil)
		}
		NotificationCenter.default.post(name: .surfaceTintDidChange, object: nil)
		NotificationCenter.default.post(name: .accentColorDidChange, object: nil)
	}

	func resetAppearanceToDefaults() {
		AppDefaults.userInterfaceColorPalette = .automatic
		AppDefaults.store.set(OKLCHColorEngine.defaultSeedHue, forKey: Key.surfaceSeedHue)
		AppDefaults.store.set(0.0, forKey: Key.surfaceTintStrength)
		AppDefaults.store.set(AccentSelectionMode.harmony.rawValue, forKey: Key.accentMode)
		AppDefaults.store.set(AccentHarmony.matched.rawValue, forKey: Key.accentHarmony)
		AppDefaults.store.set(SurfacePalette.default.rawValue, forKey: Key.surfaceTint)
		AppDefaults.store.set(AccentColor.default.rawValue, forKey: Key.accentColor)
		NotificationCenter.default.post(name: .surfaceTintDidChange, object: nil)
		NotificationCenter.default.post(name: .accentColorDidChange, object: nil)
	}

	/// One-time non-destructive migration from legacy fixed SurfacePalette / AccentColor / Transparent badge settings.
	static func migrateAppearanceToOKLCHIfNeeded() {
		guard !store.bool(forKey: Key.didMigrateOKLCHAppearance) else { return }
		store.set(true, forKey: Key.didMigrateOKLCHAppearance)

		let legacySurface = SurfacePalette(rawValue: store.integer(forKey: Key.surfaceTint)) ?? .default
		switch legacySurface {
		case .default:
			break
		case .slate:
			store.set(235.0, forKey: Key.surfaceSeedHue)
			store.set(36.0, forKey: Key.surfaceTintStrength)
		case .sepia:
			store.set(78.0, forKey: Key.surfaceSeedHue)
			store.set(46.0, forKey: Key.surfaceTintStrength)
		case .forest:
			store.set(148.0, forKey: Key.surfaceSeedHue)
			store.set(42.0, forKey: Key.surfaceTintStrength)
		case .berry:
			store.set(348.0, forKey: Key.surfaceSeedHue)
			store.set(44.0, forKey: Key.surfaceTintStrength)
		}

		let legacyAccent = AccentColor(rawValue: store.integer(forKey: Key.accentColor)) ?? .default
		if legacyAccent != .default, let hex = legacyAccent.primaryHex {
			store.set(AccentSelectionMode.custom.rawValue, forKey: Key.accentMode)
			store.set(hex, forKey: Key.customAccentHex)
		}

		let legacyBadge = BadgeColorPalette(rawValue: store.integer(forKey: Key.badgeColorMode))
		if legacyBadge == .transparent {
			store.set(BadgeColorPalette.semantic.rawValue, forKey: Key.badgeColorMode)
			store.set(BadgePillStyle.outline.rawValue, forKey: Key.badgePillStyle)
		} else if legacyBadge == .accent {
			store.set(BadgeColorPalette.harmony.rawValue, forKey: Key.badgeColorMode)
		}
	}

	/// Which HighlightPalette an annotation's fixed color key resolves to.
	/// Posts synchronously on set, same contract as accentColor/surfaceTint
	/// above -- see those two setters' shared "Live-update pipeline shape"
	/// writeup in docs/app-chrome-palette.md, which now also covers this
	/// property.
	var highlightPalette: HighlightPalette {
		get {
			let rawValue = AppDefaults.store.integer(forKey: Key.highlightPalette)
			return HighlightPalette(rawValue: rawValue) ?? .default
		}
		set {
			AppDefaults.store.set(newValue.rawValue, forKey: Key.highlightPalette)
			NotificationCenter.default.post(name: .highlightPaletteDidChange, object: nil)
		}
	}

	/// Which of the three ToolbarStyle states the article reader's top nav
	/// bar and bottom toolbar render in -- see ToolbarStyle and
	/// SurfacePaletteNavigationBarAware. Default `.system`: a fresh install
	/// gets the bottom toolbar's simpler, always-correct plain-system
	/// behavior for both bars. Existing installs on a non-.default palette
	/// with the old useTintedNavigationBar on are migrated to `.tinted` once
	/// at launch -- see migrateToolbarStyleDefaultIfNeeded() below -- so this
	/// default doesn't silently strip an already-chosen palette's most
	/// visible chrome on upgrade.
	var toolbarStyle: ToolbarStyle {
		get {
			guard let rawValue = AppDefaults.string(for: Key.toolbarStyle),
				  let style = ToolbarStyle(rawValue: rawValue) else {
				return .system
			}
			return style
		}
		set {
			AppDefaults.setString(for: Key.toolbarStyle, newValue.rawValue)
			NotificationCenter.default.post(name: .surfaceTintDidChange, object: nil)
		}
	}

	/// Personalization plan item 6 ("Stats-visibility toggles"): one shared
	/// boolean consumed by both `MainTimelineCellData` (list) and
	/// `AO3PrefaceRenderer`/`ao3SyntheticPrefaceHTML` (reader), since both
	/// already route the same Ambrosia-derived fields (word count,
	/// completion, fandoms, ratings, warnings) through one shared
	/// row-building path. Default `true` -- today's behavior, unchanged
	/// until someone opts out.
	var statsVisible: Bool {
		get {
			return AppDefaults.bool(for: Key.statsVisible)
		}
		set {
			AppDefaults.setBool(for: Key.statsVisible, newValue)
			NotificationCenter.default.post(name: .statsVisibilityDidChange, object: nil)
		}
	}

	// MARK: - Current article theme

	/// Satisfies `ArticleThemeNameStoring` (Modules/ArticleTheming,
	/// Modularization Stage 0b) -- no body needed, this property already
	/// matches the protocol's `var currentThemeName: String? { get set }`
	/// exactly. See AppDelegate.swift for where `ArticleThemesManager.nameStorage`
	/// is injected with `self`.
	var currentThemeName: String? {
		get {
			return AppDefaults.string(for: Key.currentThemeName)
		}
		set {
			AppDefaults.setString(for: Key.currentThemeName, newValue)
		}
	}

	// MARK: - Sidebar and selection state (state restoration)

	var hideReadFeeds: Bool {
		get {
			AppDefaults.store.bool(forKey: Key.hideReadFeeds)
		}
		set {
			AppDefaults.store.set(newValue, forKey: Key.hideReadFeeds)
		}
	}

	var expandedContainers: Set<ContainerIdentifier> {
		get {
			guard let rawIdentifiers = AppDefaults.store.array(forKey: Key.expandedContainers) as? [[String: String]] else {
				return Set<ContainerIdentifier>()
			}
			let containerIdentifiers = rawIdentifiers.compactMap { ContainerIdentifier(userInfo: $0) }
			return Set(containerIdentifiers)
		}
		set {
			Self.logger.debug("AppDefaults: set expandedContainers: \(newValue)")
			let containerIdentifierUserInfos = newValue.compactMap { $0.userInfo }
			AppDefaults.store.set(containerIdentifierUserInfos, forKey: Key.expandedContainers)
		}
	}

	var smartFeedsHidingReadArticles: Set<String> {
		get {
			let smartFeedIDs = AppDefaults.store.array(forKey: Key.smartFeedsHidingReadArticles) as? [String] ?? []
			return Set(smartFeedIDs)
		}
		set {
			let array = Array(newValue)
			AppDefaults.store.set(array, forKey: Key.smartFeedsHidingReadArticles)
		}
	}

	var feedsHidingReadArticles: [String: Set<String>] { // Account id: Set<feed.feedID>
		get {
			guard let d = AppDefaults.store.dictionary(forKey: Key.feedsHidingReadArticles) as? [String: [String]] else {
				return [String: Set<String>]()
			}
			return d.mapValues { Set($0) }
		}
		set {
			let d = newValue.mapValues { Array($0) }
			AppDefaults.store.set(d, forKey: Key.feedsHidingReadArticles)
		}
	}

	var foldersShowingReadArticles: [String: Set<[String]>] { // Account id: Set<folder.pathNames>
		get {
			guard let d = AppDefaults.store.dictionary(forKey: Key.foldersShowingReadArticles) as? [String: [String]] else {
				return [String: Set<[String]>]()
			}
			return d.mapValues { Set($0.map { $0.components(separatedBy: AppDefaults.folderPathSeparator) }) }
		}
		set {
			let d = newValue.mapValues { $0.map { $0.joined(separator: AppDefaults.folderPathSeparator) } }
			AppDefaults.store.set(d, forKey: Key.foldersShowingReadArticles)
		}
	}

	var selectedSidebarItem: SidebarItemIdentifier? {
		get {
			guard let userInfo = AppDefaults.store.dictionary(forKey: Key.selectedSidebarItem) as? [String: String] else {
				return nil
			}
			return SidebarItemIdentifier(userInfo: userInfo)
		}
		set {
			guard let newValue else {
				AppDefaults.store.removeObject(forKey: Key.selectedSidebarItem)
				return
			}
			AppDefaults.store.set(newValue.userInfo, forKey: Key.selectedSidebarItem)
		}
	}

	var lastOpenedSmartShelf: SidebarItemIdentifier? {
		get {
			guard let userInfo = AppDefaults.store.dictionary(forKey: Key.lastOpenedSmartShelf) as? [String: String] else {
				return nil
			}
			return SidebarItemIdentifier(userInfo: userInfo)
		}
		set {
			guard let newValue else {
				AppDefaults.store.removeObject(forKey: Key.lastOpenedSmartShelf)
				return
			}
			AppDefaults.store.set(newValue.userInfo, forKey: Key.lastOpenedSmartShelf)
		}
	}

	var selectedArticle: ArticleSpecifier? {
		get {
			guard let d = AppDefaults.store.dictionary(forKey: Key.selectedArticle) as? [String: String] else {
				return nil
			}
			return ArticleSpecifier(dictionary: d)
		}
		set {
			guard let newValue else {
				AppDefaults.store.removeObject(forKey: Key.selectedArticle)
				return
			}
			AppDefaults.store.set(newValue.dictionary, forKey: Key.selectedArticle)
		}
	}

	// MARK: - Registered defaults

	@MainActor static func registerDefaults() {
		let defaults: [String: Any] = [Key.userInterfaceColorPalette: UserInterfaceColorPalette.automatic.rawValue,
										Key.timelineGroupByFeed: false,
										Key.refreshClearsReadArticles: true,
										Key.timelineNumberOfLines: 3,
										Key.timelineIconDimension: IconSize.medium.rawValue,
										Key.timelineTagDisplayMode: TagDisplayMode.badges.rawValue,
									Key.badgeColorMode: BadgeColorPalette.harmony.rawValue,
									Key.badgeHarmony: AccentHarmony.matched.rawValue,
									Key.badgePillStyle: BadgePillStyle.solid.rawValue,
									Key.surfaceSeedHue: OKLCHColorEngine.defaultSeedHue,
									Key.surfaceTintStrength: 0.0,
									Key.accentMode: AccentSelectionMode.harmony.rawValue,
									Key.accentHarmony: AccentHarmony.matched.rawValue,
										Key.accentColor: AccentColor.default.rawValue,
										Key.timelineSortDirection: ComparisonResult.orderedDescending.rawValue,
								Key.timelineSortField: ArticleSorter.SortField.date.rawValue,
										Key.articleFullscreenAvailable: false,
										Key.articleFullscreenEnabled: true,
										Key.includeOrphanedWorksInSearch: true,
										Key.articleBackSwipeEnabled: false,
										Key.articleFullscreenContextMenuEnabled: true,
									Key.articlePagingSwipeEnabled: true,
										Key.showFeedNameInReaderView: false,
									// Fresh-install defaults for the unified model. Top bar:
									// workInfo/tableOfContents/lock inline (3 of 4 slots) plus the
									// overflow menu (1 slot) pre-populated with theme, find,
									// checkForUpdates, annotations, ignore, readingStats,
									// scrollBack, scrollToTop, scrollToBottom, and settings.
									// Bottom bar: read, star, heart, and action inline (4 of 5 slots;
									// nextUnread hidden by default), overflow menu off.
									// Every other function/bar placement defaults off via
									// AppDefaults.bool(for:)'s implicit-false fallback, so only
									// the "on" cases need an explicit entry here.
									Key.toolbarTopUseOverflowMenu: true,
									Key.toolbarFnWorkInfoTop: true,
									Key.toolbarFnTableOfContentsTop: true,
									Key.toolbarFnLockTop: true,
									Key.toolbarFnThemeTopOverflow: true,
									Key.toolbarFnFindTopOverflow: true,
									Key.toolbarFnCheckForUpdatesTopOverflow: true,
									Key.toolbarFnAnnotationsTopOverflow: true,
									Key.toolbarFnIgnoreTopOverflow: true,
									Key.toolbarFnReadingStatsTopOverflow: true,
									Key.toolbarFnScrollBackTopOverflow: true,
									Key.toolbarFnScrollToTopTopOverflow: true,
									Key.toolbarFnScrollToBottomTopOverflow: true,
									Key.toolbarFnSettingsTopOverflow: true,
									Key.toolbarFnReadBottom: true,
									Key.toolbarFnStarBottom: true,
									Key.toolbarFnHeartBottom: true,
									Key.toolbarFnActionBottom: true,
									// Display order, one array per bar, registered from the
									// single defaultToolbarFunctionOrder(for:) source rather
									// than a fourth hand-copied literal -- see that function's
									// own doc comment for what previously held this order
									// (three independent hardcoded arrays).
									Key.toolbarTopFunctionOrder: AppDefaults.defaultToolbarFunctionOrder(for: .top).map(\.rawValue),
									Key.toolbarBottomFunctionOrder: AppDefaults.defaultToolbarFunctionOrder(for: .bottom).map(\.rawValue),
									Key.hideNotchInFullScreen: true,
									Key.pageCounterDisplayMode: PageCounterDisplayMode.percentage.rawValue,
									Key.showArticleScrollbar: ArticleScrollbarVisibility.whenNotFullScreen.rawValue,
									Key.toolbarStyle: ToolbarStyle.system.rawValue,
																	 Key.statsVisible: true,
																	 Key.readingTimeEnabled: false,
																	 Key.readingTimeBedtimeEnabled: false,
																	 Key.readingTimeDailyLimitMinutesByWeekday: "{\"1\":120,\"2\":120,\"3\":120,\"4\":120,\"5\":120,\"6\":120,\"7\":120}",
																	 // Default true preserves the pre-existing always-on
																	 // behavior for anyone upgrading into this build.
																	 Key.readingTimeDailyLimitEnabled: true,
									 Key.readingTimeTakeABreakMode: TakeABreakMode.off.rawValue,
									 Key.readingTimeBreakReadingMinutes: 15,
									 Key.readingTimeBreakEnforcedMinutes: 15,
																	 Key.readingStatsTrackingEnabled: true,
								// Text Replacement feature defaults -- see the Key block's own
								// comment above. Quote conversion (textReplacementQuoteConversionEnabled)
								// is intentionally absent here: AppDefaults.bool(for:)'s implicit-false
								// fallback already gives it the plan's required default off.
								// textReplacementApplyAutomatically's registered default is now
								// **false** (Part 8) -- this only governs a fresh install's
								// read-time fallback with nothing yet stored under this key.
								// Every existing user who upgrades into this build already has
								// (or, via migrateTextReplacementApplyAutomaticallyDefaultIfNeeded()
								// below, will already have by the time this value is read) an
								// explicit `true` written directly into the store, which always
								// wins over this registered fallback -- so this flip changes
								// fresh-install behavior only, never an upgrader's.
								Key.textReplacementApplyAutomatically: false,
								Key.textReplacementTypoFixesEnabled: true,
										// "System" (Themes/System.nnwtheme), not Self.defaultThemeName --
										// that constant is a sentinel meaning "use the app's built-in fallback
										// ArticleTheme.defaultTheme" (see ArticleThemesManager), a distinct
										// concept from "which theme a fresh install starts on." The bundle and
										// the fallback are the same design (byte-identical stylesheet and
										// template), so a stored name that no longer resolves lands on the
										// same look. Changing Self.defaultThemeName itself would repurpose
										// that fallback sentinel.
										Key.hapticsEnabled: true,
										Key.currentThemeName: "System",
									   Key.splitViewPreferredDisplayMode: UISplitViewController.DisplayMode.oneBesideSecondary.rawValue]
		AppDefaults.store.register(defaults: defaults)
		migrateAppearanceToOKLCHIfNeeded()
	}
}

extension AppDefaults {

	// MARK: - Codable-in-UserDefaults helpers

	static func decode<T: Decodable>(_ type: T.Type, key: String, default value: T) -> T {
		guard let string = string(for: key), let data = string.data(using: .utf8), let decoded = try? JSONDecoder().decode(type, from: data) else { return value }
		return decoded
	}

	static func encode<T: Encodable>(_ value: T, key: String) {
		guard let data = try? JSONEncoder().encode(value), let string = String(data: data, encoding: .utf8) else { return }
		setString(for: key, string)
	}

	// MARK: - First-run date and typed UserDefaults accessors

	static var firstRunDate: Date? {
		get {
			return date(for: Key.firstRunDate)
		}
		set {
			setDate(for: Key.firstRunDate, newValue)
		}
	}

	static func string(for key: String) -> String? {
		return AppDefaults.store.string(forKey: key)
	}

	static func setString(for key: String, _ value: String?) {
		AppDefaults.store.set(value, forKey: key)
	}

	static func stringArray(for key: String) -> [String]? {
		return AppDefaults.store.array(forKey: key) as? [String]
	}

	static func setStringArray(for key: String, _ value: [String]?) {
		AppDefaults.store.set(value, forKey: key)
	}

	static func bool(for key: String) -> Bool {
		return AppDefaults.store.bool(forKey: key)
	}

	static func setBool(for key: String, _ flag: Bool) {
		AppDefaults.store.set(flag, forKey: key)
	}

	static func int(for key: String) -> Int {
		return AppDefaults.store.integer(forKey: key)
	}

	static func setInt(for key: String, _ x: Int) {
		AppDefaults.store.set(x, forKey: key)
	}

	static func date(for key: String) -> Date? {
		return AppDefaults.store.object(forKey: key) as? Date
	}

	static func setDate(for key: String, _ date: Date?) {
		AppDefaults.store.set(date, forKey: key)
	}

	static func sortDirection(for key: String) -> ComparisonResult {
		let rawInt = int(for: key)
		if rawInt == ComparisonResult.orderedAscending.rawValue {
			return .orderedAscending
		}
		return .orderedDescending
	}

	static func setSortDirection(for key: String, _ value: ComparisonResult) {
		if value == .orderedAscending {
			setInt(for: key, ComparisonResult.orderedAscending.rawValue)
		} else {
			setInt(for: key, ComparisonResult.orderedDescending.rawValue)
		}
	}
}

/// See ArticleThemeNameStoring's declaration (Modules/ArticleTheming) for
/// why this seam exists -- AppDefaults stays app-target-only, so
/// ArticleThemesManager can't import it directly.
extension AppDefaults: ArticleThemeNameStoring {}

struct StateRestorationInfo {
	let hideReadFeeds: Bool
	let expandedContainers: Set<ContainerIdentifier>
	let selectedSidebarItem: SidebarItemIdentifier?
	let smartFeedsHidingReadArticles: Set<String>
	let feedsHidingReadArticles: [String: Set<String>]
	let foldersShowingReadArticles: [String: Set<[String]>]
	let selectedArticle: ArticleSpecifier?

	init(hideReadFeeds: Bool,
	     expandedContainers: Set<ContainerIdentifier>,
	     selectedSidebarItem: SidebarItemIdentifier?,
	     smartFeedsHidingReadArticles: Set<String>,
	     feedsHidingReadArticles: [String: Set<String>],
	     foldersShowingReadArticles: [String: Set<[String]>],
	     selectedArticle: ArticleSpecifier?) {
		self.hideReadFeeds = hideReadFeeds
		self.expandedContainers = expandedContainers
		self.selectedSidebarItem = selectedSidebarItem
		self.smartFeedsHidingReadArticles = smartFeedsHidingReadArticles
		self.feedsHidingReadArticles = feedsHidingReadArticles
		self.foldersShowingReadArticles = foldersShowingReadArticles
		self.selectedArticle = selectedArticle

		AppDefaults.logger.debug("AppDefaults: StateRestorationInfo:\nexpandedContainers: \(expandedContainers)\nselectedSidebarItem: \(selectedSidebarItem?.userInfo ?? [String: String]())\nsmartFeedsHidingReadArticles: \(smartFeedsHidingReadArticles)\nfeedsHidingReadArticles: \(feedsHidingReadArticles)\nfoldersShowingReadArticles: \(foldersShowingReadArticles)\nselectedArticle: \(selectedArticle?.dictionary ?? [String: String]())")
	}

	init() {
		self.init(hideReadFeeds: AppDefaults.shared.hideReadFeeds,
				  expandedContainers: AppDefaults.shared.expandedContainers,
				  selectedSidebarItem: AppDefaults.shared.selectedSidebarItem,
				  smartFeedsHidingReadArticles: AppDefaults.shared.smartFeedsHidingReadArticles,
				  feedsHidingReadArticles: AppDefaults.shared.feedsHidingReadArticles,
				  foldersShowingReadArticles: AppDefaults.shared.foldersShowingReadArticles,
				  selectedArticle: AppDefaults.shared.selectedArticle)
	}

}

enum TimelineStatusIndicatorMode: Int, CaseIterable, CustomStringConvertible, Sendable {
	case single = 0
	case stacked = 1

	var description: String {
		switch self {
		case .single:
			return NSLocalizedString("Single", comment: "Single priority status icon in timeline margin")
		case .stacked:
			return NSLocalizedString("Show All", comment: "Show all status icons stacked in timeline margin")
		}
	}
}
