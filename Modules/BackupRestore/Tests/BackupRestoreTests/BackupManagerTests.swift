//
//  BackupManagerTests.swift
//  NetNewsWire-iOSTests
//
//  Backup/restore plan, "Suggested build order" step 6 and "Tests":
//  BackupManagerTests (new): manifest round-trip, settingsIncluded gating,
//  and "a corrupt/missing-manifest zip fails the import before any live
//  data is touched." Deliberately scoped to what's exercisable without a
//  real AccountManager/local-account fixture (none exists yet in this test
//  target, and CLAUDE.md says not to guess APIs) -- the full
//  exportBackup()-produces-a-real-zip-with-real-accounts path and the
//  no-credential-in-the-zip regression test both need that fixture and are
//  not covered here; see docs/backup-restore.md's "Tests" section in the
//  plan for what's still open.
//
//  What IS covered without an account fixture: BackupManager.importBackup
//  reads and validates manifest.json before it ever touches
//  AccountManager.shared.accounts (the accounts loop is the last thing
//  importBackup does), so a zip with no manifest.json at all is a valid,
//  fixture-free way to exercise "fails before touching live data."
//

import Testing
import Foundation
import ZIPFoundation
@testable import Account
@testable import BackupRestore

@Suite("BackupManager manifest handling")
@MainActor
struct BackupManagerTests {

	private func tempWorkingDirectory() throws -> URL {
		let url = FileManager.default.temporaryDirectory.appendingPathComponent("BackupManagerTests-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
		return url
	}

	/// Zips `contents` (files/directories to place at the zip's own root,
	/// same shape `BackupManager.exportBackup` itself produces) into a new
	/// temp `.zip` and returns its URL.
	private func makeZip(rootEntries: [URL]) throws -> URL {
		let exportsFolder = FileManager.default.temporaryDirectory.appendingPathComponent("BackupManagerTests-zip-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: exportsFolder, withIntermediateDirectories: true)
		let zipURL = exportsFolder.appendingPathComponent("test-backup.zip")
		let archive = try Archive(url: zipURL, accessMode: .create)
		for entry in rootEntries {
			let base = entry.deletingLastPathComponent()
			var isDirectory: ObjCBool = false
			if FileManager.default.fileExists(atPath: entry.path, isDirectory: &isDirectory), isDirectory.boolValue {
				if let enumerator = FileManager.default.enumerator(at: entry, includingPropertiesForKeys: [.isDirectoryKey]) {
					for case let fileURL as URL in enumerator {
						let values = try fileURL.resourceValues(forKeys: [.isDirectoryKey])
						if values.isDirectory == true { continue }
						let relPath = fileURL.path.replacingOccurrences(of: base.path + "/", with: "")
						try archive.addEntry(with: relPath, relativeTo: base, compressionMethod: .deflate)
					}
				}
			} else {
				try archive.addEntry(with: entry.lastPathComponent, relativeTo: base, compressionMethod: .deflate)
			}
		}
		return zipURL
	}

	// MARK: - manifest.json round-trip

	@Test("BackupManifest encodes and decodes with schemaVersion and settingsIncluded intact")
	func manifestRoundTrips() throws {
		let manifest = BackupManifest(
			schemaVersion: BackupManifest.currentSchemaVersion,
			appVersion: "1.2.3",
			appBuild: "456",
			exportDate: Date(timeIntervalSince1970: 1_700_000_000),
			accountFolderNames: ["onmymac_abc123"],
			settingsIncluded: true
		)

		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		let data = try encoder.encode(manifest)

		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601
		let decoded = try decoder.decode(BackupManifest.self, from: data)

		#expect(decoded.schemaVersion == BackupManifest.currentSchemaVersion)
		#expect(decoded.appVersion == "1.2.3")
		#expect(decoded.appBuild == "456")
		#expect(decoded.accountFolderNames == ["onmymac_abc123"])
		#expect(decoded.settingsIncluded == true)
	}

	// MARK: - a corrupt/missing-manifest zip fails before touching live data

	@Test("importBackup on a zip with no manifest.json throws manifestMissingOrUnreadable")
	func missingManifestThrows() async throws {
		let workingDirectory = try tempWorkingDirectory()
		defer { try? FileManager.default.removeItem(at: workingDirectory) }

		// A zip with real-looking contents but deliberately no manifest.json
		// -- the point is that importBackup must not get far enough to read
		// Accounts/ at all when the manifest itself can't be trusted.
		let accountsFolder = workingDirectory.appendingPathComponent("Accounts", isDirectory: true)
		try FileManager.default.createDirectory(at: accountsFolder, withIntermediateDirectories: true)

		let zipURL = try makeZip(rootEntries: [accountsFolder])

		await #expect(throws: BackupManagerError.self) {
			_ = try await BackupManager.importBackup(from: zipURL, includeSettings: false)
		}
	}

	@Test("importBackup on a zip with an unparseable manifest.json throws manifestMissingOrUnreadable")
	func corruptManifestThrows() async throws {
		let workingDirectory = try tempWorkingDirectory()
		defer { try? FileManager.default.removeItem(at: workingDirectory) }

		let manifestURL = workingDirectory.appendingPathComponent("manifest.json")
		try Data("not valid json".utf8).write(to: manifestURL)

		let zipURL = try makeZip(rootEntries: [manifestURL])

		await #expect(throws: BackupManagerError.self) {
			_ = try await BackupManager.importBackup(from: zipURL, includeSettings: false)
		}
	}

