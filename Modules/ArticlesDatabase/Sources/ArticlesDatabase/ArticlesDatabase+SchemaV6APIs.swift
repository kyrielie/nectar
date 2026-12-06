//
//  ArticlesDatabase+SchemaV6APIs.swift
//  ArticlesDatabase
//
//  Schema v6 partial-update and shelf-membership mutation APIs.
//

import Foundation
import RSDatabase
import RSDatabaseObjC
import Articles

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
				database.executeUpdate(sql, withArgumentsIn: args)
				let shouldReindexSearch = update.title != nil || update.summary != nil
				if shouldReindexSearch {
					database.executeUpdate(
						"DELETE FROM search WHERE rowid = (SELECT searchRowID FROM works WHERE workID = ?);",
						withArgumentsIn: [workID]
					)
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
				database.executeUpdate(
					"INSERT OR IGNORE INTO shelfMemberships (feedID, workID, dateAdded, isAmbrosiaSource) VALUES (?, ?, ?, 0);",
					withArgumentsIn: [feedID, workID, Date()]
				)
				self.articlesTable.removeArticleIDsFromCache([workID])
				continuation.resume()
			}
		}
	}

	func removeMembership(workID: String, fromFeedID feedID: String) async {
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			queue.runInDatabase { database in
				database.executeUpdate(
					"DELETE FROM shelfMemberships WHERE feedID = ? AND workID = ?;",
					withArgumentsIn: [feedID, workID]
				)
				self.articlesTable.removeArticleIDsFromCache([workID])
				continuation.resume()
			}
		}
	}

	func moveMembership(workID: String, fromFeedID: String, toFeedID: String) async {
		guard !toFeedID.isEmpty, fromFeedID != toFeedID else { return }
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			queue.runInDatabase { database in
				database.beginTransaction()
				let insertSucceeded = database.executeUpdate(
					"""
					INSERT OR IGNORE INTO shelfMemberships (feedID, workID, dateAdded, sourceUniqueID, isAmbrosiaSource)
					SELECT ?, workID, dateAdded, sourceUniqueID, isAmbrosiaSource
					FROM shelfMemberships
					WHERE feedID = ? AND workID = ?;
					""",
					withArgumentsIn: [toFeedID, fromFeedID, workID]
				)
				if insertSucceeded {
					database.executeUpdate(
						"DELETE FROM shelfMemberships WHERE feedID = ? AND workID = ?;",
						withArgumentsIn: [fromFeedID, workID]
					)
					database.commit()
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
		nonisolated(unsafe) var result = [String: Set<String>]()
		queue.runInDatabaseSync { database in
			let sql = "SELECT workID, feedID FROM shelfMemberships WHERE \(filter.sql);"
			guard let resultSet = database.executeQuery(sql, withArgumentsIn: [filter.parameter]) else {
				return
			}
			while resultSet.next() {
				if let workID = resultSet.swiftString(forColumn: DatabaseKey.workID),
				   let feedID = resultSet.swiftString(forColumn: DatabaseKey.feedID) {
					result[workID, default: []].insert(feedID)
				}
			}
			resultSet.close()
		}
		return result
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
}
