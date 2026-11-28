//
//  FeedSettingsDatabaseMigrationTests.swift
//  AccountTests
//
//  Coverage for the ao3-arbitrary-page-fetch plan (Part 8): seeds a
//  feedSettings row with only the legacy ao3SearchLastFetchedPage column
//  set (pre-migration schema), then opens it through FeedSettingsDatabase
//  (which runs the migration on init) and confirms ao3SearchFetchedPages
//  backfills to the exact expected set -- Set(1...oldValue), since every
//  page fetched before this feature existed was fetched sequentially with
//  no gaps.
//

import XCTest
import RSDatabaseObjC
@testable import Account

@MainActor final class FeedSettingsDatabaseMigrationTests: XCTestCase {

	private var databasePath: String!

	override func setUp() async throws {
		let tempDirectory = FileManager.default.temporaryDirectory
		databasePath = tempDirectory.appendingPathComponent("FeedSettingsDatabaseMigrationTests-\(UUID().uuidString).sqlite3").path
	}

	override func tearDown() async throws {
		try? FileManager.default.removeItem(atPath: databasePath)
		databasePath = nil
	}

	/// Builds the pre-migration schema directly (no ao3SearchFetchedPages
	/// or ao3SearchTotalPages column at all -- the shape any row created
	/// before this feature existed would have), then seeds one row with
	/// only the legacy ao3SearchLastFetchedPage column populated.
	private func seedLegacyRow(feedURL: String, legacyLastFetchedPage: Int) {
		let database = FMDatabase(path: databasePath)!
		database.open()
		database.executeStatements("""
		CREATE TABLE IF NOT EXISTS feedSettings (feedURL TEXT PRIMARY KEY, feedID TEXT NOT NULL DEFAULT '', homePageURL TEXT, iconURL TEXT, faviconURL TEXT, editedName TEXT, contentHash TEXT, newArticleNotificationsEnabled INTEGER NOT NULL DEFAULT 0, authors TEXT, conditionalGetInfoLastModified TEXT, conditionalGetInfoEtag TEXT, conditionalGetInfoDate REAL, cacheControlInfoDateCreated REAL, cacheControlInfoMaxAge REAL, externalID TEXT, folderRelationship TEXT, lastCheckDate REAL, lastResponseCode INTEGER, ao3SearchLastFetchedPage INTEGER);
		""")
		database.executeUpdate("INSERT INTO feedSettings (feedURL, feedID, ao3SearchLastFetchedPage) VALUES (?, ?, ?);", withArgumentsIn: [feedURL, feedURL, legacyLastFetchedPage])
		database.close()
	}

	func testBackfillFromLegacyColumnProducesExactExpectedSet() {
		let feedURL = "https://archiveofourown.org/works?work_search%5Bquery%5D=migration-test"
		seedLegacyRow(feedURL: feedURL, legacyLastFetchedPage: 4)

		// Opening FeedSettingsDatabase runs the migration synchronously
		// inside init (serialDispatchQueue.sync).
		let migratedDatabase = FeedSettingsDatabase(databasePath: databasePath)

		let rows = migratedDatabase.allRows()
		let row = rows[feedURL]
		XCTAssertEqual(row?.ao3SearchFetchedPages, Set(1...4))
	}

	func testBackfillLeavesRowsWithNoLegacyValueUntouched() {
		let feedURL = "https://example.com/ordinary-feed"
		let database = FMDatabase(path: databasePath)!
		database.open()
		database.executeStatements("""
		CREATE TABLE IF NOT EXISTS feedSettings (feedURL TEXT PRIMARY KEY, feedID TEXT NOT NULL DEFAULT '', homePageURL TEXT, iconURL TEXT, faviconURL TEXT, editedName TEXT, contentHash TEXT, newArticleNotificationsEnabled INTEGER NOT NULL DEFAULT 0, authors TEXT, conditionalGetInfoLastModified TEXT, conditionalGetInfoEtag TEXT, conditionalGetInfoDate REAL, cacheControlInfoDateCreated REAL, cacheControlInfoMaxAge REAL, externalID TEXT, folderRelationship TEXT, lastCheckDate REAL, lastResponseCode INTEGER, ao3SearchLastFetchedPage INTEGER);
		""")
		database.executeUpdate("INSERT INTO feedSettings (feedURL, feedID) VALUES (?, ?);", withArgumentsIn: [feedURL, feedURL])
		database.close()

		let migratedDatabase = FeedSettingsDatabase(databasePath: databasePath)

		let rows = migratedDatabase.allRows()
		let row = rows[feedURL]
		XCTAssertNil(row?.ao3SearchFetchedPages)
		XCTAssertNil(row?.ao3SearchTotalPages)
	}

