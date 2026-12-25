//
//  ArticleTagIndexer.swift
//  ArticlesDatabase
//
//  Maintains normalized `tags` and `article_tags` tables for fast faceted
//  local library filtering and tag prefix autocomplete.
//

import Foundation
import os
import RSDatabase
import RSDatabaseObjC
import Articles

public enum ArticleTagCategory: String, Codable, Sendable, CaseIterable, Hashable {
	case fandom
	case relationship
	case character
	case freeform
	case rating
	case warning
	case category
	case author
	case title
	case work
}

public enum TagSuggestionSortOrder: String, CaseIterable, Sendable, Hashable {
	case mostCommon
	case leastCommon
	case alphabetical

	public var displayTitle: String {
		switch self {
		case .mostCommon: return "Most Common"
		case .leastCommon: return "Least Common"
		case .alphabetical: return "Alphabetical"
		}
	}

	public var sqlOrderByClause: String {
		switch self {
		case .mostCommon:
			return "articleCount desc, lower(t.name) asc"
		case .leastCommon:
			return "articleCount asc, lower(t.name) asc"
		case .alphabetical:
			return "lower(t.name) asc, articleCount desc"
		}
	}

	public func sortsBefore(_ lhs: TagSuggestion, _ rhs: TagSuggestion) -> Bool {
		switch self {
		case .mostCommon:
			if lhs.articleCount != rhs.articleCount {
				return lhs.articleCount > rhs.articleCount
			}
			return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
		case .leastCommon:
			if lhs.articleCount != rhs.articleCount {
				return lhs.articleCount < rhs.articleCount
			}
			return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
		case .alphabetical:
			let cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
			if cmp != .orderedSame {
				return cmp == .orderedAscending
			}
			return lhs.articleCount > rhs.articleCount
		}
	}
}

public struct TagSuggestion: Sendable, Hashable, Identifiable {
	public var id: String { "\(category.rawValue):\(name)" }
	public let name: String
	public let category: ArticleTagCategory
	public let articleCount: Int

	public init(name: String, category: ArticleTagCategory, articleCount: Int) {
		self.name = name
		self.category = category
		self.articleCount = articleCount
	}
}

public struct TagIgnoreRule: Codable, Sendable, Hashable, Identifiable {
	public var id: String { ruleID }
	public let ruleID: String
	public let kind: ArticleTagCategory
	public let value: String
	public let normalizedValue: String
	public let label: String?
	public let createdAt: Date

	public init(
		ruleID: String = UUID().uuidString,
		kind: ArticleTagCategory,
		value: String,
		normalizedValue: String? = nil,
		label: String? = nil,
		createdAt: Date = Date()
	) {
		self.ruleID = ruleID
		self.kind = kind
		self.value = value
		self.normalizedValue = normalizedValue ?? TagNormalizer.normalize(value)
		self.label = label
		self.createdAt = createdAt
	}
}

public struct TagIgnoreImpact: Sendable, Hashable {
	public let totalCount: Int
	public let unreadCount: Int

	public init(totalCount: Int, unreadCount: Int) {
		self.totalCount = totalCount
		self.unreadCount = unreadCount
	}
}

public enum TagNormalizer {
	/// Normalizes tag/author strings identically for `tags.normalizedName` and
	/// `ignoreRules.normalizedValue`: Unicode NFKC, whitespace collapse, and
	/// deterministic case + diacritic folding.
	public static func normalize(_ raw: String) -> String {
		let compatibility = raw.precomposedStringWithCompatibilityMapping
		let collapsed = compatibility
			.components(separatedBy: .whitespacesAndNewlines)
			.filter { !$0.isEmpty }
			.joined(separator: " ")
		return collapsed.folding(
			options: [.caseInsensitive, .diacriticInsensitive],
			locale: Locale(identifier: "en_US_POSIX")
		)
	}
}

enum ArticleTagIndexer {

	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.kyrielie.nectar", category: "ArticleTagIndexer")

