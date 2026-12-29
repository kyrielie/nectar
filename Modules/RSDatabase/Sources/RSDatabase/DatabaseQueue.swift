//
//  DatabaseQueue.swift
//  RSDatabase
//
//  Created by Brent Simmons on 11/13/19.
//  Copyright © 2019 Brent Simmons. All rights reserved.
//

import Foundation
import os
import SQLite3
import RSDatabaseObjC

public enum DatabaseQueueError: Error, LocalizedError, Sendable {
	case transactionBeginFailed(String)
	case transactionCommitFailed(String)

	public var errorDescription: String? {
		switch self {
		case .transactionBeginFailed(let message):
			return "Failed to begin SQLite transaction: \(message)"
		case .transactionCommitFailed(let message):
			return "Failed to commit SQLite transaction: \(message)"
		}
	}
}

/// Manage a serial queue and a SQLite database.
public final class DatabaseQueue: Sendable {
	// Strictly confined to `serialDispatchQueue` after `init`.
	nonisolated(unsafe) private let database: FMDatabase
	private let isCallingDatabase = OSAllocatedUnfairLock(initialState: false)
	private let databasePath: String
	private let serialDispatchQueue: DispatchQueue

	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.kyrielie.nectar", category: "DatabaseQueue")

	public init(databasePath: String) {
		Self.logger.debug("DatabaseQueue: creating with database path \(databasePath)")

		self.serialDispatchQueue = DispatchQueue(label: "DatabaseQueue (Serial) - \(databasePath)")

		self.databasePath = databasePath
		guard let database = FMDatabase(path: databasePath) else {
			preconditionFailure("RSDatabase: FMDatabase(path:) returned nil for path: \(databasePath)")
		}
		self.database = database

		self.serialDispatchQueue.sync {
			self.openDatabase(self.database)
		}
	}

	// MARK: - Make Database Calls

	/// Run a DatabaseBlock synchronously. This call will block the main thread
	/// potentially for a while, depending on how long it takes to execute
	/// the DatabaseBlock *and* depending on how many other calls have been
	/// scheduled on the queue. Use sparingly; prefer async versions.
	public func runInDatabaseSync(_ databaseBlock: DatabaseBlock) {
		serialDispatchQueue.sync {
			self._runInDatabase(databaseBlock, false)
		}
	}

	/// Run a DatabaseBlock synchronously and return a `Sendable` result.
	public func runInDatabaseSyncResult<T: Sendable>(_ databaseBlock: @Sendable (FMDatabase) -> T) -> T {
		serialDispatchQueue.sync {
			let alreadyCalling = self.isCallingDatabase.withLock { flag -> Bool in
				if flag { return true }
				flag = true
				return false
			}
			precondition(!alreadyCalling)
			defer { self.isCallingDatabase.withLock { $0 = false } }
			return autoreleasepool {
				databaseBlock(self.database)
			}
		}
	}

	/// Run a DatabaseBlock asynchronously.
	public func runInDatabase(_ databaseBlock: @escaping DatabaseBlock) {
		serialDispatchQueue.async {
			self._runInDatabase(databaseBlock, false)
		}
	}

	/// Run a DatabaseBlock wrapped in a transaction synchronously.
	/// Transactions help performance significantly when updating the database.
	/// Nevertheless, it's best to avoid this because it will block the main thread;
	/// prefer the async `runInTransaction` instead.
	public func runInTransactionSync(_ databaseBlock: @escaping DatabaseBlock) {
		serialDispatchQueue.sync {
			self._runInDatabase(databaseBlock, true)
		}
	}

	/// Run a DatabaseBlock wrapped in a transaction asynchronously.
	/// Transactions help performance significantly when updating the database.
	public func runInTransaction(_ databaseBlock: @escaping DatabaseBlock) {
		serialDispatchQueue.async {
			self._runInDatabase(databaseBlock, true)
		}
	}

	/// Run a throwing block wrapped in a SQLite transaction synchronously and return a `Sendable` result.
	/// Rolls back the transaction and logs the error if the block throws or commit fails.
	public func runInTransaction<T: Sendable>(_ databaseBlock: @Sendable (FMDatabase) throws -> T) throws -> T {
		try serialDispatchQueue.sync {
			try self._runInTransactionThrowing(databaseBlock)
		}
	}

	/// Run a throwing block asynchronously on the serial database queue and return a `Sendable` result.
	public func runInDatabase<T: Sendable>(_ databaseBlock: @escaping @Sendable (FMDatabase) throws -> T) async throws -> T {
		try await withCheckedThrowingContinuation { continuation in
			serialDispatchQueue.async {
				let outcome = Result {
					try self._runInDatabaseThrowing(databaseBlock)
				}
				continuation.resume(with: outcome)
			}
		}
	}

	/// Run a throwing block wrapped in a SQLite transaction asynchronously and return a `Sendable` result.
	/// Rolls back the transaction and logs the error if the block throws or commit fails.
	public func runInTransactionAsync<T: Sendable>(_ databaseBlock: @escaping @Sendable (FMDatabase) throws -> T) async throws -> T {
		try await withCheckedThrowingContinuation { continuation in
			serialDispatchQueue.async {
				let outcome = Result {
					try self._runInTransactionThrowing(databaseBlock)
				}
				continuation.resume(with: outcome)
			}
		}
	}

