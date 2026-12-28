//
//  ArticlesDatabase+WorkUpdates.swift
//  ArticlesDatabase
//
//  Schema v6 partial-update and shelf-membership mutation APIs.
//

import Foundation
import RSDatabase
import RSDatabaseObjC
import Articles
import ErrorLog

public struct AO3MetadataUpdate: Sendable {
	public let title: String?
	public let summary: String?
	public let wordCount: Int?
	public let chapterCurrent: Int?
	public let chapterTotal: Int?
	public let isComplete: Bool?
	public let commentCount: Int?
	public let kudosCount: Int?
	public let bookmarkCount: Int?
	public let hitCount: Int?
	public let isRestricted: Bool?
	public let language: String?
	public let dateModified: Date?
	public let lastPrefaceFetchDate: Date?

	public init(
		title: String? = nil,
		summary: String? = nil,
		wordCount: Int? = nil,
		chapterCurrent: Int? = nil,
		chapterTotal: Int? = nil,
		isComplete: Bool? = nil,
		commentCount: Int? = nil,
		kudosCount: Int? = nil,
		bookmarkCount: Int? = nil,
		hitCount: Int? = nil,
		isRestricted: Bool? = nil,
		language: String? = nil,
		dateModified: Date? = nil,
		lastPrefaceFetchDate: Date? = nil
	) {
		self.title = title
		self.summary = summary
		self.wordCount = wordCount
		self.chapterCurrent = chapterCurrent
		self.chapterTotal = chapterTotal
		self.isComplete = isComplete
		self.commentCount = commentCount
		self.kudosCount = kudosCount
		self.bookmarkCount = bookmarkCount
		self.hitCount = hitCount
		self.isRestricted = isRestricted
		self.language = language
		self.dateModified = dateModified
		self.lastPrefaceFetchDate = lastPrefaceFetchDate
	}
}

public extension ArticlesDatabase {

