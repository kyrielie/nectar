//
//  DatabaseQueue+AttachedDatabase.swift
//  RSDatabase
//
//  Shared helper for safely attaching and detaching an external SQLite database.
//

import Foundation
import RSDatabaseObjC

extension DatabaseQueue {

	/// Attaches the SQLite database at `path` under `alias`, runs `body` on the
	/// queue's serialized `FMDatabase`, and guarantees `DETACH DATABASE` on exit.
	public func withAttachedDatabase<T: Sendable>(
		atPath path: String,
		alias: String,
		_ body: @Sendable (FMDatabase) throws -> T
	) throws -> T {
		nonisolated(unsafe) var outcome: Result<T, Error>!
		runInDatabaseSync { database in
			let escapedPath = path.replacingOccurrences(of: "'", with: "''")
			let attachSQL = "ATTACH DATABASE '\(escapedPath)' AS \(alias);"
			guard database.executeStatements(attachSQL) else {
				outcome = .failure(NSError(
					domain: "RSDatabase.AttachedDatabase",
					code: Int(database.lastErrorCode()),
					userInfo: [NSLocalizedDescriptionKey: database.lastErrorMessage()]
				))
				return
			}
			defer {
				database.executeStatements("DETACH DATABASE \(alias);")
			}
			outcome = Result { try body(database) }
		}
		return try outcome.get()
	}
}
