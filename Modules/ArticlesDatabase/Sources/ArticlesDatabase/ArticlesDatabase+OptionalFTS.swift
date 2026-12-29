//
//  ArticlesDatabase+OptionalFTS.swift
//  ArticlesDatabase
//

import Foundation
import RSDatabase
import RSDatabaseObjC

public struct FTSIndexStatus: Sendable, Equatable {
	public let isTablePresent: Bool
	public let indexedWorkCount: Int
	public let totalWorkCount: Int
	public let approximateIndexSizeBytes: Int

	public init(isTablePresent: Bool, indexedWorkCount: Int, totalWorkCount: Int, approximateIndexSizeBytes: Int) {
		self.isTablePresent = isTablePresent
		self.indexedWorkCount = indexedWorkCount
		self.totalWorkCount = totalWorkCount
		self.approximateIndexSizeBytes = approximateIndexSizeBytes
	}

	public static let empty = FTSIndexStatus(isTablePresent: false, indexedWorkCount: 0, totalWorkCount: 0, approximateIndexSizeBytes: 0)
}

public enum FTSDisableError: Error, LocalizedError, Sendable {
	case insufficientDiskSpaceForVacuum(requiredBytes: Int64, availableBytes: Int64)

	public var errorDescription: String? {
		switch self {
		case .insufficientDiskSpaceForVacuum(let requiredBytes, let availableBytes):
			let formatter = ByteCountFormatter()
			formatter.allowedUnits = [.useMB, .useGB]
			formatter.countStyle = .file
			let required = formatter.string(fromByteCount: requiredBytes)
			let available = formatter.string(fromByteCount: availableBytes)
			return "Not enough free space to compact the library database (needs about \(required), \(available) available)."
		}
	}
}

public extension ArticlesDatabase {

	nonisolated var isFTSEnabled: Bool {
		articlesTable.isFTSEnabled
	}

	nonisolated var isFTSIndexingPaused: Bool {
		articlesTable.isIndexingPaused
	}

