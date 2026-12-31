//
//  ArticleThemeOverrides.swift
//  NetNewsWire
//
//  Created for Settings → Articles → Theme → Font & Color Overrides.
//  Copyright © 2026 Ranchero Software, LLC. All rights reserved.
//

import Foundation

/// User-chosen overrides for the reader view's typography and colors, layered on top
/// of whichever article theme (default or imported .nnwtheme) is currently active.
///
/// Every property is optional and independently nil-able: nil means "use whatever the
/// current theme specifies," so a person can override just the font size, say, while
/// leaving colors and line height alone. This intentionally mirrors how
/// AppDefaults.showFeedNameInReaderView / blockSwipesWhenBarsHidden already model a
/// single settings-driven toggle layered on top of theme-agnostic rendering -- see
/// ArticleRenderer.styleString(), which is where cssOverrideBlock gets appended.
///
/// Each color has an independent dark-mode variant (`*DarkHex`). When a dark variant
/// isn't set, the light value is used for both, so existing single-color preferences
/// keep behaving exactly as before rather than silently losing their color in dark
/// mode. Font family/size/line height have no dark variant -- they're not
/// appearance-dependent.
public struct ArticleThemeOverrides: Codable, Equatable, Sendable {

	/// Targets `.articleBody` prose specifically. Named `serifFontFamilyName` (rather
	/// than the original single `fontFamilyName`) because the override now has two
	/// independent font roles -- see `sansFontFamilyName` below for why.
	public var serifFontFamilyName: String?

	/// Targets UI chrome text (feedlink/byline/dateline/footer), not the fic prose.
	/// Split out from the original single font override, whose `body, .articleBody`
	/// selector reached chrome incidentally: none of the 30+ bundled themes mark their
	/// own chrome-text rules `!important`, so the old override always won there too,
	/// by accident rather than by design. Making the two roles explicit means a person
	/// can now choose them independently, which the old single property couldn't do at
	/// all -- this is new capability, not just a rename.
	public var sansFontFamilyName: String?

	public var fontSize: Double?
	public var lineHeight: Double?
	public var paragraphSpacing: Double?  // em
	public var paragraphIndent: Double?   // em

	/// px. Left/right inset on `body` (see `cssOverrideBlock`'s comment on the
	/// corrected selector -- `.articleContent`/`.barContent` don't exist in the
	/// default template; only `body`'s own iOS-only padding rule does).
	public var marginHorizontal: Double?
	/// px. Top inset on `#bodyContainer`.
	public var marginTop: Double?

	public var justifyText: Bool?
	public var hyphenate: Bool?

	/// When true, suppresses author-provided AO3 work skins (`#workskin style`, `#workskin` custom CSS),
	/// neutralizing custom fonts, colors, and layout rules (matching AO3's native "Hide Creator's Style").
	public var hideAuthorStyle: Bool?

	public var textColorHex: String?
	public var textColorDarkHex: String?
	public var backgroundColorHex: String?
	public var backgroundColorDarkHex: String?
	public var linkColorHex: String?
	public var linkColorDarkHex: String?

	public init(serifFontFamilyName: String? = nil, sansFontFamilyName: String? = nil, fontSize: Double? = nil, lineHeight: Double? = nil, paragraphSpacing: Double? = nil, paragraphIndent: Double? = nil, marginHorizontal: Double? = nil, marginTop: Double? = nil, justifyText: Bool? = nil, hyphenate: Bool? = nil, hideAuthorStyle: Bool? = nil, textColorHex: String? = nil, textColorDarkHex: String? = nil, backgroundColorHex: String? = nil, backgroundColorDarkHex: String? = nil, linkColorHex: String? = nil, linkColorDarkHex: String? = nil) {
		self.serifFontFamilyName = serifFontFamilyName
		self.sansFontFamilyName = sansFontFamilyName
		self.fontSize = fontSize
		self.lineHeight = lineHeight
		self.paragraphSpacing = paragraphSpacing
		self.paragraphIndent = paragraphIndent
		self.marginHorizontal = marginHorizontal
		self.marginTop = marginTop
		self.justifyText = justifyText
		self.hyphenate = hyphenate
		self.hideAuthorStyle = hideAuthorStyle
		self.textColorHex = textColorHex
		self.textColorDarkHex = textColorDarkHex
		self.backgroundColorHex = backgroundColorHex
		self.backgroundColorDarkHex = backgroundColorDarkHex
		self.linkColorHex = linkColorHex
		self.linkColorDarkHex = linkColorDarkHex
	}

