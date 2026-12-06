//
//  StartupCleanupTests.swift
//  ArticlesDatabaseTests
//

import Foundation
import Testing
@testable import ArticlesDatabase
import Articles
import RSDatabase
import RSDatabaseObjC

@Suite("StartupCleanup")
struct StartupCleanupTests {

	@MainActor
	@Test("Schema v6 database initializes cleanly at version 6")
	func freshDatabaseVersion6() throws {
		let dir = FileManager.default.temporaryDirectory.appendingPathComponent("StartupCleanup-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: dir) }

		let dbPath = dir.appendingPathComponent("Articles.sqlite3").path
		let db = ArticlesDatabase(databaseFilePath: dbPath, accountID: "test-account", retentionStyle: .feedBased)
		_ = db

		let queue = DatabaseQueue(databasePath: dbPath)
		queue.runInDatabaseSync { database in
			#expect(database.userVersion() == 6)
		}
	}
}
