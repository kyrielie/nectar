//
//  StatusesTable.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 5/8/16.
//  Copyright © 2016 Ranchero Software, LLC. All rights reserved.
//

import Foundation
import os
import RSCore
import RSDatabase
import RSDatabaseObjC
import Articles

// Article->ArticleStatus is a to-one relationship.
//
// CREATE TABLE if not EXISTS statuses (articleID TEXT NOT NULL PRIMARY KEY, read BOOL NOT NULL DEFAULT 0, starred BOOL NOT NULL DEFAULT 0, dateArrived DATE NOT NULL DEFAULT 0);

final class StatusesTable: DatabaseTable, Sendable {
	let name = DatabaseTableName.statuses
	private let cache = StatusCache()
	private let queue: DatabaseQueue
	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "unknown", category: "StatusesTable")

	init(queue: DatabaseQueue) {
		self.queue = queue
	}

	// MARK: - Creating/Updating

	@discardableResult
	func ensureStatusesForArticleIDs(_ articleIDs: Set<String>, _ read: Bool, _ database: FMDatabase) -> ([String: ArticleStatus], Set<String>) {

		#if DEBUG
		// Check for missing statuses  — this asserts that all the passed-in workIDs exist in the workState table.
		defer {
			if let filter = SQLiteIDList.clause(column: DatabaseKey.workID, strings: articleIDs),
			   let resultSet = database.executeQuery("select * from workState where \(filter.sql);", withArgumentsIn: [filter.parameter]) {
				let fetchedStatuses = resultSet.mapToSet(statusWithRow)
				let fetchedArticleIDs = Set(fetchedStatuses.map { $0.articleID })
				assert(fetchedArticleIDs == articleIDs)
			}
		}
		#endif

		// Check cache.
		let articleIDsMissingCachedStatus = articleIDsWithNoCachedStatus(articleIDs)
		if articleIDsMissingCachedStatus.isEmpty {
			return (statusesDictionary(articleIDs), Set<String>())
		}

		// Check database.
		fetchAndCacheStatusesForArticleIDs(articleIDsMissingCachedStatus, database)

		let articleIDsNeedingStatus = self.articleIDsWithNoCachedStatus(articleIDs)
		if !articleIDsNeedingStatus.isEmpty {
			// Create new statuses.
			self.createAndSaveStatusesForArticleIDs(articleIDsNeedingStatus, read, database)
		}

		return (statusesDictionary(articleIDs), articleIDsNeedingStatus)
	}

	// MARK: - Marking

	@discardableResult
	func mark(_ statuses: Set<ArticleStatus>, _ statusKey: ArticleStatus.Key, _ flag: Bool, _ database: FMDatabase) -> Set<ArticleStatus>? {
		// Sets flag in both memory and in database.

		var updatedStatuses = Set<ArticleStatus>()

		for status in statuses {
			if status.boolStatus(forKey: statusKey) == flag {
				continue
			}
			status.setBoolStatus(flag, forKey: statusKey)
			updatedStatuses.insert(status)
		}

		if statuses.isEmpty {
			return nil
		}

		// Update all requested articleIDs, not just the ones that changed in memory, just to be sure.
		// (Doesn't actually write to the database where it already matches -- see markArticleIDs.)
		markArticleIDs(statuses.articleIDs(), statusKey, flag, database)

		return updatedStatuses.isEmpty ? nil : updatedStatuses
	}

	func markAndFetchNew(_ articleIDs: Set<String>, _ statusKey: ArticleStatus.Key, _ flag: Bool, _ database: FMDatabase) -> Set<String> {
		let (statusesDictionary, newStatusIDs) = ensureStatusesForArticleIDs(articleIDs, flag, database)
		let statuses = Set(statusesDictionary.values)
		mark(statuses, statusKey, flag, database)
		return newStatusIDs
	}

	/// Mark statuses for articleIDs in both memory and database. Returns the articleIDs whose status actually changed.
	func mark(_ articleIDs: Set<String>, _ statusKey: ArticleStatus.Key, _ flag: Bool, _ database: FMDatabase) -> Set<String> {
		let (statusesDictionary, _) = ensureStatusesForArticleIDs(articleIDs, flag, database)
		let updatedStatuses = mark(Set(statusesDictionary.values), statusKey, flag, database)
		return updatedStatuses?.articleIDs() ?? Set<String>()
	}

	// MARK: - Repairing

	/// Repair status rows that disagree with their in-memory statuses -- the
	/// in-memory status is the newer side when a database write was lost.
	/// Only cached statuses can disagree, so they're the ones to check.
	func repairStatuses(_ database: FMDatabase) {
		let cachedStatuses = Array(cache.allStatuses)
		guard !cachedStatuses.isEmpty else {
			return
		}

		// Stay well under SQLite's bind-variable limit.
		let chunkSize = 500

		var statusesNeedingRepair = Set<ArticleStatus>()
		for chunkStartIndex in stride(from: 0, to: cachedStatuses.count, by: chunkSize) {
			let chunk = Array(cachedStatuses[chunkStartIndex..<min(chunkStartIndex + chunkSize, cachedStatuses.count)])
			statusesNeedingRepair.formUnion(staleStatuses(in: chunk, database))
		}

		if !statusesNeedingRepair.isEmpty {
			Self.logger.info("StatusesTable: repairing \(statusesNeedingRepair.count, privacy: .public) stale statuses")
			saveStatusFlags(statusesNeedingRepair, database)
		}
	}

	// MARK: - Fetching

	func fetchUnreadArticleIDs() -> Set<String> {
		fetchArticleIDs("select workID from workState where read=0;")
	}

	func fetchStarredArticleIDs() -> Set<String> {
		fetchArticleIDs("select workID from workState where starred=1;")
	}

	func fetchLovedArticleIDs() -> Set<String> {
		fetchArticleIDs("select workID from workState where loved=1;")
	}

	func fetchArticleIDsAsync(_ statusKey: ArticleStatus.Key, _ value: Bool, _ completion: @escaping ArticleIDsCompletionBlock) {
		queue.runInDatabase { database in
			var sql = "select workID from workState where \(statusKey.rawValue)="
			sql += value ? "1" : "0"
			sql += ";"

			guard let resultSet = database.executeQuery(sql, withArgumentsIn: nil) else {
				DispatchQueue.main.async {
					completion(Set<String>())
				}
				return
			}

			let articleIDs = resultSet.mapToSet { $0.swiftString(forColumnIndex: 0) }
			DispatchQueue.main.async {
				completion(articleIDs)
			}
		}
	}

	func fetchArticleIDsForStatusesWithoutArticlesNewerThan(_ cutoffDate: Date, _ completion: @escaping ArticleIDsCompletionBlock) {
		queue.runInDatabase { database in
			let sql = "select workID from workState w where (starred=1 or updatedAt>?) and not exists (select 1 from works a where a.workID = w.workID);"
			let articleIDs: Set<String>
			if let resultSet = database.executeQuery(sql, withArgumentsIn: [cutoffDate]) {
				articleIDs = resultSet.mapToSet(self.articleIDWithRow)
			} else {
				articleIDs = Set<String>()
			}

			DispatchQueue.main.async {
				completion(articleIDs)
			}
		}
	}

	func fetchArticleIDs(_ sql: String) -> Set<String> {
		queue.runInDatabaseSyncResult { database in
			guard let resultSet = database.executeQuery(sql, withArgumentsIn: nil) else {
				return Set<String>()
			}
			return resultSet.mapToSet(self.articleIDWithRow)
		}
	}

	func articleIDWithRow(_ row: FMResultSet) -> String? {
		return row.swiftString(forColumn: DatabaseKey.workID)
	}

	func statusWithRow(_ row: FMResultSet) -> ArticleStatus? {
		guard let articleID = row.swiftString(forColumn: DatabaseKey.workID) else {
			return nil
		}
		return statusWithRow(row, articleID: articleID)
	}

	func statusWithRow(_ row: FMResultSet, articleID: String) -> ArticleStatus? {
		if let cachedStatus = cache[articleID] {
			return cachedStatus
		}

		let columnMap = row.columnNameToIndexMap
		let dateArrived = ((columnMap?["dateadded"] != nil) ? row.date(forColumn: "dateAdded") : nil)
			?? ((columnMap?["firstaddedat"] != nil) ? row.date(forColumn: "firstAddedAt") : nil)
			?? ((columnMap?[DatabaseKey.dateArrived.lowercased()] != nil) ? row.date(forColumn: DatabaseKey.dateArrived) : nil)
			?? Date(timeIntervalSince1970: 0)

		let articleStatus = ArticleStatus(articleID: articleID, dateArrived: dateArrived, row: row)
		cache.addStatusIfNotCached(articleStatus)

		return articleStatus
	}

	func statusesDictionary(_ articleIDs: Set<String>) -> [String: ArticleStatus] {
		var d = [String: ArticleStatus]()

		for articleID in articleIDs {
			if let articleStatus = cache[articleID] {
				d[articleID] = articleStatus
			}
		}

		return d
	}

	// MARK: - Cleanup

	func removeStatuses(_ articleIDs: Set<String>, _ database: FMDatabase) {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.workID, strings: articleIDs) else {
			return
		}
		database.executeUpdate("delete from workState where \(filter.sql);", withArgumentsIn: [filter.parameter])
		cache.remove(articleIDs)
	}

	// MARK: - Scroll position (Phase 2)

	/// Per-article scroll position (raw window.scrollY pixel value, same convention as
	/// windowScrollY). Deliberately not part of the boolean ArticleStatus.Key/mark system
	/// above -- it's a Double, and it's local UI state rather than something that needs
	/// the read/starred cache-and-sync path.
	func saveScrollPosition(_ scrollPosition: Double, articleID: String, _ database: FMDatabase) {
		database.executeUpdate(
			"update workState set scrollPosition = ?, updatedAt = ? where workID = ?;",
			withArgumentsIn: [NSNumber(value: scrollPosition), Date(), articleID]
		)
	}

	func fetchScrollPosition(articleID: String, _ database: FMDatabase) -> Double {
		guard let resultSet = self.selectRowsWhere(key: DatabaseKey.workID, equals: articleID, in: database) else {
			return 0
		}
		defer { resultSet.close() }
		guard resultSet.next() else {
			return 0
		}
		return resultSet.double(forColumn: DatabaseKey.scrollPosition)
	}

	// MARK: - Reading progress (Phase A1)

	/// Fraction (0...1) of the article read. Like scroll position, this is local UI
	/// state rather than a synced ArticleStatus.Key -- but unlike scroll position, the
	/// timeline needs it synchronously for every visible row, so it's also mirrored
	/// onto the cached ArticleStatus instance (if any) so readers of `article.status.
	/// readingProgress` see the update immediately without a second DB round trip.
	func saveReadingProgress(_ readingProgress: Double, articleID: String, _ database: FMDatabase) {
		saveReadingProgress(readingProgress, articleIDs: [articleID], database)
	}

	/// Plural form: writes the same reading progress to every sibling copy of a
	/// book (see ArticlesTable.saveReadingProgress), mirroring how mark(_:_:_:_:)
	/// already accepts a Set<String>. Updates each sibling's cached ArticleStatus
	/// too, so article.status.readingProgress stays synchronously correct for
	/// every open copy, not just the one the user is reading.
	func saveReadingProgress(_ readingProgress: Double, articleIDs: Set<String>, _ database: FMDatabase) {
		guard !articleIDs.isEmpty else { return }
		for articleID in articleIDs {
			if let status = cache[articleID] {
				status.readingProgress = readingProgress
			}
		}
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.workID, strings: articleIDs) else {
			return
		}
		database.executeUpdate(
			"update workState set readingProgress = ?, updatedAt = ? where \(filter.sql);",
			withArgumentsIn: [NSNumber(value: readingProgress), Date(), filter.parameter]
		)
	}

	// MARK: - Last opened (Last Opened smart feed)

	/// Denormalized propagation target for bookState.lastOpenedAt -- see
	/// ArticlesTable.recordBookOpened. Local UI state, like scrollPosition;
	/// not part of the ArticleStatus.Key/mark system and does not send
	/// .StatusesDidChange (a timeline resort on every book open would be
	/// unwanted churn for every feed except Last Opened itself, and Last
	/// Opened's SmartFeed already re-fetches on a normal selection change).
	/// Also mirrored onto any cached ArticleStatus instances, same reasoning
	/// as saveReadingProgress above, so SceneCoordinator's fixed sort (see
	/// article.status.lastOpenedAt) sees the update without a DB round trip.
	func setLastOpenedAt(_ date: Date, articleIDs: Set<String>, _ database: FMDatabase) {
		guard !articleIDs.isEmpty else {
			return
		}
		for articleID in articleIDs {
			if let status = cache[articleID] {
				status.lastOpenedAt = date
			}
		}
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.workID, strings: articleIDs) else {
			return
		}
		database.executeUpdate(
			"update workState set lastOpenedAt = ?, updatedAt = ? where \(filter.sql);",
			withArgumentsIn: [date, Date(), filter.parameter]
		)
	}

	/// Drops every cached `ArticleStatus`. Needed alongside
	/// `ArticlesTable.emptyCaches()` whenever `statuses` rows are written by
	/// something other than this table's own mark/save paths -- currently
	/// `BackupSQLiteImportTable`'s raw-SQL merge (see
	/// `ArticlesDatabase.importBackupSnapshot`) -- since `StatusCache.addIfNotCached`
	/// never overwrites an already-cached `ArticleStatus`, a stale cached
	/// instance would otherwise keep reporting pre-merge values forever.
	/// Internal, not private-extension-scoped, since `ArticlesTable` (a
	/// different file) is the caller.
	func emptyCaches() {
		cache.emptyCache()
	}

	func removeFromCache(_ workIDs: Set<String>) {
		cache.remove(workIDs)
	}
}

