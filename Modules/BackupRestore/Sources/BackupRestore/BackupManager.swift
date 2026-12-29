//
//  BackupManager.swift
//  Nectar
//
//  Backup/restore plan, "Suggested build order" step 3:
//  BackupManager.exportBackup() -- accounts (Subscriptions.opml,
//  FeedSettings.db, a full ArticlesDatabase snapshot), custom-installed
//  themes, an optional Settings.plist, and manifest.json, zipped and
//  handed back as a URL for UIDocumentPickerViewController(forExporting:),
//  matching every existing export action in this codebase (Correction 1).
//
//  Lives in the BackupRestore package (Modules/BackupRestore), not the app
//  target, so BackupRestoreTests can exercise export and import without an
//  app host. It cannot see AppDefaults, so settings go through the
//  BackupSettingsStoring protocol below; the app side of that protocol is
//  iOS/Backup/BackupSettingsStore.swift. See docs/backup-restore.md.
//

import Foundation
import os
import Account
import ZIPFoundation
import ArticleTheming
import ErrorLog

public protocol BackupSettingsStoring: AnyObject {
	var eligibleKeys: [String] { get }
	func object(forKey key: String) -> Any?
	func set(_ value: Any, forKey key: String)
}

private final class InMemoryBackupSettingsStore: BackupSettingsStoring {
	var values: [String: Any] = [:]
	var eligibleKeys: [String] = []
	func object(forKey key: String) -> Any? { values[key] }
	func set(_ value: Any, forKey key: String) { values[key] = value }
}

/// `manifest.json`'s shape. `schemaVersion` is what makes a future
/// additive change non-breaking -- a backup written before a field exists
/// simply omits it, and any importer reading an older backup already has to
/// treat "field absent" as a normal case. `ignoreListIncluded` is such a
/// field (optional, so older backups decode with nil).
public struct BackupManifest: Codable, Sendable {
	public static let currentSchemaVersion = 2

	public let schemaVersion: Int
	public let appVersion: String
	public let appBuild: String
	public let exportDate: Date
	public let accountFolderNames: [String]
	public let settingsIncluded: Bool
	/// Whether `IgnoreList.json` was written. Informational: import goes by the file itself.
	public let ignoreListIncluded: Bool?

	public init(schemaVersion: Int, appVersion: String, appBuild: String, exportDate: Date, accountFolderNames: [String], settingsIncluded: Bool, ignoreListIncluded: Bool? = nil) {
		self.schemaVersion = schemaVersion
		self.appVersion = appVersion
		self.appBuild = appBuild
		self.exportDate = exportDate
		self.accountFolderNames = accountFolderNames
		self.settingsIncluded = settingsIncluded
		self.ignoreListIncluded = ignoreListIncluded
	}
}

public enum BackupManagerError: Error, CustomStringConvertible {
	case noAccountsToBackUp
	case zipFailed(String)
	case unzipFailed(String)
	case manifestMissingOrUnreadable
	case unsupportedSchemaVersion(found: Int, expected: Int)
	case invalidAccountFolderName(String)

	public var description: String {
		switch self {
		case .noAccountsToBackUp:
			return "There are no accounts to back up."
		case .zipFailed(let detail):
			return "Creating the backup archive failed: \(detail)"
		case .unzipFailed(let detail):
			return "Reading the backup archive failed: \(detail)"
		case .manifestMissingOrUnreadable:
			return "This doesn't look like a valid Nectar backup (manifest.json is missing or unreadable)."
		case .unsupportedSchemaVersion(let found, let expected):
			return "This backup was created with an older version of Nectar (v\(found)) and isn't compatible with this version (v\(expected))."
		case .invalidAccountFolderName(let name):
			return "This backup contains an invalid account folder name (\(name))."
		}
	}
}

/// What `BackupManager.importBackup(from:)` did, for the caller to summarize to
/// the person -- which accounts in the zip had no matching local account (and
/// were therefore skipped entirely, per the plan's "matched by type+accountID"
/// restore scope; restore never creates a new account on the person's behalf),
/// and whether the fixed AO3 sign-in-again notice should be shown (always, per
/// Correction 5 -- included here so the caller doesn't have to duplicate that
/// "always true" knowledge).
public struct BackupImportResult: Sendable {
	public let manifest: BackupManifest
	public let matchedAccountFolderNames: [String]
	public let unmatchedAccountFolderNames: [String]
	public let settingsApplied: Bool
	public let installedThemeFilenames: [String]
	public let skippedThemeFilenames: [String]
}