	/// Run all the lines that start with "create".
	/// Use this to create tables, indexes, etc.
	public func runCreateStatements(_ statements: String) {
		runInDatabaseSync { database in
			Self.logger.debug("DatabaseQueue: runCreateStatements")

			statements.enumerateLines { (line, stop) in
				if line.lowercased().hasPrefix("create") {
					if !database.executeStatements(line) {
						Self.logger.error("DatabaseQueue: DDL failed (\(database.lastErrorMessage() ?? "unknown error", privacy: .public)): \(line, privacy: .public)")
					}
				}
				stop = false
			}
		}
	}

	/// Compact the database. This should be done from time to time —
	/// weekly-ish? — to keep up the performance level of a database.
	/// Generally a thing to do at startup, if it’s been a while
	/// since the last vacuum() call.
	public func vacuum() async {
		await withCheckedContinuation { continuation in
			runInDatabase { database in
				database.vacuum()
				continuation.resume()
			}
		}
	}
}

private extension DatabaseQueue {

	private func _runInDatabase(_ databaseBlock: DatabaseBlock, _ useTransaction: Bool) {
		let alreadyCalling = isCallingDatabase.withLock { flag -> Bool in
			if flag { return true }
			flag = true
			return false
		}
		precondition(!alreadyCalling)
		defer {
			isCallingDatabase.withLock { $0 = false }
		}

		autoreleasepool {
			if useTransaction {
				guard database.beginTransaction() else {
					Self.logger.error("DatabaseQueue: beginTransaction failed: \(self.database.lastErrorMessage() ?? "unknown error", privacy: .public)")
					return
				}
			}
			databaseBlock(database)
			if useTransaction && !database.commit() {
				Self.logger.error("DatabaseQueue: commit failed: \(self.database.lastErrorMessage() ?? "unknown error", privacy: .public)")
				if !database.rollback() {
					Self.logger.error("DatabaseQueue: rollback after commit failure failed: \(self.database.lastErrorMessage() ?? "unknown error", privacy: .public)")
				}
			}
		}
	}

	private func _runInDatabaseThrowing<T>(_ databaseBlock: (FMDatabase) throws -> T) throws -> T {
		let alreadyCalling = isCallingDatabase.withLock { flag -> Bool in
			if flag { return true }
			flag = true
			return false
		}
		precondition(!alreadyCalling)
		defer {
			isCallingDatabase.withLock { $0 = false }
		}

		return try autoreleasepool {
			try databaseBlock(database)
		}
	}

	private func _runInTransactionThrowing<T>(_ databaseBlock: (FMDatabase) throws -> T) throws -> T {
		let alreadyCalling = isCallingDatabase.withLock { flag -> Bool in
			if flag { return true }
			flag = true
			return false
		}
		precondition(!alreadyCalling)
		defer {
			isCallingDatabase.withLock { $0 = false }
		}

		return try autoreleasepool {
			guard database.beginTransaction() else {
				let message = database.lastErrorMessage() ?? "unknown error"
				Self.logger.error("DatabaseQueue: beginTransaction failed: \(message, privacy: .public)")
				throw DatabaseQueueError.transactionBeginFailed(message)
			}
			do {
				let result = try databaseBlock(database)
				guard database.commit() else {
					let message = database.lastErrorMessage() ?? "unknown error"
					Self.logger.error("DatabaseQueue: commit failed: \(message, privacy: .public)")
					if !database.rollback() {
						Self.logger.error("DatabaseQueue: rollback after commit failure failed: \(self.database.lastErrorMessage() ?? "unknown error", privacy: .public)")
					}
					throw DatabaseQueueError.transactionCommitFailed(message)
				}
				return result
			} catch let commitError as DatabaseQueueError {
				throw commitError
			} catch {
				Self.logger.error("DatabaseQueue: rolling back transaction after error: \(error.localizedDescription, privacy: .public)")
				if !database.rollback() {
					Self.logger.error("DatabaseQueue: rollback failed: \(self.database.lastErrorMessage() ?? "unknown error", privacy: .public)")
				}
				throw error
			}
		}
	}

	func openDatabase(_ database: FMDatabase) {
		if !database.open() {
			Self.logger.error("DatabaseQueue: failed to open database at \(self.databasePath, privacy: .public): \(database.lastErrorMessage() ?? "unknown error", privacy: .public)")
		}
		// All databases are single-connection and serialized — WAL gains us nothing
		// and produces extra -wal/-shm files that bloat on disk.
		database.executeStatements("PRAGMA journal_mode = DELETE;")
		database.executeStatements("PRAGMA synchronous = 1;")
		database.executeStatements("PRAGMA busy_timeout = 5000;")
		database.executeStatements("PRAGMA foreign_keys = ON;")
		database.setShouldCacheStatements(true)
	}
}
