//
//  ArticleThemeOverridesTests.swift
//  ArticleThemingTests
//
//  Exercises ArticleThemeOverrides.cssOverrideBlock(themeCSS:) directly:
//  ArticleTheme needs Bundle.main resources and is not usable in this target
//  (see ArticleThemingSmokeTests), so the theme CSS is passed in as a string.
//

import Testing
import Foundation
@testable import ArticleTheming

struct ArticleThemeOverridesTests {

	private static let tokenizedThemeCSS = ":root { --gx: 20px; --nnw-bg: #fff; }"
	private static let legacyThemeCSS = "body { padding: 0 16px; }"

	/// Splits a CSS string into the selector lists that precede each `{`.
	private static func selectorLists(in css: String) -> [String] {
		css.components(separatedBy: "{").dropLast().map { chunk in
			let afterBrace = chunk.components(separatedBy: "}").last ?? chunk
			return afterBrace.trimmingCharacters(in: .whitespacesAndNewlines)
		}
	}

	@Test func emptyOverridesProduceEmptyString() {
		let overrides = ArticleThemeOverrides()
		#expect(overrides.isEmpty)
		#expect(overrides.cssOverrideBlock(themeCSS: Self.tokenizedThemeCSS).isEmpty)
		#expect(overrides.cssOverrideBlock(themeCSS: nil).isEmpty)
		#expect(overrides.cssOverrideBlock.isEmpty)
	}

	@Test func isEmptyIsFalseForAnySingleProperty() {
		#expect(!ArticleThemeOverrides(fontSize: 18).isEmpty)
		#expect(!ArticleThemeOverrides(marginHorizontal: 10).isEmpty)
		#expect(!ArticleThemeOverrides(linkColorDarkHex: "#abcdef").isEmpty)
	}

	@Test func propertyWithoutThemeCSSMatchesNilThemeCSS() {
		let overrides = ArticleThemeOverrides(fontSize: 18, textColorHex: "#111111")
		#expect(overrides.cssOverrideBlock == overrides.cssOverrideBlock(themeCSS: nil))
	}

	@Test func fontSizeEmitsProseSizeVariableWithoutImportant() {
		let css = ArticleThemeOverrides(fontSize: 18).cssOverrideBlock(themeCSS: nil)
		#expect(css.contains("--nnw-prose-size: 18.0px;"))
		#expect(!css.contains("--nnw-prose-size: 18.0px !important"))
		// Legacy rule stays for untokenized themes.
		#expect(css.contains("font-size: 18.0px !important;"))
	}

	@Test func colorOverridesEmitImportantTokens() {
		let overrides = ArticleThemeOverrides(textColorHex: "#111111", backgroundColorHex: "#eeeeee", linkColorHex: "#0000ff")
		let css = overrides.cssOverrideBlock(themeCSS: nil)
		#expect(css.contains("--nnw-bg: #eeeeee !important;"))
		#expect(css.contains("--nnw-ink: #111111 !important;"))
		#expect(css.contains("--nnw-link: #0000ff !important;"))
		#expect(css.hasPrefix(":root {"))
	}

	@Test func sansFontEmitsChromeVariableAndKeepsLegacyAllowlist() {
		let css = ArticleThemeOverrides(sansFontFamilyName: "Avenir Next").cssOverrideBlock(themeCSS: nil)
		#expect(css.contains("--nnw-font-chrome: \"Avenir Next\", \"Helvetica Neue\", sans-serif !important;"))
		#expect(css.contains(".letter-header"))
		#expect(css.contains(".feedlink"))
	}

	@Test func serifFontEmitsAFullFallbackStack() {
		let css = ArticleThemeOverrides(serifFontFamilyName: "Charter").cssOverrideBlock(themeCSS: nil)
		#expect(css.contains("font-family: Charter, Georgia, serif !important;"))
	}

