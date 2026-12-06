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
import RSWeb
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

		// Seed three rows via FeedSettingsDatabase public/internal APIs: active stale, active recent, and orphaned.
		let staleURL = "https://example.com/stale"
		feedSettingsDB.ensureFeedExists(staleURL, feedID: "feed-stale")
		feedSettingsDB.setString("Stale Custom Name", for: staleURL, column: .editedName)
		feedSettingsDB.setConditionalGetInfo(
			HTTPConditionalGetInfo(lastModified: "Mon, 01 Jan 2024 00:00:00 GMT", etag: "\"etag-stale\""),
			for: staleURL
		)
		feedSettingsDB.setDate(staleDate, for: staleURL, column: .conditionalGetInfoDate)
		feedSettingsDB.setCacheControlInfo(CacheControlInfo(dateCreated: staleDate, maxAge: 3600.0), for: staleURL)
		feedSettingsDB.setDate(staleDate, for: staleURL, column: .lastCheckDate)
		feedSettingsDB.setInt(200, for: staleURL, column: .lastResponseCode)

		let recentURL = "https://example.com/recent"
		feedSettingsDB.ensureFeedExists(recentURL, feedID: "feed-recent")
		feedSettingsDB.setString("Recent Custom Name", for: recentURL, column: .editedName)
		feedSettingsDB.setConditionalGetInfo(
			HTTPConditionalGetInfo(lastModified: "Tue, 02 Jan 2024 00:00:00 GMT", etag: "\"etag-recent\""),
			for: recentURL
		)
		feedSettingsDB.setDate(recentDate, for: recentURL, column: .conditionalGetInfoDate)
		feedSettingsDB.setCacheControlInfo(CacheControlInfo(dateCreated: recentDate, maxAge: 3600.0), for: recentURL)
		feedSettingsDB.setDate(recentDate, for: recentURL, column: .lastCheckDate)
		feedSettingsDB.setInt(304, for: recentURL, column: .lastResponseCode)

		let orphanURL = "https://example.com/orphan"
		feedSettingsDB.ensureFeedExists(orphanURL, feedID: "feed-orphan")
		feedSettingsDB.setString("Orphan Feed", for: orphanURL, column: .editedName)
		feedSettingsDB.setConditionalGetInfo(
			HTTPConditionalGetInfo(lastModified: "Wed, 03 Jan 2024 00:00:00 GMT", etag: "\"etag-orphan\""),
			for: orphanURL
		)
		feedSettingsDB.setDate(staleDate, for: orphanURL, column: .conditionalGetInfoDate)
		feedSettingsDB.setCacheControlInfo(CacheControlInfo(dateCreated: staleDate, maxAge: 3600.0), for: orphanURL)
		feedSettingsDB.setDate(staleDate, for: orphanURL, column: .lastCheckDate)
		feedSettingsDB.setInt(200, for: orphanURL, column: .lastResponseCode)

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
		XCTAssertLessThan(abs((recentRow.lastCheckDate?.timeIntervalSinceReferenceDate ?? 0) - recentDate.timeIntervalSinceReferenceDate), 1.0)

		// Live database remains untouched.
		let liveRows = feedSettingsDB.allRows()
		XCTAssertNotNil(liveRows["https://example.com/orphan"])
		XCTAssertNotNil(liveRows["https://example.com/stale"]?.conditionalGetInfo)
	}
}
