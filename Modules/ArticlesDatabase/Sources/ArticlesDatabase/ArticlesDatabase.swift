// swiftlint:disable file_length
//
//  ArticlesDatabase.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 7/20/15.
//  Copyright © 2015 Ranchero Software, LLC. All rights reserved.
//

import Foundation
import os
import RSCore
import RSDatabase
import RSDatabaseObjC
import RSParser
import Articles
import ErrorLog

// This file is the entirety of the public API for ArticlesDatabase.framework.
// Everything else is implementation.

public typealias UnreadCountDictionary = [String: Int] // feedID: unreadCount

public struct ArticleSearchMatch: Sendable, Hashable {
	public static let matchStartDelimiter = "\u{001E}"
	public static let matchEndDelimiter = "\u{001F}"

	public let article: Article
	public let snippet: String?

	public init(article: Article, snippet: String?) {
		self.article = article
		self.snippet = snippet
	}
}

public struct ArticleChanges: Sendable {
	public let new: Set<Article>?
	public let updated: Set<Article>?
	public let deleted: Set<Article>?

	public init() {
		self.new = Set<Article>()
		self.updated = Set<Article>()
		self.deleted = Set<Article>()
	}

	public init(new: Set<Article>?, updated: Set<Article>?, deleted: Set<Article>?) {
		self.new = new
		self.updated = updated
		self.deleted = deleted
	}
}

/// Aggregate counts for a single account's articles database.
public struct ArticleCounts: Sendable {
	public let totalCount: Int
	public let unreadCount: Int
	public let starredCount: Int
	public let statusesCount: Int
}

/// One article's stored (compressed) `contentHTML` size, for the Manage
/// Storage screen. `storedContentHTMLSize` is the LZFSE-compressed,
/// base64-encoded size actually held in the `articles.contentHTML` column --
/// an honest number since it's what's actually on disk, not a decompressed
/// estimate.
public struct ArticleStorageInfo: Sendable {
	public let articleID: String
	public let title: String?
	public let bookKey: String?
	public let storedContentHTMLSize: Int
	public let pendingUpdateBytes: Int

	public init(
		articleID: String,
		title: String?,
		bookKey: String?,
		storedContentHTMLSize: Int,
		pendingUpdateBytes: Int = 0
	) {
		self.articleID = articleID
		self.title = title
		self.bookKey = bookKey
		self.storedContentHTMLSize = storedContentHTMLSize
		self.pendingUpdateBytes = pendingUpdateBytes
	}
}

/// One article that needs the person's attention on the AO3 "Works Needing
/// Attention" screen: it has an unresolved pending content update, a
/// feed-derived word-count regression flag, or a confirmed-missing flag.
/// Unlike `ArticleStorageInfo`, it includes articles with no stored
/// `contentHTML`, since a work flagged missing may never have had any.
public struct ArticleAttentionInfo: Sendable {
	public let articleID: String
	public let title: String?
	public let bookKey: String?
	public let pendingUpdateDetectedAt: Date?
	public let wordCountRegressionFlaggedAt: Date?
	public let ao3ConfirmedMissingAt: Date?
	/// Whether `pendingUpdateContentHTML` is set. The HTML itself is not
	/// loaded: it can be large and the list does not need it.
	public let hasPendingUpdate: Bool
	public let isAmbrosiaItem: Bool

	public init(articleID: String, title: String?, bookKey: String?, pendingUpdateDetectedAt: Date?, wordCountRegressionFlaggedAt: Date?, ao3ConfirmedMissingAt: Date?, hasPendingUpdate: Bool, isAmbrosiaItem: Bool = false) {
		self.articleID = articleID
		self.title = title
		self.bookKey = bookKey
		self.pendingUpdateDetectedAt = pendingUpdateDetectedAt
		self.wordCountRegressionFlaggedAt = wordCountRegressionFlaggedAt
		self.ao3ConfirmedMissingAt = ao3ConfirmedMissingAt
		self.hasPendingUpdate = hasPendingUpdate
		self.isAmbrosiaItem = isAmbrosiaItem
	}
}

public struct LibraryCleanupDuplicateRow: Sendable, Equatable, Hashable {
	public let articleID: String
	public let dateArrived: Date?
	public let read: Bool
	public let starred: Bool
	public let loved: Bool
	public let readingProgress: Double
	public let annotationCount: Int

	public var hasAnyState: Bool {
		read || starred || loved || readingProgress > 0 || annotationCount > 0
	}

	public init(articleID: String, dateArrived: Date?, read: Bool, starred: Bool, loved: Bool, readingProgress: Double, annotationCount: Int) {
		self.articleID = articleID
		self.dateArrived = dateArrived
		self.read = read
		self.starred = starred
		self.loved = loved
		self.readingProgress = readingProgress
		self.annotationCount = annotationCount
	}
}

public struct LibraryCleanupDuplicateGroup: Sendable, Equatable, Hashable {
	public let feedID: String
	public let bookKey: String
	public let title: String?
	public let rows: [LibraryCleanupDuplicateRow]

	public init(feedID: String, bookKey: String, title: String?, rows: [LibraryCleanupDuplicateRow]) {
		self.feedID = feedID
		self.bookKey = bookKey
		self.title = title
		self.rows = rows
	}
}

public struct LibraryCleanupWorkItem: Sendable, Equatable, Hashable {
	public let articleID: String
	public let feedID: String
	public let bookKey: String?
	public let title: String?

	public init(articleID: String, feedID: String, bookKey: String?, title: String?) {
		self.articleID = articleID
		self.feedID = feedID
		self.bookKey = bookKey
		self.title = title
	}
}

public struct LibraryCleanupReport: Sendable, Equatable {
	public let sameFeedDuplicates: [LibraryCleanupDuplicateGroup]
	public let crossFeedDuplicateBookKeysCount: Int
	public let anthologyRows: [LibraryCleanupWorkItem]
	public let unfetchableRows: [LibraryCleanupWorkItem]
	public let orphanedWorkCount: Int
	public let orphanedStoredContentBytes: Int

	public init(
		sameFeedDuplicates: [LibraryCleanupDuplicateGroup],
		crossFeedDuplicateBookKeysCount: Int,
		anthologyRows: [LibraryCleanupWorkItem],
		unfetchableRows: [LibraryCleanupWorkItem],
		orphanedWorkCount: Int = 0,
		orphanedStoredContentBytes: Int = 0
	) {
		self.sameFeedDuplicates = sameFeedDuplicates
		self.crossFeedDuplicateBookKeysCount = crossFeedDuplicateBookKeysCount
		self.anthologyRows = anthologyRows
		self.unfetchableRows = unfetchableRows
		self.orphanedWorkCount = orphanedWorkCount
		self.orphanedStoredContentBytes = orphanedStoredContentBytes
	}
}

public struct StorageBreakdown: Sendable, Equatable {
	public let totalStoredTextBytes: Int
	public let pendingUpdateBytes: Int
	public let largeWorksOver1MBCount: Int
	public let largeWorksOver1MBBytes: Int
	public let readUnprotectedWorksWithTextCount: Int
	public let readUnprotectedWorksWithTextBytes: Int
	public let orphanedWorksCount: Int
	public let orphanedWorksWithTextCount: Int
	public let orphanedWorksWithTextBytes: Int

	public var storedWorkTextBytes: Int {
		max(0, totalStoredTextBytes - pendingUpdateBytes)
	}

	public static let empty = StorageBreakdown(
		totalStoredTextBytes: 0,
		pendingUpdateBytes: 0,
		largeWorksOver1MBCount: 0,
		largeWorksOver1MBBytes: 0,
		readUnprotectedWorksWithTextCount: 0,
		readUnprotectedWorksWithTextBytes: 0,
		orphanedWorksCount: 0,
		orphanedWorksWithTextCount: 0,
		orphanedWorksWithTextBytes: 0
	)

	public init(
		totalStoredTextBytes: Int,
		pendingUpdateBytes: Int = 0,
		largeWorksOver1MBCount: Int,
		largeWorksOver1MBBytes: Int,
		readUnprotectedWorksWithTextCount: Int,
		readUnprotectedWorksWithTextBytes: Int,
		orphanedWorksCount: Int,
		orphanedWorksWithTextCount: Int = 0,
		orphanedWorksWithTextBytes: Int
	) {
		self.totalStoredTextBytes = totalStoredTextBytes
		self.pendingUpdateBytes = pendingUpdateBytes
		self.largeWorksOver1MBCount = largeWorksOver1MBCount
		self.largeWorksOver1MBBytes = largeWorksOver1MBBytes
		self.readUnprotectedWorksWithTextCount = readUnprotectedWorksWithTextCount
		self.readUnprotectedWorksWithTextBytes = readUnprotectedWorksWithTextBytes
		self.orphanedWorksCount = orphanedWorksCount
		self.orphanedWorksWithTextCount = orphanedWorksWithTextCount
		self.orphanedWorksWithTextBytes = orphanedWorksWithTextBytes
	}
}

public struct StalledWorkInfo: Sendable, Equatable, Hashable {
	public let articleID: String
	public let feedID: String
	public let bookKey: String
	public let title: String?
	public let lastUpdatedAt: Date
	public let chapterCurrent: Int?
	public let chapterTotal: Int?
	public let url: String?
	public let externalURL: String?

	public init(articleID: String, feedID: String, bookKey: String, title: String?, lastUpdatedAt: Date, chapterCurrent: Int?, chapterTotal: Int?, url: String?, externalURL: String?) {
		self.articleID = articleID
		self.feedID = feedID
		self.bookKey = bookKey
		self.title = title
		self.lastUpdatedAt = lastUpdatedAt
		self.chapterCurrent = chapterCurrent
		self.chapterTotal = chapterTotal
		self.url = url
		self.externalURL = externalURL
	}
}

@MainActor public final class ArticlesDatabase {
	public enum RetentionStyle: Sendable {
		case feedBased // Local: article retention is defined by contents of feed
	}

	public nonisolated let databasePath: String

	/// Non-nil when this launch found an unsupported database schema version (!= 7)
	/// and left the database untouched to avoid mixing incompatible tables.
	public let unsupportedLegacySchemaVersion: UInt32?
	let articlesTable: ArticlesTable
	// Internal, not private: AmbrosiaSQLiteImportTable (Phase 2 SQLite transfer
	// import) needs direct queue access to ATTACH DATABASE the downloaded
	// transfer file and bulk-copy into articles/statuses on the same
	// connection. Every other reader/writer of this database still goes
	// through articlesTable/queue.runInDatabase* below -- this does not
	// widen the public API surface outside the module.
	let queue: DatabaseQueue
	private let operationQueue = MainThreadOperationQueue()
	private let retentionStyle: RetentionStyle
	private let accountID: String

	nonisolated private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.kyrielie.nectar", category: "ArticlesDatabase")

	/// Version 7 (current) splits `contentHTML` and `pendingUpdateContentHTML` into the
	/// dedicated `workContent` table alongside normalized `works`, `workState`, and
	/// `shelfMemberships`. Databases with `0 < user_version != 7` are rejected fail-fast
	/// before creating any v7 tables so incompatible data is left untouched.
	nonisolated private static let currentSchemaVersion: UInt32 = 7

