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
	let articlesCache = OSAllocatedUnfairLock(initialState: [String: Article]())

	// Not private (see the accountID comment above for why): callers outside
	// this file that write articles via raw SQL rather than this table's own
	// save methods -- AmbrosiaSQLiteImportTable's bulk ATTACH + INSERT OR
	// REPLACE import, via ArticlesDatabase.importAmbrosiaSQLiteTransfer --
	// still need to drop the now-stale cache entry for any articleID they
	// just overwrote, the same way saveUpdatedArticle does below for its
	// own direct write.
	func removeArticleIDsFromCache(_ articleIDs: Set<String>) {
		articlesCache.withLock { articlesCache in
			for articleID in articleIDs {
				articlesCache[articleID] = nil
			}
		}
	}

	// Not private -- used from every MARK region in this file (23 call
	// sites across "Self.logger"/"Self.signposter"), several of which
	// move to their own files below. Not called out explicitly in the
	// original cleanup pass's list (which only names the seven stored
	// properties and the two bookKey helpers), but the same file-scoped-
	// `private` reasoning applies here just as much.
	static let logger = Logger(subsystem: Bundle.main.bundleIdentifier!, category: "ArticlesTable")

	// SQL equivalent of Article.logicalDatePublished (Shared/Extensions/ArticleUtilities.swift):
	// the later of datePublished/dateModified, falling back to dateArrived when neither is set.
	// SQLite's multi-argument max() returns NULL if *either* argument is NULL (unlike coalesce),
	// so the outer coalesce is required -- max(datePublished, dateModified) only resolves
	// anything when both columns are non-null; the three-argument fallback chain after it
	// covers every case where at most one of the two is set. Previously this was
	// `coalesce(datePublished, dateModified, dateArrived)` at every call site below, which
	// (like logicalDatePublished's old implementation) preferred datePublished unconditionally
	// even when dateModified was later -- see database.md.
	static let logicalDatePublishedSQL = "coalesce(max(datePublished, dateModified), datePublished, dateModified, dateArrived)"
	static let signposter = OSSignposter(subsystem: Bundle.main.bundleIdentifier!, category: .pointsOfInterest)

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

	init(name: String, accountID: String, queue: DatabaseQueue, retentionStyle: ArticlesDatabase.RetentionStyle) {
		self.name = name
		self.accountID = accountID
		self.queue = queue
		self.statusesTable = StatusesTable(queue: queue)
		self.bookStateTable = BookStateTable(queue: queue)
		self.annotationsTable = AnnotationsTable(queue: queue)
		self.retentionStyle = retentionStyle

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

	func fetchArticles(articleIDs: Set<String>) -> Set<Article> {
		fetchArticles { self.fetchArticles(articleIDs: articleIDs, $0) }
	}

	func fetchArticlesAsync(articleIDs: Set<String>, _ completion: @escaping ArticleSetResultBlock) {
		return fetchArticlesAsync({ self.fetchArticles(articleIDs: articleIDs, $0) }, completion)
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
	func fetchArticles(bookKeys: Set<String>) -> Set<Article> {
		fetchArticles { self.fetchArticles(bookKeys: bookKeys, $0) }
	}

	func fetchArticlesAsync(bookKeys: Set<String>, _ completion: @escaping ArticleSetResultBlock) {
		fetchArticlesAsync({ self.fetchArticles(bookKeys: bookKeys, $0) }, completion)
	}

	func fetchArticlesAsync(ao3SeriesID: String, _ completion: @escaping ArticleSetResultBlock) {
		fetchArticlesAsync({ self.fetchArticles(ao3SeriesID: ao3SeriesID, $0) }, completion)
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
		let query = "select articleID, title, bookKey, length(contentHTML) as storedSize from articles where contentHTML is not null order by storedSize desc limit ?;"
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
			result.append(ArticleStorageInfo(articleID: articleID, title: title, bookKey: bookKey, storedContentHTMLSize: storedSize))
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
		select articles.articleID, articles.title, articles.bookKey, articles.pendingUpdateDetectedAt, articles.wordCountRegressionFlaggedAt, articles.ao3ConfirmedMissingAt, articles.isAmbrosiaItem, \
		(articles.pendingUpdateContentHTML is not null) as hasPending \
		from articles \
		inner join statuses on statuses.articleID = articles.articleID \
		where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) \
		and (articles.pendingUpdateContentHTML is not null or articles.wordCountRegressionFlaggedAt is not null or articles.ao3ConfirmedMissingAt is not null) \
		order by coalesce(articles.pendingUpdateDetectedAt, articles.wordCountRegressionFlaggedAt, articles.ao3ConfirmedMissingAt) desc \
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
		// 1. Same-(feedID, bookKey) duplicates with >1 row, joined with statuses & annotations count.
		var groupsByKey = [String: (feedID: String, bookKey: String, title: String?, rows: [LibraryCleanupDuplicateRow])]()
		var orderedKeys = [String]()
		let dupPairsSQL = """
		select feedID, bookKey from articles
		where bookKey is not null and bookKey != ''
		group by feedID, bookKey
		having count(*) > 1
		limit ?;
		"""
		if let pairRS = database.executeQuery(dupPairsSQL, withArgumentsIn: [limit]) {
			var pairs = [(feedID: String, bookKey: String)]()
			while pairRS.next() {
				if let feedID = pairRS.string(forColumn: DatabaseKey.feedID),
				   let bookKey = pairRS.string(forColumn: DatabaseKey.bookKey) {
					pairs.append((feedID, bookKey))
				}
			}
			pairRS.close()

			let rowSQL = """
			select a.articleID, a.title, s.dateArrived, s.read, s.starred, s.loved, s.readingProgress,
			       (select count(*) from annotations an where an.articleID = a.articleID) as annotationCount
			from articles a
			left join statuses s on s.articleID = a.articleID
			where a.feedID = ? and a.bookKey = ?
			order by s.dateArrived desc;
			"""
			for pair in pairs {
				let composite = "\(pair.feedID)|\(pair.bookKey)"
				var rows = [LibraryCleanupDuplicateRow]()
				var groupTitle: String?
				if let rowRS = database.executeQuery(rowSQL, withArgumentsIn: [pair.feedID, pair.bookKey]) {
					while rowRS.next() {
						guard let articleID = rowRS.string(forColumn: DatabaseKey.articleID) else { continue }
						if groupTitle == nil { groupTitle = rowRS.string(forColumn: DatabaseKey.title) }
						rows.append(LibraryCleanupDuplicateRow(
							articleID: articleID,
							dateArrived: rowRS.date(forColumn: DatabaseKey.dateArrived),
							read: rowRS.bool(forColumn: DatabaseKey.read),
							starred: rowRS.bool(forColumn: DatabaseKey.starred),
							loved: rowRS.bool(forColumn: DatabaseKey.loved),
							readingProgress: rowRS.double(forColumn: DatabaseKey.readingProgress),
							annotationCount: Int(rowRS.int(forColumn: "annotationCount"))
						))
					}
					rowRS.close()
				}
				if rows.count > 1 {
					groupsByKey[composite] = (pair.feedID, pair.bookKey, groupTitle, rows)
					orderedKeys.append(composite)
				}
			}
		}
		let sameFeedDuplicates = orderedKeys.compactMap { key -> LibraryCleanupDuplicateGroup? in
			guard let entry = groupsByKey[key] else { return nil }
			return LibraryCleanupDuplicateGroup(feedID: entry.feedID, bookKey: entry.bookKey, title: entry.title, rows: entry.rows)
		}

		// 2. Cross-feed duplicates count (informational only).
		var crossFeedCount = 0
		let crossSQL = """
		select count(*) from (
			select bookKey from articles
			where bookKey is not null and bookKey != ''
			group by bookKey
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
		select articleID, feedID, bookKey, title from articles
		where bookKey like 'ao3-series:%' or bookKey like 'calibre-series:%'
		limit ?;
		"""
		let anthologyRows = Self.fetchWorkItems(sql: anthologySQL, limit: limit, database: database)

		// 4. Works with no fetchable AO3 id (neither ao3-work: nor series prefix).
		let unfetchableSQL = """
		select articleID, feedID, bookKey, title from articles
		where bookKey is null or bookKey = '' or (bookKey not like 'ao3-work:%' and bookKey not like 'ao3-series:%' and bookKey not like 'calibre-series:%')
		limit ?;
		"""
		let unfetchableRows = Self.fetchWorkItems(sql: unfetchableSQL, limit: limit, database: database)

		return LibraryCleanupReport(
			sameFeedDuplicates: sameFeedDuplicates,
			crossFeedDuplicateBookKeysCount: crossFeedCount,
			anthologyRows: anthologyRows,
			unfetchableRows: unfetchableRows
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
		select articleID, feedID, bookKey, title,
		       max(coalesce(dateModified, datePublished)) as lastUpdatedAt,
		       chapterCurrent, chapterTotal, url, externalURL
		from articles
		where isComplete = 0
		  and bookKey is not null and bookKey != ''
		  and bookKey not like 'ao3-series:%'
		  and bookKey not like 'calibre-series:%'
		  and coalesce(dateModified, datePublished) is not null
		group by bookKey
		having max(coalesce(dateModified, datePublished)) < ?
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
		guard let resultSet = database.executeQuery("select sum(length(contentHTML)) as totalSize from articles;", withArgumentsIn: []) else {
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
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.articleID, strings: articleIDs) else {
			return Set<ArticleSearchInfo>()
		}
		let query = "select articleID, title, contentHTML, contentText, summary, searchRowID, authors from articles where \(filter.sql);"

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
			let fetchedArticlesDictionary = fetchedArticles.dictionary()

			let newArticles = self.findAndSaveNewArticles(incomingArticles, fetchedArticlesDictionary, database) // 5
			let updatedArticles = self.findAndSaveUpdatedArticles(incomingArticles, fetchedArticlesDictionary, database) // 6

			// Articles to delete are 1) not starred, not loved, and 2) older than 30 days and 3) no longer in feed.
			let articlesToDelete: Set<Article>
			if deleteOlder {
				let cutoffDate = Date().bySubtracting(days: 30)
				articlesToDelete = fetchedArticles.filter { (article) -> Bool in
					return !article.status.starred && !article.status.loved && article.status.dateArrived < cutoffDate && !articleIDs.contains(article.articleID)
				}
			} else {
				articlesToDelete = Set<Article>()
			}

			// Diagnostic: full reconciliation for this feed's update, logged once
			// per call regardless of outcome, so a "some works missing" report can
			// be checked against exact numbers instead of reconstructed from
			// separate log lines scattered across the transaction. `unchanged`
			// is incoming articles that matched an existing row with no detected
			// diff (neither new nor updated) -- previously invisible; now counted
			// explicitly so it can't be mistaken for "lost."
			let newCount = newArticles?.count ?? 0
			let updatedCount = updatedArticles?.count ?? 0
			let matchedExistingCount = incomingArticles.filter { fetchedArticlesDictionary[$0.articleID] != nil }.count
			let unchangedCount = matchedExistingCount - updatedCount
			let unaccountedCount = incomingArticles.count - newCount - matchedExistingCount
			Self.logger.info("ArticlesTable: update(feedID:\(feedID, privacy: .public)) incoming=\(incomingArticles.count, privacy: .public) existingBeforeUpdate=\(fetchedArticles.count, privacy: .public) new=\(newCount, privacy: .public) updated=\(updatedCount, privacy: .public) unchanged=\(unchangedCount, privacy: .public) toDelete=\(articlesToDelete.count, privacy: .public) unaccounted=\(unaccountedCount, privacy: .public)")
			if unaccountedCount != 0 {
				Self.logger.warning("ArticlesTable: update(feedID:\(feedID, privacy: .public)) unaccounted != 0 -- \(unaccountedCount, privacy: .public) incoming articles were neither classified as new nor matched to an existing row")
			}

			self.callUpdateArticlesCompletionBlock(newArticles, updatedArticles, articlesToDelete, completion) // 7

			// Only cache newArticles here -- newArticles' incoming Article *is*
			// what saveNewArticles just persisted (full-row .orReplace), so it's
			// safe to cache directly. updatedArticles is the incoming Article
			// built from the ParsedItem, which can carry nil fields (e.g. a
			// refresh with no wordCount in the feed) that changesFrom correctly
			// declined to write to the row. Caching it here would overwrite the
			// cache eviction saveUpdatedArticle already did for exactly that
			// reason, handing back a stale/incomplete Article on the next fetch
			// instead of the real persisted row. Let the next fetch re-read from
			// the database and repopulate the cache correctly.
			self.addArticlesToCache(newArticles)

			// 8. Delete articles no longer in feed.
			let articleIDsToDelete = articlesToDelete.articleIDs()
			if !articleIDsToDelete.isEmpty {
				// Diagnostic: previously silent -- a `deleteOlder` pass wide enough
				// to explain "missing" articles (e.g. every pre-pagination article
				// that predates the cutoff and isn't in this incoming batch) should
				// be visible, not just its count.
				Self.logger.info("ArticlesTable: update(feedID:\(feedID, privacy: .public)) deleting \(articleIDsToDelete.count, privacy: .public) articles: \(articleIDsToDelete.sorted().joined(separator: ","), privacy: .public)")
				self.removeArticles(articleIDsToDelete, database)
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
			if let countResultSet = database.executeQuery("SELECT COUNT(*) FROM articles WHERE feedID = ?", withArgumentsIn: [feedID]) {
				if countResultSet.next() {
					let persistedCount = countResultSet.long(forColumnIndex: 0)
					Self.logger.info("ArticlesTable: update(feedID:\(feedID, privacy: .public)) persistedCountAfterUpdate=\(persistedCount, privacy: .public)")
				}
				countResultSet.close()
			}

			if let rowIDResultSet = database.executeQuery("SELECT rowid FROM articles WHERE feedID = ?", withArgumentsIn: [feedID]) {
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
			let clearedColumns: DatabaseDictionary = [
				DatabaseKey.contentHTML: NSNull(),
				DatabaseKey.contentText: NSNull(),
				DatabaseKey.pendingUpdateContentHTML: NSNull(),
				DatabaseKey.pendingUpdateDetectedAt: NSNull(),
				DatabaseKey.wordCountRegressionFlaggedAt: NSNull(),
				DatabaseKey.ao3ConfirmedMissingAt: NSNull()
			]
			for articleID in articleIDs {
				self.updateRowsWithDictionary(clearedColumns, whereKey: DatabaseKey.articleID, matches: articleID, database: database)
			}
			self.removeArticleIDsFromCache(articleIDs)
			DispatchQueue.main.async {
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
			guard let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) else {
				DispatchQueue.main.async { completion(UnreadCountDictionary()) }
				return
			}
			let sql = "select distinct feedID, count(*) from articles natural join statuses where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(filter.sql) and read=0 group by feedID;"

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
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) else {
			completion(0)
			return
		}

		queue.runInDatabase { database in
			let sql = "select count(*) from articles natural join statuses where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(filter.sql) and dateArrived > ? and read=0;"
			let unreadCount = self.numberWithSQLAndParameters(sql, [filter.parameter, since], in: database)

			DispatchQueue.main.async {
				completion(unreadCount)
			}
		}
	}

	func fetchStarredAndUnreadCount(_ feedIDs: Set<String>, _ completion: @escaping SingleUnreadCountCompletionBlock) {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) else {
			completion(0)
			return
		}

		queue.runInDatabase { database in
			let sql = "select count(*) from articles natural join statuses where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(filter.sql) and read=0 and starred=1;"
			let unreadCount = self.numberWithSQLAndParameters(sql, [filter.parameter], in: database)

			DispatchQueue.main.async {
				completion(unreadCount)
			}
		}
	}

	func fetchLovedAndUnreadCount(_ feedIDs: Set<String>, _ completion: @escaping SingleUnreadCountCompletionBlock) {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) else {
			completion(0)
			return
		}

		queue.runInDatabase { database in
			let sql = "select count(*) from articles natural join statuses where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(filter.sql) and read=0 and loved=1;"
			let unreadCount = self.numberWithSQLAndParameters(sql, [filter.parameter], in: database)

			DispatchQueue.main.async {
				completion(unreadCount)
			}
		}
	}

	func fetchArticlesCountSince(_ feedIDs: Set<String>, _ cutoffDate: Date, _ completion: @escaping SingleUnreadCountCompletionBlock) {
		// Total count (read and unread) added to the library since a cutoff
		// date -- Recently Added's count, for instance.
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) else {
			completion(0)
			return
		}

		queue.runInDatabase { database in
			let sql = "select count(*) from articles natural join statuses where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(filter.sql) and dateArrived > ?;"
			let count = self.numberWithSQLAndParameters(sql, [filter.parameter, cutoffDate], in: database)

			DispatchQueue.main.async {
				completion(count)
			}
		}
	}

	func fetchStarredArticlesCountAsync(_ feedIDs: Set<String>, _ completion: @escaping SingleUnreadCountCompletionBlock) {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) else {
			completion(0)
			return
		}

		queue.runInDatabase { database in
			let sql = "select count(*) from articles natural join statuses where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(filter.sql) and starred=1;"
			let count = self.numberWithSQLAndParameters(sql, [filter.parameter], in: database)

			DispatchQueue.main.async {
				completion(count)
			}
		}
	}

	func fetchLovedArticlesCountAsync(_ feedIDs: Set<String>, _ completion: @escaping SingleUnreadCountCompletionBlock) {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) else {
			completion(0)
			return
		}

		queue.runInDatabase { database in
			let sql = "select count(*) from articles natural join statuses where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(filter.sql) and loved=1;"
			let count = self.numberWithSQLAndParameters(sql, [filter.parameter], in: database)

			DispatchQueue.main.async {
				completion(count)
			}
		}
	}

	func fetchReadArticlesCountAsync(_ feedIDs: Set<String>, _ completion: @escaping SingleUnreadCountCompletionBlock) {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) else {
			completion(0)
			return
		}

		queue.runInDatabase { database in
			let sql = "select count(*) from articles natural join statuses where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(filter.sql) and read=1;"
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
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.articleID, strings: articleIDs),
		      let resultSet = database.executeQuery("select bookKey, uniqueID from articles where \(filter.sql);", withArgumentsIn: [filter.parameter]) else {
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

		if let resultSet = database.executeQuery("select articleID from articles where \(bookKeyFilter.sql);", withArgumentsIn: [bookKeyFilter.parameter]) {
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
		if let resultSet = database.executeQuery("select articleID, bookKey from articles where \(uniqueIDFilter.sql);", withArgumentsIn: [uniqueIDFilter.parameter]) {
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
			var d: DatabaseDictionary = [
				DatabaseKey.pendingUpdateDetectedAt: detectedAt
			]
			if let compressed = ContentHTMLCompression.compress(contentHTML) {
				d[DatabaseKey.pendingUpdateContentHTML] = compressed
			}
			self.updateRowsWithDictionary(d, whereKey: DatabaseKey.articleID, matches: articleID, database: database)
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
			if accept, let pendingHTML = self.fetchPendingUpdateContentHTML(articleID: articleID, database) {
				let d: DatabaseDictionary = [DatabaseKey.contentHTML: pendingHTML]
				self.updateRowsWithDictionary(d, whereKey: DatabaseKey.articleID, matches: articleID, database: database)
			}
			if !database.executeUpdate("update articles set pendingUpdateContentHTML = NULL, pendingUpdateDetectedAt = NULL, wordCountRegressionFlaggedAt = NULL where articleID = ?", withArgumentsIn: [articleID]) {
				Self.logger.error("ArticlesTable: resolvePendingContentUpdate failed for articleID \(articleID, privacy: .public) -- \(database.lastErrorMessage(), privacy: .public)")
			}
			self.removeArticleIDsFromCache(Set([articleID]))
			DispatchQueue.main.async {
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
			self.updateRowsWithDictionary(d, whereKey: DatabaseKey.articleID, matches: articleID, database: database)
			self.removeArticleIDsFromCache(Set([articleID]))
			DispatchQueue.main.async {
				completion()
			}
		}
	}

	func clearAO3ConfirmedMissing(articleID: String, _ completion: @escaping DatabaseCompletionBlock) {
		queue.runInTransaction { database in
			if !database.executeUpdate("update articles set ao3ConfirmedMissingAt = NULL where articleID = ?", withArgumentsIn: [articleID]) {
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
			if !database.executeUpdate("update articles set wordCountRegressionFlaggedAt = NULL where articleID = ?", withArgumentsIn: [articleID]) {
				Self.logger.error("ArticlesTable: clearWordCountRegressionFlag failed for articleID \(articleID, privacy: .public) -- \(database.lastErrorMessage(), privacy: .public)")
			}
			self.removeArticleIDsFromCache(Set([articleID]))
			DispatchQueue.main.async {
				completion()
			}
		}
	}

	private func fetchPendingUpdateContentHTML(articleID: String, _ database: FMDatabase) -> Any? {
		guard let resultSet = database.executeQuery("select pendingUpdateContentHTML from articles where articleID = ?", withArgumentsIn: [articleID]) else {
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

	// MARK: - Indexing

	func indexUnindexedArticles() {
		queue.runInDatabase { database in
			let sql = "select articleID from articles where searchRowID is null limit 500;"
			guard let resultSet = database.executeQuery(sql, withArgumentsIn: nil) else {
				return
			}
			let articleIDs = resultSet.mapToSet { $0.swiftString(forColumn: DatabaseKey.articleID) }
			if articleIDs.isEmpty {
				return
			}
			self.searchTable.ensureIndexedArticles(articleIDs, database)

			DispatchQueue.main.async {
				self.indexUnindexedArticles()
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
			self.articlesCache.withLock { $0 = [String: Article]() }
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

	// MARK: - Repairing

	func repairStatuses(_ database: FMDatabase) {
		statusesTable.repairStatuses(database)
	}

	// MARK: - Cleanup

	/// Delete articles that we won’t show in the UI any longer
	/// — their arrival date is before our 90-day recency window;
	/// they are read; they are not starred.
	///
	/// Because deleting articles might block the database for too long,
	/// we do this in a careful way: delete articles older than a year,
	/// check to see how much time has passed, then decide whether or not to continue.
	/// Delete old statuses.
	func deleteOldStatuses() {
		queue.runInTransaction { database in
			let sql = "delete from statuses where dateArrived<? and starred=0 and loved=0 and articleID not in (select articleID from articles);"
			let cutoffDate = Date().bySubtracting(days: 30)

			let parameters = [cutoffDate] as [Any]
			if !database.executeUpdate(sql, withArgumentsIn: parameters) {
				Self.logger.error("ArticlesTable: deleteOldStatuses failed -- \(database.lastErrorMessage(), privacy: .public)")
			}
		}
	}

	/// Delete articles from feeds that are no longer in the current set of subscribed-to feeds.
	/// This deletes from the articles and articleStatuses tables,
	/// and, via a trigger, it also deletes from the search index.
	///
	/// Only articles with no user-generated state are eligible: this must never
	/// delete anything the person has read, starred, loved, or made reading
	/// progress on. A feed going missing from the subscribed set isn't
	/// necessarily "the person doesn't want this anymore" -- for a paired
	/// local-server account (Ambrosia), it can simply mean the server's
	/// address changed and the old feed entry hasn't been cleaned up yet.
	/// Treating that the same as an intentional unsubscribe would silently
	/// delete books out from under the person. Only fully untouched articles
	/// (never opened, not starred, not loved) are reaped here.
	func deleteArticlesNotInSubscribedToFeedIDs(_ feedIDs: Set<String>) {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) else {
			return
		}
		queue.runInDatabase { database in
			let sql = "select articleID from articles natural join statuses where not (\(filter.sql)) and read=0 and starred=0 and loved=0 and (readingProgress is null or readingProgress<=0);"
			guard let resultSet = database.executeQuery(sql, withArgumentsIn: [filter.parameter]) else {
				return
			}
			let articleIDs = resultSet.mapToSet { $0.swiftString(forColumn: DatabaseKey.articleID) }
			if articleIDs.isEmpty {
				return
			}
			self.removeArticles(articleIDs, database)
			self.statusesTable.removeStatuses(articleIDs, database)
		}
	}

	/// Collapses duplicate article rows within one feed that share the same
	/// `bookKey` -- left behind by a past bug in `uniqueID` derivation (e.g.
	/// a permalink-formatting change) that produced two different
	/// `articleID`s (`md5("\(feedID) \(uniqueID)")`, see `Article.swift`)
	/// for what is really the same work under the same feed. `bookKey` is
	/// used as the identity here rather than `articleID`/`uniqueID`
	/// precisely because it's derived from the work's own AO3 id
	/// (`ParsedItem.bookKey`) and so survives exactly the kind of
	/// permalink-formatting churn that causes this duplication -- see
	/// `docs/book-identity.md`.
	///
	/// Only called at feed-creation time (`LocalAccountDelegate.createFeed`),
	/// not on a background sweep: a brand-new `feedID` has no matching rows
	/// and this is a no-op, so it only ever does real work for a URL that
	/// was previously subscribed and left stale rows behind -- i.e. the
	/// delete-and-readd case -- without needing to explicitly detect that
	/// case. Deliberately does not touch `removeFeed` or
	/// `cleanupDatabaseAtStartup` -- see `docs/database.md`.
	///
	/// Within each `bookKey` group with more than one row:
	/// - if any row carries its own state (read/starred/loved/reading
	///   progress) or has an annotation, every *other*, stateless row in
	///   that group is deleted, and every stateful row is kept untouched;
	/// - otherwise (no row in the group has any state), all but the most
	///   recently arrived row are deleted.
	/// A row is never deleted while carrying state of its own. This is
	/// deliberately more conservative than `deleteArticlesNotInSubscribedToFeedIDs`
	/// above, which only ever considers fully untouched rows in the first
	/// place -- here a duplicate can legitimately carry state (the read/
	/// starred/loved/scrollPosition propagation in `BookStateTable` doesn't
	/// stop the old bug from having also left behind a *second*, stateful
	/// row prior to that propagation existing), so the state check has to
	/// happen per-candidate rather than as an upfront query filter.
	func deduplicateArticles(feedID: String, completion: @escaping @Sendable () -> Void) {
		queue.runInDatabase { database in
			// left join, not natural join: every article is expected to
			// have a matching statuses row (see createStatusesIfNeeded),
			// but this query is specifically a duplicate-*suppression*
			// scan -- an inner join would silently drop any article
			// lacking one from consideration entirely, which is exactly
			// where a silent exclusion could let a real duplicate
			// survive without anyone noticing. read/starred/loved/
			// readingProgress read as nil/0 defaults below for a row
			// with no statuses match, same as a freshly-inserted
			// article with no explicit state would.
			let sql = """
			select articleID, bookKey, dateArrived, read, starred, loved, readingProgress
			from articles left join statuses using (articleID)
			where feedID = ? and bookKey is not null
			order by dateArrived desc;
			"""
			guard let resultSet = database.executeQuery(sql, withArgumentsIn: [feedID]) else {
				DispatchQueue.main.async { completion() }
				return
			}

			var rowsByBookKey = [String: [(articleID: String, hasState: Bool)]]()
			var allArticleIDs = [String]()
			while resultSet.next() {
				guard let articleID = resultSet.swiftString(forColumn: DatabaseKey.articleID),
				      let bookKey = resultSet.swiftString(forColumn: DatabaseKey.bookKey) else {
					continue
				}
				let hasStatusState = resultSet.bool(forColumn: DatabaseKey.read)
					|| resultSet.bool(forColumn: DatabaseKey.starred)
					|| resultSet.bool(forColumn: DatabaseKey.loved)
					|| (!resultSet.columnIsNull(DatabaseKey.readingProgress) && resultSet.double(forColumn: DatabaseKey.readingProgress) > 0)
				rowsByBookKey[bookKey, default: []].append((articleID, hasStatusState))
				allArticleIDs.append(articleID)
			}
			if allArticleIDs.isEmpty {
				DispatchQueue.main.async { completion() }
				return
			}

			// A duplicate with an annotation is never eligible for deletion
			// even if statuses show no state -- a highlight/note is its own
			// kind of user-generated state, just not one statuses tracks.
			let articleIDsWithAnnotations = self.articleIDsWithAnnotations(allArticleIDs, database)

			var articleIDsToDelete = Set<String>()
			for rows in rowsByBookKey.values where rows.count > 1 {
				let rowsWithState = rows.filter { $0.hasState || articleIDsWithAnnotations.contains($0.articleID) }
				if !rowsWithState.isEmpty {
					let statefulArticleIDs = Set(rowsWithState.map { $0.articleID })
					articleIDsToDelete.formUnion(rows.map { $0.articleID }.filter { !statefulArticleIDs.contains($0) })
				} else {
					// No row in the group carries any state -- rows arrived
					// via the `order by dateArrived desc` query above, so
					// the first row per group here is the most recent.
					articleIDsToDelete.formUnion(rows.dropFirst().map { $0.articleID })
				}
			}

			if !articleIDsToDelete.isEmpty {
				self.removeArticles(articleIDsToDelete, database)
				self.statusesTable.removeStatuses(articleIDsToDelete, database)
			}
			DispatchQueue.main.async { completion() }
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

// MARK: - Private

nonisolated extension ArticlesTable {

	// MARK: - Fetching

	private func fetchArticles(_ fetchMethod: @escaping ArticlesFetchMethod) -> Set<Article> {
		nonisolated(unsafe) var articles = Set<Article>()

		queue.runInDatabaseSync { database in
			articles = fetchMethod(database)
		}
		return articles
	}

	private func fetchArticlesCount(_ fetchMethod: @escaping ArticlesCountFetchMethod) -> Int {
		nonisolated(unsafe) var articlesCount = 0

		queue.runInDatabaseSync { database in
			articlesCount = fetchMethod(database)
		}
		return articlesCount
	}

	private func fetchArticlesAsync(_ fetchMethod: @escaping ArticlesFetchMethod, _ completion: @escaping ArticleSetResultBlock) {
		queue.runInDatabase { database in
			let articles = fetchMethod(database)
			DispatchQueue.main.async {
				completion(articles)
			}
		}
	}

	func articlesWithResultSet(_ resultSet: FMResultSet, _ database: FMDatabase) -> Set<Article> {
		var articles = Set<Article>()

		// Diagnostic: previously this loop discarded a row with a bare
		// `continue` whenever articleID/status lookup or the failable
		// Article(row:) initializer returned nil -- in a Release build
		// (where assertionFailure is a no-op) that's a completely silent
		// drop. Since the write path has already been confirmed correct
		// (saveNewArticles reports totalChanges matching attempted, and
		// persistedCountAfterUpdate/rowIDScanCountAfterUpdate agree), if
		// fetched count is still short, this loop is where to look: count
		// every row scanned vs. every Article actually produced, and log
		// the specific reason and articleID for each row that's dropped.
		var rowsScanned = 0
		var droppedNoArticleID = 0
		var droppedNoStatus = 0
		var droppedInitFailed = [String]()
		var cacheHits = 0

		while resultSet.next() {
			rowsScanned += 1

			guard let articleID = resultSet.swiftString(forColumn: DatabaseKey.articleID) else {
				assertionFailure("Expected articleID.")
				droppedNoArticleID += 1
				continue
			}

			if let cachedArticle = articlesCache.withLock({ $0[articleID] }) {
				cacheHits += 1
				articles.insert(cachedArticle)
				continue
			}

			// The resultSet is a result of a JOIN query with the statuses table,
			// so we can get the statuses at the same time and avoid additional database lookups.
			guard let status = statusesTable.statusWithRow(resultSet, articleID: articleID) else {
				assertionFailure("Expected status.")
				droppedNoStatus += 1
				continue
			}

			guard let article = Article(accountID: accountID, row: resultSet, status: status) else {
				droppedInitFailed.append(articleID)
				continue
			}
			articlesCache.withLock { $0[articleID] = article }
			articles.insert(article)
		}

		if droppedNoArticleID > 0 || droppedNoStatus > 0 || !droppedInitFailed.isEmpty {
			Self.logger.warning("ArticlesTable: articlesWithResultSet rowsScanned=\(rowsScanned, privacy: .public) produced=\(articles.count, privacy: .public) droppedNoArticleID=\(droppedNoArticleID, privacy: .public) droppedNoStatus=\(droppedNoStatus, privacy: .public) droppedInitFailed=\(droppedInitFailed.count, privacy: .public) initFailedArticleIDs=\(droppedInitFailed.joined(separator: ","), privacy: .public)")
		}

		// Diagnostic: unconditional -- the warning above only fires on a
		// drop, so a clean run (rowsScanned == produced) previously left no
		// trace at all. Log every call so a shortfall between this
		// function's own scan and the SQL layer's row count can be told
		// apart from a shortfall introduced upstream of this function.
		// cacheHits is broken out separately so a stale in-memory cache
		// (holding a pre-merge snapshot) can be distinguished from rows
		// genuinely built fresh off this result set.
		Self.logger.info("ArticlesTable: articlesWithResultSet rowsScanned=\(rowsScanned, privacy: .public) producedCount=\(articles.count, privacy: .public) cacheHits=\(cacheHits, privacy: .public)")

		resultSet.close()
		return articles
	}

	func fetchArticlesWithWhereClause(_ database: FMDatabase, whereClause: String, parameters: [AnyObject], includeHidden: Bool = false) -> Set<Article> {
		let sql: String
		if includeHidden {
			sql = "select * from articles natural join statuses where \(whereClause);"
		} else {
			sql = "select * from articles natural join statuses where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(whereClause);"
		}
		return articlesWithSQL(sql, parameters, database)
	}

	func fetchArticleCountsWithWhereClause(_ database: FMDatabase, whereClause: String, parameters: [AnyObject]) -> Int {
		let sql = "select count(*) from articles natural join statuses where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(whereClause);"
		guard let resultSet = database.executeQuery(sql, withArgumentsIn: parameters) else {
			return 0
		}
		var articlesCount = 0
		if resultSet.next() {
			articlesCount = resultSet.long(forColumnIndex: 0)
		}
		resultSet.close()
		return articlesCount
	}

	func fetchArticlesMatching(_ searchString: String, _ database: FMDatabase) -> Set<Article> {
		Set(fetchArticlesMatchingOrdered(searchString, filterClause: nil, database))
	}

	func resetCorruptSearchIndex(in database: FMDatabase) {
		database.executeStatements("DROP TABLE IF EXISTS search;")
		database.executeStatements(ArticlesDatabase.searchTableCreationStatement)
		database.executeStatements("UPDATE articles SET searchRowID = NULL;")
		DispatchQueue.main.async {
			self.indexUnindexedArticles()
		}
	}

	func fetchArticlesMatchingOrdered(_ searchString: String, filterClause: (sql: String, parameter: String)? = nil, _ database: FMDatabase) -> [Article] {
		fetchArticleSearchMatchesOrdered(searchString, filterClause: filterClause, includeSnippets: false, database).map(\.article)
	}

	func fetchArticleSearchMatchesOrdered(_ searchString: String, feedIDs: Set<String>, _ database: FMDatabase) -> [ArticleSearchMatch] {
		guard let feedFilter = SQLiteIDList.clause(column: "articles.feedID", strings: feedIDs) else {
			return []
		}
		return fetchArticleSearchMatchesOrdered(searchString, filterClause: feedFilter, includeSnippets: true, database)
	}

	func fetchArticleSearchMatchesWithArticleIDsOrdered(_ searchString: String, articleIDs: Set<String>, _ database: FMDatabase) -> [ArticleSearchMatch] {
		guard let articleFilter = SQLiteIDList.clause(column: "articles.articleID", strings: articleIDs) else {
			return []
		}
		return fetchArticleSearchMatchesOrdered(searchString, filterClause: articleFilter, includeSnippets: true, database)
	}

	private func fetchArticleSearchMatchesOrdered(_ searchString: String, filterClause: (sql: String, parameter: String)? = nil, includeSnippets: Bool, _ database: FMDatabase) -> [ArticleSearchMatch] {
		guard let sqlSearchString = sqliteSearchString(with: searchString) else {
			return []
		}
		let selectColumns = includeSnippets
			? "articles.articleID, snippet(search, 1, char(30), char(31), '…', 24), snippet(search, 0, char(30), char(31), '…', 24)"
			: "articles.articleID"
		let sql: String
		let searchParameters: [AnyObject]
		if let filterClause {
			sql = "select \(selectColumns) from search join articles on articles.searchRowID = search.rowid join statuses on statuses.articleID = articles.articleID where search match ? and \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(filterClause.sql) order by bm25(search) limit 500;"
			searchParameters = [sqlSearchString as AnyObject, filterClause.parameter as AnyObject]
		} else {
			sql = "select \(selectColumns) from search join articles on articles.searchRowID = search.rowid join statuses on statuses.articleID = articles.articleID where search match ? and \(TagIgnoreEvaluator.visibleArticlePredicateSQL) order by bm25(search) limit 500;"
			searchParameters = [sqlSearchString as AnyObject]
		}
		guard let resultSet = database.executeQuery(sql, withArgumentsIn: searchParameters) else {
			let baseErrorCode = database.lastErrorCode() & 0xFF
			if baseErrorCode == 11 || baseErrorCode == 26 { // SQLITE_CORRUPT || SQLITE_NOTADB
				Self.logger.error("ArticlesTable: FTS5 search index corrupted (code=\(baseErrorCode, privacy: .public)); resetting search table")
				resetCorruptSearchIndex(in: database)
			}
			return []
		}
		var orderedRows = [(articleID: String, snippet: String?)]()
		while resultSet.next() {
			guard let articleID = resultSet.string(forColumnIndex: 0) else {
				continue
			}
			let snippet: String?
			if includeSnippets {
				snippet = Self.preferredSnippet(
					bodySnippet: resultSet.string(forColumnIndex: 1),
					titleSnippet: resultSet.string(forColumnIndex: 2)
				)
			} else {
				snippet = nil
			}
			orderedRows.append((articleID: articleID, snippet: snippet))
		}
		resultSet.close()
		guard let articleIDFilter = SQLiteIDList.clause(column: "articleID", strings: Set(orderedRows.map(\.articleID))) else {
			return []
		}
		let fetchedArticles = fetchArticlesWithWhereClause(database, whereClause: articleIDFilter.sql, parameters: [articleIDFilter.parameter as AnyObject])
		let articlesByID = Dictionary(uniqueKeysWithValues: fetchedArticles.map { ($0.articleID, $0) })
		return orderedRows.compactMap { row in
			guard let article = articlesByID[row.articleID] else {
				return nil
			}
			return ArticleSearchMatch(article: article, snippet: row.snippet)
		}
	}

	static func preferredSnippet(bodySnippet: String?, titleSnippet: String?) -> String? {
		if let body = normalizedSnippet(bodySnippet), body.contains(ArticleSearchMatch.matchStartDelimiter) {
			return body
		}
		if let title = normalizedSnippet(titleSnippet), title.contains(ArticleSearchMatch.matchStartDelimiter) {
			return title
		}
		return nil
	}

	private static func normalizedSnippet(_ raw: String?) -> String? {
		guard let raw else {
			return nil
		}
		let collapsed = raw
			.components(separatedBy: .whitespacesAndNewlines)
			.filter { !$0.isEmpty }
			.joined(separator: " ")
		return collapsed.isEmpty ? nil : collapsed
	}

	func sqliteSearchString(with searchString: String) -> String? {
		var tokens: [String] = []
		searchString.enumerateSubstrings(in: searchString.startIndex..<searchString.endIndex, options: .byWords) { (word, _, _, _) in
			guard let word, !word.isEmpty else {
				return
			}
			if word == "AND" || word == "OR", !tokens.isEmpty, tokens.last != "AND", tokens.last != "OR" {
				tokens.append(word)
			} else {
				let escaped = word.replacingOccurrences(of: "\"", with: "\"\"")
				tokens.append("\"\(escaped)\"*")
			}
		}
		while tokens.last == "AND" || tokens.last == "OR" {
			tokens.removeLast()
		}
		guard !tokens.isEmpty else {
			return nil
		}
		return tokens.joined(separator: " ")
	}

	func articlesWithSQL(_ sql: String, _ parameters: [AnyObject], _ database: FMDatabase) -> Set<Article> {
		let signpostState = Self.signposter.beginInterval("Fetch articles")
		let startTime = Date()

		guard let resultSet = database.executeQuery(sql, withArgumentsIn: parameters) else {
			Self.signposter.endInterval("Fetch articles", signpostState, "no result set")
			return Set<Article>()
		}
		let articles = articlesWithResultSet(resultSet, database)

		let elapsed = Date().timeIntervalSince(startTime)
		Self.signposter.endInterval("Fetch articles", signpostState, "\(articles.count) articles")
		Self.logger.info("ArticlesTable: fetched \(articles.count, privacy: .public) articles in \(elapsed, privacy: .public) seconds in account \(self.accountID, privacy: .public)")

		// Diagnostic (DEBUG only): this query joins articles to statuses,
		// which silently drops any articles row that lacks a matching
		// statuses row. If a merge inserted articles without corresponding
		// status rows, the join-based fetch above will undercount even
		// though the articles table itself has every row. Compare a raw,
		// join-free count for the same articleIDs against what the join
		// actually returned.
		//
		// The where-clause frequently filters on columns that live on
		// statuses (read, starred, loved), which don't exist on articles
		// alone -- running the full where-clause against a join-free
		// "articles" query throws "no such column" and defeats the point
		// of the check. Only run this when the where-clause is free of
		// statuses-only columns.
		#if DEBUG
		let statusesOnlyColumns = ["read", "starred", "loved", "readingProgress"]
		if sql.hasPrefix("select * from articles natural join statuses where "),
			!statusesOnlyColumns.contains(where: { sql.contains($0) }) {
			let rawWhereClause = sql
				.replacingOccurrences(of: "select * from articles natural join statuses where ", with: "")
				.replacingOccurrences(of: ";", with: "")
			let rawSQL = "select count(*) from articles where \(rawWhereClause);"
			if let rawResultSet = database.executeQuery(rawSQL, withArgumentsIn: parameters) {
				var rawCount = 0
				if rawResultSet.next() {
					rawCount = rawResultSet.long(forColumnIndex: 0)
				}
				rawResultSet.close()
				if rawCount != articles.count {
					Self.logger.warning("ArticlesTable: articlesWithSQL join mismatch rawArticlesCount=\(rawCount, privacy: .public) joinedFetchedCount=\(articles.count, privacy: .public) sql=\(sql, privacy: .public)")
				}
			}
		}
		#endif

		return articles
	}

	func fetchArticles(_ feedIDs: Set<String>, _ database: FMDatabase) -> Set<Article> {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) else {
			return Set<Article>()
		}
		return fetchArticlesWithWhereClause(database, whereClause: filter.sql, parameters: [filter.parameter as AnyObject])
	}

	func fetchUnreadArticles(_ feedIDs: Set<String>, _ limit: Int?, _ database: FMDatabase) -> Set<Article> {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) else {
			return Set<Article>()
		}
		var whereClause = "\(filter.sql) and read=0"
		if let limit = limit {
			whereClause.append(" order by \(Self.logicalDatePublishedSQL) desc limit \(limit)")
		}

		// Diagnostic: confirms the exact where-clause and feed count used
		// for this fetch, so a shortfall can be told apart as either
		// "query is correct but excludes rows" (e.g. read=0 filtering out
		// newly-merged articles that didn't get a status row) versus
		// "query itself is scoped wrong" (stale feedIDs, wrong limit).
		Self.logger.info("ArticlesTable: fetchUnreadArticles feedIDs=\(feedIDs.count, privacy: .public) whereClause=\(whereClause, privacy: .public)")

		return fetchArticlesWithWhereClause(database, whereClause: whereClause, parameters: [filter.parameter as AnyObject])
	}

	func fetchArticlesForFeedID(_ feedID: String, _ database: FMDatabase) -> Set<Article> {
		return fetchArticlesWithWhereClause(database, whereClause: "articles.feedID = ?", parameters: [feedID as AnyObject])
	}

	func fetchReadArticles(_ feedIDs: Set<String>, _ limit: Int?, _ database: FMDatabase) -> Set<Article> {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) else {
			return Set<Article>()
		}
		var whereClause = "\(filter.sql) and read=1"
		if let limit = limit {
			whereClause.append(" order by \(Self.logicalDatePublishedSQL) desc limit \(limit)")
		}
		return fetchArticlesWithWhereClause(database, whereClause: whereClause, parameters: [filter.parameter as AnyObject])
	}

	func fetchReadArticlesCount(_ feedIDs: Set<String>, _ database: FMDatabase) -> Int {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) else {
			return 0
		}
		let whereClause = "\(filter.sql) and read=1"
		return fetchArticleCountsWithWhereClause(database, whereClause: whereClause, parameters: [filter.parameter as AnyObject])
	}

	func fetchArticles(articleIDs: Set<String>, _ database: FMDatabase) -> Set<Article> {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.articleID, strings: articleIDs) else {
			return Set<Article>()
		}
		return fetchArticlesWithWhereClause(database, whereClause: filter.sql, parameters: [filter.parameter as AnyObject], includeHidden: true)
	}

	/// Direct `bookKey in (...)` match only -- no pre-migration
	/// uniqueID-as-bookKey fallback the way `articleIDsForBookKeys` needs
	/// for status propagation, which must cover every article ever
	/// persisted. Every AO3 series-navigation stub/fetch always sets
	/// `ao3WorkID` (this navigator's own `placeholderStub`, plus
	/// `AO3FetchPolicy.rebuildParsedItem` and `JSONFeedParser` for
	/// Ambrosia-synced items -- see `AO3SeriesNavigator`'s own
	/// `existingArticlesByWorkID` doc comment), so `bookKey` is always
	/// populated (`"ao3-work:<id>"`) for the rows this call cares about;
	/// there is no pre-migration AO3 row with an empty bookKey to miss.
	func fetchArticles(bookKeys: Set<String>, _ database: FMDatabase) -> Set<Article> {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.bookKey, strings: bookKeys) else {
			return Set<Article>()
		}
		return fetchArticlesWithWhereClause(database, whereClause: filter.sql, parameters: [filter.parameter as AnyObject], includeHidden: true)
	}

	func fetchArticles(ao3SeriesID: String, _ database: FMDatabase) -> Set<Article> {
		let trimmed = ao3SeriesID.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			return Set<Article>()
		}
		let escaped = trimmed
			.replacingOccurrences(of: "\\", with: "\\\\")
			.replacingOccurrences(of: "%", with: "\\%")
			.replacingOccurrences(of: "_", with: "\\_")
		let pattern = "%\"ao3ID\":\"\(escaped)\"%"
		let candidates = fetchArticlesWithWhereClause(database, whereClause: "\(DatabaseKey.series) LIKE ? ESCAPE '\\'", parameters: [pattern as AnyObject], includeHidden: true)
		return candidates.filter { article in
			article.series?.contains(where: { $0.ao3ID == trimmed }) == true
		}
	}

	func fetchArticlesSince(_ feedIDs: Set<String>, _ cutoffDate: Date, _ limit: Int?, _ database: FMDatabase) -> Set<Article> {
		// Used by the Recently Added smart feed: dateArrived is when the
		// article/book entered the library, which is what "recently added"
		// means. Deliberately not datePublished -- a book's publish/added
		// date on the wire (Calibre's metadata) has no bearing on when you
		// actually got it, unlike a blog post where "published" and
		// "arrived" are close to the same moment.
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) else {
			return Set<Article>()
		}
		var whereClause = "\(filter.sql) and dateArrived > ?"
		if let limit = limit {
			whereClause.append(" order by dateArrived desc limit \(limit)")
		}
		return fetchArticlesWithWhereClause(database, whereClause: whereClause, parameters: [filter.parameter as AnyObject, cutoffDate as AnyObject])
	}

	func fetchStarredArticles(_ feedIDs: Set<String>, _ limit: Int?, _ database: FMDatabase) -> Set<Article> {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) else {
			return Set<Article>()
		}
		var whereClause = "\(filter.sql) and starred=1"
		if let limit = limit {
			whereClause.append(" order by \(Self.logicalDatePublishedSQL) desc limit \(limit)")
		}
		return fetchArticlesWithWhereClause(database, whereClause: whereClause, parameters: [filter.parameter as AnyObject])
	}

	func fetchStarredArticlesCount(_ feedIDs: Set<String>, _ database: FMDatabase) -> Int {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) else {
			return 0
		}
		let whereClause = "\(filter.sql) and starred=1"
		return fetchArticleCountsWithWhereClause(database, whereClause: whereClause, parameters: [filter.parameter as AnyObject])
	}

	func fetchLovedArticles(_ feedIDs: Set<String>, _ limit: Int?, _ database: FMDatabase) -> Set<Article> {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) else {
			return Set<Article>()
		}
		var whereClause = "\(filter.sql) and loved=1"
		if let limit = limit {
			whereClause.append(" order by \(Self.logicalDatePublishedSQL) desc limit \(limit)")
		}
		return fetchArticlesWithWhereClause(database, whereClause: whereClause, parameters: [filter.parameter as AnyObject])
	}

	func fetchLovedArticlesCount(_ feedIDs: Set<String>, _ database: FMDatabase) -> Int {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) else {
			return 0
		}
		let whereClause = "\(filter.sql) and loved=1"
		return fetchArticleCountsWithWhereClause(database, whereClause: whereClause, parameters: [filter.parameter as AnyObject])
	}

	func fetchLastOpenedArticles(_ feedIDs: Set<String>, _ limit: Int?, _ database: FMDatabase) -> Set<Article> {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) else {
			return Set<Article>()
		}
		var whereClause = "\(filter.sql) and lastOpenedAt is not null"
		whereClause.append(" order by lastOpenedAt desc")
		if let limit = limit {
			whereClause.append(" limit \(limit)")
		}
		return fetchArticlesWithWhereClause(database, whereClause: whereClause, parameters: [filter.parameter as AnyObject])
	}

	static func statusesCount(_ database: FMDatabase) -> Int {
		guard let resultSet = database.executeQuery("select count(*) from statuses;", withArgumentsIn: nil) else {
			return 0
		}
		var count = 0
		if resultSet.next() {
			count = Int(resultSet.int(forColumnIndex: 0))
		}
		resultSet.close()
		return count
	}

	func articleCounts(feedIDs: Set<String>, database: FMDatabase) -> ArticleCounts {
		let totalCount: Int
		let unreadCount: Int
		let starredCount: Int

		if let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) {
			let parameters = [filter.parameter as AnyObject]
			totalCount = fetchArticleCountsWithWhereClause(database, whereClause: filter.sql, parameters: parameters)
			unreadCount = fetchArticleCountsWithWhereClause(database, whereClause: "\(filter.sql) and read=0", parameters: parameters)
			starredCount = fetchArticleCountsWithWhereClause(database, whereClause: "\(filter.sql) and starred=1", parameters: parameters)
		} else {
			totalCount = 0
			unreadCount = 0
			starredCount = 0
		}

		return ArticleCounts(
			totalCount: totalCount,
			unreadCount: unreadCount,
			starredCount: starredCount,
			statusesCount: Self.statusesCount(database)
		)
	}

	func fetchArticlesMatching(_ searchString: String, _ feedIDs: Set<String>, _ database: FMDatabase) -> Set<Article> {
		Set(fetchArticlesMatchingOrdered(searchString, feedIDs: feedIDs, database))
	}

	func fetchArticlesMatchingWithArticleIDs(_ searchString: String, _ articleIDs: Set<String>, _ database: FMDatabase) -> Set<Article> {
		Set(fetchArticlesMatchingWithArticleIDsOrdered(searchString, articleIDs: articleIDs, database))
	}

	func fetchArticlesMatchingOrdered(_ searchString: String, feedIDs: Set<String>, _ database: FMDatabase) -> [Article] {
		guard let feedFilter = SQLiteIDList.clause(column: "articles.feedID", strings: feedIDs) else {
			return []
		}
		return fetchArticlesMatchingOrdered(searchString, filterClause: feedFilter, database)
	}

	func fetchArticlesMatchingWithArticleIDsOrdered(_ searchString: String, articleIDs: Set<String>, _ database: FMDatabase) -> [Article] {
		guard let articleFilter = SQLiteIDList.clause(column: "articles.articleID", strings: articleIDs) else {
			return []
		}
		return fetchArticlesMatchingOrdered(searchString, filterClause: articleFilter, database)
	}

	func fetchLastUpdateDates(_ database: FMDatabase) -> [String: Date] {
		guard let resultSet = database.executeQuery("SELECT feedID, MAX(\(Self.logicalDatePublishedSQL)) as latestDate FROM articles natural join statuses GROUP BY feedID;", withArgumentsIn: []) else {
			return [:]
		}
		defer {
			resultSet.close()
		}

		var result = [String: Date]()
		while resultSet.next() {
			guard let feedID = resultSet.string(forColumn: "feedID") else {
				continue
			}
			if !resultSet.columnIsNull("latestDate") {
				result[feedID] = resultSet.date(forColumn: "latestDate")
			}
		}
		return result
	}

	// MARK: - Saving Parsed Items

	func callUpdateArticlesCompletionBlock(_ newArticles: Set<Article>?, _ updatedArticles: Set<Article>?, _ deletedArticles: Set<Article>?, _ completion: @escaping UpdateArticlesCompletionBlock) {
		let articleChanges = ArticleChanges(new: newArticles, updated: updatedArticles, deleted: deletedArticles)
		DispatchQueue.main.async {
			completion(articleChanges)
		}
	}

	// MARK: - Saving New Articles

	func findNewArticles(_ incomingArticles: Set<Article>, _ fetchedArticlesDictionary: [String: Article]) -> Set<Article>? {
		let newArticles = Set(incomingArticles.filter { fetchedArticlesDictionary[$0.articleID] == nil })
		return newArticles.isEmpty ? nil : newArticles
	}

	func findAndSaveNewArticles(_ incomingArticles: Set<Article>, _ fetchedArticlesDictionary: [String: Article], _ database: FMDatabase) -> Set<Article>? { // 5
		guard let newArticles = findNewArticles(incomingArticles, fetchedArticlesDictionary) else {
			return nil
		}
		self.saveNewArticles(newArticles, database)
		return newArticles
	}

	func saveNewArticles(_ articles: Set<Article>, _ database: FMDatabase) {
		// Diagnostic: insertRows(_:insertType:in:) discards FMDB's per-row
		// success/failure result, so a silently-failing INSERT (constraint
		// violation, type mismatch, etc.) would previously vanish without a
		// trace -- the row would never land in `articles`, but nothing here
		// would say so. Insert row-by-row instead so each failure is logged
		// with FMDB's own error message, and log SQLite's actual changes()
		// count so it can be compared against `articles.count` to see
		// whether every row that should have landed on disk actually did.
		var failedArticleIDs = [String]()
		var savedArticleIDs = Set<String>()
		var totalChanges = 0
		for article in articles {
			let dictionary = article.databaseDictionary()
			let didSucceed = database.rs_insertRow(with: dictionary, insertType: .orReplace, tableName: self.name)
			if didSucceed {
				totalChanges += Int(database.changes())
				ArticleTagIndexer.syncTags(for: article, in: database)
				savedArticleIDs.insert(article.articleID)
			} else {
				failedArticleIDs.append(article.articleID)
				Self.logger.warning("ArticlesTable: saveNewArticles insert failed for articleID \(article.articleID, privacy: .public) -- \(database.lastErrorMessage(), privacy: .public)")
			}
		}
		TagIgnoreEvaluator.evaluateHiddenArticles(forArticleIDs: savedArticleIDs, in: database)
		Self.logger.info("ArticlesTable: saveNewArticles attempted=\(articles.count, privacy: .public) totalChanges=\(totalChanges, privacy: .public) failed=\(failedArticleIDs.count, privacy: .public)")
	}

	// MARK: - Updating Existing Articles

	func findUpdatedArticles(_ incomingArticles: Set<Article>, _ fetchedArticlesDictionary: [String: Article]) -> Set<Article>? {
		let updatedArticles = incomingArticles.filter { (incomingArticle) -> Bool in // 6
			if let existingArticle = fetchedArticlesDictionary[incomingArticle.articleID] {
				if existingArticle != incomingArticle {
					return true
				}
			}
			return false
		}

		return updatedArticles.isEmpty ? nil : updatedArticles
	}

	func findAndSaveUpdatedArticles(_ incomingArticles: Set<Article>, _ fetchedArticlesDictionary: [String: Article], _ database: FMDatabase) -> Set<Article>? { // 6
		guard let updatedArticles = findUpdatedArticles(incomingArticles, fetchedArticlesDictionary) else {
			return nil
		}
		saveUpdatedArticles(Set(updatedArticles), fetchedArticlesDictionary, database)
		return updatedArticles
	}

	func saveUpdatedArticles(_ updatedArticles: Set<Article>, _ fetchedArticles: [String: Article], _ database: FMDatabase) {
		for updatedArticle in updatedArticles {
			saveUpdatedArticle(updatedArticle, fetchedArticles, database)
		}
	}

	func saveUpdatedArticle(_ updatedArticle: Article, _ fetchedArticles: [String: Article], _ database: FMDatabase) {
		// Only update exactly what has changed in the Article (if anything).
		// Untested theory: this gets us better performance and less database fragmentation.

		guard let fetchedArticle = fetchedArticles[updatedArticle.articleID] else {
			assertionFailure("Expected to find matching fetched article.")
			saveNewArticles(Set([updatedArticle]), database)
			return
		}
		guard let changesDictionary = updatedArticle.changesFrom(fetchedArticle), changesDictionary.count > 0 else {
			// Not unexpected. There may be no changes.
			return
		}

		updateRowsWithDictionary(changesDictionary, whereKey: DatabaseKey.articleID, matches: updatedArticle.articleID, database: database)
		if database.hadError() {
			Self.logger.error("ArticlesTable: saveUpdatedArticle failed for articleID \(updatedArticle.articleID, privacy: .public) -- \(database.lastErrorMessage(), privacy: .public)")
		} else {
			let tagKeys: Set<String> = [
				DatabaseKey.fandoms, DatabaseKey.relationships, DatabaseKey.characters,
				DatabaseKey.additionalTags, DatabaseKey.ratings, DatabaseKey.warnings,
				DatabaseKey.categories, DatabaseKey.authors
			]
			if !Set(changesDictionary.keys).isDisjoint(with: tagKeys) {
				ArticleTagIndexer.syncTags(for: updatedArticle, in: database)
				TagIgnoreEvaluator.evaluateHiddenArticles(forArticleIDs: Set([updatedArticle.articleID]), in: database)
			}
		}

		// The cached Article for this articleID holds immutable (`let`) values —
		// wordCount, isComplete, chapterCurrent/Total, etc. — taken from whenever
		// it was first fetched. Since we just wrote new values to the database,
		// drop the stale cache entry so the next fetch re-reads the row instead
		// of handing back the old object.
		removeArticleIDsFromCache(Set([updatedArticle.articleID]))
	}

	func addArticlesToCache(_ articles: Set<Article>?) {
		guard let articles else {
			return
		}
		articlesCache.withLock { articlesCache in
			for article in articles {
				articlesCache[article.articleID] = article
			}
		}
	}

	func removeArticles(_ articleIDs: Set<String>, _ database: FMDatabase) {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.articleID, strings: articleIDs) else {
			return
		}
		database.executeUpdate("delete from articles where \(filter.sql);", withArgumentsIn: [filter.parameter])
		removeArticleIDsFromCache(articleIDs)
	}
}

private extension Set where Element == ParsedItem {
	func articleIDs(feedID: String) -> Set<String> {
		return Set<String>(map { $0.articleID(feedID: feedID) })
	}
}
