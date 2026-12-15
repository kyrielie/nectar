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
				database.executeUpdate("DELETE FROM shelfMemberships;", withArgumentsIn: [])
			}
			return
		}
		guard let filter = SQLiteIDList.clause(column: DatabaseKey.feedID, strings: feedIDs) else {
			return
		}
		queue.runInTransaction { database in
			database.executeUpdate("DELETE FROM shelfMemberships WHERE NOT (\(filter.sql));", withArgumentsIn: [filter.parameter])
		}
	}
}