	public init(databaseFilePath: String, accountID: String, retentionStyle: RetentionStyle, isFTSEnabled: Bool = true) {
		Self.logger.debug("Articles Database init \(accountID, privacy: .public)")

		self.databasePath = databaseFilePath
		let queue = DatabaseQueue(databasePath: databaseFilePath)
		self.queue = queue
		self.articlesTable = ArticlesTable(name: DatabaseTableName.articles, accountID: accountID, queue: queue, retentionStyle: retentionStyle, isFTSEnabled: isFTSEnabled)
		self.retentionStyle = retentionStyle
		self.accountID = accountID

		nonisolated(unsafe) var unsupportedSchemaVersion: UInt32?
		queue.runInDatabaseSync { database in
			let existingVersion = database.userVersion()
			if existingVersion > 0 && existingVersion != Self.currentSchemaVersion {
				unsupportedSchemaVersion = existingVersion
			}
		}
		if let unsupportedSchemaVersion {
			self.unsupportedLegacySchemaVersion = unsupportedSchemaVersion
			let relation = unsupportedSchemaVersion > Self.currentSchemaVersion ? "newer" : "legacy"
			let message = "Unsupported \(relation) schema version \(unsupportedSchemaVersion) (expected \(Self.currentSchemaVersion)) for account \(accountID)"
			Self.logger.fault("ArticlesDatabase: \(message, privacy: .public); leaving database untouched.")
			ErrorLogNotification.post(sourceName: "Database", sourceID: .database, operation: "Opening database", errorMessage: message)
			return
		}
		self.unsupportedLegacySchemaVersion = nil

		queue.runCreateStatements(ArticlesDatabase.tableCreationStatements)
		nonisolated(unsafe) var searchTablePresent = false
		queue.runInDatabaseSync { database in
			Self.logger.debug("ArticlesDatabase: checking schema version \(accountID, privacy: .public)")

			let existingVersion = database.userVersion()
			Self.ensureAllColumns(in: database)
			if existingVersion == 0 {
				database.setUserVersion(Self.currentSchemaVersion)
			} else {
				ArticleTagIndexer.backfillNormalizedNames(in: database)
			}
			searchTablePresent = ArticlesTable.searchTableExists(in: database)
			if isFTSEnabled && !searchTablePresent {
				database.executeStatements(ArticlesDatabase.searchTableCreationStatements)
				database.executeStatements("UPDATE works SET searchRowID = NULL;")
				searchTablePresent = true
			}
		}

		if isFTSEnabled {
			DispatchQueue.main.async {
				self.articlesTable.indexUnindexedArticles()
			}
		} else if searchTablePresent {
			// Reconcile asynchronously so dropping FTS never blocks launch.
			queue.runInTransaction { database in
				database.executeStatements(ArticlesDatabase.searchTableDropStatements)
			}
		}
	}

	// MARK: - Vacuum

	public func vacuum() async {
		await queue.vacuum()
	}

	// MARK: - Repairing

	/// Repair status rows that disagree with their in-memory statuses,
	/// which can happen when a database write was lost.
	public func repairStatuses() {
		queue.runInDatabase { database in
			self.articlesTable.repairStatuses(database)
		}
	}

	// MARK: - Fetching Articles

	/// Phase 2 (Nectar SQLite transfer): imports a decompressed, version-checked
	/// `.sqlite` transfer file downloaded from Ambrosia's `/feed/collection/<id>.sqlite`,
	/// `/feed/search.sqlite`, or `/feed/random-daily.sqlite` routes. `temporaryFilePath`
	/// must already be the decompressed (LZFSE-decoded) file on disk; this method does
	/// not touch compression. Per the Wire Contract's explicit non-goals, this does not
	/// reindex search or write BookStateTable rows -- confirmed accepted trade-off.
	/// Throws on any failure (I/O, version mismatch, or SQL error) with no partial writes:
	/// the whole import runs inside one transaction and is rolled back on error.
	///
	/// Returns the new/updated Article values from this import so the caller can post
	/// `.AccountDidDownloadArticles` -- previously this import path wrote straight into
	/// the article tables without ever producing Article/ArticleChanges values, so that
	/// notification never fired for `.sqlite`-routed imports.
	@discardableResult
	public func importAmbrosiaSQLiteTransfer(temporaryFilePath: String, feedID: String, wireFormatVersion: Int32) throws -> ArticleChanges {
		Self.logger.debug("ArticlesDatabase: importAmbrosiaSQLiteTransfer \(self.accountID, privacy: .public) feedID: \(feedID, privacy: .public)")
		let (newIDs, updatedIDs) = try AmbrosiaSQLiteImportTable.importTransfer(temporaryFilePath: temporaryFilePath, feedID: feedID, expectedWireFormatVersion: wireFormatVersion, queue: queue)

		// AmbrosiaSQLiteImportTable writes articles/statuses with raw SQL
		// (INSERT OR REPLACE ... SELECT plus per-row UPDATEs) directly against
		// the attached transfer file, bypassing ArticlesTable's normal save
		// path entirely -- so nothing has dropped a stale articlesCache entry
		// for any articleID this import just overwrote. Without this, a
		// second import of a previously-seen id (a re-import with a changed
		// title/word count/etc.) hands back -- and every later fetchArticles
		// call for that id keeps handing back -- the first import's cached
		// Article rather than the row this import just wrote. New ids can't
		// already be cached, so only updatedIDs needs invalidating; same
		// pattern ArticlesTable.saveUpdatedArticle uses after its own direct write.
		if !updatedIDs.isEmpty {
			articlesTable.removeArticleIDsFromCache(updatedIDs)
			articlesTable.statusesTable.removeFromCache(updatedIDs)
		}

		let newArticles = newIDs.isEmpty ? nil : articlesTable.fetchArticles(articleIDs: newIDs, includeContent: false)
		let updatedArticles = updatedIDs.isEmpty ? nil : articlesTable.fetchArticles(articleIDs: updatedIDs, includeContent: false)
		return ArticleChanges(new: newArticles, updated: updatedArticles, deleted: nil)
	}

	/// Asynchronous variant of `importAmbrosiaSQLiteTransfer` that executes the SQLite
	/// ATTACH/merge/compression pass and metadata-only `ArticleChanges` fetch off `@MainActor`.
	@discardableResult
	public func importAmbrosiaSQLiteTransferAsync(temporaryFilePath: String, feedID: String, wireFormatVersion: Int32) async throws -> ArticleChanges {
		Self.logger.debug("ArticlesDatabase: importAmbrosiaSQLiteTransferAsync \(self.accountID, privacy: .public) feedID: \(feedID, privacy: .public)")
		let queue = self.queue
		let table = self.articlesTable
		return try await Task.detached(priority: .userInitiated) {
			let (newIDs, updatedIDs) = try AmbrosiaSQLiteImportTable.importTransfer(
				temporaryFilePath: temporaryFilePath,
				feedID: feedID,
				expectedWireFormatVersion: wireFormatVersion,
				queue: queue
			)
			if !updatedIDs.isEmpty {
				table.removeArticleIDsFromCache(updatedIDs)
				table.statusesTable.removeFromCache(updatedIDs)
			}
			let newArticles = newIDs.isEmpty ? nil : table.fetchArticles(articleIDs: newIDs, includeContent: false)
			let updatedArticles = updatedIDs.isEmpty ? nil : table.fetchArticles(articleIDs: updatedIDs, includeContent: false)
			return ArticleChanges(new: newArticles, updated: updatedArticles, deleted: nil)
		}.value
	}

	/// Nectar Implementation Plan 3c: reads and validates a downloaded `.sqlite`
	/// transfer page's `transfer_manifest` table and wire-format version, without
	/// importing anything. Callers (`AmbrosiaSQLiteTransferFetcher`) use this to
	/// decide whether a page is trustworthy enough to import at all, before ever
	/// calling `importAmbrosiaSQLiteTransfer`. Throws on a wire-format-version
	/// mismatch, a missing/unreadable manifest, or a `page_row_count` that
	/// doesn't match the file's own `items` row count.
	public func readAmbrosiaSQLiteTransferManifest(temporaryFilePath: String, wireFormatVersion: Int32) throws -> AmbrosiaSQLiteTransferManifest {
		Self.logger.debug("ArticlesDatabase: readAmbrosiaSQLiteTransferManifest \(self.accountID, privacy: .public)")
		return try AmbrosiaSQLiteImportTable.readAndValidateManifest(atPath: temporaryFilePath, expectedWireFormatVersion: wireFormatVersion)
	}

	/// Task 4 (SQLite export): bulk-copies this account's articles/statuses
	/// into a fresh `.sqlite` file at `destinationPath`, optionally scoped
	/// to `feedIDs` (nil/empty exports every article in the account).
	/// `destinationPath` must not already exist.
	public func exportArticlesSQLite(feedIDs: Set<String>? = nil, toPath destinationPath: String) throws {
		Self.logger.debug("ArticlesDatabase: exportArticlesSQLite \(self.accountID, privacy: .public)")
		try ArticleSQLiteExportTable.exportArticles(feedIDs: feedIDs, toPath: destinationPath, queue: queue)
	}

	/// Async off-MainActor counterpart to `exportArticlesSQLite(feedIDs:toPath:)` so
	/// bulk SQLite export never blocks the UI thread.
	public func exportArticlesSQLiteAsync(feedIDs: Set<String>? = nil, toPath destinationPath: String) async throws {
		Self.logger.debug("ArticlesDatabase: exportArticlesSQLiteAsync \(self.accountID, privacy: .public)")
		let databaseQueue = queue
		try await Task.detached(priority: .userInitiated) {
			try ArticleSQLiteExportTable.exportArticles(feedIDs: feedIDs, toPath: destinationPath, queue: databaseQueue)
		}.value
	}

	/// Backup/restore: an atomic, consistent copy of the *entire* database
	/// file (`VACUUM INTO`) -- articles, statuses, bookState, annotations,
	/// and the FTS `search` table, all in one call. Unlike
	/// `exportArticlesSQLite` above, this is not feed-scoped and is not
	/// meant for the per-feed "Export..." feature; it exists specifically
	/// so BackupManager can restore a fully-populated, immediately-usable
	/// database via `BackupSQLiteImportTable`, rather than replaying a
	/// partial export and losing bookState/search. `destinationPath` must
	/// not already exist.
	public func exportFullSnapshot(toPath destinationPath: String) throws {
		Self.logger.debug("ArticlesDatabase: exportFullSnapshot \(self.accountID, privacy: .public)")
		try ArticlesDatabaseFullSnapshotExportTable.exportFullSnapshot(toPath: destinationPath, queue: queue)
	}

	/// Async off-MainActor counterpart to `exportFullSnapshot(toPath:)` so
	/// `VACUUM INTO` and post-export FTS compaction never block the UI thread.
	public func exportFullSnapshotAsync(toPath destinationPath: String) async throws {
		Self.logger.debug("ArticlesDatabase: exportFullSnapshotAsync \(self.accountID, privacy: .public)")
		let databaseQueue = queue
		try await Task.detached(priority: .userInitiated) {
			try ArticlesDatabaseFullSnapshotExportTable.exportFullSnapshot(toPath: destinationPath, queue: databaseQueue)
		}.value
	}

