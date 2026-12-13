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

		let activity = SettingsSearchIndex.results(for: "Activity History").first { $0.id == "works-activity-history" }
		#expect(activity?.destination == .activityHistory)
	}
}
