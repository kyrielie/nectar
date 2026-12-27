//
//  AccentColorTableViewControllerSelectionTests.swift
//  NetNewsWire-iOSTests
//
//  Regression coverage for AppearanceSettingsModel selection and external
//  notification synchronization.
//

import Testing
@testable import Nectar
import AppChrome

@Suite struct AccentColorTableViewControllerSelectionTests {

	@MainActor
	@Test func selectingAMoodPinUpdatesSurfaceAndHarmonyInAppDefaults() {
		defer { AppDefaults.shared.resetAppearanceToDefaults() }

		let model = AppearanceSettingsModel()
		let twilight = OKLCHColorEngine.moodPins.first { $0.id == "twilight" }!
		model.applyMoodPin(twilight)

		#expect(AppDefaults.shared.surfaceSeedHue == twilight.hue)
		#expect(AppDefaults.shared.surfaceTintStrength == twilight.tint)
		#expect(AppDefaults.shared.accentMode == .harmony)
		#expect(AppDefaults.shared.accentHarmony == twilight.harmony)
		#expect(model.activeMoodPin?.id == "twilight")
	}

	@MainActor
	@Test func selectingCustomAccentHexLandsOnCustomModeAndPersists() {
		defer { AppDefaults.shared.resetAppearanceToDefaults() }

		let model = AppearanceSettingsModel()

		model.selectCustomHex("#2F6690")
		#expect(AppDefaults.shared.accentMode == .custom)
		#expect(AppDefaults.shared.customAccentHex == "#2F6690")
		#expect(model.accentMode == .custom)

		model.selectHarmony(.complementary)
		#expect(AppDefaults.shared.accentMode == .harmony)
		#expect(AppDefaults.shared.accentHarmony == .complementary)
	}

	@MainActor
	@Test func externalAppearanceNotificationUpdatesModel() {
		defer { AppDefaults.shared.resetAppearanceToDefaults() }

		let model = AppearanceSettingsModel()
		let sage = OKLCHColorEngine.moodPins.first { $0.id == "sage" }!
		AppDefaults.shared.applyMoodPin(sage)

		#expect(model.surfaceSeedHue == sage.hue)
		#expect(model.surfaceTintStrength == sage.tint)
		#expect(model.accentHarmony == sage.harmony)
	}
}
