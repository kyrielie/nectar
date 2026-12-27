//
//  BadgeColorPaletteMigrationTests.swift
//  NetNewsWire-iOSTests
//
//  See docs/app-chrome-palette.md ("Badge Colors"): BadgeColorPalette.neutral was
//  renamed to .monochrome, and the case set grew from three to five.
//  This guards the "no UserDefaults migration needed" claim in
//  BadgeColorPalette's doc comment directly, at the raw-value level
//  rather than trusting the comment -- a future edit that changes
//  .monochrome's raw value would silently change what a person with a
//  previously-saved `badgeColorMode == 1` sees, with no crash to catch it.
//

import Testing
@testable import Nectar
import AppChrome

@Suite struct BadgeColorPaletteMigrationTests {

	@Test func monochromeKeepsRawValueOneForNoMigrationReason() {
		#expect(BadgeColorPalette.monochrome.rawValue == 1)
	}

	@Test func defaultKeepsRawValueTwo() {
		#expect(BadgeColorPalette.default.rawValue == 2)
	}

	@Test func semanticKeepsRawValueThree() {
		#expect(BadgeColorPalette.semantic.rawValue == 3)
	}

	@Test func transparentAndAccentTakeTheNextFreeRawValues() {
		#expect(BadgeColorPalette.transparent.rawValue == 4)
		#expect(BadgeColorPalette.accent.rawValue == 5)
	}

	@Test func rawValueOneStillResolvesToACase() {
		// Direct stand-in for "a device with badgeColorMode already
		// persisted as 1 loads correctly post-update."
		#expect(BadgeColorPalette(rawValue: 1) == .monochrome)
	}

	@Test func allCasesOrderMatchesSettingsRowOrder() {
		// This test pins declaration order so a future case reorder doesn't
		// silently scramble persisted or UI-mapped palette selections.
		#expect(BadgeColorPalette.allCases == [.monochrome, .default, .semantic, .transparent, .accent, .editorial, .harmony])
	}
}
