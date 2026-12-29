//
//  TagIgnoreEvaluator.swift
//  ArticlesDatabase
//
//  Maintains `ignoreRules` and the derived `hiddenArticles` index for
//  display-only tag/metadata blacklisting.
//

import Foundation
import os
import SQLite3
import RSDatabase
import RSDatabaseObjC

enum TagIgnoreEvaluator {

	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.kyrielie.nectar", category: "TagIgnoreEvaluator")
	private static let keepProtectedDefaultsKey = "tagBlacklistKeepProtectedWorksVisible"
	private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

	/// Registers the deterministic `nectar_normalize_tag(text)` SQLite scalar
	/// function so `kind = 'title'` ignore rules fold Unicode case, diacritics,
	/// and whitespace identically to `TagNormalizer.normalize`.
	nonisolated static func registerNormalizeFunction(in database: FMDatabase) {
		guard let rawHandle = database.sqliteHandle() else {
			return
		}
		let handle = OpaquePointer(rawHandle)
		let flags = SQLITE_UTF8 | SQLITE_DETERMINISTIC
		let result = sqlite3_create_function_v2(
			handle,
			"nectar_normalize_tag",
			1,
			flags,
			nil,
			{ context, argc, argv in
				guard argc == 1, let arg = argv?[0] else {
					sqlite3_result_null(context)
					return
				}
				if sqlite3_value_type(arg) == SQLITE_NULL {
					sqlite3_result_null(context)
					return
				}
				guard let cText = sqlite3_value_text(arg) else {
					sqlite3_result_text(context, "", 0, nil)
					return
				}
				let normalized = TagNormalizer.normalize(String(cString: cText))
				normalized.withCString { cString in
					sqlite3_result_text(context, cString, -1, TagIgnoreEvaluator.sqliteTransient)
				}
			},
			nil,
			nil,
			nil
		)
		if result != SQLITE_OK {
			logger.error("TagIgnoreEvaluator: failed to register nectar_normalize_tag (code \(result))")
		}
	}

	private nonisolated static let defaultsLock = NSLock()
	private nonisolated(unsafe) static var _defaults: UserDefaults = .standard

	/// Injectable store for test isolation; defaults to `.standard`.
	nonisolated static var defaults: UserDefaults {
		get { defaultsLock.withLock { _defaults } }
		set { defaultsLock.withLock { _defaults = newValue } }
	}

	/// When `false` (default), blacklisting hides all matching works regardless
	/// of star, love, reading progress, or annotations. When `true`, those
	/// protected works remain visible despite matching a blacklist rule.
	nonisolated static var keepProtectedWorksVisible: Bool {
		get {
			defaults.bool(forKey: keepProtectedDefaultsKey)
		}
		set {
			defaults.set(newValue, forKey: keepProtectedDefaultsKey)
		}
	}

	/// Visibility predicate for user-facing queries joining `works` and `workState`.
	nonisolated static var visibleArticlePredicateSQL: String {
		if keepProtectedWorksVisible {
			return "(works.workID NOT IN (SELECT articleID FROM hiddenArticles) OR workState.starred = 1 OR workState.loved = 1 OR coalesce(workState.readingProgress, 0) > 0 OR EXISTS (SELECT 1 FROM annotations WHERE annotations.articleID = works.workID))"
		} else {
			return "works.workID NOT IN (SELECT articleID FROM hiddenArticles)"
		}
	}

	/// Protected-work check for queries that already have `works` and `workState` in scope.
	nonisolated static let unprotectedPredicateSQL = """
	(workState.starred = 0 AND workState.loved = 0 AND coalesce(workState.readingProgress, 0) <= 0 AND NOT EXISTS (SELECT 1 FROM annotations WHERE annotations.articleID = works.workID))
	"""

	nonisolated static var effectiveUnprotectedPredicateSQL: String {
		keepProtectedWorksVisible ? unprotectedPredicateSQL : "1=1"
	}

