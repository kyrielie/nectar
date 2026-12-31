//
//  ArticleThemeColorExtractorTests.swift
//  ArticleThemingTests
//

import Testing
import UIKit
@testable import ArticleTheming

@Suite("ArticleThemeColorExtractor fallback and dark-block detection")
struct ArticleThemeColorExtractorTests {

	@Test func fallbackReturnsNeutralLightAndDarkColors() {
		let colors = ArticleThemeColorExtractor.colors(css: "body { color: #123456; background-color: #abcdef; }")
		#expect(colors.textColor == .black)
		#expect(colors.backgroundColor == .white)
		#expect(colors.textColorDark == .white)
		#expect(colors.backgroundColorDark == .black)
		#expect(colors.linkColor == .systemBlue)
		#expect(colors.linkColorDark == .systemBlue)
		#expect(colors.hasDarkModeVariant == false)
	}

	@Test func declaresDarkBlockDetectsMediaQuery() {
		let css = """
		body { color: #111; background: #fff; }
		@media (prefers-color-scheme: dark) {
			body { color: #eee; background: #111; }
		}
		"""
		#expect(ArticleThemeColorExtractor.declaresDarkBlock(css) == true)
		#expect(ArticleThemeColorExtractor.colors(css: css).hasDarkModeVariant == true)
	}

	@Test func declaresDarkBlockIgnoresCommentsAndSupportsBlocks() {
		let css = """
		/* @media (prefers-color-scheme: dark) { body { color: #fff; } } */
		@supports (color: Canvas) {
			@media (prefers-color-scheme: dark) {
				body { background: Canvas; }
			}
		}
		body { color: #222; }
		"""
		#expect(ArticleThemeColorExtractor.declaresDarkBlock(css) == false)
	}

	@Test func stripBraceBlocksRemovesSupportsAndSupportsNot() {
		let css = """
		body { color: #111; }
		@supports (color: oklch(0.5 0.1 180)) {
			body { color: oklch(0.2 0.05 180); }
		}
		@supports not (color: oklch(0.5 0.1 180)) {
			body { color: #222; }
		}
		a { color: #00f; }
		"""
		let stripped = ArticleThemeColorExtractor.stripBraceBlocks(css)
		#expect(!stripped.contains("oklch"))
		#expect(stripped.contains("body { color: #111; }"))
		#expect(stripped.contains("a { color: #00f; }"))
	}

	@Test func stripBraceBlocksIgnoresSupportsNotWithoutSpace() {
		let css = "@supportsnot(color: red) { body { color: red; } }"
		let stripped = ArticleThemeColorExtractor.stripBraceBlocks(css)
		#expect(stripped == css)
	}

	@Test func stripBraceBlocksRemovesCompoundCondition() {
		let css = "@supports (color: red) and (not (color: green)) { body { color: red; } }"
		let stripped = ArticleThemeColorExtractor.stripBraceBlocks(css)
		#expect(!stripped.contains("@supports"))
		#expect(!stripped.contains("color: red"))
	}
}
