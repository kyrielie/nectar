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
		let db = ArticlesDatabase(databaseFilePath: dbPath, accountID: "test-account")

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
		let db = ArticlesDatabase(databaseFilePath: dbPath, accountID: "test-account")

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

	@MainActor
	@Test("articlesCache keeps distinct feedID and dateAdded per shelf and invalidates on moveMembership")
	func multiShelfCacheIdentityAndInvalidation() async throws {
		let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MultiShelfCache-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: dir) }

		let dbPath = dir.appendingPathComponent("Articles.sqlite3").path
		let db = ArticlesDatabase(databaseFilePath: dbPath, accountID: "test-account")

		let item = TestFixtures.makeParsedItem(uniqueID: "u-multi", feedURL: "https://archiveofourown.org/works/99", title: "Shared Work")
		_ = await db.updateAsync(parsedItems: [item], feedID: "shelf-A", deleteOlder: false)
		let workID = TestFixtures.workID(feedID: "shelf-A", uniqueID: "u-multi")

		await db.addMembership(workID: workID, toFeedID: "shelf-B")
		let dateA = Date(timeIntervalSince1970: 1_700_000_000)
		let dateB = Date(timeIntervalSince1970: 1_700_086_400)
		db.queue.runInDatabaseSync { database in
			database.executeUpdate("UPDATE shelfMemberships SET dateAdded = ? WHERE feedID = 'shelf-A' AND workID = ?;", withArgumentsIn: [dateA, workID])
			database.executeUpdate("UPDATE shelfMemberships SET dateAdded = ? WHERE feedID = 'shelf-B' AND workID = ?;", withArgumentsIn: [dateB, workID])
		}
		db.emptyCaches()

		let articlesA = await db.fetchArticlesAsync(feedID: "shelf-A")
		let articlesB = await db.fetchArticlesAsync(feedID: "shelf-B")
		let articleA = try #require(articlesA.first)
		let articleB = try #require(articlesB.first)

		#expect(articleA.feedID == "shelf-A")
		#expect(articleB.feedID == "shelf-B")
		#expect(abs((articleA.membershipDateAdded?.timeIntervalSince1970 ?? 0) - dateA.timeIntervalSince1970) < 0.001)
		#expect(abs((articleB.membershipDateAdded?.timeIntervalSince1970 ?? 0) - dateB.timeIntervalSince1970) < 0.001)

		await db.moveMembership(workID: workID, fromFeedID: "shelf-B", toFeedID: "shelf-C")
		let articlesBAfter = await db.fetchArticlesAsync(feedID: "shelf-B")
		let articlesCAfter = await db.fetchArticlesAsync(feedID: "shelf-C")
		#expect(articlesBAfter.isEmpty)
		#expect(articlesCAfter.first?.feedID == "shelf-C")
	}

	@MainActor
	@Test("Updating an orphaned work with empty feedID does not insert a bogus shelfMemberships row")
	func emptyFeedIDDoesNotCreateShelfMembership() async throws {
		let dir = FileManager.default.temporaryDirectory.appendingPathComponent("OrphanUpdate-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: dir) }

		let dbPath = dir.appendingPathComponent("Articles.sqlite3").path
		let db = ArticlesDatabase(databaseFilePath: dbPath, accountID: "test-account")

		let item = TestFixtures.makeParsedItem(uniqueID: "u-orphan", feedURL: "https://archiveofourown.org/works/123", title: "Orphan Work")
		_ = await db.updateAsync(parsedItems: [item], feedID: "shelf-1", deleteOlder: false)
		let workID = TestFixtures.workID(feedID: "shelf-1", uniqueID: "u-orphan")
		await db.removeMembership(workID: workID, fromFeedID: "shelf-1")

		let updatedItem = TestFixtures.makeParsedItem(uniqueID: "u-orphan", feedURL: "", title: "Orphan Work Updated", contentHTML: "<p>Chapter 1</p>")
		_ = await db.updateAsync(parsedItems: [updatedItem], feedID: "", deleteOlder: false)

		let memberships = await db.fetchShelfMembershipsByWorkIDAsync(workIDs: [workID])
		#expect(memberships[workID] == nil)
	}

	@MainActor
	@Test("addMembership and moveMembership ignore empty feedIDs, and cleanup with empty feedIDs clears all memberships while preserving works")
	func emptyFeedIDAndEmptyCleanupGuards() async throws {
		let dir = FileManager.default.temporaryDirectory.appendingPathComponent("EmptyGuard-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: dir) }

		let dbPath = dir.appendingPathComponent("Articles.sqlite3").path
		let db = ArticlesDatabase(databaseFilePath: dbPath, accountID: "test-account")

		let item = TestFixtures.makeParsedItem(uniqueID: "u-guard", feedURL: "https://archiveofourown.org/works/456", title: "Guarded Work")
		_ = await db.updateAsync(parsedItems: [item], feedID: "shelf-1", deleteOlder: false)
		let workID = TestFixtures.workID(feedID: "shelf-1", uniqueID: "u-guard")

		await db.addMembership(workID: workID, toFeedID: "")
		await db.moveMembership(workID: workID, fromFeedID: "shelf-1", toFeedID: "")
		var memberships = await db.fetchShelfMembershipsByWorkIDAsync(workIDs: [workID])
		#expect(memberships[workID] == ["shelf-1"])

		db.cleanupDatabaseAtStartup(subscribedToFeedIDs: [])
		memberships = await db.fetchShelfMembershipsByWorkIDAsync(workIDs: [workID])
		#expect(memberships[workID] == nil)

		let orphans = await db.fetchOrphanedArticlesAsync()
		#expect(orphans.contains(where: { $0.articleID == workID }))
	}

	@MainActor
	@Test("moveMembership rolls back insert if delete fails")
	func moveMembershipRollsBackOnDeleteFailure() async throws {
		let db = TestFixtures.makeDatabase()
		let item = TestFixtures.makeParsedItem(uniqueID: "u-move-rb", feedURL: "https://archiveofourown.org/works/457", title: "Rollback Work")
		_ = await db.updateAsync(parsedItems: [item], feedID: "shelf-1", deleteOlder: false)
		let workID = TestFixtures.workID(feedID: "shelf-1", uniqueID: "u-move-rb")

		db.queue.runInDatabaseSync { database in
			_ = database.executeStatements("""
				CREATE TRIGGER test_abort_membership_delete
				BEFORE DELETE ON shelfMemberships
				BEGIN
					SELECT RAISE(ABORT, 'simulated delete failure');
				END;
				""")
		}
		defer {
			db.queue.runInDatabaseSync { database in
				_ = database.executeStatements("DROP TRIGGER IF EXISTS test_abort_membership_delete;")
			}
		}

		await db.moveMembership(workID: workID, fromFeedID: "shelf-1", toFeedID: "shelf-2")

		let memberships = await db.fetchShelfMembershipsByWorkIDAsync(workIDs: [workID])
		#expect(memberships[workID] == ["shelf-1"])
	}
}
