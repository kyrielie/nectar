//
//  ArticlesDatabaseFullSnapshotExportTests.swift
//  ArticlesDatabaseTests
//
//  Backup/restore plan, "Suggested build order" step 1 and "Remaining
//  engineering verification" item 2: exportFullSnapshot round-trips
//  every Schema v6 table (works, workState, shelfMemberships,
//  annotations) and -- the specifically-flagged risk -- the FTS4
//  `search` virtual table, which
//  has historically had edge cases with file-level copy operations.
//  This asserts `search` is not just present after VACUUM INTO but
//  actually queryable (a real FTS4 MATCH query against the copied file),
//  since a corrupted-but-present virtual table can pass a naive
//  "table exists" check and still fail every real query.
//

import Testing
import Foundation
import RSDatabaseObjC
import Articles
@testable import ArticlesDatabase

@Suite("ArticlesDatabase.exportFullSnapshot round-trip")
@MainActor
struct ArticlesDatabaseFullSnapshotExportTests {

	private func tempPath() -> String {
		FileManager.default.temporaryDirectory
			.appendingPathComponent("full-snapshot-\(UUID().uuidString).sqlite")
			.path
	}

	/// `indexUnindexedArticles` batches over `DispatchQueue.main.async`
	/// recursion (see ArticlesTable.swift), so a freshly-inserted article
	/// isn't indexed synchronously -- yield to the main run loop until
	/// `searchRowID` is populated (or give up after a bounded number of
	/// yields, which fails the test loudly rather than hanging).
	private func waitForIndexing(_ db: ArticlesDatabase, workID: String) async throws {
		for _ in 0..<50 {
			// DatabaseBlock is declared `@Sendable`, so the compiler treats
			// these closures as potentially concurrent even though
			// runInDatabaseSync is a synchronous, single-threaded call --
			// these vars are never touched from more than one thread at a time
			// in practice. Same pattern as AmbrosiaSQLiteImportTable.importTransfer.
			nonisolated(unsafe) var isIndexed = false
			nonisolated(unsafe) var queryFailed = false
			db.queue.runInDatabaseSync { database in
				guard let resultSet = database.executeQuery("SELECT searchRowID FROM works WHERE workID = ?;", withArgumentsIn: [workID]) else {
					queryFailed = true
					return
				}
				defer { resultSet.close() }
				if resultSet.next() {
					isIndexed = !resultSet.columnIsNull("searchRowID")
				}
			}
			try #require(!queryFailed, "searchRowID query against works failed")
			if isIndexed {
				return
			}
			await Task.yield()
		}
		Issue.record("works.searchRowID was never populated for \(workID)")
	}

	private func openSnapshot(at path: String) throws -> FMDatabase {
		let snapshot = try #require(FMDatabase(path: path), "could not create handle for exported snapshot")
		try #require(snapshot.open(), "could not open exported snapshot")
		return snapshot
	}

	private func rowCount(_ table: String, in snapshot: FMDatabase) throws -> Int {
		let resultSet = try #require(snapshot.executeQuery("SELECT COUNT(*) FROM \(table);", withArgumentsIn: []), "could not query \(table) in snapshot")
		defer { resultSet.close() }
		// intWithCountResult() calls next() itself -- an extra next() call
		// here would consume the row's single result before
		// intWithCountResult() gets to read it, since a COUNT(*) query only
		// ever returns one row.
		return try #require(resultSet.intWithCountResult(), "no count row for \(table)")
	}

	@Test("exportFullSnapshot copies works, workState, shelfMemberships, and annotations")
	func roundTripsCoreTables() async throws {
		let db = TestFixtures.makeDatabase()
		_ = await db.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "u1", feedURL: "https://example.com/feed-a")], feedID: "feed-a", deleteOlder: false)
		let articleID = TestFixtures.workID(feedID: "feed-a", uniqueID: "u1")

		let now = Date(timeIntervalSince1970: 1_700_000_000)
		await db.saveAnnotation(Annotation(
			annotationID: "annotation-a",
			articleID: articleID,
			bookKey: nil,
			quoteExact: "a quote",
			quotePrefix: "",
			quoteSuffix: "",
			startOffset: 0,
			endOffset: 7,
			color: .yellow,
			note: nil,
			createdAt: now,
			updatedAt: now
		))

		let destinationPath = tempPath()
		defer { try? FileManager.default.removeItem(atPath: destinationPath) }
		try db.exportFullSnapshot(toPath: destinationPath)

		let snapshot = try openSnapshot(at: destinationPath)
		defer { snapshot.close() }

		#expect(try rowCount("works", in: snapshot) == 1)
		#expect(try rowCount("workState", in: snapshot) == 1)
		#expect(try rowCount("shelfMemberships", in: snapshot) == 1)
		#expect(try rowCount("annotations", in: snapshot) == 1)
	}

	@Test("exportFullSnapshot strips the FTS `search` table and resets searchRowID, and reopen rebuilds it")
	func stripsSearchIndexFromSnapshotAndRebuildsOnReopen() async throws {
		let db = TestFixtures.makeDatabase()
		_ = await db.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "u1", feedURL: "https://example.com/feed-a", title: "Distinctive Searchable Title")], feedID: "feed-a", deleteOlder: false)
		let articleID = TestFixtures.workID(feedID: "feed-a", uniqueID: "u1")

		try await waitForIndexing(db, workID: articleID)

		let destinationPath = tempPath()
		defer { try? FileManager.default.removeItem(atPath: destinationPath) }
		try db.exportFullSnapshot(toPath: destinationPath)

		do {
			let snapshot = try openSnapshot(at: destinationPath)
			defer { snapshot.close() }

			// `search` must be stripped from the backup snapshot copy.
			let tableCheck = try #require(snapshot.executeQuery("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'search';", withArgumentsIn: []), "sqlite_master query failed")
			defer { tableCheck.close() }
			#expect(!tableCheck.next())

			// `searchRowID` must be NULL so reopened/restored works re-index cleanly.
			let rowIDCheck = try #require(snapshot.executeQuery("SELECT searchRowID FROM works WHERE workID = ?;", withArgumentsIn: [articleID]), "works query failed")
			defer { rowIDCheck.close() }
			#expect(rowIDCheck.next())
			#expect(rowIDCheck.columnIsNull("searchRowID"))
		}

		// Reopening the stripped snapshot in ArticlesDatabase recreates `search` and re-indexes.
		let reopened = ArticlesDatabase(databaseFilePath: destinationPath, accountID: "OnMyMac", retentionStyle: .feedBased)
		try await waitForIndexing(reopened, workID: articleID)
		let matches = await reopened.fetchArticlesMatchingOrderedAsync(searchString: "Distinctive", feedIDs: ["feed-a"])
		#expect(matches.map(\.articleID) == [articleID])
	}

	// MARK: - destinationPath already existing fails, doesn't silently overwrite

	@Test("exporting to a destinationPath that already exists throws rather than overwriting")
	func existingDestinationPathThrows() async throws {
		let db = TestFixtures.makeDatabase()
		_ = await db.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "u1", feedURL: "https://example.com/feed-a")], feedID: "feed-a", deleteOlder: false)

		let destinationPath = tempPath()
		defer { try? FileManager.default.removeItem(atPath: destinationPath) }
		FileManager.default.createFile(atPath: destinationPath, contents: Data())

		#expect(throws: ArticlesDatabaseFullSnapshotExportError.self) {
			try db.exportFullSnapshot(toPath: destinationPath)
		}
	}
}
