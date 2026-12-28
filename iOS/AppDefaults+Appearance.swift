//
//  AppDefaults+Appearance.swift
//  Nectar
//
//  Appearance, color palette, OKLCH surface resolution, highlight palette,
//  toolbar style, and current article theme preferences.
//

import UIKit
import AppChrome
import ArticleTheming

extension AppDefaults {

	// MARK: - Interface color palette

	static var userInterfaceColorPalette: UserInterfaceColorPalette {
		get {
			if let result = UserInterfaceColorPalette(rawValue: int(for: Key.userInterfaceColorPalette)) {
				return result
			}
			return .automatic
		}
		set {
			setInt(for: Key.userInterfaceColorPalette, newValue.rawValue)
			NotificationCenter.default.post(name: .userInterfaceColorPaletteDidUpdate, object: self)
		}
	}

	// MARK: - Appearance, palettes, and OKLCH surface resolution

	var badgeColorMode: BadgeColorPalette {
		get {
			let rawValue = AppDefaults.store.integer(forKey: Key.badgeColorMode)
			return BadgeColorPalette(rawValue: rawValue) ?? .monochrome
		}
		set {
			AppDefaults.store.set(newValue.rawValue, forKey: Key.badgeColorMode)
			NotificationCenter.default.post(name: .badgeColorModeDidChange, object: nil)
		}
	}

	var accentColor: AccentColor {
		get {
			let rawValue = AppDefaults.store.integer(forKey: Key.accentColor)
			return AccentColor(rawValue: rawValue) ?? .default
		}
		set {
			AppDefaults.store.set(newValue.rawValue, forKey: Key.accentColor)
			NotificationCenter.default.post(name: .accentColorDidChange, object: nil)
		}
	}

	var surfaceTint: SurfacePalette {
		get {
			let rawValue = AppDefaults.store.integer(forKey: Key.surfaceTint)
			return SurfacePalette(rawValue: rawValue) ?? .default
		}
		set {
			AppDefaults.store.set(newValue.rawValue, forKey: Key.surfaceTint)
			NotificationCenter.default.post(name: .surfaceTintDidChange, object: nil)
		}
	}

	var surfaceSeedHue: Double {
		get {
			if AppDefaults.store.object(forKey: Key.surfaceSeedHue) == nil {
				return OKLCHColorEngine.defaultSeedHue
			}
			return OKLCHColorEngine.normalizeHue(AppDefaults.store.double(forKey: Key.surfaceSeedHue))
		}
		set {
			AppDefaults.store.set(OKLCHColorEngine.normalizeHue(newValue), forKey: Key.surfaceSeedHue)
			NotificationCenter.default.post(name: .surfaceTintDidChange, object: nil)
			NotificationCenter.default.post(name: .accentColorDidChange, object: nil)
		}
	}

	var surfaceTintStrength: Double {
		get {
			OKLCHColorEngine.clampTintStrength(AppDefaults.store.double(forKey: Key.surfaceTintStrength))
		}
		set {
			AppDefaults.store.set(OKLCHColorEngine.clampTintStrength(newValue), forKey: Key.surfaceTintStrength)
			NotificationCenter.default.post(name: .surfaceTintDidChange, object: nil)
			NotificationCenter.default.post(name: .accentColorDidChange, object: nil)
		}
	}

	var hasCustomOKLCHSurface: Bool {
		surfaceTintStrength > 1.0
	}

	var accentMode: AccentSelectionMode {
		get {
			AccentSelectionMode(rawValue: AppDefaults.store.integer(forKey: Key.accentMode)) ?? .harmony
		}
		set {
			AppDefaults.store.set(newValue.rawValue, forKey: Key.accentMode)
			NotificationCenter.default.post(name: .accentColorDidChange, object: nil)
		}
	}

	var accentHarmony: AccentHarmony {
		get {
			AccentHarmony(rawValue: AppDefaults.store.integer(forKey: Key.accentHarmony)) ?? .matched
		}
		set {
			AppDefaults.store.set(newValue.rawValue, forKey: Key.accentHarmony)
			NotificationCenter.default.post(name: .accentColorDidChange, object: nil)
		}
	}

	var customAccentHex: String {
		get {
			let stored = AppDefaults.store.string(forKey: Key.customAccentHex)
			return (stored.flatMap { OKLCHColorEngine.parseHex($0) != nil ? $0 : nil }) ?? OKLCHColorEngine.defaultCustomAccentHex
		}
		set {
			AppDefaults.store.set(newValue, forKey: Key.customAccentHex)
			NotificationCenter.default.post(name: .accentColorDidChange, object: nil)
		}
	}

