//
//  AutomaticBackupManager.swift
//  NetNewsWire-iOS
//

import Foundation
import BackgroundTasks
import BackupRestore
import Account
import RSCore

@MainActor
final class AutomaticBackupManager {
	static let shared = AutomaticBackupManager()
	static let backgroundTaskIdentifier = "com.kyrielie.nectar.auto-backup"

	private enum Keys {
		static let enabled = "automaticBackupEnabled"
		static let bookmarkData = "automaticBackupFolderBookmark"
		static let folderDisplayName = "automaticBackupFolderName"
		static let schedule = "automaticBackupSchedule"
		static let retention = "automaticBackupRetention"
		static let lastBackupDate = "automaticBackupLastDate"
		static let lastBackupSize = "automaticBackupLastSize"
		static let lastFailureReason = "automaticBackupLastFailure"
	}

	private var inFlightTask: Task<Void, Never>?

	var isEnabled: Bool {
		get { UserDefaults.standard.bool(forKey: Keys.enabled) }
		set { UserDefaults.standard.set(newValue, forKey: Keys.enabled) }
	}

	var folderDisplayName: String? {
		get { UserDefaults.standard.string(forKey: Keys.folderDisplayName) }
		set { UserDefaults.standard.set(newValue, forKey: Keys.folderDisplayName) }
	}

	var schedule: AutomaticBackupSchedule {
		get {
			guard let raw = UserDefaults.standard.string(forKey: Keys.schedule),
				  let value = AutomaticBackupSchedule(rawValue: raw) else { return .daily }
			return value
		}
		set { UserDefaults.standard.set(newValue.rawValue, forKey: Keys.schedule) }
	}

	var retentionMode: AutomaticBackupRetentionMode {
		get {
			guard let raw = UserDefaults.standard.string(forKey: Keys.retention),
				  let value = AutomaticBackupRetentionMode(rawValue: raw) else { return .overwriteLatest }
			return value
		}
		set { UserDefaults.standard.set(newValue.rawValue, forKey: Keys.retention) }
	}

	var lastBackupDate: Date? {
		get { UserDefaults.standard.object(forKey: Keys.lastBackupDate) as? Date }
		set { UserDefaults.standard.set(newValue, forKey: Keys.lastBackupDate) }
	}

	var lastBackupSize: Int64 {
		get { Int64(UserDefaults.standard.integer(forKey: Keys.lastBackupSize)) }
		set { UserDefaults.standard.set(Int(newValue), forKey: Keys.lastBackupSize) }
	}

	var lastFailureReason: String? {
		get { UserDefaults.standard.string(forKey: Keys.lastFailureReason) }
		set { UserDefaults.standard.set(newValue, forKey: Keys.lastFailureReason) }
	}

	func saveFolderURL(_ url: URL) throws {
		let accessed = url.startAccessingSecurityScopedResource()
		defer {
			if accessed { url.stopAccessingSecurityScopedResource() }
		}
		let data = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
		UserDefaults.standard.set(data, forKey: Keys.bookmarkData)
		folderDisplayName = url.lastPathComponent
		lastFailureReason = nil
	}