	nonisolated static func evaluateHiddenArticles(forArticleIDs articleIDs: Set<String>, in database: FMDatabase) {
		guard !articleIDs.isEmpty else {
			return
		}

		if let filter = SQLiteIDList.clause(column: "articleID", strings: articleIDs) {
			database.executeUpdate(
				"DELETE FROM hiddenArticles WHERE \(filter.sql);",
				withArgumentsIn: [filter.parameter]
			)
		}

		guard hasAnyIgnoreRules(in: database) else {
			return
		}

		if let atFilter = SQLiteIDList.clause(column: "at.articleID", strings: articleIDs) {
			let insertSQL = """
			INSERT OR IGNORE INTO hiddenArticles (articleID, ruleID)
			SELECT at.articleID, MIN(r.ruleID)
			FROM article_tags at
			INNER JOIN tags t ON t.tagID = at.tagID
			INNER JOIN ignoreRules r ON r.kind = t.category AND r.normalizedValue = t.normalizedName
			WHERE \(atFilter.sql)
			GROUP BY at.articleID;
			"""
			database.executeUpdate(insertSQL, withArgumentsIn: [atFilter.parameter])
		}

		if let workFilter = SQLiteIDList.clause(column: "works.workID", strings: articleIDs) {
			let insertWorkSQL = """
			INSERT OR IGNORE INTO hiddenArticles (articleID, ruleID)
			SELECT works.workID, MIN(r.ruleID)
			FROM works
			INNER JOIN ignoreRules r ON r.kind = 'work' AND works.bookKey = ('ao3-work:' || r.normalizedValue)
			WHERE \(workFilter.sql)
			GROUP BY works.workID;
			"""
			database.executeUpdate(insertWorkSQL, withArgumentsIn: [workFilter.parameter])
		}

		if let titleFilter = SQLiteIDList.clause(column: "works.workID", strings: articleIDs) {
			let insertTitleSQL = """
			INSERT OR IGNORE INTO hiddenArticles (articleID, ruleID)
			SELECT works.workID, MIN(r.ruleID)
			FROM works
			INNER JOIN ignoreRules r
				ON r.kind = 'title'
			   AND length(r.normalizedValue) > 0
			   AND works.title IS NOT NULL
			   AND instr(nectar_normalize_tag(works.title), r.normalizedValue) > 0
			WHERE \(titleFilter.sql)
			GROUP BY works.workID;
			"""
			database.executeUpdate(insertTitleSQL, withArgumentsIn: [titleFilter.parameter])
		}

		removeAllowlistedFromHiddenArticles(forArticleIDs: articleIDs, in: database)
	}

	nonisolated static func rebuildAllHiddenArticles(in database: FMDatabase) {
		database.executeUpdate("DELETE FROM hiddenArticles;", withArgumentsIn: [])
		guard hasAnyIgnoreRules(in: database) else {
			return
		}
		let insertSQL = """
		INSERT OR IGNORE INTO hiddenArticles (articleID, ruleID)
		SELECT at.articleID, MIN(r.ruleID)
		FROM article_tags at
		INNER JOIN tags t ON t.tagID = at.tagID
		INNER JOIN ignoreRules r ON r.kind = t.category AND r.normalizedValue = t.normalizedName
		GROUP BY at.articleID;
		"""
		database.executeUpdate(insertSQL, withArgumentsIn: [])

		let insertWorkSQL = """
		INSERT OR IGNORE INTO hiddenArticles (articleID, ruleID)
		SELECT works.workID, MIN(r.ruleID)
		FROM works
		INNER JOIN ignoreRules r ON r.kind = 'work' AND works.bookKey = ('ao3-work:' || r.normalizedValue)
		GROUP BY works.workID;
		"""
		database.executeUpdate(insertWorkSQL, withArgumentsIn: [])

		let insertTitleSQL = """
		INSERT OR IGNORE INTO hiddenArticles (articleID, ruleID)
		SELECT works.workID, MIN(r.ruleID)
		FROM works
		INNER JOIN ignoreRules r
			ON r.kind = 'title'
		   AND length(r.normalizedValue) > 0
		   AND works.title IS NOT NULL
		   AND instr(nectar_normalize_tag(works.title), r.normalizedValue) > 0
		GROUP BY works.workID;
		"""
		database.executeUpdate(insertTitleSQL, withArgumentsIn: [])

		removeAllowlistedFromHiddenArticles(forArticleIDs: nil, in: database)
	}

