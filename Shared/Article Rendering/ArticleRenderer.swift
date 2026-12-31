//
//  ArticleRenderer.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 9/8/15.
//  Copyright © 2015 Ranchero Software, LLC. All rights reserved.
//

import Foundation
import AO3Kit
import UIKit
import RSCore
import RSParser
import Articles
import Account
import os
import ArticleTheming
import ErrorLog

struct ArticleRenderContext: Sendable {
	let showChapterCommentLinksInReader: Bool
	let articleThemeOverrides: ArticleThemeOverrides
	let showFeedNameInReaderView: Bool
	let statsVisible: Bool
	let isFetchingChapter: @Sendable (String) -> Bool
	let lastFetchFailureMessage: @Sendable (String) -> String?

	@MainActor
	static func live() -> ArticleRenderContext {
		ArticleRenderContext(
			showChapterCommentLinksInReader: AppDefaults.shared.showChapterCommentLinksInReader,
			articleThemeOverrides: AppDefaults.shared.articleThemeOverrides,
			showFeedNameInReaderView: AppDefaults.shared.showFeedNameInReaderView,
			statsVisible: AppDefaults.shared.statsVisible,
			isFetchingChapter: { AO3ChapterFetcher.shared.isFetching(articleID: $0) },
			lastFetchFailureMessage: { AO3ChapterFetcher.shared.lastFetchFailureMessage(forArticleID: $0) }
		)
	}
}

@MainActor struct ArticleRenderer {

	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.kyrielie.nectar", category: "ArticleRenderer")

	typealias Rendering = (importStyle: String, style: String, html: String, title: String, baseURL: String)

	struct Page {
		let url: URL
		let baseURL: URL
		let html: String

		init(name: String) {
			guard let resolvedURL = Bundle.main.url(forResource: name, withExtension: "html") else {
				ErrorLogNotification.post(sourceName: "Reader", sourceID: .reader, operation: "Loading HTML page", errorMessage: "Missing bundled resource \(name).html")
				url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("\(name).html")
				baseURL = url.deletingLastPathComponent()
				html = "<!doctype html><html><body></body></html>"
				return
			}
			url = resolvedURL
			baseURL = resolvedURL.deletingLastPathComponent()
			do {
				html = try String(contentsOfFile: resolvedURL.path, encoding: .utf8)
			} catch {
				ErrorLogNotification.post(sourceName: "Reader", sourceID: .reader, operation: "Loading HTML page", error: error)
				html = "<!doctype html><html><body></body></html>"
			}
		}
	}

	static var imageIconScheme = "nnwImageIcon"

	static var blank = Page(name: "blank")
	static var page = Page(name: "page")

	private let article: Article?
	private let articleTheme: ArticleTheme
	private let title: String
	private let body: String
	private let baseURL: String?
	private let timelineFeed: SidebarItem?
	private let context: ArticleRenderContext