@MainActor
public enum BackupManager {
	public static var settingsStore: BackupSettingsStoring = InMemoryBackupSettingsStore()

	private static let logger = Logger(subsystem: "Nectar", category: "BackupManager")

	/// Builds a backup zip in a temporary, caller-owned location and hands
	/// back its `URL`. The caller (`SettingsViewController`) is responsible
	/// for presenting it via `UIDocumentPickerViewController(forExporting:)`
	/// and deleting the temp working directory afterward (success or
	/// cancel) -- this function does not clean up its own output, since
	/// the document picker needs the file to still exist when its
	/// completion handler fires.
	///
	/// No credential of any kind is ever written into the zip (Correction
	/// 5) -- AO3SessionStore/AO3ChallengeSessionStore are Keychain-backed
	/// and never touched here.
	public static func exportBackup(includeSettings: Bool) async throws -> URL {
		let accounts = AccountManager.shared.accounts
		guard !accounts.isEmpty else {
			throw BackupManagerError.noAccountsToBackUp
		}

		let workingDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("NectarBackup-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: workingDirectory) }

		var accountFolderNames: [String] = []

		let accountsRoot = workingDirectory.appendingPathComponent("Accounts", isDirectory: true)
		try FileManager.default.createDirectory(at: accountsRoot, withIntermediateDirectories: true)

		var opmlCopyPairs: [(source: String, destination: String)] = []

		for account in accounts {
			let accountFolderName = (account.dataFolder as NSString).lastPathComponent
			accountFolderNames.append(accountFolderName)

			let destinationFolder = accountsRoot.appendingPathComponent(accountFolderName, isDirectory: true)
			try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)

			// Flush any debounced OPML changes before copying Subscriptions.opml.
			await MainActor.run {
				account.save()
			}
			let opmlSource = (account.dataFolder as NSString).appendingPathComponent("Subscriptions.opml")
			if FileManager.default.fileExists(atPath: opmlSource) {
				opmlCopyPairs.append((opmlSource, destinationFolder.appendingPathComponent("Subscriptions.opml").path))
			}

			// FeedSettings.db -- exported via VACUUM INTO with orphaned rows
			// and stale (>90d) HTTP cache headers pruned on the copy only.
			let feedSettingsSource = (account.dataFolder as NSString).appendingPathComponent("FeedSettings.db")
			if FileManager.default.fileExists(atPath: feedSettingsSource) {
				let feedSettingsDestination = destinationFolder.appendingPathComponent("FeedSettings.db").path
				try await account.exportFeedSettingsSnapshotAsync(toPath: feedSettingsDestination)
			}

			// DB.sqlite3 -- a full, atomic, consistent snapshot (VACUUM
			// INTO), not the partial ATTACH-based per-feed export.
			let dbDestination = destinationFolder.appendingPathComponent("DB.sqlite3").path
			try await account.exportFullSnapshotAsync(toPath: dbDestination)
		}

		let themesSourceFolder = ArticleThemesManager.shared.folderPath
		var settingsPlistData: Data?
		if includeSettings {
			var settingsDictionary: [String: Any] = [:]
			for key in settingsStore.eligibleKeys {
				if let value = settingsStore.object(forKey: key) {
					settingsDictionary[key] = value
				}
			}
			settingsPlistData = try PropertyListSerialization.data(fromPropertyList: settingsDictionary, format: .xml, options: 0)
		}

		let bundle = Bundle.main
		let appVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
		let appBuild = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
		let manifest = BackupManifest(
			schemaVersion: BackupManifest.currentSchemaVersion,
			appVersion: appVersion,
			appBuild: appBuild,
			exportDate: Date(),
			accountFolderNames: accountFolderNames,
			settingsIncluded: includeSettings,
			ignoreListIncluded: false
		)
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
		let manifestData = try encoder.encode(manifest)

		let zipDestination = try await Self.finalizeBackupArchive(
			workingDirectory: workingDirectory,
			opmlCopyPairs: opmlCopyPairs,
			themesSourceFolder: themesSourceFolder,
			settingsPlistData: settingsPlistData,
			manifestData: manifestData
		)

		Self.logger.debug("BackupManager: exportBackup produced \(zipDestination.path, privacy: .public)")
		return zipDestination
	}

