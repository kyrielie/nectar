//
//  ArticlesDatabaseSchemaGuardTests.swift
//  ArticlesDatabaseTests
//
//  Verifies that ArticlesDatabase refuses to open or mutate databases whose
//  SQLite PRAGMA user_version is newer than the current schema version.
//

import Foundation
import Testing
import RSDatabase
import RSDatabaseObjC
@testable import ArticlesDatabase

@Suite("ArticlesDatabase forward schema guard")
@MainActor
struct ArticlesDatabaseSchemaGuardTests {

	private func makeTempPath() -> String {
		FileManager.default.temporaryDirectory
			.appendingPathComponent("schema-guard-\(UUID().uuidString).sqlite3")
			.path
	}

	@Test func newerSchemaVersionIsRejectedWithoutMutatingDatabase() {
		let path = makeTempPath()
		defer { try? FileManager.default.removeItem(atPath: path) }

		let futureVersion: UInt32 = 99
		let seedQueue = DatabaseQueue(databasePath: path)
		seedQueue.runInDatabaseSync { database in
			database.setUserVersion(futureVersion)
		}

		let database = ArticlesDatabase(databaseFilePath: path, accountID: "test-account", retentionStyle: .feedBased)
		#expect(database.unsupportedLegacySchemaVersion == futureVersion)

		let verifyQueue = DatabaseQueue(databasePath: path)
		let tableCount: Int = verifyQueue.runInDatabaseSyncResult { db in
			guard let rs = db.executeQuery("SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'works';", withArgumentsIn: []),
				  rs.next() else {
				return -1
			}
			defer { rs.close() }
			return Int(rs.longLongInt(forColumnIndex: 0))
		}
		#expect(tableCount == 0)
	}
}
