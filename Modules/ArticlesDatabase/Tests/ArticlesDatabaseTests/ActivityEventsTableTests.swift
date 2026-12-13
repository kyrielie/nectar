//
//  ActivityEventsTableTests.swift
//  ArticlesDatabaseTests
//

import XCTest
import RSDatabase
@testable import ArticlesDatabase

final class ActivityEventsTableTests: XCTestCase {
	private var tempDir: URL!
	private var dbPath: String!
	private var queue: DatabaseQueue!

	override func setUpWithError() throws {
		tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
		try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		dbPath = tempDir.appendingPathComponent("DB.sqlite3").path
		queue = DatabaseQueue(databasePath: dbPath)
		queue.runInDatabase { databaseResult in
			guard case .success(let database) = databaseResult else {
				XCTFail("Failed to open database")
				return
			}
			database.executeStatements(ArticlesDatabase.tableCreationStatements)
		}
	}

	override func tearDownWithError() throws {
		queue = nil
		try? FileManager.default.removeItem(at: tempDir)
	}

	func testInsertAndPaginateEvents() {
		let now = Date()
		queue.runInDatabase { result in
			guard case .success(let db) = result else { return XCTFail("Failed to open database") }
			for i in 0..<5 {
				let event = ActivityEvent(
					kind: i % 2 == 0 ? .statusChange : .search,
					workID: i % 2 == 0 ? "w-\(i)" : nil,
					occurredAt: now.addingTimeInterval(TimeInterval(i * 10)),
					payload: i % 2 == 0
						? .statusChange(key: "starred", value: true, title: "Work \(i)", author: "Author")
						: .search(query: "fluff \(i)", filterSummary: nil, resultCount: i)
				)
				ActivityEventsTable.insertEvent(event, in: db)
			}

			let page1 = ActivityEventsTable.fetchEvents(limit: 2, in: db)
			XCTAssertEqual(page1.count, 2)
			XCTAssertEqual(page1[0].occurredAt.timeIntervalSince1970, now.addingTimeInterval(40).timeIntervalSince1970, accuracy: 0.01)

			let page2 = ActivityEventsTable.fetchEvents(beforeDate: page1.last?.occurredAt, limit: 2, in: db)
			XCTAssertEqual(page2.count, 2)
			XCTAssertEqual(page2[0].occurredAt.timeIntervalSince1970, now.addingTimeInterval(20).timeIntervalSince1970, accuracy: 0.01)

			let searches = ActivityEventsTable.fetchEvents(kind: .search, limit: 10, in: db)
			XCTAssertEqual(searches.count, 2)
		}
	}

	func testSessionCoalescingWithinTwoMinutes() {
		let t0 = Date(timeIntervalSince1970: 1_700_000_000)
		queue.runInDatabase { result in
			guard case .success(let db) = result else { return XCTFail("Failed to open database") }
			ActivityEventsTable.upsertOrCoalesceSession(
				workID: "w1",
				bookKey: "bk1",
				occurredAt: t0,
				endedAt: t0.addingTimeInterval(60),
				percentStart: 0.1,
				percentEnd: 0.2,
				wordsReadDelta: 500,
				activeSecondsDelta: 60,
				title: "Title",
				author: "Author",
				in: db
			)
			// Within 2 minutes of endedAt (t0 + 60 + 90 = t0 + 150)
			ActivityEventsTable.upsertOrCoalesceSession(
				workID: "w1",
				bookKey: "bk1",
				occurredAt: t0.addingTimeInterval(150),
				endedAt: t0.addingTimeInterval(210),
				percentStart: 0.2,
				percentEnd: 0.35,
				wordsReadDelta: 700,
				activeSecondsDelta: 60,
				title: "Title",
				author: "Author",
				in: db
			)

			let events = ActivityEventsTable.fetchEvents(workID: "w1", bookKey: "bk1", in: db)
			XCTAssertEqual(events.count, 1)
			if case .session(let start, let end, let words, let seconds, _, _) = events[0].payload {
				XCTAssertEqual(start ?? -1, 0.1, accuracy: 0.001)
				XCTAssertEqual(end ?? -1, 0.35, accuracy: 0.001)
				XCTAssertEqual(words, 1200)
				XCTAssertEqual(seconds, 120)
			} else {
				XCTFail("Expected session payload")
			}
		}
	}