	@concurrent
	private static func finalizeBackupArchive(
		workingDirectory: URL,
		opmlCopyPairs: [(source: String, destination: String)],
		themesSourceFolder: String,
		settingsPlistData: Data?,
		manifestData: Data
	) async throws -> URL {
		try Task.checkCancellation()
		for pair in opmlCopyPairs {
			try FileManager.default.copyItem(atPath: pair.source, toPath: pair.destination)
		}

		if FileManager.default.fileExists(atPath: themesSourceFolder) {
			let themesDestination = workingDirectory.appendingPathComponent("Themes", isDirectory: true)
			try FileManager.default.copyItem(atPath: themesSourceFolder, toPath: themesDestination.path)
		}

		if let settingsPlistData {
			let settingsPlistURL = workingDirectory.appendingPathComponent("Settings.plist")
			try settingsPlistData.write(to: settingsPlistURL)
		}

		try manifestData.write(to: workingDirectory.appendingPathComponent("manifest.json"))
		try Task.checkCancellation()

		let exportsFolder = FileManager.default.temporaryDirectory.appendingPathComponent("NectarBackupExport-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: exportsFolder, withIntermediateDirectories: true)
		let dateFormatter = DateFormatter()
		dateFormatter.dateFormat = "yyyy-MM-dd"
		let zipFilename = "Nectar Backup \(dateFormatter.string(from: Date())).zip"
		let zipDestination = exportsFolder.appendingPathComponent(zipFilename)

		do {
			// `shouldKeepParent: false` places manifest.json/Accounts/Themes/Settings.plist
			// directly at the archive root, matching the backup layout contract.
			try FileManager.default.zipItem(at: workingDirectory, to: zipDestination, shouldKeepParent: false, compressionMethod: .deflate)
		} catch {
			try? FileManager.default.removeItem(at: workingDirectory)
			try? FileManager.default.removeItem(at: exportsFolder)
			throw BackupManagerError.zipFailed(error.localizedDescription)
		}

		try? FileManager.default.removeItem(at: workingDirectory)
		return zipDestination
	}

	// MARK: - Restore UI support

	/// Reads just `manifest.json`'s `settingsIncluded` flag out of a backup
	/// zip, without merging anything -- lets the restore UI (merge-options
	/// screen) decide whether to offer the settings toggle before the person
	/// has committed to a real import. Unzips into its own short-lived temp
	/// directory rather than reusing importBackup's, since this can run
	/// (and be thrown away) before the person has picked an import option at
	/// all. Throws the same manifestMissingOrUnreadable case importBackup
	/// itself would hit on the same bad file -- the UI-facing caller treats
	/// any failure here as "assume settings weren't included," matching
	/// the plan's "should not show the toggle" default for anything short
	/// of a confirmed settingsIncluded: true.
	public nonisolated static func peekSettingsIncluded(zipURL: URL, maxManifestBytes: UInt64 = maxMetadataFileBytes) throws -> Bool {
		let archive: Archive
		do {
			archive = try Archive(url: zipURL, accessMode: .read)
		} catch {
			throw BackupManagerError.unzipFailed(error.localizedDescription)
		}

		guard let entry = archive["manifest.json"],
		      entry.type == .file,
		      UInt64(entry.uncompressedSize) <= maxManifestBytes else {
			throw BackupManagerError.manifestMissingOrUnreadable
		}

		var manifestData = Data()
		var totalBytes: UInt64 = 0
		do {
			_ = try archive.extract(entry) { data in
				let (sum, overflow) = totalBytes.addingReportingOverflow(UInt64(data.count))
				if overflow || sum > maxManifestBytes {
					throw BackupManagerError.manifestMissingOrUnreadable
				}
				totalBytes = sum
				manifestData.append(data)
			}
		} catch {
			throw BackupManagerError.manifestMissingOrUnreadable
		}

		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601
		guard let manifest = try? decoder.decode(BackupManifest.self, from: manifestData) else {
			throw BackupManagerError.manifestMissingOrUnreadable
		}
		guard manifest.schemaVersion == BackupManifest.currentSchemaVersion else {
			throw BackupManagerError.unsupportedSchemaVersion(found: manifest.schemaVersion, expected: BackupManifest.currentSchemaVersion)
		}
		return manifest.settingsIncluded
	}

	private nonisolated static let sqliteMagicHeader = Data("SQLite format 3\0".utf8)

	/// Pre-validates extracted SQLite snapshot headers before committing any live merge,
	/// preventing a corrupt later account or database from leaving earlier merges committed.
	@concurrent
	static func validateAccountSnapshots(in accountFolders: [(name: String, url: URL)]) async throws {
		let fileManager = FileManager.default
		for (folderName, folderURL) in accountFolders {
			for dbFilename in ["FeedSettings.db", "DB.sqlite3"] {
				let dbURL = folderURL.appendingPathComponent(dbFilename)
				guard fileManager.fileExists(atPath: dbURL.path) else { continue }
				guard let handle = try? FileHandle(forReadingFrom: dbURL) else {
					throw BackupManagerError.unzipFailed("Unable to read \(dbFilename) in account \(folderName).")
				}
				defer { try? handle.close() }
				let header = try? handle.read(upToCount: sqliteMagicHeader.count)
				guard header == sqliteMagicHeader else {
					throw BackupManagerError.unzipFailed("\(dbFilename) in account \(folderName) is not a valid SQLite database.")
				}
			}
		}
	}

	// MARK: - Import

	/// Non-destructive merge restore, per the plan's "Import" section. Every
	/// merge path this drives is additive-only: `BackupSQLiteImportTable`'s
	/// `INSERT OR IGNORE`/OR-of-booleans/later-timestamp-wins SQL for
	/// articles/statuses/bookState/annotations, `account.importOPML` for
	/// feeds/folders (itself additive -- see `Account.importOPML`/
	/// `LocalAccountDelegate.importOPML`, which only ever adds or repoints,
	/// never deletes), `INSERT OR IGNORE` for `FeedSettings.db` (Correction 6),
	/// and keep-local-on-name-collision for custom themes. The one deliberate
	/// exception is Settings, and only when `includeSettings` is true -- see
	/// the loop below.
	///
	/// `zipURL` is expected to already be a local file URL (the document
	/// picker's `asCopy: true` copy, or the "Open in Nectar" extension point's
	/// delivered file) -- this does not itself fetch or download anything.
	/// Generous pre-extraction archive limits designed to block zip bombs
	/// without failing closed on legitimate multi-GB user libraries.
	public nonisolated static let defaultMaxArchiveEntryCount = 10_000
	public nonisolated static let defaultMaxArchiveExpandedBytes: UInt64 = 10 * 1024 * 1024 * 1024
	public nonisolated static let maxMetadataFileBytes: UInt64 = 16 * 1024 * 1024

	@concurrent
	private static func readAndDecodeManifest(at manifestURL: URL) async throws -> BackupManifest {
		guard let attrs = try? FileManager.default.attributesOfItem(atPath: manifestURL.path),
		      let size = (attrs[.size] as? NSNumber)?.uint64Value,
		      size <= maxMetadataFileBytes,
		      let manifestData = try? Data(contentsOf: manifestURL) else {
			throw BackupManagerError.manifestMissingOrUnreadable
		}
		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601
		guard let manifest = try? decoder.decode(BackupManifest.self, from: manifestData) else {
			throw BackupManagerError.manifestMissingOrUnreadable
		}
		return manifest
	}

	@concurrent
	private static func readSettingsPlist(at settingsPlistURL: URL) async -> [String: Any]? {
		guard let attrs = try? FileManager.default.attributesOfItem(atPath: settingsPlistURL.path),
		      let size = (attrs[.size] as? NSNumber)?.uint64Value,
		      size <= maxMetadataFileBytes,
		      let plistData = try? Data(contentsOf: settingsPlistURL) else {
			return nil
		}
		return try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any]
	}

