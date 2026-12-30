//
//  SettingsSearchIndex.swift
//  NetNewsWire-iOS
//
//  Searchable index of settings items and nested subpage paths for `SettingsView`,
//  providing Aidoku-style breadcrumb results when searching.
//

import SwiftUI

enum SettingsSearchDialogAction: Equatable {
	case importAO3LinksInWorks
}

enum SettingsSearchInlineControl: Equatable {
	case pickerSortBy
	case pickerSortOrder
	case toggleOpenLinksInNectar
	case toggleDisableArticleLinks
	case toggleShowShelfNameInReader
	case toggleHaptics
	case toggleAutoDownloadAmbrosiaBooks
	case actionImportOPML
	case actionExportOPML
	case actionExportLibrary
	case actionBackup
	case actionRestoreBackup
	case actionGuide
}

struct SettingsSearchItem: Identifiable {
	let id: String
	let title: String
	let breadcrumb: [String]
	let keywords: [String]
	let systemImage: String
	let badgeColor: Color
	let destination: SettingsDestination?
	let dialogAction: SettingsSearchDialogAction?
	let inlineControl: SettingsSearchInlineControl?

	var isInteractive: Bool {
		destination != nil || dialogAction != nil || inlineControl != nil
	}

	init(
		id: String,
		title: String,
		breadcrumb: [String],
		keywords: [String],
		systemImage: String,
		badgeColor: Color,
		destination: SettingsDestination? = nil,
		dialogAction: SettingsSearchDialogAction? = nil,
		inlineControl: SettingsSearchInlineControl? = nil
	) {
		self.id = id
		self.title = title
		self.breadcrumb = breadcrumb
		self.keywords = keywords
		self.systemImage = systemImage
		self.badgeColor = badgeColor
		self.destination = destination
		self.dialogAction = dialogAction
		self.inlineControl = inlineControl
	}

	func matches(_ query: String) -> Bool {
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return false }
		if title.localizedCaseInsensitiveContains(trimmed) { return true }
		if breadcrumb.contains(where: { $0.localizedCaseInsensitiveContains(trimmed) }) { return true }
		return keywords.contains(where: { $0.localizedCaseInsensitiveContains(trimmed) })
	}
}

enum SettingsSearchIndex {