	// AO3's scraped date-only strings are parsed as midnight UTC (see
	// AO3ChapterHTMLExtractor.workPageDate(fromStatValue:)), so every
	// formatter here that renders datePublished/dateModified must format
	// in UTC too, or the displayed day shifts back by one for any device
	// timezone behind UTC. Same fix as ArticleStringFormatter.dateFormatter.
	private static let longDateFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateStyle = .long
		formatter.timeStyle = .none
		formatter.timeZone = TimeZone(identifier: "UTC")
		return formatter
	}()

	private static let mediumDateFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateStyle = .medium
		formatter.timeStyle = .none
		formatter.timeZone = TimeZone(identifier: "UTC")
		return formatter
	}()

	private static let shortDateFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateStyle = .short
		formatter.timeStyle = .none
		formatter.timeZone = TimeZone(identifier: "UTC")
		return formatter
	}()

	private static let longTimeFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateStyle = .none
		formatter.timeStyle = .long
		formatter.timeZone = TimeZone(identifier: "UTC")
		return formatter
	}()

	private static let mediumTimeFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateStyle = .none
		formatter.timeStyle = .medium
		formatter.timeZone = TimeZone(identifier: "UTC")
		return formatter
	}()

	private static let shortTimeFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateStyle = .none
		formatter.timeStyle = .short
		formatter.timeZone = TimeZone(identifier: "UTC")
		return formatter
	}()

	/// yyyy-MM-dd, matching AO3's own "Stats:" date format exactly (see
	/// entire.html's `<dd class="published">2026-07-07</dd>`), so the
	/// synthesized preface's Published/Updated rows read the same as both
	/// AO3's live page and Ambrosia's own epub-derived preface.
	private nonisolated static let ao3StatsDateFormatStyle = Date.ISO8601FormatStyle(
		timeZone: TimeZone(secondsFromGMT: 0)!
	).year().month().day()

	private init(article: Article?, theme: ArticleTheme, timelineFeed: SidebarItem? = nil, context: ArticleRenderContext = .live()) {
		self.article = article
		self.articleTheme = theme
		self.context = context
		self.title = ArticleStringFormatter.sanitizedTitle(article?.title, forHTML: true) ?? ""

		var bodyPrefix = ""
		if let article {
			// Hidden, attribute-only state marker for theme CSS. First thing in the
			// body so it precedes both the synthetic and the fetched preface.
			bodyPrefix += Self.nectarStateMarkerHTML(for: article, showChapterCommentLinks: context.showChapterCommentLinksInReader, hideAuthorStyle: context.articleThemeOverrides.hideAuthorStyle == true)
		}
		if let article, let prefaceHTML = Self.ao3SyntheticPrefaceHTML(for: article, statsVisible: context.statsVisible) {
			bodyPrefix += prefaceHTML
		}

		// Inline series navigation footer (Phase 3b), synthetic-preface
		// path -- the real-fetch path's equivalent footer is baked
		// straight into article.contentHTML by
		// AO3ChapterHTMLExtractor.serializedContentHTML, so this only
		// ever fires for the same nil-contentHTML window
		// ao3SyntheticPrefaceHTML's own guard covers, via the shared
		// ao3SyntheticSeriesFooterHTML(for:) below.
		let stubNotice: String?
		if let article {
			stubNotice = Self.ao3StubNoticeHTML(
				for: article,
				isFetching: context.isFetchingChapter(article.articleID),
				lastFailureMessage: context.lastFetchFailureMessage(article.articleID)
			)
		} else {
			stubNotice = nil
		}

		let mainBody: String
		if let article, let stubWorkskinHTML = Self.ao3SyntheticWorkskinStubHTML(
			for: article,
			sanitizedTitle: self.title,
			bylineHTML: Self.byline(for: article),
			summaryHTML: article.body
		) {
			mainBody = stubWorkskinHTML
		} else {
			mainBody = article?.body ?? ""
		}

		// For cached works (contentHTML != nil), keep any update-check failure
		// notice at the top so the reader sees it immediately. For AO3 stubs
		// (contentHTML == nil), place the fetch notice below the synthetic
		// #workskin preface (where chapters will load) so the header, preface,
		// and summary stay stationary when full content swaps in.
		var bodySuffix = ""
		if let stubNotice {
			if article?.contentHTML != nil {
				bodyPrefix += stubNotice
			} else {
				bodySuffix += stubNotice
			}
		}
		if let article, let footerHTML = Self.ao3SyntheticSeriesFooterHTML(for: article) {
			bodySuffix += footerHTML
		}
		self.body = Self.stripFakeParagraphIndents(bodyPrefix + mainBody + bodySuffix)
		self.baseURL = article?.baseURL?.absoluteString
		self.timelineFeed = timelineFeed
		if let article {
			// article.body is contentHTML ?? contentText ?? summary. Logging which
			// one won tells us directly whether a "missing images, plain text"
			// report is contentHTML actually being nil for that item (server/
			// parser issue) versus something else further down the pipeline.
			let source: String
			if article.contentHTML != nil {
				source = "contentHTML"
			} else if article.contentText != nil {
				source = "contentText"
			} else if article.summary != nil {
				source = "summary"
			} else {
				source = "none"
			}
			Self.logger.debug("ArticleRenderer: articleID=\(article.articleID, privacy: .public) bodySource=\(source, privacy: .public) contentHTMLLength=\(article.contentHTML?.count ?? -1, privacy: .public) contentTextLength=\(article.contentText?.count ?? -1, privacy: .public)")
		}
	}

	/// Hidden, attribute-only element carrying per-article state for theme CSS
	/// (`#nectarState[data-starred="true"] ~ #ao3Preface`). Contains no text
	/// node, so annotation offsets, find-in-page and word counts ignore it.
	/// `data-restricted` is omitted when `isRestricted` is nil. Built on every
	/// render and never stored in `contentHTML`, so it cannot go stale; star and
	/// love changes after render are pushed by `setNectarState` in main.js.
	nonisolated static func nectarStateMarkerHTML(for article: Article, showChapterCommentLinks: Bool = false, hideAuthorStyle: Bool = false) -> String {
		var attributes = [
			"data-starred=\"\(article.status.starred)\"",
			"data-loved=\"\(article.status.loved)\""
		]
		if let isRestricted = article.isRestricted {
			attributes.append("data-restricted=\"\(isRestricted)\"")
		}
		if showChapterCommentLinks {
			attributes.append("data-chapter-comment-links=\"true\"")
		}
		if hideAuthorStyle {
			attributes.append("data-hide-author-style=\"true\"")
		}
		return "<span id=\"nectarState\" \(attributes.joined(separator: " ")) hidden aria-hidden=\"true\"></span>"
	}

	// MARK: - API

	static func articleHTML(article: Article, theme: ArticleTheme, timelineFeed: SidebarItem? = nil, context: ArticleRenderContext = .live()) -> Rendering {
		let renderer = ArticleRenderer(article: article, theme: theme, timelineFeed: timelineFeed, context: context)
		return (renderer.importStyle, renderer.articleCSS, renderer.articleHTML, renderer.title, renderer.baseURL ?? "")
	}

	static func multipleSelectionHTML(theme: ArticleTheme) -> Rendering {
		let renderer = ArticleRenderer(article: nil, theme: theme)
		return (renderer.importStyle, renderer.articleCSS, renderer.multipleSelectionHTML, renderer.title, renderer.baseURL ?? "")
	}

	static func loadingHTML(theme: ArticleTheme) -> Rendering {
		let renderer = ArticleRenderer(article: nil, theme: theme)
		return (renderer.importStyle, renderer.articleCSS, renderer.loadingHTML, renderer.title, renderer.baseURL ?? "")
	}

	static func noSelectionHTML(theme: ArticleTheme) -> Rendering {
		let renderer = ArticleRenderer(article: nil, theme: theme)
		return (renderer.importStyle, renderer.articleCSS, renderer.noSelectionHTML, renderer.title, renderer.baseURL ?? "")
	}

	static func noContentHTML(theme: ArticleTheme) -> Rendering {
		let renderer = ArticleRenderer(article: nil, theme: theme)
		return (renderer.importStyle, renderer.articleCSS, renderer.noContentHTML, renderer.title, renderer.baseURL ?? "")
	}
}

