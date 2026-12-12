//
//  BoundedArticleCacheAndIndexTests.swift
//  ArticlesDatabaseTests
//
//  Verifies BoundedArticleCache count/byte LRU eviction and the Library Search
//  indexes added to the works table.
//

import Foundation
import Testing
import Articles
import RSDatabase
import RSDatabaseObjC
@testable import ArticlesDatabase

@Suite("BoundedArticleCache and works table indexes")
@MainActor
struct BoundedArticleCacheAndIndexTests {

	private func makeArticle(id: String, contentHTML: String? = nil) -> Article {
		let status = ArticleStatus(articleID: id, read: false, starred: false, dateArrived: Date())
		return Article(
			accountID: "acct",
			articleID: id,
			feedID: "feed",
			uniqueID: id,
			title: "Work \(id)",
			contentHTML: contentHTML,
			contentText: nil,
			markdown: nil,
			url: nil,
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: nil,
			status: status
		)
	}

	@Test func boundedCacheEvictsLeastRecentlyUsedByEntryCount() {
		var cache = BoundedArticleCache(maxEntries: 2, maxContentBytes: 1024 * 1024)
		let k1 = ArticlesTable.ArticleCacheKey(workID: "w1", feedID: "feed")
		let k2 = ArticlesTable.ArticleCacheKey(workID: "w2", feedID: "feed")
		let k3 = ArticlesTable.ArticleCacheKey(workID: "w3", feedID: "feed")

		cache.insert(makeArticle(id: "w1"), for: k1)
		cache.insert(makeArticle(id: "w2"), for: k2)
		// Touch w1 so w2 becomes least recently used.
		#expect(cache.value(for: k1) != nil)

		cache.insert(makeArticle(id: "w3"), for: k3)

		#expect(cache.count == 2)
		#expect(cache.value(for: k1) != nil)
		#expect(cache.value(for: k2) == nil)
		#expect(cache.value(for: k3) != nil)
	}

	@Test func boundedCacheEnforcesContentByteBudget() {
		var cache = BoundedArticleCache(maxEntries: 10, maxContentBytes: 100)
		let k1 = ArticlesTable.ArticleCacheKey(workID: "w1", feedID: "feed")
		let k2 = ArticlesTable.ArticleCacheKey(workID: "w2", feedID: "feed")
		let kHuge = ArticlesTable.ArticleCacheKey(workID: "huge", feedID: "feed")

		cache.insert(makeArticle(id: "w1", contentHTML: String(repeating: "a", count: 60)), for: k1)
		cache.insert(makeArticle(id: "w2", contentHTML: String(repeating: "b", count: 60)), for: k2)

		#expect(cache.count == 1)
		#expect(cache.totalContentBytes == 60)
		#expect(cache.value(for: k1) == nil)
		#expect(cache.value(for: k2) != nil)

		// Single article exceeding the entire budget is not cached and does not wipe existing entries.
		cache.insert(makeArticle(id: "huge", contentHTML: String(repeating: "x", count: 150)), for: kHuge)
		#expect(cache.value(for: kHuge) == nil)
		#expect(cache.value(for: k2) != nil)
	}

	@Test func worksTableCreatesLibrarySearchIndexes() {
		let path = FileManager.default.temporaryDirectory
			.appendingPathComponent("works-indexes-\(UUID().uuidString).sqlite3")
			.path
		defer { try? FileManager.default.removeItem(atPath: path) }

		_ = ArticlesDatabase(databaseFilePath: path, accountID: "test-account", retentionStyle: .feedBased)

		let queue = DatabaseQueue(databasePath: path)
		let indexNames: Set<String> = queue.runInDatabaseSyncResult { db in
			guard let rs = db.executeQuery("SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = 'works';", withArgumentsIn: []) else {
				return []
			}
			defer { rs.close() }
			var names = Set<String>()
			while rs.next() {
				if let name = rs.string(forColumnIndex: 0) {
					names.insert(name)
				}
			}
			return names
		}

		let expected: Set<String> = [
			"works_language_nocase_index",
			"works_isComplete_index",
			"works_wordCount_index",
			"works_dateModified_index",
			"works_datePublished_index",
			"works_kudosCount_index"
		]
		#expect(expected.isSubset(of: indexNames))
	}
}
