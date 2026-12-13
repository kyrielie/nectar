//
//  AutomaticBackupCoordinatorTests.swift
//  BackupRestoreTests
//

import XCTest
@testable import BackupRestore

final class AutomaticBackupCoordinatorTests: XCTestCase {
	func testKeepLast5Pruning() {
		let files = (1...8).map { String(format: "Nectar-AutoBackup-2026-12-%02d.zip", $0) }
		let pruned = AutomaticBackupCoordinator.filesToPrune(existingFilenames: files, mode: .keepLast5)
		XCTAssertEqual(pruned.count, 3)
		XCTAssertEqual(pruned, [
			"Nectar-AutoBackup-2026-12-03.zip",
			"Nectar-AutoBackup-2026-12-02.zip",
			"Nectar-AutoBackup-2026-12-01.zip"
		])
	}

	func testTimeMachinePruningKeeps7DailyAnd4Weekly() {
		// 14 consecutive days + 4 older weekly snapshots
		var files: [String] = []
		let formatter = DateFormatter()
		formatter.calendar = Calendar(identifier: .gregorian)
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.timeZone = TimeZone(secondsFromGMT: 0)
		formatter.dateFormat = "yyyy-MM-dd"

		let base = formatter.date(from: "2026-12-12")!
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = TimeZone(secondsFromGMT: 0)!

		for offset in 0..<45 {
			let d = calendar.date(byAdding: .day, value: -offset, to: base)!
			files.append("Nectar-AutoBackup-\(formatter.string(from: d)).zip")
		}

		let pruned = AutomaticBackupCoordinator.filesToPrune(existingFilenames: files, mode: .timeMachine, referenceDate: base)
		XCTAssertEqual(files.count - pruned.count, 11) // 7 daily + 4 weekly
	}

	func testIsDueRespectsSchedule() {
		let now = Date()
		XCTAssertTrue(AutomaticBackupCoordinator.isDue(lastBackupDate: nil, schedule: .daily, now: now))
		XCTAssertFalse(AutomaticBackupCoordinator.isDue(lastBackupDate: now.addingTimeInterval(-3600), schedule: .daily, now: now))
		XCTAssertTrue(AutomaticBackupCoordinator.isDue(lastBackupDate: now.addingTimeInterval(-90_000), schedule: .daily, now: now))
	}
}
