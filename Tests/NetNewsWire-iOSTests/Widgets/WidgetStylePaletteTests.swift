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
}