// MARK: - Private

private extension StatusesTable {

	// MARK: - Cache

	func articleIDsWithNoCachedStatus(_ articleIDs: Set<String>) -> Set<String> {
		return Set(articleIDs.filter { cache[$0] == nil })
	}

	// MARK: - Creating

	func saveStatuses(_ statuses: Set<ArticleStatus>, _ database: FMDatabase) {
		let statusArray = statuses.map { $0.databaseDictionary() }
		self.insertRows(statusArray, insertType: .orIgnore, in: database)
	}

	func createAndSaveStatusesForArticleIDs(_ articleIDs: Set<String>, _ read: Bool, _ database: FMDatabase) {
		let now = Date()
		let statuses = Set(articleIDs.map { ArticleStatus(articleID: $0, read: read, dateArrived: now) })
		cache.addIfNotCached(statuses)

		saveStatuses(statuses, database)

		// Diagnostic: confirms how many of the statuses just requested for
		// creation actually persisted, independent of the insertRows-level
		// failure logging -- this catches the case where insertRows itself
		// reports success (e.g. .orIgnore treating an existing row as a
		// no-op "success") but the row that exists doesn't match what was
		// requested, or was never there to begin with.
		#if DEBUG
		if let resultSet = self.selectRowsWhere(key: DatabaseKey.workID, inValues: Array(articleIDs), in: database) {
			let persistedCount = resultSet.mapToSet(self.statusWithRow).count
			if persistedCount != articleIDs.count {
				Self.logger.warning("StatusesTable: createAndSaveStatusesForArticleIDs requested=\(articleIDs.count, privacy: .public) persisted=\(persistedCount, privacy: .public) read=\(read, privacy: .public)")
			}
		}
		#endif
	}

