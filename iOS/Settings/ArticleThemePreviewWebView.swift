import AO3Kit
//
//  ArticleThemePreviewWebView.swift
//  NetNewsWire-iOS
//
//  Created for Settings → Theme → Font & Color Overrides.
//  Copyright © 2026 Ranchero Software. All rights reserved.
//

import SwiftUI
import WebKit
import RSCore
import ArticleTheming

/// Renders a small, scrollable sample article styled with real theme CSS, so the
/// override screen's preview reflects the actual current theme (default or an imported
/// .nnwtheme) as a baseline, with the in-progress override CSS layered on top -- the
/// same layering ArticleRenderer.styleString() does for real articles. A SwiftUI-only
/// preview (as used before this theme was wired up) can't do this: it has no way to
/// know an arbitrary theme's colors or fonts, since those live in that theme's own
/// stylesheet.css, not in anything Swift can introspect.
struct ArticleThemePreviewWebView: UIViewRepresentable {

	let importCSS: String?
	let css: String

	/// The current theme's own `template.html`, with its `[[placeholder]]` tokens still
	/// in place. Bundled themes don't share one header layout -- the default theme wraps
	/// its byline/feedlink in a `.headerContainer` table, Reversi has no header at all
	/// and puts the byline under the title, Kennerley uses `.headerBar`/`.barContent` -- so a single
	/// hand-written sample body would only match the default theme's markup and
	/// render every other theme's header unstyled. Running the
	/// theme's real template through the same `MacroProcessor` `ArticleRenderer` uses
	/// for actual articles (see `ArticleRenderer.renderedHTML()`) means the preview is
	/// structurally identical to what a real article gets, for any theme.
	let template: String?

	/// Mirrors `AppDefaults.shared.showFeedNameInReaderView`: when off, `feed_link_title`
	/// is substituted with an empty string and the (now textless) feed-name link is
	/// stripped, exactly matching what `ArticleRenderer.articleSubstitutions()` and
	/// `main.js`'s `removeFeedNameLink()` do for real articles.
	let showFeedName: Bool

	/// Forces the preview to a specific appearance regardless of the system setting, via
	/// `WKWebView.overrideUserInterfaceStyle`, so a "Light"/"Dark" preview slider can show
	/// both variants of a light+dark theme without the person needing to actually change
	/// their device's appearance. Has no visible effect on a single-palette theme, since
	/// those themes' CSS doesn't branch on `prefers-color-scheme` in the first place.
	let colorScheme: ColorScheme

	/// In-progress, unsaved override background hex values from
	/// ArticleThemeListView's own @State -- not AppDefaults.shared.articleThemeOverrides,
	/// which only reflects the last *saved* override. nil when the corresponding
	/// "Custom Color" toggle is off, same "nil means don't override" contract
	/// ArticleThemeOverrides itself uses.
	let overrideBackgroundColorHex: String?
	let overrideBackgroundColorDarkHex: String?

	/// Ported directly from `removeFeedNameLink()` in `Shared/Article Rendering/main.js`:
	/// finds the anchor with a real `href` but empty text (exactly what an empty
	/// `feed_link_title` substitution produces above) and removes it, plus a trailing
	/// `<br>` and any now-empty wrapper dedicated to it. The rest of `main.js` isn't
	/// included here, since its other functions (image handling, table wrapping, video
	/// playback) assume a real article document and WKScriptMessage handlers this preview
	/// doesn't set up; only the feed-name behavior this screen's override actually affects
	/// is reproduced.
	/// Also removes the feed icon (`#nnwImageIcon`, always rendered by every bundled
	/// and third-party theme's `template.html`) unless the `<img>` carries
	/// `data-nnw-keep`, the same per-element opt-in `removeArticleIconAvatar()` in
	/// `main.js` honors. The removal does not depend on `showFeedName`.
	private static let removeArticleIconAvatarScript = """
	(function () {
		var icon = document.getElementById("nnwImageIcon");
		if (icon && !icon.hasAttribute("data-nnw-keep")) { icon.remove(); }
	})();
	"""

