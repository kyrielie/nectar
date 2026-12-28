//
//  SettingsAvailabilityLabelTests.swift
//  NetNewsWire-iOSTests
//
//  Coverage for SettingsModel's Ambrosia LAN auto-download preference synchronization.
//

import Testing
import Account
@testable import Nectar

@Suite struct SettingsAvailabilityLabelTests {

	@MainActor
	@Test func ambrosiaLANAutoPrefetchReflectsCurrentPreference() {
		let original = AmbrosiaFeedPreferences.lanAutoPrefetchEnabled
		defer { AmbrosiaFeedPreferences.lanAutoPrefetchEnabled = original }

		AmbrosiaFeedPreferences.lanAutoPrefetchEnabled = false
		let model = SettingsModel()

		#expect(model.ambrosiaLANAutoPrefetchEnabled == false)

		AmbrosiaFeedPreferences.lanAutoPrefetchEnabled = true
		model.refresh()

		#expect(model.ambrosiaLANAutoPrefetchEnabled == true)
	}
}
