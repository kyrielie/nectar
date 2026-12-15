//
//  ArticlesTable+Maintenance.swift
//  ArticlesDatabase
//

import Foundation
import RSDatabase
import RSDatabaseObjC

extension ArticlesTable {

	// MARK: - Repairing

	func repairStatuses(_ database: FMDatabase) {
		statusesTable.repairStatuses(database)
	}

	// MARK: - Cleanup

	/// Delete articles that we won’t show in the UI any longer
	/// — their arrival date is before our 90-day recency window;
	/// they are read; they are not starred.
	///
	/// Because deleting articles might block the database for too long,
	/// we do this in a careful way: delete articles older than a year,
	/// check to see how much time has passed, then decide whether or not to continue.
	/// Delete old statuses.
	func deleteOldStatuses() {
		queue.runInTransaction { database in
			let sql = "delete from workState where updatedAt<? and read=1 and starred=0 and loved=0 and workID not in (select workID from works);"
			let cutoffDate = Date().bySubtracting(days: 30)

			let parameters = [cutoffDate] as [Any]
			if !database.executeUpdate(sql, withArgumentsIn: parameters) {
				Self.logger.error("ArticlesTable: deleteOldStatuses failed -- \(database.lastErrorMessage(), privacy: .public)")
			}
		}
	}

	/// Remove shelf memberships for feeds that are no longer subscribed to.
	/// Works and their `workState` rows (including stubs with or without metadata)
	/// are never deleted — unreferenced works remain preserved as orphaned works.
	func deleteArticlesNotInSubscribedToFeedIDs(_ feedIDs: Set<String>) {
		if feedIDs.isEmpty {
			queue.runInTransaction { database in
				_ = database.executeUpdate("DELETE FROM shelfMemberships;", withArgumentsIn: [])
			}
			return
		}
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) else {
			return
		}
		queue.runInTransaction { database in
			_ = database.executeUpdate("DELETE FROM shelfMemberships WHERE NOT (\(filter.sql));", withArgumentsIn: [filter.parameter])
		}
	}

	// MARK: - Caches

	@objc func handleLowMemory(_ notification: Notification) {
		emptyCaches()
	}

	/// Clears the in-memory `Article` object cache, and -- unless
	/// `clearStatusesCache` is false -- the `ArticleStatus` cache too.
	///
	/// These two used to always clear together, but `StatusesTable`'s
	/// cache is specifically what `StatusesTable.saveReadingProgress`
	/// (and the read/starred/loved/lastOpenedAt writes alongside it)
	/// mutate in place so that `article.status.readingProgress` etc. stay
	/// synchronously correct for anyone already holding a reference to
	/// that `Article` -- see that function's own doc comment. Clearing it
	/// on every ordinary backgrounding (AccountManager.
	/// handleAppDidGoToBackground, previously always clearing both)
	/// orphaned whatever `Article` objects the timeline's collection view
	/// snapshot was still displaying: the next in-place progress mutation
	/// landed on a freshly-cached, disconnected `ArticleStatus` instance,
	/// while the timeline kept rendering the frozen pre-clear one
	/// indefinitely, since nothing re-fetches Article objects from disk
	/// on foreground or on returning to the timeline. `StatusesTable`'s
	/// own cache is also small (a handful of scalars/bools per article,
	/// not the heavier compressed-HTML content `articlesCache` can hold),
	/// so it was never a meaningful memory-pressure win to clear on
	/// ordinary backgrounding in the first place -- see
	/// `StatusesTable.emptyCaches()`'s own doc comment: its one stated
	/// reason for existing is the backup-restore merge case, not general
	/// memory hygiene. Genuine memory pressure (`handleLowMemory` above,
	/// and `AccountManager.handleLowMemory`) still clears both, via the
	/// default `true`.
	func emptyCaches(clearStatusesCache: Bool = true) {
		queue.runInDatabase { _ in
			self.articlesCache.withLock { $0.removeAll() }
			// Same queue as this closure itself runs on, so this preserves
			// FIFO ordering relative to any runInDatabaseSync fetch a caller
			// issues right after calling emptyCaches() -- see
			// StatusesTable.emptyCaches's doc comment for why this is needed
			// at all (a stale cached ArticleStatus otherwise survives a
			// backup-restore merge indefinitely).
			if clearStatusesCache {
				self.statusesTable.emptyCaches()
			}
		}
	}

	// MARK: - Indexing

	func indexUnindexedArticles() {
		let snapshot = ftsControlState.withLock { $0 }
		guard snapshot.isFTSEnabled && !snapshot.isIndexingPaused else {
			return
		}
		indexUnindexedArticles(expectedGeneration: snapshot.indexingGeneration)
	}

	private func indexUnindexedArticles(expectedGeneration: UInt64) {
		let shouldContinue = ftsControlState.withLock { state in
			state.isFTSEnabled && !state.isIndexingPaused && state.indexingGeneration == expectedGeneration
		}
		guard shouldContinue else {
			return
		}
		queue.runInDatabase { database in
			let stillActive = self.ftsControlState.withLock { state in
				state.isFTSEnabled && !state.isIndexingPaused && state.indexingGeneration == expectedGeneration
			}
			guard stillActive, Self.searchTableExists(in: database) else {
				return
			}
			let sql = "select workID as articleID from works where searchRowID is null limit 40;"
			guard let resultSet = database.executeQuery(sql, withArgumentsIn: nil) else {
				return
			}
			let articleIDs = resultSet.mapToSet { $0.swiftString(forColumn: DatabaseKey.articleID) }
			if articleIDs.isEmpty {
				return
			}
			self.searchTable.ensureIndexedArticles(articleIDs, database)

			let shouldScheduleNext = self.ftsControlState.withLock { state in
				state.isFTSEnabled && !state.isIndexingPaused && state.indexingGeneration == expectedGeneration
			}
			guard shouldScheduleNext else {
				return
			}
			DispatchQueue.main.async {
				self.indexUnindexedArticles(expectedGeneration: expectedGeneration)
			}
		}
	}
}
