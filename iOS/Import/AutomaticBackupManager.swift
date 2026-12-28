//
//  AutomaticBackupManager.swift
//  NetNewsWire-iOS
//

import Foundation
import os
import BackgroundTasks
import BackupRestore
import Account
import ActivityLog
import RSCore
import ErrorLog

@MainActor
final class AutomaticBackupManager {
	static let shared = AutomaticBackupManager()
	nonisolated static let backgroundTaskIdentifier = "com.kyrielie.nectar.auto-backup"
	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.kyrielie.nectar", category: "AutomaticBackupManager")

	private let defaults: UserDefaults

	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
	}

	private enum Keys {
		static let enabled = "automaticBackupEnabled"
		static let bookmarkData = "automaticBackupFolderBookmark"
		static let folderDisplayName = "automaticBackupFolderName"
		static let schedule = "automaticBackupSchedule"
		static let retention = "automaticBackupRetention"
		static let includeSettings = "automaticBackupIncludeSettings"
		static let lastBackupDate = "automaticBackupLastDate"
		static let lastBackupSize = "automaticBackupLastSize"
		static let lastFailureReason = "automaticBackupLastFailure"
	}

	private var inFlightTask: Task<Bool, Never>?

	var isEnabled: Bool {
		get { defaults.bool(forKey: Keys.enabled) }
		set { defaults.set(newValue, forKey: Keys.enabled) }
	}

	var folderDisplayName: String? {
		get { defaults.string(forKey: Keys.folderDisplayName) }
		set { defaults.set(newValue, forKey: Keys.folderDisplayName) }
	}

	var schedule: AutomaticBackupSchedule {
		get {
			guard let raw = defaults.string(forKey: Keys.schedule),
				  let value = AutomaticBackupSchedule(rawValue: raw) else { return .daily }
			return value
		}
		set { defaults.set(newValue.rawValue, forKey: Keys.schedule) }
	}

	var retentionMode: AutomaticBackupRetentionMode {
		get {
			guard let raw = defaults.string(forKey: Keys.retention),
				  let value = AutomaticBackupRetentionMode(rawValue: raw) else { return .overwriteLatest }
			return value
		}
		set { defaults.set(newValue.rawValue, forKey: Keys.retention) }
	}

	var lastBackupDate: Date? {
		get { defaults.object(forKey: Keys.lastBackupDate) as? Date }
		set { defaults.set(newValue, forKey: Keys.lastBackupDate) }
	}

	var lastBackupSize: Int64 {
		get { Int64(defaults.integer(forKey: Keys.lastBackupSize)) }
		set { defaults.set(Int(newValue), forKey: Keys.lastBackupSize) }
	}

	var includeSettings: Bool {
		get {
			if defaults.object(forKey: Keys.includeSettings) == nil {
				return true
			}
			return defaults.bool(forKey: Keys.includeSettings)
		}
		set { defaults.set(newValue, forKey: Keys.includeSettings) }
	}

	var lastFailureReason: String? {
		get { defaults.string(forKey: Keys.lastFailureReason) }
		set { defaults.set(newValue, forKey: Keys.lastFailureReason) }
	}

	func clearFolderURL() {
		defaults.removeObject(forKey: Keys.bookmarkData)
		folderDisplayName = nil
		isEnabled = false
		lastFailureReason = nil
		BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.backgroundTaskIdentifier)
	}

	func saveFolderURL(_ url: URL) throws {
		let accessed = url.startAccessingSecurityScopedResource()
		defer {
			if accessed { url.stopAccessingSecurityScopedResource() }
		}
		let data = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
		defaults.set(data, forKey: Keys.bookmarkData)
		folderDisplayName = url.lastPathComponent
		lastFailureReason = nil
	}

	nonisolated static func registerBackgroundTask() {
		BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.backgroundTaskIdentifier, using: nil) { task in
			nonisolated(unsafe) let bgTask = task
			let backupTask = Task { @MainActor in
				let success = await AutomaticBackupManager.shared.runSerializedBackup()
				AutomaticBackupManager.shared.scheduleBackgroundTaskIfNeeded()
				bgTask.setTaskCompleted(success: success)
			}
			task.expirationHandler = {
				backupTask.cancel()
			}
		}
	}

	func scheduleBackgroundTaskIfNeeded() {
		guard isEnabled else { return }
		let request = BGProcessingTaskRequest(identifier: Self.backgroundTaskIdentifier)
		request.earliestBeginDate = Date(timeIntervalSinceNow: schedule.interval)
		request.requiresNetworkConnectivity = false
		request.requiresExternalPower = estimatedDatabaseSize() > 100 * 1024 * 1024
		do {
			try BGTaskScheduler.shared.submit(request)
		} catch {
			Self.logger.error("Failed to submit automatic backup background task: \(error.localizedDescription, privacy: .public)")
		}
	}

	func runForegroundCatchUpIfNeeded() {
		guard isEnabled, inFlightTask == nil else { return }
		guard AutomaticBackupCoordinator.isDue(lastBackupDate: lastBackupDate, schedule: schedule) else { return }
		_ = startSerializedBackupTask(scheduleAfter: true)
	}

	/// Serializes background, foreground catch-up, and manual automatic backups
	/// through `inFlightTask` so two callers never write to `tempFilename` at once.
	@discardableResult
	func runSerializedBackup() async -> Bool {
		if let existing = inFlightTask {
			return await existing.value
		}
		let task = startSerializedBackupTask(scheduleAfter: false)
		return await withTaskCancellationHandler {
			await task.value
		} onCancel: {
			task.cancel()
		}
	}

	private func startSerializedBackupTask(scheduleAfter: Bool) -> Task<Bool, Never> {
		let task = Task(priority: .utility) { [weak self] in
			guard let self else { return false }
			let succeeded = await self.performBackup()
			await MainActor.run {
				if scheduleAfter {
					self.scheduleBackgroundTaskIfNeeded()
				}
				self.inFlightTask = nil
			}
			return succeeded
		}
		inFlightTask = task
		return task
	}

	@discardableResult
	func performBackup() async -> Bool {
		guard let bookmarkData = defaults.data(forKey: Keys.bookmarkData) else {
			recordFailure("No destination folder selected.")
			return false
		}

		var isStale = false
		guard let folderURL = try? URL(resolvingBookmarkData: bookmarkData, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale) else {
			recordFailure("Automatic backup destination folder is unreachable.")
			return false
		}

		let accessed = folderURL.startAccessingSecurityScopedResource()
		defer {
			if accessed { folderURL.stopAccessingSecurityScopedResource() }
		}

		if isStale, let refreshed = try? folderURL.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) {
			defaults.set(refreshed, forKey: Keys.bookmarkData)
		}

		do {
			try Task.checkCancellation()
			let dbSize = estimatedDatabaseSize()
			_ = try AutomaticBackupCoordinator.hasSufficientDiskSpace(at: folderURL, estimatedDatabaseSize: dbSize)

			let hasSettings = BackupManager.settingsStore.eligibleKeys.contains { BackupManager.settingsStore.object(forKey: $0) != nil }
			let backupURL = try await DatabaseMaintenanceCoordinator.shared.withMaintenance(kind: .backupExport, detail: "Automatic Backup") {
				await GuideSampleWork.cleanupAllAccounts()
				return try await ActivityLog.shared.logActivity(owner: .app, kind: .exportBackup, detail: "Automatic Backup") {
					try await BackupManager.exportBackup(includeSettings: includeSettings && hasSettings)
				}
			}
			defer { try? FileManager.default.removeItem(at: backupURL.deletingLastPathComponent()) }

			let mode = retentionMode
			let finalSize = try await Self.finalizeBackupFile(
				exportedBackupURL: backupURL,
				destinationFolderURL: folderURL,
				retentionMode: mode
			)

			lastBackupSize = finalSize
			lastBackupDate = Date()
			lastFailureReason = nil
			return true
		} catch is CancellationError {
			Self.logger.info("Automatic backup cancelled before completion")
			return false
		} catch {
			recordFailure(error.localizedDescription)
			return false
		}
	}

	@concurrent
	static func finalizeBackupFile(
		exportedBackupURL: URL,
		destinationFolderURL: URL,
		retentionMode: AutomaticBackupRetentionMode
	) async throws -> Int64 {
		let fileManager = FileManager.default
		let tempURL = destinationFolderURL.appendingPathComponent(AutomaticBackupCoordinator.tempFilename)
		try? fileManager.removeItem(at: tempURL)

		var movedTemp = false
		defer {
			if !movedTemp {
				try? fileManager.removeItem(at: tempURL)
			}
		}

		try Task.checkCancellation()
		try fileManager.copyItem(at: exportedBackupURL, to: tempURL)
		try Task.checkCancellation()

		guard AutomaticBackupCoordinator.validateZipHeader(at: tempURL) else {
			throw AutomaticBackupError.invalidArchiveHeader
		}

		let destFilename = AutomaticBackupCoordinator.destinationFilename(for: retentionMode)
		let destURL = destinationFolderURL.appendingPathComponent(destFilename)
		if fileManager.fileExists(atPath: destURL.path) {
			_ = try fileManager.replaceItemAt(destURL, withItemAt: tempURL)
		} else {
			try fileManager.moveItem(at: tempURL, to: destURL)
		}
		movedTemp = true

		let attrs = try? fileManager.attributesOfItem(atPath: destURL.path)
		let finalSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

		if let existing = try? fileManager.contentsOfDirectory(atPath: destinationFolderURL.path) {
			for fileToRemove in AutomaticBackupCoordinator.filesToPrune(existingFilenames: existing, mode: retentionMode) {
				try? fileManager.removeItem(at: destinationFolderURL.appendingPathComponent(fileToRemove))
			}
		}

		return finalSize
	}

	private func estimatedDatabaseSize() -> Int64 {
		let account = AccountManager.shared.defaultAccount
		let dbPath = (account.dataFolder as NSString).appendingPathComponent("DB.sqlite3")
		let attrs = try? FileManager.default.attributesOfItem(atPath: dbPath)
		return (attrs?[.size] as? NSNumber)?.int64Value ?? 10 * 1024 * 1024
	}

	private func recordFailure(_ message: String) {
		lastFailureReason = message
		ErrorLogNotification.post(sourceName: "Backup & Restore", sourceID: .backupRestore, operation: "Automatic Backup", errorMessage: message)
	}
}
