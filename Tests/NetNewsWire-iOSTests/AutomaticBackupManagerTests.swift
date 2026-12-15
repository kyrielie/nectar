//
//  AutomaticBackupManagerTests.swift
//  NetNewsWire-iOSTests
//
//  Unit tests for AutomaticBackupManager dependency injection and
//  CancellationError handling.
//

import Foundation
import Testing
import BackupRestore
@testable import Nectar

@Suite
struct AutomaticBackupManagerTests {

	@MainActor
	@Test func injectedUserDefaultsIsolatesSettingsFromStandardDefaults() {
		let suiteName = "AutomaticBackupManagerTests.\(UUID().uuidString)"
		guard let isolatedDefaults = UserDefaults(suiteName: suiteName) else {
			Issue.record("Failed to create isolated UserDefaults suite")
			return
		}
		defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

		let manager = AutomaticBackupManager(defaults: isolatedDefaults)
		#expect(manager.isEnabled == false)
		#expect(manager.schedule == .daily)
		#expect(manager.retentionMode == .overwriteLatest)
		#expect(manager.includeSettings == true)

		manager.isEnabled = true
		manager.folderDisplayName = "NectarBackups"
		manager.schedule = .weekly
		manager.retentionMode = .keepLast5
		manager.includeSettings = false
		manager.lastBackupSize = 4096
		manager.lastFailureReason = "Transient error"

		#expect(manager.isEnabled == true)
		#expect(manager.folderDisplayName == "NectarBackups")
		#expect(manager.schedule == .weekly)
		#expect(manager.retentionMode == .keepLast5)
		#expect(manager.includeSettings == false)
		#expect(manager.lastBackupSize == 4096)
		#expect(manager.lastFailureReason == "Transient error")

		#expect(UserDefaults.standard.string(forKey: "automaticBackupFolderName") != "NectarBackups")
	}

	@MainActor
	@Test func cancelledBackupDoesNotOverwriteLastFailureReason() async throws {
		let suiteName = "AutomaticBackupManagerTests.cancel.\(UUID().uuidString)"
		guard let isolatedDefaults = UserDefaults(suiteName: suiteName) else {
			Issue.record("Failed to create isolated UserDefaults suite")
			return
		}
		defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

		let tempDir = FileManager.default.temporaryDirectory
			.appendingPathComponent("AutomaticBackupManagerTests-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let manager = AutomaticBackupManager(defaults: isolatedDefaults)
		try manager.saveFolderURL(tempDir)
		manager.lastFailureReason = "Previous failure"

		let task = Task { @MainActor in
			await manager.performBackup()
		}
		task.cancel()
		let succeeded = await task.value

		#expect(succeeded == false)
		#expect(manager.lastFailureReason == "Previous failure")
	}
}
