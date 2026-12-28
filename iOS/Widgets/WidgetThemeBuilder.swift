//
//  WidgetThemeBuilder.swift
//  Nectar
//
//  Builds the WidgetThemeSnapshot (surface/accent/badge/highlight palette
//  colors and style preferences) from AppDefaults and WidgetPreferences.
//

import AppChrome
import Foundation

@MainActor
enum WidgetThemeBuilder {

	static func buildThemeSnapshot(defaults: AppDefaults = .shared) -> WidgetThemeSnapshot {
		let accent = defaults.accentColor
		let lightSurface = defaults.resolvedOKLCHSurface(isDark: false)
		let darkSurface = defaults.resolvedOKLCHSurface(isDark: true)
		let primaryHex = lightSurface.accent
		let secondaryHex = lightSurface.secondaryAccent
		let paletteKey = vibrantKey(for: accent)

		let highlightLight = defaults.highlightPalette.hexSet(isDark: false).byColorKey
		let highlightDark = defaults.highlightPalette.hexSet(isDark: true).byColorKey
		let badgeIsTinted = defaults.badgeColorMode != .monochrome && defaults.badgePillStyle != .outline

		return WidgetThemeSnapshot(
			surfaceLightHex: lightSurface.card,
			surfaceDarkHex: darkSurface.card,
			accentPrimaryHex: primaryHex,
			accentSecondaryHex: secondaryHex,
			romanticBarHex: "#EC4899",
			platonicBarHex: "#3B82F6",
			readerBgLightHex: "#FFFDF6",
			readerBgDarkHex: "#1C1C1E",
			readerFgLightHex: "#1A1A1A",
			readerFgDarkHex: "#E8E0D4",
			readerFontFamily: "Iowan Old Style",
			readerTextAlignment: "left",
			highlightColors: highlightLight,
			highlightColorsDark: highlightDark,
			defaultWidgetStyle: WidgetDefaultStylePreference.current(),
			vibrantPaletteKey: paletteKey,
			badgeRoleHexes: badgeRoleHexes(
				for: defaults.badgeColorMode,
				accent: accent,
				seedHue: defaults.surfaceSeedHue,
				badgeHarmony: defaults.badgeHarmony
			),
			badgeStyleIsTinted: badgeIsTinted,
			tagPillStyle: WidgetPreferences.tagPillStyle,
			rotationCadence: WidgetPreferences.rotationCadence,
			sentencePaperStyle: WidgetPreferences.sentencePaperStyle,
			sentenceFontStyle: WidgetPreferences.sentenceFontStyle,
			sentenceAlignment: WidgetPreferences.sentenceAlignment,
			sentenceTextSize: WidgetPreferences.sentenceTextSize,
			refreshNonce: WidgetPreferences.manualRefreshNonce
		)
	}

	nonisolated static func badgeRoleHexes(
		for mode: BadgeColorPalette,
		accent: AccentColor,
		seedHue: Double,
		badgeHarmony: AccentHarmony
	) -> [String: String] {
		switch mode {
		case .monochrome:
			return [
				"fandom": "#8E8E93",
				"relationship": "#8E8E93",
				"character": "#8E8E93",
				"freeform": "#8E8E93"
			]
		case .default:
			return [
				"fandom": "#8E8E93",
				"relationship": "#eb6f92",
				"character": "#3e8fb0",
				"freeform": "#9ccfd8"
			]
		case .semantic, .transparent:
			return [
				"fandom": "#6d8ba7",
				"relationship": "#a8618f",
				"character": "#4d8f8b",
				"freeform": "#8E8E93"
			]
		case .editorial:
			return [
				"fandom": "#6F5F90",
				"relationship": "#9E4747",
				"character": "#8B5E3C",
				"freeform": "#54708F"
			]
		case .harmony:
			let triple = OKLCHColorEngine.computeHarmonyBadgeHexes(
				seedHue: seedHue,
				harmony: badgeHarmony,
				cardHex: "#FFFFFF",
				isDark: false
			)
			return [
				"fandom": triple.fandom,
				"relationship": triple.warning,
				"character": triple.rating,
				"freeform": "#8E8E93"
			]
		case .accent:
			let primary = accent.primaryHex ?? "#3e8fb0"
			let secondary = accent.secondaryHex ?? "#9ccfd8"
			return [
				"fandom": "#8E8E93",
				"relationship": primary,
				"character": secondary,
				"freeform": "#8E8E93"
			]
		}
	}

	nonisolated static func vibrantKey(for accent: AccentColor) -> String {
		switch accent {
		case .default: return "default"
		case .rosePine: return "rosePine"
		case .sepia: return "sepia"
		case .forest: return "forest"
		case .slate: return "slate"
		case .berry: return "berry"
		case .ocean: return "ocean"
		case .sunset: return "sunset"
		case .lavender: return "lavender"
		case .graphite: return "graphite"
		}
	}
}