// MARK: - Private

private extension ArticleRenderer {

	private var articleHTML: String {
		let substitutions = articleSubstitutions()
		do {
			return try MacroProcessor.renderedText(withTemplate: template(), substitutions: substitutions)
		} catch {
			Self.logger.error("ArticleRenderer: failed rendering theme template, falling back to default: \(error.localizedDescription, privacy: .public)")
			return (try? MacroProcessor.renderedText(withTemplate: ArticleRenderer.defaultTemplate, substitutions: substitutions)) ?? body
		}
	}

	private var multipleSelectionHTML: String {
		let body = "<h3 class='systemMessage'>Multiple selection</h3>"
		return body
	}

	private var loadingHTML: String {
		let body = "<h3 class='systemMessage'>Loading...</h3>"
		return body
	}

	private var noSelectionHTML: String {
		let body = "<h3 class='systemMessage'>No selection</h3>"
		return body
	}

	private var noContentHTML: String {
		return ""
	}

	private var articleCSS: String {
		let substitutions = styleSubstitutions()
		do {
			return try MacroProcessor.renderedText(withTemplate: styleString(), substitutions: substitutions)
		} catch {
			Self.logger.error("ArticleRenderer: failed rendering theme stylesheet, falling back to default: \(error.localizedDescription, privacy: .public)")
			return (try? MacroProcessor.renderedText(withTemplate: ArticleRenderer.defaultStyleSheet, substitutions: substitutions)) ?? ""
		}
	}

	private var importStyle: String {
		ArticlePageComposer.importStyle(importCSS: articleTheme.importCSS)
	}

	static let defaultTemplate: String = {
		guard let path = Bundle.main.path(forResource: "template", ofType: "html") else {
			ErrorLogNotification.post(sourceName: "Reader", sourceID: .reader, operation: "Loading default template", errorMessage: "Missing bundled template.html")
			return "[[body]]"
		}
		do {
			return try String(contentsOfFile: path, encoding: .utf8)
		} catch {
			ErrorLogNotification.post(sourceName: "Reader", sourceID: .reader, operation: "Loading default template", error: error)
			return "[[body]]"
		}
	}()

	func styleString() -> String {
		let base = articleTheme.css ?? ArticleRenderer.defaultStyleSheet
		// Appended after the theme's own CSS (not merged into styleSubstitutions'
		// macro dictionary) so it applies to every theme, including third-party
		// imported ones that have no idea this feature exists -- same reasoning as
		// removeFeedNameLink() in main_ios.js being theme-agnostic rather than
		// keyed to a specific theme's markup.
		let overrides = context.articleThemeOverrides
		if !overrides.isEmpty {
			return base + "\n" + overrides.cssOverrideBlock(themeCSS: base)
		}
		return base
	}

