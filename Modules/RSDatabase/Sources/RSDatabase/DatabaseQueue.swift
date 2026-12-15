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
				database.beginTransaction()
			}
			databaseBlock(database)
			if useTransaction {
				database.commit()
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
