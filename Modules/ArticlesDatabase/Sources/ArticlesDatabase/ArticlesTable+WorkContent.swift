//
//  ArticlesTable+WorkContent.swift
//  ArticlesDatabase
//
//  Schema v7 out-of-line BLOB storage helpers for `workContent`.
//  Invariant: a row exists in `workContent` if and only if
//  `contentHTML IS NOT NULL OR pendingUpdateContentHTML IS NOT NULL`.
//

import Foundation
import RSDatabase
import RSDatabaseObjC
import ErrorLog

nonisolated extension ArticlesTable {

	func upsertWorkContentHTML(
		_ compressedContentHTML: Any,
		forWorkID workID: String,
		preserveExisting: Bool,
		in database: FMDatabase
	) {
		let sql: String
		if preserveExisting {
			sql = """
			INSERT INTO \(DatabaseTableName.workContent) (workID, contentBytes, pendingUpdateBytes, contentHTML, pendingUpdateContentHTML)
			VALUES (?, length(?), 0, ?, NULL)
			ON CONFLICT(workID) DO UPDATE SET
				contentHTML = COALESCE(workContent.contentHTML, excluded.contentHTML),
				contentBytes = CASE WHEN workContent.contentHTML IS NOT NULL THEN workContent.contentBytes ELSE excluded.contentBytes END;
			"""
		} else {
			sql = """
			INSERT INTO \(DatabaseTableName.workContent) (workID, contentBytes, pendingUpdateBytes, contentHTML, pendingUpdateContentHTML)
			VALUES (?, length(?), 0, ?, NULL)
			ON CONFLICT(workID) DO UPDATE SET
				contentHTML = excluded.contentHTML,
				contentBytes = excluded.contentBytes,
				chapterHashesJSON = NULL;
			"""
		}
		if !database.executeUpdate(sql, withArgumentsIn: [workID, compressedContentHTML, compressedContentHTML]) {
			let errMsg = database.lastErrorMessage() ?? "unknown error"
			Self.logger.error("ArticlesTable: upsertWorkContentHTML failed for workID \(workID, privacy: .public) -- \(errMsg, privacy: .public)")
			ErrorLogNotification.post(sourceName: "Database", sourceID: .database, operation: "Saving work text", errorMessage: "workID \(workID): \(errMsg)")
		}
	}

	func upsertPendingUpdateContentHTML(
		_ compressedPendingHTML: Any,
		forWorkID workID: String,
		in database: FMDatabase
	) {
		let sql = """
		INSERT INTO \(DatabaseTableName.workContent) (workID, contentBytes, pendingUpdateBytes, contentHTML, pendingUpdateContentHTML)
		VALUES (?, 0, length(?), NULL, ?)
		ON CONFLICT(workID) DO UPDATE SET
			pendingUpdateContentHTML = excluded.pendingUpdateContentHTML,
			pendingUpdateBytes = excluded.pendingUpdateBytes;
		"""
		if !database.executeUpdate(sql, withArgumentsIn: [workID, compressedPendingHTML, compressedPendingHTML]) {
			let errMsg = database.lastErrorMessage() ?? "unknown error"
			Self.logger.error("ArticlesTable: upsertPendingUpdateContentHTML failed for workID \(workID, privacy: .public) -- \(errMsg, privacy: .public)")
			ErrorLogNotification.post(sourceName: "Database", sourceID: .database, operation: "Saving pending update text", errorMessage: "workID \(workID): \(errMsg)")
		}
	}

	func clearPendingUpdateContentHTML(forWorkID workID: String, in database: FMDatabase) {
		let updateSQL = "UPDATE \(DatabaseTableName.workContent) SET pendingUpdateContentHTML = NULL, pendingUpdateBytes = 0 WHERE workID = ?;"
		if !database.executeUpdate(updateSQL, withArgumentsIn: [workID]) {
			Self.logger.error("ArticlesTable: clearPendingUpdateContentHTML update failed for workID \(workID, privacy: .public) -- \(database.lastErrorMessage(), privacy: .public)")
		}
		let pruneSQL = "DELETE FROM \(DatabaseTableName.workContent) WHERE workID = ? AND contentHTML IS NULL AND pendingUpdateContentHTML IS NULL;"
		if !database.executeUpdate(pruneSQL, withArgumentsIn: [workID]) {
			Self.logger.error("ArticlesTable: clearPendingUpdateContentHTML prune failed for workID \(workID, privacy: .public) -- \(database.lastErrorMessage(), privacy: .public)")
		}
	}

	func deleteWorkContent(forWorkIDs workIDs: Set<String>, in database: FMDatabase) {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.workID, strings: workIDs) else {
			return
		}
		if !database.executeUpdate("DELETE FROM \(DatabaseTableName.workContent) WHERE \(filter.sql);", withArgumentsIn: [filter.parameter]) {
			let errMsg = database.lastErrorMessage() ?? "unknown error"
			Self.logger.error("ArticlesTable: deleteWorkContent failed -- \(errMsg, privacy: .public)")
			ErrorLogNotification.post(sourceName: "Database", sourceID: .database, operation: "Clearing work text", errorMessage: errMsg)
		}
	}
}