	func template() -> String {
		return articleTheme.template ?? ArticleRenderer.defaultTemplate
	}

	func articleSubstitutions() -> [String: String] {
		var d = [String: String]()

		guard let article = article else {
			assertionFailure("Article should have been set before calling this function.")
			return d
		}

		d["title"] = title
		d["preferred_link"] = (article.preferredLink ?? "").escapingSpecialXMLCharacters

		if let externalLink = article.externalLink, externalLink != article.preferredLink {
			d["external_link_label"] = NSLocalizedString("Link:", comment: "Link")
			d["external_link_stripped"] = externalLink.strippingHTTPOrHTTPSScheme.escapingSpecialXMLCharacters
			d["external_link"] = externalLink.escapingSpecialXMLCharacters
		} else {
			d["external_link_label"] = ""
			d["external_link_stripped"] = ""
			d["external_link"] = ""
		}

		d["body"] = body

		var components = URLComponents()
		components.scheme = Self.imageIconScheme
		components.path = article.articleID
		if let imageIconURLString = components.string {
			d["avatar_src"] = imageIconURLString
		} else {
			d["avatar_src"] = ""
		}

		if self.title.isEmpty {
			d["dateline_style"] = "articleDatelineTitle"
		} else {
			d["dateline_style"] = "articleDateline"
		}

		// Off by default (AppDefaults.shared.showFeedNameInReaderView): once
		// SmartFeedArticleGrouping can surface a book from more than one
		// feed, crediting it to just one feed's name is misleading, so the
		// reader view hides the feed name entirely unless the user turns it
		// back on. When on, ArticleFeedNaming resolves the same single-feed
		// vs. combined-feeds ("Fandom A, Search Results") name the timeline
		// cell shows, based on whichever smart feed (if any) this article is
		// currently being viewed from. Leaving feed_link_title empty here
		// (rather than skipping the template's own [[feed_link_title]]
		// token) is what lets main.js's removeFeedNameLink() strip the
		// link generically for every theme -- see that function's comment.
		if context.showFeedNameInReaderView {
			d["feed_link_title"] = (ArticleFeedNaming.displayName(for: article, timelineFeed: timelineFeed) ?? "").escapingSpecialXMLCharacters
		} else {
			d["feed_link_title"] = ""
		}
		d["feed_link"] = (article.feed?.homePageURL ?? "").escapingSpecialXMLCharacters

		d["byline"] = byline()

		let datePublished = article.logicalDatePublished
		// datetime_* is date-only: every article's time is auto-set to 12:00, so
		// a time component would carry no real information. All themes reference
		// these same tokens, so handling it here covers every theme without
		// editing each one. time_* tokens still carry the time.
		d["datetime_long"] = Self.longDateFormatter.string(from: datePublished)
		d["datetime_medium"] = Self.mediumDateFormatter.string(from: datePublished)
		d["datetime_short"] = Self.shortDateFormatter.string(from: datePublished)
		d["date_long"] = Self.longDateFormatter.string(from: datePublished)
		d["date_medium"] = Self.mediumDateFormatter.string(from: datePublished)
		d["date_short"] = Self.shortDateFormatter.string(from: datePublished)
		d["time_long"] = Self.longTimeFormatter.string(from: datePublished)
		d["time_medium"] = Self.mediumTimeFormatter.string(from: datePublished)
		d["time_short"] = Self.shortTimeFormatter.string(from: datePublished)

		return d
	}

	func byline() -> String {
		Self.byline(for: article)
	}

}

extension ArticleRenderer {

	static func byline(for article: Article?) -> String {
		guard let authors = article?.authors ?? article?.feed?.authors, !authors.isEmpty else {
			return ""
		}

		// If the author's name is the same as the feed, then we don't want to display it.
		// This code assumes that multiple authors would never match the feed name so that
		// if there feed owner has an article co-author all authors are given the byline.
		if authors.count == 1, let author = authors.first {
			if author.name == article?.feed?.nameForDisplay {
				return ""
			}
		}

		var byline = ""
		var isFirstAuthor = true

		for author in authors {
			if !isFirstAuthor {
				byline += ", "
			}
			isFirstAuthor = false

			var authorEmailAddress: String?
			if let emailAddress = author.emailAddress, !(emailAddress.contains("noreply@") || emailAddress.contains("no-reply@")) {
				authorEmailAddress = emailAddress
			}

			if let emailAddress = authorEmailAddress, emailAddress.contains(" ") {
				byline += emailAddress.escapingSpecialXMLCharacters // probably name plus email address
			} else if let name = author.name, let url = author.url {
				byline += name.escapingSpecialXMLCharacters.htmlByAddingLink(url.escapingSpecialXMLCharacters)
			} else if let name = author.name, let emailAddress = authorEmailAddress {
				byline += "\(name.escapingSpecialXMLCharacters) &lt;\(emailAddress.escapingSpecialXMLCharacters)&gt;"
			} else if let name = author.name {
				byline += name.escapingSpecialXMLCharacters
			} else if let emailAddress = authorEmailAddress {
				byline += "&lt;\(emailAddress.escapingSpecialXMLCharacters)&gt;" // TODO: mailto link
			} else if let url = author.url {
				byline += String.htmlWithLink(url.escapingSpecialXMLCharacters)
			}
		}

		return byline
	}

}