	/// Backup/restore: non-destructive merge of a backup's full-snapshot
	/// `DB.sqlite3` (produced by `exportFullSnapshot` above, on this device
	/// or another one) into the live database -- articles, statuses,
	/// bookState, and annotations, per-table merge rules documented on
	/// `BackupSQLiteImportTable`. Every statement this issues is additive-only
	/// (`INSERT OR IGNORE` or an `UPDATE` that only ever widens toward "more
	/// true" or "more recent"); nothing is ever deleted, and nothing missing
	/// from the backup is ever touched. Does not reindex `search` -- a
	/// restored article's search row is picked up the same way any other
	/// unindexed article's is, via the existing `indexUnindexedArticles()`
	/// path, not something this import path needs to special-case.
	public func importBackupSnapshot(backupDatabasePath: String) throws {
		Self.logger.debug("ArticlesDatabase: importBackupSnapshot \(self.accountID, privacy: .public)")
		try BackupSQLiteImportTable.importBackup(backupDatabasePath: backupDatabasePath, queue: queue)

		// BackupSQLiteImportTable writes articles/statuses/bookState/annotations
		// with raw SQL directly against the attached backup file, bypassing
		// ArticlesTable/StatusesTable's normal save paths entirely -- so, same
		// reasoning as importAmbrosiaSQLiteTransfer above, any cached Article
		// for an articleID this import just touched (a conflicting statuses row
		// merged in-place) needs to be dropped rather than left stale. articles
		// merges are INSERT OR IGNORE only (no existing row is ever modified),
		// so only statuses' conflict-merge path can change what an already-cached
		// Article should report -- invalidate broadly here rather than trying to
		// thread the exact conflicting-ID set back out of BackupSQLiteImportTable,
		// since a restore is a rare, whole-database operation where cache-clear
		// cost is a non-issue.
		articlesTable.emptyCaches()
		DispatchQueue.main.async {
			self.articlesTable.indexUnindexedArticles()
		}
	}

	/// Async off-MainActor counterpart to `importBackupSnapshot(backupDatabasePath:)`
	/// so the ATTACH merge transaction runs off the UI thread while cache
	/// invalidation and FTS reindexing still run on `@MainActor`.
	public func importBackupSnapshotAsync(backupDatabasePath: String) async throws {
		Self.logger.debug("ArticlesDatabase: importBackupSnapshotAsync \(self.accountID, privacy: .public)")
		let databaseQueue = queue
		try await Task.detached(priority: .userInitiated) {
			try BackupSQLiteImportTable.importBackup(backupDatabasePath: backupDatabasePath, queue: databaseQueue)
		}.value
		articlesTable.emptyCaches()
		DispatchQueue.main.async {
			self.articlesTable.indexUnindexedArticles()
		}
	}

	public func fetchArticles(feedID: String) -> Set<Article> {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return articlesTable.fetchArticles(feedID)
	}

	public func fetchArticles(feedIDs: Set<String>) -> Set<Article> {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return articlesTable.fetchArticles(feedIDs)
	}

	public func fetchArticles(articleIDs: Set<String>) -> Set<Article> {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return articlesTable.fetchArticles(articleIDs: articleIDs)
	}

	/// Account-wide, no feed filter -- see `ArticlesTable.fetchArticles(bookKeys:_:)`'s
	/// own doc comment for why this is safe without the pre-migration
	/// uniqueID fallback `articleIDsForBookKeys` needs.
	public func fetchArticles(bookKeys: Set<String>, includeContent: Bool = false) -> Set<Article> {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return articlesTable.fetchArticles(bookKeys: bookKeys, includeContent: includeContent)
	}

	public func fetchUnreadArticles(feedIDs: Set<String>, limit: Int? = nil) -> Set<Article> {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return articlesTable.fetchUnreadArticles(feedIDs, limit)
	}

	public func fetchReadArticles(feedIDs: Set<String>, limit: Int? = nil) -> Set<Article> {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return articlesTable.fetchReadArticles(feedIDs, limit)
	}

	public func fetchReadArticlesCount(feedIDs: Set<String>) -> Int {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return articlesTable.fetchReadArticlesCount(feedIDs)
	}

	public func fetchTodayArticles(feedIDs: Set<String>, limit: Int? = nil) -> Set<Article> {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return articlesTable.fetchArticlesSince(feedIDs, todayCutoffDate(), limit)
	}

	public func fetchStarredArticles(feedIDs: Set<String>, limit: Int? = nil) -> Set<Article> {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return articlesTable.fetchStarredArticles(feedIDs, limit)
	}

	public func fetchStarredArticlesCount(feedIDs: Set<String>) -> Int {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return articlesTable.fetchStarredArticlesCount(feedIDs)
	}

	public func fetchLovedArticles(feedIDs: Set<String>, limit: Int? = nil) -> Set<Article> {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return articlesTable.fetchLovedArticles(feedIDs, limit)
	}

	public func fetchLovedArticlesCount(feedIDs: Set<String>) -> Int {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return articlesTable.fetchLovedArticlesCount(feedIDs)
	}

	// MARK: - Fetching Last Opened Articles (Last Opened smart feed)
	//
	// No fetchLastOpenedArticlesCount -- unlike Read/Loved/Read Later, the
	// badge is suppressed rather than repurposed (see LastOpenedFeedDelegate),
	// since "10" is a constant cap, not information about the library.

	public func fetchLastOpenedArticles(feedIDs: Set<String>, limit: Int? = nil) -> Set<Article> {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return articlesTable.fetchLastOpenedArticles(feedIDs, limit)
	}

	/// Returns aggregate article counts (total, unread, starred, statuses) for the given feeds.
	public func fetchArticleCountsAsync(feedIDs: Set<String>) async -> ArticleCounts {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return await withCheckedContinuation { continuation in
			articlesTable.fetchArticleCountsAsync(feedIDs) { articleCounts in
				continuation.resume(returning: articleCounts)
			}
		}
	}

	/// Largest-N articles by stored (compressed) `contentHTML` size, sorted
	/// descending -- backs the Manage Storage screen's list.
	public func fetchArticleStorageInfo(limit: Int) async -> [ArticleStorageInfo] {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return await withCheckedContinuation { continuation in
			articlesTable.fetchArticleStorageInfoAsync(limit: limit) { info in
				continuation.resume(returning: info)
			}
		}
	}

	/// Newest-first articles with a pending update, a word-count regression
	/// flag or a confirmed-missing flag -- backs the AO3 Works Needing
	/// Attention screen.
	public func fetchAO3AttentionInfo(limit: Int) async -> [ArticleAttentionInfo] {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return await withCheckedContinuation { continuation in
			articlesTable.fetchAO3AttentionInfoAsync(limit: limit) { info in
				continuation.resume(returning: info)
			}
		}
	}

	/// Read-only library health report: same-feed duplicate `bookKey` groups,
	/// cross-feed `bookKey` count, anthology rows, and unfetchable rows.
	public func fetchLibraryCleanupReport(limit: Int = 200) async -> LibraryCleanupReport {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return await withCheckedContinuation { continuation in
			articlesTable.fetchLibraryCleanupReportAsync(limit: limit) { report in
				continuation.resume(returning: report)
			}
		}
	}

	/// Incomplete individual works whose `coalesce(dateModified, datePublished)` is
	/// older than `cutoffDate`, deduplicated by `bookKey` (one row per work).
	public func fetchStalledWorks(olderThan cutoffDate: Date, limit: Int = 200) async -> [StalledWorkInfo] {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return await withCheckedContinuation { continuation in
			articlesTable.fetchStalledWorksAsync(olderThan: cutoffDate, limit: limit) { works in
				continuation.resume(returning: works)
			}
		}
	}

	/// Total stored (compressed) `contentHTML` + `pendingUpdateContentHTML` size across all works.
	public func fetchTotalContentHTMLSize() async -> Int {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return await withCheckedContinuation { continuation in
			articlesTable.fetchTotalContentHTMLSizeAsync { size in
				continuation.resume(returning: size)
			}
		}
	}

	public func fetchOrphanedArticles(limit: Int? = nil) -> Set<Article> {
		articlesTable.fetchOrphanedArticles(limit)
	}

	public func fetchOrphanedArticlesAsync(limit: Int? = nil) async -> Set<Article> {
		await withCheckedContinuation { continuation in
			articlesTable.fetchOrphanedArticlesAsync(limit) { articles in
				continuation.resume(returning: articles)
			}
		}
	}

	public func fetchOrphanedArticlesCountAsync() async -> Int {
		await withCheckedContinuation { continuation in
			articlesTable.fetchOrphanedArticlesCountAsync { count in
				continuation.resume(returning: count)
			}
		}
	}

	public func fetchStorageBreakdownAsync() async -> StorageBreakdown {
		await withCheckedContinuation { continuation in
			articlesTable.fetchStorageBreakdownAsync { breakdown in
				continuation.resume(returning: breakdown)
			}
		}
	}

	public func clearContentForWorksAboveSizeAsync(_ minimumBytes: Int) async -> Int {
		await withCheckedContinuation { continuation in
			articlesTable.clearContentForWorksAboveSize(minimumBytes) { count in
				continuation.resume(returning: count)
			}
		}
	}

	public func clearContentForReadUnprotectedWorksAsync() async -> Int {
		await withCheckedContinuation { continuation in
			articlesTable.clearContentForReadUnprotectedWorks { count in
				continuation.resume(returning: count)
			}
		}
	}

	public func clearContentForOrphanedWorksAsync() async -> Int {
		await withCheckedContinuation { continuation in
			articlesTable.clearContentForOrphanedWorks { count in
				continuation.resume(returning: count)
			}
		}
	}

	// MARK: - Kudos-on-like (Task 6)

	/// Whether/how a kudos POST has already been attempted for this book --
	/// nil if never attempted. See Task 6's re-attempt policy: a guest
	/// attempt can be retried once an AO3 account is configured, a
	/// logged-in attempt never can.
	public func kudosAttempt(bookKey: String) async -> (attemptedAt: Date, authenticated: Bool)? {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return await withCheckedContinuation { continuation in
			articlesTable.kudosAttemptAsync(bookKey: bookKey) { result in
				continuation.resume(returning: result)
			}
		}
	}

	/// Records that a kudos POST was attempted for this book, and whether
	/// it was an authenticated (logged-in) or guest attempt.
	public func setKudosAttempted(bookKey: String, authenticated: Bool) async {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		await withCheckedContinuation { continuation in
			articlesTable.setKudosAttemptedAsync(bookKey: bookKey, authenticated: authenticated) {
				continuation.resume()
			}
		}
	}

	// MARK: - Annotations (highlights + notes)

	/// Saves a new annotation, or replaces an existing one with the same
	/// annotationID wholesale (annotationID is client-generated, so this
	/// covers both create and edit). bookKey is re-resolved from articleID
	/// at write time, not trusted from the passed-in Annotation -- see
	/// ArticlesTable.saveAnnotationAsync.
	public func saveAnnotation(_ annotation: Annotation) async {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		await withCheckedContinuation { continuation in
			articlesTable.saveAnnotationAsync(annotation) {
				continuation.resume()
			}
		}
	}

