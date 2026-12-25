//
//  WorkRevisionsDatabaseTests.swift
//  ArticlesDatabaseTests
//

import Foundation
import Testing
import RSDatabaseObjC
@testable import ArticlesDatabase

@MainActor
struct WorkRevisionsDatabaseTests {

	private func seedWork(
		in db: ArticlesDatabase,
		uniqueID: String,
		feedID: String = "feed-1",
		feedURL: String = "https://example.com/feed",
		contentHTML: String?
	) async -> String {
		let item = TestFixtures.makeParsedItem(
			uniqueID: uniqueID,
			feedURL: feedURL,
			title: "Test Work \(uniqueID)",
			contentHTML: contentHTML,
			ao3WorkID: uniqueID
		)
		_ = await db.updateAsync(parsedItems: [item], feedID: feedID, deleteOlder: false)
		return TestFixtures.workID(feedID: feedID, uniqueID: uniqueID, ao3WorkID: uniqueID)
	}

	@Test("fresh v7 database creates workRevisions and workMetadataRevisions and passes integrity check")
	func tablesCreatedAndIntegrityClean() async {
		let db = TestFixtures.makeDatabase()
		_ = await seedWork(in: db, uniqueID: "work-rev-1", contentHTML: "<div id=\"workskin\">v1</div>")

		let report = DatabaseIntegrityVerifier.verify(db)
		#expect(!report.hasStructuralViolations)
		#expect(report.orphanWorkRevisions == 0)
		#expect(report.orphanWorkMetadataRevisions == 0)
		#expect(report.duplicateActiveRevisionHashes == 0)
	}

	@Test("archiveCurrentContentAsRevision and switchActiveRevision maintain single-blob invariant")
	func archiveAndSwitchRevisions() async {
		let db = TestFixtures.makeDatabase()
		let workID = await seedWork(in: db, uniqueID: "work-rev-2", contentHTML: "<div id=\"workskin\">v1</div>")
		await db.recordWorkCheckTimestamps(
			workID: workID,
			contentCheckedAt: Date(timeIntervalSince1970: 1_000),
			contentFetchedAt: Date(timeIntervalSince1970: 1_000),
			contentChangedAt: Date(timeIntervalSince1970: 1_000),
			activeContentHash: "hash-v1",
			activeContentSource: "ambrosia",
			chapterHashesJSON: "[{\"id\":\"chapter-1\",\"hash\":\"c1\",\"words\":100}]"
		)

		await db.archiveCurrentContentAsRevision(
			workID: workID,
			outgoingStatus: "archived",
			outgoingChangeSummary: "Original Ambrosia import",
			outgoingIsProtected: true,
			outgoingWordCount: 100,
			outgoingChapterCount: 1,
			incomingContentHTML: "<div id=\"workskin\">v2</div>",
			incomingContentHash: "hash-v2",
			incomingSource: "ao3",
			incomingChapterHashesJSON: "[{\"id\":\"chapter-1\",\"hash\":\"c1-v2\",\"words\":150}]",
			incomingWordCount: 150,
			incomingChapterCount: 1,
			now: Date(timeIntervalSince1970: 2_000)
		)

		let revisionsAfterArchive = await db.fetchWorkRevisionsAsync(workID: workID)
		#expect(revisionsAfterArchive.count == 1)
		#expect(revisionsAfterArchive[0].contentHash == "hash-v1")
		#expect(revisionsAfterArchive[0].source == "ambrosia")
		#expect(revisionsAfterArchive[0].isProtected == true)

		let switched = await db.switchActiveRevision(
			workID: workID,
			revisionID: revisionsAfterArchive[0].revisionID,
			markAsUserSelected: true,
			outgoingChangeSummary: "Newer AO3 copy"
		)
		#expect(switched == true)

		let freshnessAfterSwitch = await db.fetchWorkFreshnessAsync(workID: workID)
		#expect(freshnessAfterSwitch?.activeContentHash == "hash-v1")
		#expect(freshnessAfterSwitch?.activeContentSource == "ambrosia")
		#expect(freshnessAfterSwitch?.isRevisionPinned == true)

		let revisionsAfterSwitch = await db.fetchWorkRevisionsAsync(workID: workID)
		#expect(revisionsAfterSwitch.count == 1)
		#expect(revisionsAfterSwitch[0].contentHash == "hash-v2")

		let report = DatabaseIntegrityVerifier.verify(db)
		#expect(!report.hasStructuralViolations)
		#expect(report.duplicateActiveRevisionHashes == 0)
	}