	private static let removeFeedNameLinkScript = """
	(function () {
		var links = document.querySelectorAll("a[href]");
		for (var i = 0; i < links.length; i++) {
			var link = links[i];
			var href = link.getAttribute("href");
			if (!href || href.trim() === "") { continue; }
			if (link.textContent.trim() !== "") { continue; }
			var parent = link.parentNode;
			var nextSibling = link.nextSibling;
			link.remove();
			if (nextSibling && nextSibling.nodeName === "BR") { nextSibling.remove(); }
			if (parent && parent.children.length === 0 && parent.textContent.trim() === ""
				&& parent.tagName !== "TD" && parent.tagName !== "TR" && parent.tagName !== "TABLE"
				&& parent.tagName !== "HEADER" && parent.tagName !== "ARTICLE" && parent.tagName !== "BODY") {
				parent.remove();
			}
		}
	})();
	"""

	/// Mirrors `applyVersalCaps()`/`applyChapterDividers()` from
	/// `Shared/Article Rendering/main.js`, so this preview -- which loads with
	/// content JS enabled and doesn't install `main.js` as a `WKUserScript` the
	/// way the real reader does -- still demonstrates a theme's drop-cap/versal
	/// and chapter-divider treatment rather than silently showing neither.
	/// Deliberately not just embedding the whole of `main.js` here: that file's
	/// `processPage()` strips `#nnwImageIcon` (`removeArticleIconAvatar()`) and
	/// prunes kept avatars through the nnwimageicon: scheme, which this preview
	/// does not register.
	/// Keep this in sync with `applyVersalCaps`/`applyChapterDividers` in
	/// `main.js` if either changes -- see docs/nnwtheme-format.md.
	private static let versalAndDividerScript = """
	(function () {
	function applyVersalCaps() {
		var container = document.getElementById("bodyContainer");
		if (!container || !container.hasAttribute("data-versal-target")) return;
		var sentenceEnd = /[.!?]["'\\u201d\\u2019)\\]]*(\\s|$)/;
		function isApparatus(paragraph) {
			return !!paragraph.closest(".summary, .notes, .preface, #ao3SyntheticPreface, #ao3Preface");
		}
		function firstRealParagraph(scope) {
			var paragraphs = scope.querySelectorAll("p");
			for (var i = 0; i < paragraphs.length; i++) {
				if (!isApparatus(paragraphs[i])) { return paragraphs[i]; }
			}
			return null;
		}
		function firstRealParagraphAfter(heading) {
			var walker = document.createTreeWalker(container, NodeFilter.SHOW_ELEMENT, null);
			walker.currentNode = heading;
			var node;
			while ((node = walker.nextNode())) {
				if (node.tagName === "H2" && node.classList.contains("heading")) return null;
				if (node.tagName === "H3" && node.classList.contains("title")) return null;
				if (node.tagName === "P" && !isApparatus(node)) return node;
			}
			return null;
		}
		function applyVersal(paragraph) {
			if (!paragraph || paragraph.querySelector(".versalCap")) return;
			var walker = document.createTreeWalker(paragraph, NodeFilter.SHOW_TEXT, null);
			var endNode = null;
			var node;
			while ((node = walker.nextNode())) {
				var match = sentenceEnd.exec(node.textContent);
				if (match) {
					node.splitText(match.index + match[0].length);
					endNode = node;
					break;
				}
			}
			if (!endNode) return;
			var span = document.createElement("span");
			span.className = "versalCap";
			var child = paragraph.firstChild;
			while (child) {
				var next = child.nextSibling;
				span.appendChild(child);
				if (child === endNode) break;
				child = next;
			}
			paragraph.insertBefore(span, paragraph.firstChild);
		}
		applyVersal(firstRealParagraph(container));
		container.querySelectorAll("h2.heading, h3.title").forEach(function (heading) {
			applyVersal(firstRealParagraphAfter(heading));
		});
	}
	function applyChapterDividers() {
		var container = document.getElementById("bodyContainer");
		if (!container || !container.hasAttribute("data-chapter-divider")) return;
		var dividerChar = container.getAttribute("data-chapter-divider-char");
		var dividerClass = container.getAttribute("data-chapter-divider-class");
		if (!dividerChar || !dividerClass) return;
		container.querySelectorAll("h2.heading, h3.title").forEach(function (heading) {
			var divider = document.createElement("div");
			divider.className = dividerClass;
			divider.setAttribute("aria-hidden", "true");
			divider.setAttribute("data-nnw-ornament", "");
			divider.textContent = dividerChar;
			heading.parentNode.insertBefore(divider, heading);
		});
	}
	applyVersalCaps();
	applyChapterDividers();
	})();
	"""

