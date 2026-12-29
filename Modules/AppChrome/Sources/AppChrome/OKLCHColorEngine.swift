import Foundation

// MARK: - Accent Harmony & Mode

/// Relationship between the OKLCH Surface Wheel hue and the derived accent or badge hue.
public enum AccentHarmony: Int, CaseIterable, Codable, Identifiable, Sendable {
	case matched = 0
	case analogous = 1
	case complementary = 2

	public var id: Int { rawValue }

	public var displayName: String {
		switch self {
		case .matched:
			return NSLocalizedString("Matched", comment: "Accent harmony: matched hue")
		case .analogous:
			return NSLocalizedString("Analogous", comment: "Accent harmony: analogous hue")
		case .complementary:
			return NSLocalizedString("Contrast", comment: "Accent harmony: complementary contrast hue")
		}
	}

	public var hueOffsetDegrees: Double {
		switch self {
		case .matched: return 0
		case .analogous: return 35
		case .complementary: return 180
		}
	}
}

/// Whether the app accent tracks the OKLCH wheel harmony or a user-chosen custom color.
public enum AccentSelectionMode: Int, CaseIterable, Codable, Identifiable, Sendable {
	case harmony = 0
	case custom = 1

	public var id: Int { rawValue }
}

/// A curated pin placed on the OKLCH Surface Wheel, linked to a specific `(hue, tint, harmony)` recipe.
public struct MoodPin: Identifiable, Equatable, Hashable, Sendable {
	public let id: String
	public let label: String
	public let hue: Double
	public let tint: Double
	public let harmony: AccentHarmony
	public let dotHex: String

	public init(id: String, label: String, hue: Double, tint: Double, harmony: AccentHarmony, dotHex: String) {
		self.id = id
		self.label = label
		self.hue = hue
		self.tint = tint
		self.harmony = harmony
		self.dotHex = dotHex
	}
}

/// Named preset swatch shown in the Custom Color dropdown menu.
public struct AccentPresetSwatch: Identifiable, Equatable, Hashable, Sendable {
	public let id: String
	public let name: String
	public let primaryHex: String
	public let secondaryHex: String

	public init(id: String, name: String, primaryHex: String, secondaryHex: String) {
		self.id = id
		self.name = name
		self.primaryHex = primaryHex
		self.secondaryHex = secondaryHex
	}
}

/// Complete set of WCAG-verified surface, text, hairline, and accent hex tokens
/// derived from a single `(hue, tintStrength, harmony)` tuple.
public struct OKLCHDerivedSurface: Equatable, Hashable, Sendable {
	public let list: String
	public let card: String
	public let toolbar: String
	public let text: String
	public let secondaryText: String
	public let hairline: String
	public let accent: String
	public let secondaryAccent: String

	public init(
		list: String,
		card: String,
		toolbar: String,
		text: String,
		secondaryText: String,
		hairline: String,
		accent: String,
		secondaryAccent: String
	) {
		self.list = list
		self.card = card
		self.toolbar = toolbar
		self.text = text
		self.secondaryText = secondaryText
		self.hairline = hairline
		self.accent = accent
		self.secondaryAccent = secondaryAccent
	}
}

/// Resolved primary + secondary accent pair after Light/Dark OKLCH contrast adaptation.
public struct OKLCHAccentPair: Equatable, Hashable, Sendable {
	public let primary: String
	public let secondary: String

	public init(primary: String, secondary: String) {
		self.primary = primary
		self.secondary = secondary
	}
}

/// Resolved per-category badge hues derived mathematically from the active surface hue.
public struct OKLCHBadgeHueTriple: Equatable, Hashable, Sendable {
	public let rating: String
	public let warning: String
	public let fandom: String

	public init(rating: String, warning: String, fandom: String) {
		self.rating = rating
		self.warning = warning
		self.fandom = fandom
	}
}

// MARK: - OKLCHColorEngine

/// Pure-Swift perceptual OKLCH surface generator and WCAG 2.1 contrast solver.
public enum OKLCHColorEngine {

	public static let defaultSeedHue: Double = 245.0
	public static let defaultCustomAccentHex: String = "#3e8fb0"

