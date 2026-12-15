//
//  DatabaseQueue+AttachedDatabase.swift
//  RSDatabase
//
//  Shared helper for safely attaching and detaching an external SQLite database.
//

import Foundation
import os
import RSDatabaseObjC

extension DatabaseQueue {

	private static let attachedDatabaseLogger = Logger(subsystem: "RSDatabase", category: "AttachedDatabase")

	/// Attaches the SQLite database at `path` under `alias`, runs `body` on the
	/// queue's serialized `FMDatabase`, and guarantees `DETACH DATABASE` on exit.
	public func withAttachedDatabase<T: Sendable>(
		atPath path: String,
		alias: String,
		_ body: @Sendable (FMDatabase) throws -> T
	) throws -> T {
		let outcome: Result<T, Error> = runInDatabaseSyncResult { database in
			Self.runAttached(atPath: path, alias: alias, on: database, body)
		}
		return try outcome.get()
	}

	/// Asynchronous, non-blocking counterpart to `withAttachedDatabase(atPath:alias:_:)`.
	/// Schedules `ATTACH DATABASE`, `body`, and guaranteed `DETACH DATABASE` on the
	/// queue's serial `DispatchQueue` without blocking the caller or a Swift concurrency thread.
	public func withAttachedDatabaseAsync<T: Sendable>(
		atPath path: String,
		alias: String,
		_ body: @Sendable @escaping (FMDatabase) throws -> T
	) async throws -> T {
		try await withCheckedThrowingContinuation { continuation in
			runInDatabase { database in
				let outcome = Self.runAttached(atPath: path, alias: alias, on: database, body)
				continuation.resume(with: outcome)
			}
		}
	}

	private static func runAttached<T>(
		atPath path: String,
		alias: String,
		on database: FMDatabase,
		_ body: (FMDatabase) throws -> T
	) -> Result<T, Error> {
		guard database.executeUpdate("ATTACH DATABASE ? AS \(alias);", withArgumentsIn: [path]) else {
			return .failure(NSError(
				domain: "RSDatabase.AttachedDatabase",
				code: Int(database.lastErrorCode()),
				userInfo: [NSLocalizedDescriptionKey: database.lastErrorMessage() ?? "unknown error"]
			))
		}
		defer {
			database.clearCachedStatements()
			if !database.executeStatements("DETACH DATABASE \(alias);") {
				Self.attachedDatabaseLogger.error("DETACH DATABASE \(alias, privacy: .public) failed: \(database.lastErrorMessage() ?? "unknown error", privacy: .public)")
			}
		}
		return Result { try body(database) }
	}
}
