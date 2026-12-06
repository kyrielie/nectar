//
//  SchemaV6MigrationTests.swift
//  ArticlesDatabaseTests
//

import Foundation
import Testing
@testable import ArticlesDatabase
import Articles
import RSDatabase
import RSDatabaseObjC

@Suite("SchemaV6Migration")
struct SchemaV6MigrationTests {

	/// Hand-written v5 shape with the columns the migration reads. The real last-release
	/// schema is exercised by `releaseSchemaMigrates` once its fixture is committed.
	private static let handWrittenV5SQL = """
		CREATE TABLE articles (articleID TEXT NOT NULL PRIMARY KEY, feedID TEXT NOT NULL, uniqueID TEXT NOT NULL, title TEXT, contentHTML BLOB, contentText TEXT, markdown TEXT, url TEXT, externalURL TEXT, summary TEXT, imageURL TEXT, bannerImageURL TEXT, datePublished DATE, dateModified DATE, searchRowID INTEGER, authors TEXT, wordCount INTEGER, chapterCurrent INTEGER, chapterTotal INTEGER, isComplete BOOL, fandoms TEXT, relationships TEXT, characters TEXT, ratings TEXT, warnings TEXT, categories TEXT, additionalTags TEXT, series TEXT, commentCount INTEGER, kudosCount INTEGER, bookmarkCount INTEGER, hitCount INTEGER, isRestricted BOOL, language TEXT, collections TEXT, dateBookmarked DATE, lastPrefaceFetchDate DATE, isAmbrosiaItem BOOL, bookKey TEXT, pendingUpdateContentHTML BLOB, pendingUpdateDetectedAt DATE, wordCountRegressionFlaggedAt DATE, ao3ConfirmedMissingAt DATE);
		CREATE TABLE statuses (articleID TEXT NOT NULL PRIMARY KEY, read BOOL NOT NULL DEFAULT 0, starred BOOL NOT NULL DEFAULT 0, loved BOOLEAN NOT NULL DEFAULT 0, dateArrived DATE NOT NULL DEFAULT 0, scrollPosition REAL NOT NULL DEFAULT 0, readingProgress REAL, lastOpenedAt DATE);
		CREATE TABLE bookState (bookKey TEXT NOT NULL PRIMARY KEY, read BOOL NOT NULL DEFAULT 0, starred BOOL NOT NULL DEFAULT 0, loved BOOL NOT NULL DEFAULT 0, scrollPosition REAL NOT NULL DEFAULT 0, readingProgress REAL, lastOpenedAt DATE, updatedAt DATE NOT NULL, kudosAttemptedAt DATE, kudosAttemptedAuthenticated BOOL NOT NULL DEFAULT 0);
		CREATE TABLE annotations (annotationID TEXT NOT NULL PRIMARY KEY, articleID TEXT NOT NULL, bookKey TEXT, quoteExact TEXT NOT NULL, quotePrefix TEXT NOT NULL DEFAULT '', quoteSuffix TEXT NOT NULL DEFAULT '', rootSelector TEXT NOT NULL DEFAULT '.articleBody', startOffset INTEGER NOT NULL, endOffset INTEGER NOT NULL, color TEXT NOT NULL DEFAULT 'yellow', note TEXT, createdAt DATE NOT NULL, updatedAt DATE NOT NULL, orphanedAt DATE, lastReanchoredAt DATE, chapterTitle TEXT, hasHighlight BOOL NOT NULL DEFAULT 1, originalText TEXT, replacementText TEXT);
		CREATE TABLE tags (tagID INTEGER PRIMARY KEY AUTOINCREMENT, category TEXT NOT NULL, name TEXT NOT NULL, normalizedName TEXT);
		CREATE TABLE article_tags (articleID TEXT NOT NULL, tagID INTEGER NOT NULL, PRIMARY KEY (articleID, tagID));
		CREATE TABLE ignoreRules (ruleID INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, value TEXT NOT NULL, normalizedValue TEXT NOT NULL, createdAt DATE NOT NULL);
		CREATE TABLE allowlistRules (ruleID INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, value TEXT NOT NULL, normalizedValue TEXT NOT NULL, createdAt DATE NOT NULL);
		CREATE TABLE hiddenArticles (articleID TEXT NOT NULL, ruleID INTEGER NOT NULL, PRIMARY KEY (articleID, ruleID));
		CREATE VIRTUAL TABLE search USING fts5(title, body);

		INSERT INTO articles (articleID, feedID, uniqueID, title, contentHTML, kudosCount, isAmbrosiaItem, bookKey) VALUES ('old-1', 'shelf-a', 'u1', 'Work Title', X'48656C6C6F', NULL, 0, 'ao3-work:100');
		INSERT INTO articles (articleID, feedID, uniqueID, title, contentHTML, kudosCount, isAmbrosiaItem, bookKey) VALUES ('old-2', 'shelf-b', 'u1', 'Work Title', NULL, 42, 0, 'ao3-work:100');
		INSERT INTO articles (articleID, feedID, uniqueID, title, isAmbrosiaItem, bookKey) VALUES ('rss-1', 'rss-feed-1', '1', 'RSS One', 0, '1');
		INSERT INTO articles (articleID, feedID, uniqueID, title, isAmbrosiaItem, bookKey) VALUES ('rss-2', 'rss-feed-2', '1', 'RSS Two', 0, '1');

		INSERT INTO statuses (articleID, read, starred, loved, dateArrived, scrollPosition, readingProgress) VALUES ('old-1', 0, 1, 0, 1000, 0.25, 0.5);
		INSERT INTO statuses (articleID, read, starred, loved, dateArrived, scrollPosition, readingProgress) VALUES ('old-2', 1, 0, 1, 2000, 0.75, 0.8);
		INSERT INTO bookState (bookKey, read, starred, loved, scrollPosition, readingProgress, updatedAt, kudosAttemptedAt, kudosAttemptedAuthenticated) VALUES ('ao3-work:100', 1, 1, 1, 0.9, 0.95, 3000, 2500, 1);

		INSERT INTO annotations (annotationID, articleID, bookKey, quoteExact, startOffset, endOffset, createdAt, updatedAt) VALUES ('ann-1', 'old-1', NULL, 'hello', 0, 5, 1000, 1000);
		"""

