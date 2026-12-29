//
//  ArticleSQLiteExportTable.swift
//  ArticlesDatabase
//
//  Task 4 (SQLite export): the export half of the ATTACH DATABASE idiom
//  AmbrosiaSQLiteImportTable already uses for import -- here run in reverse,
//  with a bulk `CREATE TABLE ... AS SELECT` off the app's own articles/
//  statuses tables into a freshly attached, empty destination file, rather
//  than reading every row into Swift structs.
//
//  Deliberately the mirror image of AmbrosiaSQLiteImportTable's non-goals:
//  no bookKey/bookState involvement (this is a plain articles/statuses
//  dump, not a re-import-shaped payload), no content compression/
//  decompression step (contentHTML is copied as stored -- already
//  LZFSE-compressed by ContentHTMLCompression on the way in, and this
//  export isn't required to produce anything AmbrosiaSQLiteImportTable
//  could read back in).
//

import Foundation
import os
import RSDatabase
import RSDatabaseObjC

public enum ArticleSQLiteExportError: Error, CustomStringConvertible {
	case attachFailed
	case exportFailed(String)

	public var description: String {
		switch self {
		case .attachFailed:
			return "Article SQLite export: ATTACH DATABASE failed"
		case .exportFailed(let detail):
			return "Article SQLite export: export failed (\(detail))"
		}
	}
}

enum ArticleSQLiteExportTable {

	private static let logger = Logger(subsystem: "ArticlesDatabase", category: "ArticleSQLiteExportTable")

	/// The alias the destination file is ATTACHed under for the duration of the export.
	private static let attachedSchemaName = "article_export"

	/// Bulk-copies `articles` (optionally scoped to `feedIDs`) and the
	/// matching `statuses` rows into a freshly attached destination file at
	/// `destinationPath`. `feedIDs` nil or empty means every article in
	/// this account -- the "Export All" case; a non-empty set scopes to
	/// those feeds' articles only -- the per-feed "Export…" case.
	///
	/// `destinationPath` must not already exist: ATTACH DATABASE creates a
	/// new file there, and a `CREATE TABLE` against an existing `articles`
	/// table at that path would fail rather than overwrite it.
	static func exportArticles(feedIDs: Set<String>?, toPath destinationPath: String, queue: DatabaseQueue) throws {
		do {
			try queue.withAttachedDatabase(atPath: destinationPath, alias: attachedSchemaName) { database in
				guard database.beginTransaction() else {
					throw ArticleSQLiteExportError.exportFailed("begin transaction: \(database.lastErrorMessage() ?? "unknown error")")
				}
				do {
					try Self.copyItems(feedIDs: feedIDs, database: database)
					guard database.commit() else {
						throw ArticleSQLiteExportError.exportFailed("commit: \(database.lastErrorMessage() ?? "unknown error")")
					}
					database.clearCachedStatements()
				} catch {
					database.rollback()
					database.clearCachedStatements()
					throw error
				}
			}
		} catch let error as ArticleSQLiteExportError {
			Self.logger.error("ArticleSQLiteExportTable: export failed: \(String(describing: error), privacy: .public)")
			throw error
		} catch let nsError as NSError where nsError.domain == "RSDatabase.AttachedDatabase" {
			Self.logger.error("ArticleSQLiteExportTable: ATTACH failed: \(nsError.localizedDescription, privacy: .public)")
			throw ArticleSQLiteExportError.attachFailed
		} catch {
			Self.logger.error("ArticleSQLiteExportTable: export failed: \(String(describing: error), privacy: .public)")
			throw error
		}
	}

