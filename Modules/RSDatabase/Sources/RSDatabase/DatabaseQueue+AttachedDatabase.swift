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
		nonisolated(unsafe) var outcome: Result<T, Error>!
		runInDatabaseSync { database in
			guard database.executeUpdate("ATTACH DATABASE ? AS \(alias);", withArgumentsIn: [path]) else {
				outcome = .failure(NSError(
					domain: "RSDatabase.AttachedDatabase",
					code: Int(database.lastErrorCode()),
					userInfo: [NSLocalizedDescriptionKey: database.lastErrorMessage()]
				))
				return
			}
			defer {
				database.clearCachedStatements()
				if !database.executeStatements("DETACH DATABASE \(alias);") {
					Self.attachedDatabaseLogger.error("DETACH DATABASE \(alias, privacy: .public) failed: \(database.lastErrorMessage() ?? "unknown error", privacy: .public)")
				}
			}
			outcome = Result { try body(database) }
		}
		return try outcome.get()
	}
}