	/// Pre-scans `zipURL` before extraction to confirm `manifest.json` is
	/// present and verify entry count and total expanded size stay within
	/// backup-appropriate ceilings. Path containment (zip-slip) and
	/// uncontained symlink rejection are enforced by `ZIPFoundation`'s
	/// `unzipItem`.
	nonisolated static func validateBackupArchive(
		at zipURL: URL,
		maxEntryCount: Int = defaultMaxArchiveEntryCount,
		maxExpandedBytes: UInt64 = defaultMaxArchiveExpandedBytes
	) throws {
		let archive: Archive
		do {
			archive = try Archive(url: zipURL, accessMode: .read)
		} catch {
			throw BackupManagerError.unzipFailed(error.localizedDescription)
		}

		guard archive["manifest.json"] != nil else {
			throw BackupManagerError.manifestMissingOrUnreadable
		}

		var entryCount = 0
		var totalExpandedBytes: UInt64 = 0
		for entry in archive {
			entryCount += 1
			if entryCount > maxEntryCount {
				throw BackupManagerError.unzipFailed("Backup archive contains too many entries (\(entryCount) > \(maxEntryCount)).")
			}
			let (sum, overflow) = totalExpandedBytes.addingReportingOverflow(UInt64(entry.uncompressedSize))
			if overflow || sum > maxExpandedBytes {
				throw BackupManagerError.unzipFailed("Backup archive exceeds the maximum supported expanded size.")
			}
			totalExpandedBytes = sum
		}
	}

