//
//  AppDefaultsStoreIsolationTests.swift
//  NetNewsWire-iOSTests
//
//  Characterization tests verifying that AppDefaults and
//  NectarAppGroupUserDefaults route reads and writes through their
//  injectable store without leaking into UserDefaults.standard.
//

import Foundation
import Testing
import AO3Kit
@testable import Nectar

@Suite(.serialized)
struct AppDefaultsStoreIsolationTests {

	@MainActor
	@Test func isolatedAppDefaultsDoesNotMutateStandardUserDefaults() {
		let sentinelKey = "AppDefaultsStoreIsolationTests.sentinel.\(UUID().uuidString)"
		let sentinelValue = "isolated-only-value"

		withIsolatedAppDefaults {
			AppDefaults.setString(for: sentinelKey, sentinelValue)
			#expect(AppDefaults.string(for: sentinelKey) == sentinelValue)
			#expect(UserDefaults.standard.string(forKey: sentinelKey) == nil)
		}

		#expect(AppDefaults.string(for: sentinelKey) == nil)
		#expect(UserDefaults.standard.string(forKey: sentinelKey) == nil)
	}

	@MainActor
	@Test func isolatedAppDefaultsIsolatesAppGroupStoreAndRegisteredDefaults() {
		let groupKey = "AppDefaultsStoreIsolationTests.group.\(UUID().uuidString)"

		withIsolatedAppDefaults {
			NectarAppGroupUserDefaults.store.set(true, forKey: groupKey)
			#expect(NectarAppGroupUserDefaults.store.bool(forKey: groupKey) == true)
			#expect(UserDefaults.standard.object(forKey: groupKey) == nil)

			// Registered defaults are populated on the fresh suite.
			#expect(AppDefaults.shared.readingStatsTrackingEnabled == true)
			#expect(AppDefaults.shared.hideReadFeeds == false)
			AppDefaults.shared.hideReadFeeds = true
			#expect(AppDefaults.shared.hideReadFeeds == true)
		}

		#expect(UserDefaults.standard.object(forKey: groupKey) == nil)
	}
}
