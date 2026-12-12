//
//  SQLiteFileMaintenance.swift
//  RSDatabase
//

import Foundation
import RSDatabaseObjC
import SQLite3

/// Shared housekeeping helpers for SQLite database files and their WAL/SHM sidecars.
public enum SQLiteFileMaintenance {

	/// Returns true when a SQLite result code represents database corruption or
	/// a non-database header (`SQLITE_CORRUPT` or `SQLITE_NOTADB`), masking off
	/// extended error bits.
	public static func isCorruptionErrorCode(_ code: Int32) -> Bool {
		let primary = code & 0xFF
		return primary == SQLITE_CORRUPT || primary == SQLITE_NOTADB
	}

	/// Returns the base database URL along with its `-wal` and `-shm` sidecar URLs.
	public static func sidecarURLs(for baseFileURL: URL) -> [URL] {
		let basePath = baseFileURL.path
		return [
			baseFileURL,
			URL(fileURLWithPath: basePath + "-wal"),
			URL(fileURLWithPath: basePath + "-shm")
		]
	}

	/// Removes a derived or rebuildable SQLite database file and its `-wal` and `-shm` sidecars.
	public static func removeDatabaseAndSidecars(at baseFileURL: URL, fileManager: FileManager = .default) {
		for url in sidecarURLs(for: baseFileURL) {
			try? fileManager.removeItem(at: url)
		}
	}

	/// Combined on-disk size in bytes of a database file plus its `-wal` and `-shm`
	/// siblings. Missing files count as zero.
	public static func totalFileSize(baseFileURL: URL, fileManager: FileManager = .default) -> Int64 {
		var total: Int64 = 0
		for url in sidecarURLs(for: baseFileURL) {
			if let attrs = try? fileManager.attributesOfItem(atPath: url.path),
			   let size = attrs[.size] as? NSNumber {
				total += size.int64Value
			}
		}
		return total
	}

	/// Truncates any WAL journal, compacts the database via `VACUUM`, then
	/// truncates the WAL again. Best effort: individual statement failures are ignored.
	public static func checkpointAndVacuum(_ database: FMDatabase) {
		database.executeStatements("PRAGMA wal_checkpoint(TRUNCATE);")
		database.executeStatements("VACUUM;")
		database.executeStatements("PRAGMA wal_checkpoint(TRUNCATE);")
	}
}
