//
//  DatabaseMaintenanceCoordinator.swift
//  Nectar
//

import Foundation
import UIKit
import os

/// Coordinates long-running database maintenance operations (compaction/vacuum,
/// backup archive creation, FTS rebuilds) with iOS background-task assertions so
/// iOS does not suspend the app mid-transaction.
///
/// Uses `ObservableObject` (rather than `@Observable`) to preserve iOS 16.0
/// deployment target compatibility.
@MainActor
final class DatabaseMaintenanceCoordinator: ObservableObject {

	static let shared = DatabaseMaintenanceCoordinator()

	private static let logger = Logger(subsystem: "com.kyrielie.nectar", category: "DatabaseMaintenance")

	enum MaintenanceKind: Sendable, Hashable {
		case compactAndVacuum
		case backupExport
		case backupRestore
		case ftsRebuild

		var displayName: String {
			switch self {
			case .compactAndVacuum:
				return NSLocalizedString("Compacting and vacuuming database", comment: "Database maintenance kind")
			case .backupExport:
				return NSLocalizedString("Creating backup archive", comment: "Database maintenance kind")
			case .backupRestore:
				return NSLocalizedString("Restoring from backup", comment: "Database maintenance kind")
			case .ftsRebuild:
				return NSLocalizedString("Rebuilding search index", comment: "Database maintenance kind")
			}
		}
	}

	struct MaintenanceOperation: Identifiable, Sendable {
		let id: UUID
		let kind: MaintenanceKind
		let detail: String
		let startedAt: Date
		fileprivate let onCancel: (@Sendable () -> Void)?

		init(
			id: UUID = UUID(),
			kind: MaintenanceKind,
			detail: String,
			startedAt: Date = Date(),
			onCancel: (@Sendable () -> Void)? = nil
		) {
			self.id = id
			self.kind = kind
			self.detail = detail
			self.startedAt = startedAt
			self.onCancel = onCancel
		}
	}

	typealias BeginBackgroundTaskHandler = @MainActor (_ name: String, _ expirationHandler: @escaping @MainActor () -> Void) -> UIBackgroundTaskIdentifier
	typealias EndBackgroundTaskHandler = @MainActor (_ identifier: UIBackgroundTaskIdentifier) -> Void

	@Published private(set) var activeOperations: [UUID: MaintenanceOperation] = [:]

	private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
	private let beginBackgroundTask: BeginBackgroundTaskHandler
	private let endBackgroundTask: EndBackgroundTaskHandler

	var isMaintenanceInProgress: Bool {
		!activeOperations.isEmpty
	}

	var isCompacting: Bool {
		activeOperations.values.contains { $0.kind == .compactAndVacuum }
	}

	var isExportingBackup: Bool {
		activeOperations.values.contains { $0.kind == .backupExport }
	}

	var isRestoringBackup: Bool {
		activeOperations.values.contains { $0.kind == .backupRestore }
	}

	var isRebuildingFTS: Bool {
		activeOperations.values.contains { $0.kind == .ftsRebuild }
	}

	var currentSummary: String? {
		guard !activeOperations.isEmpty else { return nil }
		let names = Set(activeOperations.values.map(\.kind.displayName))
		return names.sorted().joined(separator: ", ")
	}

	init(
		beginBackgroundTask: BeginBackgroundTaskHandler? = nil,
		endBackgroundTask: EndBackgroundTaskHandler? = nil
	) {
		self.beginBackgroundTask = beginBackgroundTask ?? { name, expiration in
			UIApplication.shared.beginBackgroundTask(withName: name) {
				Task { @MainActor in
					expiration()
				}
			}
		}
		self.endBackgroundTask = endBackgroundTask ?? { identifier in
			UIApplication.shared.endBackgroundTask(identifier)
		}
	}

	/// Runs an asynchronous operation within the scope of a maintenance token and
	/// an iOS background-task assertion.
	func withMaintenance<T>(
		kind: MaintenanceKind,
		detail: String = "",
		onCancel: (@Sendable () -> Void)? = nil,
		work: () async throws -> T
	) async rethrows -> T {
		let id = beginOperation(kind: kind, detail: detail, onCancel: onCancel)
		defer { endOperation(id: id) }
		return try await work()
	}

	/// Cancels all active operations that registered a cancellation handler.
	func cancelAll() {
		Self.logger.warning("Cancelling all active database maintenance operations (\(self.activeOperations.count))")
		let ops = Array(activeOperations.values)
		for op in ops {
			op.onCancel?()
		}
	}

	private func beginOperation(
		kind: MaintenanceKind,
		detail: String,
		onCancel: (@Sendable () -> Void)?
	) -> UUID {
		let op = MaintenanceOperation(
			id: UUID(),
			kind: kind,
			detail: detail,
			startedAt: Date(),
			onCancel: onCancel
		)
		activeOperations[op.id] = op
		updateBackgroundTaskState()
		Self.logger.info("Started database maintenance: \(kind.displayName, privacy: .public) (\(op.id.uuidString, privacy: .public))")
		return op.id
	}

	private func endOperation(id: UUID) {
		guard let op = activeOperations.removeValue(forKey: id) else { return }
		updateBackgroundTaskState()
		let duration = String(format: "%.1fs", Date().timeIntervalSince(op.startedAt))
		Self.logger.info("Finished database maintenance: \(op.kind.displayName, privacy: .public) in \(duration, privacy: .public)")
	}

	private func updateBackgroundTaskState() {
		if !activeOperations.isEmpty {
			if backgroundTaskID == .invalid {
				backgroundTaskID = beginBackgroundTask("com.kyrielie.nectar.database-maintenance") { [weak self] in
					guard let self else { return }
					self.cancelAll()
					if self.backgroundTaskID != .invalid {
						let taskID = self.backgroundTaskID
						self.backgroundTaskID = .invalid
						self.endBackgroundTask(taskID)
					}
				}
			}
		} else if backgroundTaskID != .invalid {
			let taskID = backgroundTaskID
			backgroundTaskID = .invalid
			endBackgroundTask(taskID)
		}
	}
}