	/// `fontFamilyName` was the pre-existing single property (targeted `body,
	/// .articleBody`, reaching chrome incidentally). Decoding old persisted JSON that
	/// still has this key maps it onto the new `serifFontFamilyName` -- prose is what
	/// people were actually adjusting when they set it, since chrome's font mostly
	/// wasn't independently visible before this change existed to separate them.
	private enum CodingKeys: String, CodingKey {
		case serifFontFamilyName = "fontFamilyName"
		case sansFontFamilyName
		case fontSize
		case lineHeight
		case paragraphSpacing
		case paragraphIndent
		case marginHorizontal
		case marginTop
		case justifyText
		case hyphenate
		case hideAuthorStyle
		case textColorHex
		case textColorDarkHex
		case backgroundColorHex
		case backgroundColorDarkHex
		case linkColorHex
		case linkColorDarkHex
	}

	public var isEmpty: Bool {
		serifFontFamilyName == nil && sansFontFamilyName == nil
			&& fontSize == nil && lineHeight == nil && paragraphSpacing == nil && paragraphIndent == nil
			&& marginHorizontal == nil && marginTop == nil
			&& justifyText == nil && hyphenate == nil && hideAuthorStyle == nil
			&& textColorHex == nil && textColorDarkHex == nil
			&& backgroundColorHex == nil && backgroundColorDarkHex == nil
			&& linkColorHex == nil && linkColorDarkHex == nil
	}

	/// Reasonable bounds for the Settings sliders. Below/above these the reader view
	/// either becomes unreadable or the layout breaks down (long lines, clipped chrome).
	public static let fontSizeRange: ClosedRange<Double> = 12...32
	public static let lineHeightRange: ClosedRange<Double> = 1.0...2.2
	public static let paragraphSpacingRange: ClosedRange<Double> = 0...3.0
	public static let paragraphIndentRange: ClosedRange<Double> = 0...3.0
	public static let marginHorizontalRange: ClosedRange<Double> = 0...80
	public static let marginTopRange: ClosedRange<Double> = 0...80

	/// A font the override pickers offer. The list is deliberately short and limited to
	/// fonts iOS itself provides to web content (plus the system-font keywords). Any other
	/// font is a theme's job: themes can load whatever they like with `@import`, and a
	/// person who wants one picks a theme that uses it. Fonts Apple licenses only for the
	/// Books app (Athelas, Canela, Proxima Nova, Publico, Seravek) are not available to
	/// WebKit and were removed from the list.
	///
	/// `id` is the value persisted in `serifFontFamilyName`/`sansFontFamilyName`. The
	/// values match what earlier versions stored, so existing preferences keep working.
	/// `cssStack` is the complete, already-valid `font-family` value, with fallbacks so a
	/// missing font degrades to something close instead of the browser default.
	public struct FontChoice: Equatable, Sendable, Identifiable {
		public let id: String
		public let displayName: String
		public let cssStack: String

