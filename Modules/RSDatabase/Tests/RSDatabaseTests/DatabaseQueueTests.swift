//
//  DatabaseQueueTests.swift
//  RSDatabaseTests
//
//  Baseline unit tests for RSDatabase's DatabaseQueue, SQLiteIDList,
//  and SQLiteCancellationToken.
//

import Foundation
import Testing
import RSDatabaseObjC
@testable import RSDatabase

@Suite struct DatabaseQueueTests {

	private func makeTemporaryDatabasePath() -> String {
		let filename = "rsdatabase-test-\(UUID().uuidString).sqlite3"
		return FileManager.default.temporaryDirectory.appendingPathComponent(filename).path
	}

	@Test func createStatementsAndSyncReadWriteRoundTrip() {
		let path = makeTemporaryDatabasePath()
		defer { try? FileManager.default.removeItem(atPath: path) }

		let queue = DatabaseQueue(databasePath: path)
		queue.runCreateStatements("""
		CREATE TABLE IF NOT EXISTS items (id TEXT PRIMARY KEY, value INTEGER NOT NULL);
		CREATE INDEX IF NOT EXISTS items_value_idx ON items (value);
		""")

		queue.runInTransactionSync { database in
			#expect(database.executeUpdate("INSERT INTO items (id, value) VALUES (?, ?);", withArgumentsIn: ["a", 10]))
			#expect(database.executeUpdate("INSERT INTO items (id, value) VALUES (?, ?);", withArgumentsIn: ["b", 25]))
		}

		let sum: Int = queue.runInDatabaseSyncResult { database in
			guard let rs = database.executeQuery("SELECT SUM(value) FROM items;", withArgumentsIn: []),
				  rs.next() else {
				return 0
			}
			defer { rs.close() }
			return Int(rs.longLongInt(forColumnIndex: 0))
		}

		#expect(sum == 35)
	}

	@Test func asyncTransactionsSerializeWrites() async {
		let path = makeTemporaryDatabasePath()
		defer { try? FileManager.default.removeItem(atPath: path) }

		let queue = DatabaseQueue(databasePath: path)
		queue.runCreateStatements("CREATE TABLE IF NOT EXISTS counters (id INTEGER PRIMARY KEY);")

		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			for index in 1...20 {
				queue.runInTransaction { database in
					#expect(database.executeUpdate("INSERT INTO counters (id) VALUES (?);", withArgumentsIn: [index]))
				}
			}
			queue.runInDatabase { _ in
				continuation.resume()
			}
		}

		let count: Int = queue.runInDatabaseSyncResult { database in
			guard let rs = database.executeQuery("SELECT COUNT(*) FROM counters;", withArgumentsIn: []),
				  rs.next() else {
				return 0
			}
			defer { rs.close() }
			return Int(rs.longLongInt(forColumnIndex: 0))
		}

