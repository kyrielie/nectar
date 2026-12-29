//
//  ArticlesDatabase+WorkRevisions.swift
//  ArticlesDatabase
//
//  Vertical seam for Schema v7 content versioning (`workRevisions`),
//  dated archival metadata snapshots (`workMetadataRevisions`), freshness
//  timestamps on `works`, and atomic single-blob version switching.
//

import Foundation
import CryptoKit
import RSDatabase
import RSDatabaseObjC
import ErrorLog

public struct WorkFreshnessInfo: Sendable, Equatable {
	public let metadataCheckedAt: Date?
	public let metadataChangedAt: Date?
	public let contentCheckedAt: Date?
	public let contentFetchedAt: Date?
	public let contentChangedAt: Date?
	public let activeContentHash: String?
	public let activeContentSource: String?
	public let isRevisionPinned: Bool
	public let activeContentBytes: Int
	public let activeChapterHashesJSON: String?

	public init(
		metadataCheckedAt: Date? = nil,
		metadataChangedAt: Date? = nil,
		contentCheckedAt: Date? = nil,
		contentFetchedAt: Date? = nil,
		contentChangedAt: Date? = nil,
		activeContentHash: String? = nil,
		activeContentSource: String? = nil,
		isRevisionPinned: Bool = false,
		activeContentBytes: Int = 0,
		activeChapterHashesJSON: String? = nil
	) {
		self.metadataCheckedAt = metadataCheckedAt
		self.metadataChangedAt = metadataChangedAt
		self.contentCheckedAt = contentCheckedAt
		self.contentFetchedAt = contentFetchedAt
		self.contentChangedAt = contentChangedAt
		self.activeContentHash = activeContentHash
		self.activeContentSource = activeContentSource
		self.isRevisionPinned = isRevisionPinned
		self.activeContentBytes = activeContentBytes
		self.activeChapterHashesJSON = activeChapterHashesJSON
	}
}

public struct WorkRevisionRecord: Sendable, Equatable, Identifiable {
	public let revisionID: String
	public let workID: String
	public let source: String
	public let status: String
	public let contentHash: String
	public let firstSeenAt: Date
	public let lastSeenAt: Date
	public let wordCount: Int?
	public let chapterCount: Int?
	public let isProtected: Bool
	public let changeSummary: String?
	public let contentBytes: Int

	public var id: String { revisionID }

	public var isRegressed: Bool { status == "regressed" }

	public init(
		revisionID: String,
		workID: String,
		source: String,
		status: String,
		contentHash: String,
		firstSeenAt: Date,
		lastSeenAt: Date,
		wordCount: Int?,
		chapterCount: Int?,
		isProtected: Bool,
		changeSummary: String?,
		contentBytes: Int
	) {
		self.revisionID = revisionID
		self.workID = workID
		self.source = source
		self.status = status
		self.contentHash = contentHash
		self.firstSeenAt = firstSeenAt
		self.lastSeenAt = lastSeenAt
		self.wordCount = wordCount
		self.chapterCount = chapterCount
		self.isProtected = isProtected
		self.changeSummary = changeSummary
		self.contentBytes = contentBytes
	}
}

public struct WorkMetadataRevisionRecord: Sendable, Equatable, Identifiable {
	public let revisionID: String
	public let workID: String
	public let source: String
	public let metadataHash: String
	public let firstSeenAt: Date
	public let lastSeenAt: Date
	public let changeSummary: String?
	public let metadataJSON: String

	public var id: String { revisionID }

	public init(
		revisionID: String,
		workID: String,
		source: String,
		metadataHash: String,
		firstSeenAt: Date,
		lastSeenAt: Date,
		changeSummary: String?,
		metadataJSON: String
	) {
		self.revisionID = revisionID
		self.workID = workID
		self.source = source
		self.metadataHash = metadataHash
		self.firstSeenAt = firstSeenAt
		self.lastSeenAt = lastSeenAt
		self.changeSummary = changeSummary
		self.metadataJSON = metadataJSON
	}
}

public struct WorkHistorySummary: Sendable, Equatable {
	public let savedRevisionCount: Int
	public let metadataRevisionCount: Int
	public let hasRegressedRevision: Bool
	public let freshness: WorkFreshnessInfo?

