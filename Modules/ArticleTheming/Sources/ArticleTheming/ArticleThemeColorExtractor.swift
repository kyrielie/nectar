//
//  ArticleThemeColorExtractor.swift
//  NetNewsWire
//
//  Copyright © 2026 Ranchero Software, LLC. All rights reserved.
//

import UIKit
import HexColor
import AppChrome

/// Precedence: explicit override (if set) -> the theme's measured color
/// (`ArticleThemeColorStore`: memory, disk cache, bundled table) -> the neutral
/// black/white fallback below. Shared by `WebViewController.resolvedArticleColors(isDark:)`
/// (real reader, reads the persisted override) and `ArticleThemePreviewWebView.updateUIView()`
/// (Settings preview, reads in-progress unsaved override state) so both agree on the same
/// precedence instead of the preview re-deriving it and risking drift.
public enum ArticleResolvedColors {
	public static func resolved(theme: ArticleTheme, isDark: Bool, overrideBackgroundColorHex: String?, overrideBackgroundColorDarkHex: String?) -> (background: UIColor, text: UIColor) {
		let themeColors = ArticleThemeColorStore.colors(for: theme)
		let background: UIColor
		if isDark, let hex = overrideBackgroundColorDarkHex ?? overrideBackgroundColorHex, let overrideColor = UIColor(cssHex: hex) {
			background = overrideColor
		} else if !isDark, let hex = overrideBackgroundColorHex, let overrideColor = UIColor(cssHex: hex) {
			background = overrideColor
		} else {
			background = isDark ? themeColors.backgroundColorDark : themeColors.backgroundColor
		}
		let text = isDark ? themeColors.textColorDark : themeColors.textColor
		return (background, text)
	}

	// `current(isDark:)` (the AppDefaults-reading convenience wrapper) lives in
	// the app target now, as an extension on this enum -- see
	// iOS/Article/ArticleResolvedColors+Current.swift (Modularization Stage 0b).
	// This package only owns the pure, parameterized computation; the app
	// target supplies the live globals (current theme, current overrides).
}

/// Neutral fallback colors and dark-block detection behind `ArticleThemeColorStore`.
/// Real theme colors are measured by `ArticleThemeColorProbe` and served from
/// `ArticleThemeColorStore` (memory, disk cache, or bundled `ThemeColorTable.json`).
/// The legacy regex CSS color scanner was retired once the probe pipeline stabilized
/// (see `docs/article-color-pipeline.md`).
public enum ArticleThemeColorExtractor {

	public struct ThemeColors {
		public var textColor: UIColor
		public var textColorDark: UIColor
		public var backgroundColor: UIColor
		public var backgroundColorDark: UIColor
		public var linkColor: UIColor
		public var linkColorDark: UIColor

		/// Whether the theme's own stylesheet declares an
		/// `@media (prefers-color-scheme: dark)` block (or, once measured, whether
		/// page, ink, or link differs between light and dark).
		public var hasDarkModeVariant: Bool
	}

	/// Returns neutral black-on-white (light) / white-on-black (dark) fallback colors
	/// used only before `ArticleThemeColorProbe` has measured a non-bundled theme.
	public static func colors(for theme: ArticleTheme) -> ThemeColors {
		return colors(css: theme.ownStylesheet ?? theme.css)
	}

	/// Same neutral fallback as `colors(for:)`, taking raw CSS directly for unit tests.
	static func colors(css rawCSSInput: String?) -> ThemeColors {
		return ThemeColors(
			textColor: .black,
			textColorDark: .white,
			backgroundColor: .white,
			backgroundColorDark: .black,
			linkColor: .systemBlue,
			linkColorDark: .systemBlue,
			hasDarkModeVariant: declaresDarkBlock(rawCSSInput)
		)
	}

	/// True when `css` declares an `@media (prefers-color-scheme: dark)` block, after
	/// stripping comments and `@supports` blocks. Meant for a theme's own stylesheet
	/// (`ArticleTheme.ownStylesheet`), not the composed CSS: `core.css` carries a dark
	/// block of its own, which would otherwise make the answer true for every theme.
	static func declaresDarkBlock(_ css: String?) -> Bool {
		guard let css else {
			return false
		}
		let stripped = stripBraceBlocks(stripComments(css))
		let (_, darkBlocks) = extractBraceBlocks(in: stripped, openerPattern: #"@media\s*\(\s*prefers-color-scheme:\s*dark\s*\)\s*\{"#)
		return !darkBlocks.isEmpty
	}

	// MARK: - CSS pre-processing

	private static func stripComments(_ css: String) -> String {
		css.replacingOccurrences(of: #"/\*[\s\S]*?\*/"#, with: "", options: .regularExpression)
	}

	/// Removes every top-level `@supports (...) { ... }` block (brace-matched) from
	/// `css`, leaving everything else in place. Also matches the `@supports not
	/// (...)` form.
	static func stripBraceBlocks(_ css: String) -> String {
		extractBraceBlocks(in: css, openerPattern: #"@supports\s+(?:not\s+)?[^{]+\{"#).stripped
	}

	/// Finds every top-level block matching `openerPattern` (a regex ending in
	/// `\{`), in source order, and returns both their inner contents and `css`
	/// with all of them removed.
	static func extractBraceBlocks(in css: String, openerPattern: String) -> (stripped: String, blocks: [String]) {
		var result = ""
		var blocks = [String]()
		var searchStart = css.startIndex

		while searchStart < css.endIndex,
			  let openerRange = css.range(of: openerPattern, options: .regularExpression, range: searchStart..<css.endIndex) {
			result += css[searchStart..<openerRange.lowerBound]

			guard let openBraceIndex = css[openerRange].lastIndex(of: "{") else { break }
			var depth = 1
			var index = css.index(after: openBraceIndex)
			let contentStart = index
			var closeIndex: String.Index?

			while index < css.endIndex {
				if css[index] == "{" {
					depth += 1
				} else if css[index] == "}" {
					depth -= 1
					if depth == 0 {
						closeIndex = index
						break
					}
				}
				index = css.index(after: index)
			}

			guard let closeIndex else { break }

			blocks.append(String(css[contentStart..<closeIndex]))
			searchStart = css.index(after: closeIndex)
		}

		result += css[searchStart..<css.endIndex]
		return (result, blocks)
	}
}
