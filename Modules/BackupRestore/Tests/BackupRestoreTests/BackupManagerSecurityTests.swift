//
//  BackupManagerSecurityTests.swift
//  BackupRestoreTests
//

import Testing
import Foundation
import ZIPFoundation
@testable import Account
@testable import BackupRestore

private final class SpyBackupSettingsStore: BackupSettingsStoring {
	var eligibleKeys: [String] = ["testKey"]
	var values: [String: Any] = [:]
	var setCallCount = 0

	func object(forKey key: String) -> Any? { values[key] }
	func set(_ value: Any, forKey key: String) {
		setCallCount += 1
		values[key] = value
	}
}

@Suite("BackupManager security and restore ordering")
@MainActor
struct BackupManagerSecurityTests {

	@Test("validatedAccountFolderURL rejects traversal, separators, empty, and control characters")
	func rejectsTraversalFolderNames() {
		let root = URL(fileURLWithPath: "/tmp/NectarBackupTest/Accounts", isDirectory: true)
		let invalidNames = ["", ".", "..", "../Other", "a/b", "a\\b", "..\\escape", "bad\0name", "bad\nname"]
		for name in invalidNames {
			#expect(BackupManager.validatedAccountFolderURL(named: name, under: root) == nil)
		}
	}

	@Test("validatedAccountFolderURL accepts normal direct child folder names")
	func acceptsNormalFolderNames() {
		let root = URL(fileURLWithPath: "/tmp/NectarBackupTest/Accounts", isDirectory: true)
		let url = BackupManager.validatedAccountFolderURL(named: "1_local_device_account", under: root)
		#expect(url != nil)
		#expect(url?.deletingLastPathComponent() == root.standardizedFileURL)
		#expect(url?.lastPathComponent == "1_local_device_account")
	}