		#expect(count == 20)
		await queue.vacuum()
	}

	@Test func sqliteIDListClauseFiltersStringsAndIntegers() {
		#expect(SQLiteIDList.clause(column: "id", strings: [String]()) == nil)
		#expect(SQLiteIDList.clause(column: "id", integers: [Int64]()) == nil)

		let path = makeTemporaryDatabasePath()
		defer { try? FileManager.default.removeItem(atPath: path) }

		let queue = DatabaseQueue(databasePath: path)
		queue.runCreateStatements("CREATE TABLE IF NOT EXISTS works (id TEXT PRIMARY KEY, num INTEGER NOT NULL);")
		queue.runInTransactionSync { database in
			#expect(database.executeUpdate("INSERT INTO works (id, num) VALUES (?, ?);", withArgumentsIn: ["w1", 1]))
			#expect(database.executeUpdate("INSERT INTO works (id, num) VALUES (?, ?);", withArgumentsIn: ["w2", 2]))
			#expect(database.executeUpdate("INSERT INTO works (id, num) VALUES (?, ?);", withArgumentsIn: ["w3", 3]))
		}

		let stringClause = SQLiteIDList.clause(column: "id", strings: ["w1", "w3"])
		#expect(stringClause != nil)
		if let stringClause {
			let matched: Int = queue.runInDatabaseSyncResult { database in
				guard let rs = database.executeQuery("SELECT COUNT(*) FROM works WHERE \(stringClause.sql);", withArgumentsIn: [stringClause.parameter]),
					  rs.next() else {
					return 0
				}
				defer { rs.close() }
				return Int(rs.longLongInt(forColumnIndex: 0))
			}
			#expect(matched == 2)
		}

		let intClause = SQLiteIDList.clause(column: "num", integers: [Int64(2), Int64(3)])
		#expect(intClause != nil)
		if let intClause {
			let matched: Int = queue.runInDatabaseSyncResult { database in
				guard let rs = database.executeQuery("SELECT COUNT(*) FROM works WHERE \(intClause.sql);", withArgumentsIn: [intClause.parameter]),
					  rs.next() else {
					return 0
				}
				defer { rs.close() }
				return Int(rs.longLongInt(forColumnIndex: 0))
			}
			#expect(matched == 2)
		}
	}

	@Test func foreignKeysPragmaEnablesCascadeDeletes() {
		let path = makeTemporaryDatabasePath()
		defer { try? FileManager.default.removeItem(atPath: path) }

		let queue = DatabaseQueue(databasePath: path)
		let fkEnabled: Int = queue.runInDatabaseSyncResult { database in
			guard let rs = database.executeQuery("PRAGMA foreign_keys;", withArgumentsIn: []),
			      rs.next() else {
				return 0
			}
			defer { rs.close() }
			return Int(rs.longLongInt(forColumnIndex: 0))
		}
		#expect(fkEnabled == 1)

		queue.runCreateStatements("""
		CREATE TABLE parents (id TEXT PRIMARY KEY);
		CREATE TABLE children (id TEXT PRIMARY KEY, parentID TEXT NOT NULL, FOREIGN KEY (parentID) REFERENCES parents(id) ON DELETE CASCADE);
		""")

		queue.runInTransactionSync { database in
			#expect(database.executeUpdate("INSERT INTO parents (id) VALUES (?);", withArgumentsIn: ["p1"]))
			#expect(database.executeUpdate("INSERT INTO children (id, parentID) VALUES (?, ?);", withArgumentsIn: ["c1", "p1"]))
			#expect(database.executeUpdate("DELETE FROM parents WHERE id = ?;", withArgumentsIn: ["p1"]))
		}

		let remainingChildren: Int = queue.runInDatabaseSyncResult { database in
			guard let rs = database.executeQuery("SELECT COUNT(*) FROM children;", withArgumentsIn: []),
			      rs.next() else {
				return -1
			}
			defer { rs.close() }
			return Int(rs.longLongInt(forColumnIndex: 0))
		}
		#expect(remainingChildren == 0)
	}

	@Test func cancellationTokenTransitionsToCancelled() {
		let token = SQLiteCancellationToken()
		#expect(!token.isCancelled)
		token.cancel()
		#expect(token.isCancelled)
	}

	@Test func withAttachedDatabaseAsyncReadsAndDetachesCleanly() async throws {
		let mainPath = makeTemporaryDatabasePath()
		let attachedPath = makeTemporaryDatabasePath()
		defer {
			try? FileManager.default.removeItem(atPath: mainPath)
			try? FileManager.default.removeItem(atPath: attachedPath)
		}

		let attachedQueue = DatabaseQueue(databasePath: attachedPath)
		attachedQueue.runCreateStatements("CREATE TABLE source_items (id TEXT PRIMARY KEY, count INTEGER NOT NULL);")
		attachedQueue.runInTransactionSync { database in
			#expect(database.executeUpdate("INSERT INTO source_items (id, count) VALUES (?, ?);", withArgumentsIn: ["x", 42]))
		}

		let mainQueue = DatabaseQueue(databasePath: mainPath)
		let total: Int = try await mainQueue.withAttachedDatabaseAsync(atPath: attachedPath, alias: "ext_async") { database in
			guard let rs = database.executeQuery("SELECT SUM(count) FROM ext_async.source_items;", withArgumentsIn: []),
			      rs.next() else {
				return 0
			}
			defer { rs.close() }
			return Int(rs.longLongInt(forColumnIndex: 0))
		}
		#expect(total == 42)

		// Verify the schema was detached on exit.
		let attachedSchemas: [String] = mainQueue.runInDatabaseSyncResult { database in
			var names = [String]()
			if let rs = database.executeQuery("PRAGMA database_list;", withArgumentsIn: []) {
				while rs.next() {
					if let name = rs.string(forColumn: "name") {
						names.append(name)
					}
				}
				rs.close()
			}
			return names
		}
		#expect(!attachedSchemas.contains("ext_async"))
	}

	@Test func withAttachedDatabaseAsyncDetachesAfterBodyError() async throws {
		struct SampleError: Error {}

		let mainPath = makeTemporaryDatabasePath()
		let attachedPath = makeTemporaryDatabasePath()
		defer {
			try? FileManager.default.removeItem(atPath: mainPath)
			try? FileManager.default.removeItem(atPath: attachedPath)
		}

		let attachedQueue = DatabaseQueue(databasePath: attachedPath)
		attachedQueue.runCreateStatements("CREATE TABLE items (id TEXT PRIMARY KEY);")

		let mainQueue = DatabaseQueue(databasePath: mainPath)
		await #expect(throws: SampleError.self) {
			let _: Void = try await mainQueue.withAttachedDatabaseAsync(atPath: attachedPath, alias: "ext_err") { _ in
				throw SampleError()
			}
		}

		let attachedSchemas: [String] = mainQueue.runInDatabaseSyncResult { database in
			var names = [String]()
			if let rs = database.executeQuery("PRAGMA database_list;", withArgumentsIn: []) {
				while rs.next() {
					if let name = rs.string(forColumn: "name") {
						names.append(name)
					}
				}
				rs.close()
			}
			return names
		}
		#expect(!attachedSchemas.contains("ext_err"))
	}

	@Test func throwingTransactionRollsBackOnError() {
		struct RollbackError: Error {}

		let path = makeTemporaryDatabasePath()
		defer { try? FileManager.default.removeItem(atPath: path) }

		let queue = DatabaseQueue(databasePath: path)
		queue.runCreateStatements("CREATE TABLE items (id TEXT PRIMARY KEY);")

		#expect(throws: RollbackError.self) {
			let _: Void = try queue.runInTransaction { database in
				#expect(database.executeUpdate("INSERT INTO items (id) VALUES (?);", withArgumentsIn: ["partial"]))
				throw RollbackError()
			}
		}

		let count: Int = queue.runInDatabaseSyncResult { database in
			guard let rs = database.executeQuery("SELECT COUNT(*) FROM items;", withArgumentsIn: []),
			      rs.next() else {
				return -1
			}
			defer { rs.close() }
			return Int(rs.longLongInt(forColumnIndex: 0))
		}
		#expect(count == 0)
	}

	@Test func throwingTransactionCommitsAndReturnsResult() throws {
		let path = makeTemporaryDatabasePath()
		defer { try? FileManager.default.removeItem(atPath: path) }

		let queue = DatabaseQueue(databasePath: path)
		queue.runCreateStatements("CREATE TABLE items (id TEXT PRIMARY KEY, value INTEGER NOT NULL);")

		let insertedSum: Int = try queue.runInTransaction { database in
			#expect(database.executeUpdate("INSERT INTO items (id, value) VALUES (?, ?);", withArgumentsIn: ["a", 7]))
			#expect(database.executeUpdate("INSERT INTO items (id, value) VALUES (?, ?);", withArgumentsIn: ["b", 13]))
			return 20
		}
		#expect(insertedSum == 20)

		let storedSum: Int = try awaitResult(queue)
		#expect(storedSum == 20)
	}

	private func awaitResult(_ queue: DatabaseQueue) throws -> Int {
		queue.runInDatabaseSyncResult { database in
			guard let rs = database.executeQuery("SELECT SUM(value) FROM items;", withArgumentsIn: []),
			      rs.next() else {
				return 0
			}
			defer { rs.close() }
			return Int(rs.longLongInt(forColumnIndex: 0))
		}
	}

	@Test func asyncDatabaseAndTransactionHelpersReturnAndRollback() async throws {
		struct AsyncRollbackError: Error {}

		let path = makeTemporaryDatabasePath()
		defer { try? FileManager.default.removeItem(atPath: path) }

		let queue = DatabaseQueue(databasePath: path)
		queue.runCreateStatements("CREATE TABLE items (id TEXT PRIMARY KEY, value INTEGER NOT NULL);")

		let inserted: Int = try await queue.runInTransactionAsync { database in
			#expect(database.executeUpdate("INSERT INTO items (id, value) VALUES (?, ?);", withArgumentsIn: ["k1", 11]))
			return 11
		}
		#expect(inserted == 11)

		await #expect(throws: AsyncRollbackError.self) {
			let _: Void = try await queue.runInTransactionAsync { database in
				#expect(database.executeUpdate("INSERT INTO items (id, value) VALUES (?, ?);", withArgumentsIn: ["k2", 99]))
				throw AsyncRollbackError()
			}
		}

		let total: Int = try await queue.runInDatabase { database in
			guard let rs = database.executeQuery("SELECT SUM(value) FROM items;", withArgumentsIn: []),
			      rs.next() else {
				return 0
			}
			defer { rs.close() }
			return Int(rs.longLongInt(forColumnIndex: 0))
		}
		#expect(total == 11)
	}

	@Test func failedTransactionCommitRollsBackAndAllowsSubsequentTransactions() {
		let path = makeTemporaryDatabasePath()
		defer { try? FileManager.default.removeItem(atPath: path) }

		let queue = DatabaseQueue(databasePath: path)
		queue.runCreateStatements("""
		CREATE TABLE parents (id TEXT PRIMARY KEY);
		CREATE TABLE children (id TEXT PRIMARY KEY, parentID TEXT NOT NULL, FOREIGN KEY (parentID) REFERENCES parents(id) DEFERRABLE INITIALLY DEFERRED);
		""")

		// Deferred foreign key violation passes INSERT and fails at COMMIT.
		queue.runInTransactionSync { database in
			#expect(database.executeUpdate("INSERT INTO children (id, parentID) VALUES (?, ?);", withArgumentsIn: ["c-orphan", "missing-parent"]))
		}

		// The failed commit must have rolled back so the connection is clean for the next transaction.
		queue.runInTransactionSync { database in
			#expect(database.executeUpdate("INSERT INTO parents (id) VALUES (?);", withArgumentsIn: ["p1"]))
			#expect(database.executeUpdate("INSERT INTO children (id, parentID) VALUES (?, ?);", withArgumentsIn: ["c-valid", "p1"]))
		}

		let childCount: Int = queue.runInDatabaseSyncResult { database in
			guard let rs = database.executeQuery("SELECT COUNT(*) FROM children;", withArgumentsIn: []),
			      rs.next() else {
				return -1
			}
			defer { rs.close() }
			return Int(rs.longLongInt(forColumnIndex: 0))
		}
		#expect(childCount == 1)
	}
}
