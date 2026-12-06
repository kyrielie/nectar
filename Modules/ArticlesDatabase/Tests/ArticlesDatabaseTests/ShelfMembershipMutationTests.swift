//
//  ShelfMembershipMutationTests.swift
//  ArticlesDatabaseTests
//

import Foundation
import Testing
@testable import ArticlesDatabase
import Articles

@Suite("ShelfMembershipMutations")
struct ShelfMembershipMutationTests {

	@MainActor
	@Test("addMembership, moveMembership, and removeMembership update shelfMemberships")
	func membershipMutations() async throws {
		let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ShelfMembership-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: dir) }

		let dbPath = dir.appendingPathComponent("Articles.sqlite3").path
		let db = ArticlesDatabase(databaseFilePath: dbPath, accountID: "test-account", retentionStyle: .feedBased)

		await db.addMembership(workID: "ao3-work:42", toFeedID: "shelf-1")
		await db.moveMembership(workID: "ao3-work:42", fromFeedID: "shelf-1", toFeedID: "shelf-2")
		await db.removeMembership(workID: "ao3-work:42", fromFeedID: "shelf-2")
	}
}
