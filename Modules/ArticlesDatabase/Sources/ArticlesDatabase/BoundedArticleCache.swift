//
//  BoundedArticleCache.swift
//  ArticlesDatabase
//
//  Bounded LRU cache for in-memory Article instances, enforcing both an entry
//  count cap and a decompressed HTML byte budget so browsing large libraries
//  never grows memory unboundedly.
//

import Foundation
import Articles

struct BoundedArticleCache: Sendable {

	static let defaultMaxEntries = 500
	static let defaultMaxContentBytes = 16 * 1024 * 1024

	private struct Entry: Sendable {
		let article: Article
		let contentBytes: Int
		var lastAccess: UInt64
	}

	let maxEntries: Int
	let maxContentBytes: Int

	private var entries: [ArticlesTable.ArticleCacheKey: Entry] = [:]
	private var accessCounter: UInt64 = 0
	private(set) var totalContentBytes = 0

	init(
		maxEntries: Int = BoundedArticleCache.defaultMaxEntries,
		maxContentBytes: Int = BoundedArticleCache.defaultMaxContentBytes
	) {
		self.maxEntries = max(1, maxEntries)
		self.maxContentBytes = max(0, maxContentBytes)
	}

	var count: Int {
		entries.count
	}

	mutating func value(for key: ArticlesTable.ArticleCacheKey, requireBody: Bool = false) -> Article? {
		guard var entry = entries[key] else {
			return nil
		}
		if requireBody && !entry.article.isBodyLoaded {
			return nil
		}
		accessCounter &+= 1
		entry.lastAccess = accessCounter
		entries[key] = entry
		return entry.article
	}

	mutating func insert(_ article: Article, for key: ArticlesTable.ArticleCacheKey) {
		if let existing = entries[key], existing.article.isBodyLoaded && !article.isBodyLoaded {
			// Do not downgrade a cached full-body entry to a metadata-only entry.
			accessCounter &+= 1
			entries[key] = Entry(article: existing.article, contentBytes: existing.contentBytes, lastAccess: accessCounter)
			return
		}
		let byteCost = Self.contentByteCost(for: article)
		if let existing = entries.removeValue(forKey: key) {
			totalContentBytes -= existing.contentBytes
		}

		// Do not pin a single oversized work that alone exceeds the entire byte budget.
		if byteCost > maxContentBytes {
			return
		}

		accessCounter &+= 1
		entries[key] = Entry(article: article, contentBytes: byteCost, lastAccess: accessCounter)
		totalContentBytes += byteCost
		evictIfNeeded()
	}

	mutating func removeValues(matchingWorkIDs workIDs: Set<String>) {
		guard !workIDs.isEmpty else { return }
		for key in entries.keys where workIDs.contains(key.workID) {
			if let removed = entries.removeValue(forKey: key) {
				totalContentBytes -= removed.contentBytes
			}
		}
	}

	mutating func removeAll() {
		entries.removeAll(keepingCapacity: false)
		totalContentBytes = 0
	}

	private mutating func evictIfNeeded() {
		while entries.count > maxEntries || totalContentBytes > maxContentBytes {
			guard let oldestKey = entries.min(by: { $0.value.lastAccess < $1.value.lastAccess })?.key,
			      let removed = entries.removeValue(forKey: oldestKey) else {
				break
			}
			totalContentBytes -= removed.contentBytes
		}
	}

	static func contentByteCost(for article: Article) -> Int {
		(article.contentHTML?.utf8.count ?? 0) + (article.pendingUpdateContentHTML?.utf8.count ?? 0)
	}
}
