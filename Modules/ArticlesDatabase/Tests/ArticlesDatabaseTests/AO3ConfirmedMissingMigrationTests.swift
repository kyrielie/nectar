//
//  AO3ConfirmedMissingMigrationTests.swift
//  ArticlesDatabaseTests
//
//  Schema v6 baseline initialization, persistence, column repair on reopen, and the
//  unsupported-ancestor guard (versions 1 to 4 are never migrated or stamped).
//

import Testing
import Foundation
import RSParser
import Articles
import RSDatabaseObjC
@testable import ArticlesDatabase

@Suite("ArticlesDatabase schema v6 baseline and unsupported ancestors")
@MainActor
struct AO3ConfirmedMissingMigrationTests {

	private static let feedID = "feed-1"
	private static let feedURL = "https://example.com/feed"

	private func makeTemporaryPath() -> String {
		NSTemporaryDirectory() + "ao3-schema-baseline-\(UUID().uuidString).sqlite3"
	}

	private func open(_ path: String) -> ArticlesDatabase {
		ArticlesDatabase(databaseFilePath: path, accountID: "test-account", retentionStyle: .feedBased)
	}

	private func readUserVersion(path: String) throws -> UInt32 {
		let database = try #require(FMDatabase(path: path))
		try #require(database.open())
		defer { database.close() }
		return database.userVersion()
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

	@Test("a fresh database initializes at version 6 with complete schema")
	func initializesAtVersion6() async throws {
		let path = makeTemporaryPath()
		defer { try? FileManager.default.removeItem(atPath: path) }

		let db = open(path)
		#expect(try readUserVersion(path: path) == 7)

		let articleID = TestFixtures.workID(feedID: Self.feedID, uniqueID: "u1")
		let item = TestFixtures.makeParsedItem(
			uniqueID: "u1",
			feedURL: Self.feedURL,
			wordCount: 1500,
			isRestricted: true,
			ao3Language: "English"
		)
		_ = await db.updateAsync(parsedItems: [item], feedID: Self.feedID, deleteOlder: false)

		let stored = try #require(await db.fetchArticlesAsync(articleIDs: [articleID]).first)
		#expect(stored.wordCount == 1500)
		#expect(stored.isRestricted == true)
		#expect(stored.language == "English")
	}

	@Test("a database reopens cleanly and preserves flags at version 6")
	func reopensPreservingData() async throws {
		let path = makeTemporaryPath()
		defer { try? FileManager.default.removeItem(atPath: path) }

		let articleID = TestFixtures.workID(feedID: Self.feedID, uniqueID: "u1")
		do {
			let db = open(path)
			let item = TestFixtures.makeParsedItem(uniqueID: "u1", feedURL: Self.feedURL, wordCount: 100)
			_ = await db.updateAsync(parsedItems: [item], feedID: Self.feedID, deleteOlder: false)
			await db.setAO3ConfirmedMissingAsync(articleID: articleID)
			let flagged = try #require(await db.fetchArticlesAsync(articleIDs: [articleID]).first)
			try #require(flagged.ao3ConfirmedMissingAt != nil)
		}

		let reopened = open(path)
		let article = try #require(await reopened.fetchArticlesAsync(articleIDs: [articleID]).first)
		#expect(article.ao3ConfirmedMissingAt != nil)
		#expect(try readUserVersion(path: path) == 7)
	}

	@Test("a version 3 database opens without being stamped 6 and keeps its legacy tables")
	func unsupportedAncestorIsLeftUntouched() async throws {
		let path = makeTemporaryPath()
		defer { try? FileManager.default.removeItem(atPath: path) }

		do {
			let database = try #require(FMDatabase(path: path))
			try #require(database.open())
			try #require(database.executeStatements("CREATE TABLE articles (articleID TEXT PRIMARY KEY, feedID TEXT, uniqueID TEXT); INSERT INTO articles VALUES ('a1', 'f1', 'u1');"))
			database.setUserVersion(3)
			database.close()
		}

		_ = open(path)
		#expect(try readUserVersion(path: path) == 3)
		#expect(try tableExists("articles", path: path))
		#expect(try !tableExists("works", path: path))
		#expect(try scalar(path: path, sql: "SELECT count(*) FROM articles;") == 1)
	}

	@Test("reopening a v6 database missing isRestricted, language, and collections adds the columns back")
	func repairsMissingColumnsInV6Database() async throws {
		let path = makeTemporaryPath()
		defer { try? FileManager.default.removeItem(atPath: path) }

		do {
			_ = open(path)
		}

		do {
			let database = try #require(FMDatabase(path: path))
			try #require(database.open())
			defer { database.close() }
			try #require(database.executeStatements("ALTER TABLE works DROP COLUMN isRestricted;"), "drop isRestricted failed")
			try #require(database.executeStatements("DROP INDEX IF EXISTS works_language_nocase_index;"), "drop language index failed")
			try #require(database.executeStatements("ALTER TABLE works DROP COLUMN language;"), "drop language failed")
			try #require(database.executeStatements("ALTER TABLE works DROP COLUMN collections;"), "drop collections failed")
		}
		for column in ["isRestricted", "language", "collections"] {
			#expect(try scalar(path: path, sql: "SELECT count(*) FROM pragma_table_info('works') WHERE name = '\(column)';") == 0)
		}

		let repaired = open(path)
		for column in ["isRestricted", "language", "collections"] {
			#expect(try scalar(path: path, sql: "SELECT count(*) FROM pragma_table_info('works') WHERE name = '\(column)';") == 1)
		}

		let fullWork = TestFixtures.makeParsedItem(
			uniqueID: "stub-1",
			feedURL: Self.feedURL,
			isRestricted: false,
			ao3Language: "English"
		)
		_ = await repaired.updateAsync(parsedItems: [fullWork], feedID: Self.feedID, deleteOlder: false)
		let articleID = TestFixtures.workID(feedID: Self.feedID, uniqueID: "stub-1")
		let stored = try #require(await repaired.fetchArticlesAsync(articleIDs: [articleID]).first)
		#expect(stored.isRestricted == false)
		#expect(stored.language == "English")
	}
}
