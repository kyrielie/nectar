//
//  WidgetSnapshotStore.swift
//  Nectar
//

import Foundation
import os

// MARK: - App Group Snapshot & Action Store

public enum WidgetSnapshotStore {

	private static let logger = Logger(subsystem: "com.kyrielie.nectar.widgets", category: "snapshot")
	private static let cursorLock = NSLock()
	private static let actionLock = NSLock()
	private static let errorLock = NSLock()
	private static let maxErrorRecords = 50

	private static var isRunningTests: Bool {
		ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
			|| ProcessInfo.processInfo.environment["XCTestBundlePath"] != nil
			|| ProcessInfo.processInfo.environment["XCTestSessionIdentifier"] != nil
			|| NSClassFromString("XCTestCase") != nil
	}

	public static var cursorDefaults: UserDefaults {
		if isRunningTests {
			return UserDefaults(suiteName: "com.kyrielie.nectar.test-widget-cursor") ?? .standard
		}
		return UserDefaults(suiteName: WidgetAppGroup.resolvedGroupIdentifier) ?? .standard
	}

	public static func load(
		from url: URL? = WidgetAppGroup.snapshotURL,
		errorsURL: URL? = WidgetAppGroup.errorLogURL
	) -> WidgetSnapshot? {
		guard let url else { return nil }
		guard let data = try? coordinateRead(at: url, { try Data(contentsOf: $0) }) else {
			return nil
		}
		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601
		do {
			return try decoder.decode(WidgetSnapshot.self, from: data)
		} catch {
			let message = String(describing: error)
			logger.error("Failed to decode widget_snapshot.json: \(message, privacy: .public)")
			recordError(operation: "Decoding widget snapshot", message: message, errorsURL: errorsURL)
			return nil
		}
	}

	public static func save(_ snapshot: WidgetSnapshot, to url: URL? = WidgetAppGroup.snapshotURL) throws {
		guard let url else {
			throw NSError(
				domain: "com.kyrielie.nectar.widgets",
				code: 1,
				userInfo: [
					NSLocalizedDescriptionKey: "Widget App Group container is unavailable for \(WidgetAppGroup.resolvedGroupIdentifier)."
				]
			)
		}
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		let data = try encoder.encode(snapshot)
		try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
		try coordinateWrite(at: url) { coordinatedURL in
			try data.write(to: coordinatedURL, options: [.atomic])
		}
	}

	/// Saves `snapshot` while re-reading `actionsURL` inside the coordinated snapshot write
	/// so an action enqueued concurrently by the widget extension is not visually reverted.
	public static func saveResolvingPendingActions(
		_ snapshot: WidgetSnapshot,
		to url: URL? = WidgetAppGroup.snapshotURL,
		actionsURL: URL? = WidgetAppGroup.pendingActionsURL,
		applyPending: (WidgetSnapshot, [WidgetPendingAction]) -> WidgetSnapshot
	) throws -> WidgetSnapshot {
		guard let url else {
			throw NSError(
				domain: "com.kyrielie.nectar.widgets",
				code: 1,
				userInfo: [
					NSLocalizedDescriptionKey: "Widget App Group container is unavailable for \(WidgetAppGroup.resolvedGroupIdentifier)."
				]
			)
		}
		actionLock.lock()
		defer { actionLock.unlock() }
		try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
		var writtenSnapshot = snapshot
		try coordinateWrite(at: url) { coordinatedURL in
			let pending = actionsURL.map { decodePendingActions(from: $0) } ?? []
			let effective = applyPending(snapshot, pending)
			let encoder = JSONEncoder()
			encoder.dateEncodingStrategy = .iso8601
			let data = try encoder.encode(effective)
			try data.write(to: coordinatedURL, options: [.atomic])
			writtenSnapshot = effective
		}
		return writtenSnapshot
	}