	@Test func systemFontKeywordIsNeverQuoted() {
		// Quoted, `-apple-system` would be looked up as a family name instead of selecting
		// the system font.
		let css = ArticleThemeOverrides(serifFontFamilyName: "-apple-system").cssOverrideBlock(themeCSS: nil)
		#expect(css.contains("font-family: -apple-system, system-ui,"))
		#expect(!css.contains("\"-apple-system\""))
	}

	@Test func fontsThatAreNotOfferedAreIgnored() {
		// Books-only fonts from earlier versions, and anything that did not come from the picker.
		for name in ["Canela", "Proxima Nova", "Publico", "Seravek", "Athelas", "Helvetica", "x\"; } body { display: none"] {
			let overrides = ArticleThemeOverrides(serifFontFamilyName: name, sansFontFamilyName: name)
			let css = overrides.cssOverrideBlock(themeCSS: nil)
			#expect(!css.contains("font-family"), "\(name) should not produce a font-family rule")
			#expect(!css.contains("--nnw-font-chrome"), "\(name) should not set the chrome font variable")
			#expect(!css.contains("display: none"))
		}
	}

	@Test func everyOfferedFontIsResolvableAndDistinct() {
		let ids = ArticleThemeOverrides.FontChoice.all.map(\.id)
		#expect(Set(ids).count == ids.count)
		for choice in ArticleThemeOverrides.FontChoice.all {
			#expect(ArticleThemeOverrides.FontChoice.choice(forStoredName: choice.id) == choice)
			#expect(!choice.cssStack.contains(";") && !choice.cssStack.contains("{") && !choice.cssStack.contains("}"))
		}
	}

	@Test func invalidColorsAreIgnored() {
		let overrides = ArticleThemeOverrides(textColorHex: "red; } body { display: none", backgroundColorHex: "#12", linkColorHex: "#GGGGGG")
		let css = overrides.cssOverrideBlock(themeCSS: nil)
		#expect(!css.contains("display: none"))
		#expect(!css.contains("--nnw-ink"))
		#expect(!css.contains("--nnw-bg"))
		#expect(!css.contains("--nnw-link"))
	}

	@Test func validHexFormsAreAccepted() {
		for hex in ["#abc", "#abcd", "#aabbcc", "#aabbccdd"] {
			let css = ArticleThemeOverrides(textColorHex: hex).cssOverrideBlock(themeCSS: nil)
			#expect(css.contains("--nnw-ink: \(hex) !important;"), "\(hex) should be accepted")
		}
	}

	@Test func invalidDarkColorFallsBackToTheLightValue() {
		let css = ArticleThemeOverrides(textColorHex: "#111111", textColorDarkHex: "not a color").cssOverrideBlock(themeCSS: nil)
		#expect(css.contains("@media (prefers-color-scheme: dark)"))
		#expect(css.contains("--nnw-ink: #111111 !important;"))
		#expect(!css.contains("not a color"))
	}

	@Test func numbersAreClampedToTheSliderRanges() {
		let css = ArticleThemeOverrides(fontSize: 500, lineHeight: -3, marginTop: .infinity).cssOverrideBlock(themeCSS: nil)
		#expect(css.contains("font-size: 32.0px !important;"))
		#expect(css.contains("line-height: 1.0 !important;"))
		#expect(!css.contains("inf"))
		#expect(!css.contains("#bodyContainer {"))
	}

	@Test func justifyTargetsTextBlocksAndSkipsAuthorAlignedOnes() {
		for justify in [true, false] {
			let css = ArticleThemeOverrides(justifyText: justify).cssOverrideBlock(themeCSS: nil)
			#expect(css.contains("#bodyContainer #workskin p:not([align]):not(.center)"))
			#expect(css.contains("[style*=\"text-align\"]"))
			// The old rule matched every descendant, which also moved centered content.
			#expect(!css.contains("#bodyContainer #workskin * {\n\ttext-align"))
			#expect(!css.contains("#bodyContainer #workskin, #bodyContainer #workskin * {\n\ttext-align"))
		}
		let off = ArticleThemeOverrides(justifyText: false).cssOverrideBlock(themeCSS: nil)
		#expect(off.contains("text-align: left !important;"))
	}

