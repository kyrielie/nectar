//
//  SidebarExportCoordinatorTests.swift
//  NetNewsWire-iOSTests
//

import XCTest
@testable import Nectar

@MainActor
final class SidebarExportCoordinatorTests: XCTestCase {

	func testSanitizedFilenameStripsSpacesAndAppendsExtension() {
		XCTAssertEqual(
			SidebarExportCoordinator.sanitizedFilename(nameForDisplay: " My Reading Shelf ", fileExtension: "csv"),
			"Articles-MyReadingShelf.csv"
		)
		XCTAssertEqual(
			SidebarExportCoordinator.sanitizedFilename(nameForDisplay: "Favorites", fileExtension: "sqlite"),
			"Articles-Favorites.sqlite"
		)
	}

	func testCleanupPendingExportURLDeletesTempFileAndClearsState() throws {
		let coordinator = SidebarExportCoordinator()
		let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent("test-export-\(UUID().uuidString).csv")
		try "id,title\n".write(to: tempFile, atomically: true, encoding: .utf8)
		XCTAssertTrue(FileManager.default.fileExists(atPath: tempFile.path))

		coordinator.registerPendingExportURLForTesting(tempFile)
		XCTAssertEqual(coordinator.pendingExportCleanupURL, tempFile)

		coordinator.cleanupPendingExportURL()
		XCTAssertNil(coordinator.pendingExportCleanupURL)
		XCTAssertFalse(FileManager.default.fileExists(atPath: tempFile.path))
	}
}
