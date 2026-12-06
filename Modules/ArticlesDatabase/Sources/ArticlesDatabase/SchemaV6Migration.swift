//
//  SchemaV6Migration.swift
//  ArticlesDatabase
//
//  One-time removable v5 -> v6 migration.
//  Runs in a single pure set-based SQL transaction (no Swift row-by-row loops,
//  no synchronous FTS5 rebuild).
//

import Foundation
import os
import RSDatabase
import RSDatabaseObjC

enum SchemaV6MigrationError: Error, Equatable, CustomStringConvertible {
	case unsupportedVersion(UInt32)
	case missingLegacyTables([String])
	case sqlFailed(String)

	var description: String {
		switch self {
		case .unsupportedVersion(let version):
			return "unsupported database version \(version); only version 5 migrates to 6"
		case .missingLegacyTables(let tables):
			return "version 5 database is missing legacy tables: \(tables.joined(separator: ", "))"
		case .sqlFailed(let message):
			return "migration SQL failed: \(message)"
		}
	}
}

enum SchemaV6Migration {
	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "ArticlesDatabase", category: "SchemaV6Migration")

	/// Shared SQL CASE expression for deriving `workID` from a v5 `articles` row (`a`).
	/// Uses `substr(...) = ...` (case-sensitive, matching Swift `hasPrefix`) instead of `LIKE`.
	static let workIDDerivationSQLExpression = """
		CASE
			WHEN substr(a.bookKey, 1, 9) = 'ao3-work:' AND length(a.bookKey) > 9 THEN a.bookKey
			WHEN substr(a.uniqueID, 1, 19) = 'series-placeholder-' THEN a.uniqueID
			WHEN COALESCE(a.isAmbrosiaItem, 0) != 0 THEN 'ambrosia:' || a.uniqueID
			ELSE 'feed-item:' || a.articleID
		END
		"""

	/// Legacy v5 tables the migration reads and then drops. All three must exist.
	static let requiredLegacyTables = ["articles", "statuses", "bookState"]

	/// Runs the v5 -> v6 migration. Only a last-release database (`user_version == 5`) with
	/// all legacy tables present is supported; databases at versions 1 to 4 are out of scope.
	///
	/// All-or-nothing: the SQL, the tag/hidden-article rebuild and the `user_version` stamp run
	/// in one transaction (`PRAGMA user_version` is transactional), so on any failure the
	/// legacy tables and the version are left exactly as found and the next launch retries.
	static func migrateIfNeeded(in database: FMDatabase, existingVersion: UInt32, searchTableCreationStatement: String) -> Result<Void, SchemaV6MigrationError> {
		guard existingVersion == 5 else {
			logger.fault("SchemaV6Migration: unsupported ancestor user_version \(existingVersion, privacy: .public); only 5 migrates to 6. Leaving database untouched.")
			return .failure(.unsupportedVersion(existingVersion))
		}

		let missing = missingLegacyTables(in: database)
		guard missing.isEmpty else {
			logger.fault("SchemaV6Migration: v5 database is missing legacy tables \(missing.joined(separator: ","), privacy: .public). Leaving database untouched.")
			return .failure(.missingLegacyTables(missing))
		}

		logger.info("SchemaV6Migration: starting v5 -> v6 migration")

		guard database.beginTransaction() else {
			let message = database.lastErrorMessage() ?? "unknown error"
			logger.fault("SchemaV6Migration: could not begin transaction -- \(message, privacy: .public)")
			return .failure(.sqlFailed(message))
		}

		guard runMigrationSQL(in: database, searchTableCreationStatement: searchTableCreationStatement) else {
			let message = database.lastErrorMessage() ?? "unknown error"
			logger.fault("SchemaV6Migration: failed v5 -> v6 migration, rolling back -- \(message, privacy: .public)")
			database.rollback()
			return .failure(.sqlFailed(message))
		}

		ArticleTagIndexer.backfillAllArticles(in: database)
		TagIgnoreEvaluator.rebuildAllHiddenArticles(in: database)
		database.setUserVersion(6)

		guard database.commit() else {
			let message = database.lastErrorMessage() ?? "unknown error"
			logger.fault("SchemaV6Migration: commit failed, rolling back -- \(message, privacy: .public)")
			database.rollback()
			return .failure(.sqlFailed(message))
		}

		logger.info("SchemaV6Migration: completed v5 -> v6 migration")
		return .success(())
	}

	private static func missingLegacyTables(in database: FMDatabase) -> [String] {
		var existing = Set<String>()
		if let resultSet = database.executeQuery("SELECT name FROM sqlite_master WHERE type = 'table';", withArgumentsIn: []) {
			while resultSet.next() {
				if let name = resultSet.string(forColumn: "name") {
					existing.insert(name)
				}
			}
			resultSet.close()
		}
		return requiredLegacyTables.filter { !existing.contains($0) }
	}

	private static func runMigrationSQL(in database: FMDatabase, searchTableCreationStatement: String) -> Bool {
		let statements = """
		CREATE TEMP TABLE IF NOT EXISTS v5_map (
			oldArticleID TEXT PRIMARY KEY,
			workID TEXT NOT NULL,
			feedID TEXT NOT NULL,
			uniqueID TEXT NOT NULL,
			isAmbrosiaItem BOOL NOT NULL
		);

		DELETE FROM v5_map;

		INSERT INTO v5_map (oldArticleID, workID, feedID, uniqueID, isAmbrosiaItem)
		SELECT
			a.articleID,
			\(workIDDerivationSQLExpression) AS workID,
			a.feedID,
			a.uniqueID,
			COALESCE(a.isAmbrosiaItem, 0)
		FROM articles a;

		INSERT OR IGNORE INTO shelfMemberships (feedID, workID, dateAdded, sourceUniqueID, isAmbrosiaSource)
		SELECT
			m.feedID,
			m.workID,
			COALESCE(MIN(s.dateArrived), 0),
			MIN(m.uniqueID),
			MAX(m.isAmbrosiaItem)
		FROM v5_map m
		LEFT JOIN statuses s ON s.articleID = m.oldArticleID
		GROUP BY m.feedID, m.workID;

		WITH ranked AS (
			SELECT
				m.workID,
				a.uniqueID,
				a.title,
				a.contentHTML,
				a.contentText,
				a.markdown,
				a.url,
				a.externalURL,
				a.summary,
				a.imageURL,
				a.bannerImageURL,
				a.datePublished,
				a.dateModified,
				a.authors,
				a.wordCount,
				a.chapterCurrent,
				a.chapterTotal,
				a.isComplete,
				a.fandoms,
				a.relationships,
				a.characters,
				a.ratings,
				a.warnings,
				a.categories,
				a.additionalTags,
				a.series,
				a.isRestricted,
				a.language,
				a.collections,
				a.lastPrefaceFetchDate,
				a.isAmbrosiaItem,
				a.bookKey,
				ROW_NUMBER() OVER (
					PARTITION BY m.workID
					ORDER BY
						(a.contentHTML IS NOT NULL) DESC,
						COALESCE(a.lastPrefaceFetchDate, 0) DESC,
						COALESCE(a.dateModified, 0) DESC,
						a.rowid DESC
				) AS rn
			FROM v5_map m
			INNER JOIN articles a ON a.articleID = m.oldArticleID
		),
		pending_updates AS (
			SELECT
				m.workID,
				a.pendingUpdateContentHTML,
				a.pendingUpdateDetectedAt,
				ROW_NUMBER() OVER (
					PARTITION BY m.workID
					ORDER BY
						(a.pendingUpdateContentHTML IS NOT NULL) DESC,
						COALESCE(a.pendingUpdateDetectedAt, 0) DESC,
						a.rowid DESC
				) AS rn
			FROM v5_map m
			INNER JOIN articles a ON a.articleID = m.oldArticleID
		),
		coalesced AS (
			SELECT
				m.workID,
				MAX(a.wordCountRegressionFlaggedAt) AS wordCountRegressionFlaggedAt,
				MAX(a.ao3ConfirmedMissingAt) AS ao3ConfirmedMissingAt,
				MAX(a.kudosCount) AS kudosCount,
				MAX(a.hitCount) AS hitCount,
				MAX(a.commentCount) AS commentCount,
				MAX(a.bookmarkCount) AS bookmarkCount,
				MAX(a.dateBookmarked) AS dateBookmarked,
				COALESCE(MIN(s.dateArrived), 0) AS firstAddedAt
			FROM v5_map m
			INNER JOIN articles a ON a.articleID = m.oldArticleID
			LEFT JOIN statuses s ON s.articleID = m.oldArticleID
			GROUP BY m.workID
		)
		INSERT OR IGNORE INTO works (
			workID, uniqueID, title, contentHTML, contentText, markdown,
			url, externalURL, summary, imageURL, bannerImageURL,
			datePublished, dateModified, searchRowID, authors,
			wordCount, chapterCurrent, chapterTotal, isComplete,
			fandoms, relationships, characters, ratings, warnings,
			categories, additionalTags, series, commentCount, kudosCount,
			bookmarkCount, hitCount, isRestricted, language, collections,
			dateBookmarked, lastPrefaceFetchDate, isAmbrosiaItem, bookKey,
			firstAddedAt, pendingUpdateContentHTML, pendingUpdateDetectedAt,
			wordCountRegressionFlaggedAt, ao3ConfirmedMissingAt
		)
		SELECT
			r.workID, r.uniqueID, r.title, r.contentHTML, r.contentText, r.markdown,
			r.url, r.externalURL, r.summary, r.imageURL, r.bannerImageURL,
			r.datePublished, r.dateModified, NULL, r.authors,
			r.wordCount, r.chapterCurrent, r.chapterTotal, r.isComplete,
			r.fandoms, r.relationships, r.characters, r.ratings, r.warnings,
			r.categories, r.additionalTags, r.series, c.commentCount, c.kudosCount,
			c.bookmarkCount, c.hitCount, r.isRestricted, r.language, r.collections,
			c.dateBookmarked, r.lastPrefaceFetchDate, COALESCE(r.isAmbrosiaItem, 0),
			COALESCE(NULLIF(r.bookKey, ''), r.workID),
			c.firstAddedAt, pu.pendingUpdateContentHTML, pu.pendingUpdateDetectedAt,
			c.wordCountRegressionFlaggedAt, c.ao3ConfirmedMissingAt
		FROM ranked r
		INNER JOIN coalesced c ON c.workID = r.workID
		LEFT JOIN pending_updates pu ON pu.workID = r.workID AND pu.rn = 1
		WHERE r.rn = 1;

		WITH state_sources AS (
			SELECT
				m.workID,
				COALESCE(s.read, 0) AS read,
				COALESCE(s.starred, 0) AS starred,
				COALESCE(s.loved, 0) AS loved,
				COALESCE(s.scrollPosition, 0) AS scrollPosition,
				s.readingProgress AS readingProgress,
				s.lastOpenedAt AS lastOpenedAt,
				COALESCE(s.lastOpenedAt, 0) AS updatedAt,
				NULL AS kudosAttemptedAt,
				0 AS kudosAttemptedAuthenticated
			FROM v5_map m
			INNER JOIN statuses s ON s.articleID = m.oldArticleID
			UNION ALL
			SELECT
				w.workID,
				COALESCE(b.read, 0),
				COALESCE(b.starred, 0),
				COALESCE(b.loved, 0),
				COALESCE(b.scrollPosition, 0),
				b.readingProgress,
				b.lastOpenedAt,
				COALESCE(b.updatedAt, 0),
				b.kudosAttemptedAt,
				COALESCE(b.kudosAttemptedAuthenticated, 0)
			FROM works w
			INNER JOIN bookState b ON b.bookKey = w.bookKey OR b.bookKey = w.workID
		),
		latest_progress AS (
			SELECT
				workID,
				scrollPosition,
				readingProgress,
				ROW_NUMBER() OVER (
					PARTITION BY workID
					ORDER BY
						(readingProgress IS NOT NULL OR scrollPosition > 0) DESC,
						COALESCE(lastOpenedAt, 0) DESC,
						COALESCE(updatedAt, 0) DESC,
						COALESCE(readingProgress, -1) DESC
				) AS rn
			FROM state_sources
		),
		agg_state AS (
			SELECT
				workID,
				MAX(read) AS read,
				MAX(starred) AS starred,
				MAX(loved) AS loved,
				MAX(lastOpenedAt) AS lastOpenedAt,
				MAX(updatedAt) AS updatedAt,
				MAX(kudosAttemptedAt) AS kudosAttemptedAt,
				MAX(kudosAttemptedAuthenticated) AS kudosAttemptedAuthenticated
			FROM state_sources
			GROUP BY workID
		)
		INSERT OR IGNORE INTO workState (
			workID, read, starred, loved, scrollPosition, readingProgress,
			lastOpenedAt, updatedAt, kudosAttemptedAt, kudosAttemptedAuthenticated
		)
		SELECT
			a.workID, a.read, a.starred, a.loved,
			COALESCE(lp.scrollPosition, 0), lp.readingProgress,
			a.lastOpenedAt, a.updatedAt, a.kudosAttemptedAt, a.kudosAttemptedAuthenticated
		FROM agg_state a
		LEFT JOIN latest_progress lp ON lp.workID = a.workID AND lp.rn = 1;

		INSERT OR IGNORE INTO workState (workID, read, starred, loved, scrollPosition, updatedAt, kudosAttemptedAuthenticated)
		SELECT workID, 0, 0, 0, 0, 0, 0 FROM works;

		UPDATE annotations
		SET
			articleID = COALESCE((SELECT m.workID FROM v5_map m WHERE m.oldArticleID = annotations.articleID), annotations.articleID),
			bookKey = COALESCE(
				NULLIF(annotations.bookKey, ''),
				(SELECT m.workID FROM v5_map m WHERE m.oldArticleID = annotations.articleID),
				annotations.articleID
			);

		DELETE FROM article_tags;
		DELETE FROM hiddenArticles;

		DROP TABLE IF EXISTS v5_map;
		DROP TABLE IF EXISTS articles;
		DROP TABLE IF EXISTS statuses;
		DROP TABLE IF EXISTS bookState;
		DROP TABLE IF EXISTS search;
		\(searchTableCreationStatement)
		"""

		return database.executeStatements(statements)
	}
}
