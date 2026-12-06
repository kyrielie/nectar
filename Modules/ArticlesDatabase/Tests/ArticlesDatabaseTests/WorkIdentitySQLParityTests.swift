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