// The default stylesheet and style macro values are used outside this file (theme
// color probe, theme preview, tests), so they live in an internal extension. Members of the private
// extension above default to fileprivate.

extension ArticleRenderer {

	static var defaultStyleSheet: String = {
		guard let path = Bundle.main.path(forResource: "stylesheet", ofType: "css") else {
			ErrorLogNotification.post(sourceName: "Reader", sourceID: .reader, operation: "Loading default stylesheet", errorMessage: "Missing bundled stylesheet.css")
			return ""
		}
		do {
			let s = try String(contentsOfFile: path, encoding: .utf8)
			return "\n\(s)\n"
		} catch {
			ErrorLogNotification.post(sourceName: "Reader", sourceID: .reader, operation: "Loading default stylesheet", error: error)
			return ""
		}
	}()

	func styleSubstitutions() -> [String: String] {
		Self.styleSubstitutions()
	}

	/// The macro values a theme's stylesheet receives. Static so the app can build
	/// the same dictionary without a renderer instance (theme color probe, preview).
	static func styleSubstitutions() -> [String: String] {
		var d = [String: String]()
		let bodyFont = UIFont.preferredFont(forTextStyle: .body)
		d["font-size"] = String(describing: bodyFont.pointSize)
		return d
	}

}

// MARK: - Article extension

@MainActor private extension Article {

	var baseURL: URL? {
		var s = link
		if s == nil {
			s = feed?.homePageURL
		}
		if s == nil {
			s = feed?.url
		}

		guard let urlString = s else {
			return nil
		}
		var urlComponents = URLComponents(string: urlString)
		if urlComponents == nil {
			return nil
		}

		// Can’t use url-with-fragment as base URL. The webview won’t load. See scripting.com/rss.xml for example.
		urlComponents!.fragment = nil
		guard let url = urlComponents!.url, url.scheme == "http" || url.scheme == "https" else {
			return nil
		}
		return url
	}
}

// MARK: - Synthesized AO3 preface

extension ArticleRenderer {