	public func deleteAnnotation(annotationID: String) async {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		await withCheckedContinuation { continuation in
			articlesTable.deleteAnnotationAsync(annotationID: annotationID) {
				continuation.resume()
			}
		}
	}

	public func updateAnnotationNote(annotationID: String, note: String?) async {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		await withCheckedContinuation { continuation in
			articlesTable.updateAnnotationNoteAsync(annotationID: annotationID, note: note) {
				continuation.resume()
			}
		}
	}

	public func updateAnnotationColor(annotationID: String, color: Annotation.Color) async {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		await withCheckedContinuation { continuation in
			articlesTable.updateAnnotationColorAsync(annotationID: annotationID, color: color) {
				continuation.resume()
			}
		}
	}

	/// Marks anchor resolution as having failed to relocate this
	/// annotation's quote against current content -- see docs/annotations.md.
	public func markAnnotationOrphaned(annotationID: String, at date: Date) async {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		await withCheckedContinuation { continuation in
			articlesTable.markAnnotationOrphanedAsync(annotationID: annotationID, at: date) {
				continuation.resume()
			}
		}
	}

	/// Writes back corrected offsets/selector text after a successful
	/// re-anchor pass, clearing any prior orphaned mark -- see
	/// docs/annotations.md.
	public func reanchorAnnotation(annotationID: String, startOffset: Int, endOffset: Int, quoteExact: String, quotePrefix: String, quoteSuffix: String, chapterTitle: String?) async {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		await withCheckedContinuation { continuation in
			articlesTable.reanchorAnnotationAsync(
				annotationID: annotationID,
				startOffset: startOffset,
				endOffset: endOffset,
				quoteExact: quoteExact,
				quotePrefix: quotePrefix,
				quoteSuffix: quoteSuffix,
				chapterTitle: chapterTitle
			) {
				continuation.resume()
			}
		}
	}

	/// Batches multiple annotation re-anchor updates and orphan marks into one SQLite transaction.
	public func reanchorAnnotations(_ updates: [AnnotationReanchorUpdate], orphanedIDs: [String] = [], orphanedAt: Date = Date()) async {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		await withCheckedContinuation { continuation in
			articlesTable.reanchorAnnotationsBatchAsync(updates, orphanedIDs: orphanedIDs, orphanedAt: orphanedAt) {
				continuation.resume()
			}
		}
	}

	/// Sets hasHighlight/originalText/replacementText directly -- see
	/// docs/annotations.md's "Storage shape". Does not touch offsets/quote/
	/// chapterTitle; a caller that also needs those changed (an edit that
	/// shifts other rows' offsets) calls reanchorAnnotation separately.
	public func setAnnotationEditFields(annotationID: String, hasHighlight: Bool, originalText: String?, replacementText: String?) async {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		await withCheckedContinuation { continuation in
			articlesTable.setAnnotationEditFieldsAsync(
				annotationID: annotationID,
				hasHighlight: hasHighlight,
				originalText: originalText,
				replacementText: replacementText
			) {
				continuation.resume()
			}
		}
	}

	public func fetchAnnotations(articleID: String) async -> [Annotation] {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return await withCheckedContinuation { continuation in
			articlesTable.fetchAnnotationsAsync(articleID: articleID) { annotations in
				continuation.resume(returning: annotations)
			}
		}
	}

	/// Cross-chapter listing: every annotation for every article sharing this
	/// bookKey, regardless of which feed/collection copy each was made on.
	public func fetchAnnotations(bookKey: String) async -> [Annotation] {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return await withCheckedContinuation { continuation in
			articlesTable.fetchAnnotationsAsync(bookKey: bookKey) { annotations in
				continuation.resume(returning: annotations)
			}
		}
	}

	/// Every annotation in this account's database, unscoped -- the
	/// Settings "all my highlights" browse surface.
	public func fetchAllAnnotations() async -> [Annotation] {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return await withCheckedContinuation { continuation in
			articlesTable.fetchAllAnnotationsAsync { annotations in
				continuation.resume(returning: annotations)
			}
		}
	}

	public func fetchArticlesMatching(searchString: String, feedIDs: Set<String>) -> Set<Article> {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return articlesTable.fetchArticlesMatching(searchString, feedIDs)
	}

	public func fetchArticlesMatchingWithArticleIDs(searchString: String, articleIDs: Set<String>) -> Set<Article> {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return articlesTable.fetchArticlesMatchingWithArticleIDs(searchString, articleIDs)
	}

	/// Returns a dictionary of feedID → latest article date for all feeds with articles.
	public func fetchLastUpdateDates() async -> [String: Date] {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return await withCheckedContinuation { continuation in
			articlesTable.fetchLastUpdateDatesAsync { lastUpdateDates in
				continuation.resume(returning: lastUpdateDates)
			}
		}
	}

	// MARK: - Fetching Articles Async

	public func fetchArticlesAsync(feedID: String) async -> Set<Article> {
		await withCheckedContinuation { continuation in
			_fetchArticlesAsync(feedID: feedID) { articles in
				continuation.resume(returning: articles)
			}
		}
	}

	public func fetchArticlesAsync(feedIDs: Set<String>) async -> Set<Article> {
		await withCheckedContinuation { continuation in
			_fetchArticlesAsync(feedIDs: feedIDs) { articles in
				continuation.resume(returning: articles)
			}
		}
	}

	public func fetchArticlesAsync(articleIDs: Set<String>, includeContent: Bool = true) async -> Set<Article> {
		await withCheckedContinuation { continuation in
			_fetchArticlesAsync(articleIDs: articleIDs, includeContent: includeContent) { articles in
				continuation.resume(returning: articles)
			}
		}
	}

	/// Async counterpart to `fetchArticles(bookKeys:)` above.
	public func fetchArticlesAsync(bookKeys: Set<String>, includeContent: Bool = false) async -> Set<Article> {
		await withCheckedContinuation { continuation in
			_fetchArticlesAsync(bookKeys: bookKeys, includeContent: includeContent) { articles in
				continuation.resume(returning: articles)
			}
		}
	}

	/// Fetches all local articles whose `series` JSON array includes an entry with `ao3ID == ao3SeriesID`.
	public func fetchArticlesAsync(ao3SeriesID: String, includeContent: Bool = false) async -> Set<Article> {
		await withCheckedContinuation { continuation in
			articlesTable.fetchArticlesAsync(ao3SeriesID: ao3SeriesID, includeContent: includeContent) { articles in
				continuation.resume(returning: articles)
			}
		}
	}

	public func fetchUnreadArticlesAsync(feedIDs: Set<String>, limit: Int? = nil) async -> Set<Article> {
		await withCheckedContinuation { continuation in
			_fetchUnreadArticlesAsync(feedIDs: feedIDs, limit: limit) { articles in
				continuation.resume(returning: articles)
			}
		}
	}

	public func fetchTodayArticlesAsync(feedIDs: Set<String>, limit: Int? = nil) async -> Set<Article> {
		await withCheckedContinuation { continuation in
			_fetchTodayArticlesAsync(feedIDs: feedIDs, limit: limit) { articles in
				continuation.resume(returning: articles)
			}
		}
	}

	public func fetchedStarredArticlesAsync(feedIDs: Set<String>, limit: Int? = nil) async -> Set<Article> {
		await withCheckedContinuation { continuation in
			_fetchedStarredArticlesAsync(feedIDs: feedIDs, limit: limit) { articles in
				continuation.resume(returning: articles)
			}
		}
	}

	public func fetchedLovedArticlesAsync(feedIDs: Set<String>, limit: Int? = nil) async -> Set<Article> {
		await withCheckedContinuation { continuation in
			_fetchedLovedArticlesAsync(feedIDs: feedIDs, limit: limit) { articles in
				continuation.resume(returning: articles)
			}
		}
	}

	public func fetchedLastOpenedArticlesAsync(feedIDs: Set<String>, limit: Int? = nil) async -> Set<Article> {
		await withCheckedContinuation { continuation in
			_fetchedLastOpenedArticlesAsync(feedIDs: feedIDs, limit: limit) { articles in
				continuation.resume(returning: articles)
			}
		}
	}

	public func fetchedReadArticlesAsync(feedIDs: Set<String>, limit: Int? = nil) async -> Set<Article> {
		await withCheckedContinuation { continuation in
			_fetchedReadArticlesAsync(feedIDs: feedIDs, limit: limit) { articles in
				continuation.resume(returning: articles)
			}
		}
	}

	public func fetchArticlesMatchingAsync(searchString: String, feedIDs: Set<String>) async -> Set<Article> {
		let token = SQLiteCancellationToken()
		return await withTaskCancellationHandler {
			await withCheckedContinuation { continuation in
				_fetchArticlesMatchingAsync(searchString: searchString, feedIDs: feedIDs, cancellationToken: token) { articles in
					continuation.resume(returning: articles)
				}
			}
		} onCancel: {
			token.cancel()
		}
	}

	public func fetchArticlesMatchingWithArticleIDsAsync(searchString: String, articleIDs: Set<String>) async -> Set<Article> {
		let token = SQLiteCancellationToken()
		return await withTaskCancellationHandler {
			await withCheckedContinuation { continuation in
				_fetchArticlesMatchingWithArticleIDsAsync(searchString: searchString, articleIDs: articleIDs, cancellationToken: token) { articles in
					continuation.resume(returning: articles)
				}
			}
		} onCancel: {
			token.cancel()
		}
	}

	public func fetchArticlesMatchingOrderedAsync(searchString: String, feedIDs: Set<String>) async -> [Article] {
		let token = SQLiteCancellationToken()
		return await withTaskCancellationHandler {
			await withCheckedContinuation { continuation in
				articlesTable.fetchArticlesMatchingOrderedAsync(searchString, feedIDs, cancellationToken: token) { articles in
					continuation.resume(returning: articles)
				}
			}
		} onCancel: {
			token.cancel()
		}
	}

	public func fetchArticlesMatchingWithArticleIDsOrderedAsync(searchString: String, articleIDs: Set<String>) async -> [Article] {
		let token = SQLiteCancellationToken()
		return await withTaskCancellationHandler {
			await withCheckedContinuation { continuation in
				articlesTable.fetchArticlesMatchingWithArticleIDsOrderedAsync(searchString, articleIDs, cancellationToken: token) { articles in
					continuation.resume(returning: articles)
				}
			}
		} onCancel: {
			token.cancel()
		}
	}

	public func fetchArticleSearchMatchesOrderedAsync(searchString: String, feedIDs: Set<String>) async -> [ArticleSearchMatch] {
		let token = SQLiteCancellationToken()
		return await withTaskCancellationHandler {
			await withCheckedContinuation { continuation in
				articlesTable.fetchArticleSearchMatchesOrderedAsync(searchString, feedIDs, cancellationToken: token) { matches in
					continuation.resume(returning: matches)
				}
			}
		} onCancel: {
			token.cancel()
		}
	}

	public func fetchArticleSearchMatchesWithArticleIDsOrderedAsync(searchString: String, articleIDs: Set<String>) async -> [ArticleSearchMatch] {
		let token = SQLiteCancellationToken()
		return await withTaskCancellationHandler {
			await withCheckedContinuation { continuation in
				articlesTable.fetchArticleSearchMatchesWithArticleIDsOrderedAsync(searchString, articleIDs, cancellationToken: token) { matches in
					continuation.resume(returning: matches)
				}
			}
		} onCancel: {
			token.cancel()
		}
	}

