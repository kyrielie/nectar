//
//  ActivityEventsTableTests.swift
//  ArticlesDatabaseTests
//

import XCTest
import Articles
import RSDatabase
import RSDatabaseObjC
@testable import ArticlesDatabase

@MainActor
final class ActivityEventsTableTests: XCTestCase {
	private var tempDir: URL!
	private var dbPath: String!
	private var articlesDB: ArticlesDatabase!
	private var queue: DatabaseQueue!

	override func setUpWithError() throws {
		tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
		try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		dbPath = tempDir.appendingPathComponent("DB.sqlite3").path
		articlesDB = ArticlesDatabase(databaseFilePath: dbPath, accountID: "test")
		queue = DatabaseQueue(databasePath: dbPath)
	}

	override func tearDownWithError() throws {
		queue = nil
		articlesDB = nil
		try? FileManager.default.removeItem(at: tempDir)
	}

	func testInsertAndPaginateEvents() {
		let now = Date()
		queue.runInDatabaseSync { db in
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
		queue.runInDatabaseSync { db in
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
		v7Queue.runInDatabaseSync { db in
			db.executeStatements("""
			CREATE TABLE works (workID TEXT NOT NULL PRIMARY KEY, uniqueID TEXT NOT NULL, title TEXT, contentText TEXT, markdown TEXT, url TEXT, externalURL TEXT, summary TEXT, imageURL TEXT, bannerImageURL TEXT, datePublished DATE, dateModified DATE, searchRowID INTEGER, authors TEXT, wordCount INTEGER, chapterCurrent INTEGER, chapterTotal INTEGER, isComplete BOOL, fandoms TEXT, relationships TEXT, characters TEXT, ratings TEXT, warnings TEXT, categories TEXT, additionalTags TEXT, series TEXT, commentCount INTEGER, kudosCount INTEGER, bookmarkCount INTEGER, hitCount INTEGER, isRestricted BOOL, language TEXT, collections TEXT, dateBookmarked DATE, lastPrefaceFetchDate DATE, isAmbrosiaItem BOOL NOT NULL DEFAULT 0, bookKey TEXT NOT NULL, firstAddedAt DATE NOT NULL DEFAULT 0, pendingUpdateDetectedAt DATE, wordCountRegressionFlaggedAt DATE, ao3ConfirmedMissingAt DATE);
			CREATE TABLE workContent (workID TEXT NOT NULL PRIMARY KEY, contentBytes INTEGER NOT NULL DEFAULT 0, pendingUpdateBytes INTEGER NOT NULL DEFAULT 0, contentHTML BLOB, pendingUpdateContentHTML BLOB);
			CREATE TABLE workState (workID TEXT NOT NULL PRIMARY KEY, read BOOL NOT NULL DEFAULT 0, starred BOOL NOT NULL DEFAULT 0, loved BOOL NOT NULL DEFAULT 0, scrollPosition REAL NOT NULL DEFAULT 0, readingProgress REAL, lastOpenedAt DATE, updatedAt DATE NOT NULL DEFAULT 0, kudosAttemptedAt DATE, kudosAttemptedAuthenticated BOOL NOT NULL DEFAULT 0);
			CREATE TABLE shelfMemberships (feedID TEXT NOT NULL, workID TEXT NOT NULL, dateAdded DATE NOT NULL DEFAULT 0, sourceUniqueID TEXT, isAmbrosiaSource BOOL NOT NULL DEFAULT 0, PRIMARY KEY (feedID, workID));
			CREATE TABLE annotations (annotationID TEXT NOT NULL PRIMARY KEY, articleID TEXT NOT NULL, bookKey TEXT, quoteExact TEXT NOT NULL, quotePrefix TEXT NOT NULL DEFAULT '', quoteSuffix TEXT NOT NULL DEFAULT '', rootSelector TEXT NOT NULL DEFAULT '.articleBody', startOffset INTEGER NOT NULL, endOffset INTEGER NOT NULL, color TEXT NOT NULL DEFAULT 'yellow', note TEXT, createdAt DATE NOT NULL, updatedAt DATE NOT NULL, orphanedAt DATE, lastReanchoredAt DATE, chapterTitle TEXT, hasHighlight BOOL NOT NULL DEFAULT 1, originalText TEXT, replacementText TEXT);
			INSERT INTO works (workID, uniqueID, title, bookKey) VALUES ('w-v7', 'u-v7', 'V7 Fic', 'bk-v7');
			INSERT INTO workState (workID, read, starred, loved, updatedAt) VALUES ('w-v7', 1, 1, 0, 1700000000);
			""")
		}

		try BackupSQLiteImportTable.importBackup(backupDatabasePath: v7Path, queue: queue)

		queue.runInDatabaseSync { db in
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

	func testImportV6BackupIntoV8Database() throws {
		let v6Path = tempDir.appendingPathComponent("v6_backup.sqlite3").path
		let v6Queue = DatabaseQueue(databasePath: v6Path)
		v6Queue.runInDatabaseSync { db in
			db.executeStatements("""
			CREATE TABLE works (workID TEXT NOT NULL PRIMARY KEY, uniqueID TEXT NOT NULL, title TEXT, contentHTML TEXT, contentText TEXT, markdown TEXT, url TEXT, externalURL TEXT, summary TEXT, imageURL TEXT, bannerImageURL TEXT, datePublished DATE, dateModified DATE, searchRowID INTEGER, authors TEXT, wordCount INTEGER, chapterCurrent INTEGER, chapterTotal INTEGER, isComplete BOOL, fandoms TEXT, relationships TEXT, characters TEXT, ratings TEXT, warnings TEXT, categories TEXT, additionalTags TEXT, series TEXT, commentCount INTEGER, kudosCount INTEGER, bookmarkCount INTEGER, hitCount INTEGER, isRestricted BOOL, language TEXT, collections TEXT, dateBookmarked DATE, lastPrefaceFetchDate DATE, isAmbrosiaItem BOOL NOT NULL DEFAULT 0, bookKey TEXT NOT NULL, firstAddedAt DATE NOT NULL DEFAULT 0, pendingUpdateContentHTML TEXT, pendingUpdateDetectedAt DATE, wordCountRegressionFlaggedAt DATE, ao3ConfirmedMissingAt DATE);
			CREATE TABLE workState (workID TEXT NOT NULL PRIMARY KEY, read BOOL NOT NULL DEFAULT 0, starred BOOL NOT NULL DEFAULT 0, loved BOOL NOT NULL DEFAULT 0, scrollPosition REAL NOT NULL DEFAULT 0, readingProgress REAL, lastOpenedAt DATE, updatedAt DATE NOT NULL DEFAULT 0, kudosAttemptedAt DATE, kudosAttemptedAuthenticated BOOL NOT NULL DEFAULT 0);
			CREATE TABLE shelfMemberships (feedID TEXT NOT NULL, workID TEXT NOT NULL, dateAdded DATE NOT NULL DEFAULT 0, sourceUniqueID TEXT, isAmbrosiaSource BOOL NOT NULL DEFAULT 0, PRIMARY KEY (feedID, workID));
			CREATE TABLE annotations (annotationID TEXT NOT NULL PRIMARY KEY, articleID TEXT NOT NULL, bookKey TEXT, quoteExact TEXT NOT NULL, quotePrefix TEXT NOT NULL DEFAULT '', quoteSuffix TEXT NOT NULL DEFAULT '', rootSelector TEXT NOT NULL DEFAULT '.articleBody', startOffset INTEGER NOT NULL, endOffset INTEGER NOT NULL, color TEXT NOT NULL DEFAULT 'yellow', note TEXT, createdAt DATE NOT NULL, updatedAt DATE NOT NULL, orphanedAt DATE, lastReanchoredAt DATE, chapterTitle TEXT, hasHighlight BOOL NOT NULL DEFAULT 1, originalText TEXT, replacementText TEXT);
			INSERT INTO works (workID, uniqueID, title, contentHTML, bookKey) VALUES ('w-v6', 'u-v6', 'V6 Fic', '<p>Hello v6</p>', 'bk-v6');
			INSERT INTO workState (workID, read, starred, loved, updatedAt) VALUES ('w-v6', 1, 0, 1, 1700001234);
			""")
		}

		try BackupSQLiteImportTable.importBackup(backupDatabasePath: v6Path, queue: queue)

		queue.runInDatabaseSync { db in
			guard let rs = db.executeQuery("SELECT read, starred, loved, readAt, starredAt, lovedAt FROM workState WHERE workID = 'w-v6';", withArgumentsIn: []) else {
				return XCTFail("Failed to query workState")
			}
			defer { rs.close() }
			XCTAssertTrue(rs.next())
			XCTAssertTrue(rs.bool(forColumn: "read"))
			XCTAssertFalse(rs.bool(forColumn: "starred"))
			XCTAssertTrue(rs.bool(forColumn: "loved"))
			XCTAssertEqual(rs.double(forColumn: "readAt"), 1_700_001_234, accuracy: 0.1)
			XCTAssertTrue(rs.columnIsNull("starredAt"))
			XCTAssertEqual(rs.double(forColumn: "lovedAt"), 1_700_001_234, accuracy: 0.1)
		}
	}

	func testImportV8BackupPreservesActivityEventsAndTimestamps() throws {
		let v8Path = tempDir.appendingPathComponent("v8_backup.sqlite3").path
		_ = ArticlesDatabase(databaseFilePath: v8Path, accountID: "backup")
		let v8Queue = DatabaseQueue(databasePath: v8Path)
		v8Queue.runInDatabaseSync { db in
			db.executeStatements("""
			INSERT INTO works (workID, uniqueID, title, bookKey) VALUES ('w-v8', 'u-v8', 'V8 Fic', 'bk-v8');
			INSERT INTO workState (workID, read, starred, loved, updatedAt, readAt, starredAt, lovedAt) VALUES ('w-v8', 1, 1, 0, 1700005000, 1700001000, 1700002000, NULL);
			""")
			let ev = ActivityEvent(
				eventID: "ev-v8-1",
				kind: .statusChange,
				workID: "w-v8",
				bookKey: "bk-v8",
				occurredAt: Date(timeIntervalSince1970: 1_700_002_000),
				payload: .statusChange(key: "starred", value: true, title: "V8 Fic", author: nil)
			)
			ActivityEventsTable.insertEvent(ev, in: db)
		}

		try BackupSQLiteImportTable.importBackup(backupDatabasePath: v8Path, queue: queue)

		queue.runInDatabaseSync { db in
			guard let rs = db.executeQuery("SELECT readAt, starredAt, lovedAt FROM workState WHERE workID = 'w-v8';", withArgumentsIn: []) else {
				return XCTFail("Failed to query workState")
			}
			defer { rs.close() }
			XCTAssertTrue(rs.next())
			XCTAssertEqual(rs.double(forColumn: "readAt"), 1_700_001_000, accuracy: 0.1)
			XCTAssertEqual(rs.double(forColumn: "starredAt"), 1_700_002_000, accuracy: 0.1)
			XCTAssertTrue(rs.columnIsNull("lovedAt"))

			let events = ActivityEventsTable.fetchEvents(workID: "w-v8", bookKey: "bk-v8", in: db)
			XCTAssertEqual(events.count, 1)
			XCTAssertEqual(events[0].eventID, "ev-v8-1")
		}
	}

	func testStatusesTableRecordsDiffOnlyStatusChangesAndTimestamps() {
		let statusesTable = StatusesTable(queue: queue)
		queue.runInDatabaseSync { db in
			db.executeStatements("""
			INSERT INTO works (workID, uniqueID, title, bookKey) VALUES ('w-diff-1', 'u-diff-1', 'Diff One', 'bk-diff-1');
			INSERT INTO works (workID, uniqueID, title, bookKey) VALUES ('w-diff-2', 'u-diff-2', 'Diff Two', 'bk-diff-2');
			INSERT INTO workState (workID, read, starred, loved, updatedAt) VALUES ('w-diff-1', 1, 0, 0, 1700000000);
			INSERT INTO workState (workID, read, starred, loved, updatedAt) VALUES ('w-diff-2', 0, 0, 0, 1700000000);
			""")

			// Mark both read=true: only w-diff-2 actually changes.
			_ = statusesTable.mark(Set(["w-diff-1", "w-diff-2"]), .read, true, db)
			// Repeat with identical flag: 0 rows should change.
			_ = statusesTable.mark(Set(["w-diff-1", "w-diff-2"]), .read, true, db)

			let events = ActivityEventsTable.fetchEvents(kind: .statusChange, limit: 20, in: db)
			XCTAssertEqual(events.count, 1)
			XCTAssertEqual(events.first?.workID, "w-diff-2")

			guard let rs = db.executeQuery("SELECT readAt FROM workState WHERE workID = 'w-diff-2';", withArgumentsIn: []) else {
				return XCTFail("Failed to query readAt")
			}
			defer { rs.close() }
			XCTAssertTrue(rs.next())
			XCTAssertFalse(rs.columnIsNull("readAt"))
		}
	}

	func testSearchHistoryCapAndClearOperations() {
		let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
		queue.runInDatabaseSync { db in
			for i in 0..<5 {
				let search = ActivityEvent(
					kind: .search,
					occurredAt: baseDate.addingTimeInterval(TimeInterval(i * 60)),
					payload: .search(query: "query \(i)", filterSummary: nil, resultCount: i)
				)
				ActivityEventsTable.insertEvent(search, in: db)
				ActivityEventsTable.pruneSearchEvents(keepingNewest: 3, in: db)
			}
			let searches = ActivityEventsTable.fetchEvents(kind: .search, limit: 10, in: db)
			XCTAssertEqual(searches.count, 3)

			let oldImport = ActivityEvent(
				kind: .import,
				occurredAt: baseDate.addingTimeInterval(-86_400 * 120),
				payload: .import(source: "epub", title: "Old Book", author: nil)
			)
			ActivityEventsTable.insertEvent(oldImport, in: db)

			ActivityEventsTable.clearSearchHistory(in: db)
			XCTAssertEqual(ActivityEventsTable.fetchEvents(kind: .search, limit: 10, in: db).count, 0)
			XCTAssertEqual(ActivityEventsTable.fetchEvents(kind: .import, limit: 10, in: db).count, 1)

			ActivityEventsTable.clearEventsOlderThan(baseDate.addingTimeInterval(-86_400 * 30), in: db)
			XCTAssertEqual(ActivityEventsTable.fetchEvents(limit: 10, in: db).count, 0)
		}
	}

	func testSessionDoesNotCoalesceBeyondTwoMinutes() {
		let t0 = Date(timeIntervalSince1970: 1_700_000_000)
		queue.runInDatabaseSync { db in
			ActivityEventsTable.upsertOrCoalesceSession(
				workID: "w-sep",
				bookKey: "bk-sep",
				occurredAt: t0,
				endedAt: t0.addingTimeInterval(60),
				percentStart: 0.1,
				percentEnd: 0.2,
				wordsReadDelta: 400,
				activeSecondsDelta: 60,
				title: "Separate",
				author: nil,
				in: db
			)
			// 5 minutes after endedAt (t0 + 60 + 300)
			ActivityEventsTable.upsertOrCoalesceSession(
				workID: "w-sep",
				bookKey: "bk-sep",
				occurredAt: t0.addingTimeInterval(360),
				endedAt: t0.addingTimeInterval(420),
				percentStart: 0.2,
				percentEnd: 0.3,
				wordsReadDelta: 300,
				activeSecondsDelta: 60,
				title: "Separate",
				author: nil,
				in: db
			)
			let events = ActivityEventsTable.fetchEvents(workID: "w-sep", bookKey: "bk-sep", in: db)
			XCTAssertEqual(events.count, 2)
		}
	}

	func testRecordingPreferenceToggleGatesStatusChangeLogging() {
		let originalRecording = ActivityEventsTable.isRecordingEnabled
		defer { ActivityEventsTable.isRecordingEnabled = originalRecording }

		let now = Date()
		queue.runInDatabaseSync { db in
			db.executeUpdate(
				"insert or replace into workState (workID, read, starred, dateArrived, updatedAt) values (?, 0, 0, ?, ?);",
				withArgumentsIn: ["work-gate-1", now, now]
			)
		}

		let table = StatusesTable(queue: queue)
		ActivityEventsTable.isRecordingEnabled = false
		queue.runInDatabaseSync { db in
			_ = table.mark(Set(["work-gate-1"]), .starred, true, db)
			let eventsWhileOff = ActivityEventsTable.fetchEvents(workID: "work-gate-1", bookKey: nil, in: db)
			XCTAssertEqual(eventsWhileOff.count, 0)
		}

		ActivityEventsTable.isRecordingEnabled = true
		queue.runInDatabaseSync { db in
			_ = table.mark(Set(["work-gate-1"]), .starred, false, db)
			let eventsWhileOn = ActivityEventsTable.fetchEvents(workID: "work-gate-1", bookKey: nil, in: db)
			XCTAssertEqual(eventsWhileOn.count, 1)
		}
	}

	func testFetchEventsExcludesHiddenWorksAndRespectsProtectedVisibility() {
		let originalKeepProtected = TagIgnoreEvaluator.keepProtectedWorksVisible
		defer { TagIgnoreEvaluator.keepProtectedWorksVisible = originalKeepProtected }

		let now = Date()
		queue.runInDatabaseSync { db in
			db.executeUpdate("INSERT OR REPLACE INTO works (workID, uniqueID, bookKey) VALUES ('w-hidden', 'u-hidden', 'bk-hidden');", withArgumentsIn: [])
			db.executeUpdate("INSERT OR REPLACE INTO ignoreRules (ruleID, kind, value, normalizedValue, createdAt) VALUES ('rule-1', 'tag', 'Secret', 'secret', 0);", withArgumentsIn: [])
			db.executeUpdate("INSERT OR REPLACE INTO workState (workID, starred) VALUES ('w-hidden', 1);", withArgumentsIn: [])
			db.executeUpdate("INSERT OR REPLACE INTO hiddenArticles (articleID, ruleID) VALUES ('w-hidden', 'rule-1');", withArgumentsIn: [])

			ActivityEventsTable.insertEvent(
				ActivityEvent(kind: .import, workID: "w-hidden", occurredAt: now, payload: .import(source: "ao3", title: "Hidden Work", author: "A")),
				in: db
			)
			ActivityEventsTable.insertEvent(
				ActivityEvent(kind: .import, workID: "w-visible", occurredAt: now.addingTimeInterval(1), payload: .import(source: "ao3", title: "Visible Work", author: "B")),
				in: db
			)
			ActivityEventsTable.insertEvent(
				ActivityEvent(kind: .search, workID: nil, occurredAt: now.addingTimeInterval(2), payload: .search(query: "fluff", filterSummary: nil, resultCount: 1)),
				in: db
			)

			TagIgnoreEvaluator.keepProtectedWorksVisible = false
			let filtered = ActivityEventsTable.fetchEvents(limit: 10, in: db)
			XCTAssertEqual(filtered.compactMap(\.workID), ["w-visible"])
			XCTAssertEqual(filtered.count, 2)
			XCTAssertTrue(ActivityEventsTable.fetchEvents(workID: "w-hidden", bookKey: nil, in: db).isEmpty)

			TagIgnoreEvaluator.keepProtectedWorksVisible = true
			let withProtected = ActivityEventsTable.fetchEvents(limit: 10, in: db)
			XCTAssertEqual(withProtected.count, 3)
			XCTAssertEqual(ActivityEventsTable.fetchEvents(workID: "w-hidden", bookKey: nil, in: db).count, 1)
		}
	}

	func testCompositeCursorPaginationPreservesEqualTimestampEvents() {
		let sameTimestamp = Date(timeIntervalSince1970: 1_750_000_000)

		queue.runInDatabaseSync { db in
			for id in ["evt-1", "evt-2", "evt-3", "evt-4"] {
				ActivityEventsTable.insertEvent(
					ActivityEvent(
						eventID: id,
						kind: .import,
						workID: nil,
						occurredAt: sameTimestamp,
						payload: .import(source: "ao3", title: id, author: nil)
					),
					in: db
				)
			}

			let page1 = ActivityEventsTable.fetchEvents(limit: 2, in: db)
			XCTAssertEqual(page1.map(\.eventID), ["evt-4", "evt-3"])

			let page2 = ActivityEventsTable.fetchEvents(
				beforeDate: page1.last?.occurredAt,
				beforeEventID: page1.last?.eventID,
				limit: 2,
				in: db
			)
			XCTAssertEqual(page2.map(\.eventID), ["evt-2", "evt-1"])

			let page3 = ActivityEventsTable.fetchEvents(
				beforeDate: page2.last?.occurredAt,
				beforeEventID: page2.last?.eventID,
				limit: 2,
				in: db
			)
			XCTAssertTrue(page3.isEmpty)
		}
	}

}