	var badgeHarmony: AccentHarmony {
		get {
			AccentHarmony(rawValue: AppDefaults.store.integer(forKey: Key.badgeHarmony)) ?? .matched
		}
		set {
			AppDefaults.store.set(newValue.rawValue, forKey: Key.badgeHarmony)
			NotificationCenter.default.post(name: .badgeColorModeDidChange, object: nil)
		}
	}

	var badgePillStyle: BadgePillStyle {
		get {
			BadgePillStyle(rawValue: AppDefaults.store.integer(forKey: Key.badgePillStyle)) ?? .solid
		}
		set {
			AppDefaults.store.set(newValue.rawValue, forKey: Key.badgePillStyle)
			NotificationCenter.default.post(name: .badgeColorModeDidChange, object: nil)
		}
	}

	/// Resolves the active OKLCH surface and Light/Dark-adapted accent tokens.
	func resolvedOKLCHSurface(isDark: Bool) -> OKLCHDerivedSurface {
		OKLCHColorEngine.deriveSurface(
			hue: surfaceSeedHue,
			tintStrength: surfaceTintStrength,
			harmony: accentHarmony,
			accentMode: accentMode,
			customAccentHex: customAccentHex,
			isDark: isDark
		)
	}

	/// Applies a linked Mood Pin atomically (hue + tintStrength + accentHarmony, and badgeHarmony if surface-linked).
	func applyMoodPin(_ pin: MoodPin) {
		AppDefaults.store.set(OKLCHColorEngine.normalizeHue(pin.hue), forKey: Key.surfaceSeedHue)
		AppDefaults.store.set(OKLCHColorEngine.clampTintStrength(pin.tint), forKey: Key.surfaceTintStrength)
		AppDefaults.store.set(AccentSelectionMode.harmony.rawValue, forKey: Key.accentMode)
		AppDefaults.store.set(pin.harmony.rawValue, forKey: Key.accentHarmony)
		if badgeColorMode == .harmony {
			AppDefaults.store.set(pin.harmony.rawValue, forKey: Key.badgeHarmony)
			NotificationCenter.default.post(name: .badgeColorModeDidChange, object: nil)
		}
		NotificationCenter.default.post(name: .surfaceTintDidChange, object: nil)
		NotificationCenter.default.post(name: .accentColorDidChange, object: nil)
	}

	func resetAppearanceToDefaults() {
		AppDefaults.userInterfaceColorPalette = .automatic
		AppDefaults.store.set(OKLCHColorEngine.defaultSeedHue, forKey: Key.surfaceSeedHue)
		AppDefaults.store.set(0.0, forKey: Key.surfaceTintStrength)
		AppDefaults.store.set(AccentSelectionMode.harmony.rawValue, forKey: Key.accentMode)
		AppDefaults.store.set(AccentHarmony.matched.rawValue, forKey: Key.accentHarmony)
		AppDefaults.store.set(SurfacePalette.default.rawValue, forKey: Key.surfaceTint)
		AppDefaults.store.set(AccentColor.default.rawValue, forKey: Key.accentColor)
		NotificationCenter.default.post(name: .surfaceTintDidChange, object: nil)
		NotificationCenter.default.post(name: .accentColorDidChange, object: nil)
	}

	/// One-time non-destructive migration from legacy fixed SurfacePalette / AccentColor / Transparent badge settings.
	static func migrateAppearanceToOKLCHIfNeeded() {
		guard !store.bool(forKey: Key.didMigrateOKLCHAppearance) else { return }
		store.set(true, forKey: Key.didMigrateOKLCHAppearance)

		let legacySurface = SurfacePalette(rawValue: store.integer(forKey: Key.surfaceTint)) ?? .default
		switch legacySurface {
		case .default:
			break
		case .slate:
			store.set(235.0, forKey: Key.surfaceSeedHue)
			store.set(36.0, forKey: Key.surfaceTintStrength)
		case .sepia:
			store.set(78.0, forKey: Key.surfaceSeedHue)
			store.set(46.0, forKey: Key.surfaceTintStrength)
		case .forest:
			store.set(148.0, forKey: Key.surfaceSeedHue)
			store.set(42.0, forKey: Key.surfaceTintStrength)
		case .berry:
			store.set(348.0, forKey: Key.surfaceSeedHue)
			store.set(44.0, forKey: Key.surfaceTintStrength)
		}

		let legacyAccent = AccentColor(rawValue: store.integer(forKey: Key.accentColor)) ?? .default
		if legacyAccent != .default, let hex = legacyAccent.primaryHex {
			store.set(AccentSelectionMode.custom.rawValue, forKey: Key.accentMode)
			store.set(hex, forKey: Key.customAccentHex)
		}

		let legacyBadge = BadgeColorPalette(rawValue: store.integer(forKey: Key.badgeColorMode))
		if legacyBadge == .transparent {
			store.set(BadgeColorPalette.semantic.rawValue, forKey: Key.badgeColorMode)
			store.set(BadgePillStyle.outline.rawValue, forKey: Key.badgePillStyle)
		} else if legacyBadge == .accent {
			store.set(BadgeColorPalette.harmony.rawValue, forKey: Key.badgeColorMode)
		}
	}