	/// A front-matter block mirroring AO3's own metadata table
	/// (rating/warning/category/fandom/relationships/characters/language/
	/// series/stats), synthesized from Workstream 1's already-parsed
	/// metadata on `article` -- used only as a fallback for the window
	/// before a chapter fetch has ever succeeded.
	///
	/// Once `AO3ChapterFetcher` succeeds once, the real `<dl class="work
	/// meta group">` block is captured verbatim by `AO3ChapterHTMLExtractor`
	/// and baked directly into the front of `article.contentHTML` -- at that
	/// point this function must return nil, or the real block and this
	/// synthesized approximation would both show, stacked. That's the
	/// `article.contentHTML == nil` guard below: it's not just "don't
	/// crash on missing data", it's the actual real-vs-synthesized switch.
	///
	/// Synthesizes an AO3 preface from `Article`'s parsed metadata fields
	/// before the first full chapter fetch (`contentHTML == nil`). When the
	/// article represents an AO3 work (`AO3Link.workID(fromBookKey:)` is
	/// non-nil), tag, series, and collection entries receive synthesized AO3
	/// URLs via `AO3Link`; non-AO3 items render plain text without AO3 links.
	///
	/// Ambrosia items always arrive with `contentHTML` already populated, so
	/// this fallback never fires for them and cannot stack a second preface.
	nonisolated static func ao3SyntheticPrefaceHTML(for article: Article, statsVisible: Bool? = nil) -> String? {
		guard article.contentHTML == nil else {
			return nil
		}
		guard statsVisible ?? AppDefaults.shared.statsVisible else {
			return nil
		}
		guard article.fandoms != nil
				|| article.ratings != nil
				|| article.warnings != nil
				|| article.categories != nil
				|| article.additionalTags != nil
				|| article.language != nil
				|| article.collections != nil else {
			return nil
		}

		let isAO3Work = AO3Link.workID(fromBookKey: article.bookKey) != nil

		var rows: [AO3PrefaceRow] = []
		func appendRow(_ label: String, _ values: [String]?, kind: String, isWide: Bool = false, linked: Bool = true) {
			guard let values, !values.isEmpty else {
				return
			}
			let entries = values.map { value in
				let href = (isAO3Work && linked) ? AO3Link.tagURL(for: value)?.absoluteString : nil
				return AO3TagEntry(text: value, href: href)
			}
			rows.append(AO3PrefaceRow(label: label, values: entries, isWide: isWide, kind: kind))
		}

		appendRow("Rating:", article.ratings, kind: "rating")
		appendRow("Archive Warning:", article.warnings, kind: "warning", isWide: true)
		appendRow("Category:", article.categories, kind: "category")
		appendRow("Fandom:", article.fandoms, kind: "fandom", isWide: true)
		appendRow("Relationships:", article.relationships, kind: "relationship", isWide: true)
		appendRow("Characters:", article.characters, kind: "character", isWide: true)
		appendRow("Additional Tags:", article.additionalTags, kind: "freeform", isWide: true)

		if let language = article.language, !language.isEmpty {
			appendRow("Language:", [language], kind: "language", linked: false)
		}

		if let series = article.series, !series.isEmpty {
			let entries = series.map { entry in
				let href = isAO3Work ? entry.ao3ID.flatMap { AO3Link.seriesURL(id: $0)?.absoluteString } : nil
				return AO3TagEntry(text: entry.name, href: href, prefix: "Part \(entry.index) of ", ao3ID: entry.ao3ID, previousWorkURL: entry.previousWorkURL, nextWorkURL: entry.nextWorkURL, index: entry.index)
			}
			rows.append(AO3PrefaceRow(label: "Series:", values: entries, isSeriesNavigation: true, kind: "series"))
		}

		if let collections = article.collections, !collections.isEmpty {
			let entries = collections.map { entry in
				let href = isAO3Work ? entry.slug.flatMap { AO3Link.collectionURL(slug: $0)?.absoluteString } : nil
				return AO3TagEntry(text: entry.name, href: href)
			}
			rows.append(AO3PrefaceRow(label: "Collections:", values: entries, isWide: true, kind: "collections"))
		}

		var statsRows: [AO3PrefaceStatsRow] = []
		if let datePublished = article.datePublished {
			statsRows.append(AO3PrefaceStatsRow(label: "Published:", value: ao3StatsDateFormatStyle.format(datePublished)))
		}
		if let dateModified = article.dateModified, dateModified != article.datePublished {
			statsRows.append(AO3PrefaceStatsRow(label: "Updated:", value: ao3StatsDateFormatStyle.format(dateModified)))
		}
		if let wordCount = article.wordCount {
			statsRows.append(AO3PrefaceStatsRow(label: "Words:", value: String(wordCount)))
		}
		if let chapterCurrent = article.chapterCurrent {
			let total = article.chapterTotal.map(String.init) ?? "?"
			statsRows.append(AO3PrefaceStatsRow(label: "Chapters:", value: "\(chapterCurrent)/\(total)"))
		}
		if let commentCount = article.commentCount {
			statsRows.append(AO3PrefaceStatsRow(label: "Comments:", value: String(commentCount)))
		}
		if let kudosCount = article.kudosCount {
			statsRows.append(AO3PrefaceStatsRow(label: "Kudos:", value: String(kudosCount)))
		}
		if let bookmarkCount = article.bookmarkCount {
			statsRows.append(AO3PrefaceStatsRow(label: "Bookmarks:", value: String(bookmarkCount)))
		}
		if let hitCount = article.hitCount {
			statsRows.append(AO3PrefaceStatsRow(label: "Hits:", value: String(hitCount)))
		}

		return AO3PrefaceRenderer.html(id: "ao3SyntheticPreface", data: AO3PrefaceData(rows: rows, statsRows: statsRows))
	}

	/// The synthetic-preface path's counterpart to
	/// `AO3ChapterHTMLExtractor.serializedContentHTML`'s footer append --
	/// both call the same `AO3PrefaceRenderer.seriesFooterHTML(entries:)`
	/// builder (Phase 3b) so a future markup tweak only happens once.
	/// Gated on `article.contentHTML == nil` for the same real-vs-
	/// synthesized reason `ao3SyntheticPrefaceHTML` is (see that
	/// function's doc comment) -- once a chapter fetch has succeeded once,
	/// the footer is already baked into contentHTML and this must return
	/// nil, or the two would stack. Deliberately not gated behind
	/// `AppDefaults.shared.statsVisible` the way the preface itself is:
	/// the footer is navigation, not a stats display, so hiding stats
	/// shouldn't also hide the only way to reach an adjacent series work
	/// before a chapter has ever been fetched.
	nonisolated static func ao3SyntheticSeriesFooterHTML(for article: Article) -> String? {
		guard article.contentHTML == nil else {
			return nil
		}
		guard let series = article.series, !series.isEmpty else {
			return nil
		}
		let entries = series.map { entry in
			ParsedSeriesEntry(name: entry.name, index: entry.index, ao3ID: entry.ao3ID, previousWorkURL: entry.previousWorkURL, nextWorkURL: entry.nextWorkURL)
		}
		return AO3PrefaceRenderer.seriesFooterHTML(entries: entries)
	}