	/// Single curated set of 8 linked surface pins covering the wheel and all three harmonies.
	public static let moodPins: [MoodPin] = [
		MoodPin(id: "slate", label: "Slate", hue: 235, tint: 36, harmony: .matched, dotHex: "#627D98"),
		MoodPin(id: "parchment", label: "Parchment", hue: 78, tint: 46, harmony: .matched, dotHex: "#B89A67"),
		MoodPin(id: "sage", label: "Sage", hue: 148, tint: 42, harmony: .matched, dotHex: "#658F73"),
		MoodPin(id: "berry", label: "Berry", hue: 348, tint: 44, harmony: .matched, dotHex: "#B55A7A"),
		MoodPin(id: "twilight", label: "Twilight", hue: 284, tint: 48, harmony: .analogous, dotHex: "#7E6BA8"),
		MoodPin(id: "terracotta", label: "Terracotta", hue: 42, tint: 52, harmony: .analogous, dotHex: "#C27252"),
		MoodPin(id: "noir-teal", label: "Noir Teal", hue: 196, tint: 54, harmony: .complementary, dotHex: "#447F8F"),
		MoodPin(id: "ink", label: "Ink", hue: 255, tint: 16, harmony: .matched, dotHex: "#5A5F6E")
	]

	/// Curated presets shown inside the Custom Color dropdown menu.
	public static let customAccentPresets: [AccentPresetSwatch] = [
		AccentPresetSwatch(id: "default", name: "Nectar Blue", primaryHex: "#086AEE", secondaryHex: "#30B0C7"),
		AccentPresetSwatch(id: "rosePine", name: "Rosé Pine", primaryHex: "#3e8fb0", secondaryHex: "#9ccfd8"),
		AccentPresetSwatch(id: "sepia", name: "Sepia", primaryHex: "#b5835a", secondaryHex: "#d4a574"),
		AccentPresetSwatch(id: "forest", name: "Forest", primaryHex: "#5a8a6b", secondaryHex: "#8fb89c"),
		AccentPresetSwatch(id: "slate", name: "Slate", primaryHex: "#5f7a8a", secondaryHex: "#8ea3b0"),
		AccentPresetSwatch(id: "berry", name: "Berry", primaryHex: "#c4507a", secondaryHex: "#eb6f92"),
		AccentPresetSwatch(id: "ocean", name: "Ocean", primaryHex: "#2f6690", secondaryHex: "#7ec8e3"),
		AccentPresetSwatch(id: "sunset", name: "Sunset", primaryHex: "#d9622b", secondaryHex: "#f2a65a"),
		AccentPresetSwatch(id: "lavender", name: "Lavender", primaryHex: "#7c6bab", secondaryHex: "#b8a9d9"),
		AccentPresetSwatch(id: "graphite", name: "Graphite", primaryHex: "#6b6b6b", secondaryHex: "#a8a8a8"),
		AccentPresetSwatch(id: "crimson", name: "Crimson", primaryHex: "#b23a3a", secondaryHex: "#d96b6b"),
		AccentPresetSwatch(id: "amber", name: "Amber", primaryHex: "#c2821a", secondaryHex: "#e5b55c"),
		AccentPresetSwatch(id: "teal", name: "Teal", primaryHex: "#2a857e", secondaryHex: "#6ec4bc")
	]

	// MARK: Normalization & Polar Wheel Helpers

	public static func normalizeHue(_ degrees: Double) -> Double {
		guard degrees.isFinite else { return 0.0 }
		let remainder = degrees.truncatingRemainder(dividingBy: 360.0)
		return remainder < 0 ? remainder + 360.0 : remainder
	}

	public static func clampTintStrength(_ tintStrength: Double) -> Double {
		guard tintStrength.isFinite else { return 0.0 }
		return min(max(tintStrength, 0.0), 100.0)
	}

	public static func polarToWheel(dx: Double, dy: Double, radius: Double) -> (hue: Double, tintStrength: Double) {
		guard radius > 0 else { return (0, 0) }
		let distance = min(hypot(dx, dy), radius)
		let angleDegrees = normalizeHue(atan2(dy, dx) * 180.0 / .pi)
		let tint = clampTintStrength((distance / radius) * 100.0)
		return (angleDegrees, tint)
	}

	public static func wheelToPolar(hue: Double, tintStrength: Double, radius: Double) -> (dx: Double, dy: Double) {
		let rad = normalizeHue(hue) * .pi / 180.0
		let distance = (clampTintStrength(tintStrength) / 100.0) * radius
		return (distance * cos(rad), distance * sin(rad))
	}

