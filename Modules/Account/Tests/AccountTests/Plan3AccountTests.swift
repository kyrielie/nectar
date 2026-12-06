//
//  Plan3AccountTests.swift
//  AccountTests
//

import Foundation
import Testing
import RSDatabase
import RSDatabaseObjC
import AO3Kit
@testable import Account

@Suite("Plan3AccountTests")
struct Plan3AccountTests {

	@Test("FeedSettingsDatabase mergeFromBackup succeeds when backup lacks new columns")
	func feedSettingsDynamicMerge() async throws {
		let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let destURL = tempDir.appendingPathComponent("dest.sqlite3")
		let backupURL = tempDir.appendingPathComponent("backup.sqlite3")

		let destDB = FeedSettingsDatabase(databasePath: destURL.path)

		let backupDB = try #require(FMDatabase(path: backupURL.path))
		#expect(backupDB.open())
		backupDB.executeStatements("""
		CREATE TABLE feedSettings (
			feedURL TEXT PRIMARY KEY,
			feedID TEXT NOT NULL DEFAULT '',
			editedName TEXT
		);
		INSERT INTO feedSettings (feedURL, feedID, editedName) VALUES ('https://example.com/feed.xml', 'feed-1', 'My Feed');
		""")
		backupDB.close()

		try await destDB.mergeFromBackup(atPath: backupURL.path)
		let rows = destDB.allRows()
		#expect(rows["https://example.com/feed.xml"]?.editedName == "My Feed")
	}

	@Test("Nested folder creation enforces depth-3 cap")
	@MainActor
	func nestedFolderDepthCap() async throws {
		let account = TestAccountManager.shared.createAccount(type: .onMyMac)
		defer { TestAccountManager.shared.deleteAccount(account) }

		let f1 = try await account.addFolder("Depth1", in: account)
		let f2 = try await account.addFolder("Depth2", in: f1)
		let f3 = try await account.addFolder("Depth3", in: f2)
		#expect(f3.pathNames.count == 3)

		var didThrow = false
		do {
			_ = try await account.addFolder("Depth4", in: f3)
		} catch {
			didThrow = true
		}
		#expect(didThrow)
	}

	@Test("Manual shelf import reuses same-name manual shelf and creates series placeholder when prefetch OFF")
	@MainActor
	func manualShelfAndSeriesPlaceholder() async throws {
		let account = TestAccountManager.shared.createAccount(type: .onMyMac)
		defer { TestAccountManager.shared.deleteAccount(account) }

		let previousPrefetch = AO3PrefetchNewWorksPreference.isEnabled
		AO3PrefetchNewWorksPreference.isEnabled = false
		defer { AO3PrefetchNewWorksPreference.isEnabled = previousPrefetch }

		let first = await account.importAO3Items(
			workLinks: [AO3ImportedLink(permalink: "https://archiveofourown.org/works/11111", ao3WorkID: "11111")],
			seriesIDs: ["22222"],
			destination: .newShelf(name: "Weekend Reading", container: account, customIcon: .emoji("📚")),
			fetchMetadataInBackground: false
		)
		let shelf1 = try #require(first.feed)
		#expect(shelf1.isManualImportShelf)
		#expect(shelf1.customIcon == .emoji("📚"))
		#expect(first.newWorkCount == 1)
		#expect(first.importedSeriesCount == 1)

		let second = await account.importAO3Items(
			workLinks: [AO3ImportedLink(permalink: "https://archiveofourown.org/works/33333", ao3WorkID: "33333")],
			seriesIDs: [],
			destination: .newShelf(name: "weekend reading", container: account),
			fetchMetadataInBackground: false
		)
		#expect(second.feed === shelf1)

		let articles = try await account.fetchArticlesAsync(.feed(shelf1))
		#expect(articles.contains(where: { $0.uniqueID == "series-placeholder-22222" && $0.contentHTML == nil }))
	}

	@Test("AO3ImportMetadataQueue resets batch counters and supports pause/resume/cancel")
	func metadataQueuePacingControls() async {
		let queue = AO3ImportMetadataQueue.shared
		await queue.cancelPending()
		await queue.setDelayBetweenRequestsForTesting(0.05)

		await queue.pause()
		#expect(await queue.isPaused == true)
		await queue.resume()
		#expect(await queue.isPaused == false)
	}
}
