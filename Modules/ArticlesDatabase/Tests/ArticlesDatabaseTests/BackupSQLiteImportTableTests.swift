//
//  BackupSQLiteImportTableTests.swift
//  ArticlesDatabaseTests
//
//  Backup/restore plan, "Suggested build order" step 4: direct coverage of
//  BackupSQLiteImportTable's per-table merge rules, mirroring
//  AmbrosiaSQLiteImportTableTests's shape (real ArticlesDatabase instances,
//  ATTACH-based bulk merge, asserted via the public fetch API plus a few
//  direct queue reads for columns with no public getter).
//
//  Two real ArticlesDatabase instances are used per test: `localDB` (the
//  live database being restored into) and `backupDB` (stands in for a
//  backup's DB.sqlite3 -- exportFullSnapshot(toPath:) is used to produce a
//  real, schema-correct snapshot file from it, so these tests exercise the
//  actual VACUUM INTO -> ATTACH -> merge path end to end rather than a
//  hand-rolled fixture file that could silently drift from the real schema).
//

import Testing
import Foundation
import RSParser
import Articles
import RSDatabaseObjC
@testable import ArticlesDatabase

@Suite("BackupSQLiteImportTable merge rules")
@MainActor
struct BackupSQLiteImportTableTests {

	private func tempPath() -> String {
		FileManager.default.temporaryDirectory
			.appendingPathComponent("backup-import-\(UUID().uuidString).sqlite")
			.path
	}

	/// Exports `backupDB` to a temp file and imports it into `localDB`,
	/// returning the temp file's path so callers needing to assert against
	/// the raw backup file too still can. Cleans up the temp file itself;
	/// callers manage nothing.
	private func mergeBackup(of backupDB: ArticlesDatabase, into localDB: ArticlesDatabase) throws {
		let backupPath = tempPath()
		defer { try? FileManager.default.removeItem(atPath: backupPath) }
		try backupDB.exportFullSnapshot(toPath: backupPath)
		try localDB.importBackupSnapshot(backupDatabasePath: backupPath)
	}

	// MARK: - articles

