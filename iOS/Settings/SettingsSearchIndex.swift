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
	case ambrosiaFeedMode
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

	init(
		id: String,
		title: String,
		breadcrumb: [String],
		keywords: [String],
		systemImage: String,
		badgeColor: Color,
		destination: SettingsDestination? = nil,
		dialogAction: SettingsSearchDialogAction? = nil
	) {
		self.id = id
		self.title = title
		self.breadcrumb = breadcrumb
		self.keywords = keywords
		self.systemImage = systemImage
		self.badgeColor = badgeColor
		self.destination = destination
		self.dialogAction = dialogAction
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
			id: "timeline-layout",
			title: NSLocalizedString("Timeline Layout", comment: "Timeline Layout"),
			breadcrumb: ["Timeline"],
			keywords: ["lines", "tags", "badges", "stats", "word count", "preview"],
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
			keywords: ["top bar", "bottom bar", "overflow", "buttons", "reorder", "reset"],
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
			keywords: ["y/n", "reader insert", "typos", "quotes", "find and replace"],
			systemImage: "textformat.abc",
			badgeColor: .pink,
			destination: .textReplacement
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
			keywords: ["annotations", "highlight", "palette", "popup", "export", "csv"],
			systemImage: "highlighter",
			badgeColor: .orange,
			destination: .annotations
		),

		// Appearance
		SettingsSearchItem(
			id: "appearance-palette",
			title: NSLocalizedString("Color Palette", comment: "Color Palette"),
			breadcrumb: ["Appearance"],
			keywords: ["dark", "light", "automatic", "surface", "toolbar style", "blend", "tinted"],
			systemImage: "paintpalette.fill",
			badgeColor: .pink,
			destination: .colorPalette
		),
		SettingsSearchItem(
			id: "appearance-accent",
			title: NSLocalizedString("Accent Color", comment: "Accent Color"),
			breadcrumb: ["Appearance"],
			keywords: ["tint", "badge colors", "rose pine", "slate", "forest", "berry", "ocean"],
			systemImage: "drop.halffull",
			badgeColor: .blue,
			destination: .accentColor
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
			badgeColor: .purple
		),

		// Troubleshooting
		SettingsSearchItem(
			id: "troubleshooting-errors",
			title: NSLocalizedString("Error Log", comment: "Error Log"),
			breadcrumb: ["Troubleshooting"],
			keywords: ["errors", "diagnostics", "copy"],
			systemImage: "exclamationmark.bubble.fill",
			badgeColor: .red,
			destination: .errorLog
		),
		SettingsSearchItem(
			id: "troubleshooting-activity",
			title: NSLocalizedString("Activity Log", comment: "Activity Log"),
			breadcrumb: ["Troubleshooting"],
			keywords: ["network", "refresh", "sync", "history"],
			systemImage: "clock.arrow.circlepath",
			badgeColor: .orange,
			destination: .activityLog
		),
		SettingsSearchItem(
			id: "troubleshooting-current-activity",
			title: NSLocalizedString("Current Activity", comment: "Current Activity"),
			breadcrumb: ["Troubleshooting"],
			keywords: ["in progress", "refresh", "downloads", "network"],
			systemImage: "arrow.triangle.2.circlepath",
			badgeColor: .blue,
			destination: .currentActivity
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
			breadcrumb: ["Storage & Backup"],
			keywords: ["history", "privacy", "activity", "search history", "retention", "clear", "delete"],
			systemImage: "hand.raised.fill",
			badgeColor: .purple,
			destination: .historyPrivacy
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
		)
	]

	static func results(for query: String) -> [SettingsSearchItem] {
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return [] }
		return allItems.filter { $0.matches(trimmed) }
	}
}
