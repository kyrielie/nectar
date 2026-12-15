//
//  OptionalFTSTests.swift
//  ArticlesDatabaseTests
//
//  Coverage for Optional FTS5: disabled schema & CRUD guards, metadata LIKE
//  fallback, partial-index union, disable/vacuum, pausable rebuild, tokenizer
//  diacritic folding, and init reconciliation.
//

import Testing
import Foundation
import os
import RSParser
import Articles
import RSDatabase
import RSDatabaseObjC
@testable import ArticlesDatabase

@Suite("Optional Full-Text Search (FTS5)")
@MainActor
struct OptionalFTSTests {

	private static let feedID = "feed-optional-fts"
	private static let feedURL = "https://archiveofourown.org/tags/optional-fts/works"

	private func makeTemporaryPath() -> String {
		NSTemporaryDirectory() + "optional-fts-test-\(UUID().uuidString).sqlite3"
	}

	private func searchTableAndTriggerExist(in db: ArticlesDatabase) -> (table: Bool, trigger: Bool) {
		nonisolated(unsafe) var hasTable = false
		nonisolated(unsafe) var hasTrigger = false
		db.queue.runInDatabaseSync { database in
			hasTable = ArticlesTable.searchTableExists(in: database)
			if let rs = database.executeQuery(
				"SELECT 1 FROM sqlite_master WHERE type = 'trigger' AND name = 'works_after_delete_trigger_delete_search_text' LIMIT 1;",
				withArgumentsIn: []
			) {
				hasTrigger = rs.next()
				rs.close()
			}
		}
		return (hasTable, hasTrigger)
	}

	@Test("FTS disabled on init omits search table and trigger, and CRUD + clearContentHTML + integrity verifier succeed")
	func ftsDisabledOnInitAndCRUD() async throws {
		let path = makeTemporaryPath()
		defer { try? FileManager.default.removeItem(atPath: path) }

		let db = ArticlesDatabase(databaseFilePath: path, accountID: "test-account", retentionStyle: .feedBased, isFTSEnabled: false)
		let initial = searchTableAndTriggerExist(in: db)
		#expect(!initial.table)
		#expect(!initial.trigger)

		let item = TestFixtures.makeParsedItem(
			uniqueID: "fts-off-1",
			feedURL: Self.feedURL,
			title: "Midnight Compass",
			contentHTML: "<p>Full body text that should not be indexed while FTS is off.</p>",
			summary: "A quiet compass summary"
		)
		_ = await db.updateAsync(parsedItems: [item], feedID: Self.feedID, deleteOlder: false)

		let workID = TestFixtures.workID(feedID: Self.feedID, uniqueID: "fts-off-1")
		await db.clearContentHTMLAsync(articleIDs: [workID])

		// Legacy chain must terminate immediately when FTS is disabled.
		db.articlesTable.indexUnindexedArticles()

		let status = await db.fetchFTSIndexStatusAsync()
		#expect(!status.isTablePresent)
		#expect(status.indexedWorkCount == 0)
		#expect(status.totalWorkCount == 1)
		#expect(status.approximateIndexSizeBytes == 0)

		let report = DatabaseIntegrityVerifier.verify(db)
		#expect(!searchTableAndTriggerExist(in: db).table)
		#expect(report.unindexedWorks == 0)
		#expect(report.danglingSearchRows == 0)
		#expect(!report.hasStructuralViolations)
	}