	/// Wraps an AO3 stub (`contentHTML == nil`) in the same `#workskin` +
	/// `div.preface.group` markup that `AO3ChapterHTMLExtractor` emits for a
	/// fetched work. Keeps Reversi's `.rv:has(#workskin) .rvHead` rule and the
	/// editorial themes' `.summary.module` styling consistent between stubs and
	/// loaded works so the top of the page does not flip or shift on fetch completion.
	nonisolated static func ao3SyntheticWorkskinStubHTML(
		for article: Article,
		sanitizedTitle: String,
		bylineHTML: String,
		summaryHTML: String?
	) -> String? {
		guard article.contentHTML == nil else {
			return nil
		}
		let isSingleAO3Work = AO3FetchPolicy.workID(fromBookKey: article.bookKey) != nil
		let isAnthology = article.bookKey.hasPrefix(BookKeyPrefix.ao3Series) || article.bookKey.hasPrefix(BookKeyPrefix.calibreSeries)
		guard isSingleAO3Work || isAnthology else {
			return nil
		}

		var prefaceParts = [String]()
		let trimmedTitle = sanitizedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmedTitle.isEmpty {
			prefaceParts.append("<h2 class=\"title heading\">\(trimmedTitle)</h2>")
		}
		let trimmedByline = bylineHTML.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmedByline.isEmpty {
			prefaceParts.append("<h3 class=\"byline heading\">\(trimmedByline)</h3>")
		}
		if let summaryHTML, !summaryHTML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			let summaryHeading = NSLocalizedString("Summary:", comment: "AO3 work summary heading").escapingSpecialXMLCharacters
			prefaceParts.append("<div class=\"summary module\"><h3 class=\"heading\">\(summaryHeading)</h3><blockquote class=\"userstuff\">\(summaryHTML)</blockquote></div>")
		}
		return "<div id=\"workskin\"><div class=\"preface group\">\(prefaceParts.joined())</div></div>"
	}

	/// Inline status/error notice and optional manual Fetch/Retry button for
	/// an AO3 stub (`contentHTML == nil`), or an inline Check-for-Updates
	/// failure notice when cached content is present and a refresh failed.
	nonisolated static func ao3StubNoticeHTML(
		for article: Article,
		isFetching: Bool? = nil,
		lastFailureMessage: String? = nil
	) -> String? {
		let isSingleAO3Work = AO3FetchPolicy.workID(fromBookKey: article.bookKey) != nil
		let isAnthology = article.bookKey.hasPrefix(BookKeyPrefix.ao3Series) || article.bookKey.hasPrefix(BookKeyPrefix.calibreSeries)
		let isAmbrosiaStub = article.ambrosiaContentURL != nil
		guard isSingleAO3Work || isAnthology || isAmbrosiaStub else {
			return nil
		}

		if article.contentHTML != nil {
			guard let failure = lastFailureMessage ?? AO3ChapterFetcher.shared.lastFetchFailureMessage(forArticleID: article.articleID) else {
				return nil
			}
			let message = String(format: NSLocalizedString("Update check failed: %@", comment: "Inline notice when checking for updates on a cached AO3 work fails"), failure)
			let escapedMessage = message.escapingSpecialXMLCharacters
			let canRetry = AO3FetchPolicy.canCheckForUpdates(for: article) && AO3FetchPolicy.isNetworkRequestAllowed(for: article)
			if canRetry {
				let retryLabel = NSLocalizedString("Retry", comment: "Button in notice to retry checking for updates").escapingSpecialXMLCharacters
				return "<div class='ao3ChapterFetchNotice'><p>\(escapedMessage)</p><a class='nectarButton ao3ChapterFetchButton' href='nectar-ao3-fetch://retry'>\(retryLabel)</a></div>"
			}
			return "<div class='ao3ChapterFetchNotice'><p>\(escapedMessage)</p></div>"
		}

		let message: String
		let action: (href: String, label: String)?
		let canFetchManually = isAmbrosiaStub || (AO3FetchPolicy.canCheckForUpdates(for: article) && AO3FetchPolicy.isNetworkRequestAllowed(for: article))

		if isFetching ?? AO3ChapterFetcher.shared.isFetching(articleID: article.articleID) {
			message = NSLocalizedString("Fetching full work from AO3…", comment: "Inline notice while AO3 full text is being downloaded")
			action = nil
		} else if let failure = lastFailureMessage ?? AO3ChapterFetcher.shared.lastFetchFailureMessage(forArticleID: article.articleID) {
			message = String(format: NSLocalizedString("Full text unavailable: %@", comment: "Inline notice in the reader when AO3 full text could not be loaded; the placeholder is the reason"), failure)
			action = canFetchManually ? ("nectar-ao3-fetch://retry", NSLocalizedString("Retry", comment: "Button in stub notice to retry fetching full AO3 work")) : nil
		} else if article.ao3ConfirmedMissingAt != nil {
			message = NSLocalizedString("Full text unavailable: AO3 previously reported this work as missing or inaccessible.", comment: "Inline notice when AO3 previously returned 404/410 for a stub")
			action = canFetchManually ? ("nectar-ao3-fetch://retry", NSLocalizedString("Retry", comment: "Button in stub notice to retry fetching full AO3 work")) : nil
		} else if !AO3FetchPolicy.isNetworkRequestAllowed(for: article) {
			message = NSLocalizedString("Full text not fetched: AO3 network requests are disabled for Ambrosia items in Settings.", comment: "Inline notice when Ambrosia network updates are disabled")
			action = nil
		} else if !isSingleAO3Work {
			message = NSLocalizedString("Full text unavailable: combined series works cannot be fetched from a single AO3 page.", comment: "Inline notice for anthology/combined-series stubs")
			action = nil
		} else {
			message = NSLocalizedString("Showing feed summary stub. Full work text has not been fetched yet.", comment: "Inline notice when an AO3 stub is waiting to be fetched")
			action = canFetchManually ? ("nectar-ao3-fetch://fetch", NSLocalizedString("Fetch Full Work", comment: "Button in stub notice to manually fetch full AO3 work")) : nil
		}

		let escapedMessage = message.escapingSpecialXMLCharacters
		if let action {
			let escapedLabel = action.label.escapingSpecialXMLCharacters
			return "<div class='ao3ChapterFetchNotice'><p>\(escapedMessage)</p><a class='nectarButton ao3ChapterFetchButton' href='\(action.href)'>\(escapedLabel)</a></div>"
		}
		return "<div class='ao3ChapterFetchNotice'><p>\(escapedMessage)</p></div>"
	}
}

