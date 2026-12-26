//
//  SettingsAvailabilityLabelTests.swift
//  NetNewsWire-iOSTests
//
//  Coverage for SettingsModel's Ambrosia feed mode preference synchronization.
//

import Testing
import Account
@testable import Nectar

@Suite struct SettingsAvailabilityLabelTests {

	@MainActor
	@Test func ambrosiaFeedModeTextReflectsCurrentPreference() {
		defer { AmbrosiaFeedPreferences.feedMode = .summary }

		AmbrosiaFeedPreferences.feedMode = .full
		let model = SettingsModel()

		#expect(model.ambrosiaFeedModeText == "Full Text")

		AmbrosiaFeedPreferences.feedMode = .summary
		model.refresh()

		#expect(model.ambrosiaFeedModeText == "Summary (On-Demand)")
	}
}