		/// The fonts offered, in display order. The same list serves the prose (serif) and
		/// chrome (sans) pickers.
		public static let all: [FontChoice] = [
			FontChoice(id: "Avenir Next", displayName: "Avenir Next", cssStack: "\"Avenir Next\", \"Helvetica Neue\", sans-serif"),
			FontChoice(id: "Charter", displayName: "Charter", cssStack: "Charter, Georgia, serif"),
			FontChoice(id: "Georgia", displayName: "Georgia", cssStack: "Georgia, \"Times New Roman\", serif"),
			FontChoice(id: "Helvetica Neue", displayName: "Helvetica Neue", cssStack: "\"Helvetica Neue\", Helvetica, Arial, sans-serif"),
			FontChoice(id: "Iowan Old Style", displayName: "Iowan", cssStack: "\"Iowan Old Style\", Palatino, Georgia, serif"),
			FontChoice(id: "New York", displayName: "New York", cssStack: "ui-serif, \"New York\", Georgia, serif"),
			FontChoice(id: "Palatino", displayName: "Palatino", cssStack: "Palatino, \"Palatino Linotype\", Georgia, serif"),
			FontChoice(id: "-apple-system", displayName: "San Francisco", cssStack: "-apple-system, system-ui, \"Helvetica Neue\", sans-serif"),
			FontChoice(id: "Times New Roman", displayName: "Times New Roman", cssStack: "\"Times New Roman\", Times, serif")
		]

		/// The choice for a persisted name, or nil for a name that is not offered (an old
		/// Books-only font, or a value that did not come from the picker).
		public static func choice(forStoredName name: String?) -> FontChoice? {
			guard let name else {
				return nil
			}
			return all.first { $0.id == name }
		}
	}

	/// Hand-maintained allowlist of chrome-text selectors, because class names for
	/// chrome aren't standardized across themes. `.headerContainer`, `.header`,
	/// `.feedlink`, `.articleDateline` and `.articleDatelineTitle` are the default
	/// template's chrome (the `System` theme and the generated header-table themes use
	/// them); the `.letter-*` names belong to Vintage Letter Green, which now ships
	/// only through the gallery but can be installed. Themes that read
	/// `--nnw-font-chrome` do not depend on this list. It is not a general mechanism for
	/// every theme's own bespoke chrome, which is the known fragile part of this design.
	private static let chromeSelectors = """
	.headerContainer, .header, .feedlink, .articleDateline, .articleDatelineTitle, \
	.letter-header, .letter-byline, .letter-source, .letter-dateline
	"""

	/// CSS appended after the current theme's own stylesheet. `!important` is required
	/// here, not just convenient: this has to win regardless of the specificity or
	/// declaration order any given theme -- including third-party imported .nnwtheme
	/// files this code has never seen -- happens to use for `body`/`a` rules.
	///
	/// Every included theme's stylesheet.css declares its own `line-height` directly
	/// on `.articleBody` (the actual content wrapper div every theme renders text
	/// into -- see Themes/*/template.html), and only `line-height`, not
	/// font-family/size/color. A directly-declared property on an element always wins
	/// over an inherited one regardless of `!important` (inheritance only applies when
	/// nothing more specific targets the element at all), so a body-only override is
	/// silently shadowed for line-height specifically while font/size/color still work.
	/// `.articleBody` is targeted alongside `body` (and `.articleBody a` alongside `a`)
	/// so this can't be shadowed by any current or future theme's own rules.
	///
	/// Dark-mode color variants are emitted as a `@media (prefers-color-scheme: dark)`
	/// block layered after the light-mode rules, so they react live to system
	/// appearance changes without any Swift-side trait-collection plumbing.
	public var cssOverrideBlock: String { cssOverrideBlock(themeCSS: nil) }

	/// Text blocks inside the AO3 work skin that justify/ragged-right applies to, minus
	/// anything the author aligned deliberately.
	private static let workskinTextBlockSelectors: String = {
		let exclusions = ":not([align]):not(.center):not(.centre):not(.centered):not([style*=\"text-align\"])"
		return ["p", "li", "blockquote", "dd"]
			.map { "#bodyContainer #workskin \($0)\(exclusions)" }
			.joined(separator: ",\n")
	}()

	private static func clamped(_ value: Double?, to range: ClosedRange<Double>) -> Double? {
		guard let value, value.isFinite else {
			return nil
		}
		return min(max(value, range.lowerBound), range.upperBound)
	}

	/// The string when it is a `#` followed by 3, 4, 6 or 8 hex digits, otherwise nil.
	private static func validHex(_ hex: String?) -> String? {
		guard let hex, hex.range(of: #"^#([0-9A-Fa-f]{3,4}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$"#, options: .regularExpression) != nil else {
			return nil
		}
		return hex
	}

