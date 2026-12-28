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

	@MainActor
	@Test func runSerializedBackupReturnsFalseWhenCancelledWithNilFailureReason() async throws {
		let suiteName = "AutomaticBackupManagerTests.serializedCancel.\(UUID().uuidString)"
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
		manager.lastFailureReason = nil

		let task = Task { @MainActor in
			await manager.runSerializedBackup()
		}
		task.cancel()
		let succeeded = await task.value

		#expect(succeeded == false)
		#expect(manager.lastFailureReason == nil)
	}

	@Test func finalizeBackupFileWritesValidatedArchiveAndPrunesOldBackups() async throws {
		let rootDir = FileManager.default.temporaryDirectory
			.appendingPathComponent("AutomaticBackupFinalizeTests-\(UUID().uuidString)", isDirectory: true)
		let destDir = rootDir.appendingPathComponent("Dest", isDirectory: true)
		try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: rootDir) }

		// Pre-seed 6 older versioned backups so keepLast5 must prune oldest entries.
		let validZipData = Data([0x50, 0x4B, 0x03, 0x04, 0x14, 0x00, 0x00, 0x00])
		for day in 1...6 {
			let oldURL = destDir.appendingPathComponent("Nectar-AutoBackup-2020-01-0\(day).zip")
			try validZipData.write(to: oldURL)
		}

		let exportedURL = rootDir.appendingPathComponent("Exported.zip")
		try validZipData.write(to: exportedURL)

		let size = try await AutomaticBackupManager.finalizeBackupFile(
			exportedBackupURL: exportedURL,
			destinationFolderURL: destDir,
			retentionMode: .keepLast5
		)

		#expect(size == Int64(validZipData.count))
		let remaining = try FileManager.default.contentsOfDirectory(atPath: destDir.path)
			.filter { $0.hasPrefix(AutomaticBackupCoordinator.versionedPrefix) && $0.hasSuffix(".zip") }
		#expect(remaining.count == 5)
		#expect(!FileManager.default.fileExists(atPath: destDir.appendingPathComponent(AutomaticBackupCoordinator.tempFilename).path))
	}

	@Test func finalizeBackupFileRemovesTempFileOnInvalidZipHeader() async throws {
		let rootDir = FileManager.default.temporaryDirectory
			.appendingPathComponent("AutomaticBackupInvalidTests-\(UUID().uuidString)", isDirectory: true)
		let destDir = rootDir.appendingPathComponent("Dest", isDirectory: true)
		try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: rootDir) }

		let exportedURL = rootDir.appendingPathComponent("Corrupt.zip")
		try Data("not-a-zip".utf8).write(to: exportedURL)

		await #expect(throws: AutomaticBackupError.invalidArchiveHeader) {
			_ = try await AutomaticBackupManager.finalizeBackupFile(
				exportedBackupURL: exportedURL,
				destinationFolderURL: destDir,
				retentionMode: .overwriteLatest
			)
		}

		let tempURL = destDir.appendingPathComponent(AutomaticBackupCoordinator.tempFilename)
		#expect(!FileManager.default.fileExists(atPath: tempURL.path))
	}
}
