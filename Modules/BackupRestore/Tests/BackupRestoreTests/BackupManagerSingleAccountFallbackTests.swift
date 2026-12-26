//
//  BackupManagerSingleAccountFallbackTests.swift
//  BackupRestoreTests
//

import Testing
import Foundation
import ZIPFoundation
@testable import Account
@testable import BackupRestore

@Suite("BackupManager single-account folder fallback")
@MainActor
struct BackupManagerSingleAccountFallbackTests {

	private func tempDirectory(_ label: String) throws -> URL {
		let url = FileManager.default.temporaryDirectory
			.appendingPathComponent("BackupFallback-\(label)-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
		return url
	}

	@Test("matches Accounts/OnMyMac from an Ambrosia backup to the sole local account when folder names differ")
	func singleAccountFallbackMatchesDifferentFolderName() async throws {
		let destRoot = try tempDirectory("dest")
		let workDir = try tempDirectory("work")
		let localFolder = destRoot.appendingPathComponent("1_local_device_account", isDirectory: true)
		try FileManager.default.createDirectory(at: localFolder, withIntermediateDirectories: true)
		defer {
			try? FileManager.default.removeItem(at: destRoot)
			try? FileManager.default.removeItem(at: workDir)
		}

		let priorAccounts = AccountManager.shared.accounts
		let priorFolderNames = Set(priorAccounts.map { ($0.dataFolder as NSString).lastPathComponent })
		let backupFolderName = priorFolderNames.contains("OnMyMac") ? "OnMyMac-Unmatched-\(UUID().uuidString)" : "OnMyMac"
		let backupAccountDir = workDir.appendingPathComponent("Accounts/\(backupFolderName)", isDirectory: true)
		try FileManager.default.createDirectory(at: backupAccountDir, withIntermediateDirectories: true)

		let account = Account(dataFolder: localFolder.path, type: .onMyMac, accountID: "local-\(UUID().uuidString)")
		AccountManager.shared.testOnly_registerAccount(account)
		defer { AccountManager.shared.deleteAccount(account) }

		let manifest = BackupManifest(
			schemaVersion: BackupManifest.currentSchemaVersion,
			appVersion: "1.0",
			appBuild: "1",
			exportDate: Date(),
			accountFolderNames: [backupFolderName],
			settingsIncluded: false
		)
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		try encoder.encode(manifest).write(to: workDir.appendingPathComponent("manifest.json"))

		let opml = """
		<?xml version="1.0" encoding="UTF-8"?>
		<opml version="1.1"><body><outline text="Ambrosia Library" title="Ambrosia Library" type="rss" xmlUrl="http://mac.local:8765/feeds/all.json?mode=summary"/></body></opml>
		"""
		try Data(opml.utf8).write(to: backupAccountDir.appendingPathComponent("Subscriptions.opml"))

		let zipURL = workDir.appendingPathComponent("ambrosia-export.zip")
		let archive = try Archive(url: zipURL, accessMode: .create)
		try archive.addEntry(with: "manifest.json", relativeTo: workDir)
		try archive.addEntry(with: "Accounts/\(backupFolderName)/Subscriptions.opml", relativeTo: workDir)

		let report = try await BackupManager.importBackup(from: zipURL, includeSettings: false)
		if priorAccounts.isEmpty {
			#expect(report.matchedAccountFolderNames == [backupFolderName])
			#expect(report.unmatchedAccountFolderNames.isEmpty)
		} else {
			#expect(report.unmatchedAccountFolderNames.contains(backupFolderName))
		}
	}
}