	final class Coordinator: NSObject, WKNavigationDelegate {
		func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
			decisionHandler(Self.navigationPolicy(for: navigationAction.navigationType, targetURL: navigationAction.request.url))
		}

		/// Only allow the initial `loadHTMLString` document load; block all
		/// link clicks, redirects, and script-initiated navigations inside
		/// third-party theme previews.
		static func navigationPolicy(for navigationType: WKNavigationType, targetURL: URL?) -> WKNavigationActionPolicy {
			guard navigationType == .other else {
				return .cancel
			}
			guard let url = targetURL else {
				return .allow
			}
			if url.absoluteString == "about:blank" || url.absoluteString == ArticleThemeSampleContent.baseURLString {
				return .allow
			}
			return .cancel
		}
	}

	static func makeConfiguration() -> WKWebViewConfiguration {
		let configuration = WKWebViewConfiguration()
		configuration.websiteDataStore = .nonPersistent()
		configuration.defaultWebpagePreferences.allowsContentJavaScript = false
		configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
		configuration.userContentController = WKUserContentController()
		return configuration
	}

	private static func configureUserScripts(on controller: WKUserContentController, showFeedName: Bool) {
		controller.removeAllUserScripts()
		controller.addUserScript(WKUserScript(source: removeArticleIconAvatarScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
		if !showFeedName {
			controller.addUserScript(WKUserScript(source: removeFeedNameLinkScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
		}
		controller.addUserScript(WKUserScript(source: versalAndDividerScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
	}

	func makeCoordinator() -> Coordinator {
		Coordinator()
	}

	func makeUIView(context: Context) -> WKWebView {
		let configuration = Self.makeConfiguration()
		let webView = WKWebView(frame: .zero, configuration: configuration)
		webView.navigationDelegate = context.coordinator
		webView.isOpaque = false
		webView.backgroundColor = .clear
		webView.scrollView.isScrollEnabled = true
		webView.scrollView.bounces = true
		webView.isUserInteractionEnabled = true
		return webView
	}

	func updateUIView(_ webView: WKWebView, context: Context) {
		webView.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light

		let isDark = colorScheme == .dark
		let resolved = ArticleResolvedColors.resolved(
			theme: ArticleThemesManager.shared.currentTheme,
			isDark: isDark,
			overrideBackgroundColorHex: overrideBackgroundColorHex,
			overrideBackgroundColorDarkHex: overrideBackgroundColorDarkHex
		)
		webView.backgroundColor = resolved.background
		webView.underPageBackgroundColor = resolved.background

		Self.configureUserScripts(on: webView.configuration.userContentController, showFeedName: showFeedName)

		let templateText = template ?? ArticleThemeSampleContent.fallbackTemplate
		let body = (try? MacroProcessor.renderedText(withTemplate: templateText, substitutions: ArticleThemeSampleContent.substitutions(showFeedName: showFeedName)))
			?? templateText

		// Same page skeleton and style macro pass the reader uses (`page.html`), so
		// canvas, viewport and margin behavior match a real article.
		let style = (try? MacroProcessor.renderedText(withTemplate: css, substitutions: ArticleRenderer.styleSubstitutions())) ?? css
		let html = (try? ArticlePageComposer.compose(
			pageHTML: ArticleRenderer.page.html,
			title: "Preview",
			importStyle: ArticlePageComposer.importStyle(importCSS: importCSS),
			style: style,
			baseURL: ArticleThemeSampleContent.baseURLString,
			body: body,
			lang: ArticlePageComposer.defaultLang
		)) ?? body
		webView.loadHTMLString(html, baseURL: URL(string: ArticleThemeSampleContent.baseURLString))
	}
}
