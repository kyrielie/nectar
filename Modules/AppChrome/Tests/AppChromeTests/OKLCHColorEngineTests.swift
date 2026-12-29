import Testing
@testable import AppChrome

@Suite struct OKLCHColorEngineTests {

	@Test func allMoodPinsAndHarmoniesMeetWCAGContrastInLightAndDark() {
		#expect(OKLCHColorEngine.moodPins.count == 8)

		for pin in OKLCHColorEngine.moodPins {
			for harmony in AccentHarmony.allCases {
				for isDark in [false, true] {
					let surface = OKLCHColorEngine.deriveSurface(
						hue: pin.hue,
						tintStrength: pin.tint,
						harmony: harmony,
						accentMode: .harmony,
						customAccentHex: OKLCHColorEngine.defaultCustomAccentHex,
						isDark: isDark
					)
					let ratio = OKLCHColorEngine.wcagContrastRatio(surface.accent, surface.card)
					#expect(
						ratio >= 4.5,
						"Pin \(pin.id) harmony \(harmony) isDark=\(isDark) contrast \(ratio) below 4.5"
					)
				}
			}
		}
	}

	@Test func customAccentAdaptsExtremeColorsForLightAndDarkSurfaces() {
		let extremes = ["#FFFF00", "#111111", "#FFFFFF", "#FF3B30", "#086AEE"]
		for hex in extremes {
			for isDark in [false, true] {
				let surface = OKLCHColorEngine.deriveSurface(
					hue: 235,
					tintStrength: 36,
					harmony: .matched,
					accentMode: .custom,
					customAccentHex: hex,
					isDark: isDark
				)
				let ratio = OKLCHColorEngine.wcagContrastRatio(surface.accent, surface.card)
				#expect(
					ratio >= 4.5,
					"Custom hex \(hex) isDark=\(isDark) adapted contrast \(ratio) below 4.5"
				)
			}
		}
	}

	@Test func polarWheelRoundTripAndPinMatching() {
		for pin in OKLCHColorEngine.moodPins {
			let polar = OKLCHColorEngine.wheelToPolar(hue: pin.hue, tintStrength: pin.tint, radius: 100)
			let back = OKLCHColorEngine.polarToWheel(dx: polar.dx, dy: polar.dy, radius: 100)
			let matched = OKLCHColorEngine.matchingPin(hue: back.hue, tintStrength: back.tintStrength, harmony: pin.harmony)
			#expect(matched?.id == pin.id)
		}
	}

	@Test func badgeResolverSupportsSolidTranslucentAndOutlineStyles() {
		let lightSurface = OKLCHColorEngine.deriveSurface(
			hue: 235,
			tintStrength: 36,
			harmony: .matched,
			accentMode: .harmony,
			customAccentHex: OKLCHColorEngine.defaultCustomAccentHex,
			isDark: false
		)

		let solid = OKLCHBadgeResolver.resolve(
			role: .rating,
			palette: .harmony,
			pillStyle: .solid,
			badgeHarmony: .analogous,
			seedHue: 235,
			surface: lightSurface,
			isDark: false
		)
		#expect(solid.backgroundHex != nil)
		#expect(solid.backgroundAlpha == 1.0)
		#expect(solid.borderHex == nil)

		let translucent = OKLCHBadgeResolver.resolve(
			role: .fandom,
			palette: .harmony,
			pillStyle: .translucent,
			badgeHarmony: .complementary,
			seedHue: 235,
			surface: lightSurface,
			isDark: false
		)
		#expect(translucent.backgroundHex != nil)
		#expect(translucent.backgroundAlpha > 0 && translucent.backgroundAlpha < 1)
		#expect(translucent.borderHex != nil && translucent.borderAlpha > 0)

		let outline = OKLCHBadgeResolver.resolve(
			role: .warning,
			palette: .editorial,
			pillStyle: .outline,
			badgeHarmony: .matched,
			seedHue: 235,
			surface: lightSurface,
			isDark: false
		)
		#expect(outline.backgroundHex == nil)
		#expect(outline.borderHex != nil && outline.borderAlpha > 0)
	}

	@Test func nonFiniteInputsDoNotTrap() {
		#expect(OKLCHColorEngine.normalizeHue(.nan) == 0.0)
		#expect(OKLCHColorEngine.normalizeHue(.infinity) == 0.0)
		#expect(OKLCHColorEngine.clampTintStrength(.nan) == 0.0)
		#expect(OKLCHColorEngine.clampTintStrength(.infinity) == 0.0)
		#expect(OKLCHColorEngine.oklchToHex(lightness: .nan, chroma: 0.1, hueDegrees: 120) == "#000000")
		#expect(OKLCHColorEngine.oklchToHex(lightness: 0.5, chroma: .infinity, hueDegrees: 120) == "#000000")
		#expect(OKLCHColorEngine.oklchToHex(lightness: 0.5, chroma: 0.1, hueDegrees: .nan) == "#000000")
	}
}
