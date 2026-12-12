//
//  CacheRegistryTests.swift
//  RSCoreTests
//

import XCTest
@testable import RSCore

@MainActor
final class CacheRegistryTests: XCTestCase {

	func testRegisterAndDispatchMemoryPressureLevels() async {
		let registry = CacheRegistry(observeSystemEvents: false)
		var receivedLevels: [CacheRegistry.MemoryPressureLevel] = []

		let token = registry.register(name: "test-cache") { level in
			receivedLevels.append(level)
		}
		XCTAssertEqual(registry.registeredCount, 1)

		await registry.handleMemoryPressure(.warning)
		await registry.handleMemoryPressure(.critical)

		XCTAssertEqual(receivedLevels, [.warning, .critical])

		registry.unregister(token)
		XCTAssertEqual(registry.registeredCount, 0)

		await registry.handleMemoryPressure(.critical)
		XCTAssertEqual(receivedLevels, [.warning, .critical])
	}

	func testMultipleHandlersAllReceiveNotification() async {
		let registry = CacheRegistry(observeSystemEvents: false)
		var countA = 0
		var countB = 0

		let tokenA = registry.register(name: "cache-a") { _ in countA += 1 }
		let tokenB = registry.register(name: "cache-b") { _ in countB += 1 }
		defer {
			registry.unregister(tokenA)
			registry.unregister(tokenB)
		}

		await registry.handleMemoryPressure(.warning)

		XCTAssertEqual(countA, 1)
		XCTAssertEqual(countB, 1)
	}
}
