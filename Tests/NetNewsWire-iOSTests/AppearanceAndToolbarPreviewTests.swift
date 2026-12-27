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

	// MARK: - ReaderBarStylePreviewView.barPreviewColors

	@MainActor
	@Test func barPreviewColorsDifferentiatesSystemTintedAndBlend() {
		defer { AppDefaults.shared.resetAppearanceToDefaults() }
		let parchment = OKLCHColorEngine.moodPins.first { $0.id == "parchment" }!
		AppDefaults.shared.applyMoodPin(parchment)

		let systemColors = ReaderBarStylePreviewView.barPreviewColors(
			toolbarStyle: .system,
			isDark: false,
			articleResolvedColors: (.systemBrown, .white)
		)
		#expect(systemColors.background == UIColor.systemBackground)
		#expect(systemColors.foreground == UIColor.label)

		let tintedColors = ReaderBarStylePreviewView.barPreviewColors(
			toolbarStyle: .tinted,
			isDark: false,
			articleResolvedColors: (.systemBrown, .white)
		)
		let traits = UITraitCollection(userInterfaceStyle: .light)
		#expect(tintedColors.background == Assets.Colors.navigationBarBackground(for: traits))
		#expect(tintedColors.foreground == Assets.Colors.navigationBarTint(for: traits))

		let blendColors = ReaderBarStylePreviewView.barPreviewColors(
			toolbarStyle: .blend,
			isDark: false,
			articleResolvedColors: (.systemBrown, .white)
		)
		#expect(blendColors.background == UIColor.systemBrown)
		#expect(blendColors.foreground == UIColor.white)
	}
}