	func fetchAndCacheStatusesForArticleIDs(_ articleIDs: Set<String>, _ database: FMDatabase) {
		guard let filter = SQLiteIDList.clause(column: "workState.\(DatabaseKey.workID)", strings: articleIDs),
		      let resultSet = database.executeQuery("select workState.*, works.firstAddedAt from workState left join works on works.workID = workState.workID where \(filter.sql);", withArgumentsIn: [filter.parameter]) else {
			return
		}

		let statuses = resultSet.mapToSet(self.statusWithRow)
		self.cache.addIfNotCached(statuses)
	}

	// MARK: - Marking

	func markArticleIDs(_ articleIDs: Set<String>, _ statusKey: ArticleStatus.Key, _ flag: Bool, _ database: FMDatabase) {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.workID, strings: articleIDs) else {
			return
		}
		let now = Date()
		let timestampColumn: String?
		switch statusKey {
		case .read: timestampColumn = "readAt"
		case .starred: timestampColumn = "starredAt"
		case .loved: timestampColumn = "lovedAt"
		}
		let timestampAssignment = timestampColumn.map { ", \($0)=?" } ?? ""
		let sql = "update workState set \(statusKey.rawValue)=?, updatedAt=?\(timestampAssignment) where \(filter.sql) and \(statusKey.rawValue)!=?;"
		var parameters: [Any] = [flag, now]
		if timestampColumn != nil {
			parameters.append(flag ? now : NSNull())
		}
		parameters.append(filter.parameter)
		parameters.append(flag)
		var changedWorkIDs: [String] = []
		if ActivityEventsTable.isRecordingEnabled,
		   let visibleFilter = SQLiteIDList.clause(column: "workState.\(DatabaseKey.workID)", strings: articleIDs) {
			let selectChangedSQL = "select workState.workID from workState left join works on works.workID = workState.workID where \(visibleFilter.sql) and workState.\(statusKey.rawValue)!=? and (works.workID is null or \(TagIgnoreEvaluator.visibleArticlePredicateSQL));"
			if let rs = database.executeQuery(selectChangedSQL, withArgumentsIn: [visibleFilter.parameter, flag]) {
				while rs.next() {
					if let workID = rs.string(forColumn: "workID") {
						changedWorkIDs.append(workID)
					}
				}
				rs.close()
			}
		}

