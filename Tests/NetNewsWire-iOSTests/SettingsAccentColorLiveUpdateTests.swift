//
//  SettingsAccentColorLiveUpdateTests.swift
//  NetNewsWire-iOSTests
//
//  Regression coverage for SettingsModel's live appearance summary tracking.
//

import Testing
@testable import Nectar
import AppChrome

@Suite struct SettingsAccentColorLiveUpdateTests {

	@MainActor
	@Test func appearanceDescriptionReflectsAppliedMoodPinAfterChange() {
		defer { AppDefaults.shared.resetAppearanceToDefaults() }

		let model = SettingsModel()
		let sage = OKLCHColorEngine.moodPins.first { $0.id == "sage" }!
		AppDefaults.shared.applyMoodPin(sage)

		#expect(model.appearanceDescription == "Sage")
	}

	@MainActor
	@Test func appearanceDescriptionIsPopulatedOnInitialAppearanceNotJustOnChange() {
		defer { AppDefaults.shared.resetAppearanceToDefaults() }

		let noirTeal = OKLCHColorEngine.moodPins.first { $0.id == "noir-teal" }!
		AppDefaults.shared.applyMoodPin(noirTeal)
		let model = SettingsModel()

		#expect(model.appearanceDescription == "Noir Teal")
	}
}
