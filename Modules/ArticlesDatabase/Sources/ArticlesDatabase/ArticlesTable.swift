//
//  ArticlesTable.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 5/9/16.
//  Copyright © 2016 Ranchero Software, LLC. All rights reserved.
//

import Foundation
import os
import RSCore
import RSDatabase
import RSDatabaseObjC
import RSParser
import Articles

final class ArticlesTable: DatabaseTable, Sendable {
	let name: String

	// Not private: visible from other files' `extension ArticlesTable` in
	// this module (Phase 3 file split). `private` in Swift is file-scoped,
	// not type-scoped, so an extension in a different file can't see a
	// `private` member of the type it's extending. `ArticlesTable` itself
	// is not `public`, so this changes nothing about what's visible
	// outside the module.
	let accountID: String
	let queue: DatabaseQueue
	let statusesTable: StatusesTable
	let bookStateTable: BookStateTable
	let annotationsTable: AnnotationsTable
	let searchTable: SearchTable
	let retentionStyle: ArticlesDatabase.RetentionStyle
	struct ArticleCacheKey: Hashable, Sendable {
		let workID: String
		let feedID: String
	}

	struct FTSControlState: Sendable {
		var isFTSEnabled: Bool
		var isIndexingPaused: Bool = false
		var indexingGeneration: UInt64 = 0
	}

	let ftsControlState: OSAllocatedUnfairLock<FTSControlState>
	let articlesCache = OSAllocatedUnfairLock(initialState: BoundedArticleCache())

	var isFTSEnabled: Bool {
		ftsControlState.withLock { $0.isFTSEnabled }
	}

	var isIndexingPaused: Bool {
		ftsControlState.withLock { $0.isIndexingPaused }
	}

	static func searchTableExists(in database: FMDatabase) -> Bool {
		guard let rs = database.executeQuery("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'search' LIMIT 1;", withArgumentsIn: []) else {
			return false
		}
		defer { rs.close() }
		return rs.next()
	}

	// Not private (see the accountID comment above for why): callers outside
	// this file that write articles via raw SQL rather than this table's own
	// save methods -- AmbrosiaSQLiteImportTable's bulk ATTACH + INSERT OR
	// REPLACE import, via ArticlesDatabase.importAmbrosiaSQLiteTransfer --
	// still need to drop the now-stale cache entry for any articleID they
	// just overwrote, the same way saveUpdatedArticle does below for its
	// own direct write.
	func removeArticleIDsFromCache(_ articleIDs: Set<String>) {
		guard !articleIDs.isEmpty else { return }
		articlesCache.withLock { $0.removeValues(matchingWorkIDs: articleIDs) }
	}

	// Not private -- used from every MARK region in this file (23 call
	// sites across "Self.logger"/"Self.signposter"), several of which
	// move to their own files below. Not called out explicitly in the
	// original cleanup pass's list (which only names the seven stored
	// properties and the two bookKey helpers), but the same file-scoped-
	// `private` reasoning applies here just as much.
	static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.kyrielie.nectar", category: "ArticlesTable")

	// SQL equivalent of Article.logicalDatePublished (Shared/Extensions/ArticleUtilities.swift):
	// the later of datePublished/dateModified, falling back to the work's earliest shelf
	// membership (`shelfMemberships.dateAdded`, the Schema v6 home of the old per-feed
	// `dateArrived`) when neither is set. The fallback is a correlated subquery on
	// `works.workID`, so it is valid in every query that selects from `works`.
	// SQLite's multi-argument max() returns NULL if *either* argument is NULL (unlike coalesce),
	// so the outer coalesce is required -- max(datePublished, dateModified) only resolves
	// anything when both columns are non-null; the three-argument fallback chain after it
	// covers every case where at most one of the two is set. Previously this was
	// `coalesce(datePublished, dateModified, dateArrived)` at every call site below, which
	// (like logicalDatePublished's old implementation) preferred datePublished unconditionally
	// even when dateModified was later -- see database.md.
	static let logicalDatePublishedSQL = "coalesce(max(datePublished, dateModified), datePublished, dateModified, (select min(sm.dateAdded) from shelfMemberships sm where sm.workID = works.workID))"
	static let signposter = OSSignposter(subsystem: Bundle.main.bundleIdentifier ?? "com.kyrielie.nectar", category: .pointsOfInterest)

	var articleCutoffDate: Date {
		Date().bySubtracting(days: 90)
	}

	// Not private -- used both by the public fetch wrappers above (which
	// move to ArticlesTable+Fetching.swift) and by the private
	// implementations in the "MARK: - Private" extension below (which
	// moves to ArticlesTable+Persistence.swift). Same reasoning as
	// logger/signposter above.
	typealias ArticlesFetchMethod = @Sendable (FMDatabase) -> Set<Article>
	typealias ArticlesCountFetchMethod = @Sendable (FMDatabase) -> Int

