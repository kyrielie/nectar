//
//  WorkIdentitySQLParityTests.swift
//  ArticlesDatabaseTests
//
//  Ensures `WorkIdentity.workID` (Swift) and the SQL `CASE` expressions in
//  `SchemaV6Migration` agree on every branch.
//

import Testing
import Foundation
import Articles
import RSDatabaseObjC
@testable import ArticlesDatabase

@Suite("WorkIdentity Swift / SQL parity")
struct WorkIdentitySQLParityTests {

	private struct Row: Sendable {
		let label: String
		let feedID: String
		let uniqueID: String
		let bookKey: String?
		let isAmbrosiaItem: Bool
	}

	private static let matrix: [Row] = [
		Row(label: "AO3 work via bookKey", feedID: "feed-1", uniqueID: "https://archiveofourown.org/works/12345", bookKey: "ao3-work:12345", isAmbrosiaItem: false),
		Row(label: "AO3 work via bookKey overrides ambrosia flag", feedID: "feed-2", uniqueID: "item-2", bookKey: "ao3-work:99999", isAmbrosiaItem: true),
		Row(label: "empty ao3-work: prefix falls through", feedID: "feed-3", uniqueID: "item-3", bookKey: "ao3-work:", isAmbrosiaItem: true),
		Row(label: "series placeholder", feedID: "feed-4", uniqueID: "series-placeholder-54321", bookKey: "ao3-series:54321", isAmbrosiaItem: false),
		Row(label: "Ambrosia non-AO3 work", feedID: "feed-5", uniqueID: "calibre-book-42", bookKey: "calibre-book-42", isAmbrosiaItem: true),
		Row(label: "generic RSS feed item", feedID: "feed-6", uniqueID: "guid-abc", bookKey: nil, isAmbrosiaItem: false)
	]

	@Test("Swift WorkIdentity.workID agrees with SchemaV6Migration SQL CASE", arguments: matrix)
	private func migrationSQLParity(row: Row) throws {
		guard let database = FMDatabase(path: ":memory:"), database.open() else {
			Issue.record("could not open in-memory scratch database")
			return
		}
		defer { database.close() }

		database.executeStatements("""
		CREATE TABLE articles (
			articleID TEXT, feedID TEXT, uniqueID TEXT, bookKey TEXT, isAmbrosiaItem INTEGER
		);
		""")

		let legacyArticleID = Article.calculatedArticleID(feedID: row.feedID, uniqueID: row.uniqueID)
		let inserted = database.executeUpdate(
			"INSERT INTO articles (articleID, feedID, uniqueID, bookKey, isAmbrosiaItem) VALUES (?, ?, ?, ?, ?);",
			withArgumentsIn: [
				legacyArticleID,
				row.feedID,
				row.uniqueID,
				row.bookKey as Any,
				row.isAmbrosiaItem ? 1 : 0
			]
		)
		try #require(inserted, "insert failed for \(row.label)")

		let sql = """
		SELECT CASE
			WHEN a.bookKey LIKE 'ao3-work:%' AND length(a.bookKey) > 9 THEN a.bookKey
			WHEN a.uniqueID LIKE 'series-placeholder-%' THEN a.uniqueID
			WHEN COALESCE(a.isAmbrosiaItem, 0) != 0 THEN 'ambrosia:' || a.uniqueID
			ELSE 'feed-item:' || a.articleID
		END FROM articles a;
		"""
		let resultSet = try #require(database.executeQuery(sql, withArgumentsIn: []))
		defer { resultSet.close() }
		try #require(resultSet.next())
		let sqlWorkID = try #require(resultSet.string(forColumnIndex: 0))

		let swiftWorkID = WorkIdentity.workID(
			feedID: row.feedID,
			uniqueID: row.uniqueID,
			ao3WorkID: nil,
			bookKey: row.bookKey,
			isAmbrosiaItem: row.isAmbrosiaItem
		)
		#expect(sqlWorkID == swiftWorkID, "mismatch for \(row.label): sql=\(sqlWorkID) swift=\(swiftWorkID)")
	}

	@Test("Swift WorkIdentity.workID agrees with AmbrosiaSQLiteImportTable.workIDSQLExpression")
	private func ambrosiaSQLParity() throws {
		guard let database = FMDatabase(path: ":memory:"), database.open() else {
			Issue.record("could not open in-memory scratch database")
			return
		}
		defer { database.close() }

		database.executeStatements("CREATE TABLE items (id TEXT, ao3_work_id TEXT);")
		let cases: [(id: String, ao3WorkID: String?)] = [
			("ambrosia-book-1", "12345"),
			("ambrosia-book-2", ""),
			("ambrosia-book-3", nil)
		]
		for (id, ao3WorkID) in cases {
			database.executeUpdate("DELETE FROM items;", withArgumentsIn: [])
			database.executeUpdate("INSERT INTO items (id, ao3_work_id) VALUES (?, ?);", withArgumentsIn: [id, ao3WorkID as Any])
			let rs = try #require(database.executeQuery("SELECT \(AmbrosiaSQLiteImportTable.workIDSQLExpression) FROM items;", withArgumentsIn: []))
			defer { rs.close() }
			try #require(rs.next())
			let sqlWorkID = try #require(rs.string(forColumnIndex: 0))
			let swiftWorkID = WorkIdentity.workID(feedID: "sqlite-feed", uniqueID: id, ao3WorkID: ao3WorkID, isAmbrosiaItem: true)
			#expect(sqlWorkID == swiftWorkID)
		}
	}
}
