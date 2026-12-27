//
//  SurfacePaletteAssetsResolutionTests.swift
//  NetNewsWire-iOSTests
//
//  App-side coverage for SurfacePalette: the Assets.Colors accessors that
//  resolve a palette's HexSet live through AppDefaults.shared.surfaceTint.
//  The pure HexSet tests (.default has no set, every non-default case is
//  complete and parseable, new cases are distinct) live in
//  Modules/AppChrome/Tests/AppChromeTests/SurfacePaletteHexSetTests.swift.
//

import Testing
import UIKit
@testable import Nectar
@testable import HexColor
import AppChrome

@Suite struct SurfacePaletteAssetsResolutionTests {

	// MARK: - Assets.Colors accessors resolve the new cases live

	@MainActor
	@Test func listBackgroundAccessorResolvesSepiaLiveWithoutRestart() {
		let previousHue = AppDefaults.shared.surfaceSeedHue
		let previousTint = AppDefaults.shared.surfaceTintStrength
		defer {
			AppDefaults.shared.surfaceSeedHue = previousHue
			AppDefaults.shared.surfaceTintStrength = previousTint
		}

		AppDefaults.shared.surfaceSeedHue = 78
		AppDefaults.shared.surfaceTintStrength = 46
		let lightTraits = UITraitCollection(userInterfaceStyle: .light)
		let resolved = Assets.Colors.listBackground(for: lightTraits)
		let expectedHex = OKLCHColorEngine.deriveSurface(hue: 78, tintStrength: 46, isDark: false).list
		let expected = UIColor(cssHex: expectedHex)!
		#expect(resolved.cssHexString == expected.cssHexString)
	}

	@MainActor
	@Test func settingsCellBackgroundAccessorDiffersBetweenForestAndBerry() {
		let previousHue = AppDefaults.shared.surfaceSeedHue
		let previousTint = AppDefaults.shared.surfaceTintStrength
		defer {
			AppDefaults.shared.surfaceSeedHue = previousHue
			AppDefaults.shared.surfaceTintStrength = previousTint
		}
		let lightTraits = UITraitCollection(userInterfaceStyle: .light)

		AppDefaults.shared.surfaceSeedHue = 148
		AppDefaults.shared.surfaceTintStrength = 42
		let forestBackground = Assets.Colors.settingsCellBackground(for: lightTraits)

		AppDefaults.shared.surfaceSeedHue = 348
		AppDefaults.shared.surfaceTintStrength = 44
		let berryBackground = Assets.Colors.settingsCellBackground(for: lightTraits)

		#expect(forestBackground.cssHexString != berryBackground.cssHexString)
	}
}