	public static func matchingPin(hue: Double, tintStrength: Double, harmony: AccentHarmony) -> MoodPin? {
		guard tintStrength > 1.0 else { return nil }
		for pin in moodPins {
			let hd = abs(normalizeHue(hue - pin.hue))
			if min(hd, 360.0 - hd) < 2.5 && abs(tintStrength - pin.tint) < 2.5 && harmony == pin.harmony {
				return pin
			}
		}
		return nil
	}

	// MARK: OKLCH <-> sRGB Conversion

	private static func linearSRGB(lightness: Double, chroma: Double, hueDegrees: Double) -> (r: Double, g: Double, b: Double) {
		let rad = normalizeHue(hueDegrees) * .pi / 180.0
		let a = chroma * cos(rad)
		let b = chroma * sin(rad)
		let lp = lightness + 0.3963377774 * a + 0.2158037573 * b
		let mp = lightness - 0.1055613458 * a - 0.0638541728 * b
		let sp = lightness - 0.0894841775 * a - 1.2914855480 * b
		let lc = lp * lp * lp
		let mc = mp * mp * mp
		let sc = sp * sp * sp
		return (
			r: +4.0767416621 * lc - 3.3077115913 * mc + 0.2309699292 * sc,
			g: -1.2684380046 * lc + 2.6097574011 * mc - 0.3413193965 * sc,
			b: -0.0041960863 * lc - 0.7034186147 * mc + 1.7076147010 * sc
		)
	}

	private static func isInGamut(_ rgb: (r: Double, g: Double, b: Double)) -> Bool {
		let eps = 1e-6
		return rgb.r >= -eps && rgb.r <= 1.0 + eps
			&& rgb.g >= -eps && rgb.g <= 1.0 + eps
			&& rgb.b >= -eps && rgb.b <= 1.0 + eps
	}