	nonisolated static let tableCreationStatements = """
	CREATE TABLE if not EXISTS tags (tagID INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, normalizedName TEXT NOT NULL DEFAULT '', category TEXT NOT NULL, UNIQUE(name, category));
	CREATE TABLE if not EXISTS article_tags (articleID TEXT NOT NULL, tagID INTEGER NOT NULL, PRIMARY KEY (articleID, tagID), FOREIGN KEY (articleID) REFERENCES works(workID) ON DELETE CASCADE, FOREIGN KEY (tagID) REFERENCES tags(tagID) ON DELETE CASCADE);
	CREATE INDEX if not EXISTS article_tags_tagID_index on article_tags(tagID);
	CREATE INDEX if not EXISTS tags_category_name_index on tags(category, name);
	CREATE TRIGGER if not EXISTS works_after_delete_trigger_delete_article_tags AFTER DELETE ON works BEGIN DELETE FROM article_tags WHERE articleID = OLD.workID; END;
	CREATE TABLE if not EXISTS ignoreRules (ruleID TEXT PRIMARY KEY, kind TEXT NOT NULL, value TEXT NOT NULL, normalizedValue TEXT NOT NULL, label TEXT, createdAt REAL NOT NULL, UNIQUE(kind, normalizedValue));
	CREATE INDEX if not EXISTS ignoreRules_kind_normalizedValue_index on ignoreRules(kind, normalizedValue);
	CREATE TABLE if not EXISTS allowlistRules (ruleID TEXT PRIMARY KEY, kind TEXT NOT NULL, value TEXT NOT NULL, normalizedValue TEXT NOT NULL, label TEXT, createdAt REAL NOT NULL, UNIQUE(kind, normalizedValue));
	CREATE INDEX if not EXISTS allowlistRules_kind_normalizedValue_index on allowlistRules(kind, normalizedValue);
	CREATE TABLE if not EXISTS hiddenArticles (articleID TEXT PRIMARY KEY, ruleID TEXT NOT NULL, FOREIGN KEY (articleID) REFERENCES works(workID) ON DELETE CASCADE, FOREIGN KEY (ruleID) REFERENCES ignoreRules(ruleID) ON DELETE CASCADE);
	CREATE INDEX if not EXISTS hiddenArticles_ruleID_index on hiddenArticles(ruleID);
	CREATE TRIGGER if not EXISTS works_after_delete_trigger_delete_hidden_articles AFTER DELETE ON works BEGIN DELETE FROM hiddenArticles WHERE articleID = OLD.workID; END;
	"""

	nonisolated static func syncTags(for article: Article, in database: FMDatabase) {
		syncTags(articleID: article.articleID, pairs: tagPairs(for: article), in: database)
	}

	nonisolated static func syncTags(articleID: String, pairs: [(ArticleTagCategory, String)], in database: FMDatabase) {
		var tagIDCache = [String: Int64]()
		syncTags(articleID: articleID, pairs: pairs, tagIDCache: &tagIDCache, in: database)
	}

	nonisolated static func syncTags(
		articleID: String,
		pairs: [(ArticleTagCategory, String)],
		tagIDCache: inout [String: Int64],
		in database: FMDatabase
	) {
		database.executeUpdate("DELETE FROM article_tags WHERE articleID = ?;", withArgumentsIn: [articleID])
		guard !pairs.isEmpty else {
			return
		}
		var seen = Set<String>()
		for (category, rawName) in pairs {
			let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
			guard !name.isEmpty else {
				continue
			}
			let dedupKey = "\(category.rawValue)\u{0000}\(name)"
			guard seen.insert(dedupKey).inserted else {
				continue
			}
			let tagID: Int64
			if let cachedID = tagIDCache[dedupKey] {
				tagID = cachedID
			} else {
				let normalizedName = TagNormalizer.normalize(name)
				guard let resultSet = database.executeQuery(
					"INSERT INTO tags (name, normalizedName, category) VALUES (?, ?, ?) ON CONFLICT(name, category) DO UPDATE SET normalizedName = excluded.normalizedName RETURNING tagID;",
					withArgumentsIn: [name, normalizedName, category.rawValue]
				) else {
					continue
				}
				defer { resultSet.close() }
				guard resultSet.next() else {
					continue
				}
				tagID = resultSet.longLongInt(forColumnIndex: 0)
				tagIDCache[dedupKey] = tagID
			}
			database.executeUpdate(
				"INSERT OR IGNORE INTO article_tags (articleID, tagID) VALUES (?, ?);",
				withArgumentsIn: [articleID, tagID]
			)
		}
	}

	nonisolated static func backfillNormalizedNames(in database: FMDatabase) {
		guard let resultSet = database.executeQuery("SELECT tagID, name, normalizedName FROM tags WHERE normalizedName = '' OR normalizedName IS NULL;", withArgumentsIn: []) else {
			return
		}
		var updates = [(tagID: Int64, normalizedName: String)]()
		while resultSet.next() {
			let tagID = resultSet.longLongInt(forColumnIndex: 0)
			guard let name = resultSet.string(forColumnIndex: 1) else {
				continue
			}
			let normalizedName = TagNormalizer.normalize(name)
			guard resultSet.string(forColumnIndex: 2) != normalizedName else {
				continue
			}
			updates.append((tagID: tagID, normalizedName: normalizedName))
		}
		resultSet.close()

		guard !updates.isEmpty else {
			return
		}
		let startedTransaction = !database.inTransaction()
		if startedTransaction && !database.beginTransaction() {
			logger.error("ArticleTagIndexer: failed to begin transaction for normalizedName backfill")
			return
		}
		var allSucceeded = true
		for item in updates {
			if !database.executeUpdate(
				"UPDATE tags SET normalizedName = ? WHERE tagID = ?;",
				withArgumentsIn: [item.normalizedName, item.tagID]
			) {
				allSucceeded = false
				break
			}
		}
		if startedTransaction {
			if !allSucceeded || !database.commit() {
				database.rollback()
				logger.error("ArticleTagIndexer: rolled back normalizedName backfill transaction")
				return
			}
		}
		logger.info("ArticleTagIndexer: backfilled normalizedName for \(updates.count, privacy: .public) tags")
	}