	init(name: String, accountID: String, queue: DatabaseQueue, retentionStyle: ArticlesDatabase.RetentionStyle, isFTSEnabled: Bool = true) {
		self.name = name
		self.accountID = accountID
		self.queue = queue
		self.statusesTable = StatusesTable(queue: queue)
		self.bookStateTable = BookStateTable(queue: queue)
		self.annotationsTable = AnnotationsTable(queue: queue)
		self.retentionStyle = retentionStyle
		self.ftsControlState = OSAllocatedUnfairLock(initialState: FTSControlState(isFTSEnabled: isFTSEnabled))

		self.searchTable = SearchTable(queue: queue)
		self.searchTable.articlesTable = self

		NotificationCenter.default.addObserver(self, selector: #selector(handleLowMemory(_:)), name: .lowMemory, object: nil)
	}

	// MARK: - Fetching Articles for Feed

	func fetchArticles(_ feedID: String) -> Set<Article> {
		fetchArticles { self.fetchArticlesForFeedID(feedID, $0) }
	}

	func fetchArticlesAsync(_ feedID: String, _ completion: @escaping ArticleSetResultBlock) {
		fetchArticlesAsync({ self.fetchArticlesForFeedID(feedID, $0) }, completion)
	}

	func fetchArticles(_ feedIDs: Set<String>) -> Set<Article> {
		fetchArticles { self.fetchArticles(feedIDs, $0) }
	}

	func fetchArticlesAsync(_ feedIDs: Set<String>, _ completion: @escaping ArticleSetResultBlock) {
		fetchArticlesAsync({ self.fetchArticles(feedIDs, $0) }, completion)
	}

	// MARK: - Fetching Articles by articleID

	func fetchArticles(articleIDs: Set<String>, includeContent: Bool = true) -> Set<Article> {
		fetchArticles { self.fetchArticles(articleIDs: articleIDs, includeContent: includeContent, $0) }
	}

	func fetchArticlesAsync(articleIDs: Set<String>, includeContent: Bool = true, _ completion: @escaping ArticleSetResultBlock) {
		return fetchArticlesAsync({ self.fetchArticles(articleIDs: articleIDs, includeContent: includeContent, $0) }, completion)
	}

	// MARK: - Fetching Articles by bookKey (account-wide, no feed filter)

	/// Every article, across every feed in this account, whose `bookKey`
	/// matches one of `bookKeys` -- the read-only counterpart to
	/// `articleIDsForBookKeys` above (which this reuses directly), for
	/// callers that need the full `Article` rows rather than just IDs.
	/// Series navigation's cross-feed stub reuse (Bug 3b) is the first
	/// caller: "does this AO3 work already exist somewhere in the
	/// account, under any feed" has no existing FetchType for it --
	/// every other public fetch method is feed/folder/status-scoped.
	func fetchArticles(bookKeys: Set<String>, includeContent: Bool = false) -> Set<Article> {
		fetchArticles { self.fetchArticles(bookKeys: bookKeys, includeContent: includeContent, $0) }
	}

	func fetchArticlesAsync(bookKeys: Set<String>, includeContent: Bool = false, _ completion: @escaping ArticleSetResultBlock) {
		fetchArticlesAsync({ self.fetchArticles(bookKeys: bookKeys, includeContent: includeContent, $0) }, completion)
	}

	func fetchArticlesAsync(ao3SeriesID: String, includeContent: Bool = false, _ completion: @escaping ArticleSetResultBlock) {
		fetchArticlesAsync({ self.fetchArticles(ao3SeriesID: ao3SeriesID, includeContent: includeContent, $0) }, completion)
	}

	// MARK: - Fetching Unread Articles

	func fetchUnreadArticles(_ feedIDs: Set<String>, _ limit: Int?) -> Set<Article> {
		fetchArticles { self.fetchUnreadArticles(feedIDs, limit, $0) }
	}

	func fetchUnreadArticlesAsync(_ feedIDs: Set<String>, _ limit: Int?, _ completion: @escaping ArticleSetResultBlock) {
		fetchArticlesAsync({ self.fetchUnreadArticles(feedIDs, limit, $0) }, completion)
	}

	// MARK: - Fetching Read Articles

	func fetchReadArticles(_ feedIDs: Set<String>, _ limit: Int?) -> Set<Article> {
		fetchArticles { self.fetchReadArticles(feedIDs, limit, $0) }
	}

	func fetchReadArticlesAsync(_ feedIDs: Set<String>, _ limit: Int?, _ completion: @escaping ArticleSetResultBlock) {
		fetchArticlesAsync({ self.fetchReadArticles(feedIDs, limit, $0) }, completion)
	}

	func fetchReadArticlesCount(_ feedIDs: Set<String>) -> Int {
		fetchArticlesCount { self.fetchReadArticlesCount(feedIDs, $0) }
	}

	// MARK: - Fetching Today Articles

	func fetchArticlesSince(_ feedIDs: Set<String>, _ cutoffDate: Date, _ limit: Int?) -> Set<Article> {
		fetchArticles { self.fetchArticlesSince(feedIDs, cutoffDate, limit, $0) }
	}

	func fetchArticlesSinceAsync(_ feedIDs: Set<String>, _ cutoffDate: Date, _ limit: Int?, _ completion: @escaping ArticleSetResultBlock) {
		fetchArticlesAsync({ self.fetchArticlesSince(feedIDs, cutoffDate, limit, $0) }, completion)
	}

	// MARK: - Fetching Starred Articles

	func fetchStarredArticles(_ feedIDs: Set<String>, _ limit: Int?) -> Set<Article> {
		fetchArticles { self.fetchStarredArticles(feedIDs, limit, $0) }
	}

	func fetchStarredArticlesAsync(_ feedIDs: Set<String>, _ limit: Int?, _ completion: @escaping ArticleSetResultBlock) {
		fetchArticlesAsync({ self.fetchStarredArticles(feedIDs, limit, $0) }, completion)
	}

	func fetchStarredArticlesCount(_ feedIDs: Set<String>) -> Int {
		fetchArticlesCount { self.fetchStarredArticlesCount(feedIDs, $0) }
	}

	// MARK: - Fetching Loved Articles (Phase 5)

	func fetchLovedArticles(_ feedIDs: Set<String>, _ limit: Int?) -> Set<Article> {
		fetchArticles { self.fetchLovedArticles(feedIDs, limit, $0) }
	}

	func fetchLovedArticlesAsync(_ feedIDs: Set<String>, _ limit: Int?, _ completion: @escaping ArticleSetResultBlock) {
		fetchArticlesAsync({ self.fetchLovedArticles(feedIDs, limit, $0) }, completion)
	}

	func fetchLovedArticlesCount(_ feedIDs: Set<String>) -> Int {
		fetchArticlesCount { self.fetchLovedArticlesCount(feedIDs, $0) }
	}

	// MARK: - Fetching Last Opened Articles (Last Opened smart feed)

	func fetchLastOpenedArticles(_ feedIDs: Set<String>, _ limit: Int?) -> Set<Article> {
		fetchArticles { self.fetchLastOpenedArticles(feedIDs, limit, $0) }
	}

	func fetchLastOpenedArticlesAsync(_ feedIDs: Set<String>, _ limit: Int?, _ completion: @escaping ArticleSetResultBlock) {
		fetchArticlesAsync({ self.fetchLastOpenedArticles(feedIDs, limit, $0) }, completion)
	}

	// MARK: - Fetching Counts Async

	func fetchArticleCountsAsync(_ feedIDs: Set<String>, _ completion: @escaping @Sendable (ArticleCounts) -> Void) {
		queue.runInDatabase { database in
			let counts = self.articleCounts(feedIDs: feedIDs, database: database)
			DispatchQueue.main.async {
				completion(counts)
			}
		}
	}

	// MARK: - Fetching Last Update Dates

	func fetchLastUpdateDatesAsync(_ completion: @escaping @Sendable ([String: Date]) -> Void) {
		queue.runInDatabase { database in
			let lastUpdateDates = self.fetchLastUpdateDates(database)
			DispatchQueue.main.async {
				completion(lastUpdateDates)
			}
		}
	}

	// MARK: - Fetching Article Storage Info (Manage Storage screen)

	func fetchArticleStorageInfoAsync(limit: Int, _ completion: @escaping @Sendable ([ArticleStorageInfo]) -> Void) {
		queue.runInDatabase { database in
			let info = self.fetchArticleStorageInfo(limit: limit, database)
			DispatchQueue.main.async {
				completion(info)
			}
		}
	}

	func fetchArticleStorageInfo(limit: Int, _ database: FMDatabase) -> [ArticleStorageInfo] {
		let query = "select w.workID as articleID, w.title, w.bookKey, (wc.contentBytes + wc.pendingUpdateBytes) as storedSize, wc.pendingUpdateBytes as pendingUpdateBytes from workContent wc inner join works w on w.workID = wc.workID where (wc.contentBytes > 0 or wc.pendingUpdateBytes > 0) order by storedSize desc limit ?;"
		guard let resultSet = database.executeQuery(query, withArgumentsIn: [limit]) else {
			return []
		}
		defer {
			resultSet.close()
		}

		var result = [ArticleStorageInfo]()
		while resultSet.next() {
			guard let articleID = resultSet.string(forColumn: DatabaseKey.articleID) else {
				continue
			}
			let title = resultSet.string(forColumn: DatabaseKey.title)
			let bookKey = resultSet.string(forColumn: DatabaseKey.bookKey)
			let storedSize = Int(resultSet.longLongInt(forColumn: "storedSize"))
			let pendingUpdateBytes = Int(resultSet.longLongInt(forColumn: "pendingUpdateBytes"))
			result.append(ArticleStorageInfo(
				articleID: articleID,
				title: title,
				bookKey: bookKey,
				storedContentHTMLSize: storedSize,
				pendingUpdateBytes: pendingUpdateBytes
			))
		}
		return result
	}

	// MARK: - Fetching AO3 attention info (Works Needing Attention screen)

	func fetchAO3AttentionInfoAsync(limit: Int, _ completion: @escaping @Sendable ([ArticleAttentionInfo]) -> Void) {
		queue.runInDatabase { database in
			let info = self.fetchAO3AttentionInfo(limit: limit, database)
			DispatchQueue.main.async {
				completion(info)
			}
		}
	}

	func fetchAO3AttentionInfo(limit: Int, _ database: FMDatabase) -> [ArticleAttentionInfo] {
		// pendingUpdateContentHTML is only tested for null, never selected,
		// so a large pending body is not read into memory for the list.
		let query = """
		select works.workID as articleID, works.title, works.bookKey, works.pendingUpdateDetectedAt, works.wordCountRegressionFlaggedAt, works.ao3ConfirmedMissingAt, works.isAmbrosiaItem, \
		(coalesce(wc.pendingUpdateBytes, 0) > 0) as hasPending \
		from works \
		inner join workState on workState.workID = works.workID \
		left join workContent wc on wc.workID = works.workID \
		where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) \
		and (coalesce(wc.pendingUpdateBytes, 0) > 0 or works.wordCountRegressionFlaggedAt is not null or works.ao3ConfirmedMissingAt is not null) \
		order by coalesce(works.pendingUpdateDetectedAt, works.wordCountRegressionFlaggedAt, works.ao3ConfirmedMissingAt) desc \
		limit ?;
		"""
		guard let resultSet = database.executeQuery(query, withArgumentsIn: [limit]) else {
			return []
		}
		defer {
			resultSet.close()
		}

		var result = [ArticleAttentionInfo]()
		while resultSet.next() {
			guard let articleID = resultSet.string(forColumn: DatabaseKey.articleID) else {
				continue
			}
			result.append(ArticleAttentionInfo(
				articleID: articleID,
				title: resultSet.string(forColumn: DatabaseKey.title),
				bookKey: resultSet.string(forColumn: DatabaseKey.bookKey),
				pendingUpdateDetectedAt: resultSet.date(forColumn: DatabaseKey.pendingUpdateDetectedAt),
				wordCountRegressionFlaggedAt: resultSet.date(forColumn: DatabaseKey.wordCountRegressionFlaggedAt),
				ao3ConfirmedMissingAt: resultSet.date(forColumn: DatabaseKey.ao3ConfirmedMissingAt),
				hasPendingUpdate: resultSet.int(forColumn: "hasPending") != 0,
				isAmbrosiaItem: resultSet.bool(forColumn: DatabaseKey.isAmbrosiaItem)
			))
		}
		return result
	}

	func fetchLibraryCleanupReportAsync(limit: Int, _ completion: @escaping @Sendable (LibraryCleanupReport) -> Void) {
		queue.runInDatabase { database in
			let report = self.fetchLibraryCleanupReport(limit: limit, database)
			DispatchQueue.main.async {
				completion(report)
			}
		}
	}

	func fetchLibraryCleanupReport(limit: Int, _ database: FMDatabase) -> LibraryCleanupReport {
		// Schema v6 enforces PRIMARY KEY (feedID, workID) on shelfMemberships,
		// so same-feed duplicates cannot exist.
		let sameFeedDuplicates = [LibraryCleanupDuplicateGroup]()

		// 2. Cross-shelf memberships count (informational only).
		var crossFeedCount = 0
		let crossSQL = """
		select count(*) from (
			select workID from shelfMemberships
			group by workID
			having count(distinct feedID) > 1
		);
		"""
		if let crossRS = database.executeQuery(crossSQL, withArgumentsIn: []) {
			if crossRS.next() {
				crossFeedCount = Int(crossRS.int(forColumnIndex: 0))
			}
			crossRS.close()
		}

		// 3. Anthology rows (ao3-series: / calibre-series:).
		let anthologySQL = """
		select works.workID as articleID, coalesce((select min(m.feedID) from shelfMemberships m where m.workID = works.workID), '') as feedID, works.bookKey, works.title from works
		where works.bookKey like 'ao3-series:%' or works.bookKey like 'calibre-series:%'
		limit ?;
		"""
		let anthologyRows = Self.fetchWorkItems(sql: anthologySQL, limit: limit, database: database)

		// 4. Works with no fetchable AO3 id (excluding unfetched series placeholders).
		let unfetchableSQL = """
		select works.workID as articleID, coalesce((select min(m.feedID) from shelfMemberships m where m.workID = works.workID), '') as feedID, works.bookKey, works.title from works
		where (works.workID not like 'series-placeholder-%') and (works.bookKey is null or works.bookKey = '' or (works.bookKey not like 'ao3-work:%' and works.bookKey not like 'ao3-series:%' and works.bookKey not like 'calibre-series:%'))
		limit ?;
		"""
		let unfetchableRows = Self.fetchWorkItems(sql: unfetchableSQL, limit: limit, database: database)

		// 5. Orphaned works (not currently on any shelf).
		var orphanedWorkCount = 0
		var orphanedStoredContentBytes = 0
		let orphanSQL = """
		select count(*), coalesce(sum(coalesce(wc.contentBytes, 0) + coalesce(wc.pendingUpdateBytes, 0)), 0)
		from works
		left join workContent wc on wc.workID = works.workID
		where not exists (select 1 from shelfMemberships m where m.workID = works.workID);
		"""
		if let orphanRS = database.executeQuery(orphanSQL, withArgumentsIn: []) {
			if orphanRS.next() {
				orphanedWorkCount = Int(orphanRS.longLongInt(forColumnIndex: 0))
				orphanedStoredContentBytes = Int(orphanRS.longLongInt(forColumnIndex: 1))
			}
			orphanRS.close()
		}

		return LibraryCleanupReport(
			sameFeedDuplicates: sameFeedDuplicates,
			crossFeedDuplicateBookKeysCount: crossFeedCount,
			anthologyRows: anthologyRows,
			unfetchableRows: unfetchableRows,
			orphanedWorkCount: orphanedWorkCount,
			orphanedStoredContentBytes: orphanedStoredContentBytes
		)
	}

	private static func fetchWorkItems(sql: String, limit: Int, database: FMDatabase) -> [LibraryCleanupWorkItem] {
		guard let rs = database.executeQuery(sql, withArgumentsIn: [limit]) else {
			return []
		}
		defer { rs.close() }
		var items = [LibraryCleanupWorkItem]()
		while rs.next() {
			guard let articleID = rs.string(forColumn: DatabaseKey.articleID),
			      let feedID = rs.string(forColumn: DatabaseKey.feedID) else {
				continue
			}
			items.append(LibraryCleanupWorkItem(
				articleID: articleID,
				feedID: feedID,
				bookKey: rs.string(forColumn: DatabaseKey.bookKey),
				title: rs.string(forColumn: DatabaseKey.title)
			))
		}
		return items
	}

	// MARK: - Fetching Stalled Works (Dinosaurs Stalled Works mode)

	func fetchStalledWorksAsync(olderThan cutoffDate: Date, limit: Int, _ completion: @escaping @Sendable ([StalledWorkInfo]) -> Void) {
		queue.runInDatabase { database in
			let works = self.fetchStalledWorks(olderThan: cutoffDate, limit: limit, database)
			DispatchQueue.main.async {
				completion(works)
			}
		}
	}

	func fetchStalledWorks(olderThan cutoffDate: Date, limit: Int, _ database: FMDatabase) -> [StalledWorkInfo] {
		let sql = """
		select works.workID as articleID,
		       coalesce((select min(sm.feedID) from shelfMemberships sm where sm.workID = works.workID), '') as feedID,
		       works.bookKey, works.title,
		       coalesce(works.dateModified, works.datePublished) as lastUpdatedAt,
		       works.chapterCurrent, works.chapterTotal, works.url, works.externalURL
		from works
		inner join workState on workState.workID = works.workID
		where works.isComplete = 0
		  and works.bookKey is not null and works.bookKey != ''
		  and works.bookKey not like 'ao3-series:%'
		  and works.bookKey not like 'calibre-series:%'
		  and coalesce(works.dateModified, works.datePublished) is not null
		  and \(TagIgnoreEvaluator.visibleArticlePredicateSQL)
		  and coalesce(works.dateModified, works.datePublished) < ?
		order by lastUpdatedAt asc
		limit ?;
		"""
		guard let rs = database.executeQuery(sql, withArgumentsIn: [cutoffDate, limit]) else {
			return []
		}
		defer { rs.close() }

		var result = [StalledWorkInfo]()
		while rs.next() {
			guard let articleID = rs.string(forColumn: DatabaseKey.articleID),
			      let feedID = rs.string(forColumn: DatabaseKey.feedID),
			      let bookKey = rs.string(forColumn: DatabaseKey.bookKey),
			      let lastUpdatedAt = rs.date(forColumn: "lastUpdatedAt") else {
				continue
			}
			let chapterCurrent = rs.columnIsNull(DatabaseKey.chapterCurrent) ? nil : Int(rs.longLongInt(forColumn: DatabaseKey.chapterCurrent))
			let chapterTotal = rs.columnIsNull(DatabaseKey.chapterTotal) ? nil : Int(rs.longLongInt(forColumn: DatabaseKey.chapterTotal))
			result.append(StalledWorkInfo(
				articleID: articleID,
				feedID: feedID,
				bookKey: bookKey,
				title: rs.string(forColumn: DatabaseKey.title),
				lastUpdatedAt: lastUpdatedAt,
				chapterCurrent: chapterCurrent,
				chapterTotal: chapterTotal,
				url: rs.string(forColumn: DatabaseKey.url),
				externalURL: rs.string(forColumn: DatabaseKey.externalURL)
			))
		}
		return result
	}

	func fetchTotalContentHTMLSizeAsync(_ completion: @escaping @Sendable (Int) -> Void) {
		queue.runInDatabase { database in
			let size = self.fetchTotalContentHTMLSize(database)
			DispatchQueue.main.async {
				completion(size)
			}
		}
	}

	func fetchTotalContentHTMLSize(_ database: FMDatabase) -> Int {
		// Same LENGTH() the per-row query above reads -- the compressed,
		// base64-encoded size actually stored, not a decompressed estimate.
		guard let resultSet = database.executeQuery("select coalesce(sum(contentBytes + pendingUpdateBytes), 0) as totalSize from workContent;", withArgumentsIn: []) else {
			return 0
		}
		defer {
			resultSet.close()
		}
		if resultSet.next(), !resultSet.columnIsNull("totalSize") {
			return Int(resultSet.longLongInt(forColumn: "totalSize"))
		}
		return 0
	}

	func fetchOrphanedArticles(_ limit: Int?) -> Set<Article> {
		fetchArticles { database in
			var whereClause = "not exists (select 1 from shelfMemberships sm where sm.workID = works.workID)"
			if let limit {
				whereClause.append(" order by coalesce(works.firstAddedAt, works.datePublished, 0) desc limit \(limit)")
			}
			return self.fetchArticlesWithWhereClause(database, whereClause: whereClause, parameters: [])
		}
	}

	func fetchOrphanedArticlesAsync(_ limit: Int?, _ completion: @escaping ArticleSetResultBlock) {
		fetchArticlesAsync({ database in
			var whereClause = "not exists (select 1 from shelfMemberships sm where sm.workID = works.workID)"
			if let limit {
				whereClause.append(" order by coalesce(works.firstAddedAt, works.datePublished, 0) desc limit \(limit)")
			}
			return self.fetchArticlesWithWhereClause(database, whereClause: whereClause, parameters: [])
		}, completion)
	}

	func fetchOrphanedArticlesCountAsync(_ completion: @escaping SingleUnreadCountCompletionBlock) {
		queue.runInDatabase { database in
			let count = self.fetchArticleCountsWithWhereClause(
				database,
				whereClause: "not exists (select 1 from shelfMemberships sm where sm.workID = works.workID)",
				parameters: []
			)
			DispatchQueue.main.async {
				completion(count)
			}
		}
	}

	func fetchStorageBreakdownAsync(_ completion: @escaping @Sendable (StorageBreakdown) -> Void) {
		queue.runInDatabase { database in
			let sql = """
			select
				coalesce(sum(coalesce(wc.contentBytes, 0) + coalesce(wc.pendingUpdateBytes, 0)), 0) as totalTextBytes,
				coalesce(sum(coalesce(wc.pendingUpdateBytes, 0)), 0) as pendingUpdateBytes,
				coalesce(sum(case when (coalesce(wc.contentBytes, 0) + coalesce(wc.pendingUpdateBytes, 0)) >= 1000000 then 1 else 0 end), 0) as largeWorksCount,
				coalesce(sum(case when (coalesce(wc.contentBytes, 0) + coalesce(wc.pendingUpdateBytes, 0)) >= 1000000 then (coalesce(wc.contentBytes, 0) + coalesce(wc.pendingUpdateBytes, 0)) else 0 end), 0) as largeWorksBytes,
				coalesce(sum(case when ws.read = 1 and ws.starred = 0 and ws.loved = 0 and not exists (select 1 from annotations a where a.articleID = w.workID) and (coalesce(wc.contentBytes, 0) > 0 or coalesce(wc.pendingUpdateBytes, 0) > 0) then 1 else 0 end), 0) as readWorksCount,
				coalesce(sum(case when ws.read = 1 and ws.starred = 0 and ws.loved = 0 and not exists (select 1 from annotations a where a.articleID = w.workID) then (coalesce(wc.contentBytes, 0) + coalesce(wc.pendingUpdateBytes, 0)) else 0 end), 0) as readWorksBytes,
				coalesce(sum(case when not exists (select 1 from shelfMemberships m where m.workID = w.workID) then 1 else 0 end), 0) as orphanedWorksCount,
				coalesce(sum(case when not exists (select 1 from shelfMemberships m where m.workID = w.workID) and (coalesce(wc.contentBytes, 0) > 0 or coalesce(wc.pendingUpdateBytes, 0) > 0) then 1 else 0 end), 0) as orphanedWorksWithTextCount,
				coalesce(sum(case when not exists (select 1 from shelfMemberships m where m.workID = w.workID) and (coalesce(wc.contentBytes, 0) > 0 or coalesce(wc.pendingUpdateBytes, 0) > 0) then (coalesce(wc.contentBytes, 0) + coalesce(wc.pendingUpdateBytes, 0)) else 0 end), 0) as orphanedWorksBytes
			from works w
			left join workState ws on ws.workID = w.workID
			left join workContent wc on wc.workID = w.workID;
			"""
			var breakdown = StorageBreakdown.empty
			if let rs = database.executeQuery(sql, withArgumentsIn: []) {
				if rs.next() {
					breakdown = StorageBreakdown(
						totalStoredTextBytes: Int(rs.longLongInt(forColumn: "totalTextBytes")),
						pendingUpdateBytes: Int(rs.longLongInt(forColumn: "pendingUpdateBytes")),
						largeWorksOver1MBCount: Int(rs.longLongInt(forColumn: "largeWorksCount")),
						largeWorksOver1MBBytes: Int(rs.longLongInt(forColumn: "largeWorksBytes")),
						readUnprotectedWorksWithTextCount: Int(rs.longLongInt(forColumn: "readWorksCount")),
						readUnprotectedWorksWithTextBytes: Int(rs.longLongInt(forColumn: "readWorksBytes")),
						orphanedWorksCount: Int(rs.longLongInt(forColumn: "orphanedWorksCount")),
						orphanedWorksWithTextCount: Int(rs.longLongInt(forColumn: "orphanedWorksWithTextCount")),
						orphanedWorksWithTextBytes: Int(rs.longLongInt(forColumn: "orphanedWorksBytes"))
					)
				}
				rs.close()
			}
			DispatchQueue.main.async {
				completion(breakdown)
			}
		}
	}

	func clearContentForWorksAboveSize(_ minimumBytes: Int, completion: @escaping @Sendable (Int) -> Void) {
		clearContentMatching(
			whereClause: "exists (select 1 from workContent wc where wc.workID = works.workID and (wc.contentBytes + wc.pendingUpdateBytes) >= ?)",
			arguments: [minimumBytes],
			completion: completion
		)
	}

	func clearContentForReadUnprotectedWorks(completion: @escaping @Sendable (Int) -> Void) {
		clearContentMatching(
			whereClause: "exists (select 1 from workContent wc where wc.workID = works.workID and (wc.contentBytes > 0 or wc.pendingUpdateBytes > 0)) and workID in (select workID from workState where read = 1 and starred = 0 and loved = 0) and not exists (select 1 from annotations where articleID = works.workID)",
			arguments: [],
			completion: completion
		)
	}

	func clearContentForOrphanedWorks(completion: @escaping @Sendable (Int) -> Void) {
		clearContentMatching(
			whereClause: "exists (select 1 from workContent wc where wc.workID = works.workID and (wc.contentBytes > 0 or wc.pendingUpdateBytes > 0)) and not exists (select 1 from shelfMemberships m where m.workID = works.workID)",
			arguments: [],
			completion: completion
		)
	}

	private func clearContentMatching(whereClause: String, arguments: [any Sendable], completion: @escaping @Sendable (Int) -> Void) {
		queue.runInTransaction { database in
			var clearedIDs = Set<String>()
			if let rs = database.executeQuery("select workID from works where \(whereClause);", withArgumentsIn: arguments) {
				while rs.next() {
					if let id = rs.string(forColumnIndex: 0) {
						clearedIDs.insert(id)
					}
				}
				rs.close()
			}
			if !clearedIDs.isEmpty {
				self.invalidateSearchIndex(whereClause: whereClause, arguments: arguments, database: database)
				self.deleteWorkContent(forWorkIDs: clearedIDs, in: database)
				if let idFilter = SQLiteIDList.clause(column: DatabaseKey.workID, strings: clearedIDs) {
					database.executeUpdate(
						"update works set contentText = null, pendingUpdateDetectedAt = null, wordCountRegressionFlaggedAt = null, ao3ConfirmedMissingAt = null where \(idFilter.sql);",
						withArgumentsIn: [idFilter.parameter]
					)
				}
				self.removeArticleIDsFromCache(clearedIDs)
			}
			let count = clearedIDs.count
			DispatchQueue.main.async {
				if count > 0 {
					self.indexUnindexedArticles()
				}
				completion(count)
			}
		}
	}

	// MARK: - Fetching Search Articles

	func fetchArticlesMatching(_ searchString: String) -> Set<Article> {
		queue.runInDatabaseSyncResult { database in
			self.fetchArticlesMatching(searchString, database)
		}
	}

	func fetchArticlesMatching(_ searchString: String, _ feedIDs: Set<String>) -> Set<Article> {
		queue.runInDatabaseSyncResult { database in
			self.fetchArticlesMatching(searchString, feedIDs, database)
		}
	}

	func fetchArticlesMatchingWithArticleIDs(_ searchString: String, _ articleIDs: Set<String>) -> Set<Article> {
		queue.runInDatabaseSyncResult { database in
			self.fetchArticlesMatchingWithArticleIDs(searchString, articleIDs, database)
		}
	}

	func fetchArticlesMatchingAsync(_ searchString: String, _ feedIDs: Set<String>, cancellationToken: SQLiteCancellationToken? = nil, _ completion: @escaping ArticleSetResultBlock) {
		fetchArticlesAsync({ database in
			database.withProgressCancellation(cancellationToken) {
				self.fetchArticlesMatching(searchString, feedIDs, database)
			}
		}, completion)
	}

	func fetchArticlesMatchingWithArticleIDsAsync(_ searchString: String, _ articleIDs: Set<String>, cancellationToken: SQLiteCancellationToken? = nil, _ completion: @escaping ArticleSetResultBlock) {
		fetchArticlesAsync({ database in
			database.withProgressCancellation(cancellationToken) {
				self.fetchArticlesMatchingWithArticleIDs(searchString, articleIDs, database)
			}
		}, completion)
	}

	func fetchArticlesMatchingOrderedAsync(_ searchString: String, _ feedIDs: Set<String>, cancellationToken: SQLiteCancellationToken? = nil, _ completion: @escaping @Sendable ([Article]) -> Void) {
		queue.runInDatabase { database in
			let articles = database.withProgressCancellation(cancellationToken) {
				self.fetchArticlesMatchingOrdered(searchString, feedIDs: feedIDs, database)
			}
			DispatchQueue.main.async {
				completion(articles)
			}
		}
	}

	func fetchArticlesMatchingWithArticleIDsOrderedAsync(_ searchString: String, _ articleIDs: Set<String>, cancellationToken: SQLiteCancellationToken? = nil, _ completion: @escaping @Sendable ([Article]) -> Void) {
		queue.runInDatabase { database in
			let articles = database.withProgressCancellation(cancellationToken) {
				self.fetchArticlesMatchingWithArticleIDsOrdered(searchString, articleIDs: articleIDs, database)
			}
			DispatchQueue.main.async {
				completion(articles)
			}
		}
	}

	func fetchArticleSearchMatchesOrderedAsync(_ searchString: String, _ feedIDs: Set<String>, cancellationToken: SQLiteCancellationToken? = nil, _ completion: @escaping @Sendable ([ArticleSearchMatch]) -> Void) {
		queue.runInDatabase { database in
			let matches = database.withProgressCancellation(cancellationToken) {
				self.fetchArticleSearchMatchesOrdered(searchString, feedIDs: feedIDs, database)
			}
			DispatchQueue.main.async {
				completion(matches)
			}
		}
	}

	func fetchArticleSearchMatchesWithArticleIDsOrderedAsync(_ searchString: String, _ articleIDs: Set<String>, cancellationToken: SQLiteCancellationToken? = nil, _ completion: @escaping @Sendable ([ArticleSearchMatch]) -> Void) {
		queue.runInDatabase { database in
			let matches = database.withProgressCancellation(cancellationToken) {
				self.fetchArticleSearchMatchesWithArticleIDsOrdered(searchString, articleIDs: articleIDs, database)
			}
			DispatchQueue.main.async {
				completion(matches)
			}
		}
	}

	// MARK: - Fetching Articles for Indexer

	func fetchArticleSearchInfos(_ articleIDs: Set<String>, in database: FMDatabase) -> Set<ArticleSearchInfo>? {
		guard let filter = SQLiteIDList.clause(column: "works.workID", strings: articleIDs) else {
			return Set<ArticleSearchInfo>()
		}
		let query = "select works.workID as articleID, works.title, workContent.contentHTML, works.contentText, works.summary, works.searchRowID, works.authors from works left join workContent on workContent.workID = works.workID where \(filter.sql);"

		if let resultSet = database.executeQuery(query, withArgumentsIn: [filter.parameter]) {
			return resultSet.mapToSet { (row) -> ArticleSearchInfo? in
				let articleID = row.swiftString(forColumn: DatabaseKey.articleID)!
				let title = row.swiftString(forColumn: DatabaseKey.title)
				// contentHTML is stored compressed -- this query reads the
				// raw articles table directly rather than going through Article, so
				// it needs its own decompress call rather than inheriting Article's.
				let contentHTML = ContentHTMLCompression.decompressAny(row.object(forColumnName: DatabaseKey.contentHTML))
				let contentText = row.swiftString(forColumn: DatabaseKey.contentText)
				let summary = row.swiftString(forColumn: DatabaseKey.summary)
				let authorsNames = Self.authorsNames(from: row)

				let searchRowIDObject = row.object(forColumnName: DatabaseKey.searchRowID)
				var searchRowID: Int?
				if searchRowIDObject != nil && !(searchRowIDObject is NSNull) {
					searchRowID = Int(row.longLongInt(forColumn: DatabaseKey.searchRowID))
				}

				return ArticleSearchInfo(articleID: articleID, title: title, contentHTML: contentHTML, contentText: contentText, summary: summary, authorsNames: authorsNames, searchRowID: searchRowID)
			}
		}
		return nil
	}

	private static func authorsNames(from row: FMResultSet) -> String? {
		guard let json = row.swiftString(forColumn: DatabaseKey.authors), !json.isEmpty, let data = json.data(using: .utf8) else {
			return nil
		}
		guard let authors = Author.authorsWithJSON(data) else {
			return nil
		}
		let names = authors.compactMap { $0.name }
		if names.isEmpty {
			return nil
		}
		return names.joined(separator: " ")
	}

	// MARK: - Updating and Deleting

	func update(_ parsedItems: Set<ParsedItem>, _ feedID: String, _ deleteOlder: Bool, _ completion: @escaping UpdateArticlesCompletionBlock) {
		precondition(retentionStyle == .feedBased)
		if parsedItems.isEmpty {
			callUpdateArticlesCompletionBlock(nil, nil, nil, completion)
			return
		}

		// 1. Ensure statuses for all the incoming articles.
		// 2. Create incoming articles with parsedItems.
		// 3. [Deleted - this step is no longer needed]
		// 4. Fetch all articles for the feed.
		// 5. Create array of Articles not in database and save them.
		// 6. Create array of updated Articles and save what’s changed.
		// 7. Call back with new and updated Articles.
		// 8. Delete Articles in database no longer present in the feed.
		// 9. Update search index.

		self.queue.runInTransaction { database in

			let articleIDs = parsedItems.articleIDs(feedID: feedID)

			// Diagnostic: `articleIDs` is a Set<String> built from parsedItems'
			// computed `articleID` (calculatedArticleID(feedID:uniqueID:)). If two
			// different incoming items hash to the same articleID -- e.g. an
			// upstream feed emitting one shared guid for what should be several
			// distinct items -- they silently collapse into one entry right here,
			// before anything else in this function has a chance to notice. Once
			// that happens, nothing downstream can tell one work was dropped: it
			// never reaches `incomingArticles`, so it's not "not new" or "not
			// updated," it's just absent. Logging the raw-vs-distinct count at the
			// point of collapse is the only place that catches it.
			if parsedItems.count != articleIDs.count {
				Self.logger.warning("ArticlesTable: update(feedID:\(feedID, privacy: .public)) articleID collision -- \(parsedItems.count, privacy: .public) incoming parsedItems collapsed to \(articleIDs.count, privacy: .public) distinct articleIDs (\(parsedItems.count - articleIDs.count, privacy: .public) lost here)")
			}

			// Phase 6: for any incoming article whose bookKey already has a
			// BookReadState row -- a re-subscribe, or the same book turning up in
			// a second collection feed -- seed the new article's status from that
			// row instead of the unread-on-import default below.
			//
			// Starred/loved are seeded the same way, from BookStarredState /
			// BookLovedState, below (after status creation, since
			// ensureStatusesForArticleIDs only takes a read flag -- starred/loved
			// default false on the newly-created row and get corrected
			// afterward for whichever articleIDs need it true).
			var bookKeysByArticleID = [String: String]()
			for parsedItem in parsedItems {
				bookKeysByArticleID[parsedItem.articleID(feedID: feedID)] = parsedItem.bookKey
			}
			let bookStateByBookKey = self.bookStateTable.state(for: Set(bookKeysByArticleID.values), database)

			// Read override: previously detected via "does a bookReadState row
			// exist at all," which only worked because that table was written
			// exclusively by explicit read/unread toggles. Now that read/
			// starred/loved/scrollPosition share one row, a row's mere
			// presence no longer implies read was ever explicitly set (it
			// might exist only because of a starred/loved/scroll write). The
			// distinction this originally existed for -- explicit history vs.
			// the old age-based default -- is moot anyway: every non-override
			// article already defaults to unread regardless of age (see
			// above), so only the "explicitly read" case needs to be pulled
			// out at all; everything else is unread either way.
			let readOverrideArticleIDs = Set(bookKeysByArticleID.compactMap { articleID, bookKey in
				bookStateByBookKey[bookKey]?.read == true ? articleID : nil
			})

			let remainingArticleIDs = articleIDs.subtracting(readOverrideArticleIDs)

			// All newly-arrived articles default to unread regardless of
			// datePublished. Previously this split by age (~6 months) and
			// created older items with read=true, on the theory that a
			// long-stale post is unlikely to be something the person wants
			// to see as new -- but that meant genuinely new arrivals whose
			// datePublished happened to be old (e.g. backlog/collection
			// imports) silently never appeared in the unread timeline, even
			// though every row was correctly persisted to the articles
			// table. Every remaining article ID is now treated as recent.
			let recentArticleIDs = remainingArticleIDs

			var (statusesDictionary, _) = self.statusesTable.ensureStatusesForArticleIDs(recentArticleIDs, false, database) // 1a
			let (readOverrideStatuses, _) = self.statusesTable.ensureStatusesForArticleIDs(readOverrideArticleIDs, true, database)
			statusesDictionary.merge(readOverrideStatuses) { current, _ in current }

			// Starred/loved overrides: every article just created (recentArticleIDs
			// union readOverrideArticleIDs, i.e. all of articleIDs) got a fresh statuses
			// row defaulting starred/loved to false; flip it true here for any
			// articleID whose bookKey already has starred/loved set true.
			// Unlike read/unread, there's no "unstarred override" branch needed --
			// false is already the row's default, so only the true set needs a
			// write.
			let starredOverrideArticleIDs = Set(bookKeysByArticleID.compactMap { articleID, bookKey in
				bookStateByBookKey[bookKey]?.starred == true ? articleID : nil
			})
			if !starredOverrideArticleIDs.isEmpty {
				_ = self.statusesTable.mark(starredOverrideArticleIDs, .starred, true, database)
			}

			let lovedOverrideArticleIDs = Set(bookKeysByArticleID.compactMap { articleID, bookKey in
				bookStateByBookKey[bookKey]?.loved == true ? articleID : nil
			})
			if !lovedOverrideArticleIDs.isEmpty {
				_ = self.statusesTable.mark(lovedOverrideArticleIDs, .loved, true, database)
			}

			// readingProgress override: same idea as starred/loved above, but
			// keyed off a per-articleID Double rather than a shared true/false
			// flag, since a re-subscribed or newly-collection-imported copy of a
			// book the reader already has progress on shouldn't reset to nil.
			let readingProgressOverrides: [String: Double] = bookKeysByArticleID.reduce(into: [:]) { result, pair in
				let (articleID, bookKey) = pair
				if let progress = bookStateByBookKey[bookKey]?.readingProgress {
					result[articleID] = progress
				}
			}
			for (articleID, progress) in readingProgressOverrides {
				self.statusesTable.saveReadingProgress(progress, articleID: articleID, database)
			}

			assert(statusesDictionary.count == articleIDs.count)

			// Diagnostic: the assert above is compiled out in Release builds, so
			// a partition bug that drops an articleID before it reaches
			// ensureStatusesForArticleIDs would otherwise vanish silently --
			// the row still lands in `articles` but never gets a matching
			// `statuses` row, and the natural join in fetchArticlesWithWhereClause
			// then join-away that row from every fetch with no error anywhere.
			// Log the exact missing articleIDs so a production refresh of an
			// affected feed points straight back to the partition logic.
			if statusesDictionary.count != articleIDs.count {
				let missing = articleIDs.subtracting(statusesDictionary.keys)
				Self.logger.warning("ArticlesTable: update(feedID:\(feedID, privacy: .public)) missing statuses for \(missing.count, privacy: .public) articleIDs: \(missing.sorted().joined(separator: ","), privacy: .public)")
			}

			let incomingArticles = Article.articlesWithParsedItems(parsedItems, feedID, self.accountID, statusesDictionary) // 2
			if incomingArticles.isEmpty {
				self.callUpdateArticlesCompletionBlock(nil, nil, nil, completion)
				return
			}

			// Diagnostic: `articlesWithParsedItems` maps each parsedItem to an
			// Article keyed by the same articleID computed above -- if it builds a
			// Dictionary/Set internally, a second collision point exists here even
			// when `articleIDs.count` above matched `parsedItems.count`, e.g. two
			// items with distinct articleIDs that both resolve to the same
			// Article.articleID via a different code path. Comparing against
			// `articleIDs.count` (not `parsedItems.count`) isolates this stage.
            if incomingArticles.count != articleIDs.count {
                Self.logger.warning("ArticlesTable: update(feedID:\(feedID, privacy: .public)) incomingArticles.count (\(incomingArticles.count, privacy: .public)) != distinct articleIDs.count (\(articleIDs.count, privacy: .public)) -- \(articleIDs.count - incomingArticles.count, privacy: .public) lost building Article values")
            }

			let fetchedArticles = self.fetchArticlesForFeedID(feedID, database) // 4
			let globalExistingDictionary = self.fetchArticles(articleIDs: articleIDs, database).dictionary()

			let newArticles = self.findAndSaveNewArticles(incomingArticles, globalExistingDictionary, database) // 5
			let updatedArticles = self.findAndSaveUpdatedArticles(incomingArticles, globalExistingDictionary, database) // 6

			if !feedID.isEmpty {
				let membershipNow = Date()
				for article in incomingArticles {
					database.executeUpdate(
						"INSERT OR IGNORE INTO shelfMemberships (feedID, workID, dateAdded, sourceUniqueID, isAmbrosiaSource) VALUES (?, ?, ?, ?, ?);",
						withArgumentsIn: [feedID, article.articleID, membershipNow, article.uniqueID, article.isAmbrosiaItem]
					)
				}
			}

			// Articles to delete are 1) not starred, not loved, and 2) shelfMemberships.dateAdded older than 30 days and 3) no longer in feed.
			var pruneWhereClause = "feedID = ? AND dateAdded < ? AND workID NOT IN (SELECT workID FROM workState WHERE starred = 1 OR loved = 1)"
			let cutoffDate = Date().bySubtracting(days: 30)
			var pruneParameters: [Any] = [feedID, cutoffDate]
			if let incomingFilter = SQLiteIDList.clause(column: "workID", strings: articleIDs) {
				pruneWhereClause.append(" AND NOT (\(incomingFilter.sql))")
				pruneParameters.append(incomingFilter.parameter)
			}

			var articleIDsToDelete = Set<String>()
			if deleteOlder, let resultSet = database.executeQuery("SELECT workID FROM shelfMemberships WHERE \(pruneWhereClause);", withArgumentsIn: pruneParameters) {
				articleIDsToDelete = resultSet.mapToSet { $0.swiftString(forColumnIndex: 0) }
			}
			let articlesToDelete = fetchedArticles.filter { articleIDsToDelete.contains($0.articleID) }

			// Diagnostic: full reconciliation for this feed's update, logged once
			// per call regardless of outcome, so a "some works missing" report can
			// be checked against exact numbers instead of reconstructed from
			// separate log lines scattered across the transaction. `unchanged`
			// is incoming articles that matched an existing row with no detected
			// diff (neither new nor updated) -- previously invisible; now counted
			// explicitly so it can't be mistaken for "lost."
			let newCount = newArticles?.count ?? 0
			let updatedCount = updatedArticles?.count ?? 0
			let matchedExistingCount = incomingArticles.filter { globalExistingDictionary[$0.articleID] != nil }.count
			let unchangedCount = matchedExistingCount - updatedCount
			let unaccountedCount = incomingArticles.count - newCount - matchedExistingCount
			Self.logger.info("ArticlesTable: update(feedID:\(feedID, privacy: .public)) incoming=\(incomingArticles.count, privacy: .public) existingBeforeUpdate=\(fetchedArticles.count, privacy: .public) new=\(newCount, privacy: .public) updated=\(updatedCount, privacy: .public) unchanged=\(unchangedCount, privacy: .public) toDelete=\(articleIDsToDelete.count, privacy: .public) unaccounted=\(unaccountedCount, privacy: .public)")
			if unaccountedCount != 0 {
				Self.logger.warning("ArticlesTable: update(feedID:\(feedID, privacy: .public)) unaccounted != 0 -- \(unaccountedCount, privacy: .public) incoming articles were neither classified as new nor matched to an existing row")
			}

			self.callUpdateArticlesCompletionBlock(newArticles, updatedArticles, articlesToDelete, completion) // 7

			self.addArticlesToCache(newArticles)

			// 8. Remove shelf memberships no longer in feed (set-based prune).
			if deleteOlder && !articleIDsToDelete.isEmpty {
				Self.logger.info("ArticlesTable: update(feedID:\(feedID, privacy: .public)) deleting \(articleIDsToDelete.count, privacy: .public) memberships: \(articleIDsToDelete.sorted().joined(separator: ","), privacy: .public)")
				database.executeUpdate("DELETE FROM shelfMemberships WHERE \(pruneWhereClause);", withArgumentsIn: pruneParameters)
				self.removeArticleIDsFromCache(articleIDsToDelete)
			}

			// 9. Update search index.
			if let newArticles = newArticles {
				self.searchTable.indexNewArticles(newArticles, database)
			}
			if let updatedArticles = updatedArticles {
				self.searchTable.indexUpdatedArticles(updatedArticles, database)
			}

			// Diagnostic: authoritative persisted count for this feed, read back
			// from the database after every write in this transaction has been
			// issued -- the one number that can't drift from what actually landed
			// on disk, to compare directly against the feed's own `mergedItems`
			// total logged by LocalAccountRefresher.
			#if DEBUG
			if let countResultSet = database.executeQuery("SELECT COUNT(*) FROM shelfMemberships WHERE feedID = ?", withArgumentsIn: [feedID]) {
				if countResultSet.next() {
					let persistedCount = countResultSet.long(forColumnIndex: 0)
					Self.logger.info("ArticlesTable: update(feedID:\(feedID, privacy: .public)) persistedCountAfterUpdate=\(persistedCount, privacy: .public)")
				}
				countResultSet.close()
			}

			if let rowIDResultSet = database.executeQuery("SELECT rowid FROM shelfMemberships WHERE feedID = ?", withArgumentsIn: [feedID]) {
				var rowIDScanCount = 0
				while rowIDResultSet.next() {
					rowIDScanCount += 1
				}
				rowIDResultSet.close()
				Self.logger.info("ArticlesTable: update(feedID:\(feedID, privacy: .public)) rowIDScanCountAfterUpdate=\(rowIDScanCount, privacy: .public)")
			}
			#endif
		}
	}

	public func delete(articleIDs: Set<String>, completion: DatabaseCompletionBlock?) {
		self.queue.runInTransaction { database in
			self.removeArticles(articleIDs, database)
			DispatchQueue.main.async {
				completion?()
			}
		}
	}

	/// Drops the FTS5 `search` rows for every work matching `whereClause` and
	/// nulls `works.searchRowID`, so `indexUnindexedArticles()` re-indexes them
	/// from whatever content they hold afterward. Must run inside the caller's
	/// transaction and BEFORE the content update: `whereClause` may depend on
	/// the columns that update clears. Callers schedule
	/// `indexUnindexedArticles()` on the main queue after the transaction.
	private func invalidateSearchIndex(whereClause: String, arguments: [any Sendable], database: FMDatabase) {
		if Self.searchTableExists(in: database) {
			database.executeUpdate(
				"DELETE FROM search WHERE rowid IN (SELECT searchRowID FROM works WHERE searchRowID IS NOT NULL AND (\(whereClause)));",
				withArgumentsIn: arguments
			)
		}
		database.executeUpdate(
			"UPDATE works SET searchRowID = NULL WHERE \(whereClause);",
			withArgumentsIn: arguments
		)
	}

	/// Clears an article's content while leaving its row -- and every other
	/// column (title, tags, status, bookKey, Ambrosia metadata) -- intact.
	/// This is the Manage Storage screen's "Clear Content" action: unlike
	/// `delete(articleIDs:completion:)`, which does a hard row delete and
	/// loses the article's metadata entirely, this targets only the
	/// content-bearing columns.
	///
	/// pendingUpdateContentHTML/pendingUpdateDetectedAt/
	/// wordCountRegressionFlaggedAt/ao3ConfirmedMissingAt are nulled in the
	/// same operation: a staged pending-update diff has nothing left to be
	/// relative to once contentHTML is gone, and leaving
	/// wordCountRegressionFlaggedAt or ao3ConfirmedMissingAt set would
	/// permanently block AO3ChapterFetcher's isStale check from ever
	/// refetching this article -- silently locking a content-cleared row
	/// out of ever being repopulated.
	///
	/// No dictionary+multi-articleID (IN-clause) update helper exists in
	/// RSDatabase today -- only single-column-multi-row
	/// (updateRowsWithValue(_:valueKey:whereKey:matches:)) and
	/// multi-column-single-row (updateRowsWithDictionary(_:whereKey:matches:)).
	/// This runs one multi-column UPDATE per articleID inside a single
	/// transaction rather than adding new low-level plumbing for what's a
	/// user-initiated, batch-sized (not library-sized) operation.
	public func clearContentHTML(articleIDs: Set<String>, completion: DatabaseCompletionBlock?) {
		self.queue.runInTransaction { database in
			if !articleIDs.isEmpty, let filter = SQLiteIDList.clause(column: DatabaseKey.workID, strings: articleIDs) {
				self.invalidateSearchIndex(whereClause: filter.sql, arguments: [filter.parameter], database: database)
			}
			self.deleteWorkContent(forWorkIDs: articleIDs, in: database)
			let clearedColumns: DatabaseDictionary = [
				DatabaseKey.contentText: NSNull(),
				DatabaseKey.pendingUpdateDetectedAt: NSNull(),
				DatabaseKey.wordCountRegressionFlaggedAt: NSNull(),
				DatabaseKey.ao3ConfirmedMissingAt: NSNull()
			]
			for articleID in articleIDs {
				self.updateRowsWithDictionary(clearedColumns, whereKey: DatabaseKey.workID, matches: articleID, database: database)
			}
			self.removeArticleIDsFromCache(articleIDs)
			DispatchQueue.main.async {
				if !articleIDs.isEmpty {
					self.indexUnindexedArticles()
				}
				completion?()
			}
		}
	}

	// MARK: - Unread Counts

	func fetchUnreadCounts(_ feedIDs: Set<String>, _ completion: @escaping UnreadCountDictionaryCompletionBlock) {
		if feedIDs.isEmpty {
			completion(UnreadCountDictionary())
			return
		}

		queue.runInDatabase { database in
			guard let filter = SQLiteIDList.clause(column: "shelfMemberships.feedID", strings: feedIDs) else {
				DispatchQueue.main.async { completion(UnreadCountDictionary()) }
				return
			}
			let sql = "select shelfMemberships.feedID, count(*) from shelfMemberships inner join works on works.workID = shelfMemberships.workID inner join workState on workState.workID = works.workID where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(filter.sql) and workState.read=0 group by shelfMemberships.feedID;"

			guard let resultSet = database.executeQuery(sql, withArgumentsIn: [filter.parameter]) else {
				DispatchQueue.main.async {
					completion(UnreadCountDictionary())
				}
				return
			}
			defer {
				resultSet.close()
			}

			var unreadCountDictionary = UnreadCountDictionary()
			while resultSet.next() {
				let unreadCount = resultSet.long(forColumnIndex: 1)
				if let feedID = resultSet.swiftString(forColumnIndex: 0) {
					unreadCountDictionary[feedID] = unreadCount
				}
			}

			DispatchQueue.main.async {
				completion(unreadCountDictionary)
			}
		}
	}

	func fetchUnreadCount(_ feedIDs: Set<String>, _ since: Date, _ completion: @escaping SingleUnreadCountCompletionBlock) {
		// Get unread count for Recently Added, for instance. Uses dateArrived
		// specifically (not datePublished) -- this answers "added to the
		// library since," not "published since," which is what the old
		// Today smart feed asked and doesn't apply to a book collection.
		guard let filter = SQLiteIDList.clause(column: "shelfMemberships.feedID", strings: feedIDs) else {
			completion(0)
			return
		}

		queue.runInDatabase { database in
			let sql = "select count(distinct works.workID) from shelfMemberships inner join works on works.workID = shelfMemberships.workID inner join workState on workState.workID = works.workID where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(filter.sql) and shelfMemberships.dateAdded > ? and workState.read=0;"
			let unreadCount = self.numberWithSQLAndParameters(sql, [filter.parameter, since], in: database)

			DispatchQueue.main.async {
				completion(unreadCount)
			}
		}
	}

	func fetchStarredAndUnreadCount(_ feedIDs: Set<String>, _ completion: @escaping SingleUnreadCountCompletionBlock) {
		guard let filter = SQLiteIDList.clause(column: "shelfMemberships.feedID", strings: feedIDs) else {
			completion(0)
			return
		}

		queue.runInDatabase { database in
			let sql = "select count(distinct works.workID) from shelfMemberships inner join works on works.workID = shelfMemberships.workID inner join workState on workState.workID = works.workID where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(filter.sql) and workState.read=0 and workState.starred=1;"
			let unreadCount = self.numberWithSQLAndParameters(sql, [filter.parameter], in: database)

			DispatchQueue.main.async {
				completion(unreadCount)
			}
		}
	}

	func fetchLovedAndUnreadCount(_ feedIDs: Set<String>, _ completion: @escaping SingleUnreadCountCompletionBlock) {
		guard let filter = SQLiteIDList.clause(column: "shelfMemberships.feedID", strings: feedIDs) else {
			completion(0)
			return
		}

		queue.runInDatabase { database in
			let sql = "select count(distinct works.workID) from shelfMemberships inner join works on works.workID = shelfMemberships.workID inner join workState on workState.workID = works.workID where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(filter.sql) and workState.read=0 and workState.loved=1;"
			let unreadCount = self.numberWithSQLAndParameters(sql, [filter.parameter], in: database)

			DispatchQueue.main.async {
				completion(unreadCount)
			}
		}
	}

	func fetchArticlesCountSince(_ feedIDs: Set<String>, _ cutoffDate: Date, _ completion: @escaping SingleUnreadCountCompletionBlock) {
		// Total count (read and unread) added to the library since a cutoff
		// date -- Recently Added's count, for instance.
		guard let filter = SQLiteIDList.clause(column: "shelfMemberships.feedID", strings: feedIDs) else {
			completion(0)
			return
		}

		queue.runInDatabase { database in
			let sql = "select count(distinct works.workID) from shelfMemberships inner join works on works.workID = shelfMemberships.workID inner join workState on workState.workID = works.workID where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(filter.sql) and shelfMemberships.dateAdded > ?;"
			let count = self.numberWithSQLAndParameters(sql, [filter.parameter, cutoffDate], in: database)

			DispatchQueue.main.async {
				completion(count)
			}
		}
	}

	func fetchStarredArticlesCountAsync(_ feedIDs: Set<String>, _ completion: @escaping SingleUnreadCountCompletionBlock) {
		guard let filter = SQLiteIDList.clause(column: "shelfMemberships.feedID", strings: feedIDs) else {
			completion(0)
			return
		}

		queue.runInDatabase { database in
			let sql = "select count(distinct works.workID) from shelfMemberships inner join works on works.workID = shelfMemberships.workID inner join workState on workState.workID = works.workID where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(filter.sql) and workState.starred=1;"
			let count = self.numberWithSQLAndParameters(sql, [filter.parameter], in: database)

			DispatchQueue.main.async {
				completion(count)
			}
		}
	}

	func fetchLovedArticlesCountAsync(_ feedIDs: Set<String>, _ completion: @escaping SingleUnreadCountCompletionBlock) {
		guard let filter = SQLiteIDList.clause(column: "shelfMemberships.feedID", strings: feedIDs) else {
			completion(0)
			return
		}

		queue.runInDatabase { database in
			let sql = "select count(distinct works.workID) from shelfMemberships inner join works on works.workID = shelfMemberships.workID inner join workState on workState.workID = works.workID where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(filter.sql) and workState.loved=1;"
			let count = self.numberWithSQLAndParameters(sql, [filter.parameter], in: database)

			DispatchQueue.main.async {
				completion(count)
			}
		}
	}

	func fetchReadArticlesCountAsync(_ feedIDs: Set<String>, _ completion: @escaping SingleUnreadCountCompletionBlock) {
		guard let filter = SQLiteIDList.clause(column: "shelfMemberships.feedID", strings: feedIDs) else {
			completion(0)
			return
		}

		queue.runInDatabase { database in
			let sql = "select count(distinct works.workID) from shelfMemberships inner join works on works.workID = shelfMemberships.workID inner join workState on workState.workID = works.workID where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(filter.sql) and workState.read=1;"
			let count = self.numberWithSQLAndParameters(sql, [filter.parameter], in: database)

			DispatchQueue.main.async {
				completion(count)
			}
		}
	}

	// MARK: - Statuses

	func fetchUnreadArticleIDsAsync(_ completion: @escaping ArticleIDsCompletionBlock) {
		statusesTable.fetchArticleIDsAsync(.read, false, completion)
	}

	func fetchStarredArticleIDsAsync(_ completion: @escaping ArticleIDsCompletionBlock) {
		statusesTable.fetchArticleIDsAsync(.starred, true, completion)
	}

	func fetchLovedArticleIDsAsync(_ completion: @escaping ArticleIDsCompletionBlock) {
		statusesTable.fetchArticleIDsAsync(.loved, true, completion)
	}

	func fetchStarredArticleIDs() -> Set<String> {
		statusesTable.fetchStarredArticleIDs()
	}

	func fetchLovedArticleIDs() -> Set<String> {
		statusesTable.fetchLovedArticleIDs()
	}

	func fetchArticleIDsForStatusesWithoutArticlesNewerThanCutoffDate(_ completion: @escaping ArticleIDsCompletionBlock) {
		statusesTable.fetchArticleIDsForStatusesWithoutArticlesNewerThan(articleCutoffDate, completion)
	}

	func mark(_ articleIDs: Set<String>, _ statusKey: ArticleStatus.Key, _ flag: Bool, _ completion: @escaping ArticleIDsCompletionBlock) {
		queue.runInTransaction { database in
			var changedArticleIDs = self.statusesTable.mark(articleIDs, statusKey, flag, database)

			// Phase 6 (read) / nectarfixes #3 (starred, loved): write through to
			// the book-level state table on every read/unread, starred/unstarred,
			// or loved/unloved toggle, so the book-level store stays in sync with
			// whatever the user just did, regardless of which (feed, guid) pair
			// they did it through -- and propagate the same flag live to every
			// other articleID sharing that bookKey, so any other feed's copy of
			// the same book updates immediately, without waiting for that copy's
			// next import/refresh.
			//
			// This function's return value is what account.updateStatusesAsync
			// forwards into the .StatusesDidChange notification's articleIDs
			// payload, so folding sibling IDs into changedArticleIDs is what
			// makes already-visible timelines/article views for the sibling
			// copies repaint live -- no separate notification plumbing needed.
			if [.read, .starred, .loved].contains(statusKey), !changedArticleIDs.isEmpty {
				let bookKeys = self.bookKeysForArticleIDs(changedArticleIDs, database)
				if !bookKeys.isEmpty {
					switch statusKey {
					case .read:
						self.bookStateTable.setRead(flag, bookKeys: bookKeys, database)
					case .starred:
						self.bookStateTable.setStarred(flag, bookKeys: bookKeys, database)
					case .loved:
						self.bookStateTable.setLoved(flag, bookKeys: bookKeys, database)
					}

					let siblingArticleIDs = self.articleIDsForBookKeys(bookKeys, excluding: changedArticleIDs, database)
					if !siblingArticleIDs.isEmpty {
						let siblingChangedArticleIDs = self.statusesTable.mark(siblingArticleIDs, statusKey, flag, database)
						changedArticleIDs.formUnion(siblingChangedArticleIDs)
					}
				}
			}

			DispatchQueue.main.async {
				completion(changedArticleIDs)
			}
		}
	}

	/// bookKey values for a set of articleIDs. Small helper for the write-through
	/// in `mark(_:_:_:_:)` above -- StatusesTable has no access to `bookKey`,
	/// since that column lives on `articles`, not `statuses`.
	// Not private, per the same file-scoped-`private` reasoning as the
	// stored properties above: called from Statuses (this file),
	// Scroll position, Last opened, and Reading progress, which move to
	// their own files below.
	func bookKeysForArticleIDs(_ articleIDs: Set<String>, _ database: FMDatabase) -> Set<String> {
		guard let filter = SQLiteIDList.clause(column: "workID", strings: articleIDs),
		      let resultSet = database.executeQuery("select bookKey, uniqueID from works where \(filter.sql);", withArgumentsIn: [filter.parameter]) else {
			return []
		}
		var bookKeys = Set<String>()
		while resultSet.next() {
			if let bookKey = resultSet.swiftString(forColumn: DatabaseKey.bookKey), !bookKey.isEmpty {
				bookKeys.insert(bookKey)
			} else if let uniqueID = resultSet.swiftString(forColumn: DatabaseKey.uniqueID) {
				// Pre-migration row with no bookKey persisted yet -- same fallback
				// Article.init uses (bookKey ?? uniqueID).
				bookKeys.insert(uniqueID)
			}
		}
		resultSet.close()
		return bookKeys
	}

	/// The reverse of bookKeysForArticleIDs above: every articleID whose
	/// bookKey (or, for pre-migration rows with no bookKey, whose uniqueID
	/// used as the bookKey fallback -- see bookKeysForArticleIDs) is in the
	/// given set, excluding articleIDs already known-changed. Used by
	/// `mark(_:_:_:_:)` to find every other copy of "the same book" so a
	/// starred/loved/read toggle on one copy can be live-propagated to the
	/// rest, not just persisted to the book-level state table for the next
	/// import to pick up.
	// Not private -- see bookKeysForArticleIDs above.
	func articleIDsForBookKeys(_ bookKeys: Set<String>, excluding: Set<String>, _ database: FMDatabase) -> Set<String> {
		guard let bookKeyFilter = SQLiteIDList.clause(column: DatabaseKey.bookKey, strings: bookKeys),
		      let uniqueIDFilter = SQLiteIDList.clause(column: DatabaseKey.uniqueID, strings: bookKeys) else {
			return []
		}

		var articleIDs = Set<String>()

		if let resultSet = database.executeQuery("select workID as articleID from works where \(bookKeyFilter.sql);", withArgumentsIn: [bookKeyFilter.parameter]) {
			while resultSet.next() {
				if let articleID = resultSet.swiftString(forColumn: DatabaseKey.articleID) {
					articleIDs.insert(articleID)
				}
			}
			resultSet.close()
		}

		// Pre-migration fallback: rows with no bookKey use uniqueID in its
		// place (see bookKeysForArticleIDs). These rows won't match the
		// bookKey lookup above, so also match on uniqueID.
		if let resultSet = database.executeQuery("select workID as articleID, bookKey from works where \(uniqueIDFilter.sql);", withArgumentsIn: [uniqueIDFilter.parameter]) {
			while resultSet.next() {
				if let articleID = resultSet.swiftString(forColumn: DatabaseKey.articleID),
				   let bookKey = resultSet.swiftString(forColumn: DatabaseKey.bookKey), bookKey.isEmpty {
					articleIDs.insert(articleID)
				}
			}
			resultSet.close()
		}

		return articleIDs.subtracting(excluding)
	}

	func markAndFetchNew(_ articleIDs: Set<String>, _ statusKey: ArticleStatus.Key, _ flag: Bool, _ completion: @escaping ArticleIDsCompletionBlock) {
		queue.runInTransaction { database in
			let newStatusIDs = self.statusesTable.markAndFetchNew(articleIDs, statusKey, flag, database)
			DispatchQueue.main.async {
				completion(newStatusIDs)
			}
		}
	}

	func createStatusesIfNeeded(_ articleIDs: Set<String>, _ completion: @escaping DatabaseCompletionBlock) {
		guard !articleIDs.isEmpty else {
			completion()
			return
		}

		queue.runInTransaction { database in
			self.statusesTable.ensureStatusesForArticleIDs(articleIDs, true, database)
			DispatchQueue.main.async {
				completion()
			}
		}
	}

	// MARK: - Scroll position (Phase 2 / nectarfixes #3: bookKey-keyed, not articleID-keyed)
	//
	// Primary storage is bookStateTable, keyed by bookKey (falling back to
	// uniqueID via bookKeysForArticleIDs' existing convention -- see there),
	// so scroll position survives feed deletion/re-subscription and is shared
	// across every feed's copy of the same book, same as read/starred/loved.
	//
	// statusesTable.scrollPosition is a fallback for two distinct cases, not
	// one: (1) the articleID doesn't resolve to any bookKey at all -- rare,
	// since bookKeysForArticleIDs falls back to uniqueID -- and (2) a bookKey
	// resolves but bookStateTable has no row for it yet, which is reachable
	// whenever a position was saved before that book's row existed (see
	// saveScrollPosition below) and the book hasn't been re-opened since to
	// create one. fetchScrollPosition below must check for a missing row, not
	// just fall through on case (1) -- see its own comment. A statuses
	// fallback row is deleted along with the rest of the article/statuses
	// data on feed deletion, which is acceptable -- there's no book-level
	// identity to preserve it under.

	func saveScrollPosition(_ scrollPosition: Double, articleID: String, _ completion: @escaping DatabaseCompletionBlock) {
		queue.runInTransaction { database in
			if let bookKey = self.bookKeysForArticleIDs([articleID], database).first {
				self.bookStateTable.setScrollPosition(scrollPosition, bookKey: bookKey, database)
			}
			// Always write through to statuses too. bookKeysForArticleIDs
			// always resolves a bookKey (it falls back to uniqueID -- see
			// ParsedItem.bookKey's last-resort case), so the old if/else here
			// meant this line never ran in practice and statuses.scrollPosition
			// sat at its schema default forever. BackupSQLiteImportTable's
			// statuses merge (arbitrated by lastOpenedAt) depends on this
			// column holding the real value, and so does fetchScrollPosition's
			// no-bookState-row fallback above.
			//
			// Deliberately NOT propagated to sibling articleIDs sharing this
			// bookKey, unlike saveReadingProgress below -- this is this
			// method's one remaining difference from that method's shape, not
			// an oversight: fetchScrollPosition only ever reads a sibling's
			// own statuses row in the fallback (no-bookState-row) case, and in
			// that case bookStateTable.setScrollPosition just above has
			// already created the shared row every sibling's lookup will find
			// on its *next* fetch. A stale per-sibling statuses.scrollPosition
			// value is therefore only ever observed once, on read paths that
			// don't go through this table at all (e.g. BackupSQLiteImportTable's
			// per-articleID statuses merge) -- acceptable for a fallback column,
			// but worth this note existing so a future reader doesn't "fix" the
			// asymmetry by copying saveReadingProgress's sibling loop here
			// without re-deriving why it isn't needed.
			self.statusesTable.saveScrollPosition(scrollPosition, articleID: articleID, database)
			DispatchQueue.main.async {
				completion()
			}
		}
	}

	func fetchScrollPosition(articleID: String, _ completion: @escaping @Sendable (Double) -> Void) {
		queue.runInDatabase { database in
			// A resolved bookKey with no bookState row (e.g. a position saved
			// back when statuses.scrollPosition was the only store, for a book
			// never since re-opened -- see saveScrollPosition's comment) must
			// NOT be treated as "position 0": that's indistinguishable from a
			// real top-of-document position and silently drops the value still
			// sitting in statuses.scrollPosition. Only fall through to
			// statusesTable when bookStateTable has no row at all for this key,
			// not merely when its value happens to be 0.
			let scrollPosition: Double
			if let bookKey = self.bookKeysForArticleIDs([articleID], database).first,
			   let bookStatePosition = self.bookStateTable.scrollPosition(for: bookKey, database) {
				scrollPosition = bookStatePosition
			} else {
				scrollPosition = self.statusesTable.fetchScrollPosition(articleID: articleID, database)
			}
			DispatchQueue.main.async {
				completion(scrollPosition)
			}
		}
	}

	// MARK: - Pending content update (Task 8: content archival & destructive-update protection)
	//
	// A single pending-update slot on the article row ("keep both" storage
	// shape), written directly here rather than through the
	// ordinary ParsedItem/changesFrom diff path -- ParsedItem has no field
	// for it, since it only ever exists between AO3ChapterFetcher detecting
	// a likely-destructive edit and the person resolving it. articleID-
	// keyed, not bookKey-keyed like scroll position/loved/etc. above: this
	// is a per-fetch artifact of one specific article's own contentHTML,
	// not book-level read state.

	func setPendingContentUpdate(_ contentHTML: String, detectedAt: Date, articleID: String, _ completion: @escaping DatabaseCompletionBlock) {
		queue.runInTransaction { database in
			let d: DatabaseDictionary = [
				DatabaseKey.pendingUpdateDetectedAt: detectedAt
			]
			self.updateRowsWithDictionary(d, whereKey: DatabaseKey.workID, matches: articleID, database: database)
			if let compressed = ContentHTMLCompression.compress(contentHTML) {
				self.upsertPendingUpdateContentHTML(compressed, forWorkID: articleID, in: database)
			}
			self.removeArticleIDsFromCache(Set([articleID]))
			DispatchQueue.main.async {
				completion()
			}
		}
	}

	/// Resolving either promotes the pending copy to contentHTML (`accept
	/// == true`) or discards it (`accept == false`) -- both clear the
	/// pending slot back to nil/nil either way, and also clear
	/// wordCountRegressionFlaggedAt, which is what unblocks
	/// AO3FetchPolicy.isStale from treating the article as settled
	/// again.
	func resolvePendingContentUpdate(articleID: String, accept: Bool, _ completion: @escaping DatabaseCompletionBlock) {
		queue.runInTransaction { database in
			var didAcceptContent = false
			if accept, let pendingHTML = self.fetchPendingUpdateContentHTML(articleID: articleID, database) {
				self.invalidateSearchIndex(whereClause: "workID = ?", arguments: [articleID], database: database)
				self.upsertWorkContentHTML(pendingHTML, forWorkID: articleID, preserveExisting: false, in: database)
				didAcceptContent = true
			}
			self.clearPendingUpdateContentHTML(forWorkID: articleID, in: database)
			if !database.executeUpdate("update works set pendingUpdateDetectedAt = NULL, wordCountRegressionFlaggedAt = NULL where workID = ?", withArgumentsIn: [articleID]) {
				Self.logger.error("ArticlesTable: resolvePendingContentUpdate failed for articleID \(articleID, privacy: .public) -- \(database.lastErrorMessage(), privacy: .public)")
			}
			self.removeArticleIDsFromCache(Set([articleID]))
			DispatchQueue.main.async {
				if didAcceptContent {
					self.indexUnindexedArticles()
				}
				completion()
			}
		}
	}

	// MARK: - AO3 confirmed-missing
	//
	// Set once AO3ChapterFetcher.download has exhausted both anonymous and
	// authenticated retry and gotten a confirmed `.notFound` back -- see
	// AO3ChapterFetcher's own set/clear call sites for which branches
	// qualify. Checked by AO3FetchPolicy.isStale before contentHTML's
	// nil-check, same guard style as wordCountRegressionFlaggedAt above.

	func setAO3ConfirmedMissing(detectedAt: Date, articleID: String, _ completion: @escaping DatabaseCompletionBlock) {
		queue.runInTransaction { database in
			let d: DatabaseDictionary = [DatabaseKey.ao3ConfirmedMissingAt: detectedAt]
			self.updateRowsWithDictionary(d, whereKey: DatabaseKey.workID, matches: articleID, database: database)
			self.removeArticleIDsFromCache(Set([articleID]))
			DispatchQueue.main.async {
				completion()
			}
		}
	}

	func clearAO3ConfirmedMissing(articleID: String, _ completion: @escaping DatabaseCompletionBlock) {
		queue.runInTransaction { database in
			if !database.executeUpdate("update works set ao3ConfirmedMissingAt = NULL where workID = ?", withArgumentsIn: [articleID]) {
				Self.logger.error("ArticlesTable: clearAO3ConfirmedMissing failed for articleID \(articleID, privacy: .public) -- \(database.lastErrorMessage(), privacy: .public)")
			}
			self.removeArticleIDsFromCache(Set([articleID]))
			DispatchQueue.main.async {
				completion()
			}
		}
	}

	func clearWordCountRegressionFlag(articleID: String, _ completion: @escaping DatabaseCompletionBlock) {
		queue.runInTransaction { database in
			if !database.executeUpdate("update works set wordCountRegressionFlaggedAt = NULL where workID = ?", withArgumentsIn: [articleID]) {
				Self.logger.error("ArticlesTable: clearWordCountRegressionFlag failed for articleID \(articleID, privacy: .public) -- \(database.lastErrorMessage(), privacy: .public)")
			}
			self.removeArticleIDsFromCache(Set([articleID]))
			DispatchQueue.main.async {
				completion()
			}
		}
	}

	private func fetchPendingUpdateContentHTML(articleID: String, _ database: FMDatabase) -> Any? {
		guard let resultSet = database.executeQuery("select pendingUpdateContentHTML from workContent where workID = ?", withArgumentsIn: [articleID]) else {
			return nil
		}
		defer { resultSet.close() }
		guard resultSet.next() else {
			return nil
		}
		// Stays compressed here -- it's written straight back into the
		// contentHTML column, which is expected to hold the compressed
		// form (see Article's row init decompressing it on read).
		guard let object = resultSet.object(forColumnName: DatabaseKey.pendingUpdateContentHTML), !(object is NSNull) else {
			return nil
		}
		return object
	}

	// MARK: - Last opened (Last Opened smart feed)
	//
	// Not part of the boolean ArticleStatus.Key/mark(_:_:_:_:) system above --
	// this is a timestamp, not a flag, and every call is a real "this just
	// happened," not a state diff. bookState is still the bookKey-keyed source
	// of truth (shared across every copy of the same book, same as
	// read/starred/loved/scrollPosition), propagated to statuses.lastOpenedAt on
	// every sibling articleID so LastOpenedFeedDelegate's SQL can filter/order
	// on it directly, the same way loved=1 backs LovedFeedDelegate.

	func recordBookOpened(articleID: String, _ completion: @escaping DatabaseCompletionBlock) {
		queue.runInTransaction { database in
			let now = Date()
			if let bookKey = self.bookKeysForArticleIDs([articleID], database).first {
				self.bookStateTable.setLastOpenedAt(now, bookKey: bookKey, database)
				let allArticleIDs = self.articleIDsForBookKeys([bookKey], excluding: [], database)
				self.statusesTable.setLastOpenedAt(now, articleIDs: allArticleIDs, database)
			} else {
				// Pre-migration row with no resolvable bookKey: statuses is the
				// only place to record it, same fallback tier as scrollPosition.
				self.statusesTable.setLastOpenedAt(now, articleIDs: [articleID], database)
			}
			DispatchQueue.main.async {
				completion()
			}
		}
	}

	// MARK: - Kudos-on-like (Task 6)
	//
	// Unlike recordBookOpened/saveReadingProgress above, callers here already
	// have a resolved bookKey in hand (AO3FetchPolicy.workID(fromBookKey:)
	// is the gate that produces it -- these are the same nil-for-anthology
	// semantics reused, not re-derived here), so there's no articleID ->
	// bookKey resolution step and no statuses-table fallback/propagation:
	// this is bookState-only, read per-bookKey right before a kudos attempt,
	// never per-articleID.

	func kudosAttemptAsync(bookKey: String, _ completion: @escaping @Sendable ((attemptedAt: Date, authenticated: Bool)?) -> Void) {
		queue.runInDatabase { database in
			let result = self.bookStateTable.kudosAttempt(for: bookKey, database)
			DispatchQueue.main.async {
				completion(result)
			}
		}
	}

	func setKudosAttemptedAsync(bookKey: String, authenticated: Bool, _ completion: DatabaseCompletionBlock?) {
		queue.runInDatabase { database in
			self.bookStateTable.setKudosAttempted(at: Date(), authenticated: authenticated, bookKey: bookKey, database)
			DispatchQueue.main.async {
				completion?()
			}
		}
	}

	// MARK: - Annotations (highlights + notes)
	//
	// bookKey is resolved here at write time (bookKeysForArticleIDs, the
	// same helper the read/starred/loved propagation path above uses) rather
	// than trusted from whatever the caller passed in on `annotation` --
	// per Annotation.swift's doc comment, a stale/caller-supplied bookKey
	// would silently break the cross-chapter "all highlights in this book"
	// listing the moment an article's own bookKey resolution changes.

	func saveAnnotationAsync(_ annotation: Annotation, _ completion: DatabaseCompletionBlock?) {
		queue.runInTransaction { database in
			let resolvedBookKey = self.bookKeysForArticleIDs(Set([annotation.articleID]), database).first
			let resolved = Annotation(
				annotationID: annotation.annotationID,
				articleID: annotation.articleID,
				bookKey: resolvedBookKey,
				quoteExact: annotation.quoteExact,
				quotePrefix: annotation.quotePrefix,
				quoteSuffix: annotation.quoteSuffix,
				rootSelector: annotation.rootSelector,
				startOffset: annotation.startOffset,
				endOffset: annotation.endOffset,
				color: annotation.color,
				note: annotation.note,
				chapterTitle: annotation.chapterTitle,
				hasHighlight: annotation.hasHighlight,
				originalText: annotation.originalText,
				replacementText: annotation.replacementText,
				createdAt: annotation.createdAt,
				updatedAt: annotation.updatedAt,
				orphanedAt: annotation.orphanedAt,
				lastReanchoredAt: annotation.lastReanchoredAt
			)
			self.annotationsTable.save(resolved, database)
			DispatchQueue.main.async {
				completion?()
			}
		}
	}

	func deleteAnnotationAsync(annotationID: String, _ completion: DatabaseCompletionBlock?) {
		queue.runInDatabase { database in
			self.annotationsTable.deleteAnnotation(annotationID: annotationID, database)
			DispatchQueue.main.async {
				completion?()
			}
		}
	}

	func updateAnnotationNoteAsync(annotationID: String, note: String?, _ completion: DatabaseCompletionBlock?) {
		queue.runInDatabase { database in
			self.annotationsTable.updateNote(annotationID: annotationID, note: note, at: Date(), database)
			DispatchQueue.main.async {
				completion?()
			}
		}
	}

	func updateAnnotationColorAsync(annotationID: String, color: Annotation.Color, _ completion: DatabaseCompletionBlock?) {
		queue.runInDatabase { database in
			self.annotationsTable.updateColor(annotationID: annotationID, color: color, at: Date(), database)
			DispatchQueue.main.async {
				completion?()
			}
		}
	}

	func markAnnotationOrphanedAsync(annotationID: String, at date: Date, _ completion: DatabaseCompletionBlock?) {
		queue.runInDatabase { database in
			self.annotationsTable.markOrphaned(annotationID: annotationID, at: date, database)
			DispatchQueue.main.async {
				completion?()
			}
		}
	}

	func reanchorAnnotationAsync(
		annotationID: String,
		startOffset: Int,
		endOffset: Int,
		quoteExact: String,
		quotePrefix: String,
		quoteSuffix: String,
		chapterTitle: String?,
		_ completion: DatabaseCompletionBlock?
	) {
		queue.runInDatabase { database in
			self.annotationsTable.reanchor(
				annotationID: annotationID,
				startOffset: startOffset,
				endOffset: endOffset,
				quoteExact: quoteExact,
				quotePrefix: quotePrefix,
				quoteSuffix: quoteSuffix,
				chapterTitle: chapterTitle,
				at: Date(),
				database
			)
			DispatchQueue.main.async {
				completion?()
			}
		}
	}

	func setAnnotationEditFieldsAsync(
		annotationID: String,
		hasHighlight: Bool,
		originalText: String?,
		replacementText: String?,
		_ completion: DatabaseCompletionBlock?
	) {
		queue.runInDatabase { database in
			self.annotationsTable.setEditFields(
				annotationID: annotationID,
				hasHighlight: hasHighlight,
				originalText: originalText,
				replacementText: replacementText,
				at: Date(),
				database
			)
			DispatchQueue.main.async {
				completion?()
			}
		}
	}

	func fetchAnnotationsAsync(articleID: String, _ completion: @escaping @Sendable ([Annotation]) -> Void) {
		queue.runInDatabase { database in
			let annotations = self.annotationsTable.fetchAnnotations(articleID: articleID, database)
			DispatchQueue.main.async {
				completion(annotations)
			}
		}
	}

	func fetchAnnotationsAsync(bookKey: String, _ completion: @escaping @Sendable ([Annotation]) -> Void) {
		queue.runInDatabase { database in
			let annotations = self.annotationsTable.fetchAnnotations(bookKey: bookKey, database)
			DispatchQueue.main.async {
				completion(annotations)
			}
		}
	}

	func fetchAllAnnotationsAsync(_ completion: @escaping @Sendable ([Annotation]) -> Void) {
		queue.runInDatabase { database in
			let annotations = self.annotationsTable.fetchAllAnnotations(database)
			DispatchQueue.main.async {
				completion(annotations)
			}
		}
	}

	// MARK: - Reading progress (Phase A1)

	/// Writes bookState (the durable cross-feed record) and then statuses for
	/// this article and every sibling sharing its bookKey. The statuses write
	/// is not just a fallback: statuses is where the UI reads progress from
	/// (ArticleStatus.readingProgress is bulk-loaded), so the sibling loop is
	/// what makes already-open copies repaint. Contrast saveScrollPosition,
	/// whose read path is a bookKey-first point read. See book-identity.md.
	func saveReadingProgress(_ readingProgress: Double, articleID: String, _ completion: @escaping @Sendable (Set<String>) -> Void) {
		queue.runInTransaction { database in
			var changedArticleIDs: Set<String> = [articleID]
			if let bookKey = self.bookKeysForArticleIDs([articleID], database).first {
				self.bookStateTable.setReadingProgress(readingProgress, bookKey: bookKey, database)
				let siblingArticleIDs = self.articleIDsForBookKeys([bookKey], excluding: [articleID], database)
				changedArticleIDs.formUnion(siblingArticleIDs)
			}
			self.statusesTable.saveReadingProgress(readingProgress, articleIDs: changedArticleIDs, database)
			DispatchQueue.main.async {
				completion(changedArticleIDs)
			}
		}
	}

	/// Atomically persists scrollPosition (and optional readingProgress) in a single
	/// SQLite transaction to avoid two back-to-back WAL commits on every scroll settle.
	func saveScrollState(scrollPosition: Double, readingProgress: Double?, articleID: String, _ completion: @escaping @Sendable (Set<String>) -> Void) {
		queue.runInTransaction { database in
			var changedArticleIDs: Set<String> = readingProgress != nil ? [articleID] : []
			if let bookKey = self.bookKeysForArticleIDs([articleID], database).first {
				self.bookStateTable.setScrollPosition(scrollPosition, bookKey: bookKey, database)
				if let readingProgress {
					self.bookStateTable.setReadingProgress(readingProgress, bookKey: bookKey, database)
					let siblingArticleIDs = self.articleIDsForBookKeys([bookKey], excluding: [articleID], database)
					changedArticleIDs.formUnion(siblingArticleIDs)
				}
			}
			self.statusesTable.saveScrollPosition(scrollPosition, articleID: articleID, database)
			if let readingProgress {
				self.statusesTable.saveReadingProgress(readingProgress, articleIDs: changedArticleIDs, database)
			}
			DispatchQueue.main.async {
				completion(changedArticleIDs)
			}
		}
	}

	// MARK: - Indexing

	func indexUnindexedArticles() {
		let snapshot = ftsControlState.withLock { $0 }
		guard snapshot.isFTSEnabled && !snapshot.isIndexingPaused else {
			return
		}
		indexUnindexedArticles(expectedGeneration: snapshot.indexingGeneration)
	}

	private func indexUnindexedArticles(expectedGeneration: UInt64) {
		let shouldContinue = ftsControlState.withLock { state in
			state.isFTSEnabled && !state.isIndexingPaused && state.indexingGeneration == expectedGeneration
		}
		guard shouldContinue else {
			return
		}
		queue.runInDatabase { database in
			let stillActive = self.ftsControlState.withLock { state in
				state.isFTSEnabled && !state.isIndexingPaused && state.indexingGeneration == expectedGeneration
			}
			guard stillActive, Self.searchTableExists(in: database) else {
				return
			}
			let sql = "select workID as articleID from works where searchRowID is null limit 40;"
			guard let resultSet = database.executeQuery(sql, withArgumentsIn: nil) else {
				return
			}
			let articleIDs = resultSet.mapToSet { $0.swiftString(forColumn: DatabaseKey.articleID) }
			if articleIDs.isEmpty {
				return
			}
			self.searchTable.ensureIndexedArticles(articleIDs, database)

			let shouldScheduleNext = self.ftsControlState.withLock { state in
				state.isFTSEnabled && !state.isIndexingPaused && state.indexingGeneration == expectedGeneration
			}
			guard shouldScheduleNext else {
				return
			}
			DispatchQueue.main.async {
				self.indexUnindexedArticles(expectedGeneration: expectedGeneration)
			}
		}
	}

	// MARK: - Caches

	@objc func handleLowMemory(_ notification: Notification) {
		emptyCaches()
	}

	/// Clears the in-memory `Article` object cache, and -- unless
	/// `clearStatusesCache` is false -- the `ArticleStatus` cache too.
	///
	/// These two used to always clear together, but `StatusesTable`'s
	/// cache is specifically what `StatusesTable.saveReadingProgress`
	/// (and the read/starred/loved/lastOpenedAt writes alongside it)
	/// mutate in place so that `article.status.readingProgress` etc. stay
	/// synchronously correct for anyone already holding a reference to
	/// that `Article` -- see that function's own doc comment. Clearing it
	/// on every ordinary backgrounding (AccountManager.
	/// handleAppDidGoToBackground, previously always clearing both)
	/// orphaned whatever `Article` objects the timeline's collection view
	/// snapshot was still displaying: the next in-place progress mutation
	/// landed on a freshly-cached, disconnected `ArticleStatus` instance,
	/// while the timeline kept rendering the frozen pre-clear one
	/// indefinitely, since nothing re-fetches Article objects from disk
	/// on foreground or on returning to the timeline. `StatusesTable`'s
	/// own cache is also small (a handful of scalars/bools per article,
	/// not the heavier compressed-HTML content `articlesCache` can hold),
	/// so it was never a meaningful memory-pressure win to clear on
	/// ordinary backgrounding in the first place -- see
	/// `StatusesTable.emptyCaches()`'s own doc comment: its one stated
	/// reason for existing is the backup-restore merge case, not general
	/// memory hygiene. Genuine memory pressure (`handleLowMemory` above,
	/// and `AccountManager.handleLowMemory`) still clears both, via the
	/// default `true`.
	func emptyCaches(clearStatusesCache: Bool = true) {
		queue.runInDatabase { _ in
			self.articlesCache.withLock { $0.removeAll() }
			// Same queue as this closure itself runs on, so this preserves
			// FIFO ordering relative to any runInDatabaseSync fetch a caller
			// issues right after calling emptyCaches() -- see
			// StatusesTable.emptyCaches's doc comment for why this is needed
			// at all (a stale cached ArticleStatus otherwise survives a
			// backup-restore merge indefinitely).
			if clearStatusesCache {
				self.statusesTable.emptyCaches()
			}
		}
	}

	private func articleIDsWithAnnotations(_ articleIDs: [String], _ database: FMDatabase) -> Set<String> {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.articleID, strings: articleIDs) else {
			return []
		}
		let sql = "select distinct articleID from annotations where \(filter.sql);"
		guard let resultSet = database.executeQuery(sql, withArgumentsIn: [filter.parameter]) else {
			return []
		}
		return resultSet.mapToSet { $0.swiftString(forColumn: DatabaseKey.articleID) }
	}
}
