//
//  ArticleThemeProbeEnvironment+Reader.swift
//  Nectar
//
//  Builds the theme color probe's environment from the reader's own pieces
//  (`page.html`, the style macro values, and the reader's webpage preferences),
//  so the probe renders a theme the way the reader does. Lives in the app target
//  because the package cannot see any of these.
//

import Foundation
import ArticleTheming

extension ArticleThemeProbeEnvironment {

	/// The environment the app uses at launch and the probe tests use.
	@MainActor static func reader() -> ArticleThemeProbeEnvironment {
		ArticleThemeProbeEnvironment(
			pageHTML: ArticleRenderer.page.html,
			styleSubstitutions: ArticleRenderer.styleSubstitutions(),
			lang: ArticlePageComposer.defaultLang,
			makePagePreferences: { WebViewConfiguration.makeReaderWebpagePreferences() })
	}
}
