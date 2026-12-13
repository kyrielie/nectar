//
//  ErrorLogDatabaseTests.swift
//  ErrorLog
//
//  Created by Brent Simmons on 3/12/26.
//

import Testing
import Foundation
@testable import ErrorLog

@Suite struct ErrorLogDatabaseTests {

	private func temporaryDatabasePath() -> String {
		let tempDir = NSTemporaryDirectory()
		let filename = "ErrorLogTests-\(UUID().uuidString).db"
		return (tempDir as NSString).appendingPathComponent(filename)
	}

	private func deleteDatabaseFiles(at path: String) {
		for suffix in ["", "-wal", "-shm"] {
			try? FileManager.default.removeItem(atPath: path + suffix)
		}
	}

	@Test func addAndRetrieveEntry() async {
		let path = temporaryDatabasePath()
		defer { deleteDatabaseFiles(at: path) }

		let database = ErrorLogDatabase(databasePath: path)
		await database.addEntry(sourceName: "TestAccount", sourceID: 1, operation: "Refreshing", fileName: "Account/TestFile.swift", functionName: "testFunction()", lineNumber: 42, errorMessage: "Something went wrong")

		let entries = await database.allEntries()
		#expect(entries.count == 1)

		let entry = entries[0]
		#expect(entry.sourceName == "TestAccount")
		#expect(entry.sourceID == 1)
		#expect(entry.operation == "Refreshing")
		#expect(entry.fileName == "Account/TestFile.swift")
		#expect(entry.functionName == "testFunction()")
		#expect(entry.lineNumber == 42)
		#expect(entry.errorMessage == "Something went wrong")
		#expect(entry.id > 0)
	}

	@Test func entriesReturnedInInsertionOrder() async {
		let path = temporaryDatabasePath()
		defer { deleteDatabaseFiles(at: path) }

		let database = ErrorLogDatabase(databasePath: path)
		await database.addEntry(sourceName: "First", sourceID: 1, operation: "Refreshing", fileName: "Account/A.swift", functionName: "refresh()", lineNumber: 10, errorMessage: "Error 1")
		await database.addEntry(sourceName: "Second", sourceID: 2, operation: "Syncing", fileName: "Account/B.swift", functionName: "sync()", lineNumber: 20, errorMessage: "Error 2")
		await database.addEntry(sourceName: "Third", sourceID: 3, operation: "Downloading feed", fileName: "Account/C.swift", functionName: "download()", lineNumber: 30, errorMessage: "Error 3")

		let entries = await database.allEntries()
		#expect(entries.count == 3)
		#expect(entries[0].sourceName == "First")
		#expect(entries[1].sourceName == "Second")
		#expect(entries[2].sourceName == "Third")
		#expect(entries[0].id < entries[1].id)
		#expect(entries[1].id < entries[2].id)
	}

	@Test func pruneOnInit() async {
		let path = temporaryDatabasePath()
		defer { deleteDatabaseFiles(at: path) }

		let database = ErrorLogDatabase(databasePath: path)
		for i in 1...210 {
			await database.addEntry(sourceName: "Account", sourceID: 1, operation: "Refreshing", fileName: "Account/Test.swift", functionName: "refresh()", lineNumber: i, errorMessage: "Error \(i)")
		}

		let entriesBeforePrune = await database.allEntries()
		#expect(entriesBeforePrune.count == 210)

		// Creating a new database at the same path triggers pruning on init.
		let database2 = ErrorLogDatabase(databasePath: path)
		let entriesAfterPrune = await database2.allEntries()
		#expect(entriesAfterPrune.count == 200)

		// Oldest entries should have been removed; newest should remain.
		#expect(entriesAfterPrune[0].errorMessage == "Error 11")
		#expect(entriesAfterPrune[199].errorMessage == "Error 210")
	}

	@Test func postHelperRecordsErrorsAndSkipsCancellations() async {
		final class NotificationBox: @unchecked Sendable {
			private let lock = NSLock()
			private var received: [(sourceName: String, sourceID: Int, operation: String, errorMessage: String)] = []

			func append(_ notification: Notification) {
				guard let sourceName = notification.userInfo?[ErrorLogUserInfoKey.sourceName] as? String,
					  let sourceID = notification.userInfo?[ErrorLogUserInfoKey.sourceID] as? Int,
					  let operation = notification.userInfo?[ErrorLogUserInfoKey.operation] as? String,
					  let errorMessage = notification.userInfo?[ErrorLogUserInfoKey.errorMessage] as? String else {
					return
				}
				lock.lock()
				received.append((sourceName, sourceID, operation, errorMessage))
				lock.unlock()
			}

			func snapshot() -> [(sourceName: String, sourceID: Int, operation: String, errorMessage: String)] {
				lock.lock()
				defer { lock.unlock() }
				return received
			}
		}

		let uniqueOp = "Write-\(UUID().uuidString)"
		let box = NotificationBox()
		let token = NotificationCenter.default.addObserver(forName: .appDidEncounterError, object: nil, queue: nil) { note in
			if (note.userInfo?[ErrorLogUserInfoKey.operation] as? String) == uniqueOp {
				box.append(note)
			}
		}
		defer { NotificationCenter.default.removeObserver(token) }

		#expect(ErrorLogNotification.isCancellation(CancellationError()))
		#expect(ErrorLogNotification.isCancellation(URLError(.cancelled)))
		#expect(!ErrorLogNotification.isCancellation(URLError(.timedOut)))

		ErrorLogNotification.post(sourceName: "Database", sourceID: .database, operation: uniqueOp, error: CancellationError())
		ErrorLogNotification.post(sourceName: "Database", sourceID: .database, operation: uniqueOp, error: URLError(.cancelled))
		ErrorLogNotification.post(sourceName: "Database", sourceID: .database, operation: uniqueOp, errorMessage: "Disk full")

		let posted = box.snapshot()
		#expect(posted.count == 1)
		#expect(posted.first?.sourceID == ErrorLogSourceID.database.rawValue)
		#expect(posted.first?.sourceName == "Database")
		#expect(posted.first?.errorMessage == "Disk full")
	}
}