	nonisolated static func addIgnoreRule(
		kind: ArticleTagCategory,
		value: String,
		label: String? = nil,
		in database: FMDatabase
	) -> TagIgnoreRule? {
		let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
		let normalized = TagNormalizer.normalize(trimmed)
		guard !normalized.isEmpty else {
			return nil
		}

		// Return existing rule if (kind, normalizedValue) already exists.
		if let existing = fetchIgnoreRule(kind: kind, normalizedValue: normalized, in: database) {
			return existing
		}
		if kind != .work && kind != .title {
			// Repair the selected tag's cached normalized value before indexing
			// this rule. The picker counts by the displayed tag name, so a stale
			// normalizedName must not make the rule miss that row.
			database.executeUpdate(
				"UPDATE tags SET normalizedName = ? WHERE category = ? AND name = ?;",
				withArgumentsIn: [normalized, kind.rawValue, trimmed]
			)
		}

		let ruleID = UUID().uuidString
		let createdAt = Date()
		let success = database.executeUpdate(
			"""
			INSERT INTO ignoreRules (ruleID, kind, value, normalizedValue, label, createdAt)
			VALUES (?, ?, ?, ?, ?, ?);
			""",
			withArgumentsIn: [ruleID, kind.rawValue, trimmed, normalized, label as Any, createdAt.timeIntervalSince1970]
		)
		guard success else {
			logger.error("TagIgnoreEvaluator: failed to insert ignoreRule -- \(database.lastErrorMessage() ?? "unknown error", privacy: .public)")
			return nil
		}

		// Incrementally mark matching articles as hidden.
		if kind == .work {
			let insertWorkSQL = """
			INSERT OR IGNORE INTO hiddenArticles (articleID, ruleID)
			SELECT DISTINCT works.workID, ?
			FROM works
			WHERE works.bookKey = ('ao3-work:' || ?);
			"""
			database.executeUpdate(insertWorkSQL, withArgumentsIn: [ruleID, normalized])
		} else if kind == .title {
			let insertTitleSQL = """
			INSERT OR IGNORE INTO hiddenArticles (articleID, ruleID)
			SELECT DISTINCT works.workID, ?
			FROM works
			WHERE works.title IS NOT NULL
			  AND length(?) > 0
			  AND instr(nectar_normalize_tag(works.title), ?) > 0;
			"""
			database.executeUpdate(insertTitleSQL, withArgumentsIn: [ruleID, normalized, normalized])
			removeAllowlistedFromHiddenArticles(forArticleIDs: nil, in: database)
		} else {
			let insertHiddenSQL = """
			INSERT OR IGNORE INTO hiddenArticles (articleID, ruleID)
			SELECT DISTINCT at.articleID, ?
			FROM article_tags at
			INNER JOIN tags t ON t.tagID = at.tagID
			WHERE t.category = ? AND t.normalizedName = ?;
			"""
			database.executeUpdate(insertHiddenSQL, withArgumentsIn: [ruleID, kind.rawValue, normalized])
			removeAllowlistedFromHiddenArticles(forArticleIDs: nil, in: database)
		}

		return TagIgnoreRule(
			ruleID: ruleID,
			kind: kind,
			value: trimmed,
			normalizedValue: normalized,
			label: label,
			createdAt: createdAt
		)
	}

	nonisolated static func removeIgnoreRule(ruleID: String, in database: FMDatabase) {
		database.executeUpdate("DELETE FROM ignoreRules WHERE ruleID = ?;", withArgumentsIn: [ruleID])
		rebuildAllHiddenArticles(in: database)
	}

	nonisolated static func removeIgnoreRule(kind: ArticleTagCategory, value: String, in database: FMDatabase) {
		let normalized = TagNormalizer.normalize(value)
		guard !normalized.isEmpty else {
			return
		}
		database.executeUpdate(
			"DELETE FROM ignoreRules WHERE kind = ? AND normalizedValue = ?;",
			withArgumentsIn: [kind.rawValue, normalized]
		)
		rebuildAllHiddenArticles(in: database)
	}

	nonisolated static func clearAllIgnoreRules(in database: FMDatabase) {
		database.executeUpdate("DELETE FROM ignoreRules;", withArgumentsIn: [])
		database.executeUpdate("DELETE FROM hiddenArticles;", withArgumentsIn: [])
	}