extension ArticleRenderer {

	/// AO3 authors sometimes fake a paragraph's first-line indent with literal
	/// leading whitespace -- repeated spaces or, more often, `&nbsp;` sequences,
	/// since HTML collapses plain spaces but not non-breaking ones -- typed
	/// directly into the work's own text. That's real content, preserved
	/// verbatim by both `AO3ChapterHTMLExtractor.serializedContentHTML` (the
	/// on-demand refetch path) and Ambrosia's own
	/// `content_html` (the initial-import path), so it survives unchanged into
	/// `article.body` and would otherwise stack on top of whatever indent the
	/// app's own `ArticleThemeOverrides.paragraphIndent`/theme CSS applies --
	/// `text-indent` only affects the line box, it can't retroactively
	/// un-render literal characters already sitting at the start of the text
	/// content. Stripped once here, at the single choke point where every
	/// AO3-sourced HTML path already converges into `self.body`, rather than
	/// fixing each producer separately.
	///
	/// Only matches whitespace immediately after a `<p...>` opening tag, so it
	/// can't reach into unrelated whitespace elsewhere in the document (between
	/// block elements, inside `<pre>`, etc.), can't fire on the
	/// `contentText`/`summary` plain-text fallbacks (neither ever contains a
	/// literal `<p` substring), and is a harmless no-op against `bodyPrefix`'s
	/// synthesized preface/notice `<p>` tags and `bodySuffix`'s synthesized
	/// series-footer heading `<p>` tag, none of which ever start with
	/// whitespace.
	private nonisolated static let fakeParagraphIndentRegex = try! NSRegularExpression(
		pattern: #"(?i)(<p(?:\s[^>]*)?>)((?:&nbsp;|&#160;|&#xA0;|\s)+)"#
	)

	nonisolated static func stripFakeParagraphIndents(_ html: String) -> String {
		let range = NSRange(html.startIndex..<html.endIndex, in: html)
		return fakeParagraphIndentRegex.stringByReplacingMatches(in: html, range: range, withTemplate: "$1")
	}
}
