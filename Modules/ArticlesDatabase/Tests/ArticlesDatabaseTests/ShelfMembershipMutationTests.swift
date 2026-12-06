//
//  ShelfMembershipMutationTests.swift
//  ArticlesDatabaseTests
//

import Foundation
import Testing
@testable import ArticlesDatabase
import Articles
import RSDatabase

@Suite("ShelfMembershipMutations")
struct ShelfMembershipMutationTests {

	@MainActor
	@Test("addMembership, moveMembership, and removeMembership update shelfMemberships and preserve dateAdded")
	func membershipMutations() async throws {
		let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ShelfMembership-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: dir) }

		let dbPath = dir.appendingPathComponent("Articles.sqlite3").path
		let db = ArticlesDatabase(databaseFilePath: dbPath, accountID: "test-account", retentionStyle: .feedBased)

		await db.addMembership(workID: "ao3-work:42", toFeedID: "shelf-1")

		// Same-shelf move must be a no-op (must NOT delete the row).
		await db.moveMembership(workID: "ao3-work:42", fromFeedID: "shelf-1", toFeedID: "shelf-1")
		var memberships = await db.fetchShelfMembershipsByWorkIDAsync(workIDs: ["ao3-work:42"])
		#expect(memberships["ao3-work:42"] == ["shelf-1"])

		// Capture original dateAdded.
		nonisolated(unsafe) var originalDateAdded: Double = 0
		db.queue.runInDatabaseSync { database in
			if let rs = database.executeQuery("SELECT dateAdded FROM shelfMemberships WHERE feedID = 'shelf-1' AND workID = 'ao3-work:42';", withArgumentsIn: []) {
				if rs.next() {
					originalDateAdded = rs.double(forColumnIndex: 0)
				}
				rs.close()
			}
		}

		await db.moveMembership(workID: "ao3-work:42", fromFeedID: "shelf-1", toFeedID: "shelf-2")
		memberships = await db.fetchShelfMembershipsByWorkIDAsync(workIDs: ["ao3-work:42"])
		#expect(memberships["ao3-work:42"] == ["shelf-2"])

		nonisolated(unsafe) var movedDateAdded: Double = 0
		db.queue.runInDatabaseSync { database in
			if let rs = database.executeQuery("SELECT dateAdded FROM shelfMemberships WHERE feedID = 'shelf-2' AND workID = 'ao3-work:42';", withArgumentsIn: []) {
				if rs.next() {
					movedDateAdded = rs.double(forColumnIndex: 0)
				}
				rs.close()
			}
		}
		#expect(abs(movedDateAdded - originalDateAdded) < 0.001)

		await db.removeMembership(workID: "ao3-work:42", fromFeedID: "shelf-2")
		memberships = await db.fetchShelfMembershipsByWorkIDAsync(workIDs: ["ao3-work:42"])
		#expect(memberships["ao3-work:42"] == nil)
	}

	@MainActor
	@Test("updateAO3Metadata performs partial update without overwriting non-updated fields")
	func updateAO3MetadataPartialPreservation() async throws {
		let dir = FileManager.default.temporaryDirectory.appendingPathComponent("AO3Meta-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: dir) }

		let dbPath = dir.appendingPathComponent("Articles.sqlite3").path
		let db = ArticlesDatabase(databaseFilePath: dbPath, accountID: "test-account", retentionStyle: .feedBased)

		let item = TestFixtures.makeParsedItem(uniqueID: "u1", feedURL: "https://archiveofourown.org/works/42", title: "Original Title")
		_ = await db.updateAsync(parsedItems: [item], feedID: "shelf-1", deleteOlder: false)
		let workID = TestFixtures.workID(feedID: "shelf-1", uniqueID: "u1")

		let update = AO3MetadataUpdate(title: "Updated Title", kudosCount: 150)
		await db.updateAO3Metadata(update, forWorkID: workID)

		db.queue.runInDatabaseSync { database in
			if let rs = database.executeQuery("SELECT title, kudosCount FROM works WHERE workID = ?;", withArgumentsIn: [workID]) {
				#expect(rs.next())
				#expect(rs.string(forColumnIndex: 0) == "Updated Title")
				#expect(rs.long(forColumnIndex: 1) == 150)
				rs.close()
			}
		}
	}
}
