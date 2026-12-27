//
//  ReadingStatsSpeedGuardTests.swift
//  ReadingStatsTests
//

import Foundation
import Testing
@testable import ReadingStats

@Suite("ReadingStatsTotals wordsPerHour outlier guard")
struct ReadingStatsSpeedGuardTests {

	private func makeTotals(wordsRead: Int, secondsActive: Int) -> ReadingStatsTotals {
		ReadingStatsTotals(
			wordsRead: wordsRead,
			secondsActive: secondsActive,
			worksCompleted: 0,
			byFandom: [:],
			byTag: [:],
			byRelationship: [:],
			worksByFandom: [:],
			worksByTag: [:],
			worksByRelationship: [:]
		)
	}

	@Test("returns 0 when active duration is below 60 seconds")
	func shortSessionReturnsZero() {
		let totals = makeTotals(wordsRead: 2_500, secondsActive: 45)
		#expect(totals.wordsPerHour == 0)
	}

	@Test("passes through plausible reading speeds unchanged")
	func plausibleSpeedPassesThrough() {
		let totals = makeTotals(wordsRead: 15_000, secondsActive: 3_600)
		#expect(totals.wordsPerHour == 15_000)
	}

	@Test("clamps extreme skim spikes to 60,000 words per hour")
	func clampsUpperOutlier() {
		let totals = makeTotals(wordsRead: 50_000, secondsActive: 120)
		#expect(totals.wordsPerHour == ReadingStatsTotals.maximumPlausibleWordsPerHour)
	}

	@Test("clamps ultra-slow active totals to 3,000 words per hour")
	func clampsLowerOutlier() {
		let totals = makeTotals(wordsRead: 100, secondsActive: 3_600)
		#expect(totals.wordsPerHour == ReadingStatsTotals.minimumPlausibleWordsPerHour)
	}
}