	@Test("Metadata LIKE fallback works for Timeline Search and text-only Library Search with LIKE wildcards")
	func metadataFallbackForTimelineAndLibrarySearch() async throws {
		let path = makeTemporaryPath()
		defer { try? FileManager.default.removeItem(atPath: path) }

		let db = ArticlesDatabase(databaseFilePath: path, accountID: "test-account", retentionStyle: .feedBased, isFTSEnabled: false)
		let item1 = ParsedItem(
			syncServiceID: "m1",
			uniqueID: "m1",
			feedURL: Self.feedURL,
			url: "https://archiveofourown.org/works/501",
			externalURL: nil,
			title: "100% Pure_Silver \\ Lantern",
			language: "English",
			contentHTML: "<p>BodyOnlyNeedlePhrase that should not match in metadata fallback.</p>",
			contentText: nil,
			markdown: nil,
			summary: "Journey across the harbor",
			imageURL: nil,
			bannerImageURL: nil,
			datePublished: Date(timeIntervalSince1970: 1_700_000_000),
			dateModified: Date(timeIntervalSince1970: 1_700_002_000),
			authors: [ParsedAuthor(name: "Clara Vance", url: nil, avatarURL: nil, emailAddress: nil)],
			tags: nil,
			attachments: nil
		)
		let item2 = ParsedItem(
			syncServiceID: "m2",
			uniqueID: "m2",
			feedURL: Self.feedURL,
			url: "https://archiveofourown.org/works/502",
			externalURL: nil,
			title: "Ordinary Tale",
			language: "English",
			contentHTML: "<p>Nothing special here.</p>",
			contentText: nil,
			markdown: nil,
			summary: "Another story",
			imageURL: nil,
			bannerImageURL: nil,
			datePublished: Date(timeIntervalSince1970: 1_700_000_000),
			dateModified: Date(timeIntervalSince1970: 1_700_001_000),
			authors: [ParsedAuthor(name: "Someone Else", url: nil, avatarURL: nil, emailAddress: nil)],
			tags: nil,
			attachments: nil
		)
		_ = await db.updateAsync(parsedItems: [item1, item2], feedID: Self.feedID, deleteOlder: false)

		// Timeline search: multi-word title + summary + LIKE metacharacters, snippet must be nil.
		let wildcardMatches = await db.fetchArticleSearchMatchesOrderedAsync(searchString: "100% Pure_Silver \\", feedIDs: [Self.feedID])
		#expect(wildcardMatches.map(\.article.uniqueID) == ["m1"])
		#expect(wildcardMatches.first?.snippet == nil)

		// Author match via metadata fallback.
		let authorMatches = await db.fetchArticleSearchMatchesOrderedAsync(searchString: "Clara Vance", feedIDs: [Self.feedID])
		#expect(authorMatches.map(\.article.uniqueID) == ["m1"])

		// Body-only text must not match when FTS is off.
		let bodyOnlyMatches = await db.fetchArticleSearchMatchesOrderedAsync(searchString: "BodyOnlyNeedlePhrase", feedIDs: [Self.feedID])
		#expect(bodyOnlyMatches.isEmpty)

		// Text-only Library Search (no structured filters) must still run with FTS off.
		var libraryState = LibrarySearchState()
		libraryState.query = "harbor"
		let libraryMatches = await db.fetchArticleSearchMatchesAsync(for: libraryState, feedIDs: [Self.feedID])
		#expect(libraryMatches.map(\.article.uniqueID) == ["m1"])
		#expect(libraryMatches.first?.snippet == nil)
	}

	@Test("Partial index union returns unindexed works alongside FTS-indexed works in Timeline and Library Search")
	func partialIndexUnionIncludesUnindexedWorks() async throws {
		let path = makeTemporaryPath()
		defer { try? FileManager.default.removeItem(atPath: path) }

		let db = ArticlesDatabase(databaseFilePath: path, accountID: "test-account", retentionStyle: .feedBased, isFTSEnabled: true)
		let item1 = TestFixtures.makeParsedItem(
			uniqueID: "p1",
			feedURL: Self.feedURL,
			title: "Observatory Indexed",
			contentHTML: "<p>Indexed observatory story.</p>",
			summary: "Indexed observatory summary"
		)
		let item2 = TestFixtures.makeParsedItem(
			uniqueID: "p2",
			feedURL: Self.feedURL,
			title: "Observatory Unindexed",
			contentHTML: "<p>Unindexed observatory story.</p>",
			summary: "Unindexed observatory summary"
		)
		_ = await db.updateAsync(parsedItems: [item1, item2], feedID: Self.feedID, deleteOlder: false)

		// Pause indexing and null out searchRowID for p2 to simulate a partially rebuilt index.
		db.pauseFullTextSearchRebuild()
		let p2WorkID = TestFixtures.workID(feedID: Self.feedID, uniqueID: "p2")
		db.queue.runInTransactionSync { database in
			database.executeUpdate("DELETE FROM search WHERE rowid = (SELECT searchRowID FROM works WHERE workID = ?);", withArgumentsIn: [p2WorkID])
			database.executeUpdate("UPDATE works SET searchRowID = NULL WHERE workID = ?;", withArgumentsIn: [p2WorkID])
		}

		let timelineMatches = await db.fetchArticleSearchMatchesOrderedAsync(searchString: "Observatory", feedIDs: [Self.feedID])
		#expect(Set(timelineMatches.map(\.article.uniqueID)) == ["p1", "p2"])

		var libraryState = LibrarySearchState()
		libraryState.query = "Observatory"
		let libraryMatches = await db.fetchArticleSearchMatchesAsync(for: libraryState, feedIDs: [Self.feedID])
		#expect(Set(libraryMatches.map(\.article.uniqueID)) == ["p1", "p2"])
	}