	nonisolated static func fetchIgnoreRules(in database: FMDatabase) -> [TagIgnoreRule] {
		let sql = "SELECT ruleID, kind, value, normalizedValue, label, createdAt FROM ignoreRules ORDER BY createdAt DESC, value COLLATE NOCASE ASC;"
		guard let resultSet = database.executeQuery(sql, withArgumentsIn: []) else {
			return []
		}
		defer { resultSet.close() }

		var rules = [TagIgnoreRule]()
		while resultSet.next() {
			guard let ruleID = resultSet.string(forColumnIndex: 0),
				  let kindRaw = resultSet.string(forColumnIndex: 1),
				  let kind = ArticleTagCategory(rawValue: kindRaw),
				  let value = resultSet.string(forColumnIndex: 2),
				  let normalizedValue = resultSet.string(forColumnIndex: 3) else {
				continue
			}
			let label = resultSet.string(forColumnIndex: 4)
			let createdAt = Date(timeIntervalSince1970: resultSet.double(forColumnIndex: 5))
			rules.append(TagIgnoreRule(
				ruleID: ruleID,
				kind: kind,
				value: value,
				normalizedValue: normalizedValue,
				label: label,
				createdAt: createdAt
			))
		}
		return rules
	}

	nonisolated static func hiddenArticleCount(in database: FMDatabase) -> Int {
		let sql = """
		SELECT COUNT(DISTINCT works.workID)
		FROM works
		INNER JOIN workState ON workState.workID = works.workID
		INNER JOIN hiddenArticles ON hiddenArticles.articleID = works.workID
		WHERE \(effectiveUnprotectedPredicateSQL);
		"""
		guard let resultSet = database.executeQuery(sql, withArgumentsIn: []) else {
			return 0
		}
		defer { resultSet.close() }
		return resultSet.next() ? Int(resultSet.longLongInt(forColumnIndex: 0)) : 0
	}

	nonisolated static func impactOfRule(kind: ArticleTagCategory, value: String, in database: FMDatabase) -> TagIgnoreImpact {
		let normalized = TagNormalizer.normalize(value)
		guard !normalized.isEmpty else {
			return TagIgnoreImpact(totalCount: 0, unreadCount: 0)
		}
		let sql: String
		let arguments: [Any]
		if kind == .work {
			sql = """
			SELECT
				COUNT(DISTINCT works.workID),
				COUNT(DISTINCT CASE WHEN workState.read = 0 THEN works.workID ELSE NULL END)
			FROM works
			INNER JOIN workState ON workState.workID = works.workID
			WHERE works.bookKey = ('ao3-work:' || ?)
			  AND \(effectiveUnprotectedPredicateSQL);
			"""
			arguments = [normalized]
		} else if kind == .title {
			sql = """
			SELECT
				COUNT(DISTINCT works.workID),
				COUNT(DISTINCT CASE WHEN workState.read = 0 THEN works.workID ELSE NULL END)
			FROM works
			INNER JOIN workState ON workState.workID = works.workID
			WHERE works.title IS NOT NULL
			  AND instr(nectar_normalize_tag(works.title), ?) > 0
			  AND \(effectiveUnprotectedPredicateSQL);
			"""
			arguments = [normalized]
		} else {
			sql = """
			SELECT
				COUNT(DISTINCT works.workID),
				COUNT(DISTINCT CASE WHEN workState.read = 0 THEN works.workID ELSE NULL END)
			FROM article_tags at
			INNER JOIN tags t ON t.tagID = at.tagID
			INNER JOIN works ON works.workID = at.articleID
			INNER JOIN workState ON workState.workID = works.workID
			WHERE t.category = ? AND (t.normalizedName = ? OR t.name = ?)
			  AND \(effectiveUnprotectedPredicateSQL);
			"""
			arguments = [kind.rawValue, normalized, value.trimmingCharacters(in: .whitespacesAndNewlines)]
		}
		guard let resultSet = database.executeQuery(sql, withArgumentsIn: arguments) else {
			return TagIgnoreImpact(totalCount: 0, unreadCount: 0)
		}
		defer { resultSet.close() }
		if resultSet.next() {
			return TagIgnoreImpact(
				totalCount: Int(resultSet.longLongInt(forColumnIndex: 0)),
				unreadCount: Int(resultSet.longLongInt(forColumnIndex: 1))
			)
		}
		return TagIgnoreImpact(totalCount: 0, unreadCount: 0)
	}