	/// True when the theme declares its own `--gx` horizontal inset variable (shape B and
	/// the migrated Nectar bundles). Such a theme gets the horizontal-margin override as
	/// `--gx`; one without it (the NetNewsWire-origin bundles) gets it as `body` padding.
	private static func usesInsetVariable(_ css: String?) -> Bool {
		guard let css else { return false }
		return css.range(of: #"--gx\s*:"#, options: .regularExpression) != nil
	}

	/// Prose, summary and notes links only. Preface tag links, series links and the
	/// title/header links are excluded by construction: there is no bare `a` selector.
	private static let proseLinkExclusions = ":not(#ao3Preface a):not(#ao3SyntheticPreface a):not(#ao3SeriesFooter a):not(.ao3ChapterCommentBox a):not(.nectarButton)"
	private static var proseLinkSelectors: String {
		["", ":link", ":visited"].map { ".articleBody a\($0)\(proseLinkExclusions)" }.joined(separator: ", ")
	}

	/// Same as `cssOverrideBlock`, but aware of the active theme's CSS so the
	/// horizontal-margin override can target `--gx` for themes that declare it.
	/// Pass `ArticleTheme.css ?? ArticleRenderer.defaultStyleSheet`.
	public func cssOverrideBlock(themeCSS: String?) -> String {
		guard !isEmpty else { return "" }
		let usesInset = Self.usesInsetVariable(themeCSS)

		// Everything interpolated below is checked first, because these values come from
		// persisted preferences (including a restored backup) and go into CSS verbatim.
		// Fonts must be one of `FontChoice.all`; colors must be `#` hex; numbers are
		// clamped to the slider ranges. Anything else is treated as not set.
		let serifStack = FontChoice.choice(forStoredName: serifFontFamilyName)?.cssStack
		let sansStack = FontChoice.choice(forStoredName: sansFontFamilyName)?.cssStack
		let fontSize = Self.clamped(self.fontSize, to: Self.fontSizeRange)
		let lineHeight = Self.clamped(self.lineHeight, to: Self.lineHeightRange)
		let paragraphSpacing = Self.clamped(self.paragraphSpacing, to: Self.paragraphSpacingRange)
		let paragraphIndent = Self.clamped(self.paragraphIndent, to: Self.paragraphIndentRange)
		let marginHorizontal = Self.clamped(self.marginHorizontal, to: Self.marginHorizontalRange)
		let marginTop = Self.clamped(self.marginTop, to: Self.marginTopRange)
		let textColorHex = Self.validHex(self.textColorHex)
		let textColorDarkHex = Self.validHex(self.textColorDarkHex)
		let backgroundColorHex = Self.validHex(self.backgroundColorHex)
		let backgroundColorDarkHex = Self.validHex(self.backgroundColorDarkHex)
		let linkColorHex = Self.validHex(self.linkColorHex)
		let linkColorDarkHex = Self.validHex(self.linkColorDarkHex)

		var css = ""

		// Variable block. Tokenized themes read these (see nnwtheme-format.md); the
		// `!important` ones must beat the theme's own `:root` declarations.
		// `--nnw-prose-size` is our own variable, so it is not `!important`.
		var rootDeclarations = [String]()
		if let fontSize {
			rootDeclarations.append("--nnw-prose-size: \(fontSize)px;")
			rootDeclarations.append("font-size: \(fontSize)px !important;")
		}
		if let backgroundColorHex {
			rootDeclarations.append("--nnw-bg: \(backgroundColorHex) !important;")
		}
		if let textColorHex {
			rootDeclarations.append("--nnw-ink: \(textColorHex) !important;")
		}
		if let linkColorHex {
			rootDeclarations.append("--nnw-link: \(linkColorHex) !important;")
		}
		if let sansStack {
			rootDeclarations.append("--nnw-font-chrome: \(sansStack) !important;")
		}
		if usesInset, let marginHorizontal {
			rootDeclarations.append("--gx: \(marginHorizontal)px !important;")
		}
		if !rootDeclarations.isEmpty {
			css += ":root {\n\t\(rootDeclarations.joined(separator: "\n\t"))\n}\n"
		}

		var bodyDeclarations = [String]()
		if let serifStack {
			bodyDeclarations.append("font-family: \(serifStack) !important;")
		}
		if let fontSize {
			bodyDeclarations.append("font-size: \(fontSize)px !important;")
		}
		if let lineHeight {
			bodyDeclarations.append("line-height: \(lineHeight) !important;")
		}
		if let textColorHex {
			bodyDeclarations.append("color: \(textColorHex) !important;")
		}
		if let backgroundColorHex {
			bodyDeclarations.append("background-color: \(backgroundColorHex) !important;")
		}

		if !bodyDeclarations.isEmpty {
			css += "body, .articleBody {\n\t\(bodyDeclarations.joined(separator: "\n\t"))\n}\n"
		}

		var chromeDeclarations = [String]()
		if let sansStack {
			chromeDeclarations.append("font-family: \(sansStack) !important;")
		}
		if !chromeDeclarations.isEmpty {
			css += "\(Self.chromeSelectors) {\n\t\(chromeDeclarations.joined(separator: "\n\t"))\n}\n"
		}

		var paragraphDeclarations = [String]()
		if let paragraphSpacing {
			paragraphDeclarations.append("margin-bottom: \(paragraphSpacing)em !important;")
		}
		if let paragraphIndent {
			paragraphDeclarations.append("text-indent: \(paragraphIndent)em !important;")
		}
		if !paragraphDeclarations.isEmpty {
			css += ".articleBody p {\n\t\(paragraphDeclarations.joined(separator: "\n\t"))\n}\n"
		}

		// Alignment and hyphenation are separate lists because they reach the work skin
		// differently (see below).
		var alignmentDeclarations = [String]()
		var hyphenDeclarations = [String]()
		if justifyText == true {
			alignmentDeclarations.append("text-align: justify !important;")
		} else if justifyText == false {
			// Explicit off beats any theme (bundled or imported) whose own stylesheet.css
			// sets text-align: justify directly on .articleBody -- without this, "off"
			// only ever meant "don't add justify," never "remove it," so a theme that
			// justifies natively couldn't be overridden to ragged-right at all.
			alignmentDeclarations.append("text-align: left !important;")
		}
		if hyphenate == true {
			hyphenDeclarations.append("hyphens: auto !important;")
			hyphenDeclarations.append("-webkit-hyphens: auto !important;")
		} else if hyphenate == false {
			// Explicit off beats stylesheet.css's iOS-only @supports block, which
			// hardcodes -webkit-hyphens: auto unconditionally for the default theme
			// (see Shared/Article Rendering/stylesheet.css) -- an override the person
			// never touched shouldn't silently re-enable hyphenation for them.
			hyphenDeclarations.append("hyphens: none !important;")
			hyphenDeclarations.append("-webkit-hyphens: none !important;")
		}
		let articleBodyDeclarations = alignmentDeclarations + hyphenDeclarations
		if !articleBodyDeclarations.isEmpty {
			css += ".articleBody {\n\t\(articleBodyDeclarations.joined(separator: "\n\t"))\n}\n"
		}
		// #workskin content sits inside #bodyContainer (see template.html) and AO3 work
		// skins are commonly authored with their own !important text-align/hyphens rules
		// scoped under #workskin -- a single-ID selector like that beats a plain
		// .articleBody rule even when both sides use !important, because ID specificity
		// outranks class specificity regardless of source order. #bodyContainer #workskin
		// uses two IDs, which outranks any #workskin .foo rule no matter how many classes
		// it chains.
		//
		// Hyphenation is inherited and harmless, so it goes on every descendant. Alignment
		// goes only on text blocks, and skips anything the author centered or aligned on
		// purpose (the `align` attribute, a center class, an inline text-align), so turning
		// justify on or off never moves centered dividers, poems or headings.
		if !hyphenDeclarations.isEmpty {
			css += "#bodyContainer #workskin, #bodyContainer #workskin * {\n\t\(hyphenDeclarations.joined(separator: "\n\t"))\n}\n"
		}
		if !alignmentDeclarations.isEmpty {
			css += "\(Self.workskinTextBlockSelectors) {\n\t\(alignmentDeclarations.joined(separator: "\n\t"))\n}\n"
		}

		// hideAuthorStyle is enforced in DOM/JS via #nectarState[data-hide-author-style="true"]
		// and stripStyles() in Shared/Article Rendering/main.js, which removes the preceding
		// AO3 <style> sibling and #workskin inline style attributes without flattening semantic
		// headings, blockquotes, or horizontal rules.

		if let linkColorHex {
			// Plain colored, underlined link: strips fills, borders and shadows so a
			// filled-link theme cannot leave text and fill disagreeing.
			css += "\(Self.proseLinkSelectors) {\n\tcolor: \(linkColorHex) !important;\n\tbackground: none !important;\n\tborder: 0 !important;\n\tbox-shadow: none !important;\n\ttext-shadow: none !important;\n\ttext-decoration: underline !important;\n}\n"
		}

		// Horizontal/top margin overrides. .articleContent/.barContent don't exist in
		// the default template.html (grep-confirmed, zero matches repo-wide) -- the
		// real horizontal inset on the default theme is body's own iOS-only padding
		// rule (Shared/Article Rendering/stylesheet.css, inside the
		// @supports (-webkit-touch-callout: none) block). marginBottom is
		// deliberately not implemented in this pass: no footer element exists in the
		// default template.html at all, so there's nothing correct to target without
		// inventing a selector the same way the margin properties themselves were
		// originally invented against.
		if let marginHorizontal, !usesInset {
			css += "body {\n\tpadding-left: \(marginHorizontal)px !important; padding-right: \(marginHorizontal)px !important;\n}\n"
		}
		if let marginTop {
			css += "#bodyContainer {\n\tpadding-top: \(marginTop)px !important;\n}\n"
		}

		var darkDeclarations = [String]()
		if let dark = textColorDarkHex ?? textColorHex {
			darkDeclarations.append("color: \(dark) !important;")
		}
		if let dark = backgroundColorDarkHex ?? backgroundColorHex {
			darkDeclarations.append("background-color: \(dark) !important;")
		}
		var darkCSS = ""
		var darkRootDeclarations = [String]()
		if let dark = backgroundColorDarkHex ?? backgroundColorHex {
			darkRootDeclarations.append("--nnw-bg: \(dark) !important;")
		}
		if let dark = textColorDarkHex ?? textColorHex {
			darkRootDeclarations.append("--nnw-ink: \(dark) !important;")
		}
		if let dark = linkColorDarkHex ?? linkColorHex {
			darkRootDeclarations.append("--nnw-link: \(dark) !important;")
		}
		if !darkRootDeclarations.isEmpty {
			darkCSS += ":root {\n\t\(darkRootDeclarations.joined(separator: "\n\t"))\n}\n"
		}
		if !darkDeclarations.isEmpty {
			darkCSS += "body, .articleBody {\n\t\(darkDeclarations.joined(separator: "\n\t"))\n}\n"
		}
		if let dark = linkColorDarkHex ?? linkColorHex {
			if linkColorHex == nil {
				darkCSS += "\(Self.proseLinkSelectors) {\n\tcolor: \(dark) !important;\n\tbackground: none !important;\n\tborder: 0 !important;\n\tbox-shadow: none !important;\n\ttext-shadow: none !important;\n\ttext-decoration: underline !important;\n}\n"
			} else {
				darkCSS += "\(Self.proseLinkSelectors) {\n\tcolor: \(dark) !important;\n}\n"
			}
		}
		if !darkCSS.isEmpty {
			css += "@media (prefers-color-scheme: dark) {\n\(darkCSS)}\n"
		}

		return css
	}
}