	@Test("disableFullTextSearchAsync drops FTS, supports vacuum and non-vacuum modes, and rebuilds with remove_diacritics 2")
	func disableVacuumRebuildAndTokenizer() async throws {
		let path = makeTemporaryPath()
		defer { try? FileManager.default.removeItem(atPath: path) }

		let db = ArticlesDatabase(databaseFilePath: path, accountID: "test-account", retentionStyle: .feedBased, isFTSEnabled: true)
		let largeBody = "<p>" + String(repeating: "astronomical lighthouse chronicle observatory ", count: 200) + "</p>"
		var items: [ParsedItem] = []
		for i in 0..<25 {
			items.append(TestFixtures.makeParsedItem(
				uniqueID: "bulk-\(i)",
				feedURL: Self.feedURL,
				title: i == 0 ? "Le Café de Minuit" : "Work \(i)",
				contentHTML: i == 0 ? "<p>A quiet café by the harbor.</p>" : largeBody
			))
		}
		_ = await db.updateAsync(parsedItems: Set(items), feedID: Self.feedID, deleteOlder: false)

		let beforeDisableInfo = await db.fetchFreelistInfoAsync()
		let beforeStatus = await db.fetchFTSIndexStatusAsync()
		#expect(beforeStatus.isTablePresent)
		#expect(beforeStatus.indexedWorkCount == 25)
		#expect(beforeStatus.approximateIndexSizeBytes > 0)

		// Disable WITHOUT vacuum: table dropped, freelistCount > 0.
		try await db.disableFullTextSearchAsync(vacuum: false)
		let afterNoVacuum = searchTableAndTriggerExist(in: db)
		#expect(!afterNoVacuum.table)
		#expect(!afterNoVacuum.trigger)
		let freelistNoVacuum = await db.fetchFreelistInfoAsync()
		#expect(freelistNoVacuum.freelistCount > 0)

		// Re-enable and rebuild, verifying diacritic folding ("cafe" matches "café").
		await db.enableAndRebuildFullTextSearchAsync()
		let rebuiltStatus = await db.fetchFTSIndexStatusAsync()
		#expect(rebuiltStatus.isTablePresent)
		#expect(rebuiltStatus.indexedWorkCount == 25)

		let diacriticMatches = await db.fetchArticleSearchMatchesOrderedAsync(searchString: "cafe", feedIDs: [Self.feedID])
		#expect(diacriticMatches.map(\.article.uniqueID).contains("bulk-0"))

		// Disable WITH vacuum: page_count shrinks compared to beforeDisableInfo.
		let pageCountBeforeVacuumDisable = await db.fetchFreelistInfoAsync().pageCount
		try await db.disableFullTextSearchAsync(vacuum: true)
		let freelistAfterVacuum = await db.fetchFreelistInfoAsync()
		#expect(freelistAfterVacuum.freelistCount == 0)
		#expect(freelistAfterVacuum.pageCount < max(beforeDisableInfo.pageCount, pageCountBeforeVacuumDisable))
	}

