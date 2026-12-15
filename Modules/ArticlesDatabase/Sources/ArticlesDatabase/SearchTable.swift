//
//  SearchTable.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 2/23/19.
//  Copyright © 2019 Ranchero Software. All rights reserved.
//

import Foundation
import os
import RSCore
import RSDatabase
import RSDatabaseObjC
import Articles
import RSParser

final class ArticleSearchInfo: Hashable, Sendable {
	let articleID: String
	let title: String?
	let contentHTML: String?
	let contentText: String?
	let summary: String?
	let authorsNames: String?
	let searchRowID: Int?
	let titleForIndex: String
	let bodyForIndex: String

	init(articleID: String, title: String?, contentHTML: String?, contentText: String?, summary: String?, authorsNames: String?, searchRowID: Int?) {
		self.articleID = articleID
		self.title = title
		self.authorsNames = authorsNames
		self.contentHTML = contentHTML
		self.contentText = contentText
		self.summary = summary
		self.searchRowID = searchRowID
		self.titleForIndex = (title ?? "").decodingHTMLEntities().normalizedForSearchIndex

		let preferredText: String = {
			if let body = contentHTML, !body.isEmpty {
				return body
			}
			if let body = contentText, !body.isEmpty {
				return body
			}
			return summary ?? ""
		}()

		self.bodyForIndex = {
			// Cap FTS5 input size so multi-million-word works (15-20MB+ HTML) don't stall
			// the SQLite queue with multi-second entity-decoding & HTML-stripping passes.
			let maxFTSInputLength = 500_000
			let boundedText = preferredText.count > maxFTSInputLength
				? String(preferredText.prefix(maxFTSInputLength))
				: preferredText
			let s = boundedText.decodingHTMLEntities()
			let sanitizedBody = s.strippingHTML()

			let combinedBody: String
			if let authorsNames {
				combinedBody = sanitizedBody.appending(" \(authorsNames)")
			} else {
				combinedBody = sanitizedBody
			}
			return combinedBody.normalizedForSearchIndex
		}()
	}

	convenience init(article: Article) {
		let authorsNames: String?
		if let authors = article.authors {
			authorsNames = authors.compactMap({ $0.name }).joined(separator: " ")
		} else {
			authorsNames = nil
		}
		self.init(articleID: article.articleID, title: article.title, contentHTML: article.contentHTML, contentText: article.contentText, summary: article.summary, authorsNames: authorsNames, searchRowID: nil)
	}

	// MARK: Hashable

	public func hash(into hasher: inout Hasher) {
		hasher.combine(articleID)
	}

	// MARK: Equatable

	static func == (lhs: ArticleSearchInfo, rhs: ArticleSearchInfo) -> Bool {
		return lhs.articleID == rhs.articleID && lhs.title == rhs.title && lhs.contentHTML == rhs.contentHTML && lhs.contentText == rhs.contentText && lhs.summary == rhs.summary && lhs.authorsNames == rhs.authorsNames && lhs.searchRowID == rhs.searchRowID
	}
}

final class SearchTable: DatabaseTable, Sendable {
	private struct WeakArticlesTable: Sendable {
		weak var value: ArticlesTable?
	}

	let name = "search"
	private let queue: DatabaseQueue
	private let articlesTableLock = OSAllocatedUnfairLock(initialState: WeakArticlesTable())

	var articlesTable: ArticlesTable? {
		get { articlesTableLock.withLock { $0.value } }
		set { articlesTableLock.withLock { $0.value = newValue } }
	}

	init(queue: DatabaseQueue) {
		self.queue = queue
	}

	func ensureIndexedArticles(for articleIDs: Set<String>) {
		guard !articleIDs.isEmpty else {
			return
		}
		queue.runInTransaction { database in
			self.ensureIndexedArticles(articleIDs, database)
		}
	}

	/// Add to, or update, the search index for articles with specified IDs.
	func ensureIndexedArticles(_ articleIDs: Set<String>, _ database: FMDatabase) {
		guard let articlesTable = articlesTable,
			  articlesTable.isFTSEnabled,
			  ArticlesTable.searchTableExists(in: database) else {
			return
		}
		guard let articleSearchInfos = articlesTable.fetchArticleSearchInfos(articleIDs, in: database) else {
			return
		}

		let unindexedArticles = articleSearchInfos.filter { $0.searchRowID == nil }
		performInitialIndexForArticles(unindexedArticles, database)

		let indexedArticles = articleSearchInfos.filter { $0.searchRowID != nil }
		updateIndexForArticles(indexedArticles, database)
	}

	/// Index new articles.
	func indexNewArticles(_ articles: Set<Article>, _ database: FMDatabase) {
		guard let articlesTable = articlesTable,
			  articlesTable.isFTSEnabled,
			  ArticlesTable.searchTableExists(in: database) else {
			return
		}
		let articleSearchInfos = Set(articles.map { ArticleSearchInfo(article: $0) })
		performInitialIndexForArticles(articleSearchInfos, database)
	}