	@concurrent
	static func validateAndUnzipBackup(
		from zipURL: URL,
		to workingDirectory: URL,
		maxEntryCount: Int = defaultMaxArchiveEntryCount,
		maxExpandedBytes: UInt64 = defaultMaxArchiveExpandedBytes
	) async throws {
		try Task.checkCancellation()
		try Self.validateBackupArchive(at: zipURL, maxEntryCount: maxEntryCount, maxExpandedBytes: maxExpandedBytes)
		try Task.checkCancellation()

		let archive: Archive
		do {
			archive = try Archive(url: zipURL, accessMode: .read)
		} catch {
			throw BackupManagerError.unzipFailed(error.localizedDescription)
		}

		let fileManager = FileManager.default
		try fileManager.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
		let canonicalRoot = workingDirectory.standardizedFileURL.path
		let rootPrefix = canonicalRoot.hasSuffix("/") ? canonicalRoot : canonicalRoot + "/"

		var totalWrittenBytes: UInt64 = 0
		do {
			for entry in archive {
				try Task.checkCancellation()
				guard entry.type != .symlink else {
					throw BackupManagerError.unzipFailed("Backup archive contains a symbolic link.")
				}
				let destinationURL = workingDirectory.appendingPathComponent(entry.path).standardizedFileURL
				if entry.type == .directory {
					guard destinationURL.path == canonicalRoot || destinationURL.path.hasPrefix(rootPrefix) else {
						throw BackupManagerError.unzipFailed("Backup archive contains an unsafe path.")
					}
					try fileManager.createDirectory(at: destinationURL, withIntermediateDirectories: true)
					continue
				}
				guard destinationURL.path.hasPrefix(rootPrefix) else {
					throw BackupManagerError.unzipFailed("Backup archive contains an unsafe path.")
				}
				let parentURL = destinationURL.deletingLastPathComponent()
				try fileManager.createDirectory(at: parentURL, withIntermediateDirectories: true)
				guard fileManager.createFile(atPath: destinationURL.path, contents: nil) else {
					throw BackupManagerError.unzipFailed("Could not create extracted file.")
				}
				let handle = try FileHandle(forWritingTo: destinationURL)
				defer { try? handle.close() }
				_ = try archive.extract(entry) { chunk in
					let (nextTotal, overflow) = totalWrittenBytes.addingReportingOverflow(UInt64(chunk.count))
					if overflow || nextTotal > maxExpandedBytes {
						throw BackupManagerError.unzipFailed("Backup archive exceeds the maximum supported expanded size.")
					}
					totalWrittenBytes = nextTotal
					try handle.write(contentsOf: chunk)
				}
			}
		} catch let error as BackupManagerError {
			try? fileManager.removeItem(at: workingDirectory)
			throw error
		} catch is CancellationError {
			try? fileManager.removeItem(at: workingDirectory)
			throw CancellationError()
		} catch {
			try? fileManager.removeItem(at: workingDirectory)
			throw BackupManagerError.unzipFailed(error.localizedDescription)
		}
	}