	public func fetchArticleSearchMatchesAsync(for state: LibrarySearchState, feedIDs: Set<String>) async -> [ArticleSearchMatch] {
		let token = SQLiteCancellationToken()
		return await withTaskCancellationHandler {
			await withCheckedContinuation { continuation in
				articlesTable.fetchArticleSearchMatchesAsync(for: state, feedIDs: feedIDs, cancellationToken: token) { matches in
					continuation.resume(returning: matches)
				}
			}
		} onCancel: {
			token.cancel()
		}
	}

	public func fetchTagSuggestionsAsync(
		category: ArticleTagCategory?,
		prefix: String,
		limit: Int = 25,
		feedIDs: Set<String>,
		scopedFandoms: Set<String> = [],
		includeHidden: Bool = false,
		sortOrder: TagSuggestionSortOrder = .mostCommon
	) async -> [TagSuggestion] {
		await withCheckedContinuation { continuation in
			articlesTable.fetchTagSuggestionsAsync(
				category: category,
				prefix: prefix,
				limit: limit,
				feedIDs: feedIDs,
				scopedFandoms: scopedFandoms,
				includeHidden: includeHidden,
				sortOrder: sortOrder
			) { suggestions in
				continuation.resume(returning: suggestions)
			}
		}
	}

	public func fetchAvailableLanguagesAsync(feedIDs: Set<String>, includeOrphanedWorks: Bool = false) async -> [String] {
		await withCheckedContinuation { continuation in
			articlesTable.fetchAvailableLanguagesAsync(feedIDs: feedIDs, includeOrphanedWorks: includeOrphanedWorks) { languages in
				continuation.resume(returning: languages)
			}
		}
	}

	// MARK: - Tag Ignore & Whitelist Rules

	public static var keepProtectedWorksVisible: Bool {
		get { TagIgnoreEvaluator.keepProtectedWorksVisible }
		set { TagIgnoreEvaluator.keepProtectedWorksVisible = newValue }
	}

	public func fetchTagIgnoreRulesAsync() async -> [TagIgnoreRule] {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let rules = TagIgnoreEvaluator.fetchIgnoreRules(in: database)
				DispatchQueue.main.async {
					continuation.resume(returning: rules)
				}
			}
		}
	}

	public func addTagIgnoreRuleAsync(kind: ArticleTagCategory, value: String, label: String? = nil) async -> TagIgnoreRule? {
		await withCheckedContinuation { continuation in
			queue.runInTransaction { database in
				let rule = TagIgnoreEvaluator.addIgnoreRule(kind: kind, value: value, label: label, in: database)
				DispatchQueue.main.async {
					continuation.resume(returning: rule)
				}
			}
		}
	}

	public func removeTagIgnoreRuleAsync(ruleID: String) async {
		await withCheckedContinuation { continuation in
			queue.runInTransaction { database in
				TagIgnoreEvaluator.removeIgnoreRule(ruleID: ruleID, in: database)
				DispatchQueue.main.async {
					continuation.resume()
				}
			}
		}
	}

	public func removeTagIgnoreRuleAsync(kind: ArticleTagCategory, value: String) async {
		await withCheckedContinuation { continuation in
			queue.runInTransaction { database in
				TagIgnoreEvaluator.removeIgnoreRule(kind: kind, value: value, in: database)
				DispatchQueue.main.async {
					continuation.resume()
				}
			}
		}
	}

	public func clearAllTagIgnoreRulesAsync() async {
		await withCheckedContinuation { continuation in
			queue.runInTransaction { database in
				TagIgnoreEvaluator.clearAllIgnoreRules(in: database)
				DispatchQueue.main.async {
					continuation.resume()
				}
			}
		}
	}

	public func hiddenArticleCountAsync() async -> Int {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let count = TagIgnoreEvaluator.hiddenArticleCount(in: database)
				DispatchQueue.main.async {
					continuation.resume(returning: count)
				}
			}
		}
	}

	public func tagIgnoreImpactAsync(kind: ArticleTagCategory, value: String) async -> TagIgnoreImpact {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let impact = TagIgnoreEvaluator.impactOfRule(kind: kind, value: value, in: database)
				DispatchQueue.main.async {
					continuation.resume(returning: impact)
				}
			}
		}
	}

	public func hiddenArticleIDsAsync(among articleIDs: Set<String>) async -> Set<String> {
		guard !articleIDs.isEmpty else {
			return Set()
		}
		return await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let hidden = TagIgnoreEvaluator.hiddenArticleIDs(among: articleIDs, in: database)
				DispatchQueue.main.async {
					continuation.resume(returning: hidden)
				}
			}
		}
	}

	public func fetchHiddenArticlesAsync() async -> Set<Article> {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let whereClause = "works.workID IN (SELECT articleID FROM hiddenArticles) AND \(TagIgnoreEvaluator.effectiveUnprotectedPredicateSQL)"
				let articles = self.articlesTable.fetchArticlesWithWhereClause(database, whereClause: whereClause, parameters: [], includeHidden: true)
				DispatchQueue.main.async {
					continuation.resume(returning: articles)
				}
			}
		}
	}

	public func fetchTagAllowlistRulesAsync() async -> [TagIgnoreRule] {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let rules = TagIgnoreEvaluator.fetchAllowlistRules(in: database)
				DispatchQueue.main.async {
					continuation.resume(returning: rules)
				}
			}
		}
	}

	public func addTagAllowlistRuleAsync(kind: ArticleTagCategory, value: String, label: String? = nil) async -> TagIgnoreRule? {
		await withCheckedContinuation { continuation in
			queue.runInTransaction { database in
				let rule = TagIgnoreEvaluator.addAllowlistRule(kind: kind, value: value, label: label, in: database)
				DispatchQueue.main.async {
					continuation.resume(returning: rule)
				}
			}
		}
	}

	public func removeTagAllowlistRuleAsync(ruleID: String) async {
		await withCheckedContinuation { continuation in
			queue.runInTransaction { database in
				TagIgnoreEvaluator.removeAllowlistRule(ruleID: ruleID, in: database)
				DispatchQueue.main.async {
					continuation.resume()
				}
			}
		}
	}

	public func removeTagAllowlistRuleAsync(kind: ArticleTagCategory, value: String) async {
		await withCheckedContinuation { continuation in
			queue.runInTransaction { database in
				TagIgnoreEvaluator.removeAllowlistRule(kind: kind, value: value, in: database)
				DispatchQueue.main.async {
					continuation.resume()
				}
			}
		}
	}

	public func clearAllTagAllowlistRulesAsync() async {
		await withCheckedContinuation { continuation in
			queue.runInTransaction { database in
				TagIgnoreEvaluator.clearAllAllowlistRules(in: database)
				DispatchQueue.main.async {
					continuation.resume()
				}
			}
		}
	}

	// MARK: - Unread Counts

	/// Fetch all non-zero unread counts.
	public func fetchAllUnreadCountsAsync() async -> UnreadCountDictionary? {
		await withCheckedContinuation { continuation in
			_fetchAllUnreadCounts { unreadCountDictionary in
				continuation.resume(returning: unreadCountDictionary)
			}
		}
	}

	/// Fetch unread count for a single feed.
	public func fetchUnreadCountAsync(feedID: String) async -> Int {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		return await withCheckedContinuation { continuation in
			_fetchUnreadCounts(feedIDs: Set([feedID])) { unreadCountDictionary in
				if let unreadCount = unreadCountDictionary[feedID] {
					continuation.resume(returning: unreadCount)
				} else {
					continuation.resume(returning: 0)
				}
			}
		}
	}

	/// Fetch non-zero unread counts for given feedIDs.
	public func fetchUnreadCountsAsync(feedIDs: Set<String>) async -> UnreadCountDictionary {
		await withCheckedContinuation { continuation in
			_fetchUnreadCounts(feedIDs: feedIDs) { unreadCountDictionary in
				continuation.resume(returning: unreadCountDictionary)
			}
		}
	}

	public func fetchUnreadCountForTodayAsync(feedIDs: Set<String>) async -> Int {
		await withCheckedContinuation { continuation in
			_fetchUnreadCount(feedIDs: feedIDs, since: todayCutoffDate()) { unreadCount in
				continuation.resume(returning: unreadCount)
			}
		}
	}

	public func fetchUnreadCountForStarredArticlesAsync(feedIDs: Set<String>) async -> Int {
		await withCheckedContinuation { continuation in
			_fetchStarredAndUnreadCount(feedIDs: feedIDs) { unreadCount in
				continuation.resume(returning: unreadCount)
			}
		}
	}

	public func fetchUnreadCountForLovedArticlesAsync(feedIDs: Set<String>) async -> Int {
		await withCheckedContinuation { continuation in
			_fetchLovedAndUnreadCount(feedIDs: feedIDs) { unreadCount in
				continuation.resume(returning: unreadCount)
			}
		}
	}

	public func fetchTodayArticlesCountAsync(feedIDs: Set<String>) async -> Int {
		await withCheckedContinuation { continuation in
			articlesTable.fetchArticlesCountSince(feedIDs, todayCutoffDate()) { count in
				continuation.resume(returning: count)
			}
		}
	}

	public func fetchStarredArticlesCountAsync(feedIDs: Set<String>) async -> Int {
		await withCheckedContinuation { continuation in
			articlesTable.fetchStarredArticlesCountAsync(feedIDs) { count in
				continuation.resume(returning: count)
			}
		}
	}

	public func fetchLovedArticlesCountAsync(feedIDs: Set<String>) async -> Int {
		await withCheckedContinuation { continuation in
			articlesTable.fetchLovedArticlesCountAsync(feedIDs) { count in
				continuation.resume(returning: count)
			}
		}
	}

	public func fetchReadArticlesCountAsync(feedIDs: Set<String>) async -> Int {
		await withCheckedContinuation { continuation in
			articlesTable.fetchReadArticlesCountAsync(feedIDs) { count in
				continuation.resume(returning: count)
			}
		}
	}

	// MARK: - Saving, Updating, and Deleting Articles

	/// Update articles and save new ones — for feed-based systems (local and iCloud).
	public func updateAsync(parsedItems: Set<ParsedItem>, feedID: String, deleteOlder: Bool) async -> ArticleChanges {
		await withCheckedContinuation { continuation in
			_update(parsedItems: parsedItems, feedID: feedID, deleteOlder: deleteOlder) { articleChanges in
				continuation.resume(returning: articleChanges)
			}
		}
	}

	/// Delete articles
	public func deleteAsync(articleIDs: Set<String>) async {
		await withCheckedContinuation { continuation in
			_delete(articleIDs: articleIDs) {
				continuation.resume()
			}
		}
	}

	/// Clear an article's content while leaving its row (and every other
	/// column) intact -- see ArticlesTable.clearContentHTML's doc comment.
	public func clearContentHTMLAsync(articleIDs: Set<String>) async {
		await withCheckedContinuation { continuation in
			_clearContentHTML(articleIDs: articleIDs) {
				continuation.resume()
			}
		}
	}

	// MARK: - ArticleIDs

	/// Fetch the articleIDs of unread articles.
	public func fetchUnreadArticleIDsAsync() async -> Set<String> {
		await withCheckedContinuation { continuation in
			_fetchUnreadArticleIDsAsync { articleIDs in
				continuation.resume(returning: articleIDs)
			}
		}
	}

	public func fetchStarredArticleIDsAsync() async -> Set<String> {
		await withCheckedContinuation { continuation in
			_fetchStarredArticleIDsAsync { articleIDs in
				continuation.resume(returning: articleIDs)
			}
		}
	}

	public func fetchLovedArticleIDsAsync() async -> Set<String> {
		await withCheckedContinuation { continuation in
			_fetchLovedArticleIDsAsync { articleIDs in
				continuation.resume(returning: articleIDs)
			}
		}
	}

	/// Fetch articleIDs for articles that we should have, but don’t. These articles are either starred or newer than the article cutoff date.
	public func fetchArticleIDsForStatusesWithoutArticlesNewerThanCutoffDateAsync() async -> Set<String> {
		await withCheckedContinuation { continuation in
			_fetchArticleIDsForStatusesWithoutArticlesNewerThanCutoffDate { articleIDs in
				continuation.resume(returning: articleIDs)
			}
		}
	}

	// MARK: - Statuses

	/// Mark statuses for articleIDs. Returns the articleIDs whose status actually changed.
	public func markAsync(articleIDs: Set<String>, statusKey: ArticleStatus.Key, flag: Bool) async -> Set<String> {
		await withCheckedContinuation { continuation in
			_mark(articleIDs: articleIDs, statusKey: statusKey, flag: flag) { changedArticleIDs in
				continuation.resume(returning: changedArticleIDs)
			}
		}
	}

	public func markAndFetchNewAsync(articleIDs: Set<String>, statusKey: ArticleStatus.Key, flag: Bool) async -> Set<String> {
		await withCheckedContinuation { continuation in
			_markAndFetchNew(articleIDs: articleIDs, statusKey: statusKey, flag: flag) { articleIDs in
				continuation.resume(returning: articleIDs)
			}
		}
	}

	/// Create statuses for specified articleIDs. For existing statuses, don’t do anything.
	/// For newly-created statuses, mark them as read and not-starred.
	public func createStatusesIfNeededAsync(articleIDs: Set<String>) async {
		await withCheckedContinuation { continuation in
			_createStatusesIfNeeded(articleIDs: articleIDs) {
				continuation.resume()
			}
		}
	}

	/// Per-article scroll position (raw window.scrollY pixel value, same convention as
	/// windowScrollY). Replaces the old single-global AppDefaults.shared.articleWindowScrollY
	/// for cross-article persistence (Phase 2, reading behavior).
	public func saveScrollPositionAsync(_ scrollPosition: Double, articleID: String) async {
		await withCheckedContinuation { continuation in
			_saveScrollPosition(scrollPosition, articleID: articleID) {
				continuation.resume()
			}
		}
	}

	public func fetchScrollPositionAsync(articleID: String) async -> Double {
		await withCheckedContinuation { continuation in
			_fetchScrollPosition(articleID: articleID) { scrollPosition in
				continuation.resume(returning: scrollPosition)
			}
		}
	}

	/// Records that this book was just opened into the reader. bookKey-keyed and
	/// shared across every duplicate copy, same as read/starred/loved/
	/// scrollPosition -- opening any copy bumps the whole book. Does not send
	/// .StatusesDidChange (see StatusesTable.setLastOpenedAt); SceneCoordinator
	/// is responsible for deciding *whether* to call this at all (see
	/// currentArticle's didSet) so that opening a book from the Last Opened feed
	/// itself doesn't reorder that feed.
	public func recordBookOpenedAsync(articleID: String) async {
		await withCheckedContinuation { continuation in
			_recordBookOpened(articleID: articleID) {
				continuation.resume()
			}
		}
	}

	/// Fraction (0...1) of the article read (Phase A1). No fetch counterpart is needed:
	/// readingProgress is loaded in bulk as part of ArticleStatus (see StatusesTable),
	/// the same path `read`/`starred` already use, rather than a per-article async fetch.
	public func saveReadingProgressAsync(_ readingProgress: Double, articleID: String) async -> Set<String> {
		await withCheckedContinuation { continuation in
			_saveReadingProgress(readingProgress, articleID: articleID) { changedArticleIDs in
				continuation.resume(returning: changedArticleIDs)
			}
		}
	}

	public func saveScrollStateAsync(scrollPosition: Double, readingProgress: Double?, articleID: String) async -> Set<String> {
		await withCheckedContinuation { continuation in
			articlesTable.saveScrollState(scrollPosition: scrollPosition, readingProgress: readingProgress, articleID: articleID) { changedArticleIDs in
				continuation.resume(returning: changedArticleIDs)
			}
		}
	}

	// MARK: - Pending content update (Task 8)

	public func setPendingContentUpdateAsync(_ contentHTML: String, detectedAt: Date, articleID: String) async {
		await withCheckedContinuation { continuation in
			_setPendingContentUpdate(contentHTML, detectedAt: detectedAt, articleID: articleID) {
				continuation.resume()
			}
		}
	}

	public func resolvePendingContentUpdateAsync(articleID: String, accept: Bool) async {
		await withCheckedContinuation { continuation in
			_resolvePendingContentUpdate(articleID: articleID, accept: accept) {
				continuation.resume()
			}
		}
	}

	// MARK: - AO3 confirmed-missing

	public func setAO3ConfirmedMissingAsync(articleID: String) async {
		await withCheckedContinuation { continuation in
			_setAO3ConfirmedMissing(detectedAt: Date(), articleID: articleID) {
				continuation.resume()
			}
		}
	}

	public func clearAO3ConfirmedMissingAsync(articleID: String) async {
		await withCheckedContinuation { continuation in
			_clearAO3ConfirmedMissing(articleID: articleID) {
				continuation.resume()
			}
		}
	}

	public func clearWordCountRegressionFlagAsync(articleID: String) async {
		await withCheckedContinuation { continuation in
			_clearWordCountRegressionFlag(articleID: articleID) {
				continuation.resume()
			}
		}
	}

	// MARK: - Caches

	/// Call to free up some memory. Should be done when the app is backgrounded, for instance.
	/// This does not empty *all* caches — just the ones that are empty-able.
	/// `clearStatusesCache` defaults to true (genuine memory pressure); pass false for the
	/// ordinary-backgrounding case, where clearing the (small, cheap) ArticleStatus cache buys
	/// little memory and breaks the live in-place mutation `StatusesTable.saveReadingProgress`
	/// and friends depend on -- see `ArticlesTable.emptyCaches(clearStatusesCache:)`'s own doc
	/// comment for the full story.
	public func emptyCaches(clearStatusesCache: Bool = true) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.emptyCaches(clearStatusesCache: clearStatusesCache)
	}

	// MARK: - Cleanup

	/// Calls the various clean-up functions. To be used only at startup.
	///
	/// This prevents the database from growing forever. If we didn’t do this:
	/// 1) The database would grow to an inordinate size, and
	/// 2) the app would become very slow.
	public func cleanupDatabaseAtStartup(subscribedToFeedIDs: Set<String>) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.deleteArticlesNotInSubscribedToFeedIDs(subscribedToFeedIDs)
		articlesTable.deleteOldStatuses()
	}
}