	private func makeDatabaseDirectory() throws -> URL {
		let dir = FileManager.default.temporaryDirectory.appendingPathComponent("SchemaV6Migration-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		return dir
	}

	/// Builds a v5 database from `handWrittenV5SQL`, then applies `breakStatements` (each
	/// asserted to succeed) so the fixture is corrupt on purpose, and stamps `user_version = 5`.
	private func makeV5Database(at path: String, breakWith breakStatements: [String] = []) throws {
		let database = try #require(FMDatabase(path: path))
		try #require(database.open())
		defer { database.close() }
		try #require(database.executeStatements(Self.handWrittenV5SQL), "v5 fixture SQL failed")
		for statement in breakStatements {
			try #require(database.executeStatements(statement), "fixture corruption failed: \(statement)")
		}
		database.setUserVersion(5)
	}

	private func scalar(path: String, sql: String) throws -> Int {
		let database = try #require(FMDatabase(path: path))
		try #require(database.open())
		defer { database.close() }
		let resultSet = try #require(database.executeQuery(sql, withArgumentsIn: []), "query failed: \(sql)")
		defer { resultSet.close() }
		try #require(resultSet.next())
		return Int(resultSet.long(forColumnIndex: 0))
	}

	private func tableExists(_ name: String, path: String) throws -> Bool {
		try scalar(path: path, sql: "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = '\(name)';") == 1
	}

	@Test("v5 database with duplicate ao3-work rows, split content/stats, diverged state, annotations, and colliding RSS uniqueIDs migrates losslessly to v6")
	func v5ToV6Migration() async throws {
		let dir = FileManager.default.temporaryDirectory.appendingPathComponent("SchemaV6Migration-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: dir) }

		let dbPath = dir.appendingPathComponent("Articles.sqlite3").path
		let queue = DatabaseQueue(databasePath: dbPath)
		queue.runInDatabaseSync { db in
			let v5SQL = Self.handWrittenV5SQL
			db.executeStatements(v5SQL)
			db.setUserVersion(5)
		}

		let articlesDB = await MainActor.run {
			ArticlesDatabase(databaseFilePath: dbPath, accountID: "test-account", retentionStyle: .feedBased)
		}
		_ = articlesDB

		let verifyQueue = DatabaseQueue(databasePath: dbPath)
		verifyQueue.runInDatabaseSync { db in
			#expect(db.userVersion() == 6)

			if let rs = db.executeQuery("SELECT count(*) FROM works;", withArgumentsIn: []) {
				#expect(rs.next())
				#expect(rs.long(forColumnIndex: 0) == 3)
				rs.close()
			}
			if let rs = db.executeQuery("SELECT kudosCount, contentHTML FROM works WHERE workID = 'ao3-work:100';", withArgumentsIn: []) {
				#expect(rs.next())
				#expect(rs.long(forColumnIndex: 0) == 42)
				#expect(rs.data(forColumnIndex: 1) != nil)
				rs.close()
			}
			if let rs = db.executeQuery("SELECT count(*) FROM shelfMemberships WHERE workID = 'ao3-work:100';", withArgumentsIn: []) {
				#expect(rs.next())
				#expect(rs.long(forColumnIndex: 0) == 2)
				rs.close()
			}
			if let rs = db.executeQuery("SELECT read, starred, loved, kudosAttemptedAuthenticated FROM workState WHERE workID = 'ao3-work:100';", withArgumentsIn: []) {
				#expect(rs.next())
				#expect(rs.bool(forColumnIndex: 0) == true)
				#expect(rs.bool(forColumnIndex: 1) == true)
				#expect(rs.bool(forColumnIndex: 2) == true)
				#expect(rs.bool(forColumnIndex: 3) == true)
				rs.close()
			}
			if let rs = db.executeQuery("SELECT articleID, bookKey FROM annotations WHERE annotationID = 'ann-1';", withArgumentsIn: []) {
				#expect(rs.next())
				#expect(rs.string(forColumnIndex: 0) == "ao3-work:100")
				#expect(rs.string(forColumnIndex: 1) == "ao3-work:100")
				rs.close()
			}
		}
	}

	@Test("a v5 database missing statuses is not stamped 6 and keeps its legacy tables")
	func missingLegacyTableLeavesV5Untouched() async throws {
		let dir = try makeDatabaseDirectory()
		defer { try? FileManager.default.removeItem(at: dir) }
		let dbPath = dir.appendingPathComponent("Articles.sqlite3").path
		try makeV5Database(at: dbPath, breakWith: ["DROP TABLE statuses;"])

		let articlesDB = await MainActor.run {
			ArticlesDatabase(databaseFilePath: dbPath, accountID: "test-account", retentionStyle: .feedBased)
		}
		await MainActor.run {
			#expect(articlesDB.migrationFailed)
			#expect(articlesDB.migrationFailureReason?.contains("statuses") == true)
		}

		#expect(try scalar(path: dbPath, sql: "PRAGMA user_version;") == 5)
		#expect(try tableExists("articles", path: dbPath))
		#expect(try tableExists("bookState", path: dbPath))
		#expect(try scalar(path: dbPath, sql: "SELECT count(*) FROM articles;") == 4)
		#expect(try scalar(path: dbPath, sql: "SELECT count(*) FROM works;") == 0)
	}

	@Test("a migration whose SQL fails rolls back completely and does not stamp 6")
	func failingMigrationSQLRollsBack() async throws {
		let dir = try makeDatabaseDirectory()
		defer { try? FileManager.default.removeItem(at: dir) }
		let dbPath = dir.appendingPathComponent("Articles.sqlite3").path
		// All three legacy tables exist, but `statuses.scrollPosition` is gone, so the set-based
		// SQL fails at the workState insert, after shelfMemberships and works were already written
		// inside the transaction.
		try makeV5Database(at: dbPath, breakWith: ["ALTER TABLE statuses DROP COLUMN scrollPosition;"])

		let articlesDB = await MainActor.run {
			ArticlesDatabase(databaseFilePath: dbPath, accountID: "test-account", retentionStyle: .feedBased)
		}
		await MainActor.run {
			#expect(articlesDB.migrationFailed)
		}

		#expect(try scalar(path: dbPath, sql: "PRAGMA user_version;") == 5)
		for table in ["articles", "statuses", "bookState"] {
			#expect(try tableExists(table, path: dbPath))
		}
		#expect(try scalar(path: dbPath, sql: "SELECT count(*) FROM articles;") == 4)
		#expect(try scalar(path: dbPath, sql: "SELECT count(*) FROM statuses;") == 2)
		// Rollback undid the partial v6 writes.
		#expect(try scalar(path: dbPath, sql: "SELECT count(*) FROM shelfMemberships;") == 0)
		#expect(try scalar(path: dbPath, sql: "SELECT count(*) FROM works;") == 0)
	}

	@Test("a successful migration stamps 6 and drops the legacy tables")
	func successfulMigrationStampsAndDropsLegacyTables() async throws {
		let dir = try makeDatabaseDirectory()
		defer { try? FileManager.default.removeItem(at: dir) }
		let dbPath = dir.appendingPathComponent("Articles.sqlite3").path
		try makeV5Database(at: dbPath)

		let articlesDB = await MainActor.run {
			ArticlesDatabase(databaseFilePath: dbPath, accountID: "test-account", retentionStyle: .feedBased)
		}
		await MainActor.run {
			#expect(!articlesDB.migrationFailed)
			#expect(articlesDB.migrationFailureReason == nil)
		}

		#expect(try scalar(path: dbPath, sql: "PRAGMA user_version;") == 6)
		for table in ["articles", "statuses", "bookState"] {
			#expect(try !tableExists(table, path: dbPath))
		}
	}

	// MARK: - Real last-release schema (v0.2.6, user_version 5)

	/// Generate `Modules/ArticlesDatabase/Fixtures/release-v0.2.6-schema.sql` from a copy of a v0.2.6 database with:
	///
	///     sqlite3 DB.sqlite3 "SELECT sql || ';' FROM sqlite_master WHERE sql IS NOT NULL
	///       AND name NOT LIKE 'search\_%' ESCAPE '\' AND name NOT LIKE 'sqlite\_%' ESCAPE '\'
	///       ORDER BY rowid;" > release-v0.2.6-schema.sql
	///
	/// That is the schema only (no user data), minus the FTS5 shadow tables and
	/// `sqlite_sequence`, which SQLite recreates itself. The test is skipped until the file exists.
	private static func releaseSchemaFixtureURL() -> URL? {
		// Package root (Modules/ArticlesDatabase/Fixtures), outside every SwiftPM target so the
		// .sql file is not reported as an unhandled resource.
		let url = URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.appendingPathComponent("Fixtures/release-v0.2.6-schema.sql")
		return FileManager.default.fileExists(atPath: url.path) ? url : nil
	}

	@Test("a database built from the real v0.2.6 schema migrates to v6", .enabled(if: SchemaV6MigrationTests.releaseSchemaFixtureURL() != nil))
	func releaseSchemaMigrates() async throws {
		let fixtureURL = try #require(Self.releaseSchemaFixtureURL())
		let schemaSQL = try String(contentsOf: fixtureURL, encoding: .utf8)

		let dir = try makeDatabaseDirectory()
		defer { try? FileManager.default.removeItem(at: dir) }
		let dbPath = dir.appendingPathComponent("Articles.sqlite3").path

		do {
			let database = try #require(FMDatabase(path: dbPath))
			try #require(database.open())
			defer { database.close() }
			try #require(database.executeStatements(schemaSQL), "release schema failed to load: \(database.lastErrorMessage() ?? "")")
			try #require(database.executeStatements("""
			INSERT INTO articles (articleID, feedID, uniqueID, title, isAmbrosiaItem, bookKey) VALUES ('r1', 'shelf-a', 'u1', 'One', 1, 'u1');
			INSERT INTO articles (articleID, feedID, uniqueID, title, isAmbrosiaItem, bookKey) VALUES ('r2', 'shelf-b', 'u2', 'Two', 0, 'u2');
			INSERT INTO statuses (articleID, read, starred, dateArrived) VALUES ('r1', 1, 0, 1000);
			INSERT INTO statuses (articleID, read, starred, dateArrived) VALUES ('r2', 0, 1, 2000);
			"""), "release fixture rows failed: \(database.lastErrorMessage() ?? "")")
			database.setUserVersion(5)
		}

		let articlesDB = await MainActor.run {
			ArticlesDatabase(databaseFilePath: dbPath, accountID: "test-account", retentionStyle: .feedBased)
		}
		await MainActor.run {
			#expect(!articlesDB.migrationFailed, "\(articlesDB.migrationFailureReason ?? "")")
		}

		#expect(try scalar(path: dbPath, sql: "PRAGMA user_version;") == 6)
		#expect(try scalar(path: dbPath, sql: "SELECT count(*) FROM works;") == 2)
		#expect(try scalar(path: dbPath, sql: "SELECT count(*) FROM shelfMemberships;") == 2)
		#expect(try scalar(path: dbPath, sql: "SELECT count(*) FROM workState WHERE read = 1;") == 1)
		#expect(try !tableExists("articles", path: dbPath))
	}

	@Test("recency beats lexicographical BLOB ordering for contentHTML and pairs pending updates from the same row")
	func contentHTMLRecencyAndPendingUpdatePairing() async throws {
		let dir = try makeDatabaseDirectory()
		defer { try? FileManager.default.removeItem(at: dir) }
		let dbPath = dir.appendingPathComponent("Articles.sqlite3").path

		try makeV5Database(at: dbPath, breakWith: [
			"DELETE FROM articles;",
			"DELETE FROM statuses;",
			"DELETE FROM bookState;",
			"""
			INSERT INTO articles (articleID, feedID, uniqueID, title, contentHTML, lastPrefaceFetchDate, pendingUpdateContentHTML, pendingUpdateDetectedAt, bookKey)
			VALUES ('old-hi', 'shelf-a', 'u1', 'Work', X'FF', 100, X'EE', 100, 'ao3-work:777');
			""",
			"""
			INSERT INTO articles (articleID, feedID, uniqueID, title, contentHTML, lastPrefaceFetchDate, pendingUpdateContentHTML, pendingUpdateDetectedAt, bookKey)
			VALUES ('new-lo', 'shelf-b', 'u1', 'Work', X'01', 500, X'02', 500, 'ao3-work:777');
			"""
		])

		let articlesDB = await MainActor.run {
			ArticlesDatabase(databaseFilePath: dbPath, accountID: "test-account", retentionStyle: .feedBased)
		}
		await MainActor.run {
			#expect(!articlesDB.migrationFailed, "\(articlesDB.migrationFailureReason ?? "")")
		}

		let queue = DatabaseQueue(databasePath: dbPath)
		queue.runInDatabaseSync { db in
			if let rs = db.executeQuery("SELECT contentHTML, pendingUpdateContentHTML, pendingUpdateDetectedAt FROM works WHERE workID = 'ao3-work:777';", withArgumentsIn: []) {
				#expect(rs.next())
				#expect(rs.data(forColumnIndex: 0) == Data([0x01]))
				#expect(rs.data(forColumnIndex: 1) == Data([0x02]))
				#expect(rs.double(forColumnIndex: 2) == 500)
				rs.close()
			}
		}
	}

	@Test("statuses readingProgress and scrollPosition survive newer bookState row with NULL/0 progress")
	func bookStateDoesNotWipeReadingProgress() async throws {
		let dir = try makeDatabaseDirectory()
		defer { try? FileManager.default.removeItem(at: dir) }
		let dbPath = dir.appendingPathComponent("Articles.sqlite3").path

		try makeV5Database(at: dbPath, breakWith: [
			"DELETE FROM articles;",
			"DELETE FROM statuses;",
			"DELETE FROM bookState;",
			"INSERT INTO articles (articleID, feedID, uniqueID, title, bookKey) VALUES ('a1', 'shelf-a', 'u1', 'Work', 'ao3-work:888');",
			"INSERT INTO statuses (articleID, read, starred, loved, dateArrived, scrollPosition, readingProgress, lastOpenedAt) VALUES ('a1', 0, 0, 0, 1000, 0.42, 0.65, 1500);",
			"INSERT INTO bookState (bookKey, read, starred, loved, scrollPosition, readingProgress, lastOpenedAt, updatedAt) VALUES ('ao3-work:888', 0, 1, 1, 0, NULL, NULL, 9000);"
		])

		let articlesDB = await MainActor.run {
			ArticlesDatabase(databaseFilePath: dbPath, accountID: "test-account", retentionStyle: .feedBased)
		}
		await MainActor.run {
			#expect(!articlesDB.migrationFailed)
		}

		let queue = DatabaseQueue(databasePath: dbPath)
		queue.runInDatabaseSync { db in
			if let rs = db.executeQuery("SELECT scrollPosition, readingProgress, starred, loved FROM workState WHERE workID = 'ao3-work:888';", withArgumentsIn: []) {
				#expect(rs.next())
				#expect(abs(rs.double(forColumnIndex: 0) - 0.42) < 0.001)
				#expect(abs(rs.double(forColumnIndex: 1) - 0.65) < 0.001)
				#expect(rs.bool(forColumnIndex: 2) == true)
				#expect(rs.bool(forColumnIndex: 3) == true)
				rs.close()
			}
		}
	}

	@Test("duplicate where one row lacks statuses preserves non-zero dateArrived and articles without statuses get default workState")
	func missingStatusesDateArrivedAndDefaultWorkState() async throws {
		let dir = try makeDatabaseDirectory()
		defer { try? FileManager.default.removeItem(at: dir) }
		let dbPath = dir.appendingPathComponent("Articles.sqlite3").path

		try makeV5Database(at: dbPath, breakWith: [
			"DELETE FROM articles;",
			"DELETE FROM statuses;",
			"DELETE FROM bookState;",
			"INSERT INTO articles (articleID, feedID, uniqueID, title, bookKey) VALUES ('d1', 'shelf-a', 'u1', 'Dup', 'ao3-work:555');",
			"INSERT INTO articles (articleID, feedID, uniqueID, title, bookKey) VALUES ('d2', 'shelf-a', 'u1-alt', 'Dup', 'ao3-work:555');",
			"INSERT INTO statuses (articleID, read, dateArrived) VALUES ('d1', 0, 12345);",
			"INSERT INTO articles (articleID, feedID, uniqueID, title, bookKey) VALUES ('orphan-1', 'rss-1', 'orphan-u1', 'Orphan', 'orphan-u1');"
		])

		let articlesDB = await MainActor.run {
			ArticlesDatabase(databaseFilePath: dbPath, accountID: "test-account", retentionStyle: .feedBased)
		}
		await MainActor.run {
			#expect(!articlesDB.migrationFailed)
		}

		let queue = DatabaseQueue(databasePath: dbPath)
		queue.runInDatabaseSync { db in
			if let rs = db.executeQuery("SELECT firstAddedAt FROM works WHERE workID = 'ao3-work:555';", withArgumentsIn: []) {
				#expect(rs.next())
				#expect(rs.double(forColumnIndex: 0) == 12345)
				rs.close()
			}
			if let rs = db.executeQuery("SELECT dateAdded FROM shelfMemberships WHERE workID = 'ao3-work:555' AND feedID = 'shelf-a';", withArgumentsIn: []) {
				#expect(rs.next())
				#expect(rs.double(forColumnIndex: 0) == 12345)
				rs.close()
			}
			if let rs = db.executeQuery("SELECT count(*) FROM workState WHERE workID = 'feed-item:orphan-1';", withArgumentsIn: []) {
				#expect(rs.next())
				#expect(rs.long(forColumnIndex: 0) == 1)
				rs.close()
			}
		}
	}

	@Test("unsupported user_version 4 sets migrationFailed and leaves DB untouched")
	func unsupportedVersion4FailsSafely() async throws {
		let dir = try makeDatabaseDirectory()
		defer { try? FileManager.default.removeItem(at: dir) }
		let dbPath = dir.appendingPathComponent("Articles.sqlite3").path
		try makeV5Database(at: dbPath)
		let db = try #require(FMDatabase(path: dbPath))
		try #require(db.open())
		db.setUserVersion(4)
		db.close()

		let articlesDB = await MainActor.run {
			ArticlesDatabase(databaseFilePath: dbPath, accountID: "test-account", retentionStyle: .feedBased)
		}
		await MainActor.run {
			#expect(articlesDB.migrationFailed)
			#expect(articlesDB.migrationFailureReason?.contains("4") == true)
		}
		#expect(try scalar(path: dbPath, sql: "PRAGMA user_version;") == 4)
		#expect(try tableExists("articles", path: dbPath))
	}

	@Test("tags, ignoreRules, and allowlistRules rebuild with canonical workIDs")
	func tagsAndIgnoreRulesRebuildWithCanonicalWorkIDs() async throws {
		let dir = try makeDatabaseDirectory()
		defer { try? FileManager.default.removeItem(at: dir) }
		let dbPath = dir.appendingPathComponent("Articles.sqlite3").path

		try makeV5Database(at: dbPath, breakWith: [
			"DELETE FROM articles;",
			"DELETE FROM statuses;",
			"DELETE FROM bookState;",
			"""
			INSERT INTO articles (articleID, feedID, uniqueID, title, additionalTags, bookKey)
			VALUES ('old-tagged', 'shelf-a', 'u1', 'Tagged Work', '["Angst","Fluff"]', 'ao3-work:999');
			""",
			"INSERT INTO statuses (articleID, read, dateArrived) VALUES ('old-tagged', 0, 1000);",
			"INSERT INTO ignoreRules (kind, value, normalizedValue, createdAt) VALUES ('tag', 'Angst', 'angst', 1000);",
			"INSERT INTO allowlistRules (kind, value, normalizedValue, createdAt) VALUES ('tag', 'Fluff', 'fluff', 1000);"
		])

		let articlesDB = await MainActor.run {
			ArticlesDatabase(databaseFilePath: dbPath, accountID: "test-account", retentionStyle: .feedBased)
		}
		await MainActor.run {
			#expect(!articlesDB.migrationFailed)
		}

		let queue = DatabaseQueue(databasePath: dbPath)
		queue.runInDatabaseSync { db in
			if let rs = db.executeQuery("SELECT count(*) FROM article_tags WHERE articleID = 'ao3-work:999';", withArgumentsIn: []) {
				#expect(rs.next())
				#expect(rs.long(forColumnIndex: 0) == 2)
				rs.close()
			}
			if let rs = db.executeQuery("SELECT count(*) FROM hiddenArticles WHERE articleID = 'ao3-work:999';", withArgumentsIn: []) {
				#expect(rs.next())
				// Allowlisted by Fluff, so hiddenArticles should be 0 (or if not allowlisted, 1).
				#expect(rs.long(forColumnIndex: 0) == 0)
				rs.close()
			}
		}
	}
}
