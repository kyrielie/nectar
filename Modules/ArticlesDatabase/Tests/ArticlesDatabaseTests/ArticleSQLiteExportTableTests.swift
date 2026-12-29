//
//  ArticleSQLiteExportTableTests.swift
//  ArticlesDatabaseTests
//
//  Phase 3c: direct coverage of
//  ArticlesDatabase.exportArticlesSQLite / ArticleSQLiteExportTable, which
//  had zero coverage before this. Three cases: (1) feedIDs: nil exports everything, a non-empty set scopes
//  correctly, (2) the statuses export is scoped by the articles join, not
//  re-filtered by feedID -- an orphaned status (no matching articles row)
//  is excluded regardless of feedID scoping, (3) an already-existing
//  destinationPath fails rather than silently overwriting.
//

import Testing
import Foundation
import RSParser
import RSDatabaseObjC
import Articles
@testable import ArticlesDatabase

@Suite("ArticleSQLiteExportTable feedID scoping / statuses join / destination-exists")
@MainActor
struct ArticleSQLiteExportTableTests {

	private func tempPath() -> String {
		FileManager.default.temporaryDirectory
			.appendingPathComponent("article-export-\(UUID().uuidString).sqlite")
			.path
	}

	private func rowCount(atPath path: String, table: String) -> Int {
		guard let database = FMDatabase(path: path), database.open() else {
			return -1
		}
		defer { database.close() }
		guard let resultSet = database.executeQuery("SELECT COUNT(*) FROM \(table);", withArgumentsIn: []) else {
			return -1
		}
		defer { resultSet.close() }
		guard resultSet.next() else {
			return -1
		}
		return Int(resultSet.int(forColumnIndex: 0))
	}

	// MARK: - 1. feedIDs scoping