	@Test("an article present only in the backup is added locally; an article present only locally is untouched")
	func articlesAddOnlyMissingRows() async throws {
		let localDB = TestFixtures.makeDatabase()
		let backupDB = TestFixtures.makeDatabase()

		_ = await localDB.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "local-only", feedURL: "https://example.com/feed-a")], feedID: "feed-a", deleteOlder: false)
		_ = await backupDB.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "backup-only", feedURL: "https://example.com/feed-a")], feedID: "feed-a", deleteOlder: false)

		try mergeBackup(of: backupDB, into: localDB)

		let localOnlyID = TestFixtures.workID(feedID: "feed-a", uniqueID: "local-only")
		let backupOnlyID = TestFixtures.workID(feedID: "feed-a", uniqueID: "backup-only")
		let fetched = localDB.fetchArticles(articleIDs: [localOnlyID, backupOnlyID])

		#expect(fetched.count == 2)
		#expect(fetched.contains { $0.articleID == localOnlyID })
		#expect(fetched.contains { $0.articleID == backupOnlyID })
	}

	@Test("an article present in both, with a changed title in the backup, is NOT overwritten locally")
	func articlesConflictKeepsLocal() async throws {
		let localDB = TestFixtures.makeDatabase()
		let backupDB = TestFixtures.makeDatabase()

		_ = await localDB.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "shared", feedURL: "https://example.com/feed-a", title: "Local Title")], feedID: "feed-a", deleteOlder: false)
		_ = await backupDB.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "shared", feedURL: "https://example.com/feed-a", title: "Backup Title")], feedID: "feed-a", deleteOlder: false)

		try mergeBackup(of: backupDB, into: localDB)

		let articleID = TestFixtures.workID(feedID: "feed-a", uniqueID: "shared")
		let fetched = localDB.fetchArticles(articleIDs: [articleID])
		#expect(fetched.count == 1)
		#expect(fetched.first?.title == "Local Title")
	}

	// MARK: - statuses

	@Test("statuses: read/starred/loved are OR'd -- a true on either side stays true after merge")
	func statusesOrOfBooleans() async throws {
		let localDB = TestFixtures.makeDatabase()
		let backupDB = TestFixtures.makeDatabase()

		_ = await localDB.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "shared", feedURL: "https://example.com/feed-a")], feedID: "feed-a", deleteOlder: false)
		_ = await backupDB.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "shared", feedURL: "https://example.com/feed-a")], feedID: "feed-a", deleteOlder: false)

		let articleID = TestFixtures.workID(feedID: "feed-a", uniqueID: "shared")

		// Local: starred only. Backup: read + loved only. Neither side has
		// all three -- the merge should end up with all three true, which
		// is only possible if the merge is a real OR and not "last write
		// wins" in either direction.
		_ = await localDB.markAsync(articleIDs: [articleID], statusKey: .starred, flag: true)
		_ = await backupDB.markAsync(articleIDs: [articleID], statusKey: .read, flag: true)
		_ = await backupDB.markAsync(articleIDs: [articleID], statusKey: .loved, flag: true)

		try mergeBackup(of: backupDB, into: localDB)

		let fetched = localDB.fetchArticles(articleIDs: [articleID])
		let status = try #require(fetched.first?.status)
		#expect(status.boolStatus(forKey: .read) == true)
		#expect(status.boolStatus(forKey: .starred) == true)
		#expect(status.boolStatus(forKey: .loved) == true)
	}

	@Test("statuses: scrollPosition/readingProgress are taken from whichever side has the later lastOpenedAt")
	func statusesLaterLastOpenedAtWins() async throws {
		let localDB = TestFixtures.makeDatabase()
		let backupDB = TestFixtures.makeDatabase()

		_ = await localDB.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "shared", feedURL: "https://example.com/feed-a")], feedID: "feed-a", deleteOlder: false)
		_ = await backupDB.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "shared", feedURL: "https://example.com/feed-a")], feedID: "feed-a", deleteOlder: false)

		let articleID = TestFixtures.workID(feedID: "feed-a", uniqueID: "shared")

		// No public setter for lastOpenedAt -- set scrollPosition/
		// readingProgress via the public API (which also has no lastOpenedAt
		// side effect), then stamp lastOpenedAt directly via the queue,
		// same "@testable direct queue access" idiom
		// ArticlesDatabaseFullSnapshotExportTests already uses.
		await localDB.saveScrollPositionAsync(0.25, articleID: articleID)
		_ = await localDB.saveReadingProgressAsync(0.25, articleID: articleID)
		await backupDB.saveScrollPositionAsync(0.90, articleID: articleID)
		_ = await backupDB.saveReadingProgressAsync(0.90, articleID: articleID)

		let earlier = Date(timeIntervalSince1970: 1_700_000_000)
		let later = Date(timeIntervalSince1970: 1_700_100_000)
		localDB.queue.runInDatabaseSync { database in
			_ = database.executeUpdate("UPDATE workState SET updatedAt = ? WHERE workID = ?;", withArgumentsIn: [earlier, articleID])
		}
		backupDB.queue.runInDatabaseSync { database in
			_ = database.executeUpdate("UPDATE workState SET updatedAt = ? WHERE workID = ?;", withArgumentsIn: [later, articleID])
		}

		try mergeBackup(of: backupDB, into: localDB)

		nonisolated(unsafe) var mergedScrollPosition: Double?
		localDB.queue.runInDatabaseSync { database in
			guard let resultSet = database.executeQuery("SELECT scrollPosition, readingProgress FROM workState WHERE workID = ?;", withArgumentsIn: [articleID]) else { return }
			defer { resultSet.close() }
			if resultSet.next() {
				mergedScrollPosition = resultSet.double(forColumn: "scrollPosition")
			}
		}
		#expect(mergedScrollPosition == 0.90)
	}

	// MARK: - annotations

	@Test("a new-only annotation from the backup is inserted locally")
	func annotationsNewOnlyInserted() async throws {
		let localDB = TestFixtures.makeDatabase()
		let backupDB = TestFixtures.makeDatabase()

		_ = await backupDB.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "u1", feedURL: "https://example.com/feed-a")], feedID: "feed-a", deleteOlder: false)
		let articleID = TestFixtures.workID(feedID: "feed-a", uniqueID: "u1")

		let now = Date(timeIntervalSince1970: 1_700_000_000)
		await backupDB.saveAnnotation(Annotation(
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

		try mergeBackup(of: backupDB, into: localDB)

		let fetched = await localDB.fetchAnnotations(articleID: articleID)
		#expect(fetched.count == 1)
		#expect(fetched.first?.annotationID == "annotation-a")
	}

	@Test("a conflicting annotationID keeps whichever side has the later updatedAt, in full, not a partial merge")
	func annotationsLaterUpdatedAtWinsInFull() async throws {
		let localDB = TestFixtures.makeDatabase()
		let backupDB = TestFixtures.makeDatabase()

		_ = await localDB.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "u1", feedURL: "https://example.com/feed-a")], feedID: "feed-a", deleteOlder: false)
		_ = await backupDB.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "u1", feedURL: "https://example.com/feed-a")], feedID: "feed-a", deleteOlder: false)
		let articleID = TestFixtures.workID(feedID: "feed-a", uniqueID: "u1")

		let earlier = Date(timeIntervalSince1970: 1_700_000_000)
		let later = Date(timeIntervalSince1970: 1_700_100_000)

		// Same annotationID on both sides, diverged: local has an older
		// edit (created and never touched again); backup has a later
		// edit (e.g. a note added on the other device after the anchor
		// was created). The later updatedAt should win, and win in full --
		// the merged row's note should be the backup's, not a column-by-
		// column splice.
		await localDB.saveAnnotation(Annotation(
			annotationID: "shared-annotation", articleID: articleID, bookKey: nil,
			quoteExact: "original quote", quotePrefix: "", quoteSuffix: "",
			startOffset: 0, endOffset: 8, color: .yellow, note: nil,
			createdAt: earlier, updatedAt: earlier
		))
		await backupDB.saveAnnotation(Annotation(
			annotationID: "shared-annotation", articleID: articleID, bookKey: nil,
			quoteExact: "original quote", quotePrefix: "", quoteSuffix: "",
			startOffset: 0, endOffset: 8, color: .blue, note: "added on the other device",
			createdAt: earlier, updatedAt: later
		))

		try mergeBackup(of: backupDB, into: localDB)

		let fetched = await localDB.fetchAnnotations(articleID: articleID)
		#expect(fetched.count == 1)
		#expect(fetched.first?.note == "added on the other device")
		#expect(fetched.first?.color == .blue)
	}

	@Test("a conflicting annotationID where the LOCAL side is later is left untouched by the merge")
	func annotationsLaterLocalIsKept() async throws {
		let localDB = TestFixtures.makeDatabase()
		let backupDB = TestFixtures.makeDatabase()

		_ = await localDB.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "u1", feedURL: "https://example.com/feed-a")], feedID: "feed-a", deleteOlder: false)
		_ = await backupDB.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "u1", feedURL: "https://example.com/feed-a")], feedID: "feed-a", deleteOlder: false)
		let articleID = TestFixtures.workID(feedID: "feed-a", uniqueID: "u1")

		let earlier = Date(timeIntervalSince1970: 1_700_000_000)
		let later = Date(timeIntervalSince1970: 1_700_100_000)

		await localDB.saveAnnotation(Annotation(
			annotationID: "shared-annotation", articleID: articleID, bookKey: nil,
			quoteExact: "original quote", quotePrefix: "", quoteSuffix: "",
			startOffset: 0, endOffset: 8, color: .green, note: "edited locally, more recently",
			createdAt: earlier, updatedAt: later
		))
		await backupDB.saveAnnotation(Annotation(
			annotationID: "shared-annotation", articleID: articleID, bookKey: nil,
			quoteExact: "original quote", quotePrefix: "", quoteSuffix: "",
			startOffset: 0, endOffset: 8, color: .yellow, note: nil,
			createdAt: earlier, updatedAt: earlier
		))

		try mergeBackup(of: backupDB, into: localDB)

		let fetched = await localDB.fetchAnnotations(articleID: articleID)
		#expect(fetched.count == 1)
		#expect(fetched.first?.note == "edited locally, more recently")
		#expect(fetched.first?.color == .green)
	}

	// The three columns added for text replacement (hasHighlight/
	// originalText/replacementText) are exactly the "narrow, easy-to-miss
	// omission" the plan's "Backup/export" section calls out: mergeAnnotations
	// is not a plain column-agnostic union, so a new column has to be added
	// explicitly in three places (INSERT OR IGNORE's column list, its SELECT,
	// and the UPDATE...SET block) or a merge-imported edit row silently loses
	// those values while the row itself still merges "successfully." These
	// two tests catch a regression in either the new-row or conflicting-row
	// path.

	@Test("a new-only edit row's hasHighlight/originalText/replacementText survive the merge")
	func annotationsNewOnlyEditRowRetainsTextReplacementColumns() async throws {
		let localDB = TestFixtures.makeDatabase()
		let backupDB = TestFixtures.makeDatabase()

		_ = await backupDB.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "u1", feedURL: "https://example.com/feed-a")], feedID: "feed-a", deleteOlder: false)
		let articleID = TestFixtures.workID(feedID: "feed-a", uniqueID: "u1")

		let now = Date(timeIntervalSince1970: 1_700_000_000)
		await backupDB.saveAnnotation(Annotation(
			annotationID: "edit-only-annotation",
			articleID: articleID,
			bookKey: nil,
			quoteExact: "teh",
			quotePrefix: "",
			quoteSuffix: "",
			startOffset: 0,
			endOffset: 3,
			color: .yellow,
			note: nil,
			hasHighlight: false,
			originalText: "teh",
			replacementText: "the",
			createdAt: now,
			updatedAt: now
		))

		try mergeBackup(of: backupDB, into: localDB)

		let fetched = await localDB.fetchAnnotations(articleID: articleID)
		#expect(fetched.count == 1)
		#expect(fetched.first?.hasHighlight == false)
		#expect(fetched.first?.originalText == "teh")
		#expect(fetched.first?.replacementText == "the")
	}

	@Test("a conflicting annotationID's winning side keeps its hasHighlight/originalText/replacementText, not the loser's")
	func annotationsConflictWinnerRetainsTextReplacementColumns() async throws {
		let localDB = TestFixtures.makeDatabase()
		let backupDB = TestFixtures.makeDatabase()

		_ = await localDB.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "u1", feedURL: "https://example.com/feed-a")], feedID: "feed-a", deleteOlder: false)
		_ = await backupDB.updateAsync(parsedItems: [TestFixtures.makeParsedItem(uniqueID: "u1", feedURL: "https://example.com/feed-a")], feedID: "feed-a", deleteOlder: false)
		let articleID = TestFixtures.workID(feedID: "feed-a", uniqueID: "u1")

		let earlier = Date(timeIntervalSince1970: 1_700_000_000)
		let later = Date(timeIntervalSince1970: 1_700_100_000)

		// Local: a plain highlight, no edit -- older.
		await localDB.saveAnnotation(Annotation(
			annotationID: "shared-annotation", articleID: articleID, bookKey: nil,
			quoteExact: "urself", quotePrefix: "", quoteSuffix: "",
			startOffset: 0, endOffset: 6, color: .yellow, note: nil,
			hasHighlight: true, originalText: nil, replacementText: nil,
			createdAt: earlier, updatedAt: earlier
		))
		// Backup: the same row later became a rule-driven edit (hasHighlight
		// false, originalText/replacementText set) -- newer.
		await backupDB.saveAnnotation(Annotation(
			annotationID: "shared-annotation", articleID: articleID, bookKey: nil,
			quoteExact: "urself", quotePrefix: "", quoteSuffix: "",
			startOffset: 0, endOffset: 6, color: .yellow, note: nil,
			hasHighlight: false, originalText: "urself", replacementText: "yourself",
			createdAt: earlier, updatedAt: later
		))

		try mergeBackup(of: backupDB, into: localDB)

		let fetched = await localDB.fetchAnnotations(articleID: articleID)
		#expect(fetched.count == 1)
		#expect(fetched.first?.hasHighlight == false)
		#expect(fetched.first?.originalText == "urself")
		#expect(fetched.first?.replacementText == "yourself")
	}

	// MARK: - articles: isRestricted, language, collections

	@Test("isRestricted true and false in the backup are restored on rows added by the merge")
	func restoresIsRestrictedFromBackup() async throws {
		let localDB = TestFixtures.makeDatabase()
		let backupDB = TestFixtures.makeDatabase()
		let items: Set<ParsedItem> = [
			TestFixtures.makeParsedItem(uniqueID: "locked", feedURL: "https://example.com/feed-a", isRestricted: true),
			TestFixtures.makeParsedItem(uniqueID: "open", feedURL: "https://example.com/feed-a", isRestricted: false),
			TestFixtures.makeParsedItem(uniqueID: "unknown", feedURL: "https://example.com/feed-a", isRestricted: nil)
		]
		_ = await backupDB.updateAsync(parsedItems: items, feedID: "feed-a", deleteOlder: false)

		try mergeBackup(of: backupDB, into: localDB)

		func restored(_ uniqueID: String) -> Bool?? {
			localDB.fetchArticles(articleIDs: [TestFixtures.workID(feedID: "feed-a", uniqueID: uniqueID)]).first.map(\.isRestricted)
		}
		#expect(restored("locked") == .some(true))
		#expect(restored("open") == .some(false))
		#expect(restored("unknown") == .some(nil))
	}

	@Test("a legacy v5 or incomplete snapshot missing v6 tables throws unsupportedSnapshot")
	func unsupportedSnapshotThrows() async throws {
		let localDB = TestFixtures.makeDatabase()
		let legacyPath = tempPath()
		defer { try? FileManager.default.removeItem(atPath: legacyPath) }

		let raw = try #require(FMDatabase(path: legacyPath))
		try #require(raw.open())
		try #require(raw.executeStatements("CREATE TABLE articles (articleID TEXT PRIMARY KEY, feedID TEXT, uniqueID TEXT);"))
		raw.close()

		#expect(throws: BackupSQLiteImportError.self) {
			try localDB.importBackupSnapshot(backupDatabasePath: legacyPath)
		}
	}

	@Test("language and collections in the backup, including an empty collections list, are restored")
	func restoresLanguageAndCollectionsFromBackup() async throws {
		let localDB = TestFixtures.makeDatabase()
		let backupDB = TestFixtures.makeDatabase()
		let items: Set<ParsedItem> = [
			TestFixtures.makeParsedItem(uniqueID: "full", feedURL: "https://example.com/feed-a", ao3Language: "English", collections: [ParsedCollectionEntry(name: "Voiceteam 2025", slug: "Voiceteam2025")]),
			TestFixtures.makeParsedItem(uniqueID: "none", feedURL: "https://example.com/feed-a", ao3Language: "English", collections: []),
			TestFixtures.makeParsedItem(uniqueID: "unknown", feedURL: "https://example.com/feed-a")
		]
		_ = await backupDB.updateAsync(parsedItems: items, feedID: "feed-a", deleteOlder: false)

		try mergeBackup(of: backupDB, into: localDB)

		func restored(_ uniqueID: String) -> Article? {
			localDB.fetchArticles(articleIDs: [TestFixtures.workID(feedID: "feed-a", uniqueID: uniqueID)]).first
		}
		#expect(restored("full")?.language == "English")
		#expect(restored("full")?.collections == [ArticleCollectionEntry(name: "Voiceteam 2025", slug: "Voiceteam2025")])
		#expect(restored("none")?.collections == [])
		#expect(restored("unknown")?.language == nil)
		#expect(restored("unknown")?.collections == nil)
	}

	@Test("newer backup updatedAt with NULL readingProgress or 0 scrollPosition preserves local reading position and authenticated kudos")
	func backupDoesNotClobberReadingPositionOrAuthenticatedKudos() async throws {
		let localDB = TestFixtures.makeDatabase()
		let backupDB = TestFixtures.makeDatabase()

		let item = TestFixtures.makeParsedItem(uniqueID: "shared-pos", feedURL: "https://example.com/feed-a")
		_ = await localDB.updateAsync(parsedItems: [item], feedID: "feed-a", deleteOlder: false)
		_ = await backupDB.updateAsync(parsedItems: [item], feedID: "feed-a", deleteOlder: false)

		let workID = TestFixtures.workID(feedID: "feed-a", uniqueID: "shared-pos")
		let earlier = Date(timeIntervalSince1970: 1000)
		let later = Date(timeIntervalSince1970: 5000)

		localDB.queue.runInDatabaseSync { db in
			db.executeUpdate(
				"UPDATE workState SET scrollPosition = 0.55, readingProgress = 0.72, lastOpenedAt = ?, updatedAt = ?, kudosAttemptedAt = ?, kudosAttemptedAuthenticated = 0 WHERE workID = ?;",
				withArgumentsIn: [earlier, earlier, earlier, workID]
			)
		}
		backupDB.queue.runInDatabaseSync { db in
			db.executeUpdate(
				"UPDATE workState SET starred = 1, scrollPosition = 0, readingProgress = NULL, lastOpenedAt = NULL, updatedAt = ?, kudosAttemptedAt = ?, kudosAttemptedAuthenticated = 1 WHERE workID = ?;",
				withArgumentsIn: [later, later, workID]
			)
		}

		try mergeBackup(of: backupDB, into: localDB)

		localDB.queue.runInDatabaseSync { db in
			if let rs = db.executeQuery("SELECT scrollPosition, readingProgress, starred, kudosAttemptedAuthenticated FROM workState WHERE workID = ?;", withArgumentsIn: [workID]) {
				#expect(rs.next())
				#expect(abs(rs.double(forColumnIndex: 0) - 0.55) < 0.001)
				#expect(abs(rs.double(forColumnIndex: 1) - 0.72) < 0.001)
				#expect(rs.bool(forColumnIndex: 2) == true)
				#expect(rs.bool(forColumnIndex: 3) == true)
				rs.close()
			}
		}
	}

	@Test("backfilling contentHTML onto an already-indexed stub invalidates searchRowID so FTS5 indexes restored body text")
	func contentHTMLBackfillReindexesFTS5() async throws {
		let localDB = TestFixtures.makeDatabase()
		let backupDB = TestFixtures.makeDatabase()

		let stubItem = TestFixtures.makeParsedItem(uniqueID: "u-fts", feedURL: "https://example.com/feed-a", title: "Stub Title", contentHTML: nil)
		_ = await localDB.updateAsync(parsedItems: [stubItem], feedID: "feed-a", deleteOlder: false)

		let fullItem = TestFixtures.makeParsedItem(
			uniqueID: "u-fts",
			feedURL: "https://example.com/feed-a",
			title: "Stub Title",
			contentHTML: "<p>Distinctive restored body phrase xylophone</p>"
		)
		_ = await backupDB.updateAsync(parsedItems: [fullItem], feedID: "feed-a", deleteOlder: false)

		// Index the local stub before merging so searchRowID is non-nil.
		let workID = TestFixtures.workID(feedID: "feed-a", uniqueID: "u-fts")
		localDB.articlesTable.indexUnindexedArticles()
		try await TestFixtures.waitForIndexing(localDB, workID: workID)

		let preMergeMatches = await localDB.fetchArticlesMatchingAsync(searchString: "xylophone", feedIDs: ["feed-a"])
		#expect(preMergeMatches.isEmpty)

		try mergeBackup(of: backupDB, into: localDB)
		localDB.articlesTable.indexUnindexedArticles()
		try await TestFixtures.waitForIndexing(localDB, workID: workID)

		let postMergeMatches = await localDB.fetchArticlesMatchingAsync(searchString: "xylophone", feedIDs: ["feed-a"])
		#expect(postMergeMatches.count == 1)
	}
}