	@Test("Pause stays paused even if clearContentHTML dispatches indexUnindexedArticles, and Resume completes cleanly")
	func pauseStaysPausedAcrossDispatchesAndResumesCleanly() async throws {
		let path = makeTemporaryPath()
		defer { try? FileManager.default.removeItem(atPath: path) }

		let db = ArticlesDatabase(databaseFilePath: path, accountID: "test-account", retentionStyle: .feedBased, isFTSEnabled: false)
		var items: [ParsedItem] = []
		for i in 0..<50 {
			items.append(TestFixtures.makeParsedItem(
				uniqueID: "pause-\(i)",
				feedURL: Self.feedURL,
				title: "Pause Work \(i)",
				contentHTML: "<p>Content \(i)</p>"
			))
		}
		_ = await db.updateAsync(parsedItems: Set(items), feedID: Self.feedID, deleteOlder: false)

		// Pause right after the first progress callback (after first batch).
		let didPause = OSAllocatedUnfairLock(initialState: false)
		await db.enableAndRebuildFullTextSearchAsync { indexed, total in
			if indexed > 0 && indexed < total {
				let shouldPause = didPause.withLock { flag -> Bool in
					if !flag { flag = true; return true }
					return false
				}
				if shouldPause {
					db.pauseFullTextSearchRebuild()
				}
			}
		}

		#expect(db.isFTSEnabled)
		#expect(db.isFTSIndexingPaused)
		let pausedStatus = await db.fetchFTSIndexStatusAsync()
		#expect(pausedStatus.isTablePresent)
		#expect(pausedStatus.indexedWorkCount < pausedStatus.totalWorkCount)

		// Trigger a legacy dispatch while paused; it must NOT resume indexing.
		let sampleWorkID = TestFixtures.workID(feedID: Self.feedID, uniqueID: "pause-0")
		await db.clearContentHTMLAsync(articleIDs: [sampleWorkID])
		db.articlesTable.indexUnindexedArticles()
		try await Task.sleep(nanoseconds: 50_000_000)

		let stillPausedStatus = await db.fetchFTSIndexStatusAsync()
		#expect(stillPausedStatus.indexedWorkCount < stillPausedStatus.totalWorkCount)

		// Resume completes all 50 works.
		await db.enableAndRebuildFullTextSearchAsync()
		let finalStatus = await db.fetchFTSIndexStatusAsync()
		#expect(finalStatus.indexedWorkCount == 50)
		#expect(!db.isFTSIndexingPaused)
	}

	@Test("init reconciles preference mismatch in both directions")
	func initReconcilesMismatchInBothDirections() async throws {
		let path = makeTemporaryPath()
		defer { try? FileManager.default.removeItem(atPath: path) }

		// Start with FTS ON.
		do {
			let dbOn = ArticlesDatabase(databaseFilePath: path, accountID: "test-account", retentionStyle: .feedBased, isFTSEnabled: true)
			let item = TestFixtures.makeParsedItem(uniqueID: "rec-1", feedURL: Self.feedURL, title: "Reconcile Work")
			_ = await dbOn.updateAsync(parsedItems: [item], feedID: Self.feedID, deleteOlder: false)
			#expect(searchTableAndTriggerExist(in: dbOn).table)
		}

		// Reopen with FTS OFF -> async drop removes search table.
		do {
			let dbOff = ArticlesDatabase(databaseFilePath: path, accountID: "test-account", retentionStyle: .feedBased, isFTSEnabled: false)
			let status = await dbOff.fetchFTSIndexStatusAsync()
			#expect(!status.isTablePresent)
			#expect(!searchTableAndTriggerExist(in: dbOff).trigger)
		}

		// Reopen with FTS ON -> recreates search table and indexes the work.
		do {
			let dbReOn = ArticlesDatabase(databaseFilePath: path, accountID: "test-account", retentionStyle: .feedBased, isFTSEnabled: true)
			#expect(searchTableAndTriggerExist(in: dbReOn).table)
			let workID = TestFixtures.workID(feedID: Self.feedID, uniqueID: "rec-1")
			try await TestFixtures.waitForIndexing(dbReOn, workID: workID)
			let status = await dbReOn.fetchFTSIndexStatusAsync()
			#expect(status.indexedWorkCount == 1)
		}
	}
}
