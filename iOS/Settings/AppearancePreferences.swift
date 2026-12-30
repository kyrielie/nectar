//
//  AppearancePreferences.swift
//  Nectar
//

import UIKit

enum UserInterfaceColorPalette: Int, CustomStringConvertible, CaseIterable {
	case automatic = 0
	case light = 1
	case dark = 2

	var description: String {
		switch self {
		case .automatic:
			return NSLocalizedString("Automatic", comment: "Automatic")
		case .light:
			return NSLocalizedString("Light", comment: "Light")
		case .dark:
			return NSLocalizedString("Dark", comment: "Dark")
		}
	}
}

/// How the timeline card renders word count / completion / fandom / rating /
/// warnings. `.compact` is the default (today's single truncating line);
/// `.expanded` and `.badges` are alternative modes chosen via Settings →
/// Timeline Layout, independent of the number-of-lines slider, which continues
/// to govern the summary/description text.
enum TagDisplayMode: Int, CaseIterable, Sendable {
	/// Today's single truncating `metadataString`-style line.
	case compact = 1
	/// Word count / completion / fandom / rating / warnings, each on its own row.
	case expanded = 2
	/// Word count / completion stays on one line; fandom + rating + warnings
	/// wrap as small pill badges below it.
	case badges = 3

	var description: String {
		switch self {
		case .compact:
			return NSLocalizedString("Compact", comment: "Compact tag display mode")
		case .expanded:
			return NSLocalizedString("Expanded", comment: "Expanded tag display mode")
		case .badges:
			return NSLocalizedString("Badges", comment: "Badges tag display mode")
		}
	}
}

/// Replaces the old boolean `useTintedNavigationBar` with three
/// mutually-exclusive states, applied to both the article reader's top nav
/// bar and bottom toolbar together -- see `SurfacePaletteNavigationBarAware`
/// and `app-chrome-palette.md`. `system` takes the place of the old `false`
/// (plain system appearance, both bars translucent); `tinted` takes the
/// place of the old `true` (both bars filled from the active Surface
/// Palette's `navigationBarBackground`/`navigationBarTint`); `blend` is new
/// (both bars filled with the article's own resolved background color, via
/// `ArticleResolvedColors.current(isDark:)`). Named `system` rather than
/// `default` because `default` collides with Swift's `switch`/`case`
/// keyword in every exhaustive switch over this type.
enum ToolbarStyle: String, CaseIterable, Sendable {
	case system
	case blend
	case tinted

	var description: String {
		switch self {
		case .system:
			return NSLocalizedString("Default", comment: "Default toolbar style")
		case .blend:
			return NSLocalizedString("Blend", comment: "Blend toolbar style")
		case .tinted:
			return NSLocalizedString("Tinted", comment: "Tinted toolbar style")
		}
	}
}

/// Which of the article reader's two toolbars a ToolbarFunction placement
/// or query refers to. Replaces the formerly-implicit split between
/// ArticleToolbarToggle (top only) and BottomToolbarToggle (bottom only)
/// -- see ToolbarFunction's own doc comment for why unification requires
/// this explicit parameter rather than two disjoint enums.
enum ToolbarBar: Sendable {
	case top
	case bottom
}

/// A function assignable to the article reader's top toolbar, bottom
/// toolbar, or both at once -- see AppDefaults.isToolbarFunctionEnabled(_:on:)
/// and setToolbarFunctionEnabled(_:on:_:). Unifies the formerly-separate
/// ArticleToolbarToggle (theme...checkForUpdates, top only) and
/// BottomToolbarToggle (read...action, bottom only) into one type so a
/// function's identity no longer implies which bar it can appear on.
///
/// Each (function, bar) pair is an independent on/off switch, and unlike
/// the pre-unification model, the *same* function can be on for both
/// .top and .bottom simultaneously (duplicates across bars are allowed;
/// duplicates within the *same* bar are not -- there is exactly one Bool
/// per (function, bar), not a count).
///
/// String-backed (unlike CaseIterable alone would require) so a
/// person's chosen per-bar display order (AppDefaults.toolbarFunctionOrder(for:))
/// can be persisted as an array of stable identifiers rather than
/// depending on this enum's declaration order, which must stay free to
/// gain new cases without silently reordering anyone's existing choice.
/// Do not rename an existing rawValue once shipped -- that would orphan
/// it from any already-persisted order array the same way renaming a
/// UserDefaults key would.
enum ToolbarFunction: String, CaseIterable, Sendable, Codable {
	case theme
	case tableOfContents
	case find
	case prevNext
	case lock
	case annotations
	case settings
	case checkForUpdates
	case read
	case star
	case heart
	case nextUnread
	case action
	case scrollBack
	case scrollToTop
	case scrollToBottom
	/// Raw value stays "screenTimeRemaining": it is persisted in the toolbar order
	/// arrays, and the case was renamed from `screenTimeRemaining` when Screen Time became Reading Time.
	case readingTimeRemaining = "screenTimeRemaining"
	case readingStats
	/// "Ignore This Work" / "Ignore Author" for the open AO3 work (see
	/// `ArticleIgnoreActions`). Added after the original set, so it takes the
	/// default position at the end of each bar's order and is off everywhere
	/// until the person places it.
	case ignore
	/// Quick modal sheet with full AO3/article metadata, reading progress,
	/// annotation count, series memberships, and EPUB export.
	case workInfo
	/// Quick toggle for Hide Creator's Style (AO3 author workskin suppression).
	case hideAuthorStyle
	/// Per-work toggle to disable or re-enable render-time text replacements.
	case textReplacement
}