	@Test func hyphenationStillReachesEveryWorkskinDescendant() {
		let css = ArticleThemeOverrides(hyphenate: false).cssOverrideBlock(themeCSS: nil)
		#expect(css.contains("#bodyContainer #workskin, #bodyContainer #workskin * {\n\thyphens: none !important;"))
	}

	@Test func themeWithoutInsetVariableGetsBodyPadding() {
		let overrides = ArticleThemeOverrides(marginHorizontal: 24)
		for themeCSS in [Self.legacyThemeCSS, nil] {
			let css = overrides.cssOverrideBlock(themeCSS: themeCSS)
			#expect(!css.contains("--gx"))
			#expect(css.contains("body {\n\tpadding-left: 24.0px !important; padding-right: 24.0px !important;\n}"))
		}
	}

	@Test func themeWithInsetVariableGetsGxAndNoBodyPadding() {
		let css = ArticleThemeOverrides(marginHorizontal: 24).cssOverrideBlock(themeCSS: Self.tokenizedThemeCSS)
		#expect(css.contains("--gx: 24.0px !important;"))
		#expect(!css.contains("padding-left"))
		#expect(!css.contains("body {"))
	}

	@Test func insetDetectionIgnoresGxUsedOnlyAsAValue() {
		let css = ArticleThemeOverrides(marginHorizontal: 24).cssOverrideBlock(themeCSS: ".t { padding: 0 var(--gx); }")
		#expect(!css.contains("--gx: 24.0px"))
		#expect(css.contains("padding-left"))
	}

	@Test func topMarginIsUnchangedAndIndependentOfInsetVariable() {
		let overrides = ArticleThemeOverrides(marginTop: 12)
		for themeCSS in [Self.legacyThemeCSS, Self.tokenizedThemeCSS] {
			#expect(overrides.cssOverrideBlock(themeCSS: themeCSS).contains("#bodyContainer {\n\tpadding-top: 12.0px !important;\n}"))
		}
	}

	@Test func linkRulesHaveExclusionsAndStrippingDeclarations() {
		let css = ArticleThemeOverrides(linkColorHex: "#0000ff").cssOverrideBlock(themeCSS: nil)
		// The exclusions are chained onto each anchor selector, in this order.
		let exclusions = [":not(#ao3Preface a)", ":not(#ao3SyntheticPreface a)", ":not(#ao3SeriesFooter a)"].joined()
		#expect(css.contains(".articleBody a\(exclusions)"))
		#expect(css.contains(".articleBody a:link\(exclusions)"))
		#expect(css.contains(".articleBody a:visited\(exclusions)"))
		for declaration in ["color: #0000ff !important;", "background: none !important;", "border: 0 !important;",
							"box-shadow: none !important;", "text-shadow: none !important;", "text-decoration: underline !important;"] {
			#expect(css.contains(declaration), "missing \(declaration)")
		}
	}

	@Test func linkRulesExcludeNectarButtons() {
		let css = ArticleThemeOverrides(linkColorHex: "#0000ff").cssOverrideBlock(themeCSS: nil)
		#expect(css.contains(":not(.nectarButton)"))
	}

	@Test func noSelectorIsABareAnchor() {
		var overrides = ArticleThemeOverrides(linkColorHex: "#0000ff", linkColorDarkHex: "#8888ff")
		overrides.textColorHex = "#111111"
		let css = overrides.cssOverrideBlock(themeCSS: Self.tokenizedThemeCSS)
		for list in Self.selectorLists(in: css) {
			for selector in list.components(separatedBy: ",") {
				let trimmed = selector.trimmingCharacters(in: .whitespacesAndNewlines)
				#expect(trimmed != "a" && trimmed != "a:link" && trimmed != "a:visited", "bare anchor selector: \(trimmed)")
			}
		}
	}

