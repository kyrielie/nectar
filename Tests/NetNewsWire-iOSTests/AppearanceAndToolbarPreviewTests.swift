//
//  AppearanceAndToolbarPreviewTests.swift
//  NetNewsWire-iOSTests
//

import Testing
import UIKit
import AppChrome
import HexColor
@testable import Nectar

@Suite struct AppearanceAndToolbarPreviewTests {

	// MARK: - ToolbarPreviewView.orderedPreviewItems

	@MainActor
	@Test func topBarReversesRightBarButtonItemsAndPlacesOverflowOnRight() {
		let items = ToolbarPreviewView.orderedPreviewItems(
			activeBar: .top,
			barFunctions: [.action, .theme, .prevNext],
			hasOverflowItems: true
		)
		#expect(items == [
			.prevArticle,
			.nextArticle,
			.function(.theme),
			.function(.action),
			.overflow
		])
	}

	@MainActor
	@Test func topBarWithoutOverflowReversesInlineFunctions() {
		let items = ToolbarPreviewView.orderedPreviewItems(
			activeBar: .top,
			barFunctions: [.read, .star],
			hasOverflowItems: false
		)
		#expect(items == [.function(.star), .function(.read)])
	}

	@MainActor
	@Test func bottomBarPreservesLeftToRightOrderAndPlacesOverflowOnRight() {
		let items = ToolbarPreviewView.orderedPreviewItems(
			activeBar: .bottom,
			barFunctions: [.read, .prevNext, .action],
			hasOverflowItems: true
		)
		#expect(items == [
			.function(.read),
			.prevArticle,
			.nextArticle,
			.function(.action),
			.overflow
		])
	}

	// MARK: - SurfacePalettePreviewView.barPreviewColors

	@MainActor
	@Test func barPreviewColorsDifferentiatesSystemTintedAndBlend() {
		let palette = SurfacePalette.sepia
		let systemColors = SurfacePalettePreviewView.barPreviewColors(
			surfaceTint: palette,
			toolbarStyle: .system,
			isDark: false,
			articleResolvedColors: (.systemBrown, .white)
		)
		#expect(systemColors.background == UIColor.systemBackground)
		#expect(systemColors.foreground == UIColor.label)

		let tintedColors = SurfacePalettePreviewView.barPreviewColors(
			surfaceTint: palette,
			toolbarStyle: .tinted,
			isDark: false,
			articleResolvedColors: (.systemBrown, .white)
		)
		let expectedTintedBG = palette.lightHexSet.flatMap { UIColor(cssHex: $0.navigationBarBackground) }
		let expectedTintedFG = palette.lightHexSet.flatMap { UIColor(cssHex: $0.navigationBarTint) }
		#expect(tintedColors.background == expectedTintedBG)
		#expect(tintedColors.foreground == expectedTintedFG)

		let blendColors = SurfacePalettePreviewView.barPreviewColors(
			surfaceTint: palette,
			toolbarStyle: .blend,
			isDark: false,
			articleResolvedColors: (.systemBrown, .white)
		)
		#expect(blendColors.background == UIColor.systemBrown)
		#expect(blendColors.foreground == UIColor.white)
	}
}