	@Test("feedIDs: nil exports every article across every feed")
	func nilFeedIDsExportsEverything() async throws {
		let db = TestFixtures.makeDatabase()
		_ = await db.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "u1", feedURL: "https://example.com/feed-a")], feedID: "feed-a", deleteOlder: false)
		_ = await db.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "u2", feedURL: "https://example.com/feed-b")], feedID: "feed-b", deleteOlder: false)

		let destinationPath = tempPath()
		defer { try? FileManager.default.removeItem(atPath: destinationPath) }
		try db.exportArticlesSQLite(feedIDs: nil, toPath: destinationPath)

		#expect(rowCount(atPath: destinationPath, table: "works") == 2)
		#expect(rowCount(atPath: destinationPath, table: "workState") == 2)
		#expect(rowCount(atPath: destinationPath, table: "shelfMemberships") == 2)
	}

	@Test("a non-empty feedIDs set scopes the export to only that feed's articles")
	func nonEmptyFeedIDsScopesExport() async throws {
		let db = TestFixtures.makeDatabase()
		_ = await db.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "u1", feedURL: "https://example.com/feed-a")], feedID: "feed-a", deleteOlder: false)
		_ = await db.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "u2", feedURL: "https://example.com/feed-b")], feedID: "feed-b", deleteOlder: false)

		let destinationPath = tempPath()
		defer { try? FileManager.default.removeItem(atPath: destinationPath) }
		try db.exportArticlesSQLite(feedIDs: ["feed-a"], toPath: destinationPath)

		#expect(rowCount(atPath: destinationPath, table: "works") == 1)
		#expect(rowCount(atPath: destinationPath, table: "workState") == 1)
		#expect(rowCount(atPath: destinationPath, table: "shelfMemberships") == 1)
	}

	// MARK: - 2. statuses scoped by the articles join, not re-filtered by feedID

	@Test("an orphaned statuses row (no matching articles row) is excluded from the export regardless of feedID scoping")
	func orphanedStatusExcludedFromExport() async throws {
		let db = TestFixtures.makeDatabase()
		_ = await db.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "u1", feedURL: "https://example.com/feed-a")], feedID: "feed-a", deleteOlder: false)

		// Seed an orphaned workState row directly: a status for a workID
		// with no corresponding works row.
		db.queue.runInDatabaseSync { database in
			_ = database.executeUpdate(
				"INSERT INTO workState (workID, read, starred, loved, updatedAt) VALUES (?, ?, ?, ?, ?);",
				withArgumentsIn: ["orphaned-article-id", false, false, false, Date()]
			)
		}

		let destinationPath = tempPath()
		defer { try? FileManager.default.removeItem(atPath: destinationPath) }
		try db.exportArticlesSQLite(feedIDs: nil, toPath: destinationPath)

		// One real work's state should be present; the orphan should not.
		guard let database = FMDatabase(path: destinationPath), database.open() else {
			Issue.record("could not open exported file")
			return
		}
		defer { database.close() }
		guard let resultSet = database.executeQuery("SELECT workID FROM workState;", withArgumentsIn: []) else {
			Issue.record("could not query exported workState")
			return
		}
		defer { resultSet.close() }
		var exportedArticleIDs = Set<String>()
		while resultSet.next() {
			if let articleID = resultSet.swiftString(forColumn: "workID") {
				exportedArticleIDs.insert(articleID)
			}
		}
		#expect(!exportedArticleIDs.contains("orphaned-article-id"))
		#expect(exportedArticleIDs.count == 1)
	}

	// MARK: - 2b. annotations scoped by the articles join, same shape as statuses

	@Test("annotations export is scoped by the articles join: an annotation on an excluded article is not exported")
	func annotationsScopedByArticlesJoin() async throws {
		let db = TestFixtures.makeDatabase()
		_ = await db.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "u1", feedURL: "https://example.com/feed-a")], feedID: "feed-a", deleteOlder: false)
		_ = await db.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "u2", feedURL: "https://example.com/feed-b")], feedID: "feed-b", deleteOlder: false)

		// articleID is never the raw uniqueID -- it's calculated from
		// feedID+uniqueID (see Article.calculatedArticleID) -- so
		// saveAnnotation has to be given the same value the articles table
		// actually stores, or the export's INNER JOIN against articles
		// matches nothing.
		let articleIDInScope = TestFixtures.workID(feedID: "feed-a", uniqueID: "u1")
		let articleIDOutOfScope = TestFixtures.workID(feedID: "feed-b", uniqueID: "u2")

		let now = Date(timeIntervalSince1970: 1_700_000_000)
		await db.saveAnnotation(Annotation(
			annotationID: "annotation-a",
			articleID: articleIDInScope,
			bookKey: nil,
			quoteExact: "in scope",
			quotePrefix: "",
			quoteSuffix: "",
			startOffset: 0,
			endOffset: 8,
			color: .yellow,
			note: nil,
			createdAt: now,
			updatedAt: now
		))
		await db.saveAnnotation(Annotation(
			annotationID: "annotation-b",
			articleID: articleIDOutOfScope,
			bookKey: nil,
			quoteExact: "out of scope",
			quotePrefix: "",
			quoteSuffix: "",
			startOffset: 0,
			endOffset: 12,
			color: .yellow,
			note: nil,
			createdAt: now,
			updatedAt: now
		))

		let destinationPath = tempPath()
		defer { try? FileManager.default.removeItem(atPath: destinationPath) }
		try db.exportArticlesSQLite(feedIDs: ["feed-a"], toPath: destinationPath)

		guard let database = FMDatabase(path: destinationPath), database.open() else {
			Issue.record("could not open exported file")
			return
		}
		defer { database.close() }
		guard let resultSet = database.executeQuery("SELECT annotationID FROM annotations;", withArgumentsIn: []) else {
			Issue.record("could not query exported annotations")
			return
		}
		defer { resultSet.close() }
		var exportedAnnotationIDs = Set<String>()
		while resultSet.next() {
			if let annotationID = resultSet.swiftString(forColumn: "annotationID") {
				exportedAnnotationIDs.insert(annotationID)
			}
		}
		#expect(exportedAnnotationIDs == ["annotation-a"])
	}

	// MARK: - 3. destinationPath already existing fails, doesn't silently overwrite

	@Test("exporting to a destinationPath that already contains an articles table throws rather than overwriting")
	func existingDestinationPathThrows() async throws {
		let db = TestFixtures.makeDatabase()
		_ = await db.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "u1", feedURL: "https://example.com/feed-a")], feedID: "feed-a", deleteOlder: false)

		// Pre-create the destination as a real ArticlesDatabase (on disk),
		// so it already has an `articles` table -- exercising the same
		// "CREATE TABLE against an existing table fails" path the export's
		// own doc comment describes, rather than an arbitrary non-sqlite file.
		let destinationPath = tempPath()
		defer { try? FileManager.default.removeItem(atPath: destinationPath) }
		let preExisting = ArticlesDatabase(databaseFilePath: destinationPath, accountID: "pre-existing")
		_ = await preExisting.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "existing", feedURL: "https://example.com/existing-feed")], feedID: "existing-feed", deleteOlder: false)

		#expect(throws: ArticleSQLiteExportError.self) {
			try db.exportArticlesSQLite(feedIDs: nil, toPath: destinationPath)
		}
	}

	@Test("work on two shelves exports once, with both memberships when unscoped and one when scoped")
	func sharedWorkExportAndMembershipScoping() async throws {
		let db = TestFixtures.makeDatabase()
		let itemA = TestFixtures.makeParsedItem(uniqueID: "shared-a", feedURL: "https://example.com/a", ao3WorkID: "12345")
		let itemB = TestFixtures.makeParsedItem(uniqueID: "shared-b", feedURL: "https://example.com/b", ao3WorkID: "12345")
		_ = await db.updateAsync(parsedItems: [itemA], feedID: "feed-a", deleteOlder: false)
		_ = await db.updateAsync(parsedItems: [itemB], feedID: "feed-b", deleteOlder: false)

		let unscopedPath = tempPath()
		defer { try? FileManager.default.removeItem(atPath: unscopedPath) }
		try db.exportArticlesSQLite(feedIDs: nil, toPath: unscopedPath)

		#expect(rowCount(atPath: unscopedPath, table: "works") == 1)
		#expect(rowCount(atPath: unscopedPath, table: "shelfMemberships") == 2)

		let scopedPath = tempPath()
		defer { try? FileManager.default.removeItem(atPath: scopedPath) }
		try db.exportArticlesSQLite(feedIDs: ["feed-a"], toPath: scopedPath)

		#expect(rowCount(atPath: scopedPath, table: "works") == 1)
		#expect(rowCount(atPath: scopedPath, table: "shelfMemberships") == 1)

		let database = try #require(FMDatabase(path: scopedPath))
		try #require(database.open())
		defer { database.close() }
		let rs = try #require(database.executeQuery("SELECT searchRowID FROM works;", withArgumentsIn: []))
		defer { rs.close() }
		try #require(rs.next())
		#expect(rs.columnIsNull("searchRowID"))
	}

	@Test func exportPreservesChapterHashesJSONColumnInWorkContent() async throws {
		let db = TestFixtures.makeDatabase()
		let item = TestFixtures.makeParsedItem(
			uniqueID: "work-hashes",
			feedURL: "https://example.com/a",
			title: "Hashed Work",
			contentHTML: "<p>Chapter 1</p>"
		)
		_ = await db.updateAsync(parsedItems: [item], feedID: "feed-a", deleteOlder: false)

		let exportPath = tempPath()
		defer { try? FileManager.default.removeItem(atPath: exportPath) }
		try db.exportArticlesSQLite(feedIDs: nil, toPath: exportPath)

		let database = try #require(FMDatabase(path: exportPath))
		try #require(database.open())
		defer { database.close() }
		let rs = try #require(database.executeQuery("PRAGMA table_info(workContent);", withArgumentsIn: []))
		defer { rs.close() }
		var columns = Set<String>()
		while rs.next() {
			if let name = rs.string(forColumn: "name") {
				columns.insert(name)
			}
		}
		#expect(columns.contains("chapterHashesJSON"))
	}
}