		database.executeUpdate(sql, withArgumentsIn: parameters)

		for workID in changedWorkIDs {
			let event = ActivityEvent(
				kind: .statusChange,
				workID: workID,
				occurredAt: now,
				payload: .statusChange(key: statusKey.rawValue, value: flag, title: nil, author: nil)
			)
			ActivityEventsTable.insertEvent(event, in: database)
		}
	}

	// MARK: - Repairing

	/// The statuses whose database rows disagree with them.
	func staleStatuses(in statuses: [ArticleStatus], _ database: FMDatabase) -> Set<ArticleStatus> {
		let statusesByArticleID = Dictionary(statuses.map { ($0.articleID, $0) }, uniquingKeysWith: { first, _ in first })
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.workID, strings: statusesByArticleID.keys) else {
			return Set<ArticleStatus>()
		}
		let sql = "select workID, read, starred, loved from workState where \(filter.sql);"
		guard let resultSet = database.executeQuery(sql, withArgumentsIn: [filter.parameter]) else {
			return Set<ArticleStatus>()
		}

		let articleIDColumnIndex: Int32 = 0
		let readColumnIndex: Int32 = 1
		let starredColumnIndex: Int32 = 2
		let lovedColumnIndex: Int32 = 3

		var staleStatuses = Set<ArticleStatus>()
		while resultSet.next() {
			guard let articleID = resultSet.swiftString(forColumnIndex: articleIDColumnIndex), let status = statusesByArticleID[articleID] else {
				continue
			}
			if status.read != resultSet.bool(forColumnIndex: readColumnIndex)
				|| status.starred != resultSet.bool(forColumnIndex: starredColumnIndex)
				|| status.loved != resultSet.bool(forColumnIndex: lovedColumnIndex) {
				staleStatuses.insert(status)
			}
		}
		resultSet.close()

		return staleStatuses
	}

	/// Rewrite status rows from their in-memory statuses.
	func saveStatusFlags(_ statuses: Set<ArticleStatus>, _ database: FMDatabase) {
		let now = Date()
		for status in statuses {
			database.executeUpdate(
				"""
				update workState set
					readAt = case when read != ? then (case when ? then ? else null end) else readAt end,
					starredAt = case when starred != ? then (case when ? then ? else null end) else starredAt end,
					lovedAt = case when loved != ? then (case when ? then ? else null end) else lovedAt end,
					read=?, starred=?, loved=?, updatedAt=?
				where workID=?;
				""",
				withArgumentsIn: [
					status.read, status.read, now,
					status.starred, status.starred, now,
					status.loved, status.loved, now,
					status.read, status.starred, status.loved, now, status.articleID
				]
			)
		}
	}
}

// MARK: - StatusCache

private final class StatusCache: Sendable {
	private struct State {
		var dictionary = [String: ArticleStatus]()
	}

	private let state = OSAllocatedUnfairLock(initialState: State())

	func addStatusIfNotCached(_ status: ArticleStatus) {
		addIfNotCached(Set([status]))
	}

	func addIfNotCached(_ statuses: Set<ArticleStatus>) {
		// Does not replace already cached statuses.
		state.withLock { state in
			for status in statuses {
				let articleID = status.articleID
				if state.dictionary[articleID] == nil {
					state.dictionary[articleID] = status
				}
			}
		}
	}

	subscript(_ articleID: String) -> ArticleStatus? {
		get {
			state.withLock { $0.dictionary[articleID] }
		}
		set {
			state.withLock { $0.dictionary[articleID] = newValue }
		}
	}

	var allStatuses: Set<ArticleStatus> {
		state.withLock { Set($0.dictionary.values) }
	}

	func remove(_ articleIDs: Set<String>) {
		state.withLock { state in
			for articleID in articleIDs {
				state.dictionary.removeValue(forKey: articleID)
			}
		}
	}

	func emptyCache() {
		state.withLock { $0.dictionary = [String: ArticleStatus]() }
	}
}