	// MARK: - peekSettingsIncluded

	@Test("peekSettingsIncluded reflects the manifest's settingsIncluded flag without merging anything")
	func peekSettingsIncludedReflectsManifest() throws {
		let workingDirectory = try tempWorkingDirectory()
		defer { try? FileManager.default.removeItem(at: workingDirectory) }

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
		let manifestURL = workingDirectory.appendingPathComponent("manifest.json")
		try encoder.encode(manifest).write(to: manifestURL)

		let zipURL = try makeZip(rootEntries: [manifestURL])

		let settingsIncluded = try BackupManager.peekSettingsIncluded(zipURL: zipURL)
		#expect(settingsIncluded == true)
	}

	@Test("peekSettingsIncluded throws (rather than defaulting silently) on a zip with no manifest.json -- callers are expected to treat any failure here as \"assume false\"")
	func peekSettingsIncludedThrowsOnMissingManifest() throws {
		let workingDirectory = try tempWorkingDirectory()
		defer { try? FileManager.default.removeItem(at: workingDirectory) }

		let placeholderURL = workingDirectory.appendingPathComponent("placeholder.txt")
		try Data("not a backup".utf8).write(to: placeholderURL)

		let zipURL = try makeZip(rootEntries: [placeholderURL])

		#expect(throws: BackupManagerError.self) {
			_ = try BackupManager.peekSettingsIncluded(zipURL: zipURL)
		}
	}

	@Test("peekSettingsIncluded and importBackup reject legacy v1 manifests with unsupportedSchemaVersion")
	func legacyV1ManifestThrowsUnsupportedSchemaVersion() async throws {
		let workingDirectory = try tempWorkingDirectory()
		defer { try? FileManager.default.removeItem(at: workingDirectory) }

		let v1Manifest = BackupManifest(
			schemaVersion: 1,
			appVersion: "1.0",
			appBuild: "1",
			exportDate: Date(timeIntervalSince1970: 1_700_000_000),
			accountFolderNames: ["onmymac_test"],
			settingsIncluded: true
		)
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		let manifestURL = workingDirectory.appendingPathComponent("manifest.json")
		try encoder.encode(v1Manifest).write(to: manifestURL)
		let zipURL = try makeZip(rootEntries: [manifestURL])

		do {
			_ = try BackupManager.peekSettingsIncluded(zipURL: zipURL)
			Issue.record("expected unsupportedSchemaVersion from peekSettingsIncluded")
		} catch BackupManagerError.unsupportedSchemaVersion(found: 1, expected: BackupManifest.currentSchemaVersion) {
			// expected
		}

		do {
			_ = try await BackupManager.importBackup(from: zipURL, includeSettings: false)
			Issue.record("expected unsupportedSchemaVersion from importBackup")
		} catch BackupManagerError.unsupportedSchemaVersion(found: 1, expected: BackupManifest.currentSchemaVersion) {
			// expected
		}
	}

	@Test("importBackup with corrupt DB.sqlite3 throws before OPML restore")
	func importBackupWithCorruptDatabaseThrowsBeforeOPMLRestore() async throws {
		let sharedFolderName = "onmymac_corrupt_\(UUID().uuidString)"
		let destRoot = try tempWorkingDirectory()
		let workDir = try tempWorkingDirectory()
		let destFolder = destRoot.appendingPathComponent(sharedFolderName, isDirectory: true)
		let accountBackupDir = workDir.appendingPathComponent("Accounts/\(sharedFolderName)", isDirectory: true)
		try FileManager.default.createDirectory(at: destFolder, withIntermediateDirectories: true)
		try FileManager.default.createDirectory(at: accountBackupDir, withIntermediateDirectories: true)
		defer {
			try? FileManager.default.removeItem(at: destRoot)
			try? FileManager.default.removeItem(at: workDir)
		}

		let destAccount = Account(dataFolder: destFolder.path, type: .onMyMac, accountID: "dst-\(UUID().uuidString)")
		AccountManager.shared.testOnly_registerAccount(destAccount)
		defer { AccountManager.shared.deleteAccount(destAccount) }

		let manifest = BackupManifest(
			schemaVersion: BackupManifest.currentSchemaVersion,
			appVersion: "1.0",
			appBuild: "1",
			exportDate: Date(),
			accountFolderNames: [sharedFolderName],
			settingsIncluded: false
		)
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		try encoder.encode(manifest).write(to: workDir.appendingPathComponent("manifest.json"))
		try Data("not a valid sqlite database".utf8).write(to: accountBackupDir.appendingPathComponent("DB.sqlite3"))
		let opml = """
		<?xml version="1.0" encoding="UTF-8"?>
		<opml version="1.1"><body><outline text="Test Feed" title="Test Feed" type="rss" xmlUrl="https://example.com/corrupt-test.xml"/></body></opml>
		"""
		try Data(opml.utf8).write(to: accountBackupDir.appendingPathComponent("Subscriptions.opml"))

		let zipURL = workDir.appendingPathComponent("corrupt.zip")
		let archive = try Archive(url: zipURL, accessMode: .create)
		try archive.addEntry(with: "manifest.json", relativeTo: workDir)
		try archive.addEntry(with: "Accounts/\(sharedFolderName)/DB.sqlite3", relativeTo: workDir)
		try archive.addEntry(with: "Accounts/\(sharedFolderName)/Subscriptions.opml", relativeTo: workDir)

		var didThrow = false
		do {
			_ = try await BackupManager.importBackup(from: zipURL, includeSettings: false)
		} catch {
			didThrow = true
		}
		#expect(didThrow)
		#expect(destAccount.flattenedFeeds().isEmpty)
	}

	// MARK: - Archive pre-extraction validation and zip hardening

	@Test("validateBackupArchive rejects archives exceeding entry-count budget")
	func validateBackupArchiveRejectsExcessiveEntryCount() throws {
		let workDir = try tempWorkingDirectory()
		defer { try? FileManager.default.removeItem(at: workDir) }

		let manifestURL = workDir.appendingPathComponent("manifest.json")
		try Data("{}".utf8).write(to: manifestURL)
		let extra1 = workDir.appendingPathComponent("a.txt")
		let extra2 = workDir.appendingPathComponent("b.txt")
		try Data("a".utf8).write(to: extra1)
		try Data("b".utf8).write(to: extra2)

		let zipURL = try makeZip(rootEntries: [manifestURL, extra1, extra2])

		do {
			try BackupManager.validateBackupArchive(at: zipURL, maxEntryCount: 2, maxExpandedBytes: 1_000_000)
			Issue.record("expected unzipFailed for excessive entry count")
		} catch BackupManagerError.unzipFailed {
			// expected
		}
	}

	@Test("validateBackupArchive rejects archives exceeding expanded-size budget")
	func validateBackupArchiveRejectsExcessiveExpandedSize() throws {
		let workDir = try tempWorkingDirectory()
		defer { try? FileManager.default.removeItem(at: workDir) }

		let manifestURL = workDir.appendingPathComponent("manifest.json")
		try Data("{}".utf8).write(to: manifestURL)
		let payloadURL = workDir.appendingPathComponent("payload.bin")
		try Data(repeating: 0x41, count: 512).write(to: payloadURL)

		let zipURL = try makeZip(rootEntries: [manifestURL, payloadURL])

		do {
			try BackupManager.validateBackupArchive(at: zipURL, maxEntryCount: 100, maxExpandedBytes: 128)
			Issue.record("expected unzipFailed for excessive expanded size")
		} catch BackupManagerError.unzipFailed {
			// expected
		}
	}

	@Test("importBackup rejects zip-slip path traversal entries")
	func importBackupRejectsZipSlipEntry() async throws {
		let parentDir = try tempWorkingDirectory()
		defer { try? FileManager.default.removeItem(at: parentDir) }

		let subDir = parentDir.appendingPathComponent("sub", isDirectory: true)
		try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

		let escapedFile = parentDir.appendingPathComponent("escaped.txt")
		try Data("outside".utf8).write(to: escapedFile)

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
		try encoder.encode(manifest).write(to: subDir.appendingPathComponent("manifest.json"))

		let zipURL = parentDir.appendingPathComponent("zipslip.zip")
		let archive = try Archive(url: zipURL, accessMode: .create)
		try archive.addEntry(with: "manifest.json", relativeTo: subDir)
		try archive.addEntry(with: "../escaped.txt", relativeTo: subDir)

		do {
			_ = try await BackupManager.importBackup(from: zipURL, includeSettings: false)
			Issue.record("expected unzipFailed for zip-slip entry")
		} catch BackupManagerError.unzipFailed {
			// expected
		}
	}

	@Test("importBackup rejects archives containing uncontained symlinks")
	func importBackupRejectsUncontainedSymlink() async throws {
		let workDir = try tempWorkingDirectory()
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

		let symlinkURL = workDir.appendingPathComponent("escape-link")
		try FileManager.default.createSymbolicLink(atPath: symlinkURL.path, withDestinationPath: "/etc/passwd")

		let zipURL = workDir.appendingPathComponent("symlink.zip")
		let archive = try Archive(url: zipURL, accessMode: .create)
		try archive.addEntry(with: "manifest.json", relativeTo: workDir)
		try archive.addEntry(with: "escape-link", relativeTo: workDir)

		do {
			_ = try await BackupManager.importBackup(from: zipURL, includeSettings: false)
			Issue.record("expected unzipFailed for uncontained symlink")
		} catch BackupManagerError.unzipFailed {
			// expected
		}
	}
}