	func testAo3SearchTotalPagesHasNoLegacyBackfillAndStartsNil() {
		let feedURL = "https://archiveofourown.org/works?work_search%5Bquery%5D=migration-test-2"
		seedLegacyRow(feedURL: feedURL, legacyLastFetchedPage: 2)

		let migratedDatabase = FeedSettingsDatabase(databasePath: databasePath)

		let row = migratedDatabase.allRows()[feedURL]
		XCTAssertEqual(row?.ao3SearchFetchedPages, Set(1...2))
		XCTAssertNil(row?.ao3SearchTotalPages)
	}

	func testExportSnapshotPrunesOrphansAndStaleHTTPCachesOnCopyOnly() throws {
		let feedSettingsDB = FeedSettingsDatabase(databasePath: databasePath)
		let now = Date()
		let staleDate = now.addingTimeInterval(-100 * 86400)
		let recentDate = now.addingTimeInterval(-5 * 86400)

		// Seed three rows directly via FMDatabase: active stale, active recent, and orphaned.
		let seedDB = FMDatabase(path: databasePath)!
		XCTAssertTrue(seedDB.open())
		let insertSQL = """
		INSERT INTO feedSettings (
		  feedURL, feedID, editedName,
		  conditionalGetInfoLastModified, conditionalGetInfoEtag, conditionalGetInfoDate,
		  cacheControlInfoDateCreated, cacheControlInfoMaxAge, lastCheckDate, lastResponseCode
		) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
		"""
		XCTAssertTrue(seedDB.executeUpdate(insertSQL, withArgumentsIn: [
			"https://example.com/stale", "feed-stale", "Stale Custom Name",
			"Mon, 01 Jan 2024 00:00:00 GMT", "\"etag-stale\"", staleDate.timeIntervalSince1970,
			staleDate.timeIntervalSince1970, 3600.0, staleDate.timeIntervalSince1970, 200
		]))
		XCTAssertTrue(seedDB.executeUpdate(insertSQL, withArgumentsIn: [
			"https://example.com/recent", "feed-recent", "Recent Custom Name",
			"Tue, 02 Jan 2024 00:00:00 GMT", "\"etag-recent\"", recentDate.timeIntervalSince1970,
			recentDate.timeIntervalSince1970, 3600.0, recentDate.timeIntervalSince1970, 304
		]))
		XCTAssertTrue(seedDB.executeUpdate(insertSQL, withArgumentsIn: [
			"https://example.com/orphan", "feed-orphan", "Orphan Feed",
			"Wed, 03 Jan 2024 00:00:00 GMT", "\"etag-orphan\"", staleDate.timeIntervalSince1970,
			staleDate.timeIntervalSince1970, 3600.0, staleDate.timeIntervalSince1970, 200
		]))
		seedDB.close()

		let exportPath = FileManager.default.temporaryDirectory
			.appendingPathComponent("FeedSettingsExport-\(UUID().uuidString).sqlite3").path
		defer { try? FileManager.default.removeItem(atPath: exportPath) }

		try feedSettingsDB.exportSnapshot(toPath: exportPath, activeFeedIDs: ["feed-stale", "feed-recent"])

		let exportedDB = FeedSettingsDatabase(databasePath: exportPath)
		let exportedRows = exportedDB.allRows()
		XCTAssertNil(exportedRows["https://example.com/orphan"])

		let staleRow = try XCTUnwrap(exportedRows["https://example.com/stale"])
		XCTAssertEqual(staleRow.editedName, "Stale Custom Name")
		XCTAssertNil(staleRow.conditionalGetInfo)
		XCTAssertNil(staleRow.conditionalGetInfoDate)
		XCTAssertNil(staleRow.cacheControlInfo)
		XCTAssertNil(staleRow.lastResponseCode)

		let recentRow = try XCTUnwrap(exportedRows["https://example.com/recent"])
		XCTAssertEqual(recentRow.editedName, "Recent Custom Name")
		XCTAssertNotNil(recentRow.conditionalGetInfo)
		XCTAssertNotNil(recentRow.cacheControlInfo)
		XCTAssertEqual(recentRow.lastResponseCode, 304)

		// Live database remains untouched.
		let liveRows = feedSettingsDB.allRows()
		XCTAssertNotNil(liveRows["https://example.com/orphan"])
		XCTAssertNotNil(liveRows["https://example.com/stale"]?.conditionalGetInfo)
	}
}