	/// Lightweight partial-update for AO3 metadata, stats, and `lastPrefaceFetchDate`
	/// on an existing `works` row without touching `contentHTML`.
	func updateAO3Metadata(_ update: AO3MetadataUpdate, forWorkID workID: String) async {
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			queue.runInDatabase { database in
				let sql = """
				UPDATE works SET
					title = COALESCE(?, title),
					summary = COALESCE(?, summary),
					wordCount = COALESCE(?, wordCount),
					chapterCurrent = COALESCE(?, chapterCurrent),
					chapterTotal = COALESCE(?, chapterTotal),
					isComplete = COALESCE(?, isComplete),
					commentCount = COALESCE(?, commentCount),
					kudosCount = COALESCE(?, kudosCount),
					bookmarkCount = COALESCE(?, bookmarkCount),
					hitCount = COALESCE(?, hitCount),
					isRestricted = COALESCE(?, isRestricted),
					language = COALESCE(?, language),
					dateModified = COALESCE(?, dateModified),
					lastPrefaceFetchDate = COALESCE(?, lastPrefaceFetchDate)
				WHERE workID = ?;
				"""
				let args: [Any] = [
					update.title ?? NSNull(),
					update.summary ?? NSNull(),
					update.wordCount ?? NSNull(),
					update.chapterCurrent ?? NSNull(),
					update.chapterTotal ?? NSNull(),
					update.isComplete ?? NSNull(),
					update.commentCount ?? NSNull(),
					update.kudosCount ?? NSNull(),
					update.bookmarkCount ?? NSNull(),
					update.hitCount ?? NSNull(),
					update.isRestricted ?? NSNull(),
					update.language ?? NSNull(),
					update.dateModified ?? NSNull(),
					update.lastPrefaceFetchDate ?? NSNull(),
					workID
				]
				if !database.executeUpdate(sql, withArgumentsIn: args) {
					ErrorLogNotification.post(sourceName: "Database", sourceID: .database, operation: "Updating AO3 metadata", errorMessage: "workID \(workID): \(database.lastErrorMessage() ?? "unknown error")")
				} else if update.title != nil {
					TagIgnoreEvaluator.evaluateHiddenArticles(forArticleIDs: Set([workID]), in: database)
				}
				let shouldReindexSearch = update.title != nil || update.summary != nil
				if shouldReindexSearch {
					if ArticlesTable.searchTableExists(in: database) {
						database.executeUpdate(
							"DELETE FROM search WHERE rowid = (SELECT searchRowID FROM works WHERE workID = ?);",
							withArgumentsIn: [workID]
						)
					}
					database.executeUpdate(
						"UPDATE works SET searchRowID = NULL WHERE workID = ?;",
						withArgumentsIn: [workID]
					)
				}
				self.articlesTable.removeArticleIDsFromCache([workID])
				if shouldReindexSearch {
					DispatchQueue.main.async {
						self.articlesTable.indexUnindexedArticles()
					}
				}
				continuation.resume()
			}
		}
	}

	func addMembership(workID: String, toFeedID feedID: String) async {
		guard !feedID.isEmpty else { return }
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			queue.runInDatabase { database in
				if !database.executeUpdate(
					"INSERT OR IGNORE INTO shelfMemberships (feedID, workID, dateAdded, isAmbrosiaSource) VALUES (?, ?, ?, 0);",
					withArgumentsIn: [feedID, workID, Date()]
				) {
					ErrorLogNotification.post(sourceName: "Database", sourceID: .database, operation: "Adding shelf membership", errorMessage: "workID \(workID): \(database.lastErrorMessage() ?? "unknown error")")
				}
				self.articlesTable.removeArticleIDsFromCache([workID])
				continuation.resume()
			}
		}
	}

	func removeMembership(workID: String, fromFeedID feedID: String) async {
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			queue.runInDatabase { database in
				if !database.executeUpdate(
					"DELETE FROM shelfMemberships WHERE feedID = ? AND workID = ?;",
					withArgumentsIn: [feedID, workID]
				) {
					ErrorLogNotification.post(sourceName: "Database", sourceID: .database, operation: "Removing shelf membership", errorMessage: "workID \(workID): \(database.lastErrorMessage() ?? "unknown error")")
				}
				self.articlesTable.removeArticleIDsFromCache([workID])
				continuation.resume()
			}
		}
	}

	func moveMembership(workID: String, fromFeedID: String, toFeedID: String) async {
		guard !toFeedID.isEmpty, fromFeedID != toFeedID else { return }
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			queue.runInDatabase { database in
				guard database.beginTransaction() else {
					continuation.resume()
					return
				}
				let insertSucceeded = database.executeUpdate(
					"""
					INSERT OR IGNORE INTO shelfMemberships (feedID, workID, dateAdded, sourceUniqueID, isAmbrosiaSource)
					SELECT ?, workID, dateAdded, sourceUniqueID, isAmbrosiaSource
					FROM shelfMemberships
					WHERE feedID = ? AND workID = ?;
					""",
					withArgumentsIn: [toFeedID, fromFeedID, workID]
				)
				let deleteSucceeded = insertSucceeded && database.executeUpdate(
					"DELETE FROM shelfMemberships WHERE feedID = ? AND workID = ?;",
					withArgumentsIn: [fromFeedID, workID]
				)
				if deleteSucceeded && database.commit() {
					self.articlesTable.removeArticleIDsFromCache([workID])
				} else {
					database.rollback()
				}
				continuation.resume()
			}
		}
	}

	func fetchShelfMembershipsByWorkID(workIDs: Set<String>) -> [String: Set<String>] {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.workID, strings: workIDs) else {
			return [:]
		}
		return queue.runInDatabaseSyncResult { database in
			var memberships = [String: Set<String>]()
			let sql = "SELECT workID, feedID FROM shelfMemberships WHERE \(filter.sql);"
			guard let resultSet = database.executeQuery(sql, withArgumentsIn: [filter.parameter]) else {
				return memberships
			}
			while resultSet.next() {
				if let workID = resultSet.swiftString(forColumn: DatabaseKey.workID),
				   let feedID = resultSet.swiftString(forColumn: DatabaseKey.feedID) {
					memberships[workID, default: []].insert(feedID)
				}
			}
			resultSet.close()
			return memberships
		}
	}

	func fetchShelfMembershipsByWorkIDAsync(workIDs: Set<String>) async -> [String: Set<String>] {
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.workID, strings: workIDs) else {
			return [:]
		}
		return await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				var result = [String: Set<String>]()
				let sql = "SELECT workID, feedID FROM shelfMemberships WHERE \(filter.sql);"
				if let resultSet = database.executeQuery(sql, withArgumentsIn: [filter.parameter]) {
					while resultSet.next() {
						if let workID = resultSet.swiftString(forColumn: DatabaseKey.workID),
						   let feedID = resultSet.swiftString(forColumn: DatabaseKey.feedID) {
							result[workID, default: []].insert(feedID)
						}
					}
					resultSet.close()
				}
				continuation.resume(returning: result)
			}
		}
	}

	/// Visible work count for a single shelf without hydrating full `Article` rows or BLOB bodies.
	func fetchWorkCountAsync(feedID: String) async -> Int {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let sql = """
				SELECT COUNT(*)
				FROM shelfMemberships
				INNER JOIN works ON works.workID = shelfMemberships.workID
				INNER JOIN workState ON workState.workID = works.workID
				WHERE \(TagIgnoreEvaluator.visibleArticlePredicateSQL)
				  AND shelfMemberships.feedID = ?;
				"""
				var count = 0
				if let resultSet = database.executeQuery(sql, withArgumentsIn: [feedID]) {
					if resultSet.next() {
						count = Int(resultSet.longLongInt(forColumnIndex: 0))
					}
					resultSet.close()
				}
				continuation.resume(returning: count)
			}
		}
	}

	/// True if any visible work on `feedID` has been read, starred, loved, or has reading progress > 0.
	func hasTouchedWorksAsync(feedID: String) async -> Bool {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let sql = """
				SELECT EXISTS(
					SELECT 1
					FROM shelfMemberships
					INNER JOIN works ON works.workID = shelfMemberships.workID
					INNER JOIN workState ON workState.workID = works.workID
					WHERE \(TagIgnoreEvaluator.visibleArticlePredicateSQL)
					  AND shelfMemberships.feedID = ?
					  AND (workState.read = 1 OR workState.starred = 1 OR workState.loved = 1 OR COALESCE(workState.readingProgress, 0) > 0)
				);
				"""
				var hasTouched = false
				if let resultSet = database.executeQuery(sql, withArgumentsIn: [feedID]) {
					if resultSet.next() {
						hasTouched = resultSet.longLongInt(forColumnIndex: 0) != 0
					}
					resultSet.close()
				}
				continuation.resume(returning: hasTouched)
			}
		}
	}
}