	@Test func darkLinkRuleOnlySetsColor() throws {
		let css = ArticleThemeOverrides(linkColorHex: "#0000ff", linkColorDarkHex: "#8888ff").cssOverrideBlock(themeCSS: nil)
		let darkStart = try #require(css.range(of: "@media (prefers-color-scheme: dark)"))
		let dark = String(css[darkStart.lowerBound...])
		#expect(dark.contains("color: #8888ff !important;"))
		#expect(!dark.contains("background: none"))
		#expect(!dark.contains("text-decoration"))
		#expect(dark.contains("--nnw-link: #8888ff !important;"))
	}

	@Test func darkBlockEmitsRootBeforeBodyRule() throws {
		let overrides = ArticleThemeOverrides(textColorHex: "#111111", textColorDarkHex: "#eeeeee", backgroundColorHex: "#ffffff")
		let css = overrides.cssOverrideBlock(themeCSS: nil)
		let mediaStart = try #require(css.range(of: "@media (prefers-color-scheme: dark) {"))
		let dark = String(css[mediaStart.upperBound...])
		let rootIndex = try #require(dark.range(of: ":root {"))
		let bodyIndex = try #require(dark.range(of: "body, .articleBody {"))
		#expect(rootIndex.lowerBound < bodyIndex.lowerBound)
		#expect(dark.contains("--nnw-ink: #eeeeee !important;"))
		// Background has no dark variant, so the light value is used.
		#expect(dark.contains("--nnw-bg: #ffffff !important;"))
	}

	@Test func variableBlockPrecedesEveryOtherRule() throws {
		let css = ArticleThemeOverrides(fontSize: 20, lineHeight: 1.5, textColorHex: "#111111").cssOverrideBlock(themeCSS: nil)
		let rootIndex = try #require(css.range(of: ":root {"))
		let bodyIndex = try #require(css.range(of: "body, .articleBody {"))
		#expect(rootIndex.lowerBound < bodyIndex.lowerBound)
	}

	@Test func hideAuthorStyleIsTrackedWithoutBrokenDisplayNoneCSS() {
		let overrides = ArticleThemeOverrides(hideAuthorStyle: true)
		#expect(!overrides.isEmpty)
		let css = overrides.cssOverrideBlock(themeCSS: nil)
		#expect(!css.contains("#bodyContainer #workskin style"))
		#expect(!css.contains("all: revert !important"))
	}

	@Test func hideAuthorStyleRoundTripsThroughCodableAndDefaultsNilInLegacyJSON() throws {
		let original = ArticleThemeOverrides(hideAuthorStyle: true)
		let data = try JSONEncoder().encode(original)
		let decoded = try JSONDecoder().decode(ArticleThemeOverrides.self, from: data)
		#expect(decoded.hideAuthorStyle == true)
		#expect(!decoded.isEmpty)

		let legacyJSON = Data(#"{"fontSize": 18}"#.utf8)
		let legacyDecoded = try JSONDecoder().decode(ArticleThemeOverrides.self, from: legacyJSON)
		#expect(legacyDecoded.fontSize == 18)
		#expect(legacyDecoded.hideAuthorStyle == nil)
	}

	@Test func darkOnlyLinkOverrideEmitsChipResetRules() {
		let overrides = ArticleThemeOverrides(linkColorDarkHex: "#88CCFF")
		let css = overrides.cssOverrideBlock(themeCSS: nil)
		#expect(css.contains("@media (prefers-color-scheme: dark)"))
		#expect(css.contains("color: #88CCFF !important;"))
		#expect(css.contains("background: none !important;"))
		#expect(css.contains("text-decoration: underline !important;"))
	}

	@Test func fontSizeOverrideUpdatesRootFontSizeForRemScaling() {
		let overrides = ArticleThemeOverrides(fontSize: 20)
		let css = overrides.cssOverrideBlock(themeCSS: nil)
		#expect(css.contains(":root {"))
		#expect(css.contains("--nnw-prose-size: 20.0px;"))
		#expect(css.contains("font-size: 20.0px !important;"))

		let noSize = ArticleThemeOverrides(lineHeight: 1.6)
		let noSizeCSS = noSize.cssOverrideBlock(themeCSS: nil)
		#expect(!noSizeCSS.contains(":root {"))
	}
}