	func registerBackgroundTask() {
		BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.backgroundTaskIdentifier, using: nil) { [weak self] task in
			guard let processingTask = task as? BGProcessingTask else {
				task.setTaskCompleted(success: false)
				return
			}
			Task { @MainActor in
				self?.handleBackgroundTask(processingTask)
			}
		}
	}

	func scheduleBackgroundTaskIfNeeded() {
		guard isEnabled else { return }
		let request = BGProcessingTaskRequest(identifier: Self.backgroundTaskIdentifier)
		request.earliestBeginDate = Date(timeIntervalSinceNow: schedule.interval)
		request.requiresNetworkConnectivity = false
		request.requiresExternalPower = estimatedDatabaseSize() > 100 * 1024 * 1024
		try? BGTaskScheduler.shared.submit(request)
	}

	func runForegroundCatchUpIfNeeded() {
		guard isEnabled, inFlightTask == nil else { return }
		guard AutomaticBackupCoordinator.isDue(lastBackupDate: lastBackupDate, schedule: schedule) else { return }
		inFlightTask = Task(priority: .utility) { [weak self] in
			await self?.performBackup()
			await MainActor.run {
				self?.inFlightTask = nil
			}
		}
	}

	private func handleBackgroundTask(_ task: BGProcessingTask) {
		let backupTask = Task {
			await performBackup()
			task.setTaskCompleted(success: true)
		}
		task.expirationHandler = {
			backupTask.cancel()
		}
		scheduleBackgroundTaskIfNeeded()
	}

	func performBackup() async {
		guard let bookmarkData = UserDefaults.standard.data(forKey: Keys.bookmarkData) else {
			recordFailure("No destination folder selected.")
			return
		}

		var isStale = false
		guard let folderURL = try? URL(resolvingBookmarkData: bookmarkData, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale) else {
			recordFailure("Automatic backup destination folder is unreachable.")
			return
		}

		if isStale, let refreshed = try? folderURL.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) {
			UserDefaults.standard.set(refreshed, forKey: Keys.bookmarkData)
		}

		let accessed = folderURL.startAccessingSecurityScopedResource()
		defer {
			if accessed { folderURL.stopAccessingSecurityScopedResource() }
		}

		do {
			let dbSize = estimatedDatabaseSize()
			_ = try AutomaticBackupCoordinator.hasSufficientDiskSpace(at: folderURL, estimatedDatabaseSize: dbSize)

			let tempURL = folderURL.appendingPathComponent(AutomaticBackupCoordinator.tempFilename)
			try? FileManager.default.removeItem(at: tempURL)

			let accounts = AccountManager.shared.accounts
			let backupURL = try await BackupManager.exportBackup(accounts: accounts)
			defer { try? FileManager.default.removeItem(at: backupURL) }

			try FileManager.default.copyItem(at: backupURL, to: tempURL)
			guard AutomaticBackupCoordinator.validateZipHeader(at: tempURL) else {
				try? FileManager.default.removeItem(at: tempURL)
				throw AutomaticBackupError.invalidArchiveHeader
			}

			let destFilename = AutomaticBackupCoordinator.destinationFilename(for: retentionMode)
			let destURL = folderURL.appendingPathComponent(destFilename)
			if FileManager.default.fileExists(atPath: destURL.path) {
				_ = try FileManager.default.replaceItemAt(destURL, withItemAt: tempURL)
			} else {
				try FileManager.default.moveItem(at: tempURL, to: destURL)
			}

			let attrs = try? FileManager.default.attributesOfItem(atPath: destURL.path)
			lastBackupSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
			lastBackupDate = Date()
			lastFailureReason = nil

			if let existing = try? FileManager.default.contentsOfDirectory(atPath: folderURL.path) {
				for fileToRemove in AutomaticBackupCoordinator.filesToPrune(existingFilenames: existing, mode: retentionMode) {
					try? FileManager.default.removeItem(at: folderURL.appendingPathComponent(fileToRemove))
				}
			}
		} catch {
			recordFailure(error.localizedDescription)
		}
	}

	private func estimatedDatabaseSize() -> Int64 {
		guard let account = AccountManager.shared.defaultAccount else { return 10 * 1024 * 1024 }
		let dbPath = account.dataFolder.appendingPathComponent("DB.sqlite3").path
		let attrs = try? FileManager.default.attributesOfItem(atPath: dbPath)
		return (attrs?[.size] as? NSNumber)?.int64Value ?? 10 * 1024 * 1024
	}

	private func recordFailure(_ message: String) {
		lastFailureReason = message
		ErrorLogNotification.post(sourceName: "Backup & Restore", sourceID: .backupRestore, operation: "Automatic Backup", errorMessage: message)
	}
}