public struct DatabaseFreelistInfo: Sendable, Equatable {
	public let pageCount: Int
	public let freelistCount: Int
	public let pageSize: Int

	public static let empty = DatabaseFreelistInfo(pageCount: 0, freelistCount: 0, pageSize: 0)

	public var reclaimableBytes: Int {
		freelistCount * pageSize
	}

	public var totalBytes: Int {
		pageCount * pageSize
	}

	public var freelistRatio: Double {
		guard pageCount > 0 else { return 0 }
		return Double(freelistCount) / Double(pageCount)
	}
}

public extension ArticlesDatabase {

	func fetchUnreadTodayArticlesAsync(feedIDs: Set<String>, limit: Int? = nil) async -> Set<Article> {
		let cutoffDate = todayCutoffDate()
		return await withCheckedContinuation { continuation in
			articlesTable.fetchArticlesAsync({ database in
				self.articlesTable.fetchArticlesSince(feedIDs, cutoffDate, limit, unreadOnly: true, database)
			}, { articles in
				continuation.resume(returning: articles)
			})
		}
	}

	func fetchUnreadStarredArticlesAsync(feedIDs: Set<String>, limit: Int? = nil) async -> Set<Article> {
		await withCheckedContinuation { continuation in
			articlesTable.fetchArticlesAsync({ database in
				self.articlesTable.fetchStarredArticles(feedIDs, limit, unreadOnly: true, database)
			}, { articles in
				continuation.resume(returning: articles)
			})
		}
	}

	func fetchUnreadLovedArticlesAsync(feedIDs: Set<String>, limit: Int? = nil) async -> Set<Article> {
		await withCheckedContinuation { continuation in
			articlesTable.fetchArticlesAsync({ database in
				self.articlesTable.fetchLovedArticles(feedIDs, limit, unreadOnly: true, database)
			}, { articles in
				continuation.resume(returning: articles)
			})
		}
	}

	func fetchUnreadLastOpenedArticlesAsync(feedIDs: Set<String>, limit: Int? = nil) async -> Set<Article> {
		await withCheckedContinuation { continuation in
			articlesTable.fetchArticlesAsync({ database in
				self.articlesTable.fetchLastOpenedArticles(feedIDs, limit, unreadOnly: true, database)
			}, { articles in
				continuation.resume(returning: articles)
			})
		}
	}

	func fetchUnreadOrphanedArticlesAsync(limit: Int? = nil) async -> Set<Article> {
		await withCheckedContinuation { continuation in
			articlesTable.fetchArticlesAsync({ database in
				var whereClause = "not exists (select 1 from shelfMemberships sm where sm.workID = works.workID) and read=0"
				if let limit {
					whereClause.append(" order by coalesce(works.firstAddedAt, works.datePublished, 0) desc limit \(limit)")
				}
				return self.articlesTable.fetchArticlesWithWhereClause(database, whereClause: whereClause, parameters: [])
			}, { articles in
				continuation.resume(returning: articles)
			})
		}
	}

	/// Reads SQLite `page_count`, `freelist_count`, and `page_size` pragmas to estimate
	/// reclaimable space inside the database file before offering a user-initiated VACUUM.
	func fetchFreelistInfoAsync() async -> DatabaseFreelistInfo {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				func pragmaInt(_ name: String) -> Int {
					guard let rs = database.executeQuery("PRAGMA \(name);", withArgumentsIn: []) else {
						return 0
					}
					defer { rs.close() }
					return rs.next() ? Int(rs.longLongInt(forColumnIndex: 0)) : 0
				}
				let info = DatabaseFreelistInfo(
					pageCount: pragmaInt("page_count"),
					freelistCount: pragmaInt("freelist_count"),
					pageSize: pragmaInt("page_size")
				)
				continuation.resume(returning: info)
			}
		}
	}
}