	@Test("recordMetadataRevision deduplicates by hash and widens lastSeenAt")
	func metadataRevisionDedup() async {
		let db = TestFixtures.makeDatabase()
		let workID = await seedWork(in: db, uniqueID: "work-meta-1", contentHTML: nil)

		let t1 = Date(timeIntervalSince1970: 1_000)
		let t2 = Date(timeIntervalSince1970: 2_000)
		let t3 = Date(timeIntervalSince1970: 3_000)

		let inserted1 = await db.recordMetadataRevision(
			workID: workID, source: "ao3", metadataHash: "mh-1",
			changeSummary: "Initial snapshot", metadataJSON: "{\"title\":\"A\"}", observedAt: t1
		)
		let inserted2 = await db.recordMetadataRevision(
			workID: workID, source: "ao3", metadataHash: "mh-1",
			changeSummary: "Duplicate", metadataJSON: "{\"title\":\"A\"}", observedAt: t2
		)
		let inserted3 = await db.recordMetadataRevision(
			workID: workID, source: "ao3", metadataHash: "mh-2",
			changeSummary: "Title changed", metadataJSON: "{\"title\":\"B\"}", observedAt: t3
		)

		#expect(inserted1 == true)
		#expect(inserted2 == false)
		#expect(inserted3 == true)

		let records = await db.fetchWorkMetadataRevisionsAsync(workID: workID)
		#expect(records.count == 2)
		#expect(records[0].metadataHash == "mh-2")
		#expect(records[1].metadataHash == "mh-1")
		#expect(records[1].firstSeenAt == t1)
		#expect(records[1].lastSeenAt == t2)
	}

	@Test("pruneUnprotectedWorkRevisions preserves protected Ambrosia baselines")
	func pruneRespectsProtectedFlag() async {
		let db = TestFixtures.makeDatabase()
		let workID = await seedWork(in: db, uniqueID: "work-prune-1", contentHTML: "<div id=\"workskin\">active</div>")
		await db.recordWorkCheckTimestamps(workID: workID, activeContentHash: "hash-active", activeContentSource: "ao3")

		await db.saveWorkRevision(
			workID: workID, source: "ambrosia", status: "archived", contentHash: "hash-ambrosia",
			firstSeenAt: Date(timeIntervalSince1970: 100), lastSeenAt: Date(timeIntervalSince1970: 100),
			wordCount: 500, chapterCount: 1, isProtected: true, changeSummary: "Original Ambrosia import",
			chapterHashesJSON: nil, contentHTML: "<div id=\"workskin\">ambrosia</div>"
		)
		await db.saveWorkRevision(
			workID: workID, source: "ao3", status: "archived", contentHash: "hash-old",
			firstSeenAt: Date(timeIntervalSince1970: 200), lastSeenAt: Date(timeIntervalSince1970: 200),
			wordCount: 600, chapterCount: 1, isProtected: false, changeSummary: "Before Ch. 1 edit",
			chapterHashesJSON: nil, contentHTML: "<div id=\"workskin\">old ao3</div>"
		)

		let result = await db.pruneUnprotectedWorkRevisionsAsync()
		#expect(result.deletedCount == 1)
		#expect(result.freedBytes > 0)

		let remaining = await db.fetchWorkRevisionsAsync(workID: workID)
		#expect(remaining.count == 1)
		#expect(remaining[0].contentHash == "hash-ambrosia")
	}

	@Test("StorageBreakdown counts archived and unprotected workRevisions bytes")
	func storageBreakdownIncludesWorkRevisions() async {
		let db = TestFixtures.makeDatabase()
		let workID = await seedWork(in: db, uniqueID: "work-storage-rev-1", contentHTML: "<div id=\"workskin\">active</div>")

		await db.saveWorkRevision(
			workID: workID, source: "ambrosia", status: "archived", contentHash: "hash-prot",
			firstSeenAt: Date(timeIntervalSince1970: 100), lastSeenAt: Date(timeIntervalSince1970: 100),
			wordCount: 500, chapterCount: 1, isProtected: true, changeSummary: "Original Ambrosia import",
			chapterHashesJSON: nil, contentHTML: "<div id=\"workskin\">protected body</div>"
		)
		await db.saveWorkRevision(
			workID: workID, source: "ao3", status: "regressed", contentHash: "hash-reg",
			firstSeenAt: Date(timeIntervalSince1970: 200), lastSeenAt: Date(timeIntervalSince1970: 200),
			wordCount: 50, chapterCount: 1, isProtected: false, changeSummary: "Shorter than archived copy",
			chapterHashesJSON: nil, contentHTML: "<div id=\"workskin\">short</div>"
		)

		let breakdown = await db.fetchStorageBreakdownAsync()
		#expect(breakdown.archivedRevisionsBytes > 0)
		#expect(breakdown.unprotectedRevisionsCount == 1)
		#expect(breakdown.unprotectedRevisionsBytes > 0)
		#expect(breakdown.archivedRevisionsBytes > breakdown.unprotectedRevisionsBytes)
	}