extension ArticlesDatabase {

	nonisolated static let searchTableCreationStatement = "CREATE VIRTUAL TABLE IF NOT EXISTS search USING fts5(title, body, tokenize='unicode61 remove_diacritics 2');"

	nonisolated static let searchTableCreationStatements = """
	\(searchTableCreationStatement)
	CREATE TRIGGER IF NOT EXISTS works_after_delete_trigger_delete_search_text AFTER DELETE ON works BEGIN DELETE FROM search WHERE rowid = OLD.searchRowID; END;
	"""

	nonisolated static let searchTableDropStatements = """
	DROP TRIGGER IF EXISTS works_after_delete_trigger_delete_search_text;
	DROP TABLE IF EXISTS search;
	"""

}

// MARK: - Private

private extension ArticlesDatabase {

	nonisolated static func ensureAllColumns(in database: FMDatabase) {
		ensureColumns([
			("title", "TEXT"), ("contentText", "TEXT"), ("markdown", "TEXT"),
			("url", "TEXT"), ("externalURL", "TEXT"), ("summary", "TEXT"), ("imageURL", "TEXT"),
			("bannerImageURL", "TEXT"), ("datePublished", "DATE"), ("dateModified", "DATE"),
			("searchRowID", "INTEGER"), ("authors", "TEXT"), ("wordCount", "INTEGER"),
			("chapterCurrent", "INTEGER"), ("chapterTotal", "INTEGER"), ("isComplete", "BOOL"),
			("fandoms", "TEXT"), ("relationships", "TEXT"), ("characters", "TEXT"),
			("ratings", "TEXT"), ("warnings", "TEXT"), ("categories", "TEXT"),
			("additionalTags", "TEXT"), ("series", "TEXT"), ("commentCount", "INTEGER"),
			("kudosCount", "INTEGER"), ("bookmarkCount", "INTEGER"), ("hitCount", "INTEGER"),
			("isRestricted", "BOOL"), ("language", "TEXT"), ("collections", "TEXT"),
			("dateBookmarked", "DATE"), ("lastPrefaceFetchDate", "DATE"), ("isAmbrosiaItem", "BOOL"),
			("bookKey", "TEXT"), ("firstAddedAt", "DATE NOT NULL DEFAULT 0"),
			("pendingUpdateDetectedAt", "DATE"),
			("wordCountRegressionFlaggedAt", "DATE"), ("ao3ConfirmedMissingAt", "DATE")
		], in: "works", database: database)

		ensureColumns([
			("contentBytes", "INTEGER NOT NULL DEFAULT 0"), ("pendingUpdateBytes", "INTEGER NOT NULL DEFAULT 0"),
			("contentHTML", "BLOB"), ("pendingUpdateContentHTML", "BLOB")
		], in: "workContent", database: database)

		ensureColumns([
			("read", "BOOL NOT NULL DEFAULT 0"), ("starred", "BOOL NOT NULL DEFAULT 0"),
			("loved", "BOOL NOT NULL DEFAULT 0"), ("scrollPosition", "REAL NOT NULL DEFAULT 0"),
			("readingProgress", "REAL"), ("lastOpenedAt", "DATE"),
			("updatedAt", "DATE NOT NULL DEFAULT 0"), ("kudosAttemptedAt", "DATE"),
			("kudosAttemptedAuthenticated", "BOOL NOT NULL DEFAULT 0"),
			("readAt", "DATE"), ("starredAt", "DATE"), ("lovedAt", "DATE")
		], in: "workState", database: database)

		database.executeStatements("""
			UPDATE workState SET readAt = updatedAt WHERE read = 1 AND readAt IS NULL AND updatedAt > 0;
			UPDATE workState SET starredAt = updatedAt WHERE starred = 1 AND starredAt IS NULL AND updatedAt > 0;
			UPDATE workState SET lovedAt = updatedAt WHERE loved = 1 AND lovedAt IS NULL AND updatedAt > 0;
			""")

		ensureColumns([
			("dateAdded", "DATE NOT NULL DEFAULT 0"), ("sourceUniqueID", "TEXT"),
			("isAmbrosiaSource", "BOOL NOT NULL DEFAULT 0")
		], in: "shelfMemberships", database: database)

		ensureColumns([
			("bookKey", "TEXT"), ("quoteExact", "TEXT NOT NULL DEFAULT ''"),
			("quotePrefix", "TEXT NOT NULL DEFAULT ''"), ("quoteSuffix", "TEXT NOT NULL DEFAULT ''"),
			("rootSelector", "TEXT NOT NULL DEFAULT '.articleBody'"),
			("startOffset", "INTEGER NOT NULL DEFAULT 0"), ("endOffset", "INTEGER NOT NULL DEFAULT 0"),
			("color", "TEXT NOT NULL DEFAULT 'yellow'"), ("note", "TEXT"),
			("createdAt", "DATE NOT NULL DEFAULT 0"), ("updatedAt", "DATE NOT NULL DEFAULT 0"),
			("orphanedAt", "DATE"), ("lastReanchoredAt", "DATE"), ("chapterTitle", "TEXT"),
			("hasHighlight", "BOOL NOT NULL DEFAULT 1"), ("originalText", "TEXT"),
			("replacementText", "TEXT")
		], in: "annotations", database: database)

		// Ensure indexes and normalized tag tables exist.
		database.executeStatements("""
			CREATE INDEX if not EXISTS works_bookKey_index on works(bookKey);
			CREATE INDEX if not EXISTS works_searchRowID on works(searchRowID);
			CREATE INDEX if not EXISTS works_language_nocase_index on works(language COLLATE NOCASE);
			CREATE INDEX if not EXISTS works_isComplete_index on works(isComplete);
			CREATE INDEX if not EXISTS works_wordCount_index on works(wordCount);
			CREATE INDEX if not EXISTS works_dateModified_index on works(dateModified);
			CREATE INDEX if not EXISTS works_datePublished_index on works(datePublished);
			CREATE INDEX if not EXISTS works_kudosCount_index on works(kudosCount);
			CREATE INDEX if not EXISTS annotations_bookKey_index on annotations(bookKey);
			CREATE INDEX if not EXISTS workState_readAt_index on workState(readAt);
			CREATE INDEX if not EXISTS workState_starredAt_index on workState(starredAt);
			CREATE INDEX if not EXISTS workState_lovedAt_index on workState(lovedAt);
			CREATE TABLE IF NOT EXISTS activityEvents (eventID TEXT NOT NULL PRIMARY KEY, kind TEXT NOT NULL, workID TEXT, bookKey TEXT, occurredAt DATE NOT NULL, endedAt DATE, payloadJSON TEXT);
			CREATE INDEX if not EXISTS activityEvents_occurredAt_index ON activityEvents(occurredAt DESC);
			CREATE INDEX if not EXISTS activityEvents_kind_occurredAt_index ON activityEvents(kind, occurredAt DESC);
			CREATE INDEX if not EXISTS activityEvents_workID_occurredAt_index ON activityEvents(workID, occurredAt DESC);
			""")
		database.executeStatements(ArticleTagIndexer.tableCreationStatements)
		ensureColumns([("normalizedName", "TEXT NOT NULL DEFAULT ''")], in: "tags", database: database)
		database.executeStatements("CREATE INDEX if not EXISTS tags_category_normalizedName_index on tags(category, normalizedName);")
		if isTableEmpty("tags", in: database) && !isTableEmpty("works", in: database) {
			ArticleTagIndexer.backfillAllArticles(in: database)
		}
	}

