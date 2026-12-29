//
//  WidgetStylePaletteTests.swift
//  Nectar-iOSTests
//

import SwiftUI
import XCTest
@testable import Nectar

final class WidgetStylePaletteTests: XCTestCase {

	func testAllFourStylesResolveAcrossLightDarkAndRenderModes() {
		for style in WidgetStyle.allCases {
			for scheme in [ColorScheme.light, ColorScheme.dark] {
				for mode in [WidgetRenderModeKind.fullColor, .accented, .vibrant] {
					let palette = WidgetStylePalette.resolve(
						style: style,
						colorScheme: scheme,
						renderMode: mode,
						theme: .defaultTheme
					)
					XCTAssertEqual(palette.style, style)
					XCTAssertEqual(palette.isDark, scheme == .dark)
					XCTAssertEqual(palette.renderMode, mode)
					XCTAssertFalse(palette.primaryTextHex.isEmpty)
					XCTAssertFalse(palette.accentHex.isEmpty)
				}
			}
		}
	}

	func testAO3DarkUsesReversiPalette() {
		let palette = WidgetStylePalette.resolve(
			style: .ao3,
			colorScheme: .dark,
			renderMode: .fullColor,
			theme: .defaultTheme
		)
		XCTAssertEqual(palette.canvasBackgroundHex, "#333333")
		XCTAssertEqual(palette.accentHex, "#5998D6")
	}

	func testVibrantGradientCoversAllNectarAccentKeys() {
		let keys = ["default", "rosePine", "sepia", "forest", "slate", "berry", "ocean", "sunset", "lavender", "graphite"]
		for key in keys {
			XCTAssertEqual(WidgetStylePalette.vibrantGradient(for: key, isDark: false).count, 3)
			XCTAssertEqual(WidgetStylePalette.vibrantGradient(for: key, isDark: true).count, 3)
		}
	}

	func testWidgetStylePaletteUsesDarkBadgesInDarkMode() {
		let lightBadges = ["fandom": "#111111", "relationship": "#222222", "character": "#333333", "freeform": "#444444"]
		let darkBadges = ["fandom": "#AAAAAA", "relationship": "#BBBBBB", "character": "#CCCCCC", "freeform": "#DDDDDD"]
		let base = WidgetThemeSnapshot.defaultTheme
		let theme = WidgetThemeSnapshot(
			surfaceLightHex: base.surfaceLightHex,
			surfaceDarkHex: base.surfaceDarkHex,
			accentPrimaryHex: base.accentPrimaryHex,
			accentSecondaryHex: base.accentSecondaryHex,
			romanticBarHex: base.romanticBarHex,
			platonicBarHex: base.platonicBarHex,
			readerBgLightHex: base.readerBgLightHex,
			readerBgDarkHex: base.readerBgDarkHex,
			readerFgLightHex: base.readerFgLightHex,
			readerFgDarkHex: base.readerFgDarkHex,
			readerFontFamily: base.readerFontFamily,
			readerTextAlignment: base.readerTextAlignment,
			highlightColors: base.highlightColors,
			highlightColorsDark: base.highlightColorsDark,
			defaultWidgetStyle: base.defaultWidgetStyle,
			vibrantPaletteKey: base.vibrantPaletteKey,
			badgeRoleHexes: lightBadges,
			badgeRoleHexesDark: darkBadges
		)

		for style in WidgetStyle.allCases {
			let lightPalette = WidgetStylePalette.resolve(style: style, colorScheme: .light, renderMode: .fullColor, theme: theme)
			let darkPalette = WidgetStylePalette.resolve(style: style, colorScheme: .dark, renderMode: .fullColor, theme: theme)
			XCTAssertEqual(lightPalette.badgeRoleHexes, lightBadges)
			XCTAssertEqual(darkPalette.badgeRoleHexes, darkBadges)
		}
	}

	func testWidgetThemeSnapshotDecodesLegacyJSONWithoutDarkBadges() throws {
		let encoded = try JSONEncoder().encode(WidgetThemeSnapshot.defaultTheme)
		var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
		dict.removeValue(forKey: "badgeRoleHexesDark")
		let legacyData = try JSONSerialization.data(withJSONObject: dict)
		let decoded = try JSONDecoder().decode(WidgetThemeSnapshot.self, from: legacyData)
		XCTAssertEqual(decoded.badgeRoleHexesDark, decoded.badgeRoleHexes)
	}
}
