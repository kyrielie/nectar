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
				badgeHarmony: defaults.badgeHarmony,
				cardHex: lightSurface.card,
				isDark: false
			),
			badgeRoleHexesDark: badgeRoleHexes(
				for: defaults.badgeColorMode,
				accent: accent,
				seedHue: defaults.surfaceSeedHue,
				badgeHarmony: defaults.badgeHarmony,
				cardHex: darkSurface.card,
				isDark: true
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
		badgeHarmony: AccentHarmony,
		cardHex: String = "#FFFFFF",
		isDark: Bool = false
	) -> [String: String] {
		switch mode {
		case .monochrome:
			let neutral = isDark ? "#AEAEB2" : "#8E8E93"
			return [
				"fandom": neutral,
				"relationship": neutral,
				"character": neutral,
				"freeform": neutral
			]
		case .default:
			return [
				"fandom": isDark ? "#AEAEB2" : "#8E8E93",
				"relationship": "#eb6f92",
				"character": isDark ? "#64B5D6" : "#3e8fb0",
				"freeform": "#9ccfd8"
			]
		case .semantic, .transparent:
			return [
				"fandom": isDark ? "#8FB0CE" : "#6d8ba7",
				"relationship": isDark ? "#D088B6" : "#a8618f",
				"character": isDark ? "#72B8B4" : "#4d8f8b",
				"freeform": isDark ? "#AEAEB2" : "#8E8E93"
			]
		case .editorial:
			return [
				"fandom": isDark ? "#A998CC" : "#6F5F90",
				"relationship": isDark ? "#D67B7B" : "#9E4747",
				"character": isDark ? "#C4956E" : "#8B5E3C",
				"freeform": isDark ? "#87A6C7" : "#54708F"
			]
		case .harmony:
			let triple = OKLCHColorEngine.computeHarmonyBadgeHexes(
				seedHue: seedHue,
				harmony: badgeHarmony,
				cardHex: cardHex,
				isDark: isDark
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