	nonisolated static func isTableEmpty(_ table: String, in database: FMDatabase) -> Bool {
		guard let resultSet = database.executeQuery("SELECT 1 FROM \(table) LIMIT 1;", withArgumentsIn: []) else {
			return true
		}
		defer { resultSet.close() }
		return !resultSet.next()
	}

	nonisolated static func ensureColumns(_ columns: [(name: String, definition: String)], in table: String, database: FMDatabase) {
		guard let resultSet = database.executeQuery("PRAGMA table_info(\(table));", withArgumentsIn: []) else {
			return
		}
		var existing = Set<String>()
		while resultSet.next() {
			if let name = resultSet.string(forColumn: "name") {
				existing.insert(name.lowercased())
			}
		}
		resultSet.close()
		for column in columns where !existing.contains(column.name.lowercased()) {
			logger.notice("ArticlesDatabase: adding missing column \(table, privacy: .public).\(column.name, privacy: .public)")
			database.executeStatements("ALTER TABLE \(table) ADD COLUMN \(column.name) \(column.definition);")
		}
	}

	static let tableCreationStatements = """
	CREATE TABLE IF NOT EXISTS works (workID TEXT NOT NULL PRIMARY KEY, uniqueID TEXT NOT NULL, title TEXT, contentText TEXT, markdown TEXT, url TEXT, externalURL TEXT, summary TEXT, imageURL TEXT, bannerImageURL TEXT, datePublished DATE, dateModified DATE, searchRowID INTEGER, authors TEXT, wordCount INTEGER, chapterCurrent INTEGER, chapterTotal INTEGER, isComplete BOOL, fandoms TEXT, relationships TEXT, characters TEXT, ratings TEXT, warnings TEXT, categories TEXT, additionalTags TEXT, series TEXT, commentCount INTEGER, kudosCount INTEGER, bookmarkCount INTEGER, hitCount INTEGER, isRestricted BOOL, language TEXT, collections TEXT, dateBookmarked DATE, lastPrefaceFetchDate DATE, isAmbrosiaItem BOOL NOT NULL DEFAULT 0, bookKey TEXT NOT NULL, firstAddedAt DATE NOT NULL DEFAULT 0, pendingUpdateDetectedAt DATE, wordCountRegressionFlaggedAt DATE, ao3ConfirmedMissingAt DATE);

	CREATE TABLE IF NOT EXISTS workContent (workID TEXT NOT NULL PRIMARY KEY REFERENCES works(workID) ON DELETE CASCADE, contentBytes INTEGER NOT NULL DEFAULT 0, pendingUpdateBytes INTEGER NOT NULL DEFAULT 0, contentHTML BLOB, pendingUpdateContentHTML BLOB);

	CREATE TABLE IF NOT EXISTS workState (workID TEXT NOT NULL PRIMARY KEY, read BOOL NOT NULL DEFAULT 0, starred BOOL NOT NULL DEFAULT 0, loved BOOL NOT NULL DEFAULT 0, scrollPosition REAL NOT NULL DEFAULT 0, readingProgress REAL, lastOpenedAt DATE, updatedAt DATE NOT NULL DEFAULT 0, kudosAttemptedAt DATE, kudosAttemptedAuthenticated BOOL NOT NULL DEFAULT 0, readAt DATE, starredAt DATE, lovedAt DATE);

	CREATE TABLE IF NOT EXISTS shelfMemberships (feedID TEXT NOT NULL, workID TEXT NOT NULL, dateAdded DATE NOT NULL DEFAULT 0, sourceUniqueID TEXT, isAmbrosiaSource BOOL NOT NULL DEFAULT 0, PRIMARY KEY (feedID, workID));

	CREATE TABLE IF NOT EXISTS annotations (annotationID TEXT NOT NULL PRIMARY KEY, articleID TEXT NOT NULL, bookKey TEXT, quoteExact TEXT NOT NULL, quotePrefix TEXT NOT NULL DEFAULT '', quoteSuffix TEXT NOT NULL DEFAULT '', rootSelector TEXT NOT NULL DEFAULT '.articleBody', startOffset INTEGER NOT NULL, endOffset INTEGER NOT NULL, color TEXT NOT NULL DEFAULT 'yellow', note TEXT, createdAt DATE NOT NULL, updatedAt DATE NOT NULL, orphanedAt DATE, lastReanchoredAt DATE, chapterTitle TEXT, hasHighlight BOOL NOT NULL DEFAULT 1, originalText TEXT, replacementText TEXT);

	CREATE INDEX IF NOT EXISTS works_bookKey_index ON works(bookKey);
	CREATE INDEX IF NOT EXISTS works_searchRowID ON works(searchRowID);
	CREATE INDEX IF NOT EXISTS works_language_nocase_index ON works(language COLLATE NOCASE);
	CREATE INDEX IF NOT EXISTS works_isComplete_index ON works(isComplete);
	CREATE INDEX IF NOT EXISTS works_wordCount_index ON works(wordCount);
	CREATE INDEX IF NOT EXISTS works_dateModified_index ON works(dateModified);
	CREATE INDEX IF NOT EXISTS works_datePublished_index ON works(datePublished);
	CREATE INDEX IF NOT EXISTS works_kudosCount_index ON works(kudosCount);
	CREATE INDEX IF NOT EXISTS workState_read_index ON workState(read);
	CREATE INDEX IF NOT EXISTS workState_starred_index ON workState(starred);
	CREATE INDEX IF NOT EXISTS workState_loved_index ON workState(loved);
	CREATE INDEX IF NOT EXISTS workState_lastOpenedAt_index ON workState(lastOpenedAt);
	CREATE INDEX IF NOT EXISTS workState_readAt_index ON workState(readAt);
	CREATE INDEX IF NOT EXISTS workState_starredAt_index ON workState(starredAt);
	CREATE INDEX IF NOT EXISTS workState_lovedAt_index ON workState(lovedAt);

	CREATE TABLE IF NOT EXISTS activityEvents (eventID TEXT NOT NULL PRIMARY KEY, kind TEXT NOT NULL, workID TEXT, bookKey TEXT, occurredAt DATE NOT NULL, endedAt DATE, payloadJSON TEXT);
	CREATE INDEX IF NOT EXISTS activityEvents_occurredAt_index ON activityEvents(occurredAt DESC);
	CREATE INDEX IF NOT EXISTS activityEvents_kind_occurredAt_index ON activityEvents(kind, occurredAt DESC);
	CREATE INDEX IF NOT EXISTS activityEvents_workID_occurredAt_index ON activityEvents(workID, occurredAt DESC);
	CREATE INDEX IF NOT EXISTS shelfMemberships_workID_index ON shelfMemberships(workID);
	CREATE INDEX IF NOT EXISTS shelfMemberships_feedID_dateAdded_index ON shelfMemberships(feedID, dateAdded);

	CREATE INDEX IF NOT EXISTS annotations_articleID_index ON annotations(articleID);
	CREATE INDEX IF NOT EXISTS annotations_bookKey_index ON annotations(bookKey);

	CREATE TRIGGER IF NOT EXISTS works_after_delete_trigger_delete_work_content AFTER DELETE ON works BEGIN DELETE FROM workContent WHERE workID = OLD.workID; END;
	"""

}

public extension ArticlesDatabase {
	// MARK: - Activity Events

	func insertActivityEvent(_ event: ActivityEvent) {
		queue.runInTransaction { database in
			ActivityEventsTable.insertEvent(event, in: database)
		}
	}

	func insertSearchEvent(_ event: ActivityEvent, keepingNewest limit: Int = 500) {
		queue.runInTransaction { database in
			ActivityEventsTable.insertEvent(event, in: database)
			ActivityEventsTable.pruneSearchEvents(keepingNewest: limit, in: database)
		}
	}