	/// Appends a widget-extension diagnostic record to the shared App Group container
	/// so the host app can relay it into ErrorLog on next foreground.
	public static func recordError(
		operation: String,
		message: String,
		errorsURL: URL? = WidgetAppGroup.errorLogURL
	) {
		errorLock.lock()
		defer { errorLock.unlock() }
		guard let errorsURL else { return }
		try? FileManager.default.createDirectory(at: errorsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
		try? coordinateWrite(at: errorsURL) { coordinatedURL in
			var records = decodeErrorRecords(from: coordinatedURL)
			records.append(WidgetErrorRecord(operation: operation, message: message))
			if records.count > maxErrorRecords {
				records = Array(records.suffix(maxErrorRecords))
			}
			let encoder = JSONEncoder()
			encoder.dateEncodingStrategy = .iso8601
			let data = try encoder.encode(records)
			try data.write(to: coordinatedURL, options: [.atomic])
		}
	}

	/// Reads and clears all queued widget-extension errors for the host app to record in ErrorLog.
	public static func drainErrors(from errorsURL: URL? = WidgetAppGroup.errorLogURL) -> [WidgetErrorRecord] {
		errorLock.lock()
		defer { errorLock.unlock() }
		guard let errorsURL else { return [] }
		var drained: [WidgetErrorRecord] = []
		try? coordinateWrite(at: errorsURL) { coordinatedURL in
			let records = decodeErrorRecords(from: coordinatedURL)
			if !records.isEmpty {
				try? FileManager.default.removeItem(at: coordinatedURL)
			}
			drained = records
		}
		return drained
	}

	public static func cursor(forKey key: String, userDefaults: UserDefaults? = nil) -> Int {
		let defaults = userDefaults ?? cursorDefaults
		cursorLock.lock()
		defer { cursorLock.unlock() }
		return defaults.integer(forKey: key)
	}

	@discardableResult
	public static func incrementCursor(forKey key: String, by step: Int = 1, userDefaults: UserDefaults? = nil) -> Int {
		let defaults = userDefaults ?? cursorDefaults
		cursorLock.lock()
		defer { cursorLock.unlock() }
		let next = defaults.integer(forKey: key) + step
		defaults.set(next, forKey: key)
		return next
	}

	public static func pinnedSelection(forKey key: String, userDefaults: UserDefaults? = nil) -> WidgetPinnedSelection? {
		let defaults = userDefaults ?? cursorDefaults
		cursorLock.lock()
		defer { cursorLock.unlock() }
		guard let data = defaults.data(forKey: pinnedKey(for: key)) else { return nil }
		return try? JSONDecoder().decode(WidgetPinnedSelection.self, from: data)
	}

	public static func setPinnedSelection(_ selection: WidgetPinnedSelection, forKey key: String, userDefaults: UserDefaults? = nil) {
		let defaults = userDefaults ?? cursorDefaults
		cursorLock.lock()
		defer { cursorLock.unlock() }
		if let data = try? JSONEncoder().encode(selection) {
			defaults.set(data, forKey: pinnedKey(for: key))
		}
	}

	public static func clearPinnedSelection(forKey key: String, userDefaults: UserDefaults? = nil) {
		let defaults = userDefaults ?? cursorDefaults
		cursorLock.lock()
		defer { cursorLock.unlock() }
		defaults.removeObject(forKey: pinnedKey(for: key))
	}

	private static func pinnedKey(for key: String) -> String {
		"\(key).pinned"
	}

	/// Appends a pending widget mutation and optimistically patches `widget_snapshot.json`
	/// so interactive widget toggles update immediately without opening SQLite in the extension.
	/// Coordinates `actionsURL` and `snapshotURL` sequentially to avoid nested-lock deadlocks.
	@discardableResult
	public static func enqueuePendingAction(
		_ action: WidgetPendingAction,
		actionsURL: URL? = WidgetAppGroup.pendingActionsURL,
		snapshotURL: URL? = WidgetAppGroup.snapshotURL
	) -> Bool {
		actionLock.lock()
		defer { actionLock.unlock() }

		if let actionsURL {
			do {
				try FileManager.default.createDirectory(at: actionsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
				try coordinateWrite(at: actionsURL) { coordinatedURL in
					var existing = decodePendingActions(from: coordinatedURL)
					existing.append(action)
					let encoder = JSONEncoder()
					encoder.dateEncodingStrategy = .iso8601
					let data = try encoder.encode(existing)
					try data.write(to: coordinatedURL, options: [.atomic])
				}
			} catch {
				let message = String(describing: error)
				logger.error("Failed to enqueue pending widget action: \(message, privacy: .public)")
				recordError(operation: "Enqueueing widget action", message: message)
				return false
			}
		}

		if let snapshotURL {
			do {
				try coordinateWrite(at: snapshotURL) { coordinatedURL in
					guard let data = try? Data(contentsOf: coordinatedURL) else { return }
					let decoder = JSONDecoder()
					decoder.dateDecodingStrategy = .iso8601
					guard let snapshot = try? decoder.decode(WidgetSnapshot.self, from: data) else { return }
					let patched = applyOptimistic(action: action, to: snapshot)
					let encoder = JSONEncoder()
					encoder.dateEncodingStrategy = .iso8601
					let encoded = try encoder.encode(patched)
					try encoded.write(to: coordinatedURL, options: [.atomic])
				}
			} catch {
				let message = String(describing: error)
				logger.error("Failed to optimistically patch widget_snapshot.json: \(message, privacy: .public)")
				recordError(operation: "Patching widget snapshot", message: message)
			}
		}
		return true
	}

	/// Reads all queued widget actions without removing them from disk.
	public static func peekPendingActions(from actionsURL: URL? = WidgetAppGroup.pendingActionsURL) -> [WidgetPendingAction] {
		actionLock.lock()
		defer { actionLock.unlock() }

		guard let actionsURL else { return [] }
		return (try? coordinateRead(at: actionsURL) { coordinatedURL in
			decodePendingActions(from: coordinatedURL)
		}) ?? []
	}

	/// Removes only the acknowledged widget action IDs from `pending_actions.json`.
	public static func acknowledgePendingActions(ids: Set<UUID>, from actionsURL: URL? = WidgetAppGroup.pendingActionsURL) {
		guard !ids.isEmpty, let actionsURL else { return }
		actionLock.lock()
		defer { actionLock.unlock() }

		try? coordinateWrite(at: actionsURL) { coordinatedURL in
			let actions = decodePendingActions(from: coordinatedURL)
			let remaining = actions.filter { !ids.contains($0.id) }
			if remaining.isEmpty {
				try? FileManager.default.removeItem(at: coordinatedURL)
			} else {
				let encoder = JSONEncoder()
				encoder.dateEncodingStrategy = .iso8601
				let data = try encoder.encode(remaining)
				try data.write(to: coordinatedURL, options: [.atomic])
			}
		}
	}

	/// Reads and atomically clears all queued widget actions for the host app to commit.
	public static func drainPendingActions(from actionsURL: URL? = WidgetAppGroup.pendingActionsURL) -> [WidgetPendingAction] {
		actionLock.lock()
		defer { actionLock.unlock() }

		guard let actionsURL else { return [] }
		var drained: [WidgetPendingAction] = []
		try? coordinateWrite(at: actionsURL) { coordinatedURL in
			let actions = decodePendingActions(from: coordinatedURL)
			if !actions.isEmpty {
				try? FileManager.default.removeItem(at: coordinatedURL)
			}
			drained = actions
		}
		return drained
	}

	private static func coordinateRead<T>(at url: URL, _ body: (URL) throws -> T) throws -> T {
		var coordinatorError: NSError?
		var result: Result<T, Error>?
		let coordinator = NSFileCoordinator(filePresenter: nil)
		coordinator.coordinate(readingItemAt: url, options: [.withoutChanges], error: &coordinatorError) { coordinatedURL in
			result = Result { try body(coordinatedURL) }
		}
		if let coordinatorError { throw coordinatorError }
		guard let result else {
			throw CocoaError(.fileReadUnknown)
		}
		return try result.get()
	}

	private static func coordinateWrite<T>(at url: URL, _ body: (URL) throws -> T) throws -> T {
		var coordinatorError: NSError?
		var result: Result<T, Error>?
		let coordinator = NSFileCoordinator(filePresenter: nil)
		coordinator.coordinate(writingItemAt: url, options: [.forReplacing], error: &coordinatorError) { coordinatedURL in
			result = Result { try body(coordinatedURL) }
		}
		if let coordinatorError { throw coordinatorError }
		guard let result else {
			throw CocoaError(.fileWriteUnknown)
		}
		return try result.get()
	}

	public static func applyOptimistic(action: WidgetPendingAction, to snapshot: WidgetSnapshot) -> WidgetSnapshot {
		func patch(_ items: [WidgetWorkItem]) -> [WidgetWorkItem] {
			items.map { item in
				guard item.articleID == action.articleID else { return item }
				switch action.action {
				case .toggleLike:
					return item.toggling(isLiked: action.desiredState ?? !item.isLiked)
				case .toggleReadLater:
					return item.toggling(isInReadLater: action.desiredState ?? !item.isInReadLater)
				}
			}
		}
		let patchedAnniversaries = snapshot.anniversaryWorksByMonthDay.mapValues(patch)
		return WidgetSnapshot(
			schemaVersion: snapshot.schemaVersion,
			generatedAt: snapshot.generatedAt,
			libraryName: snapshot.libraryName,
			theme: snapshot.theme,
			today: snapshot.today,
			currentlyReading: patch(snapshot.currentlyReading),
			insights: snapshot.insights,
			sentences: snapshot.sentences,
			readLaterPool: patch(snapshot.readLaterPool),
			freeformTags: snapshot.freeformTags,
			anniversaryWorksByMonthDay: patchedAnniversaries
		)
	}

	private static func decodePendingActions(from url: URL) -> [WidgetPendingAction] {
		guard let data = try? Data(contentsOf: url) else { return [] }
		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601
		return (try? decoder.decode([WidgetPendingAction].self, from: data)) ?? []
	}

	private static func decodeErrorRecords(from url: URL) -> [WidgetErrorRecord] {
		guard let data = try? Data(contentsOf: url) else { return [] }
		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601
		return (try? decoder.decode([WidgetErrorRecord].self, from: data)) ?? []
	}
}