	nonisolated static func backfillAllArticles(in database: FMDatabase) {
		let sql = "SELECT workID, fandoms, relationships, characters, additionalTags, ratings, warnings, categories, authors FROM works;"
		backfillArticles(query: sql, arguments: [], in: database)
	}

	nonisolated static func backfillArticles(articleIDs: Set<String>, in database: FMDatabase) {
		guard let filter = SQLiteIDList.clause(column: "workID", strings: articleIDs) else {
			return
		}
		let sql = "SELECT workID, fandoms, relationships, characters, additionalTags, ratings, warnings, categories, authors FROM works WHERE \(filter.sql);"
		backfillArticles(query: sql, arguments: [filter.parameter], in: database)
	}

	nonisolated private static func backfillArticles(query sql: String, arguments: [Any], in database: FMDatabase) {
		guard let resultSet = database.executeQuery(sql, withArgumentsIn: arguments) else {
			return
		}
		var rows = [(articleID: String, pairs: [(ArticleTagCategory, String)])]()
		while resultSet.next() {
			guard let articleID = resultSet.string(forColumnIndex: 0) else {
				continue
			}
			var pairs = [(ArticleTagCategory, String)]()
			appendJSONStrings(resultSet.string(forColumnIndex: 1), category: .fandom, into: &pairs)
			appendJSONStrings(resultSet.string(forColumnIndex: 2), category: .relationship, into: &pairs)
			appendJSONStrings(resultSet.string(forColumnIndex: 3), category: .character, into: &pairs)
			appendJSONStrings(resultSet.string(forColumnIndex: 4), category: .freeform, into: &pairs)
			appendJSONStrings(resultSet.string(forColumnIndex: 5), category: .rating, into: &pairs)
			appendJSONStrings(resultSet.string(forColumnIndex: 6), category: .warning, into: &pairs)
			appendJSONStrings(resultSet.string(forColumnIndex: 7), category: .category, into: &pairs)
			appendAuthorNames(resultSet.string(forColumnIndex: 8), into: &pairs)
			rows.append((articleID: articleID, pairs: pairs))
		}
		resultSet.close()

		let startedTransaction = !database.inTransaction()
		if startedTransaction && !database.beginTransaction() {
			logger.error("ArticleTagIndexer: failed to begin transaction for tag backfill")
			return
		}
		var tagIDCache = [String: Int64]()
		for row in rows {
			syncTags(articleID: row.articleID, pairs: row.pairs, tagIDCache: &tagIDCache, in: database)
		}
		if startedTransaction {
			if !database.commit() {
				database.rollback()
				logger.error("ArticleTagIndexer: rolled back tag backfill transaction")
				return
			}
		}
		logger.info("ArticleTagIndexer: backfilled tags for \(rows.count, privacy: .public) articles")
	}

	nonisolated private static func tagPairs(for article: Article) -> [(ArticleTagCategory, String)] {
		var pairs = [(ArticleTagCategory, String)]()
		if let fandoms = article.fandoms {
			pairs.append(contentsOf: fandoms.map { (.fandom, $0) })
		}
		if let relationships = article.relationships {
			pairs.append(contentsOf: relationships.map { (.relationship, $0) })
		}
		if let characters = article.characters {
			pairs.append(contentsOf: characters.map { (.character, $0) })
		}
		if let additionalTags = article.additionalTags {
			pairs.append(contentsOf: additionalTags.map { (.freeform, $0) })
		}
		if let ratings = article.ratings {
			pairs.append(contentsOf: ratings.map { (.rating, $0) })
		}
		if let warnings = article.warnings {
			pairs.append(contentsOf: warnings.map { (.warning, $0) })
		}
		if let categories = article.categories {
			pairs.append(contentsOf: categories.map { (.category, $0) })
		}
		if let authors = article.authors {
			for author in authors {
				if let name = author.name, !name.isEmpty {
					pairs.append((.author, name))
				}
			}
		}
		return pairs
	}

	nonisolated private static func appendJSONStrings(_ json: String?, category: ArticleTagCategory, into pairs: inout [(ArticleTagCategory, String)]) {
		guard let json, let data = json.data(using: .utf8),
			  let array = try? JSONDecoder().decode([String].self, from: data) else {
			return
		}
		for item in array {
			pairs.append((category, item))
		}
	}

	nonisolated private static func appendAuthorNames(_ json: String?, into pairs: inout [(ArticleTagCategory, String)]) {
		guard let json, let data = json.data(using: .utf8),
			  let authors = try? JSONDecoder().decode([Author].self, from: data) else {
			return
		}
		for author in authors {
			if let name = author.name, !name.isEmpty {
				pairs.append((.author, name))
			}
		}
	}
}