	public var totalTextVersions: Int {
		let activeCount = (freshness?.activeContentBytes ?? 0) > 0 ? 1 : 0
		return activeCount + savedRevisionCount
	}

	public init(
		savedRevisionCount: Int = 0,
		metadataRevisionCount: Int = 0,
		hasRegressedRevision: Bool = false,
		freshness: WorkFreshnessInfo? = nil
	) {
		self.savedRevisionCount = savedRevisionCount
		self.metadataRevisionCount = metadataRevisionCount
		self.hasRegressedRevision = hasRegressedRevision
		self.freshness = freshness
	}
}

public extension ArticlesDatabase {

	func fetchWorkFreshnessAsync(workID: String) async -> WorkFreshnessInfo? {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let info = Self.readWorkFreshness(workID: workID, database: database)
				continuation.resume(returning: info)
			}
		}
	}

	func fetchWorkHistorySummaryAsync(workID: String) async -> WorkHistorySummary {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let freshness = Self.readWorkFreshness(workID: workID, database: database)
				let savedCount = Self.scalarInt(
					database,
					sql: "SELECT COUNT(*) FROM workRevisions WHERE workID = ?;",
					args: [workID]
				)
				let metaCount = Self.scalarInt(
					database,
					sql: "SELECT COUNT(*) FROM workMetadataRevisions WHERE workID = ?;",
					args: [workID]
				)
				let regressedCount = Self.scalarInt(
					database,
					sql: "SELECT COUNT(*) FROM workRevisions WHERE workID = ? AND status = 'regressed';",
					args: [workID]
				)
				continuation.resume(returning: WorkHistorySummary(
					savedRevisionCount: savedCount,
					metadataRevisionCount: metaCount,
					hasRegressedRevision: regressedCount > 0,
					freshness: freshness
				))
			}
		}
	}

	func fetchWorkRevisionsAsync(workID: String) async -> [WorkRevisionRecord] {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				// Deliberately omits `contentHTML` BLOB column so listing history never reads overflow pages.
				let sql = """
				SELECT revisionID, workID, source, status, contentHash, firstSeenAt, lastSeenAt,
				       wordCount, chapterCount, isProtected, changeSummary, contentBytes
				FROM workRevisions
				WHERE workID = ?
				ORDER BY lastSeenAt DESC, firstSeenAt DESC;
				"""
				var records: [WorkRevisionRecord] = []
				if let rs = database.executeQuery(sql, withArgumentsIn: [workID]) {
					while rs.next() {
						guard let revisionID = rs.string(forColumn: "revisionID"),
							  let rowWorkID = rs.string(forColumn: "workID"),
							  let source = rs.string(forColumn: "source"),
							  let status = rs.string(forColumn: "status"),
							  let contentHash = rs.string(forColumn: "contentHash") else {
							continue
						}
						let firstSeen = rs.date(forColumn: "firstSeenAt") ?? Date(timeIntervalSince1970: 0)
						let lastSeen = rs.date(forColumn: "lastSeenAt") ?? firstSeen
						let wordCount = rs.columnIsNull("wordCount") ? nil : Int(rs.longLongInt(forColumn: "wordCount"))
						let chapterCount = rs.columnIsNull("chapterCount") ? nil : Int(rs.longLongInt(forColumn: "chapterCount"))
						let isProtected = rs.bool(forColumn: "isProtected")
						let changeSummary = rs.string(forColumn: "changeSummary")
						let contentBytes = Int(rs.longLongInt(forColumn: "contentBytes"))
						records.append(WorkRevisionRecord(
							revisionID: revisionID,
							workID: rowWorkID,
							source: source,
							status: status,
							contentHash: contentHash,
							firstSeenAt: firstSeen,
							lastSeenAt: lastSeen,
							wordCount: wordCount,
							chapterCount: chapterCount,
							isProtected: isProtected,
							changeSummary: changeSummary,
							contentBytes: contentBytes
						))
					}
					rs.close()
				}
				continuation.resume(returning: records)
			}
		}
	}

	func fetchWorkMetadataRevisionsAsync(workID: String) async -> [WorkMetadataRevisionRecord] {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let sql = """
				SELECT revisionID, workID, source, metadataHash, firstSeenAt, lastSeenAt, changeSummary, metadataJSON
				FROM workMetadataRevisions
				WHERE workID = ?
				ORDER BY lastSeenAt DESC, firstSeenAt DESC;
				"""
				var records: [WorkMetadataRevisionRecord] = []
				if let rs = database.executeQuery(sql, withArgumentsIn: [workID]) {
					while rs.next() {
						guard let revisionID = rs.string(forColumn: "revisionID"),
							  let rowWorkID = rs.string(forColumn: "workID"),
							  let source = rs.string(forColumn: "source"),
							  let metadataHash = rs.string(forColumn: "metadataHash"),
							  let metadataJSON = rs.string(forColumn: "metadataJSON") else {
							continue
						}
						let firstSeen = rs.date(forColumn: "firstSeenAt") ?? Date(timeIntervalSince1970: 0)
						let lastSeen = rs.date(forColumn: "lastSeenAt") ?? firstSeen
						let changeSummary = rs.string(forColumn: "changeSummary")
						records.append(WorkMetadataRevisionRecord(
							revisionID: revisionID,
							workID: rowWorkID,
							source: source,
							metadataHash: metadataHash,
							firstSeenAt: firstSeen,
							lastSeenAt: lastSeen,
							changeSummary: changeSummary,
							metadataJSON: metadataJSON
						))
					}
					rs.close()
				}
				continuation.resume(returning: records)
			}
		}
	}

	func fetchLatestWorkMetadataRevisionAsync(workID: String) async -> WorkMetadataRevisionRecord? {
		let all = await fetchWorkMetadataRevisionsAsync(workID: workID)
		return all.first
	}

	func recordWorkCheckTimestamps(
		workID: String,
		metadataCheckedAt: Date? = nil,
		contentCheckedAt: Date? = nil,
		contentFetchedAt: Date? = nil,
		contentChangedAt: Date? = nil,
		activeContentHash: String? = nil,
		activeContentSource: String? = nil,
		chapterHashesJSON: String? = nil
	) async {
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			queue.runInDatabase { database in
				let sql = """
				UPDATE works SET
					metadataCheckedAt = COALESCE(?, metadataCheckedAt),
					contentCheckedAt = COALESCE(?, contentCheckedAt),
					contentFetchedAt = COALESCE(?, contentFetchedAt),
					contentChangedAt = COALESCE(?, contentChangedAt),
					activeContentHash = COALESCE(?, activeContentHash),
					activeContentSource = COALESCE(?, activeContentSource),
					lastPrefaceFetchDate = COALESCE(?, lastPrefaceFetchDate)
				WHERE workID = ?;
				"""
				let prefaceDate = contentCheckedAt ?? metadataCheckedAt
				let args: [Any] = [
					metadataCheckedAt ?? NSNull(),
					contentCheckedAt ?? NSNull(),
					contentFetchedAt ?? NSNull(),
					contentChangedAt ?? NSNull(),
					activeContentHash ?? NSNull(),
					activeContentSource ?? NSNull(),
					prefaceDate ?? NSNull(),
					workID
				]
				if !database.executeUpdate(sql, withArgumentsIn: args) {
					ErrorLogNotification.post(sourceName: "Database", sourceID: .database, operation: "Updating work freshness timestamps", errorMessage: "workID \(workID): \(database.lastErrorMessage() ?? "unknown error")")
				}
				if let chapterHashesJSON {
					database.executeUpdate(
						"UPDATE workContent SET chapterHashesJSON = ? WHERE workID = ?;",
						withArgumentsIn: [chapterHashesJSON, workID]
					)
				}
				self.articlesTable.removeArticleIDsFromCache([workID])
				continuation.resume()
			}
		}
	}

	/// Inserts or refreshes a non-active content revision in `workRevisions`.
	/// Skips insertion if `contentHash` already matches the active copy on `works`
	/// (single-blob invariant). If `(workID, contentHash)` already exists in
	/// `workRevisions`, bumps `lastSeenAt` without duplicating the BLOB.
	func saveWorkRevision(
		workID: String,
		source: String,
		status: String,
		contentHash: String,
		firstSeenAt: Date,
		lastSeenAt: Date,
		wordCount: Int?,
		chapterCount: Int?,
		isProtected: Bool,
		changeSummary: String?,
		chapterHashesJSON: String?,
		contentHTML: String
	) async {
		guard let compressed = ContentHTMLCompression.compress(contentHTML) else {
			return
		}
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			queue.runInDatabase { database in
				if let activeHash = Self.readWorkFreshness(workID: workID, database: database)?.activeContentHash,
				   activeHash == contentHash {
					continuation.resume()
					return
				}
				let revisionID = UUID().uuidString
				let sql = """
				INSERT INTO workRevisions (
					revisionID, workID, source, status, contentHash,
					firstSeenAt, lastSeenAt, wordCount, chapterCount,
					isProtected, changeSummary, chapterHashesJSON, contentBytes, contentHTML
				)
				VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
				ON CONFLICT(workID, contentHash) DO UPDATE SET
					lastSeenAt = MAX(workRevisions.lastSeenAt, excluded.lastSeenAt),
					isProtected = MAX(workRevisions.isProtected, excluded.isProtected);
				"""
				let args: [Any] = [
					revisionID, workID, source, status, contentHash,
					firstSeenAt, lastSeenAt,
					wordCount ?? NSNull(), chapterCount ?? NSNull(),
					isProtected ? 1 : 0,
					changeSummary ?? NSNull(),
					chapterHashesJSON ?? NSNull(),
					compressed.count,
					compressed
				]
				if !database.executeUpdate(sql, withArgumentsIn: args) {
					ErrorLogNotification.post(sourceName: "Database", sourceID: .database, operation: "Saving work revision", errorMessage: "workID \(workID): \(database.lastErrorMessage() ?? "unknown error")")
				}
				continuation.resume()
			}
		}
	}

	/// Atomically archives the current active `workContent` BLOB into `workRevisions`
	/// and writes the incoming HTML as the new active `workContent` row.
	func archiveCurrentContentAsRevision(
		workID: String,
		outgoingStatus: String = "archived",
		outgoingChangeSummary: String?,
		outgoingIsProtected: Bool,
		outgoingWordCount: Int?,
		outgoingChapterCount: Int?,
		incomingContentHTML: String,
		incomingContentHash: String,
		incomingSource: String,
		incomingChapterHashesJSON: String?,
		incomingWordCount: Int?,
		incomingChapterCount: Int?,
		now: Date = Date()
	) async {
		guard let incomingCompressed = ContentHTMLCompression.compress(incomingContentHTML) else {
			return
		}
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			queue.runInDatabase { database in
				guard database.beginTransaction() else {
					continuation.resume()
					return
				}
				var allUpdatesSucceeded = true
				var archivedBlob: Data?
				var archivedBytes = 0
				var archivedChapterHashes: String?
				if let rs = database.executeQuery(
					"SELECT contentHTML, contentBytes, chapterHashesJSON FROM workContent WHERE workID = ?;",
					withArgumentsIn: [workID]
				) {
					if rs.next() {
						archivedBlob = rs.data(forColumn: "contentHTML")
						archivedBytes = Int(rs.longLongInt(forColumn: "contentBytes"))
						archivedChapterHashes = rs.string(forColumn: "chapterHashesJSON")
					}
					rs.close()
				}

				let freshness = Self.readWorkFreshness(workID: workID, database: database)
				if let archivedBlob, !archivedBlob.isEmpty {
					let outgoingHash = freshness?.activeContentHash ?? Self.contentHash(forStoredBlob: archivedBlob)
					if outgoingHash != incomingContentHash {
						let outgoingSource = freshness?.activeContentSource ?? "ao3"
						let firstSeen = freshness?.contentChangedAt ?? freshness?.contentFetchedAt ?? now
						let lastSeen = freshness?.contentFetchedAt ?? now
						let insertRevSQL = """
						INSERT INTO workRevisions (
							revisionID, workID, source, status, contentHash,
							firstSeenAt, lastSeenAt, wordCount, chapterCount,
							isProtected, changeSummary, chapterHashesJSON, contentBytes, contentHTML
						)
						VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
						ON CONFLICT(workID, contentHash) DO UPDATE SET
							lastSeenAt = MAX(workRevisions.lastSeenAt, excluded.lastSeenAt),
							isProtected = MAX(workRevisions.isProtected, excluded.isProtected);
						"""
						allUpdatesSucceeded = database.executeUpdate(insertRevSQL, withArgumentsIn: [
							UUID().uuidString, workID, outgoingSource, outgoingStatus, outgoingHash,
							firstSeen, lastSeen,
							outgoingWordCount ?? NSNull(), outgoingChapterCount ?? NSNull(),
							outgoingIsProtected ? 1 : 0,
							outgoingChangeSummary ?? NSNull(),
							archivedChapterHashes ?? NSNull(),
							archivedBytes > 0 ? archivedBytes : archivedBlob.count,
							archivedBlob
						])
					}
				}

				if allUpdatesSucceeded {
					let upsertContentSQL = """
					INSERT INTO workContent (workID, contentBytes, pendingUpdateBytes, contentHTML, pendingUpdateContentHTML, chapterHashesJSON)
					VALUES (?, ?, 0, ?, NULL, ?)
					ON CONFLICT(workID) DO UPDATE SET
						contentHTML = excluded.contentHTML,
						contentBytes = excluded.contentBytes,
						pendingUpdateBytes = 0,
						pendingUpdateContentHTML = NULL,
						chapterHashesJSON = excluded.chapterHashesJSON;
					"""
					allUpdatesSucceeded = database.executeUpdate(upsertContentSQL, withArgumentsIn: [
						workID, incomingCompressed.count, incomingCompressed, incomingChapterHashesJSON ?? NSNull()
					])
				}

				if allUpdatesSucceeded {
					// Enforce single-blob invariant if incoming hash was previously archived.
					allUpdatesSucceeded = database.executeUpdate(
						"DELETE FROM workRevisions WHERE workID = ? AND contentHash = ?;",
						withArgumentsIn: [workID, incomingContentHash]
					)
				}

				if allUpdatesSucceeded {
					let updateWorksSQL = """
					UPDATE works SET
						activeContentHash = ?,
						activeContentSource = ?,
						contentCheckedAt = ?,
						contentFetchedAt = ?,
						contentChangedAt = ?,
						lastPrefaceFetchDate = ?,
						wordCount = COALESCE(?, wordCount),
						chapterCurrent = COALESCE(?, chapterCurrent)
					WHERE workID = ?;
					"""
					allUpdatesSucceeded = database.executeUpdate(updateWorksSQL, withArgumentsIn: [
						incomingContentHash,
						incomingSource,
						now,
						now,
						now,
						now,
						incomingWordCount ?? NSNull(),
						incomingChapterCount ?? NSNull(),
						workID
					])
				}

				if allUpdatesSucceeded {
					allUpdatesSucceeded = Self.invalidateSearchForWork(workID: workID, database: database)
				}

				guard allUpdatesSucceeded, database.commit() else {
					database.rollback()
					continuation.resume()
					return
				}

				self.articlesTable.removeArticleIDsFromCache([workID])
				DispatchQueue.main.async {
					self.articlesTable.indexUnindexedArticles()
				}
				continuation.resume()
			}
		}
	}

	/// Records a dated archival metadata snapshot if `(workID, metadataHash)` is new,
	/// or widens `lastSeenAt` if identical metadata was already captured.
	/// Returns `true` when a new snapshot row was inserted.
	@discardableResult
	func recordMetadataRevision(
		workID: String,
		source: String,
		metadataHash: String,
		changeSummary: String?,
		metadataJSON: String,
		observedAt: Date = Date()
	) async -> Bool {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let existingCount = Self.scalarInt(
					database,
					sql: "SELECT COUNT(*) FROM workMetadataRevisions WHERE workID = ? AND metadataHash = ?;",
					args: [workID, metadataHash]
				)
				if existingCount > 0 {
					database.executeUpdate(
						"UPDATE workMetadataRevisions SET lastSeenAt = MAX(lastSeenAt, ?) WHERE workID = ? AND metadataHash = ?;",
						withArgumentsIn: [observedAt, workID, metadataHash]
					)
					database.executeUpdate(
						"UPDATE works SET metadataCheckedAt = ? WHERE workID = ?;",
						withArgumentsIn: [observedAt, workID]
					)
					continuation.resume(returning: false)
					return
				}

				let insertSQL = """
				INSERT INTO workMetadataRevisions (
					revisionID, workID, source, metadataHash, firstSeenAt, lastSeenAt, changeSummary, metadataJSON
				) VALUES (?, ?, ?, ?, ?, ?, ?, ?);
				"""
				let inserted = database.executeUpdate(insertSQL, withArgumentsIn: [
					UUID().uuidString, workID, source, metadataHash,
					observedAt, observedAt, changeSummary ?? NSNull(), metadataJSON
				])
				if inserted {
					database.executeUpdate(
						"UPDATE works SET metadataCheckedAt = ?, metadataChangedAt = ? WHERE workID = ?;",
						withArgumentsIn: [observedAt, observedAt, workID]
					)
				}
				continuation.resume(returning: inserted)
			}
		}
	}

	/// Atomically swaps `revisionID` from `workRevisions` into `workContent` as the
	/// active copy, archiving the outgoing active copy back into `workRevisions`,
	/// invalidating FTS5, and evicting `workID` from the article cache.
	@discardableResult
	func switchActiveRevision(
		workID: String,
		revisionID: String,
		markAsUserSelected: Bool,
		outgoingChangeSummary: String? = nil,
		outgoingStatus: String = "archived",
		now: Date = Date()
	) async -> Bool {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				guard database.beginTransaction() else {
					continuation.resume(returning: false)
					return
				}

				var targetSource: String?
				var targetHash: String?
				var targetFirstSeen: Date?
				var targetWordCount: Int?
				var targetChapterCount: Int?
				var targetChapterHashes: String?
				var targetBytes = 0
				var targetBlob: Data?

				if let rs = database.executeQuery(
					"""
					SELECT source, contentHash, firstSeenAt, wordCount, chapterCount, chapterHashesJSON, contentBytes, contentHTML
					FROM workRevisions
					WHERE workID = ? AND revisionID = ?;
					""",
					withArgumentsIn: [workID, revisionID]
				) {
					if rs.next() {
						targetSource = rs.string(forColumn: "source")
						targetHash = rs.string(forColumn: "contentHash")
						targetFirstSeen = rs.date(forColumn: "firstSeenAt")
						targetWordCount = rs.columnIsNull("wordCount") ? nil : Int(rs.longLongInt(forColumn: "wordCount"))
						targetChapterCount = rs.columnIsNull("chapterCount") ? nil : Int(rs.longLongInt(forColumn: "chapterCount"))
						targetChapterHashes = rs.string(forColumn: "chapterHashesJSON")
						targetBytes = Int(rs.longLongInt(forColumn: "contentBytes"))
						targetBlob = rs.data(forColumn: "contentHTML")
					}
					rs.close()
				}

				guard let targetSource, let targetHash, let targetBlob else {
					database.rollback()
					continuation.resume(returning: false)
					return
				}

				var outgoingBlob: Data?
				var outgoingBytes = 0
				var outgoingChapterHashes: String?
				if let rs = database.executeQuery(
					"SELECT contentHTML, contentBytes, chapterHashesJSON FROM workContent WHERE workID = ?;",
					withArgumentsIn: [workID]
				) {
					if rs.next() {
						outgoingBlob = rs.data(forColumn: "contentHTML")
						outgoingBytes = Int(rs.longLongInt(forColumn: "contentBytes"))
						outgoingChapterHashes = rs.string(forColumn: "chapterHashesJSON")
					}
					rs.close()
				}

				var currentWords: Int?
				var currentChapters: Int?
				if let rs = database.executeQuery(
					"SELECT wordCount, chapterCurrent FROM works WHERE workID = ?;",
					withArgumentsIn: [workID]
				) {
					if rs.next() {
						currentWords = rs.columnIsNull("wordCount") ? nil : Int(rs.longLongInt(forColumn: "wordCount"))
						currentChapters = rs.columnIsNull("chapterCurrent") ? nil : Int(rs.longLongInt(forColumn: "chapterCurrent"))
					}
					rs.close()
				}

				var allUpdatesSucceeded = true
				let freshness = Self.readWorkFreshness(workID: workID, database: database)
				if let outgoingBlob, !outgoingBlob.isEmpty {
					let outgoingHash = freshness?.activeContentHash ?? Self.contentHash(forStoredBlob: outgoingBlob)
					if outgoingHash != targetHash {
						let outgoingSource = freshness?.activeContentSource ?? "ao3"
						let firstSeen = freshness?.contentChangedAt ?? freshness?.contentFetchedAt ?? now
						let lastSeen = freshness?.contentFetchedAt ?? now
						let insertOldSQL = """
						INSERT INTO workRevisions (
							revisionID, workID, source, status, contentHash,
							firstSeenAt, lastSeenAt, wordCount, chapterCount,
							isProtected, changeSummary, chapterHashesJSON, contentBytes, contentHTML
						)
						VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
						ON CONFLICT(workID, contentHash) DO UPDATE SET
							lastSeenAt = MAX(workRevisions.lastSeenAt, excluded.lastSeenAt),
							status = excluded.status,
							changeSummary = COALESCE(excluded.changeSummary, workRevisions.changeSummary);
						"""
						allUpdatesSucceeded = database.executeUpdate(insertOldSQL, withArgumentsIn: [
							UUID().uuidString, workID, outgoingSource, outgoingStatus, outgoingHash,
							firstSeen, lastSeen,
							currentWords ?? NSNull(), currentChapters ?? NSNull(),
							outgoingSource == "ambrosia" ? 1 : 0,
							outgoingChangeSummary ?? NSNull(),
							outgoingChapterHashes ?? NSNull(),
							outgoingBytes > 0 ? outgoingBytes : outgoingBlob.count,
							outgoingBlob
						])
					}
				}

				if allUpdatesSucceeded {
					let upsertContentSQL = """
					INSERT INTO workContent (workID, contentBytes, pendingUpdateBytes, contentHTML, pendingUpdateContentHTML, chapterHashesJSON)
					VALUES (?, ?, 0, ?, NULL, ?)
					ON CONFLICT(workID) DO UPDATE SET
						contentHTML = excluded.contentHTML,
						contentBytes = excluded.contentBytes,
						pendingUpdateBytes = 0,
						pendingUpdateContentHTML = NULL,
						chapterHashesJSON = excluded.chapterHashesJSON;
					"""
					allUpdatesSucceeded = database.executeUpdate(upsertContentSQL, withArgumentsIn: [
						workID, targetBytes > 0 ? targetBytes : targetBlob.count, targetBlob, targetChapterHashes ?? NSNull()
					])
				}

				if allUpdatesSucceeded {
					allUpdatesSucceeded = database.executeUpdate(
						"""
						UPDATE works SET
							activeContentHash = ?,
							activeContentSource = ?,
							isRevisionPinned = ?,
							contentChangedAt = COALESCE(?, contentChangedAt),
							wordCount = COALESCE(?, wordCount),
							chapterCurrent = COALESCE(?, chapterCurrent)
						WHERE workID = ?;
						""",
						withArgumentsIn: [
							targetHash,
							targetSource,
							markAsUserSelected ? 1 : 0,
							targetFirstSeen ?? NSNull(),
							targetWordCount ?? NSNull(),
							targetChapterCount ?? NSNull(),
							workID
						]
					)
				}

				if allUpdatesSucceeded {
					allUpdatesSucceeded = database.executeUpdate(
						"DELETE FROM workRevisions WHERE workID = ? AND revisionID = ?;",
						withArgumentsIn: [workID, revisionID]
					)
				}

				if allUpdatesSucceeded {
					allUpdatesSucceeded = Self.invalidateSearchForWork(workID: workID, database: database)
				}

				guard allUpdatesSucceeded, database.commit() else {
					database.rollback()
					continuation.resume(returning: false)
					return
				}

				self.articlesTable.removeArticleIDsFromCache([workID])
				DispatchQueue.main.async {
					self.articlesTable.indexUnindexedArticles()
				}
				continuation.resume(returning: true)
			}
		}
	}

	@discardableResult
	func deleteWorkRevision(workID: String, revisionID: String) async -> Bool {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let deleted = database.executeUpdate(
					"DELETE FROM workRevisions WHERE workID = ? AND revisionID = ?;",
					withArgumentsIn: [workID, revisionID]
				)
				continuation.resume(returning: deleted && database.changes() > 0)
			}
		}
	}

	/// Removes all unprotected non-active content revisions (preserving active
	/// `workContent` and protected Ambrosia baselines) to reclaim storage.
	func pruneUnprotectedWorkRevisionsAsync() async -> (deletedCount: Int, freedBytes: Int64) {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				var count = 0
				var bytes: Int64 = 0
				if let rs = database.executeQuery(
					"SELECT COUNT(*), COALESCE(SUM(contentBytes), 0) FROM workRevisions WHERE isProtected = 0;",
					withArgumentsIn: []
				) {
					if rs.next() {
						count = Int(rs.longLongInt(forColumnIndex: 0))
						bytes = rs.longLongInt(forColumnIndex: 1)
					}
					rs.close()
				}
				if count > 0 {
					let deleted = database.executeUpdate("DELETE FROM workRevisions WHERE isProtected = 0;", withArgumentsIn: [])
					if !deleted {
						count = 0
						bytes = 0
					}
				}
				continuation.resume(returning: (count, bytes))
			}
		}
	}

	func fetchRegressedWorkIDsAsync() async -> Set<String> {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				var ids = Set<String>()
				if let rs = database.executeQuery(
					"SELECT DISTINCT workID FROM workRevisions WHERE status = 'regressed';",
					withArgumentsIn: []
				) {
					while rs.next() {
						if let workID = rs.string(forColumnIndex: 0) {
							ids.insert(workID)
						}
					}
					rs.close()
				}
				continuation.resume(returning: ids)
			}
		}
	}

	// MARK: - Private helpers

	nonisolated private static func readWorkFreshness(workID: String, database: FMDatabase) -> WorkFreshnessInfo? {
		let sql = """
		SELECT
			w.metadataCheckedAt, w.metadataChangedAt,
			w.contentCheckedAt, w.contentFetchedAt, w.contentChangedAt,
			w.activeContentHash, w.activeContentSource, w.isRevisionPinned,
			COALESCE(wc.contentBytes, 0) AS activeContentBytes,
			wc.chapterHashesJSON
		FROM works w
		LEFT JOIN workContent wc ON wc.workID = w.workID
		WHERE w.workID = ?;
		"""
		guard let rs = database.executeQuery(sql, withArgumentsIn: [workID]) else {
			return nil
		}
		defer { rs.close() }
		guard rs.next() else {
			return nil
		}
		return WorkFreshnessInfo(
			metadataCheckedAt: rs.date(forColumn: "metadataCheckedAt"),
			metadataChangedAt: rs.date(forColumn: "metadataChangedAt"),
			contentCheckedAt: rs.date(forColumn: "contentCheckedAt"),
			contentFetchedAt: rs.date(forColumn: "contentFetchedAt"),
			contentChangedAt: rs.date(forColumn: "contentChangedAt"),
			activeContentHash: rs.string(forColumn: "activeContentHash"),
			activeContentSource: rs.string(forColumn: "activeContentSource"),
			isRevisionPinned: rs.bool(forColumn: "isRevisionPinned"),
			activeContentBytes: Int(rs.longLongInt(forColumn: "activeContentBytes")),
			activeChapterHashesJSON: rs.string(forColumn: "chapterHashesJSON")
		)
	}

	nonisolated private static func scalarInt(_ database: FMDatabase, sql: String, args: [Any]) -> Int {
		guard let rs = database.executeQuery(sql, withArgumentsIn: args) else {
			return 0
		}
		defer { rs.close() }
		return rs.next() ? Int(rs.longLongInt(forColumnIndex: 0)) : 0
	}

	@discardableResult
	nonisolated private static func invalidateSearchForWork(workID: String, database: FMDatabase) -> Bool {
		if ArticlesTable.searchTableExists(in: database) {
			guard database.executeUpdate(
				"DELETE FROM search WHERE rowid = (SELECT searchRowID FROM works WHERE workID = ?);",
				withArgumentsIn: [workID]
			) else {
				return false
			}
		}
		return database.executeUpdate("UPDATE works SET searchRowID = NULL WHERE workID = ?;", withArgumentsIn: [workID])
	}

	nonisolated static func contentHash(forHTML html: String) -> String {
		let normalized = html
			.replacingOccurrences(of: "\r\n", with: "\n")
			.replacingOccurrences(of: "\r", with: "\n")
			.split(whereSeparator: { $0.isWhitespace })
			.joined(separator: " ")
		return sha256Hex(Data(normalized.utf8))
	}

	nonisolated static func contentHash(forStoredBlob blob: Data) -> String {
		if let decompressed = ContentHTMLCompression.decompress(blob) {
			return contentHash(forHTML: decompressed)
		}
		return sha256Hex(blob)
	}

	nonisolated static func sha256Hex(_ data: Data) -> String {
		let digest = SHA256.hash(data: data)
		return digest.map { String(format: "%02x", $0) }.joined()
	}
}
