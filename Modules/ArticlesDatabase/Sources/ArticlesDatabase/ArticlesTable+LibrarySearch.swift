//
//  ArticlesTable+LibrarySearch.swift
//  ArticlesDatabase
//
//  SQL compilation for persistent AO3-style LibrarySearchState queries and
//  indexed tag prefix autocomplete.
//

import Foundation
import RSDatabase
import RSDatabaseObjC
import Articles

extension ArticlesTable {

	func fetchArticleSearchMatchesAsync(
		for state: LibrarySearchState,
		feedIDs: Set<String>,
		cancellationToken: SQLiteCancellationToken? = nil,
		_ completion: @escaping @Sendable ([ArticleSearchMatch]) -> Void
	) {
		queue.runInDatabase { database in
			let matches = database.withProgressCancellation(cancellationToken) {
				self.fetchArticleSearchMatches(for: state, feedIDs: feedIDs, database)
			}
			DispatchQueue.main.async {
				completion(matches)
			}
		}
	}

	func fetchTagSuggestionsAsync(
		category: ArticleTagCategory?,
		prefix: String,
		limit: Int,
		feedIDs: Set<String>,
		scopedFandoms: Set<String> = [],
		includeHidden: Bool = false,
		sortOrder: TagSuggestionSortOrder = .mostCommon,
		_ completion: @escaping @Sendable ([TagSuggestion]) -> Void
	) {
		queue.runInDatabase { database in
			let suggestions = self.fetchTagSuggestions(
				category: category,
				prefix: prefix,
				limit: limit,
				feedIDs: feedIDs,
				scopedFandoms: scopedFandoms,
				includeHidden: includeHidden,
				sortOrder: sortOrder,
				database
			)
			DispatchQueue.main.async {
				completion(suggestions)
			}
		}
	}

	func fetchAvailableLanguagesAsync(
		feedIDs: Set<String>,
		includeOrphanedWorks: Bool = false,
		_ completion: @escaping @Sendable ([String]) -> Void
	) {
		queue.runInDatabase { database in
			let languages = self.fetchAvailableLanguages(feedIDs: feedIDs, includeOrphanedWorks: includeOrphanedWorks, database)
			DispatchQueue.main.async {
				completion(languages)
			}
		}
	}