	/// Reports whether the FTS5 `search` table currently exists, how many works
	/// have been indexed, total works, and an approximate FTS byte footprint.
	func fetchFTSIndexStatusAsync() async -> FTSIndexStatus {
		let queue = self.queue
		return await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let totalWorkCount = Self.ftsCountScalar(in: database, sql: "SELECT COUNT(*) FROM works;")
				let isTablePresent = ArticlesTable.searchTableExists(in: database)
				guard isTablePresent else {
					continuation.resume(returning: FTSIndexStatus(
						isTablePresent: false,
						indexedWorkCount: 0,
						totalWorkCount: totalWorkCount,
						approximateIndexSizeBytes: 0
					))
					return
				}

				let indexedWorkCount = Self.ftsCountScalar(in: database, sql: "SELECT COUNT(*) FROM works WHERE searchRowID IS NOT NULL;")
				let approximateIndexSizeBytes = Self.estimateFTSIndexBytes(in: database)
				continuation.resume(returning: FTSIndexStatus(
					isTablePresent: true,
					indexedWorkCount: indexedWorkCount,
					totalWorkCount: totalWorkCount,
					approximateIndexSizeBytes: approximateIndexSizeBytes
				))
			}
		}
	}

	/// Drops the FTS5 `search` table and its delete trigger, optionally compacting
	/// the database afterward.
	///
	/// When `vacuum` is `true`, a disk-space preflight runs first and throws
	/// `FTSDisableError.insufficientDiskSpaceForVacuum` before mutating state if the
	/// volume does not have at least 2x the estimated post-drop live database size
	/// available. `onDidDrop` runs right after the drop transaction succeeds and
	/// before `VACUUM` begins so callers can persist the OFF preference even if
	/// compaction is interrupted.
	func disableFullTextSearchAsync(vacuum: Bool, onDidDrop: (@Sendable () -> Void)? = nil) async throws {
		if vacuum {
			let freelistInfo = await fetchFreelistInfoAsync()
			let ftsStatus = await fetchFTSIndexStatusAsync()
			let liveBytes = Int64(max(0, freelistInfo.pageCount - freelistInfo.freelistCount)) * Int64(freelistInfo.pageSize)
			let postDropLiveBytes = max(Int64(freelistInfo.pageSize), liveBytes - Int64(ftsStatus.approximateIndexSizeBytes))
			let requiredBytes = postDropLiveBytes * 2
			if requiredBytes > 0, let availableBytes = Self.availableDiskSpaceBytes(forDatabasePath: databasePath), availableBytes < requiredBytes {
				throw FTSDisableError.insufficientDiskSpaceForVacuum(requiredBytes: requiredBytes, availableBytes: availableBytes)
			}
		}

		let articlesTable = self.articlesTable
		let queue = self.queue
		articlesTable.ftsControlState.withLock { state in
			state.isFTSEnabled = false
			state.isIndexingPaused = false
			state.indexingGeneration &+= 1
		}

		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			queue.runInTransaction { database in
				database.executeStatements(ArticlesDatabase.searchTableDropStatements)
				database.executeUpdate("UPDATE works SET searchRowID = NULL WHERE searchRowID IS NOT NULL;", withArgumentsIn: [])
				continuation.resume()
			}
		}

		onDidDrop?()

		if vacuum {
			await queue.vacuum()
		}
	}

	/// Enables FTS5, creates the `search` table + trigger if missing (clearing stale
	/// `works.searchRowID` pointers left over from a prior disable), and optionally
	/// indexes unindexed works in 40-work batches until complete, paused, or cancelled.
	func enableAndRebuildFullTextSearchAsync(runRebuild: Bool = true, onProgress: (@Sendable (Int, Int) -> Void)? = nil) async {
		let articlesTable = self.articlesTable
		let queue = self.queue
		let myGeneration = articlesTable.ftsControlState.withLock { state -> UInt64 in
			state.isFTSEnabled = true
			state.isIndexingPaused = false
			state.indexingGeneration &+= 1
			return state.indexingGeneration
		}

		let initialCounts: (indexed: Int, total: Int) = await withCheckedContinuation { continuation in
			queue.runInTransaction { database in
				if !ArticlesTable.searchTableExists(in: database) {
					database.executeStatements(ArticlesDatabase.searchTableCreationStatements)
					database.executeStatements("UPDATE works SET searchRowID = NULL;")
				}
				let total = Self.ftsCountScalar(in: database, sql: "SELECT COUNT(*) FROM works;")
				let indexed = Self.ftsCountScalar(in: database, sql: "SELECT COUNT(*) FROM works WHERE searchRowID IS NOT NULL;")
				continuation.resume(returning: (indexed, total))
			}
		}

		guard runRebuild else { return }

		onProgress?(initialCounts.indexed, initialCounts.total)

		while !Task.isCancelled {
			let shouldContinue = articlesTable.ftsControlState.withLock { state in
				state.isFTSEnabled && !state.isIndexingPaused && state.indexingGeneration == myGeneration
			}
			guard shouldContinue else { break }

			let batchResult: (processedAny: Bool, indexed: Int, total: Int) = await withCheckedContinuation { continuation in
				queue.runInDatabase { database in
					let stillActive = articlesTable.ftsControlState.withLock { state in
						state.isFTSEnabled && !state.isIndexingPaused && state.indexingGeneration == myGeneration
					}
					guard stillActive, ArticlesTable.searchTableExists(in: database) else {
						continuation.resume(returning: (false, 0, 0))
						return
					}

					let sql = "select workID as articleID from works where searchRowID is null limit 40;"
					guard let resultSet = database.executeQuery(sql, withArgumentsIn: nil) else {
						continuation.resume(returning: (false, 0, 0))
						return
					}
					let articleIDs = resultSet.mapToSet { $0.swiftString(forColumn: DatabaseKey.articleID) }
					if articleIDs.isEmpty {
						let total = Self.ftsCountScalar(in: database, sql: "SELECT COUNT(*) FROM works;")
						let indexed = Self.ftsCountScalar(in: database, sql: "SELECT COUNT(*) FROM works WHERE searchRowID IS NOT NULL;")
						continuation.resume(returning: (false, indexed, total))
						return
					}

					articlesTable.searchTable.ensureIndexedArticles(articleIDs, database)
					let total = Self.ftsCountScalar(in: database, sql: "SELECT COUNT(*) FROM works;")
					let indexed = Self.ftsCountScalar(in: database, sql: "SELECT COUNT(*) FROM works WHERE searchRowID IS NOT NULL;")
					continuation.resume(returning: (true, indexed, total))
				}
			}

			if !batchResult.processedAny {
				if batchResult.total > 0 {
					onProgress?(batchResult.indexed, batchResult.total)
				}
				break
			}

			onProgress?(batchResult.indexed, batchResult.total)
			await Task.yield()
		}
	}

	/// Pauses any active FTS5 rebuild or background `indexUnindexedArticles()` chain
	/// without turning FTS off or dropping already-indexed rows.
	nonisolated func pauseFullTextSearchRebuild() {
		articlesTable.ftsControlState.withLock { state in
			state.isIndexingPaused = true
			state.indexingGeneration &+= 1
		}
	}
}

private extension ArticlesDatabase {

	nonisolated static func ftsCountScalar(in database: FMDatabase, sql: String) -> Int {
		guard let rs = database.executeQuery(sql, withArgumentsIn: []) else {
			return 0
		}
		defer { rs.close() }
		return rs.next() ? Int(rs.longLongInt(forColumnIndex: 0)) : 0
	}

	nonisolated static func estimateFTSIndexBytes(in database: FMDatabase) -> Int {
		let dbstatSQL = "SELECT COALESCE(SUM(pgsize), 0) FROM dbstat WHERE name IN ('search', 'search_data', 'search_idx', 'search_content', 'search_docsize', 'search_config');"
		if let rs = database.executeQuery(dbstatSQL, withArgumentsIn: []) {
			defer { rs.close() }
			if rs.next() {
				let bytes = Int(rs.longLongInt(forColumnIndex: 0))
				if bytes > 0 {
					return bytes
				}
			}
		}

		// Fallback for SQLite builds without dbstat compiled in (e.g., system SQLite on iOS).
		let dataBytes = ftsCountScalar(in: database, sql: "SELECT COALESCE(SUM(length(block)), 0) FROM search_data;")
		let contentBytes = ftsCountScalar(in: database, sql: "SELECT COALESCE(SUM(length(c0) + length(c1)), 0) FROM search_content;")
		return max(0, dataBytes + contentBytes)
	}

	nonisolated static func availableDiskSpaceBytes(forDatabasePath path: String) -> Int64? {
		let directoryURL = URL(fileURLWithPath: path).deletingLastPathComponent()
		guard let values = try? directoryURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]) else {
			return nil
		}
		if let importantCapacity = values.volumeAvailableCapacityForImportantUsage {
			return importantCapacity
		}
		if let standardCapacity = values.volumeAvailableCapacity {
			return Int64(standardCapacity)
		}
		return nil
	}
}
