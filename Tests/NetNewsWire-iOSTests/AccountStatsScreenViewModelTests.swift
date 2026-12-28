//
//  AccountStatsScreenViewModelTests.swift
//  NetNewsWire-iOSTests
//

import XCTest
import ArticlesDatabase
@testable import Nectar

final class AccountStatsScreenViewModelTests: XCTestCase {

	func testAggregateBreakdownSumsAccountsAndFTSStatus() {
		let b1 = StorageBreakdown(
			totalStoredTextBytes: 1_000,
			pendingUpdateBytes: 100,
			largeWorksOver1MBCount: 1,
			largeWorksOver1MBBytes: 1_500_000,
			readUnprotectedWorksWithTextCount: 2,
			readUnprotectedWorksWithTextBytes: 400,
			orphanedWorksCount: 3,
			orphanedWorksWithTextCount: 1,
			orphanedWorksWithTextBytes: 200,
			archivedRevisionsBytes: 300,
			unprotectedRevisionsCount: 2,
			unprotectedRevisionsBytes: 250
		)
		let b2 = StorageBreakdown(
			totalStoredTextBytes: 2_000,
			pendingUpdateBytes: 50,
			largeWorksOver1MBCount: 2,
			largeWorksOver1MBBytes: 2_500_000,
			readUnprotectedWorksWithTextCount: 1,
			readUnprotectedWorksWithTextBytes: 100,
			orphanedWorksCount: 1,
			orphanedWorksWithTextCount: 1,
			orphanedWorksWithTextBytes: 150,
			archivedRevisionsBytes: 100,
			unprotectedRevisionsCount: 1,
			unprotectedRevisionsBytes: 50
		)
		let fts1 = FTSIndexStatus(isTablePresent: true, indexedWorkCount: 10, totalWorkCount: 20, approximateIndexSizeBytes: 500)
		let fts2 = FTSIndexStatus(isTablePresent: true, indexedWorkCount: 5, totalWorkCount: 5, approximateIndexSizeBytes: 250)

		let result = AccountStatsScreenViewModel.aggregateBreakdown([
			(b1, 1_024, fts1),
			(b2, 2_048, fts2)
		])

		XCTAssertEqual(result.breakdown.totalStoredTextBytes, 3_000)
		XCTAssertEqual(result.breakdown.pendingUpdateBytes, 150)
		XCTAssertEqual(result.breakdown.largeWorksOver1MBCount, 3)
		XCTAssertEqual(result.breakdown.orphanedWorksCount, 4)
		XCTAssertEqual(result.breakdown.unprotectedRevisionsCount, 3)
		XCTAssertEqual(result.reclaimableBytes, 3_072)
		XCTAssertEqual(result.ftsIndexedCount, 15)
		XCTAssertEqual(result.ftsTotalCount, 25)
		XCTAssertEqual(result.approximateFTSBytes, 750)
	}

	func testComputeMetadataAndOtherDBsBytesClampsAtZeroAndRespectsFTSToggle() {
		let breakdown = StorageBreakdown(
			totalStoredTextBytes: 5_000,
			pendingUpdateBytes: 0,
			largeWorksOver1MBCount: 0,
			largeWorksOver1MBBytes: 0,
			readUnprotectedWorksWithTextCount: 0,
			readUnprotectedWorksWithTextBytes: 0,
			orphanedWorksCount: 0,
			orphanedWorksWithTextCount: 0,
			orphanedWorksWithTextBytes: 0,
			archivedRevisionsBytes: 1_000,
			unprotectedRevisionsCount: 0,
			unprotectedRevisionsBytes: 0
		)

		let withFTS = AccountStatsScreenViewModel.computeMetadataAndOtherDBsBytes(
			totalDatabaseBytes: 10_000,
			breakdown: breakdown,
			reclaimableBytes: 500,
			isFTSEnabled: true,
			approximateFTSBytes: 1_500
		)
		XCTAssertEqual(withFTS, 2_000)

		let withoutFTS = AccountStatsScreenViewModel.computeMetadataAndOtherDBsBytes(
			totalDatabaseBytes: 10_000,
			breakdown: breakdown,
			reclaimableBytes: 500,
			isFTSEnabled: false,
			approximateFTSBytes: 1_500
		)
		XCTAssertEqual(withoutFTS, 3_500)

		let clamped = AccountStatsScreenViewModel.computeMetadataAndOtherDBsBytes(
			totalDatabaseBytes: 1_000,
			breakdown: breakdown,
			reclaimableBytes: 500,
			isFTSEnabled: true,
			approximateFTSBytes: 1_500
		)
		XCTAssertEqual(clamped, 0)
	}
}