	func fetchArticleSearchMatches(for state: LibrarySearchState, feedIDs: Set<String>, _ database: FMDatabase) -> [ArticleSearchMatch] {
		guard state.hasExecutableCriteria else {
			return []
		}
		if feedIDs.isEmpty && !state.includeOrphanedWorks {
			return []
		}
		let feedFilter = SQLiteIDList.clause(column: "sm.feedID", strings: feedIDs)

		let trimmedQuery = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
		let ftsAvailable = Self.searchTableExists(in: database)
		let sqlSearchString = (ftsAvailable && trimmedQuery.count >= 3) ? sqliteSearchString(with: trimmedQuery) : nil
		let metadataFallback = (!ftsAvailable && trimmedQuery.count >= 3) ? Self.metadataTextSearchClause(for: trimmedQuery) : nil
		let useFTS = sqlSearchString != nil
		let hasTextCriterion = useFTS || metadataFallback != nil

		// If the user typed >= 3 characters that collapsed to an empty query (e.g. punctuation only)
		// and no structured filters are active, return empty rather than scanning everything.
		if !hasTextCriterion && !state.hasActiveFilters {
			return []
		}

		var baseWhereClauses = [String]()
		var baseParameters = [AnyObject]()

		if let feedFilter {
			if state.includeOrphanedWorks {
				baseWhereClauses.append("(exists (select 1 from shelfMemberships sm where sm.workID = works.workID and \(feedFilter.sql)) or not exists (select 1 from shelfMemberships sm where sm.workID = works.workID))")
			} else {
				baseWhereClauses.append("exists (select 1 from shelfMemberships sm where sm.workID = works.workID and \(feedFilter.sql))")
			}
			baseParameters.append(feedFilter.parameter as AnyObject)
		} else {
			baseWhereClauses.append("not exists (select 1 from shelfMemberships sm where sm.workID = works.workID)")
		}
		baseWhereClauses.append(TagIgnoreEvaluator.visibleArticlePredicateSQL)

		appendTagFilterClauses(for: state, whereClauses: &baseWhereClauses, parameters: &baseParameters)
		appendScalarFilterClauses(for: state, whereClauses: &baseWhereClauses, parameters: &baseParameters)

		var whereClauses = [String]()
		var parameters = [AnyObject]()
		if let sqlSearchString {
			whereClauses.append("search match ?")
			parameters.append(sqlSearchString as AnyObject)
		} else if let metadataFallback {
			whereClauses.append(metadataFallback.sql)
			parameters.append(contentsOf: metadataFallback.parameters)
		}
		whereClauses.append(contentsOf: baseWhereClauses)
		parameters.append(contentsOf: baseParameters)

		let selectColumns = useFTS
			? "works.workID, snippet(search, 1, char(30), char(31), '…', 24), snippet(search, 0, char(30), char(31), '…', 24)"
			: "works.workID"
		let fromClause = useFTS
			? "search join works on works.searchRowID = search.rowid join workState on workState.workID = works.workID"
			: "works join workState on workState.workID = works.workID"
		let orderByClause = Self.orderBySQL(for: state.sort, useFTS: useFTS)
		let sql = "select \(selectColumns) from \(fromClause) where \(whereClauses.joined(separator: " and ")) order by \(orderByClause) limit 500;"

		guard let resultSet = database.executeQuery(sql, withArgumentsIn: parameters) else {
			if useFTS {
				let baseErrorCode = database.lastErrorCode() & 0xFF
				if baseErrorCode == 11 || baseErrorCode == 26 {
					Self.logger.error("ArticlesTable: FTS5 search index corrupted (code=\(baseErrorCode, privacy: .public)); resetting search table")
					resetCorruptSearchIndex(in: database)
				}
			}
			return []
		}

		var orderedRows = [(articleID: String, snippet: String?)]()
		var seenArticleIDs = Set<String>()
		while resultSet.next() {
			guard let articleID = resultSet.string(forColumnIndex: 0) else {
				continue
			}
			let snippet = useFTS
				? Self.preferredSnippet(bodySnippet: resultSet.string(forColumnIndex: 1), titleSnippet: resultSet.string(forColumnIndex: 2))
				: nil
			if seenArticleIDs.insert(articleID).inserted {
				orderedRows.append((articleID: articleID, snippet: snippet))
			}
		}
		resultSet.close()

		// Partial-index union: when FTS is enabled but unindexed works exist, also check
		// works.searchRowID IS NULL via metadata LIKE with the same structured filters.
		if useFTS, orderedRows.count < 500, Self.hasUnindexedWorks(in: database),
		   let unindexedMetadata = Self.metadataTextSearchClause(for: trimmedQuery) {
			var fallbackWhere = ["works.searchRowID is null", unindexedMetadata.sql]
			fallbackWhere.append(contentsOf: baseWhereClauses)
			var fallbackParams = unindexedMetadata.parameters
			fallbackParams.append(contentsOf: baseParameters)
			let fallbackOrder = Self.orderBySQL(for: state.sort, useFTS: false)
			let fallbackSQL = "select works.workID from works join workState on workState.workID = works.workID where \(fallbackWhere.joined(separator: " and ")) order by \(fallbackOrder) limit 500;"
			if let fallbackRS = database.executeQuery(fallbackSQL, withArgumentsIn: fallbackParams) {
				while fallbackRS.next() && orderedRows.count < 500 {
					if let articleID = fallbackRS.string(forColumnIndex: 0), seenArticleIDs.insert(articleID).inserted {
						orderedRows.append((articleID: articleID, snippet: nil))
					}
				}
				fallbackRS.close()
			}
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

	func fetchTagSuggestions(
		category: ArticleTagCategory?,
		prefix: String,
		limit: Int,
		feedIDs: Set<String>,
		scopedFandoms: Set<String> = [],
		includeHidden: Bool = false,
		sortOrder: TagSuggestionSortOrder = .mostCommon,
		_ database: FMDatabase
	) -> [TagSuggestion] {
		guard limit > 0,
			  let feedFilter = SQLiteIDList.clause(column: "sm.feedID", strings: feedIDs) else {
			return []
		}

		var whereClauses = ["exists (select 1 from shelfMemberships sm where sm.workID = works.workID and \(feedFilter.sql))"]
		var parameters: [AnyObject] = [feedFilter.parameter as AnyObject]

		if !includeHidden {
			whereClauses.append(TagIgnoreEvaluator.visibleArticlePredicateSQL)
		}

		if let category {
			whereClauses.append("t.category = ?")
			parameters.append(category.rawValue as AnyObject)
		}

		if category != .fandom && !scopedFandoms.isEmpty {
			for fandom in scopedFandoms.sorted() {
				whereClauses.append("exists (select 1 from article_tags af join tags tf on tf.tagID = af.tagID where af.articleID = works.workID and tf.category = 'fandom' and tf.name = ?)")
				parameters.append(fandom as AnyObject)
			}
		}

		let trimmedPrefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmedPrefix.isEmpty {
			let escaped = trimmedPrefix
				.replacingOccurrences(of: "\\", with: "\\\\")
				.replacingOccurrences(of: "%", with: "\\%")
				.replacingOccurrences(of: "_", with: "\\_")
			whereClauses.append("t.name like ? escape '\\'")
			parameters.append("%\(escaped)%" as AnyObject)
		}

		parameters.append(NSNumber(value: limit))

		let statusesJoin = includeHidden ? "" : "join workState on workState.workID = works.workID"
		let sql = """
		select t.name, t.category, count(distinct at.articleID) as articleCount
		from tags t
		join article_tags at on at.tagID = t.tagID
		join works on works.workID = at.articleID
		\(statusesJoin)
		where \(whereClauses.joined(separator: " and "))
		group by t.tagID
		order by \(sortOrder.sqlOrderByClause)
		limit ?;
		"""

		guard let resultSet = database.executeQuery(sql, withArgumentsIn: parameters) else {
			return []
		}
		defer { resultSet.close() }

		var suggestions = [TagSuggestion]()
		while resultSet.next() {
			guard let name = resultSet.string(forColumnIndex: 0),
				  let rawCategory = resultSet.string(forColumnIndex: 1),
				  let resolvedCategory = ArticleTagCategory(rawValue: rawCategory) else {
				continue
			}
			let count = Int(resultSet.int(forColumnIndex: 2))
			suggestions.append(TagSuggestion(name: name, category: resolvedCategory, articleCount: count))
		}
		return suggestions
	}

	func fetchAvailableLanguages(feedIDs: Set<String>, includeOrphanedWorks: Bool = false, _ database: FMDatabase) -> [String] {
		let membershipPredicate: String
		let parameters: [AnyObject]
		if let feedFilter = SQLiteIDList.clause(column: "sm.feedID", strings: feedIDs) {
			membershipPredicate = includeOrphanedWorks
				? "(exists (select 1 from shelfMemberships sm where sm.workID = works.workID and \(feedFilter.sql)) or not exists (select 1 from shelfMemberships sm where sm.workID = works.workID))"
				: "exists (select 1 from shelfMemberships sm where sm.workID = works.workID and \(feedFilter.sql))"
			parameters = [feedFilter.parameter as AnyObject]
		} else if includeOrphanedWorks {
			membershipPredicate = "not exists (select 1 from shelfMemberships sm where sm.workID = works.workID)"
			parameters = []
		} else {
			return []
		}
		let sql = "select distinct works.language from works join workState on workState.workID = works.workID where \(TagIgnoreEvaluator.visibleArticlePredicateSQL) and \(membershipPredicate) and works.language is not null and trim(works.language) != '' order by works.language collate nocase asc;"
		guard let resultSet = database.executeQuery(sql, withArgumentsIn: parameters) else {
			return []
		}
		defer { resultSet.close() }

		var languages = [String]()
		while resultSet.next() {
			if let lang = resultSet.string(forColumnIndex: 0) {
				languages.append(lang)
			}
		}
		return languages
	}

	private func appendTagFilterClauses(
		for state: LibrarySearchState,
		whereClauses: inout [String],
		parameters: inout [AnyObject]
	) {
		for category in ArticleTagCategory.allCases {
			if let included = state.includedTags[category], !included.isEmpty {
				let sorted = included.sorted()
				let subclauses = sorted.map { _ in
					"exists (select 1 from article_tags at join tags t on t.tagID = at.tagID where at.articleID = works.workID and t.category = ? and t.name = ?)"
				}
				whereClauses.append("(\(subclauses.joined(separator: " or ")))")
				for name in sorted {
					parameters.append(category.rawValue as AnyObject)
					parameters.append(name as AnyObject)
				}
			}
			if let excluded = state.excludedTags[category] {
				for name in excluded.sorted() {
					whereClauses.append("not exists (select 1 from article_tags at join tags t on t.tagID = at.tagID where at.articleID = works.workID and t.category = ? and t.name = ?)")
					parameters.append(category.rawValue as AnyObject)
					parameters.append(name as AnyObject)
				}
			}
		}
	}

	private func appendScalarFilterClauses(
		for state: LibrarySearchState,
		whereClauses: inout [String],
		parameters: inout [AnyObject]
	) {
		switch state.completion {
		case .any:
			break
		case .completeOnly:
			whereClauses.append("works.isComplete = 1")
		case .wipOnly:
			whereClauses.append("works.isComplete = 0")
		}

		switch state.crossover {
		case .any:
			break
		case .crossoverOnly:
			whereClauses.append("(select count(*) from article_tags at join tags t on t.tagID = at.tagID where at.articleID = works.workID and t.category = 'fandom') > 1")
		case .singleFandomOnly:
			whereClauses.append("(select count(*) from article_tags at join tags t on t.tagID = at.tagID where at.articleID = works.workID and t.category = 'fandom') = 1")
		}

		if let language = state.language?.trimmingCharacters(in: .whitespacesAndNewlines), !language.isEmpty {
			whereClauses.append("works.language = ? COLLATE NOCASE")
			parameters.append(language as AnyObject)
		}

		if let wordsFrom = state.wordsFrom {
			whereClauses.append("coalesce(works.wordCount, 0) >= ?")
			parameters.append(NSNumber(value: wordsFrom))
		}

		if let wordsTo = state.wordsTo {
			whereClauses.append("works.wordCount is not null and works.wordCount <= ?")
			parameters.append(NSNumber(value: wordsTo))
		}
	}

	private static func orderBySQL(for sort: LibrarySearchSort, useFTS: Bool) -> String {
		switch sort {
		case .relevance:
			return useFTS ? "bm25(search)" : "coalesce(works.dateModified, works.datePublished) desc"
		case .datePublished:
			return "works.datePublished desc"
		case .dateModified:
			return "coalesce(works.dateModified, works.datePublished) desc"
		case .wordCount:
			return "coalesce(works.wordCount, 0) desc"
		case .kudosCount:
			return "coalesce(works.kudosCount, 0) desc"
		case .bookmarkCount:
			return "coalesce(works.bookmarkCount, 0) desc"
		case .hitCount:
			return "coalesce(works.hitCount, 0) desc"
		case .dateBookmarked:
			return "coalesce(works.dateBookmarked, works.datePublished) desc"
		}
	}
}