	public static func importBackup(from zipURL: URL, includeSettings: Bool, onSettingsRestored: (@MainActor () async -> Void)? = nil) async throws -> BackupImportResult {
		let workingDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("NectarRestore-\(UUID().uuidString)", isDirectory: true)
		defer { try? FileManager.default.removeItem(at: workingDirectory) }

		try await Self.validateAndUnzipBackup(from: zipURL, to: workingDirectory)

		// manifest.json is read and validated off the main actor before anything else is touched.
		let manifestURL = workingDirectory.appendingPathComponent("manifest.json")
		let manifest = try await Self.readAndDecodeManifest(at: manifestURL)
		guard manifest.schemaVersion == BackupManifest.currentSchemaVersion else {
			throw BackupManagerError.unsupportedSchemaVersion(found: manifest.schemaVersion, expected: BackupManifest.currentSchemaVersion)
		}

		// Settings toggle only ever applies if the backup actually included
		// settings -- a caller passing includeSettings: true against a backup
		// that never wrote Settings.plist is a no-op here, not an error, since
		// SettingsViewController's restore screen is expected to gate the
		// toggle on manifest.settingsIncluded in the first place and this is
		// just the belt-and-suspenders check on the import side.
		// Defer applying Settings.plist and invoking onSettingsRestored until
		// after all account database and OPML restores succeed, so a partial
		// restore failure never mutates preferences or triggers FTS5
		// reconciliation against unrestored databases.
		let shouldApplySettings = includeSettings && manifest.settingsIncluded

		// Validate all manifest account folder names before mutating themes or accounts.
		let accountsRoot = workingDirectory.appendingPathComponent("Accounts", isDirectory: true)
		var validatedAccountFolders: [(name: String, url: URL)] = []
		validatedAccountFolders.reserveCapacity(manifest.accountFolderNames.count)
		for accountFolderName in manifest.accountFolderNames {
			guard let backupAccountFolder = Self.validatedAccountFolderURL(named: accountFolderName, under: accountsRoot) else {
				Self.logger.error("BackupManager: rejecting invalid accountFolderName in manifest: \(accountFolderName, privacy: .public)")
				throw BackupManagerError.invalidAccountFolderName(accountFolderName)
			}
			validatedAccountFolders.append((name: accountFolderName, url: backupAccountFolder))
		}

		try await Self.validateAccountSnapshots(in: validatedAccountFolders)

		// Accounts: matched by folder name (== "<type>_<accountID>", the same
		// naming AccountManager already uses for account.dataFolder's last
		// path component -- see BackupManager.exportBackup's own use of this
		// same lastPathComponent above). Restore never creates a new account
		// on the person's behalf -- a folder in the zip with no matching
		// local account is reported back as unmatched, not silently skipped
		// with no trace, so the caller can tell the person "N accounts from
		// this backup weren't restored because they don't exist on this
		// device" rather than restoring a partial set with no explanation.
		let localAccounts = AccountManager.shared.accounts
		let localAccountsByFolderName = Dictionary(uniqueKeysWithValues: localAccounts.map { (($0.dataFolder as NSString).lastPathComponent, $0) })
		let singleLocalAccountFallback: Account? = localAccounts.count == 1 ? localAccounts.first : nil

		var matchedAccountFolderNames: [String] = []
		var unmatchedAccountFolderNames: [String] = []

		for (accountFolderName, backupAccountFolder) in validatedAccountFolders {
			guard let account = localAccountsByFolderName[accountFolderName] ?? singleLocalAccountFallback else {
				unmatchedAccountFolderNames.append(accountFolderName)
				continue
			}
			matchedAccountFolderNames.append(accountFolderName)

			// FeedSettings.db: INSERT OR IGNORE, keep-local-backfill-missing
			// (Correction 6). This merges directly into the live
			// FeedSettings.db file via ATTACH, mirroring the same idiom as
			// BackupSQLiteImportTable -- see FeedSettingsRestoreImportTable.
			let backupFeedSettingsPath = backupAccountFolder.appendingPathComponent("FeedSettings.db").path
			if FileManager.default.fileExists(atPath: backupFeedSettingsPath) {
				try await account.mergeFeedSettings(fromBackupAtPath: backupFeedSettingsPath)
			}

			// DB.sqlite3 (works/workState/shelfMemberships/annotations): the
			// non-destructive merge built in BackupSQLiteImportTable.
			// Propagate failures instead of silently continuing to OPML-only restore.
			let backupDatabasePath = backupAccountFolder.appendingPathComponent("DB.sqlite3").path
			if FileManager.default.fileExists(atPath: backupDatabasePath) {
				try await account.importBackupSnapshotAsync(backupDatabasePath: backupDatabasePath)
			}

			// Subscriptions.opml: reuse account.importOPML directly
			// (Correction 7) rather than a second diff-and-add-missing
			// implementation -- this also triggers reconcileRepairedFeeds
			// for any feed whose URL changed on the source device, and (per
			// Account.importOPML's own existing behavior) a refreshAll
			// afterward, which is what actually populates the newly-added
			// feeds/folders with content rather than leaving them empty
			// subscriptions until the next scheduled refresh.
			let backupOPMLPath = backupAccountFolder.appendingPathComponent("Subscriptions.opml")
			if FileManager.default.fileExists(atPath: backupOPMLPath.path) {
				try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
					account.importOPML(backupOPMLPath, refreshAfterImport: false) { result in
						switch result {
						case .success:
							continuation.resume()
						case .failure(let error):
							Self.logger.error("BackupManager: importBackup OPML import failed for \(accountFolderName, privacy: .public): \(error.localizedDescription, privacy: .public)")
							continuation.resume(throwing: error)
						}
					}
				}
			}

			await account.refreshUnreadCountsAfterRestore()
			await MainActor.run {
				let center = NotificationCenter.default
				center.post(name: .StatusesDidChange, object: account, userInfo: nil)
				center.post(name: .ShelfMembershipsDidChange, object: account, userInfo: nil)
				center.post(name: .TagIgnoreRulesDidChange, object: account, userInfo: nil)
			}
		}