	nonisolated static func hiddenArticleIDs(among articleIDs: Set<String>, in database: FMDatabase) -> Set<String> {
		guard !articleIDs.isEmpty,
			  let filter = SQLiteIDList.clause(column: "works.workID", strings: articleIDs) else {
			return Set()
		}
		let sql = """
		SELECT works.workID
		FROM works
		INNER JOIN workState ON workState.workID = works.workID
		INNER JOIN hiddenArticles ON hiddenArticles.articleID = works.workID
		WHERE \(filter.sql)
		  AND \(effectiveUnprotectedPredicateSQL);
		"""
		guard let resultSet = database.executeQuery(sql, withArgumentsIn: [filter.parameter]) else {
			return Set()
		}
		defer { resultSet.close() }
		var hidden = Set<String>()
		while resultSet.next() {
			if let articleID = resultSet.string(forColumnIndex: 0) {
				hidden.insert(articleID)
			}
		}
		return hidden
	}

	// MARK: - Allowlist Rules

	nonisolated static func fetchAllowlistRules(in database: FMDatabase) -> [TagIgnoreRule] {
		let sql = "SELECT ruleID, kind, value, normalizedValue, label, createdAt FROM allowlistRules ORDER BY createdAt DESC, value COLLATE NOCASE ASC;"
		guard let resultSet = database.executeQuery(sql, withArgumentsIn: []) else {
			return []
		}
		defer { resultSet.close() }

		var rules = [TagIgnoreRule]()
		while resultSet.next() {
			guard let ruleID = resultSet.string(forColumnIndex: 0),
				  let kindRaw = resultSet.string(forColumnIndex: 1),
				  let kind = ArticleTagCategory(rawValue: kindRaw),
				  let value = resultSet.string(forColumnIndex: 2),
				  let normalizedValue = resultSet.string(forColumnIndex: 3) else {
				continue
			}
			let label = resultSet.string(forColumnIndex: 4)
			let createdAt = Date(timeIntervalSince1970: resultSet.double(forColumnIndex: 5))
			rules.append(TagIgnoreRule(
				ruleID: ruleID,
				kind: kind,
				value: value,
				normalizedValue: normalizedValue,
				label: label,
				createdAt: createdAt
			))
		}
		return rules
	}

	nonisolated static func addAllowlistRule(
		kind: ArticleTagCategory,
		value: String,
		label: String? = nil,
		in database: FMDatabase
	) -> TagIgnoreRule? {
		let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
		let normalized = TagNormalizer.normalize(trimmed)
		guard !normalized.isEmpty else {
			return nil
		}

		if let existing = fetchAllowlistRule(kind: kind, normalizedValue: normalized, in: database) {
			return existing
		}

		let ruleID = UUID().uuidString
		let createdAt = Date()
		let success = database.executeUpdate(
			"""
			INSERT INTO allowlistRules (ruleID, kind, value, normalizedValue, label, createdAt)
			VALUES (?, ?, ?, ?, ?, ?);
			""",
			withArgumentsIn: [ruleID, kind.rawValue, trimmed, normalized, label as Any, createdAt.timeIntervalSince1970]
		)
		guard success else {
			logger.error("TagIgnoreEvaluator: failed to insert allowlistRule -- \(database.lastErrorMessage() ?? "unknown error", privacy: .public)")
			return nil
		}

		rebuildAllHiddenArticles(in: database)
		return TagIgnoreRule(
			ruleID: ruleID,
			kind: kind,
			value: trimmed,
			normalizedValue: normalized,
			label: label,
			createdAt: createdAt
		)
	}

	nonisolated static func removeAllowlistRule(ruleID: String, in database: FMDatabase) {
		database.executeUpdate("DELETE FROM allowlistRules WHERE ruleID = ?;", withArgumentsIn: [ruleID])
		rebuildAllHiddenArticles(in: database)
	}

	nonisolated static func removeAllowlistRule(kind: ArticleTagCategory, value: String, in database: FMDatabase) {
		let normalized = TagNormalizer.normalize(value)
		guard !normalized.isEmpty else {
			return
		}
		database.executeUpdate(
			"DELETE FROM allowlistRules WHERE kind = ? AND normalizedValue = ?;",
			withArgumentsIn: [kind.rawValue, normalized]
		)
		rebuildAllHiddenArticles(in: database)
	}

	nonisolated static func clearAllAllowlistRules(in database: FMDatabase) {
		database.executeUpdate("DELETE FROM allowlistRules;", withArgumentsIn: [])
		rebuildAllHiddenArticles(in: database)
	}

