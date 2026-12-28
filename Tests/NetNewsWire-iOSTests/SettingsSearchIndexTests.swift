//
//  SettingsSearchIndexTests.swift
//  NetNewsWire-iOSTests
//
//  Verifies Settings search index entries including dialog-backed settings.
//

import Testing
@testable import Nectar

@Suite("SettingsSearchIndex")
@MainActor
struct SettingsSearchIndexTests {

	@Test("SettingsSearchIndex indexes Import AO3 Links in Works with its dialog action")
	func indexesImportAO3LinksInWorks() {
		let matches = SettingsSearchIndex.results(for: "Import AO3 Links")
		let item = matches.first { $0.id == "works-import-ao3-links" }
		#expect(item != nil)
		#expect(item?.title == "Import AO3 Links in Works")
		#expect(item?.breadcrumb == ["Reader"])
		#expect(item?.dialogAction == .importAO3LinksInWorks)
		#expect(item?.destination == nil)
	}

	@Test("SettingsSearchIndex indexes Automatic Backups, History & Privacy, and Activity History")
	func indexesBackupAndHistoryDestinations() {
		let backup = SettingsSearchIndex.results(for: "Automatic Backups").first { $0.id == "storage-automatic-backups" }
		#expect(backup?.destination == .automaticBackups)

		let privacy = SettingsSearchIndex.results(for: "History & Privacy").first { $0.id == "storage-history-privacy" }
		#expect(privacy?.destination == .historyPrivacy)
		#expect(privacy?.breadcrumb == ["Reading Activity", "Activity History"])

		let activity = SettingsSearchIndex.results(for: "Activity History").first { $0.id == "works-activity-history" }
		#expect(activity?.destination == .activityHistory)
	}

	@Test("SettingsSearchIndex routes legacy Activity Log and Current Activity searches to Error Log")
	func routesLegacyLogQueriesToErrorLog() {
		let activityLogMatches = SettingsSearchIndex.results(for: "Activity Log")
		#expect(activityLogMatches.contains { $0.id == "troubleshooting-errors" && $0.destination == .errorLog })
		#expect(!activityLogMatches.contains { $0.id == "troubleshooting-activity" })

		let currentActivityMatches = SettingsSearchIndex.results(for: "Current Activity")
		#expect(currentActivityMatches.contains { $0.id == "troubleshooting-errors" && $0.destination == .errorLog })
		#expect(!currentActivityMatches.contains { $0.id == "troubleshooting-current-activity" })
	}

	@Test("Every SettingsSearchIndex item has an interactive destination, dialogAction, or inlineControl")
	func everyItemIsInteractive() {
		for item in SettingsSearchIndex.allItems {
			#expect(item.isInteractive, "SettingsSearchItem \(item.id) has no destination, dialogAction, or inlineControl")
		}
	}

	@Test("SettingsSearchIndex indexes Haptic Feedback, root controls, and EPUB annotation export")
	func indexesRootControlsAndAnnotationsEPUBExport() {
		let haptics = SettingsSearchIndex.results(for: "Haptic").first { $0.id == "appearance-haptics" }
		#expect(haptics?.inlineControl == .toggleHaptics)

		let sortBy = SettingsSearchIndex.results(for: "Sort By").first { $0.id == "timeline-sort-by" }
		#expect(sortBy?.inlineControl == .pickerSortBy)

		let backup = SettingsSearchIndex.results(for: "Backup").first { $0.id == "storage-backup" }
		#expect(backup?.inlineControl == .actionBackup)

		let opml = SettingsSearchIndex.results(for: "OPML")
		#expect(opml.contains { $0.id == "import-opml" && $0.inlineControl == .actionImportOPML })
		#expect(opml.contains { $0.id == "export-opml" && $0.inlineControl == .actionExportOPML })

		let ambrosia = SettingsSearchIndex.results(for: "Ambrosia").first { $0.id == "import-ambrosia-auto-download" }
		#expect(ambrosia?.inlineControl == .toggleAutoDownloadAmbrosiaBooks)

		let guide = SettingsSearchIndex.results(for: "Guide").first { $0.id == "help-guide" }
		#expect(guide?.inlineControl == .actionGuide)

		let epub = SettingsSearchIndex.results(for: "epub")
		#expect(epub.contains { $0.id == "works-annotations" && $0.destination == .annotations })
	}
}
