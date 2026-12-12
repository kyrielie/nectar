//
//  ReadingStatsProgressCapTests.swift
//  NetNewsWire-iOSTests
//
//  Verifies that AppDefaults.readingStatsProgressByBookKey caps its persisted
//  entry count and prioritizes incomplete works over completed works when trimming.
//

import Testing
@testable import Nectar

@Suite(.serialized)
struct ReadingStatsProgressCapTests {

	@MainActor
	@Test func trimmedProgressByBookKeyCapsSizeAndPrioritizesIncompleteWorks() {
		var progress: [String: Double] = [:]
		for index in 1...10 {
			progress["ao3-work:complete-\(index)"] = 1.0
		}
		progress["ao3-work:wip-1"] = 0.25
		progress["ao3-work:wip-2"] = 0.75

		let trimmed = AppDefaults.trimmedProgressByBookKey(progress, limit: 5)
		#expect(trimmed.count == 5)
		#expect(trimmed["ao3-work:wip-1"] == 0.25)
		#expect(trimmed["ao3-work:wip-2"] == 0.75)
	}

	@MainActor
	@Test func persistedReadingStatsProgressRespectsMaxTrackedLimit() {
		withIsolatedAppDefaults {
			var progress: [String: Double] = [:]
			for index in 1...(AppDefaults.maxTrackedProgressBooks + 50) {
				progress["ao3-work:\(index)"] = 1.0
			}
			progress["ao3-work:active"] = 0.4

			AppDefaults.shared.readingStatsProgressByBookKey = progress
			let stored = AppDefaults.shared.readingStatsProgressByBookKey

			#expect(stored.count == AppDefaults.maxTrackedProgressBooks)
			#expect(stored["ao3-work:active"] == 0.4)
		}
	}
}