	// MARK: - Private

	nonisolated private static func hasAnyIgnoreRules(in database: FMDatabase) -> Bool {
		guard let resultSet = database.executeQuery("SELECT 1 FROM ignoreRules LIMIT 1;", withArgumentsIn: []) else {
			return false
		}
		defer { resultSet.close() }
		return resultSet.next()
	}

	nonisolated private static func hasAnyAllowlistRules(in database: FMDatabase) -> Bool {
		guard let resultSet = database.executeQuery("SELECT 1 FROM allowlistRules LIMIT 1;", withArgumentsIn: []) else {
			return false
		}
		defer { resultSet.close() }
		return resultSet.next()
	}

	/// Removes `hiddenArticles` entries caused by tag/fandom/author ignore rules when
	/// the article carries any tag matching `allowlistRules`. Explicit per-work ignores
	/// (`ignoreRules.kind = 'work'`) are preserved.
	nonisolated private static func removeAllowlistedFromHiddenArticles(forArticleIDs articleIDs: Set<String>?, in database: FMDatabase) {
		guard hasAnyAllowlistRules(in: database) else {
			return
		}
		let allowlistMatchSQL = """
		articleID IN (
			SELECT DISTINCT at.articleID
			FROM article_tags at
			INNER JOIN tags t ON t.tagID = at.tagID
			INNER JOIN allowlistRules w ON w.kind = t.category AND w.normalizedValue = t.normalizedName
		)
		AND ruleID IN (SELECT ruleID FROM ignoreRules WHERE kind != 'work')
		AND NOT EXISTS (
			SELECT 1
			FROM works a
			INNER JOIN ignoreRules explicitWork ON explicitWork.kind = 'work'
				AND a.bookKey = ('ao3-work:' || explicitWork.normalizedValue)
			WHERE a.workID = hiddenArticles.articleID
		)
		"""
		if let articleIDs, !articleIDs.isEmpty, let filter = SQLiteIDList.clause(column: "articleID", strings: articleIDs) {
			database.executeUpdate(
				"DELETE FROM hiddenArticles WHERE \(filter.sql) AND \(allowlistMatchSQL);",
				withArgumentsIn: [filter.parameter]
			)
		} else {
			database.executeUpdate(
				"DELETE FROM hiddenArticles WHERE \(allowlistMatchSQL);",
				withArgumentsIn: []
			)
		}
	}

	nonisolated private static func fetchAllowlistRule(kind: ArticleTagCategory, normalizedValue: String, in database: FMDatabase) -> TagIgnoreRule? {
		fetchRule(fromTable: "allowlistRules", kind: kind, normalizedValue: normalizedValue, in: database)
	}

	nonisolated private static func fetchIgnoreRule(kind: ArticleTagCategory, normalizedValue: String, in database: FMDatabase) -> TagIgnoreRule? {
		fetchRule(fromTable: "ignoreRules", kind: kind, normalizedValue: normalizedValue, in: database)
	}

	nonisolated private static func fetchRule(fromTable table: String, kind: ArticleTagCategory, normalizedValue: String, in database: FMDatabase) -> TagIgnoreRule? {
		let sql = "SELECT ruleID, kind, value, normalizedValue, label, createdAt FROM \(table) WHERE kind = ? AND normalizedValue = ? LIMIT 1;"
		guard let resultSet = database.executeQuery(sql, withArgumentsIn: [kind.rawValue, normalizedValue]) else {
			return nil
		}
		defer { resultSet.close() }
		guard resultSet.next(),
			  let ruleID = resultSet.string(forColumnIndex: 0),
			  let kindRaw = resultSet.string(forColumnIndex: 1),
			  let parsedKind = ArticleTagCategory(rawValue: kindRaw),
			  let value = resultSet.string(forColumnIndex: 2),
			  let parsedNormalized = resultSet.string(forColumnIndex: 3) else {
			return nil
		}
		return TagIgnoreRule(
			ruleID: ruleID,
			kind: parsedKind,
			value: value,
			normalizedValue: parsedNormalized,
			label: resultSet.string(forColumnIndex: 4),
			createdAt: Date(timeIntervalSince1970: resultSet.double(forColumnIndex: 5))
		)
	}
}
