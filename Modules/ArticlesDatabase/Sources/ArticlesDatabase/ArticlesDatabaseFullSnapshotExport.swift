//
//  ArticlesDatabaseFullSnapshotExport.swift
//  ArticlesDatabase
//
//  Backup/restore plan, "Suggested build order" step 1 + Backup Size Optimization Phase 1:
//  ArticlesDatabase.exportFullSnapshot(toPath:), an atomic, consistent
//  full-database copy via `VACUUM INTO ?` -- deliberately not
//  ArticleSQLiteExportTable's ATTACH + CREATE TABLE AS SELECT idiom,
//  which is a partial (articles/statuses/annotations only, no bookState)
//  copy meant for the existing per-feed "Export..." feature.
//  After `VACUUM INTO` produces the isolated snapshot file, the `search`
//  FTS5 virtual table is dropped from the copy, `searchRowID` is reset
//  to NULL, and the copy is `VACUUM`ed so backup archives exclude
//  redundant FTS shadow tables; restore/reopen rebuilds `search`
//  automatically via `ArticlesDatabase.init` and `indexUnindexedArticles()`
//  when Full-Text Search is enabled (`FullTextSearchPreference.isEnabled`).
//
//  `VACUUM INTO` cannot run inside an explicit transaction (SQLite
//  rejects it), so this goes through `runInDatabaseSync`, not
//  `runInTransactionSync` -- the other ATTACH-based export/import paths
//  in this file (ArticleSQLiteExportTable, AmbrosiaSQLiteImportTable) use
//  runInTransactionSync because they run ordinary DML they can roll back;
//  VACUUM INTO has no equivalent partial-failure state to roll back from,
//  it either produces a complete, valid destination file or it doesn't
//  run at all.
//

import Foundation
import os
import RSDatabase
import RSDatabaseObjC
import ErrorLog

public enum ArticlesDatabaseFullSnapshotExportError: Error, CustomStringConvertible {
	case destinationAlreadyExists(String)
	case vacuumIntoFailed(String)

	public var description: String {
		switch self {
		case .destinationAlreadyExists(let path):
			return "ArticlesDatabase full snapshot export: destination already exists at \(path)"
		case .vacuumIntoFailed(let detail):
			return "ArticlesDatabase full snapshot export: VACUUM INTO failed (\(detail))"
		}
	}
}

enum ArticlesDatabaseFullSnapshotExportTable {

	private static let logger = Logger(subsystem: "ArticlesDatabase", category: "ArticlesDatabaseFullSnapshotExport")

	/// `destinationPath` must not already exist -- same contract as
	/// ArticleSQLiteExportTable.exportArticles, and for the same reason:
	/// `VACUUM INTO` refuses to write over an existing file, so a stale
	/// leftover from a prior failed export would otherwise surface as a
	/// confusing SQL error rather than this explicit, named case.
	static func exportFullSnapshot(toPath destinationPath: String, queue: DatabaseQueue) throws {
		if FileManager.default.fileExists(atPath: destinationPath) {
			throw ArticlesDatabaseFullSnapshotExportError.destinationAlreadyExists(destinationPath)
		}

		nonisolated(unsafe) var exportError: Error?

		queue.runInDatabaseSync { database in
			guard database.executeUpdate("VACUUM INTO ?;", withArgumentsIn: [destinationPath]) else {
				exportError = ArticlesDatabaseFullSnapshotExportError.vacuumIntoFailed(database.lastErrorMessage() ?? "unknown error")
				return
			}
		}

		if let exportError {
			Self.logger.error("ArticlesDatabaseFullSnapshotExportTable: export failed: \(String(describing: exportError), privacy: .public)")
			ErrorLogNotification.post(sourceName: "Backup", sourceID: .backupRestore, operation: "Exporting database snapshot", errorMessage: String(describing: exportError))
			throw exportError
		}

		try stripSearchIndexFromSnapshot(atPath: destinationPath)
	}

	private static func stripSearchIndexFromSnapshot(atPath path: String) throws {
		guard let snapshot = FMDatabase(path: path), snapshot.open() else {
			try? FileManager.default.removeItem(atPath: path)
			throw ArticlesDatabaseFullSnapshotExportError.vacuumIntoFailed("could not open exported snapshot to compact search index")
		}
		defer { snapshot.close() }

		let statements = """
		DROP TRIGGER IF EXISTS works_after_delete_trigger_delete_search_text;
		DROP TRIGGER IF EXISTS works_after_delete_trigger_delete_article_tags;
		DROP TRIGGER IF EXISTS works_after_delete_trigger_delete_hidden_articles;
		DROP TABLE IF EXISTS search;
		DROP TABLE IF EXISTS article_tags;
		DROP TABLE IF EXISTS tags;
		UPDATE works SET searchRowID = NULL;
		VACUUM;
		"""
		guard snapshot.executeStatements(statements) else {
			let detail = snapshot.lastErrorMessage() ?? "unknown error"
			try? FileManager.default.removeItem(atPath: path)
			throw ArticlesDatabaseFullSnapshotExportError.vacuumIntoFailed("failed stripping search index from snapshot (\(detail))")
		}
	}
}
