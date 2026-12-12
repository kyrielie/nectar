//
//  PerformanceSignpostsTests.swift
//  RSCoreTests
//

import XCTest
@testable import RSCore

final class PerformanceSignpostsTests: XCTestCase {

	private enum SampleError: Error, Equatable {
		case failed
	}

	func testMeasureReturnsClosureResult() {
		let value = PerformanceSignposts.measure("testMeasure") {
			21 * 2
		}
		XCTAssertEqual(value, 42)
	}

	func testMeasureRethrowsError() {
		XCTAssertThrowsError(try PerformanceSignposts.measure("testMeasureThrows") {
			throw SampleError.failed
		}) { error in
			XCTAssertEqual(error as? SampleError, .failed)
		}
	}

	func testBeginEndAndEventDoNotTrap() {
		let state = PerformanceSignposts.begin("testInterval")
		PerformanceSignposts.event("testEvent")
		PerformanceSignposts.end("testInterval", state)
	}
}
