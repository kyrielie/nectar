//
//  DatabaseMaintenanceCoordinatorTests.swift
//  Nectar-iOSTests
//

import XCTest
import UIKit
@testable import Nectar

@MainActor
final class DatabaseMaintenanceCoordinatorTests: XCTestCase {

	private enum TestFailure: Error, Equatable {
		case aborted
	}

	func testWithMaintenanceAcquiresAndReleasesBackgroundTask() async {
		var beginCount = 0
		var endedIDs: [UIBackgroundTaskIdentifier] = []

		let coordinator = DatabaseMaintenanceCoordinator(
			beginBackgroundTask: { _, _ in
				beginCount += 1
				return UIBackgroundTaskIdentifier(rawValue: 100 + beginCount)
			},
			endBackgroundTask: { id in
				endedIDs.append(id)
			}
		)

		XCTAssertFalse(coordinator.isMaintenanceInProgress)

		let result = await coordinator.withMaintenance(kind: .compactAndVacuum, detail: "test") {
			XCTAssertTrue(coordinator.isMaintenanceInProgress)
			XCTAssertTrue(coordinator.isCompacting)
			XCTAssertEqual(beginCount, 1)
			XCTAssertTrue(endedIDs.isEmpty)
			return 7
		}

		XCTAssertEqual(result, 7)
		XCTAssertFalse(coordinator.isMaintenanceInProgress)
		XCTAssertFalse(coordinator.isCompacting)
		XCTAssertEqual(endedIDs, [UIBackgroundTaskIdentifier(rawValue: 101)])
	}

	func testThrowingWorkStillEndsOperationAndBackgroundTask() async {
		var endedCount = 0
		let coordinator = DatabaseMaintenanceCoordinator(
			beginBackgroundTask: { _, _ in UIBackgroundTaskIdentifier(rawValue: 42) },
			endBackgroundTask: { _ in endedCount += 1 }
		)

		do {
			_ = try await coordinator.withMaintenance(kind: .backupExport) {
				throw TestFailure.aborted
			}
			XCTFail("Expected TestFailure.aborted")
		} catch let error as TestFailure {
			XCTAssertEqual(error, .aborted)
		} catch {
			XCTFail("Unexpected error: \(error)")
		}

		XCTAssertFalse(coordinator.isMaintenanceInProgress)
		XCTAssertEqual(endedCount, 1)
	}

	func testCancelAllInvokesRegisteredHandlers() async {
		let coordinator = DatabaseMaintenanceCoordinator(
			beginBackgroundTask: { _, _ in UIBackgroundTaskIdentifier(rawValue: 7) },
			endBackgroundTask: { _ in }
		)
		let cancelled = LockedFlag()

		await coordinator.withMaintenance(
			kind: .ftsRebuild,
			onCancel: { cancelled.setTrue() },
			work: {
				coordinator.cancelAll()
			}
		)

		XCTAssertTrue(cancelled.value)
	}
}

private final class LockedFlag: @unchecked Sendable {
	private let lock = NSLock()
	private var flag = false

	func setTrue() {
		lock.lock()
		defer { lock.unlock() }
		flag = true
	}

	var value: Bool {
		lock.lock()
		defer { lock.unlock() }
		return flag
	}
}