	@Test("importBackup aborts on invalid folder name before mutating Settings.plist or calling onSettingsRestored")
	func invalidFolderNameDoesNotApplySettings() async throws {
		let workDir = FileManager.default.temporaryDirectory
			.appendingPathComponent("BackupSecurity-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: workDir) }

		let manifest = BackupManifest(
			schemaVersion: BackupManifest.currentSchemaVersion,
			appVersion: "1.0",
			appBuild: "1",
			exportDate: Date(),
			accountFolderNames: ["../Escape"],
			settingsIncluded: true
		)
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		try encoder.encode(manifest).write(to: workDir.appendingPathComponent("manifest.json"))

		let plistData = try PropertyListSerialization.data(fromPropertyList: ["testKey": "newValue"], format: .xml, options: 0)
		try plistData.write(to: workDir.appendingPathComponent("Settings.plist"))

		let archiveURL = workDir.appendingPathComponent("malicious.nectarbackup")
		let archive = try Archive(url: archiveURL, accessMode: .create)
		try archive.addEntry(with: "manifest.json", relativeTo: workDir)
		try archive.addEntry(with: "Settings.plist", relativeTo: workDir)

		let spyStore = SpyBackupSettingsStore()
		let previousStore = BackupManager.settingsStore
		BackupManager.settingsStore = spyStore
		defer { BackupManager.settingsStore = previousStore }
		var settingsRestoredCalled = false

		do {
			_ = try await BackupManager.importBackup(
				from: archiveURL,
				includeSettings: true,
				onSettingsRestored: { settingsRestoredCalled = true }
			)
			Issue.record("Expected invalidAccountFolderName error")
		} catch BackupManagerError.invalidAccountFolderName(let badName) {
			#expect(badName == "../Escape")
		}

		#expect(spyStore.setCallCount == 0)
		#expect(spyStore.values["testKey"] == nil)
		#expect(!settingsRestoredCalled)
	}

	@Test("importBackup reports settingsApplied false when Settings.plist is missing")
	func importBackupReportsFalseWhenSettingsPlistMissing() async throws {
		let workDir = FileManager.default.temporaryDirectory.appendingPathComponent("BackupMissingSettings-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: workDir) }

		let manifest = BackupManifest(
			schemaVersion: BackupManifest.currentSchemaVersion,
			appVersion: "1.0",
			appBuild: "1",
			exportDate: Date(),
			accountFolderNames: [],
			settingsIncluded: true
		)
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		try encoder.encode(manifest).write(to: workDir.appendingPathComponent("manifest.json"))

		let archiveURL = workDir.appendingPathComponent("backup.zip")
		let archive = try Archive(url: archiveURL, accessMode: .create)
		try archive.addEntry(with: "manifest.json", relativeTo: workDir)

		var settingsRestoredCalled = false
		let result = try await BackupManager.importBackup(
			from: archiveURL,
			includeSettings: true,
			onSettingsRestored: { settingsRestoredCalled = true }
		)
		#expect(!result.settingsApplied)
		#expect(!settingsRestoredCalled)
	}

	@Test func validateAndUnzipBackupCleansUpWhenExpandedCeilingExceeded() async throws {
		let workDir = FileManager.default.temporaryDirectory.appendingPathComponent("BackupCeilingTest-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: workDir) }

		let manifest = BackupManifest(
			schemaVersion: BackupManifest.currentSchemaVersion,
			appVersion: "1.0",
			appBuild: "1",
			exportDate: Date(),
			accountFolderNames: [],
			settingsIncluded: false
		)
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		try encoder.encode(manifest).write(to: workDir.appendingPathComponent("manifest.json"))
		try Data(repeating: 0x41, count: 4096).write(to: workDir.appendingPathComponent("payload.bin"))

		let archiveURL = workDir.appendingPathComponent("backup.zip")
		let archive = try Archive(url: archiveURL, accessMode: .create)
		try archive.addEntry(with: "manifest.json", relativeTo: workDir)
		try archive.addEntry(with: "payload.bin", relativeTo: workDir)

		let extractDir = workDir.appendingPathComponent("extracted", isDirectory: true)
		do {
			try await BackupManager.validateAndUnzipBackup(from: archiveURL, to: extractDir, maxExpandedBytes: 1024)
			Issue.record("Expected validateAndUnzipBackup to reject archive exceeding maxExpandedBytes")
		} catch is BackupManagerError {
			#expect(!FileManager.default.fileExists(atPath: extractDir.path))
		}
	}

	@Test func peekSettingsIncludedRejectsOversizedManifest() throws {
		let workDir = FileManager.default.temporaryDirectory.appendingPathComponent("BackupPeekCapTest-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: workDir) }

		let oversizedManifest = Data(repeating: 0x20, count: 4096)
		try oversizedManifest.write(to: workDir.appendingPathComponent("manifest.json"))

		let archiveURL = workDir.appendingPathComponent("backup.zip")
		let archive = try Archive(url: archiveURL, accessMode: .create)
		try archive.addEntry(with: "manifest.json", relativeTo: workDir)

		do {
			_ = try BackupManager.peekSettingsIncluded(zipURL: archiveURL, maxManifestBytes: 1024)
			Issue.record("Expected peekSettingsIncluded to reject manifest exceeding maxManifestBytes")
		} catch BackupManagerError.manifestMissingOrUnreadable {
			// Expected
		}
	}

	@Test func validateAccountSnapshotsRejectsCorruptSQLiteBeforeMerge() async throws {
		let workDir = FileManager.default.temporaryDirectory.appendingPathComponent("BackupSnapshotValidate-\(UUID().uuidString)", isDirectory: true)
		let accountDir = workDir.appendingPathComponent("1_local", isDirectory: true)
		try FileManager.default.createDirectory(at: accountDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: workDir) }

		try Data("not a sqlite file".utf8).write(to: accountDir.appendingPathComponent("DB.sqlite3"))

		do {
			try await BackupManager.validateAccountSnapshots(in: [(name: "1_local", url: accountDir)])
			Issue.record("Expected validateAccountSnapshots to reject corrupt DB.sqlite3")
		} catch BackupManagerError.unzipFailed {
			// Expected
		}
	}
}
