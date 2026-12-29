//
//  ArticlesTable+FetchingAndSaving.swift
//  ArticlesDatabase
//

import Foundation
import os
import RSCore
import RSDatabase
import RSDatabaseObjC
import RSParser
import Articles

// MARK: - Private

nonisolated extension ArticlesTable {

	// MARK: - Fetching

	func fetchArticles(_ fetchMethod: @escaping ArticlesFetchMethod) -> Set<Article> {
		queue.runInDatabaseSyncResult { database in
			fetchMethod(database)
		}
	}

	func fetchArticlesCount(_ fetchMethod: @escaping ArticlesCountFetchMethod) -> Int {
		queue.runInDatabaseSyncResult { database in
			fetchMethod(database)
		}
	}

	func fetchArticlesAsync(_ fetchMethod: @escaping ArticlesFetchMethod, _ completion: @escaping ArticleSetResultBlock) {
		queue.runInDatabase { database in
			let articles = fetchMethod(database)
			DispatchQueue.main.async {
				completion(articles)
			}
		}
	}

	func articlesWithResultSet(_ resultSet: FMResultSet, _ database: FMDatabase, requireBody: Bool = false) -> Set<Article> {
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

			// Schema v6 rows from `select works.*, workState.*, ...` carry the
			// identity in `workID`; only explicitly aliased selects expose
			// `articleID`. Read `workID` first, matching `Article(row:)` and
			// `StatusesTable.statusWithRow`, so all three agree on the column.
			guard let articleID = resultSet.swiftString(forColumn: DatabaseKey.workID) ?? resultSet.swiftString(forColumn: DatabaseKey.articleID) else {
				assertionFailure("Expected workID (or articleID).")
				droppedNoArticleID += 1
				continue
			}

			let feedID = resultSet.swiftString(forColumn: DatabaseKey.feedID) ?? ""
			let cacheKey = ArticleCacheKey(workID: articleID, feedID: feedID)

			if let cachedArticle = articlesCache.withLock({ $0.value(for: cacheKey, requireBody: requireBody) }) {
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
			articlesCache.withLock { $0.insert(article, for: cacheKey) }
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
		Self.logger.debug("ArticlesTable: articlesWithResultSet rowsScanned=\(rowsScanned, privacy: .public) producedCount=\(articles.count, privacy: .public) cacheHits=\(cacheHits, privacy: .public)")

		resultSet.close()
		return articles
	}

	nonisolated static let worksMetadataColumns: [String] = [
		"workID", "uniqueID", "title", "contentText", "markdown",
		"url", "externalURL", "summary", "imageURL", "bannerImageURL",
		"datePublished", "dateModified", "searchRowID", "authors",
		"wordCount", "chapterCurrent", "chapterTotal", "isComplete",
		"fandoms", "relationships", "characters", "ratings", "warnings",
		"categories", "additionalTags", "series", "commentCount", "kudosCount",
		"bookmarkCount", "hitCount", "isRestricted", "language", "collections",
		"dateBookmarked", "lastPrefaceFetchDate", "isAmbrosiaItem", "bookKey",
		"firstAddedAt", "pendingUpdateDetectedAt", "wordCountRegressionFlaggedAt",
		"ao3ConfirmedMissingAt", "ambrosiaContentURL", "ambrosiaContentHash",
		"ambrosiaCalibreID"
	]

	nonisolated static let worksMetadataSelectColumnsSQL: String = worksMetadataColumns
		.map { "works.\($0)" }
		.joined(separator: ", ")

	nonisolated static let worksWithContentSelectColumnsSQL: String = worksMetadataSelectColumnsSQL + ", workContent.contentHTML, workContent.pendingUpdateContentHTML"

	nonisolated static let worksMetadataPresenceColumnsSQL: String = worksMetadataSelectColumnsSQL + ", (coalesce(workContent.contentBytes, 0) > 0) as hasContent, (coalesce(workContent.pendingUpdateBytes, 0) > 0) as hasPendingUpdate"

	func fetchArticlesWithWhereClause(_ database: FMDatabase, whereClause: String, parameters: [AnyObject], includeHidden: Bool = false, includeContent: Bool = false) -> Set<Article> {
		let selectColumns = includeContent ? Self.worksWithContentSelectColumnsSQL : Self.worksMetadataPresenceColumnsSQL
		let baseSelect = "select \(selectColumns), workState.*, coalesce((select min(sm.feedID) from shelfMemberships sm where sm.workID = works.workID), '') as feedID, case when exists (select 1 from shelfMemberships sm where sm.workID = works.workID) then coalesce((select min(sm.isAmbrosiaSource) from shelfMemberships sm where sm.workID = works.workID), 0) else works.isAmbrosiaItem end as effectiveIsAmbrosiaItem from works inner join workState on workState.workID = works.workID left join workContent on workContent.workID = works.workID"
		let sql: String
		if includeHidden {
			sql = "\(baseSelect) where \(whereClause);"
		} else {
			sql = "\(baseSelect) where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(whereClause);"
		}
		return articlesWithSQL(sql, parameters, database, requireBody: includeContent)
	}

	/// `whereClause` must scope feeds with `shelfMembershipFeedFilter(feedIDs:)`: `works` has no
	/// `feedID` column under Schema v6, and the `exists` form counts a work on two requested
	/// shelves once.
	func fetchArticleCountsWithWhereClause(_ database: FMDatabase, whereClause: String, parameters: [AnyObject]) -> Int {
		let sql = "select count(*) from works inner join workState on workState.workID = works.workID where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(whereClause);"
		guard let resultSet = database.executeQuery(sql, withArgumentsIn: parameters) else {
			Self.logger.error("ArticlesTable: fetchArticleCountsWithWhereClause failed -- \(database.lastErrorMessage(), privacy: .public)")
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
		let shouldReset = ftsControlState.withLock { state -> Bool in
			guard state.corruptResetAttempts == 0 else { return false }
			state.corruptResetAttempts += 1
			return true
		}
		guard shouldReset else {
			Self.logger.error("ArticlesTable: skipping repeated FTS5 reset after prior corruption attempt this session")
			return
		}
		database.executeStatements(ArticlesDatabase.searchTableDropStatements)
		database.executeStatements("UPDATE works SET searchRowID = NULL;")
		guard isFTSEnabled else { return }
		database.executeStatements(ArticlesDatabase.searchTableCreationStatements)
		DispatchQueue.main.async {
			self.indexUnindexedArticles()
		}
	}

	/// Feed scoping for the search queries, which join `works` and `workState` but not
	/// `shelfMemberships`: feed membership lives only in `shelfMemberships` under Schema v6,
	/// so match it with an `exists` subquery (same form `ArticlesTable+LibrarySearch` uses).
	static func shelfMembershipFeedFilter(feedIDs: Set<String>) -> (sql: String, parameter: String)? {
		guard let feedFilter = SQLiteIDList.clause(column: "sm.feedID", strings: feedIDs) else {
			return nil
		}
		return ("exists (select 1 from shelfMemberships sm where sm.workID = works.workID and \(feedFilter.sql))", feedFilter.parameter)
	}

	func fetchArticlesMatchingOrdered(_ searchString: String, filterClause: (sql: String, parameter: String)? = nil, _ database: FMDatabase) -> [Article] {
		fetchArticleSearchMatchesOrdered(searchString, filterClause: filterClause, includeSnippets: false, database).map(\.article)
	}

	func fetchArticleSearchMatchesOrdered(_ searchString: String, feedIDs: Set<String>, _ database: FMDatabase) -> [ArticleSearchMatch] {
		guard let feedFilter = Self.shelfMembershipFeedFilter(feedIDs: feedIDs) else {
			return []
		}
		return fetchArticleSearchMatchesOrdered(searchString, filterClause: feedFilter, includeSnippets: true, database)
	}

	func fetchArticleSearchMatchesWithArticleIDsOrdered(_ searchString: String, articleIDs: Set<String>, _ database: FMDatabase) -> [ArticleSearchMatch] {
		guard let articleFilter = SQLiteIDList.clause(column: "works.workID", strings: articleIDs) else {
			return []
		}
		return fetchArticleSearchMatchesOrdered(searchString, filterClause: articleFilter, includeSnippets: true, database)
	}

	static func metadataTextSearchClause(for query: String) -> (sql: String, parameters: [AnyObject])? {
		let tokens = query
			.components(separatedBy: .whitespacesAndNewlines)
			.filter { !$0.isEmpty }
		guard !tokens.isEmpty else {
			return nil
		}
		var clauses = [String]()
		var parameters = [AnyObject]()
		clauses.reserveCapacity(tokens.count)
		parameters.reserveCapacity(tokens.count * 3)
		for token in tokens {
			let escaped = token
				.replacingOccurrences(of: "\\", with: "\\\\")
				.replacingOccurrences(of: "%", with: "\\%")
				.replacingOccurrences(of: "_", with: "\\_")
			let pattern = "%\(escaped)%" as AnyObject
			clauses.append("(coalesce(works.title, '') like ? escape '\\' or coalesce(works.summary, '') like ? escape '\\' or coalesce(works.authors, '') like ? escape '\\')")
			parameters.append(pattern)
			parameters.append(pattern)
			parameters.append(pattern)
		}
		return ("(\(clauses.joined(separator: " and ")))", parameters)
	}

	static func hasUnindexedWorks(in database: FMDatabase) -> Bool {
		guard let rs = database.executeQuery("SELECT 1 FROM works WHERE searchRowID IS NULL LIMIT 1;", withArgumentsIn: []) else {
			return false
		}
		defer { rs.close() }
		return rs.next()
	}

	func fetchArticleSearchMatchesOrdered(_ searchString: String, filterClause: (sql: String, parameter: String)? = nil, includeSnippets: Bool, _ database: FMDatabase) -> [ArticleSearchMatch] {
		let ftsAvailable = Self.searchTableExists(in: database)
		var orderedRows = [(articleID: String, snippet: String?)]()
		var seenArticleIDs = Set<String>()

		if ftsAvailable {
			guard let sqlSearchString = sqliteSearchString(with: searchString) else {
				return []
			}
			let selectColumns = includeSnippets
				? "works.workID, snippet(search, 1, char(30), char(31), '…', 24), snippet(search, 0, char(30), char(31), '…', 24)"
				: "works.workID"
			let sql: String
			let searchParameters: [AnyObject]
			if let filterClause {
				sql = "select \(selectColumns) from search join works on works.searchRowID = search.rowid join workState on workState.workID = works.workID where search match ? and \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(filterClause.sql) order by bm25(search) limit 500;"
				searchParameters = [sqlSearchString as AnyObject, filterClause.parameter as AnyObject]
			} else {
				sql = "select \(selectColumns) from search join works on works.searchRowID = search.rowid join workState on workState.workID = works.workID where search match ? and \(TagIgnoreEvaluator.visibleArticlePredicateSQL) order by bm25(search) limit 500;"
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
				if seenArticleIDs.insert(articleID).inserted {
					orderedRows.append((articleID: articleID, snippet: snippet))
				}
			}
			resultSet.close()

			// Partial-index union: also check unindexed works via metadata LIKE so
			// mid-rebuild or paused indexes never silently miss unindexed works.
			if orderedRows.count < 500, Self.hasUnindexedWorks(in: database),
			   let metadata = Self.metadataTextSearchClause(for: searchString) {
				var whereClauses = ["works.searchRowID is null", metadata.sql, TagIgnoreEvaluator.visibleArticlePredicateSQL]
				var params = metadata.parameters
				if let filterClause {
					whereClauses.append(filterClause.sql)
					params.append(filterClause.parameter as AnyObject)
				}
				let fallbackSQL = "select works.workID from works join workState on workState.workID = works.workID where \(whereClauses.joined(separator: " and ")) order by coalesce(works.dateModified, works.datePublished) desc limit 500;"
				if let fallbackRS = database.executeQuery(fallbackSQL, withArgumentsIn: params) {
					while fallbackRS.next() && orderedRows.count < 500 {
						if let articleID = fallbackRS.string(forColumnIndex: 0), seenArticleIDs.insert(articleID).inserted {
							orderedRows.append((articleID: articleID, snippet: nil))
						}
					}
					fallbackRS.close()
				}
			}
		} else {
			guard let metadata = Self.metadataTextSearchClause(for: searchString) else {
				return []
			}
			var whereClauses = [metadata.sql, TagIgnoreEvaluator.visibleArticlePredicateSQL]
			var params = metadata.parameters
			if let filterClause {
				whereClauses.append(filterClause.sql)
				params.append(filterClause.parameter as AnyObject)
			}
			let fallbackSQL = "select works.workID from works join workState on workState.workID = works.workID where \(whereClauses.joined(separator: " and ")) order by coalesce(works.dateModified, works.datePublished) desc limit 500;"
			guard let resultSet = database.executeQuery(fallbackSQL, withArgumentsIn: params) else {
				return []
			}
			while resultSet.next() {
				if let articleID = resultSet.string(forColumnIndex: 0), seenArticleIDs.insert(articleID).inserted {
					orderedRows.append((articleID: articleID, snippet: nil))
				}
			}
			resultSet.close()
		}

		if orderedRows.count > 500 {
			orderedRows = Array(orderedRows.prefix(500))
		}
		guard let articleIDFilter = SQLiteIDList.clause(column: "works.workID", strings: Set(orderedRows.map(\.articleID))) else {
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

	static func normalizedSnippet(_ raw: String?) -> String? {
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

	func articlesWithSQL(_ sql: String, _ parameters: [AnyObject], _ database: FMDatabase, requireBody: Bool = false) -> Set<Article> {
		let signpostState = Self.signposter.beginInterval("Fetch articles")
		let startTime = Date()

		guard let resultSet = database.executeQuery(sql, withArgumentsIn: parameters) else {
			Self.signposter.endInterval("Fetch articles", signpostState, "no result set")
			return Set<Article>()
		}
		let articles = articlesWithResultSet(resultSet, database, requireBody: requireBody)

		let elapsed = Date().timeIntervalSince(startTime)
		Self.signposter.endInterval("Fetch articles", signpostState, "\(articles.count) articles")
		Self.logger.debug("ArticlesTable: fetched \(articles.count, privacy: .public) articles in \(elapsed, privacy: .public) seconds in account \(self.accountID, privacy: .public)")

		// Diagnostic (DEBUG only): this query joins articles to statuses,
		// which silently drops any articles row that lacks a matching
		// statuses row. If a merge inserted articles without corresponding
		// status rows, the join-based fetch above will undercount even
		// though the articles table itself has every row. Compare a raw,
		// join-free count for the same articleIDs against what the join
		// actually returned.
		//
		// The where-clause frequently filters on columns that live on
		// Debug-only join check removed for Schema v6 normalized works/workState/shelfMemberships.

		return articles
	}

	func fetchArticles(_ feedIDs: Set<String>, _ database: FMDatabase) -> Set<Article> {
		guard let filter = Self.shelfMembershipFeedFilter(feedIDs: feedIDs) else {
			return Set<Article>()
		}
		return fetchArticlesWithWhereClause(database, whereClause: filter.sql, parameters: [filter.parameter as AnyObject])
	}

	func fetchUnreadArticles(_ feedIDs: Set<String>, _ limit: Int?, _ database: FMDatabase) -> Set<Article> {
		guard let filter = Self.shelfMembershipFeedFilter(feedIDs: feedIDs) else {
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
		Self.logger.debug("ArticlesTable: fetchUnreadArticles feedIDs=\(feedIDs.count, privacy: .public) whereClause=\(whereClause, privacy: .public)")

		return fetchArticlesWithWhereClause(database, whereClause: whereClause, parameters: [filter.parameter as AnyObject])
	}

	func fetchArticlesForFeedID(_ feedID: String, _ database: FMDatabase) -> Set<Article> {
		let sql = "select \(Self.worksMetadataPresenceColumnsSQL), workState.*, shelfMemberships.feedID as feedID, shelfMemberships.dateAdded as dateAdded, case when exists (select 1 from shelfMemberships sm where sm.workID = works.workID) then coalesce((select min(sm.isAmbrosiaSource) from shelfMemberships sm where sm.workID = works.workID), 0) else works.isAmbrosiaItem end as effectiveIsAmbrosiaItem from shelfMemberships inner join works on works.workID = shelfMemberships.workID inner join workState on workState.workID = works.workID left join workContent on workContent.workID = works.workID where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and shelfMemberships.feedID = ?;"
		return articlesWithSQL(sql, [feedID as AnyObject], database, requireBody: false)
	}

	func fetchReadArticles(_ feedIDs: Set<String>, _ limit: Int?, _ database: FMDatabase) -> Set<Article> {
		guard let filter = Self.shelfMembershipFeedFilter(feedIDs: feedIDs) else {
			return Set<Article>()
		}
		var whereClause = "\(filter.sql) and read=1"
		if let limit = limit {
			whereClause.append(" order by \(Self.logicalDatePublishedSQL) desc limit \(limit)")
		}
		return fetchArticlesWithWhereClause(database, whereClause: whereClause, parameters: [filter.parameter as AnyObject])
	}

	func fetchReadArticlesCount(_ feedIDs: Set<String>, _ database: FMDatabase) -> Int {
		guard let filter = Self.shelfMembershipFeedFilter(feedIDs: feedIDs) else {
			return 0
		}
		let whereClause = "\(filter.sql) and read=1"
		return fetchArticleCountsWithWhereClause(database, whereClause: whereClause, parameters: [filter.parameter as AnyObject])
	}

	func fetchArticles(articleIDs: Set<String>, includeContent: Bool = true, _ database: FMDatabase) -> Set<Article> {
		// Qualified: this query joins `works` and `workState`, which both have a
		// `workID` column, so a bare `workID` is an "ambiguous column name" error
		// (executeQuery returns nil and the fetch silently comes back empty).
		guard let filter = SQLiteIDList.clause(column: "works.workID", strings: articleIDs) else {
			return Set<Article>()
		}
		return fetchArticlesWithWhereClause(database, whereClause: filter.sql, parameters: [filter.parameter as AnyObject], includeHidden: true, includeContent: includeContent)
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
	func fetchArticles(bookKeys: Set<String>, includeContent: Bool = false, _ database: FMDatabase) -> Set<Article> {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.bookKey, strings: bookKeys) else {
			return Set<Article>()
		}
		return fetchArticlesWithWhereClause(database, whereClause: filter.sql, parameters: [filter.parameter as AnyObject], includeHidden: true, includeContent: includeContent)
	}

	func fetchArticles(ao3SeriesID: String, includeContent: Bool = false, _ database: FMDatabase) -> Set<Article> {
		let trimmed = ao3SeriesID.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			return Set<Article>()
		}
		let escaped = trimmed
			.replacingOccurrences(of: "\\", with: "\\\\")
			.replacingOccurrences(of: "%", with: "\\%")
			.replacingOccurrences(of: "_", with: "\\_")
		let pattern = "%\"ao3ID\":\"\(escaped)\"%"
		let candidates = fetchArticlesWithWhereClause(database, whereClause: "\(DatabaseKey.series) LIKE ? ESCAPE '\\'", parameters: [pattern as AnyObject], includeHidden: false, includeContent: includeContent)
		return candidates.filter { article in
			article.series?.contains(where: { $0.ao3ID == trimmed }) == true
		}
	}

	func fetchArticlesSince(_ feedIDs: Set<String>, _ cutoffDate: Date, _ limit: Int?, unreadOnly: Bool = false, _ database: FMDatabase) -> Set<Article> {
		// Used by the Recently Added smart feed: `shelfMemberships.dateAdded`
		// is when the work entered one of the requested shelves, which is what
		// "recently added" means (and what the unread-count queries already
		// filter on). Deliberately not datePublished -- a book's publish/added
		// date on the wire (Calibre's metadata) has no bearing on when you
		// actually got it, unlike a blog post where "published" and
		// "arrived" are close to the same moment.
		guard let filter = SQLiteIDList.clause(column: "sm.feedID", strings: feedIDs) else {
			return Set<Article>()
		}
		var whereClause = "exists (select 1 from shelfMemberships sm where sm.workID = works.workID and \(filter.sql) and sm.dateAdded > ?)"
		if unreadOnly {
			whereClause.append(" and read=0")
		}
		var parameters: [AnyObject] = [filter.parameter as AnyObject, cutoffDate as AnyObject]
		if let limit = limit {
			// Parameters bind in order of appearance, so the ordering subquery's feed list is appended last.
			whereClause.append(" order by (select max(sm.dateAdded) from shelfMemberships sm where sm.workID = works.workID and \(filter.sql)) desc limit \(limit)")
			parameters.append(filter.parameter as AnyObject)
		}
		return fetchArticlesWithWhereClause(database, whereClause: whereClause, parameters: parameters)
	}

	func fetchStarredArticles(_ feedIDs: Set<String>, _ limit: Int?, unreadOnly: Bool = false, _ database: FMDatabase) -> Set<Article> {
		guard let filter = Self.shelfMembershipFeedFilter(feedIDs: feedIDs) else {
			return Set<Article>()
		}
		var whereClause = "\(filter.sql) and starred=1"
		if unreadOnly {
			whereClause.append(" and read=0")
		}
		if let limit = limit {
			whereClause.append(" order by \(Self.logicalDatePublishedSQL) desc limit \(limit)")
		}
		return fetchArticlesWithWhereClause(database, whereClause: whereClause, parameters: [filter.parameter as AnyObject])
	}

	func fetchStarredArticlesCount(_ feedIDs: Set<String>, _ database: FMDatabase) -> Int {
		guard let filter = Self.shelfMembershipFeedFilter(feedIDs: feedIDs) else {
			return 0
		}
		let whereClause = "\(filter.sql) and starred=1"
		return fetchArticleCountsWithWhereClause(database, whereClause: whereClause, parameters: [filter.parameter as AnyObject])
	}

	func fetchLovedArticles(_ feedIDs: Set<String>, _ limit: Int?, unreadOnly: Bool = false, _ database: FMDatabase) -> Set<Article> {
		guard let filter = Self.shelfMembershipFeedFilter(feedIDs: feedIDs) else {
			return Set<Article>()
		}
		var whereClause = "\(filter.sql) and loved=1"
		if unreadOnly {
			whereClause.append(" and read=0")
		}
		if let limit = limit {
			whereClause.append(" order by \(Self.logicalDatePublishedSQL) desc limit \(limit)")
		}
		return fetchArticlesWithWhereClause(database, whereClause: whereClause, parameters: [filter.parameter as AnyObject])
	}

	func fetchLovedArticlesCount(_ feedIDs: Set<String>, _ database: FMDatabase) -> Int {
		guard let filter = Self.shelfMembershipFeedFilter(feedIDs: feedIDs) else {
			return 0
		}
		let whereClause = "\(filter.sql) and loved=1"
		return fetchArticleCountsWithWhereClause(database, whereClause: whereClause, parameters: [filter.parameter as AnyObject])
	}

	func fetchLastOpenedArticles(_ feedIDs: Set<String>, _ limit: Int?, unreadOnly: Bool = false, _ database: FMDatabase) -> Set<Article> {
		guard let filter = Self.shelfMembershipFeedFilter(feedIDs: feedIDs) else {
			return Set<Article>()
		}
		var whereClause = "\(filter.sql) and lastOpenedAt is not null"
		if unreadOnly {
			whereClause.append(" and read=0")
		}
		whereClause.append(" order by lastOpenedAt desc")
		if let limit = limit {
			whereClause.append(" limit \(limit)")
		}
		return fetchArticlesWithWhereClause(database, whereClause: whereClause, parameters: [filter.parameter as AnyObject])
	}

	static func statusesCount(_ database: FMDatabase) -> Int {
		guard let resultSet = database.executeQuery("select count(*) from workState;", withArgumentsIn: nil) else {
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

		if let filter = Self.shelfMembershipFeedFilter(feedIDs: feedIDs) {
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
		guard let feedFilter = Self.shelfMembershipFeedFilter(feedIDs: feedIDs) else {
			return []
		}
		return fetchArticlesMatchingOrdered(searchString, filterClause: feedFilter, database)
	}

	func fetchArticlesMatchingWithArticleIDsOrdered(_ searchString: String, articleIDs: Set<String>, _ database: FMDatabase) -> [Article] {
		guard let articleFilter = SQLiteIDList.clause(column: "works.workID", strings: articleIDs) else {
			return []
		}
		return fetchArticlesMatchingOrdered(searchString, filterClause: articleFilter, database)
	}

	func fetchLastUpdateDates(_ database: FMDatabase) -> [String: Date] {
		guard let resultSet = database.executeQuery("SELECT shelfMemberships.feedID, MAX(\(Self.logicalDatePublishedSQL)) as latestDate FROM shelfMemberships INNER JOIN works ON works.workID = shelfMemberships.workID INNER JOIN workState ON workState.workID = works.workID WHERE \(TagIgnoreEvaluator.visibleArticlePredicateSQL) GROUP BY shelfMemberships.feedID;", withArgumentsIn: []) else {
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
		let now = Date()
		for article in articles {
			let didSucceed = upsertNewArticle(article, firstAddedAt: now, in: database)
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
		Self.logger.debug("ArticlesTable: saveNewArticles attempted=\(articles.count, privacy: .public) totalChanges=\(totalChanges, privacy: .public) failed=\(failedArticleIDs.count, privacy: .public)")
	}

	private func upsertNewArticle(_ article: Article, firstAddedAt: Date, in database: FMDatabase) -> Bool {
		var dictionary = article.databaseDictionary()
		dictionary["firstAddedAt"] = firstAddedAt
		let columns = dictionary.keys.sorted()
		let placeholders = Array(repeating: "?", count: columns.count).joined(separator: ", ")
		let values: [Any] = columns.map { dictionary[$0]! }

		// On conflict, preserve existing contentHTML/contentText/markdown, live AO3 stats,
		// preface fetch date, pending-update/regression columns, firstAddedAt, and searchRowID.
		let preserveExistingOnConflict: Set<String> = [
			DatabaseKey.contentText,
			DatabaseKey.markdown
		]
		let neverUpdateOnConflict: Set<String> = [
			DatabaseKey.workID,
			DatabaseKey.uniqueID,
			"firstAddedAt",
			DatabaseKey.searchRowID,
			DatabaseKey.commentCount,
			DatabaseKey.kudosCount,
			DatabaseKey.bookmarkCount,
			DatabaseKey.hitCount,
			DatabaseKey.lastPrefaceFetchDate,
			DatabaseKey.pendingUpdateDetectedAt,
			DatabaseKey.wordCountRegressionFlaggedAt,
			DatabaseKey.ao3ConfirmedMissingAt
		]

		var assignments = [String]()
		for col in columns where !neverUpdateOnConflict.contains(col) {
			if preserveExistingOnConflict.contains(col) {
				assignments.append("\(col) = COALESCE(works.\(col), excluded.\(col))")
			} else {
				assignments.append("\(col) = COALESCE(excluded.\(col), works.\(col))")
			}
		}
		if assignments.isEmpty {
			assignments.append("bookKey = COALESCE(excluded.bookKey, works.bookKey)")
		}

		let sql = """
		INSERT INTO \(self.name) (\(columns.joined(separator: ", ")))
		VALUES (\(placeholders))
		ON CONFLICT(\(DatabaseKey.workID)) DO UPDATE SET \(assignments.joined(separator: ", "));
		"""
		let didUpsertWork = database.executeUpdate(sql, withArgumentsIn: values)
		if didUpsertWork, let compressed = ContentHTMLCompression.compress(article.contentHTML) {
			upsertWorkContentHTML(compressed, forWorkID: article.articleID, preserveExisting: true, in: database)
		}
		return didUpsertWork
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
		guard var changesDictionary = updatedArticle.changesFrom(fetchedArticle), !changesDictionary.isEmpty else {
			// Not unexpected. There may be no changes.
			return
		}

		let compressedContentHTML = changesDictionary.removeValue(forKey: DatabaseKey.contentHTML)
		if !changesDictionary.isEmpty {
			updateRowsWithDictionary(changesDictionary, whereKey: DatabaseKey.workID, matches: updatedArticle.articleID, database: database)
		}
		if let compressedContentHTML {
			upsertWorkContentHTML(compressedContentHTML, forWorkID: updatedArticle.articleID, preserveExisting: false, in: database)
		}
		if database.hadError() {
			Self.logger.error("ArticlesTable: saveUpdatedArticle failed for articleID \(updatedArticle.articleID, privacy: .public) -- \(database.lastErrorMessage(), privacy: .public)")
		} else {
			let tagKeys: Set<String> = [
				DatabaseKey.fandoms, DatabaseKey.relationships, DatabaseKey.characters,
				DatabaseKey.additionalTags, DatabaseKey.ratings, DatabaseKey.warnings,
				DatabaseKey.categories, DatabaseKey.authors
			]
			let changedKeys = Set(changesDictionary.keys)
			let tagsChanged = !changedKeys.isDisjoint(with: tagKeys)
			let titleChanged = changedKeys.contains(DatabaseKey.title)
			if tagsChanged {
				ArticleTagIndexer.syncTags(for: updatedArticle, in: database)
			}
			if tagsChanged || titleChanged {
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
		articlesCache.withLock { cache in
			for article in articles {
				cache.insert(article, for: ArticleCacheKey(workID: article.articleID, feedID: article.feedID))
			}
		}
	}

	func removeArticles(_ articleIDs: Set<String>, _ database: FMDatabase) {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.workID, strings: articleIDs) else {
			return
		}
		database.executeUpdate("delete from works where \(filter.sql);", withArgumentsIn: [filter.parameter])
		removeArticleIDsFromCache(articleIDs)
	}
}

extension Set where Element == ParsedItem {
	func articleIDs(feedID: String) -> Set<String> {
		return Set<String>(map { $0.articleID(feedID: feedID) })
	}
}