	static let allItems: [SettingsSearchItem] = [
		// Archive of Our Own
		SettingsSearchItem(
			id: "ao3-account",
			title: NSLocalizedString("Archive of Our Own Account", comment: "AO3 account row"),
			breadcrumb: ["Archive of Our Own"],
			keywords: ["ao3", "login", "sign in", "session", "kudos", "comment", "chapter comments", "epub", "cloudflare", "verification", "ignore", "attention"],
			systemImage: "person.crop.circle.fill",
			badgeColor: .red,
			destination: .ao3Account
		),
		SettingsSearchItem(
			id: "ao3-attention",
			title: NSLocalizedString("Works Needing Attention", comment: "AO3 settings: works needing attention row title"),
			breadcrumb: ["Archive of Our Own", "Account"],
			keywords: ["ao3", "pending", "regression", "missing", "retry"],
			systemImage: "exclamationmark.triangle.fill",
			badgeColor: .orange,
			destination: .ao3WorksNeedingAttention
		),

		// Timeline
		SettingsSearchItem(
			id: "timeline-sort-by",
			title: NSLocalizedString("Sort By", comment: "Sort By"),
			breadcrumb: ["Timeline"],
			keywords: ["sort", "date", "title", "word count", "words", "author", "kudos", "hits", "bookmarks"],
			systemImage: "arrow.up.arrow.down",
			badgeColor: .blue,
			inlineControl: .pickerSortBy
		),
		SettingsSearchItem(
			id: "timeline-sort-order",
			title: NSLocalizedString("Order", comment: "Order"),
			breadcrumb: ["Timeline"],
			keywords: ["sort", "direction", "ascending", "descending", "newest", "oldest"],
			systemImage: "line.3.horizontal.decrease",
			badgeColor: .cyan,
			inlineControl: .pickerSortOrder
		),
		SettingsSearchItem(
			id: "timeline-layout",
			title: NSLocalizedString("Timeline Layout", comment: "Timeline Layout"),
			breadcrumb: ["Timeline"],
			keywords: ["lines", "tags", "badges", "badge colors", "solid", "translucent", "outline", "harmony", "stats", "word count", "preview"],
			systemImage: "list.bullet.rectangle.fill",
			badgeColor: .indigo,
			destination: .timelineLayout
		),
		SettingsSearchItem(
			id: "tag-blacklist",
			title: NSLocalizedString("Tag & Metadata Blacklist", comment: "Tag & Metadata Blacklist"),
			breadcrumb: ["Timeline"],
			keywords: ["tag", "blacklist", "mute", "hide", "filter", "fandom", "relationship", "character", "rating", "warning", "author"],
			systemImage: "eye.slash.fill",
			badgeColor: .red,
			destination: .tagBlocklist
		),

		// Reader
		SettingsSearchItem(
			id: "works-theme",
			title: NSLocalizedString("Theme", comment: "Theme"),
			breadcrumb: ["Reader"],
			keywords: ["font", "serif", "sans", "size", "line spacing", "margins", "colors", "creator style", "dark mode"],
			systemImage: "doc.richtext.fill",
			badgeColor: .purple,
			destination: .articleTheme
		),
		SettingsSearchItem(
			id: "works-toolbars",
			title: NSLocalizedString("Toolbars", comment: "Toolbars"),
			breadcrumb: ["Reader"],
			keywords: ["top bar", "bottom bar", "reader bar", "toolbar style", "blend", "tinted", "overflow", "buttons", "reorder", "reset"],
			systemImage: "menubar.rectangle",
			badgeColor: .indigo,
			destination: .toolbars
		),
		SettingsSearchItem(
			id: "works-fullscreen",
			title: NSLocalizedString("Full Screen Reading", comment: "Full Screen Reading"),
			breadcrumb: ["Reader"],
			keywords: ["swipe", "paging", "context menu", "scrollbar", "page counter", "notch"],
			systemImage: "arrow.up.left.and.arrow.down.right",
			badgeColor: .green,
			destination: .fullScreenReading
		),
		SettingsSearchItem(
			id: "works-text-replacement",
			title: NSLocalizedString("Text Replacement", comment: "Text Replacement"),
			breadcrumb: ["Reader"],
			keywords: ["y/n", "reader insert", "quotes", "find and replace", "overrides", "per-work"],
			systemImage: "textformat.abc",
			badgeColor: .pink,
			destination: .textReplacement
		),
		SettingsSearchItem(
			id: "reader-open-links-in-nectar",
			title: NSLocalizedString("Open Links in Nectar", comment: "Open Links in Nectar"),
			breadcrumb: ["Reader"],
			keywords: ["safari", "browser", "external", "links", "in-app"],
			systemImage: "safari.fill",
			badgeColor: .blue,
			inlineControl: .toggleOpenLinksInNectar
		),
		SettingsSearchItem(
			id: "reader-disable-links",
			title: NSLocalizedString("Disable Links in Works", comment: "Disable Links in Works"),
			breadcrumb: ["Reader"],
			keywords: ["links", "taps", "disable", "accidental"],
			systemImage: "link.badge.plus",
			badgeColor: .red,
			inlineControl: .toggleDisableArticleLinks
		),
		SettingsSearchItem(
			id: "works-import-ao3-links",
			title: NSLocalizedString("Import AO3 Links in Works", comment: "Setting label for importing AO3 work or series links tapped inside a work"),
			breadcrumb: ["Reader"],
			keywords: ["ao3", "links", "import", "works", "series", "tap", "modal"],
			systemImage: "square.and.arrow.down.fill",
			badgeColor: .orange,
			dialogAction: .importAO3LinksInWorks
		),
		SettingsSearchItem(
			id: "reader-show-shelf-name",
			title: NSLocalizedString("Show Shelf Name in Reader View", comment: "Show Shelf Name in Reader View"),
			breadcrumb: ["Reader"],
			keywords: ["shelf", "feed", "header", "reader"],
			systemImage: "tag.fill",
			badgeColor: .teal,
			inlineControl: .toggleShowShelfNameInReader
		),

		// Reading Activity
		SettingsSearchItem(
			id: "works-reading-time",
			title: NSLocalizedString("Reading Time", comment: "Reading Time"),
			breadcrumb: ["Reading Activity"],
			keywords: ["daily limit", "bedtime", "break", "reminder", "indicator", "lockout"],
			systemImage: "hourglass",
			badgeColor: .cyan,
			destination: .readingTime
		),
		SettingsSearchItem(
			id: "works-reading-stats",
			title: NSLocalizedString("Reading Stats", comment: "Reading Stats"),
			breadcrumb: ["Reading Activity"],
			keywords: ["words", "streak", "heatmap", "fandom", "tags", "monthly"],
			systemImage: "chart.bar.fill",
			badgeColor: .indigo,
			destination: .readingStats
		),
		SettingsSearchItem(
			id: "works-activity-history",
			title: NSLocalizedString("Activity History", comment: "Activity History"),
			breadcrumb: ["Reading Activity"],
			keywords: ["history", "sessions", "activity", "log", "timeline", "searches", "imports"],
			systemImage: "clock.fill",
			badgeColor: .purple,
			destination: .activityHistory
		),
		SettingsSearchItem(
			id: "works-all-highlights",
			title: NSLocalizedString("All Highlights", comment: "All Highlights"),
			breadcrumb: ["Reading Activity"],
			keywords: ["annotations", "highlights", "notes", "quotes", "bookmarks"],
			systemImage: "text.quote",
			badgeColor: .yellow,
			destination: .allHighlights
		),
		SettingsSearchItem(
			id: "works-annotations",
			title: NSLocalizedString("Highlights & Notes", comment: "Highlights & Notes"),
			breadcrumb: ["Reading Activity"],
			keywords: ["annotations", "highlight", "palette", "popup", "export", "csv", "epub", "export annotations", "include annotations"],
			systemImage: "highlighter",
			badgeColor: .orange,
			destination: .annotations
		),

		// Appearance
		SettingsSearchItem(
			id: "appearance-unified",
			title: NSLocalizedString("Appearance", comment: "Appearance settings row"),
			breadcrumb: ["Appearance"],
			keywords: ["dark", "light", "automatic", "surface", "tint", "color wheel", "mood pins", "accent", "harmony", "custom color", "color palette", "slate", "parchment", "sage", "berry", "twilight", "terracotta", "noir teal", "ink"],
			systemImage: "paintpalette.fill",
			badgeColor: .pink,
			destination: .appearance
		),
		SettingsSearchItem(
			id: "appearance-widgets",
			title: NSLocalizedString("Widgets", comment: "Widgets"),
			breadcrumb: ["Appearance"],
			keywords: ["widget", "home screen", "lock screen", "plain sentence", "random book", "rating ceiling", "rotation", "on this day"],
			systemImage: "square.grid.2x2.fill",
			badgeColor: .teal,
			destination: .widgets
		),
		SettingsSearchItem(
			id: "appearance-haptics",
			title: NSLocalizedString("Haptic Feedback", comment: "Haptic Feedback toggle"),
			breadcrumb: ["Appearance"],
			keywords: ["haptics", "vibration", "taptic", "feedback"],
			systemImage: "waveform",
			badgeColor: .purple,
			inlineControl: .toggleHaptics
		),

		// Troubleshooting
		SettingsSearchItem(
			id: "troubleshooting-errors",
			title: NSLocalizedString("Error Log", comment: "Error Log"),
			breadcrumb: ["Troubleshooting"],
			keywords: ["errors", "diagnostics", "copy", "clear", "activity log", "current activity", "sync", "refresh", "network", "rate limit", "429"],
			systemImage: "exclamationmark.bubble.fill",
			badgeColor: .red,
			destination: .errorLog
		),
		SettingsSearchItem(
			id: "troubleshooting-stats",
			title: NSLocalizedString("Library Stats & Storage", comment: "Library Stats & Storage"),
			breadcrumb: ["Troubleshooting"],
			keywords: ["database", "vacuum", "feeds", "works", "size", "storage", "manage", "cache", "html", "space", "orphaned", "full-text", "fts", "search index"],
			systemImage: "internaldrive.fill",
			badgeColor: .gray,
			destination: .accountStats
		),
		SettingsSearchItem(
			id: "troubleshooting-library-cleanup",
			title: NSLocalizedString("Library Cleanup", comment: "Library Cleanup"),
			breadcrumb: ["Troubleshooting"],
			keywords: ["duplicates", "cleanup", "anthologies", "unfetchable", "library"],
			systemImage: "sparkles",
			badgeColor: .blue,
			destination: .libraryCleanup
		),
		SettingsSearchItem(
			id: "troubleshooting-dinosaurs",
			title: NSLocalizedString("Dinosaurs", comment: "Dinosaurs"),
			breadcrumb: ["Troubleshooting"],
			keywords: ["inactive", "stale", "feeds"],
			systemImage: "fossil.shell.fill",
			badgeColor: .green,
			destination: .dinosaurs
		),

		// Storage & Backup
		SettingsSearchItem(
			id: "storage-backup",
			title: NSLocalizedString("Backup", comment: "Backup"),
			breadcrumb: ["Storage & Backup"],
			keywords: ["backup", "export", "zip", "save", "archive"],
			systemImage: "externaldrive.fill.badge.plus",
			badgeColor: .blue,
			inlineControl: .actionBackup
		),
		SettingsSearchItem(
			id: "storage-restore-backup",
			title: NSLocalizedString("Restore from Backup…", comment: "Restore from Backup…"),
			breadcrumb: ["Storage & Backup"],
			keywords: ["restore", "backup", "import", "zip", "recover"],
			systemImage: "arrow.counterclockwise.circle.fill",
			badgeColor: .orange,
			inlineControl: .actionRestoreBackup
		),
		SettingsSearchItem(
			id: "storage-automatic-backups",
			title: NSLocalizedString("Automatic Backups", comment: "Automatic Backups"),
			breadcrumb: ["Storage & Backup"],
			keywords: ["backup", "automatic", "schedule", "icloud", "folder", "retention", "sqlite"],
			systemImage: "clock.arrow.2.circlepath",
			badgeColor: .blue,
			destination: .automaticBackups
		),
		SettingsSearchItem(
			id: "storage-history-privacy",
			title: NSLocalizedString("History & Privacy", comment: "History & Privacy"),
			breadcrumb: ["Reading Activity", "Activity History"],
			keywords: ["history", "privacy", "activity", "search history", "retention", "clear", "delete"],
			systemImage: "hand.raised.fill",
			badgeColor: .purple,
			destination: .historyPrivacy
		),

		// Import & Export
		SettingsSearchItem(
			id: "import-opml",
			title: NSLocalizedString("Import OPML File", comment: "Import OPML File"),
			breadcrumb: ["Import & Export"],
			keywords: ["opml", "import", "feeds", "subscriptions"],
			systemImage: "square.and.arrow.down.fill",
			badgeColor: .blue,
			inlineControl: .actionImportOPML
		),
		SettingsSearchItem(
			id: "export-opml",
			title: NSLocalizedString("Export OPML File", comment: "Export OPML File"),
			breadcrumb: ["Import & Export"],
			keywords: ["opml", "export", "feeds", "subscriptions"],
			systemImage: "square.and.arrow.up.fill",
			badgeColor: .teal,
			inlineControl: .actionExportOPML
		),
		SettingsSearchItem(
			id: "export-library",
			title: NSLocalizedString("Export Library", comment: "Export Library"),
			breadcrumb: ["Import & Export"],
			keywords: ["export", "library", "csv", "sqlite", "works"],
			systemImage: "tray.and.arrow.up.fill",
			badgeColor: .indigo,
			inlineControl: .actionExportLibrary
		),
		SettingsSearchItem(
			id: "import-ambrosia-auto-download",
			title: NSLocalizedString("Auto-Download Ambrosia Books", comment: "Ambrosia LAN auto-prefetch toggle"),
			breadcrumb: ["Import & Export"],
			keywords: ["ambrosia", "wifi", "wi-fi", "lan", "prefetch", "auto-download", "books", "sync"],
			systemImage: "wifi",
			badgeColor: .teal,
			inlineControl: .toggleAutoDownloadAmbrosiaBooks
		),

		// Help
		SettingsSearchItem(
			id: "help-about",
			title: NSLocalizedString("About Nectar", comment: "About Nectar"),
			breadcrumb: ["Help"],
			keywords: ["version", "credits", "license", "open source"],
			systemImage: "info.circle.fill",
			badgeColor: .gray,
			destination: .about
		),
		SettingsSearchItem(
			id: "help-guide",
			title: NSLocalizedString("Guide", comment: "Guide"),
			breadcrumb: ["Help"],
			keywords: ["guide", "tour", "help", "walkthrough", "tutorial"],
			systemImage: "book.fill",
			badgeColor: .blue,
			inlineControl: .actionGuide
		)
	]

	static func results(for query: String) -> [SettingsSearchItem] {
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return [] }
		return allItems.filter { $0.matches(trimmed) }
	}
}