	/// Which HighlightPalette an annotation's fixed color key resolves to.
	/// Posts synchronously on set, same contract as accentColor/surfaceTint
	/// above -- see those two setters' shared "Live-update pipeline shape"
	/// writeup in docs/app-chrome-palette.md, which now also covers this
	/// property.
	var highlightPalette: HighlightPalette {
		get {
			let rawValue = AppDefaults.store.integer(forKey: Key.highlightPalette)
			return HighlightPalette(rawValue: rawValue) ?? .default
		}
		set {
			AppDefaults.store.set(newValue.rawValue, forKey: Key.highlightPalette)
			NotificationCenter.default.post(name: .highlightPaletteDidChange, object: nil)
		}
	}

	/// Which of the three ToolbarStyle states the article reader's top nav
	/// bar and bottom toolbar render in -- see ToolbarStyle and
	/// SurfacePaletteNavigationBarAware. Default `.system`: a fresh install
	/// gets the bottom toolbar's simpler, always-correct plain-system
	/// behavior for both bars. Existing installs on a non-.default palette
	/// with the old useTintedNavigationBar on are migrated to `.tinted` once
	/// at launch -- see migrateToolbarStyleDefaultIfNeeded() below -- so this
	/// default doesn't silently strip an already-chosen palette's most
	/// visible chrome on upgrade.
	var toolbarStyle: ToolbarStyle {
		get {
			guard let rawValue = AppDefaults.string(for: Key.toolbarStyle),
				  let style = ToolbarStyle(rawValue: rawValue) else {
				return .system
			}
			return style
		}
		set {
			AppDefaults.setString(for: Key.toolbarStyle, newValue.rawValue)
			NotificationCenter.default.post(name: .surfaceTintDidChange, object: nil)
		}
	}

	/// Personalization plan item 6 ("Stats-visibility toggles"): one shared
	/// boolean consumed by both `MainTimelineCellData` (list) and
	/// `AO3PrefaceRenderer`/`ao3SyntheticPrefaceHTML` (reader), since both
	/// already route the same Ambrosia-derived fields (word count,
	/// completion, fandoms, ratings, warnings) through one shared
	/// row-building path. Default `true` -- today's behavior, unchanged
	/// until someone opts out.
	var statsVisible: Bool {
		get {
			return AppDefaults.bool(for: Key.statsVisible)
		}
		set {
			AppDefaults.setBool(for: Key.statsVisible, newValue)
			NotificationCenter.default.post(name: .statsVisibilityDidChange, object: nil)
		}
	}

	// MARK: - Current article theme

	/// Satisfies `ArticleThemeNameStoring` (Modules/ArticleTheming,
	/// Modularization Stage 0b) -- no body needed, this property already
	/// matches the protocol's `var currentThemeName: String? { get set }`
	/// exactly. See AppDelegate.swift for where `ArticleThemesManager.nameStorage`
	/// is injected with `self`.
	var currentThemeName: String? {
		get {
			return AppDefaults.string(for: Key.currentThemeName)
		}
		set {
			AppDefaults.setString(for: Key.currentThemeName, newValue)
		}
	}

	/// Remembers the most recently chosen serif font override when toggling
	/// custom serif fonts off and back on. Falls back to `UserDefaults.standard`
	/// for pre-migration installs.
	var lastSerifFontFamilyName: String? {
		get {
			AppDefaults.string(for: Key.lastSerifFontFamilyName)
				?? UserDefaults.standard.string(forKey: Key.lastSerifFontFamilyName)
		}
		set {
			AppDefaults.setString(for: Key.lastSerifFontFamilyName, newValue)
		}
	}

	/// Remembers the most recently chosen sans-serif font override when toggling
	/// custom sans-serif fonts off and back on. Falls back to `UserDefaults.standard`
	/// for pre-migration installs.
	var lastSansFontFamilyName: String? {
		get {
			AppDefaults.string(for: Key.lastSansFontFamilyName)
				?? UserDefaults.standard.string(forKey: Key.lastSansFontFamilyName)
		}
		set {
			AppDefaults.setString(for: Key.lastSansFontFamilyName, newValue)
		}
	}
}

extension AppDefaults: ArticleThemeNameStoring {}