	@Test("fetchAO3AttentionInfo surfaces works with a regressed revision in workRevisions")
	func attentionInfoIncludesRegressedRevisions() async {
		let db = TestFixtures.makeDatabase()
		let workID = await seedWork(in: db, uniqueID: "work-attention-rev-1", contentHTML: "<div id=\"workskin\">full copy</div>")

		let detectedAt = Date(timeIntervalSince1970: 1_750_000_000)
		await db.saveWorkRevision(
			workID: workID, source: "ao3", status: "regressed", contentHash: "hash-short",
			firstSeenAt: detectedAt, lastSeenAt: detectedAt,
			wordCount: 40, chapterCount: 1, isProtected: false, changeSummary: "Shorter than archived copy",
			chapterHashesJSON: nil, contentHTML: "<div id=\"workskin\">stub</div>"
		)

		let attention = await db.fetchAO3AttentionInfo(limit: 50)
		let matched = attention.first(where: { $0.articleID == workID })
		#expect(matched != nil)
		#expect(matched?.hasPendingUpdate == true)
	}

	@Test("switchActiveRevision rolls back atomically if an update fails")
	func switchActiveRevisionRollsBackOnUpdateFailure() async throws {
		let db = TestFixtures.makeDatabase()
		let workID = await seedWork(in: db, uniqueID: "work-switch-rb-1", contentHTML: "<div id=\"workskin\">active copy</div>")
		await db.recordWorkCheckTimestamps(workID: workID, activeContentHash: "hash-active", activeContentSource: "ao3")

		await db.saveWorkRevision(
			workID: workID, source: "ao3", status: "archived", contentHash: "hash-target",
			firstSeenAt: Date(timeIntervalSince1970: 100), lastSeenAt: Date(timeIntervalSince1970: 100),
			wordCount: 500, chapterCount: 1, isProtected: false, changeSummary: "Earlier copy",
			chapterHashesJSON: nil, contentHTML: "<div id=\"workskin\">target copy</div>"
		)
		let revisions = await db.fetchWorkRevisionsAsync(workID: workID)
		let targetRevision = try #require(revisions.first)

		db.queue.runInDatabaseSync { database in
			_ = database.executeStatements("""
				CREATE TRIGGER test_abort_revision_delete
				BEFORE DELETE ON workRevisions
				BEGIN
					SELECT RAISE(ABORT, 'simulated revision delete failure');
				END;
				""")
		}
		defer {
			db.queue.runInDatabaseSync { database in
				_ = database.executeStatements("DROP TRIGGER IF EXISTS test_abort_revision_delete;")
			}
		}

		let switched = await db.switchActiveRevision(
			workID: workID,
			revisionID: targetRevision.revisionID,
			markAsUserSelected: true,
			outgoingChangeSummary: "Previous active",
			outgoingStatus: "archived"
		)
		#expect(switched == false)

		let active = try #require(await db.fetchArticlesAsync(articleIDs: [workID]).first)
		#expect(active.contentHTML == "<div id=\"workskin\">active copy</div>")
		let remaining = await db.fetchWorkRevisionsAsync(workID: workID)
		#expect(remaining.count == 1)
		#expect(remaining[0].revisionID == targetRevision.revisionID)
	}

	@Test("contentHash normalizes whitespace and decompresses stored LZFSE blobs")
	func contentHashNormalizesWhitespaceAndDecompressesBlob() throws {
		let htmlA = "<div id=\"workskin\"><p>Hello   world</p>\r\n<p>Line two</p></div>"
		let htmlB = "  <div id=\"workskin\"><p>Hello world</p> <p>Line two</p></div>  "
		let compressed = try #require(ContentHTMLCompression.compress(htmlA))

		let hashA = ArticlesDatabase.contentHash(forHTML: htmlA)
		let hashB = ArticlesDatabase.contentHash(forHTML: htmlB)
		let blobHash = ArticlesDatabase.contentHash(forStoredBlob: compressed)

		#expect(hashA == hashB)
		#expect(blobHash == hashA)
		#expect(blobHash != ArticlesDatabase.sha256Hex(compressed))
	}

	@Test("promoteLegacyPendingUpdates hashes decompressed HTML rather than raw LZFSE bytes")
	func promoteLegacyPendingUpdatesUsesNormalizedDecompressedHash() async throws {
		let db = TestFixtures.makeDatabase()
		let workID = await seedWork(in: db, uniqueID: "work-legacy-pending-1", contentHTML: "<div id=\"workskin\">full copy</div>")
		let pendingHTML = "<div id=\"workskin\"><p>Shorter   draft</p></div>"
		let pendingBlob = try #require(ContentHTMLCompression.compress(pendingHTML))

		db.queue.runInDatabaseSync { database in
			_ = database.executeUpdate(
				"UPDATE workContent SET pendingUpdateContentHTML = ?, pendingUpdateBytes = ? WHERE workID = ?;",
				withArgumentsIn: [pendingBlob, pendingBlob.count, workID]
			)
			ArticlesDatabase.promoteLegacyPendingUpdates(in: database)
		}

		let revisions = await db.fetchWorkRevisionsAsync(workID: workID)
		#expect(revisions.count == 1)
		#expect(revisions[0].contentHash == ArticlesDatabase.contentHash(forHTML: pendingHTML))
	}
}