	private static func linearToSRGB(_ v: Double) -> Double {
		let c = min(max(v, 0.0), 1.0)
		return c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1.0 / 2.4) - 0.055
	}

	private static func srgbToLinear(_ v: Double) -> Double {
		let c = min(max(v, 0.0), 1.0)
		return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
	}

	public static func oklchToHex(lightness: Double, chroma: Double, hueDegrees: Double) -> String {
		guard lightness.isFinite, chroma.isFinite, hueDegrees.isFinite else {
			return "#000000"
		}
		let clampedL = min(max(lightness, 0.0), 1.0)
		let targetC = max(chroma, 0.0)
		var rgb = linearSRGB(lightness: clampedL, chroma: targetC, hueDegrees: hueDegrees)
		if !isInGamut(rgb) && targetC > 0 {
			var lo = 0.0
			var hi = targetC
			for _ in 0..<14 {
				let mid = (lo + hi) * 0.5
				let cand = linearSRGB(lightness: clampedL, chroma: mid, hueDegrees: hueDegrees)
				if isInGamut(cand) {
					lo = mid
					rgb = cand
				} else {
					hi = mid
				}
			}
			if !isInGamut(rgb) {
				rgb = linearSRGB(lightness: clampedL, chroma: lo, hueDegrees: hueDegrees)
			}
		}
		let r = Int((min(max(linearToSRGB(rgb.r), 0.0), 1.0) * 255.0).rounded())
		let g = Int((min(max(linearToSRGB(rgb.g), 0.0), 1.0) * 255.0).rounded())
		let b = Int((min(max(linearToSRGB(rgb.b), 0.0), 1.0) * 255.0).rounded())
		return String(format: "#%02X%02X%02X", r, g, b)
	}

	public static func parseHex(_ hex: String) -> (r: Double, g: Double, b: Double)? {
		let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
			.replacingOccurrences(of: "#", with: "")
		guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
			return nil
		}
		let r = Double((value >> 16) & 0xFF) / 255.0
		let g = Double((value >> 8) & 0xFF) / 255.0
		let b = Double(value & 0xFF) / 255.0
		return (r, g, b)
	}

	public static func hexToOklch(_ hex: String) -> (L: Double, C: Double, h: Double) {
		guard let rgb = parseHex(hex) else { return (0.5, 0.12, defaultSeedHue) }
		let lr = srgbToLinear(rgb.r)
		let lg = srgbToLinear(rgb.g)
		let lb = srgbToLinear(rgb.b)
		let l = cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
		let m = cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
		let s = cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)
		let lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
		let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
		let bv = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
		let chroma = hypot(a, bv)
		let h = normalizeHue(atan2(bv, a) * 180.0 / .pi)
		return (lightness, chroma, h)
	}

	// MARK: WCAG 2.1 Contrast Solver

	public static func relativeLuminance(_ hex: String) -> Double {
		guard let rgb = parseHex(hex) else { return 0.5 }
		return 0.2126 * srgbToLinear(rgb.r)
			+ 0.7152 * srgbToLinear(rgb.g)
			+ 0.0722 * srgbToLinear(rgb.b)
	}

	public static func wcagContrastRatio(_ hexA: String, _ hexB: String) -> Double {
		let l1 = relativeLuminance(hexA)
		let l2 = relativeLuminance(hexB)
		return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
	}

	public static func solveAccessible(
		hue: Double,
		baseChroma: Double,
		against cardHex: String,
		isDark: Bool,
		minContrast: Double = 4.85
	) -> String {
		let nh = normalizeHue(hue)
		var lightness = isDark ? 0.74 : 0.48
		var chroma = max(baseChroma, 0.0)
		var cand = oklchToHex(lightness: lightness, chroma: chroma, hueDegrees: nh)
		if wcagContrastRatio(cand, cardHex) >= minContrast {
			return cand
		}
		let step = isDark ? 0.015 : -0.015
		for _ in 0..<40 {
			lightness = min(max(lightness + step, 0.08), 0.96)
			cand = oklchToHex(lightness: lightness, chroma: chroma, hueDegrees: nh)
			if wcagContrastRatio(cand, cardHex) >= minContrast {
				return cand
			}
			if (isDark && lightness >= 0.95) || (!isDark && lightness <= 0.12) {
				chroma *= 0.82
			}
		}
		return isDark ? "#F4F4F6" : "#1C1C1E"
	}

	// MARK: Surface, Accent & Badge Derivation

	public static func computeHarmonyAccent(
		seedHue: Double,
		tintStrength: Double,
		harmony: AccentHarmony,
		cardHex: String,
		isDark: Bool
	) -> OKLCHAccentPair {
		if clampTintStrength(tintStrength) <= 1.0 && harmony == .matched {
			return OKLCHAccentPair(
				primary: isDark ? "#0A84FF" : "#086AEE",
				secondary: isDark ? "#64D2FF" : "#30B0C7"
			)
		}
		let targetHue = normalizeHue(seedHue + harmony.hueOffsetDegrees)
		let baseC = isDark ? 0.140 : 0.160
		let primary = solveAccessible(hue: targetHue, baseChroma: baseC, against: cardHex, isDark: isDark, minContrast: 4.85)
		let secondary = solveAccessible(
			hue: normalizeHue(targetHue + 24.0),
			baseChroma: isDark ? 0.095 : 0.105,
			against: cardHex,
			isDark: isDark,
			minContrast: 3.6
		)
		return OKLCHAccentPair(primary: primary, secondary: secondary)
	}

	public static func adaptAccentForSurface(
		rawHex: String,
		cardHex: String,
		isDark: Bool
	) -> OKLCHAccentPair {
		let oklch = hexToOklch(rawHex)
		let primary = solveAccessible(hue: oklch.h, baseChroma: oklch.C, against: cardHex, isDark: isDark, minContrast: 4.85)
		let secondary = solveAccessible(
			hue: normalizeHue(oklch.h + 20.0),
			baseChroma: min(max(oklch.C * 0.78, 0.012), 0.14),
			against: cardHex,
			isDark: isDark,
			minContrast: 3.6
		)
		return OKLCHAccentPair(primary: primary, secondary: secondary)
	}

	public static func deriveSurface(
		hue: Double,
		tintStrength: Double,
		harmony: AccentHarmony = .matched,
		accentMode: AccentSelectionMode = .harmony,
		customAccentHex: String? = nil,
		isDark: Bool
	) -> OKLCHDerivedSurface {
		let clampedTint = clampTintStrength(tintStrength)
		let list: String
		let card: String
		let toolbar: String
		let text: String
		let secondaryText: String
		let hairline: String

		if clampedTint <= 1.0 {
			if isDark {
				list = "#000000"
				card = "#1C1C1E"
				toolbar = "#141416"
				text = "#FFFFFF"
				secondaryText = "#98989F"
				hairline = "#38383A"
			} else {
				list = "#F2F2F7"
				card = "#FFFFFF"
				toolbar = "#F2F2F7"
				text = "#000000"
				secondaryText = "#6C6C70"
				hairline = "#D1D1D6"
			}
		} else {
			let nh = normalizeHue(hue)
			let tf = clampedTint / 100.0
			if isDark {
				list = oklchToHex(lightness: 0.175 + 0.020 * tf, chroma: 0.008 + 0.028 * tf, hueDegrees: nh)
				card = oklchToHex(lightness: 0.228 + 0.022 * tf, chroma: 0.009 + 0.030 * tf, hueDegrees: nh)
				toolbar = oklchToHex(lightness: 0.198 + 0.020 * tf, chroma: 0.008 + 0.026 * tf, hueDegrees: nh)
				text = solveAccessible(hue: nh, baseChroma: min(0.014 * tf, 0.014), against: card, isDark: true, minContrast: 11.0)
				secondaryText = solveAccessible(hue: nh, baseChroma: min(0.024 * tf, 0.022), against: card, isDark: true, minContrast: 5.5)
				hairline = oklchToHex(lightness: 0.320 + 0.025 * tf, chroma: 0.010 + 0.024 * tf, hueDegrees: nh)
			} else {
				list = oklchToHex(lightness: 0.942 - 0.032 * tf, chroma: 0.008 + 0.032 * tf, hueDegrees: nh)
				card = oklchToHex(lightness: 0.985 - 0.014 * tf, chroma: 0.004 + 0.016 * tf, hueDegrees: nh)
				toolbar = oklchToHex(lightness: 0.930 - 0.028 * tf, chroma: 0.007 + 0.026 * tf, hueDegrees: nh)
				text = solveAccessible(hue: nh, baseChroma: min(0.020 * tf, 0.020), against: card, isDark: false, minContrast: 11.0)
				secondaryText = solveAccessible(hue: nh, baseChroma: min(0.028 * tf, 0.024), against: card, isDark: false, minContrast: 5.5)
				hairline = oklchToHex(lightness: 0.842 - 0.038 * tf, chroma: 0.010 + 0.024 * tf, hueDegrees: nh)
			}
		}

		let accentPair: OKLCHAccentPair
		if accentMode == .custom, let rawHex = customAccentHex, parseHex(rawHex) != nil {
			accentPair = adaptAccentForSurface(rawHex: rawHex, cardHex: card, isDark: isDark)
		} else {
			accentPair = computeHarmonyAccent(seedHue: hue, tintStrength: clampedTint, harmony: harmony, cardHex: card, isDark: isDark)
		}

		return OKLCHDerivedSurface(
			list: list,
			card: card,
			toolbar: toolbar,
			text: text,
			secondaryText: secondaryText,
			hairline: hairline,
			accent: accentPair.primary,
			secondaryAccent: accentPair.secondary
		)
	}

	/// Derives mathematically linked badge hues from the active seed hue and harmony offset
	/// using Ambrosia's per-category angle offsets (+0 rating, +85 fandom, +175 warning).
	public static func computeHarmonyBadgeHexes(
		seedHue: Double,
		harmony: AccentHarmony,
		cardHex: String,
		isDark: Bool
	) -> OKLCHBadgeHueTriple {
		let baseHue = normalizeHue(seedHue + harmony.hueOffsetDegrees)
		let chroma = isDark ? 0.135 : 0.140
		let rating = solveAccessible(hue: baseHue, baseChroma: chroma, against: cardHex, isDark: isDark, minContrast: 4.6)
		let warning = solveAccessible(hue: normalizeHue(baseHue + 175.0), baseChroma: chroma, against: cardHex, isDark: isDark, minContrast: 4.6)
		let fandom = solveAccessible(hue: normalizeHue(baseHue + 85.0), baseChroma: chroma * 0.85, against: cardHex, isDark: isDark, minContrast: 4.6)
		return OKLCHBadgeHueTriple(rating: rating, warning: warning, fandom: fandom)
	}
}
