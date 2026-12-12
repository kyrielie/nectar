//
//  SQLiteFileMaintenanceTests.swift
//  RSDatabaseTests
//

import XCTest
import SQLite3
import RSDatabaseObjC
@testable import RSDatabase

final class SQLiteFileMaintenanceTests: XCTestCase {

	func testCorruptionErrorCodeMasksExtendedBits() {
		XCTAssertTrue(SQLiteFileMaintenance.isCorruptionErrorCode(SQLITE_CORRUPT))
		XCTAssertTrue(SQLiteFileMaintenance.isCorruptionErrorCode(SQLITE_NOTADB))
		// Extended corruption error (SQLITE_CORRUPT_VTAB = 267 = SQLITE_CORRUPT | (1 << 8))
		XCTAssertTrue(SQLiteFileMaintenance.isCorruptionErrorCode(SQLITE_CORRUPT | (1 << 8)))
		XCTAssertFalse(SQLiteFileMaintenance.isCorruptionErrorCode(SQLITE_OK))
		XCTAssertFalse(SQLiteFileMaintenance.isCorruptionErrorCode(SQLITE_BUSY))
	}

	func testTotalFileSizeAndRemoveSidecars() throws {
		let tempDir = FileManager.default.temporaryDirectory
			.appendingPathComponent("SQLiteFileMaintenanceTests-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let baseURL = tempDir.appendingPathComponent("test.sqlite3")
		let walURL = URL(fileURLWithPath: baseURL.path + "-wal")
		let shmURL = URL(fileURLWithPath: baseURL.path + "-shm")

		try Data(repeating: 1, count: 100).write(to: baseURL)
		try Data(repeating: 2, count: 50).write(to: walURL)
		try Data(repeating: 3, count: 25).write(to: shmURL)

		XCTAssertEqual(SQLiteFileMaintenance.totalFileSize(baseFileURL: baseURL), 175)

		SQLiteFileMaintenance.removeDatabaseAndSidecars(at: baseURL)
		XCTAssertEqual(SQLiteFileMaintenance.totalFileSize(baseFileURL: baseURL), 0)
		XCTAssertFalse(FileManager.default.fileExists(atPath: baseURL.path))
		XCTAssertFalse(FileManager.default.fileExists(atPath: walURL.path))
		XCTAssertFalse(FileManager.default.fileExists(atPath: shmURL.path))
	}

	func testCheckpointAndVacuumOnTemporaryDatabase() throws {
		let tempDir = FileManager.default.temporaryDirectory
			.appendingPathComponent("SQLiteFileMaintenanceVacuum-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let dbURL = tempDir.appendingPathComponent("vacuum.sqlite3")
		let database = FMDatabase.openAndSetUpDatabase(path: dbURL.path)
		defer { database.close() }

		XCTAssertTrue(database.executeStatements("CREATE TABLE items (id INTEGER PRIMARY KEY, body TEXT);"))
		XCTAssertTrue(database.executeStatements("INSERT INTO items (body) VALUES ('hello');"))

		SQLiteFileMaintenance.checkpointAndVacuum(database)
		XCTAssertGreaterThan(SQLiteFileMaintenance.totalFileSize(baseFileURL: dbURL), 0)
	}
}
