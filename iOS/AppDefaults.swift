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
		static let toolbarFnTextReplacementTop = "toolbarFnTextReplacementTop"
		static let toolbarFnTextReplacementTopOverflow = "toolbarFnTextReplacementTopOverflow"
		static let toolbarFnTextReplacementBottom = "toolbarFnTextReplacementBottom"
		static let toolbarFnTextReplacementBottomOverflow = "toolbarFnTextReplacementBottomOverflow"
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
		static let lastSerifFontFamilyName = "ArticleThemeListView.lastSerifFontFamilyName"
		static let lastSansFontFamilyName = "ArticleThemeListView.lastSansFontFamilyName"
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
		static let textReplacementDisabledBookKeys = "textReplacementDisabledBookKeys"
		// MARK: - Refresh, theme, and state restoration
		static let lastRefresh = "lastRefresh"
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
	/// - `readingTimeRecurringBreakEndDate`, `readingTimeSecondsSinceLastBreak`,
	///   `readingTimeLastResignDate`: live Take a Break runtime state
	///   (an in-progress enforced break, a running counter, a last-resign
	///   timestamp). Replaying them onto another device could start or
	///   end a lockout there for no reason the person chose. The Take a
	///   Break settings themselves are included below.
	/// - `lastImportManualShelfFeedID`: last-used shelf for the Smart Add
	///   import sheet. Ephemeral per-device state whose feedID points at
	///   nothing on another device.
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
		Key.textReplacementDisabledBookKeys,
		Key.hideNotchInFullScreen,
		Key.pageCounterDisplayMode,
		Key.disableArticleLinks,
		Key.ao3WorkLinkTapBehavior,
		Key.showArticleScrollbar,
		Key.articleThemeOverrides,
		Key.lastSerifFontFamilyName,
		Key.lastSansFontFamilyName,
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

	/// Keys intentionally excluded from backup export/restore (device-local
	/// lifecycle timestamps, ephemeral UI/session restoration, migration flags,
	/// and retired legacy toolbar keys). AppDefaultsBackupTests enforces that
	/// every declared AppDefaults.Key belongs to either `backupEligibleKeys`
	/// or `nonBackupKeys`.
	static let nonBackupKeys: Set<String> = [
		Key.firstRunDate,
		Key.didMigrateOKLCHAppearance,
		Key.lastImageCacheFlushDate,
		Key.lastRefresh,
		Key.selectedArticle,
		Key.selectedSidebarItem,
		Key.lastOpenedSmartShelf,
		Key.lastOpenedArticleIDsByShelf,
		Key.hideReadFeeds,
		Key.expandedContainers,
		Key.smartFeedsHidingReadArticles,
		Key.feedsHidingReadArticles,
		Key.foldersShowingReadArticles,
		Key.splitViewPreferredDisplayMode,
		Key.readingTimeRecurringBreakEndDate,
		Key.readingTimeSecondsSinceLastBreak,
		Key.readingTimeLastResignDate,
		Key.lastImportManualShelfFeedID,
		Key.toolbarConfigurationMigratedV1,
		Key.toolbarTopUseOverflowMenu,
		Key.toolbarBottomUseOverflowMenu,
		Key.toolbarTopFunctionOrder,
		Key.toolbarBottomFunctionOrder
	]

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