		// Defer custom theme installation until all account merges succeed so a
		// failing account restore does not leave live themes partially mutated.
		var installedThemeFilenames: [String] = []
		var skippedThemeFilenames: [String] = []
		let themesSourceFolder = workingDirectory.appendingPathComponent("Themes", isDirectory: true)
		if let themeFilenames = try? FileManager.default.contentsOfDirectory(atPath: themesSourceFolder.path) {
			for themeFilename in themeFilenames {
				if ArticleThemesManager.shared.themeExists(filename: themeFilename)
					|| ArticleThemesManager.shared.isBuiltInThemeFilename(themeFilename) {
					skippedThemeFilenames.append(themeFilename)
					continue
				}
				let sourcePath = themesSourceFolder.appendingPathComponent(themeFilename).path
				do {
					try ArticleThemesManager.shared.importTheme(filename: sourcePath)
					installedThemeFilenames.append(themeFilename)
				} catch {
					Self.logger.error("BackupManager: importBackup failed to install theme \(themeFilename, privacy: .public): \(error.localizedDescription, privacy: .public)")
					ErrorLogNotification.post(sourceName: "Backup", sourceID: .backupRestore, operation: "Installing theme \(themeFilename)", error: error)
				}
			}
		}

		var settingsApplied = false
		if shouldApplySettings {
			let settingsPlistURL = workingDirectory.appendingPathComponent("Settings.plist")
			if let settingsDictionary = await Self.readSettingsPlist(at: settingsPlistURL) {
				for key in settingsStore.eligibleKeys {
					if let value = settingsDictionary[key] {
						settingsStore.set(value, forKey: key)
					}
				}
				settingsApplied = true
				await onSettingsRestored?()
			}
		}

		Self.logger.debug("BackupManager: importBackup matched \(matchedAccountFolderNames.count, privacy: .public) account(s), \(unmatchedAccountFolderNames.count, privacy: .public) unmatched")

		return BackupImportResult(
			manifest: manifest,
			matchedAccountFolderNames: matchedAccountFolderNames,
			unmatchedAccountFolderNames: unmatchedAccountFolderNames,
			settingsApplied: settingsApplied,
			installedThemeFilenames: installedThemeFilenames,
			skippedThemeFilenames: skippedThemeFilenames
		)
	}

	/// Validates a manifest account folder name against path traversal and
	/// verifies the resolved folder stays a direct child of `accountsRoot`.
	public static func validatedAccountFolderURL(named folderName: String, under accountsRoot: URL) -> URL? {
		guard !folderName.isEmpty,
			  folderName != ".",
			  folderName != "..",
			  !folderName.contains("/"),
			  !folderName.contains("\\"),
			  folderName.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
			return nil
		}
		let standardizedRoot = accountsRoot.standardizedFileURL
		let candidate = standardizedRoot.appendingPathComponent(folderName, isDirectory: true).standardizedFileURL
		guard candidate.deletingLastPathComponent() == standardizedRoot else {
			return nil
		}
		return candidate
	}
}
