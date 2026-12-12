//
//  ReadingGoalMathTests.swift
//  ReadingStatsTests
//

import XCTest
@testable import ReadingStats

final class ReadingGoalMathTests: XCTestCase {

	func testZeroAndNegativeTargetReturnZero() {
		XCTAssertEqual(ReadingGoalMath.progress(completed: 5, target: 0), 0.0)
		XCTAssertEqual(ReadingGoalMath.percentage(completed: 5, target: 0), 0)
		XCTAssertEqual(ReadingGoalMath.progress(completed: 5, target: -10), 0.0)
		XCTAssertEqual(ReadingGoalMath.percentage(completed: 5, target: -10), 0)
	}

	func testPartialAndClampedProgress() {
		XCTAssertEqual(ReadingGoalMath.progress(completed: 5, target: 10), 0.5, accuracy: 0.0001)
		XCTAssertEqual(ReadingGoalMath.percentage(completed: 5, target: 10), 50)
		XCTAssertEqual(ReadingGoalMath.progress(completed: 15, target: 10), 1.0, accuracy: 0.0001)
		XCTAssertEqual(ReadingGoalMath.percentage(completed: 15, target: 10), 100)
		XCTAssertEqual(ReadingGoalMath.progress(completed: -2, target: 10), 0.0, accuracy: 0.0001)
		XCTAssertEqual(ReadingGoalMath.percentage(completed: -2, target: 10), 0)
	}

	func testWordsPerHourFiltersOutliersAndClampsAggregateBounds() {
		let samples: [(words: Int, durationSeconds: TimeInterval)] = [
			(words: 5_000, durationSeconds: 1_200),
			(words: 100_000, durationSeconds: 10),
			(words: 90_000, durationSeconds: 1_800),
			(words: 10, durationSeconds: 3_600)
		]
		XCTAssertEqual(ReadingGoalMath.wordsPerHour(from: samples), 15_000, accuracy: 0.1)

		let fast = ReadingGoalMath.wordsPerHour(from: [(words: 50_000, durationSeconds: 3_600)])
		XCTAssertEqual(fast, ReadingGoalMath.maxAggregateWPH, accuracy: 0.1)

		let slow = ReadingGoalMath.wordsPerHour(from: [(words: 4_000, durationSeconds: 3_600)])
		XCTAssertEqual(slow, ReadingGoalMath.minAggregateWPH, accuracy: 0.1)

		XCTAssertEqual(ReadingGoalMath.wordsPerHour(from: [(words: 500, durationSeconds: 15)]), 0)
	}

	func testPaceDeltaMidYear() throws {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
		let components = DateComponents(year: 2026, month: 7, day: 2)
		let midYear = try XCTUnwrap(calendar.date(from: components))

		// Day 183 of 365 is ~50.14% -> expected ~10 of 20 works
		XCTAssertEqual(ReadingGoalMath.paceDelta(completed: 12, target: 20, on: midYear, calendar: calendar), 2)
		XCTAssertEqual(ReadingGoalMath.paceDelta(completed: 8, target: 20, on: midYear, calendar: calendar), -2)
		XCTAssertEqual(ReadingGoalMath.paceDelta(completed: 5, target: 0, on: midYear, calendar: calendar), 0)
	}
}