@Suite("BackupSchemaParity")
@MainActor
struct BackupSchemaParityTests {

	@Test("BackupSQLiteImportTable static column lists match live PRAGMA table_info")
	func columnListsMatchLiveSchema() throws {
		let db = TestFixtures.makeDatabase()

		func liveColumns(_ table: String) throws -> Set<String> {
			nonisolated(unsafe) var names = Set<String>()
			db.queue.runInDatabaseSync { database in
				if let rs = database.executeQuery("PRAGMA table_info(\(table));", withArgumentsIn: []) {
					while rs.next() {
						if let name = rs.string(forColumn: "name") {
							names.insert(name)
						}
					}
					rs.close()
				}
			}
			try #require(!names.isEmpty, "table \(table) missing from live schema")
			return names
		}

		let liveWorks = try liveColumns("works").subtracting(["searchRowID"])
		#expect(Set(BackupSQLiteImportTable.workColumns) == liveWorks)
		#expect(Set(BackupSQLiteImportTable.workContentColumns) == (try liveColumns("workContent")))
		#expect(Set(BackupSQLiteImportTable.workStateColumns) == (try liveColumns("workState")))
		#expect(Set(BackupSQLiteImportTable.shelfMembershipColumns) == (try liveColumns("shelfMemberships")))
		#expect(Set(BackupSQLiteImportTable.annotationColumns) == (try liveColumns("annotations")))
	}
}