	/// Index updated articles.
	func indexUpdatedArticles(_ articles: Set<Article>, _ database: FMDatabase) {
		ensureIndexedArticles(articles.articleIDs(), database)
	}
}

// MARK: - Private

private extension SearchTable {

	func performInitialIndexForArticles(_ articles: Set<ArticleSearchInfo>, _ database: FMDatabase) {
		for article in articles {
			performInitialIndex(article, database)
		}
	}

	func performInitialIndex(_ article: ArticleSearchInfo, _ database: FMDatabase) {
		let rowid = insert(article, database)
		articlesTable?.updateRowsWithValue(rowid, valueKey: DatabaseKey.searchRowID, whereKey: DatabaseKey.workID, matches: [article.articleID], database: database)
	}

	func insert(_ article: ArticleSearchInfo, _ database: FMDatabase) -> Int {
		let rowDictionary: DatabaseDictionary = [DatabaseKey.body: article.bodyForIndex, DatabaseKey.title: article.titleForIndex]
		insertRow(rowDictionary, insertType: .normal, in: database)
		return Int(database.lastInsertRowId())
	}

	private struct SearchInfo: Hashable {
		let rowID: Int
		let title: String
		let body: String

		init(row: FMResultSet) {
			self.rowID = Int(row.longLongInt(forColumn: DatabaseKey.rowID))
			self.title = row.swiftString(forColumn: DatabaseKey.title) ?? ""
			self.body = row.swiftString(forColumn: DatabaseKey.body) ?? ""
		}

		// MARK: Hashable

		public func hash(into hasher: inout Hasher) {
			hasher.combine(rowID)
		}
	}

	func updateIndexForArticles(_ articles: Set<ArticleSearchInfo>, _ database: FMDatabase) {
		if articles.isEmpty {
			return
		}
		guard let searchInfos = fetchSearchInfos(articles, database) else {
			// The articles that get here have a non-nil searchRowID, and we should have found rows in the search table for them.
			// But we didn’t. Recover by doing an initial index.
			performInitialIndexForArticles(articles, database)
			return
		}
		let groupedSearchInfos = Dictionary(grouping: searchInfos, by: { $0.rowID })
		let searchInfosDictionary = groupedSearchInfos.mapValues { $0.first! }

		for article in articles {
			updateIndexForArticle(article, searchInfosDictionary, database)
		}
	}

	private func updateIndexForArticle(_ article: ArticleSearchInfo, _ searchInfosDictionary: [Int: SearchInfo], _ database: FMDatabase) {
		guard let searchRowID = article.searchRowID else {
			assertionFailure("Expected article.searchRowID, got nil")
			return
		}
		guard let searchInfo: SearchInfo = searchInfosDictionary[searchRowID] else {
			// Shouldn’t happen. The article has a searchRowID, but we didn’t find that row in the search table.
			// Easy to recover from: just do an initial index, and all’s well.
			performInitialIndex(article, database)
			return
		}

		let title = article.titleForIndex
		if title == searchInfo.title && article.bodyForIndex == searchInfo.body {
			return
		}

		var updateDictionary = DatabaseDictionary()
		if title != searchInfo.title {
			updateDictionary[DatabaseKey.title] = title
		}
		if article.bodyForIndex != searchInfo.body {
			updateDictionary[DatabaseKey.body] = article.bodyForIndex
		}
		updateRowsWithDictionary(updateDictionary, whereKey: DatabaseKey.rowID, matches: searchInfo.rowID, database: database)
	}

	private func fetchSearchInfos(_ articles: Set<ArticleSearchInfo>, _ database: FMDatabase) -> Set<SearchInfo>? {
		let searchRowIDs = articles.compactMap { $0.searchRowID }.map { Int64($0) }
		guard let filter = SQLiteIDList.clause(column: "rowid", integers: searchRowIDs) else {
			return nil
		}
		let sql = "select rowid, title, body from \(name) where \(filter.sql);"
		guard let resultSet = database.executeQuery(sql, withArgumentsIn: [filter.parameter]) else {
			return nil
		}
		return resultSet.mapToSet { SearchInfo(row: $0) }
	}
}

extension String {

	/// Normalizes curly quotes, guillemets, and apostrophes so FTS5's unicode61
	/// tokenizer indexes words inside smart punctuation for plain ASCII queries.
	var normalizedForSearchIndex: String {
		var result = self
		result = result.replacingOccurrences(of: "\u{2018}", with: "'")
		result = result.replacingOccurrences(of: "\u{2019}", with: "'")
		result = result.replacingOccurrences(of: "\u{02BC}", with: "'")
		result = result.replacingOccurrences(of: "\u{201C}", with: " ")
		result = result.replacingOccurrences(of: "\u{201D}", with: " ")
		result = result.replacingOccurrences(of: "\u{201E}", with: " ")
		result = result.replacingOccurrences(of: "\u{201F}", with: " ")
		result = result.replacingOccurrences(of: "\u{00AB}", with: " ")
		result = result.replacingOccurrences(of: "\u{00BB}", with: " ")
		return result
	}
}