	func upsertOrCoalesceSessionEvent(
		workID: String,
		bookKey: String?,
		occurredAt: Date,
		endedAt: Date,
		percentStart: Double?,
		percentEnd: Double?,
		wordsReadDelta: Int,
		activeSecondsDelta: Int,
		title: String?,
		author: String?
	) {
		queue.runInTransaction { database in
			ActivityEventsTable.upsertOrCoalesceSession(
				workID: workID,
				bookKey: bookKey,
				occurredAt: occurredAt,
				endedAt: endedAt,
				percentStart: percentStart,
				percentEnd: percentEnd,
				wordsReadDelta: wordsReadDelta,
				activeSecondsDelta: activeSecondsDelta,
				title: title,
				author: author,
				in: database
			)
		}
	}

	func fetchActivityEventsAsync(
		kind: ActivityEventKind? = nil,
		beforeDate: Date? = nil,
		limit: Int = 50
	) async -> [ActivityEvent] {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let events = ActivityEventsTable.fetchEvents(kind: kind, beforeDate: beforeDate, limit: limit, in: database)
				continuation.resume(returning: events)
			}
		}
	}

	func clearSearchHistory() {
		queue.runInTransaction { database in
			ActivityEventsTable.clearSearchHistory(in: database)
		}
	}

	func clearActivityEventsOlderThan(_ date: Date) {
		queue.runInTransaction { database in
			ActivityEventsTable.clearEventsOlderThan(date, in: database)
		}
	}

	func clearAllActivityEvents() {
		queue.runInTransaction { database in
			ActivityEventsTable.clearAllEvents(in: database)
		}
	}
}

private extension ArticlesDatabase {

	// MARK: - Operations

	func cancelOperations() {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		Task { @MainActor in
			operationQueue.cancelAll()
		}
	}
}

extension ArticlesDatabase {

	func todayCutoffDate() -> Date {
		// 24 hours previous. Function/property names in this call chain
		// (todayCutoffDate, fetchTodayArticles, fetchUnreadCountForTodayAsync,
		// FetchType.today) still say "today" -- left as-is to keep this change
		// small -- but this now backs the Recently Added smart feed: a rolling
		// 24-hour window of dateArrived (when something entered the library),
		// not datePublished. Should not actually empty out at midnight.
		return Date(timeIntervalSinceNow: -(60 * 60 * 24)) // This does not need to be more precise.
	}
}

// MARK: - Articles Table (Private)

typealias UnreadCountDictionaryCompletionBlock = @Sendable (UnreadCountDictionary) -> Void
typealias OptionalUnreadCountDictionaryCompletionBlock = @Sendable (UnreadCountDictionary?) -> Void
typealias UpdateArticlesCompletionBlock = @Sendable (ArticleChanges) -> Void
typealias SingleUnreadCountCompletionBlock = @Sendable (Int) -> Void
typealias ArticleSetResultBlock = @Sendable (Set<Article>) -> Void
typealias ArticleIDsCompletionBlock = @Sendable (Set<String>) -> Void

private extension ArticlesDatabase {

	func _fetchAllUnreadCounts(_ completion: @escaping OptionalUnreadCountDictionaryCompletionBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		Task { @MainActor in
			let operation = FetchAllUnreadCountsOperation(databaseQueue: queue)
			if let operationName = operation.name {
				operationQueue.cancel(named: operationName)
			}
			operation.completionBlock = { operation in
				let fetchOperation = operation as! FetchAllUnreadCountsOperation
				completion(fetchOperation.unreadCountDictionary)
			}
			operationQueue.add(operation)
		}
	}

	func _fetchUnreadCounts(feedIDs: Set<String>, _ completion: @escaping UnreadCountDictionaryCompletionBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.fetchUnreadCounts(feedIDs, completion)
	}

	func _fetchUnreadCount(feedIDs: Set<String>, since: Date, completion: @escaping SingleUnreadCountCompletionBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.fetchUnreadCount(feedIDs, since, completion)
	}

	func _fetchStarredAndUnreadCount(feedIDs: Set<String>, completion: @escaping SingleUnreadCountCompletionBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.fetchStarredAndUnreadCount(feedIDs, completion)
	}

	func _fetchLovedAndUnreadCount(feedIDs: Set<String>, completion: @escaping SingleUnreadCountCompletionBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.fetchLovedAndUnreadCount(feedIDs, completion)
	}

	func _mark(articleIDs: Set<String>, statusKey: ArticleStatus.Key, flag: Bool, completion: @escaping ArticleIDsCompletionBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.mark(articleIDs, statusKey, flag, completion)
	}

	func _markAndFetchNew(articleIDs: Set<String>, statusKey: ArticleStatus.Key, flag: Bool, completion: @escaping ArticleIDsCompletionBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.markAndFetchNew(articleIDs, statusKey, flag, completion)
	}

	func _createStatusesIfNeeded(articleIDs: Set<String>, completion: @escaping DatabaseCompletionBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.createStatusesIfNeeded(articleIDs, completion)
	}

	func _saveScrollPosition(_ scrollPosition: Double, articleID: String, completion: @escaping DatabaseCompletionBlock) {
		articlesTable.saveScrollPosition(scrollPosition, articleID: articleID, completion)
	}

	func _setPendingContentUpdate(_ contentHTML: String, detectedAt: Date, articleID: String, completion: @escaping DatabaseCompletionBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.setPendingContentUpdate(contentHTML, detectedAt: detectedAt, articleID: articleID, completion)
	}

	func _resolvePendingContentUpdate(articleID: String, accept: Bool, completion: @escaping DatabaseCompletionBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.resolvePendingContentUpdate(articleID: articleID, accept: accept, completion)
	}

	func _setAO3ConfirmedMissing(detectedAt: Date, articleID: String, completion: @escaping DatabaseCompletionBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.setAO3ConfirmedMissing(detectedAt: detectedAt, articleID: articleID, completion)
	}

	func _clearAO3ConfirmedMissing(articleID: String, completion: @escaping DatabaseCompletionBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.clearAO3ConfirmedMissing(articleID: articleID, completion)
	}

	func _clearWordCountRegressionFlag(articleID: String, completion: @escaping DatabaseCompletionBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.clearWordCountRegressionFlag(articleID: articleID, completion)
	}

	func _recordBookOpened(articleID: String, completion: @escaping DatabaseCompletionBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.recordBookOpened(articleID: articleID, completion)
	}

	func _fetchScrollPosition(articleID: String, completion: @escaping @Sendable (Double) -> Void) {
		articlesTable.fetchScrollPosition(articleID: articleID, completion)
	}

	func _saveReadingProgress(_ readingProgress: Double, articleID: String, completion: @escaping @Sendable (Set<String>) -> Void) {
		articlesTable.saveReadingProgress(readingProgress, articleID: articleID, completion)
	}

	func _fetchArticlesAsync(feedID: String, _ completion: @escaping ArticleSetResultBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.fetchArticlesAsync(feedID, completion)
	}

	func _fetchArticlesAsync(feedIDs: Set<String>, _ completion: @escaping ArticleSetResultBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.fetchArticlesAsync(feedIDs, completion)
	}

	func _fetchArticlesAsync(articleIDs: Set<String>, includeContent: Bool = true, _ completion: @escaping ArticleSetResultBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.fetchArticlesAsync(articleIDs: articleIDs, includeContent: includeContent, completion)
	}

	func _fetchArticlesAsync(bookKeys: Set<String>, includeContent: Bool = false, _ completion: @escaping ArticleSetResultBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.fetchArticlesAsync(bookKeys: bookKeys, includeContent: includeContent, completion)
	}

	func _fetchUnreadArticlesAsync(feedIDs: Set<String>, limit: Int? = nil, _ completion: @escaping ArticleSetResultBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.fetchUnreadArticlesAsync(feedIDs, limit, completion)
	}

	func _fetchTodayArticlesAsync(feedIDs: Set<String>, limit: Int? = nil, _ completion: @escaping ArticleSetResultBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.fetchArticlesSinceAsync(feedIDs, todayCutoffDate(), limit, completion)
	}

	func _fetchedStarredArticlesAsync(feedIDs: Set<String>, limit: Int? = nil, _ completion: @escaping ArticleSetResultBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.fetchStarredArticlesAsync(feedIDs, limit, completion)
	}

	func _fetchedLovedArticlesAsync(feedIDs: Set<String>, limit: Int? = nil, _ completion: @escaping ArticleSetResultBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.fetchLovedArticlesAsync(feedIDs, limit, completion)
	}

	func _fetchedLastOpenedArticlesAsync(feedIDs: Set<String>, limit: Int? = nil, _ completion: @escaping ArticleSetResultBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.fetchLastOpenedArticlesAsync(feedIDs, limit, completion)
	}

	func _fetchedReadArticlesAsync(feedIDs: Set<String>, limit: Int? = nil, _ completion: @escaping ArticleSetResultBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.fetchReadArticlesAsync(feedIDs, limit, completion)
	}

	func _fetchArticlesMatchingAsync(searchString: String, feedIDs: Set<String>, cancellationToken: SQLiteCancellationToken? = nil, _ completion: @escaping ArticleSetResultBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.fetchArticlesMatchingAsync(searchString, feedIDs, cancellationToken: cancellationToken, completion)
	}

	func _fetchArticlesMatchingWithArticleIDsAsync(searchString: String, articleIDs: Set<String>, cancellationToken: SQLiteCancellationToken? = nil, _ completion: @escaping ArticleSetResultBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.fetchArticlesMatchingWithArticleIDsAsync(searchString, articleIDs, cancellationToken: cancellationToken, completion)
	}

	func _update(parsedItems: Set<ParsedItem>, feedID: String, deleteOlder: Bool, completion: @escaping UpdateArticlesCompletionBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		precondition(retentionStyle == .feedBased)
		articlesTable.update(parsedItems, feedID, deleteOlder, completion)
	}

	func _delete(articleIDs: Set<String>, completion: DatabaseCompletionBlock?) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.delete(articleIDs: articleIDs, completion: completion)
	}

	func _clearContentHTML(articleIDs: Set<String>, completion: DatabaseCompletionBlock?) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.clearContentHTML(articleIDs: articleIDs, completion: completion)
	}

	func _fetchUnreadArticleIDsAsync(completion: @escaping ArticleIDsCompletionBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.fetchUnreadArticleIDsAsync(completion)
	}

	func _fetchStarredArticleIDsAsync(completion: @escaping ArticleIDsCompletionBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.fetchStarredArticleIDsAsync(completion)
	}

	func _fetchLovedArticleIDsAsync(completion: @escaping ArticleIDsCompletionBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.fetchLovedArticleIDsAsync(completion)
	}

	func _fetchArticleIDsForStatusesWithoutArticlesNewerThanCutoffDate(_ completion: @escaping ArticleIDsCompletionBlock) {
		Self.logger.debug("ArticlesDatabase: \(#function, privacy: .public) \(self.accountID, privacy: .public)")
		articlesTable.fetchArticleIDsForStatusesWithoutArticlesNewerThanCutoffDate(completion)
	}
}