/// Single source of truth for each function's display name and icon --
/// previously duplicated between ArticleToolbarToggleCell/BottomToolbarToggleCell
/// (title) and ArticleToolbarPreviewCell (icons), and previously absent
/// entirely for the five bottom-bar cases (read/star/heart/nextUnread/
/// action had no centralized title/icon before unification -- each
/// bottom-bar cell hardcoded its own). Consumers: ToolbarFunctionCell,
/// ToolbarPreviewCell, ArticleViewController.rebuildOverflowMenu().
extension ToolbarFunction {

	var title: String {
		switch self {
		case .theme:
			return NSLocalizedString("Theme", comment: "Toolbar function: theme")
		case .tableOfContents:
			return NSLocalizedString("Table of Contents", comment: "Toolbar function: table of contents")
		case .find:
			return NSLocalizedString("Find in Work", comment: "Toolbar function: find")
		case .prevNext:
			return NSLocalizedString("Previous & Next Work", comment: "Toolbar function: previous and next article")
		case .lock:
			return NSLocalizedString("Lock Gestures", comment: "Toolbar function: lock gestures")
		case .annotations:
			return NSLocalizedString("Highlights", comment: "Toolbar function: annotations")
		case .settings:
			return NSLocalizedString("Settings", comment: "Toolbar function: settings")
		case .checkForUpdates:
			return NSLocalizedString("Check for Updates", comment: "Toolbar function: check for updates")
		case .read:
			return NSLocalizedString("Toggle Read", comment: "Toolbar function: toggle read")
		case .star:
			return NSLocalizedString("Read Later", comment: "Toolbar function: read later")
		case .heart:
			return NSLocalizedString("Loved", comment: "Toolbar function: loved")
		case .nextUnread:
			return NSLocalizedString("Next Unread", comment: "Toolbar function: next unread")
		case .action:
			return NSLocalizedString("Share", comment: "Toolbar function: share/action")
		case .scrollBack:
			return NSLocalizedString("Scroll Back", comment: "Toolbar function: scroll back to previous jump position")
		case .scrollToTop:
			return NSLocalizedString("Scroll to Top", comment: "Toolbar function: scroll to top of article")
		case .scrollToBottom:
			return NSLocalizedString("Scroll to Bottom", comment: "Toolbar function: scroll to bottom of article")
		case .readingTimeRemaining:
			return NSLocalizedString("Reading Time Remaining", comment: "Toolbar function: reading time remaining")
		case .readingStats:
			return NSLocalizedString("Reading Stats", comment: "Toolbar function: reading stats")
		case .ignore:
			return NSLocalizedString("Ignore Work or Author", comment: "Toolbar function: hide future feed items for the open AO3 work or its author")
		case .workInfo:
			return NSLocalizedString("Work Info", comment: "Toolbar function: show full metadata and actions for the current work")
		case .hideAuthorStyle:
			return NSLocalizedString("Creator's Style", comment: "Toolbar function: toggle AO3 author workskin")
		case .textReplacement:
			return NSLocalizedString("Text Replacement", comment: "Toolbar function: toggle render-time text replacement for the current work")
		}
	}

	/// Static icon for this function. .lock and .prevNext have
	/// runtime-only meaning beyond this (lock's open/closed state,
	/// prevNext's available/unavailable state) -- callers that need that
	/// dynamic state (ArticleViewController.rebuildOverflowMenu()) build
	/// their own UIAction for those two cases instead of using this
	/// property. Safe for ToolbarPreviewCell, which never shows dynamic
	/// state (see its own doc comment on the lock preview always being
	/// unlocked).
	///
	/// read/star/heart/nextUnread/action icons and titles are carried
	/// over verbatim from BottomToolbarPreviewCell.configure()'s
	/// `candidates` array and BottomToolbarToggleCell.title(for:)
	/// respectively (confirmed by reading both), not guessed --
	/// Assets.Images.circleOpen/starOpen/heartOpen/nextUnread/action, and
	/// "Read Later" for .star specifically (not "Toggle Starred" --
	/// Assets.Images.starOpen's own historical-naming comment explains
	/// the bookmark-vs-star mismatch between the asset name and the
	/// display copy).
	@MainActor
	var icon: UIImage? {
		switch self {
		case .theme: return Assets.Images.theme
		case .tableOfContents: return Assets.Images.tableOfContents
		case .find: return Assets.Images.findInArticle
		case .prevNext: return Assets.Images.nextArticle
		case .lock: return UIImage(systemName: "lock.open")
		case .annotations: return Assets.Images.annotations
		case .settings: return Assets.Images.settings
		case .checkForUpdates: return Assets.Images.checkForUpdates
		case .read: return Assets.Images.circleOpen
		case .star: return Assets.Images.starOpen
		case .heart: return Assets.Images.heartOpen
		case .nextUnread: return Assets.Images.nextUnread
		case .action: return Assets.Images.action
		case .scrollBack: return Assets.Images.scrollBack
		case .scrollToTop: return Assets.Images.scrollToTop
		case .scrollToBottom: return Assets.Images.scrollToBottom
		case .readingTimeRemaining: return UIImage(systemName: "timer")
		case .readingStats: return UIImage(systemName: "chart.bar")
		case .ignore: return UIImage(systemName: "eye.slash")
		case .workInfo: return UIImage(systemName: "info.circle")
		case .hideAuthorStyle: return UIImage(systemName: "doc.richtext")
		case .textReplacement: return UIImage(systemName: "text.badge.checkmark")
		}
	}
}