	private static func copyItems(feedIDs: Set<String>?, database: FMDatabase) throws {

		var whereClauses = [TagIgnoreEvaluator.visibleArticlePredicateSQL]
		var worksArgs = [Any]()
		if let feedIDs, let filter = SQLiteIDList.clause(column: "feedID", strings: feedIDs) {
			whereClauses.append("works.workID IN (SELECT workID FROM shelfMemberships WHERE \(filter.sql))")
			worksArgs = [filter.parameter]
		}
		let worksWhereClause = "WHERE " + whereClauses.joined(separator: " AND ")

		let createWorksSQL = """
		CREATE TABLE \(attachedSchemaName).works AS
		SELECT \(ArticlesTable.worksMetadataSelectColumnsSQL) FROM works
		LEFT JOIN workState ON workState.workID = works.workID
		\(worksWhereClause);
		"""
		guard database.executeUpdate(createWorksSQL, withArgumentsIn: worksArgs) else {
			throw ArticleSQLiteExportError.exportFailed("works export: \(database.lastErrorMessage() ?? "unknown error")")
		}

		guard database.executeUpdate("UPDATE \(attachedSchemaName).works SET searchRowID = NULL;", withArgumentsIn: []) else {
			throw ArticleSQLiteExportError.exportFailed("works searchRowID clear: \(database.lastErrorMessage() ?? "unknown error")")
		}

		let createWorkContentSQL = """
		CREATE TABLE \(attachedSchemaName).workContent AS
		SELECT wc.workID, wc.contentBytes, wc.pendingUpdateBytes, wc.contentHTML, wc.pendingUpdateContentHTML, wc.chapterHashesJSON
		FROM workContent AS wc
		INNER JOIN \(attachedSchemaName).works AS w ON w.workID = wc.workID;
		"""
		guard database.executeUpdate(createWorkContentSQL, withArgumentsIn: []) else {
			throw ArticleSQLiteExportError.exportFailed("workContent export: \(database.lastErrorMessage() ?? "unknown error")")
		}

		// Scoped by a join against the just-created export.works rather
		// than re-deriving the feedID filter, so this stays correct even if
		// the works WHERE clause above changes shape later.
		let createWorkStateSQL = """
		CREATE TABLE \(attachedSchemaName).workState AS
		SELECT ws.* FROM workState AS ws
		INNER JOIN \(attachedSchemaName).works AS w ON w.workID = ws.workID;
		"""
		guard database.executeUpdate(createWorkStateSQL, withArgumentsIn: []) else {
			throw ArticleSQLiteExportError.exportFailed("workState export: \(database.lastErrorMessage() ?? "unknown error")")
		}

		let createShelfMembershipsSQL: String
		var membershipArgs = [Any]()
		if let feedIDs, let feedFilter = SQLiteIDList.clause(column: "sm.feedID", strings: feedIDs) {
			createShelfMembershipsSQL = """
			CREATE TABLE \(attachedSchemaName).shelfMemberships AS
			SELECT sm.* FROM shelfMemberships AS sm
			INNER JOIN \(attachedSchemaName).works AS w ON w.workID = sm.workID
			WHERE \(feedFilter.sql);
			"""
			membershipArgs = [feedFilter.parameter]
		} else {
			createShelfMembershipsSQL = """
			CREATE TABLE \(attachedSchemaName).shelfMemberships AS
			SELECT sm.* FROM shelfMemberships AS sm
			INNER JOIN \(attachedSchemaName).works AS w ON w.workID = sm.workID;
			"""
		}
		guard database.executeUpdate(createShelfMembershipsSQL, withArgumentsIn: membershipArgs) else {
			throw ArticleSQLiteExportError.exportFailed("shelfMemberships export: \(database.lastErrorMessage() ?? "unknown error")")
		}

		// Same join-scoped shape as workState above: an annotation only
		// belongs in this export if its owning work does. "Export All"
		// (feedIDs nil) still goes through the join rather than a bare
		// `SELECT * FROM annotations`, so a feed-scoped export never leaks
		// annotations belonging to works outside that scope.
		let createAnnotationsSQL = """
		CREATE TABLE \(attachedSchemaName).annotations AS
		SELECT an.* FROM annotations AS an
		INNER JOIN \(attachedSchemaName).works AS w ON w.workID = an.articleID;
		"""
		guard database.executeUpdate(createAnnotationsSQL, withArgumentsIn: []) else {
			throw ArticleSQLiteExportError.exportFailed("annotations export: \(database.lastErrorMessage() ?? "unknown error")")
		}
	}
}