	func testImportV7BackupIntoV8Database() throws {
		let v7Path = tempDir.appendingPathComponent("v7_backup.sqlite3").path
		let v7Queue = DatabaseQueue(databasePath: v7Path)
		v7Queue.runInDatabase { result in
			guard case .success(let db) = result else { return XCTFail("Failed to open database") }
			db.executeStatements("""
			CREATE TABLE works (workID TEXT NOT NULL PRIMARY KEY, uniqueID TEXT NOT NULL, title TEXT, contentText TEXT, markdown TEXT, url TEXT, externalURL TEXT, summary TEXT, imageURL TEXT, bannerImageURL TEXT, datePublished DATE, dateModified DATE, searchRowID INTEGER, authors TEXT, wordCount INTEGER, chapterCurrent INTEGER, chapterTotal INTEGER, isComplete BOOL, fandoms TEXT, relationships TEXT, characters TEXT, ratings TEXT, warnings TEXT, categories TEXT, additionalTags TEXT, series TEXT, commentCount INTEGER, kudosCount INTEGER, bookmarkCount INTEGER, hitCount INTEGER, isRestricted BOOL, language TEXT, collections TEXT, dateBookmarked DATE, lastPrefaceFetchDate DATE, isAmbrosiaItem BOOL NOT NULL DEFAULT 0, bookKey TEXT NOT NULL, firstAddedAt DATE NOT NULL DEFAULT 0, pendingUpdateDetectedAt DATE, wordCountRegressionFlaggedAt DATE, ao3ConfirmedMissingAt DATE);
			CREATE TABLE workContent (workID TEXT NOT NULL PRIMARY KEY, contentBytes INTEGER NOT NULL DEFAULT 0, pendingUpdateBytes INTEGER NOT NULL DEFAULT 0, contentHTML BLOB, pendingUpdateContentHTML BLOB);
			CREATE TABLE workState (workID TEXT NOT NULL PRIMARY KEY, read BOOL NOT NULL DEFAULT 0, starred BOOL NOT NULL DEFAULT 0, loved BOOL NOT NULL DEFAULT 0, scrollPosition REAL NOT NULL DEFAULT 0, readingProgress REAL, lastOpenedAt DATE, updatedAt DATE NOT NULL DEFAULT 0, kudosAttemptedAt DATE, kudosAttemptedAuthenticated BOOL NOT NULL DEFAULT 0);
			CREATE TABLE shelfMemberships (feedID TEXT NOT NULL, workID TEXT NOT NULL, dateAdded DATE NOT NULL DEFAULT 0, sourceUniqueID TEXT, isAmbrosiaSource BOOL NOT NULL DEFAULT 0, PRIMARY KEY (feedID, workID));
			INSERT INTO works (workID, uniqueID, title, bookKey) VALUES ('w-v7', 'u-v7', 'V7 Fic', 'bk-v7');
			INSERT INTO workState (workID, read, starred, loved, updatedAt) VALUES ('w-v7', 1, 1, 0, 1700000000);
			""")
		}

		try BackupSQLiteImportTable.importBackup(backupDatabasePath: v7Path, queue: queue)

		queue.runInDatabase { result in
			guard case .success(let db) = result else { return XCTFail("Failed to open database") }
			guard let rs = db.executeQuery("SELECT read, starred, readAt, starredAt, lovedAt FROM workState WHERE workID = 'w-v7';", withArgumentsIn: []) else {
				return XCTFail("Failed to query workState")
			}
			defer { rs.close() }
			XCTAssertTrue(rs.next())
			XCTAssertTrue(rs.bool(forColumn: "read"))
			XCTAssertTrue(rs.bool(forColumn: "starred"))
			XCTAssertEqual(rs.double(forColumn: "readAt"), 1_700_000_000, accuracy: 0.1)
			XCTAssertEqual(rs.double(forColumn: "starredAt"), 1_700_000_000, accuracy: 0.1)
			XCTAssertTrue(rs.columnIsNull("lovedAt"))
		}
	}
}
