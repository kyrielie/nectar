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

	private init(article: Article?, theme: ArticleTheme, timelineFeed: SidebarItem? = nil) {
		self.article = article
		self.articleTheme = theme
		self.title = ArticleStringFormatter.sanitizedTitle(article?.title, forHTML: true) ?? ""

		var bodyPrefix = ""
		if let article {
			// Hidden, attribute-only state marker for theme CSS. First thing in the
			// body so it precedes both the synthetic and the fetched preface.
			bodyPrefix += Self.nectarStateMarkerHTML(for: article, showChapterCommentLinks: AppDefaults.shared.showChapterCommentLinksInReader)
		}
		if let article, let prefaceHTML = Self.ao3SyntheticPrefaceHTML(for: article) {
			bodyPrefix += prefaceHTML
		}

		// Inline series navigation footer (Phase 3b), synthetic-preface
		// path -- the real-fetch path's equivalent footer is baked
		// straight into article.contentHTML by
		// AO3ChapterHTMLExtractor.serializedContentHTML, so this only
		// ever fires for the same nil-contentHTML window
		// ao3SyntheticPrefaceHTML's own guard covers, via the shared
		// ao3SyntheticSeriesFooterHTML(for:) below.
		var bodySuffix = ""
		if let article, let footerHTML = Self.ao3SyntheticSeriesFooterHTML(for: article) {
			bodySuffix += footerHTML
		}

		if let article, let stubNotice = Self.ao3StubNoticeHTML(for: article) {
			// contentHTML is nil on an AO3 stub -- surface whether a fetch is
			// in flight, why it failed, or offer a manual Fetch/Retry button.
			bodyPrefix += stubNotice
		}
		self.body = Self.stripFakeParagraphIndents(bodyPrefix + (article?.body ?? "") + bodySuffix)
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
	nonisolated static func nectarStateMarkerHTML(for article: Article, showChapterCommentLinks: Bool = false) -> String {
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
		return "<span id=\"nectarState\" \(attributes.joined(separator: " ")) hidden aria-hidden=\"true\"></span>"
	}

	// MARK: - API

	static func articleHTML(article: Article, theme: ArticleTheme, timelineFeed: SidebarItem? = nil) -> Rendering {
		let renderer = ArticleRenderer(article: article, theme: theme, timelineFeed: timelineFeed)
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
		let overrides = AppDefaults.shared.articleThemeOverrides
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
		d["preferred_link"] = article.preferredLink ?? ""

		if let externalLink = article.externalLink, externalLink != article.preferredLink {
			d["external_link_label"] = NSLocalizedString("Link:", comment: "Link")
			d["external_link_stripped"] = externalLink.strippingHTTPOrHTTPSScheme
			d["external_link"] = externalLink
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
		if AppDefaults.shared.showFeedNameInReaderView {
			d["feed_link_title"] = ArticleFeedNaming.displayName(for: article, timelineFeed: timelineFeed) ?? ""
		} else {
			d["feed_link_title"] = ""
		}
		d["feed_link"] = article.feed?.homePageURL ?? ""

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
				byline += emailAddress // probably name plus email address
			} else if let name = author.name, let url = author.url {
				byline += name.htmlByAddingLink(url)
			} else if let name = author.name, let emailAddress = authorEmailAddress {
				byline += "\(name) &lt;\(emailAddress)&gt;"
			} else if let name = author.name {
				byline += name
			} else if let emailAddress = authorEmailAddress {
				byline += "&lt;\(emailAddress)&gt;" // TODO: mailto link
			} else if let url = author.url {
				byline += String.htmlWithLink(url)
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
	/// Before that first successful fetch, this is still worth showing --
	/// it's the strongest available check that Workstream 1's feed parsing
	/// itself is correct, since it doesn't depend on a successful chapter
	/// fetch at all. It also means real AO3 tag links are only available
	/// post-fetch; this fallback intentionally doesn't attempt to
	/// reconstruct AO3's tag-URL encoding scheme (see the design discussion
	/// that led to full extraction instead of synthesis, for the case where
	/// contentHTML does exist) -- rows here are plain text.
	///
	/// This guard also happens to be exactly the right check for Ambrosia
	/// items, which always arrive with contentHTML already populated
	/// (Ambrosia's JSON feed sets content_html directly, including its own
	/// complete preface) -- they never have a nil contentHTML to fall back
	/// from, so this never fires for them and there's no risk of stacking a
	/// second preface above Ambrosia's own.
	nonisolated static func ao3SyntheticPrefaceHTML(for article: Article) -> String? {
		guard article.contentHTML == nil else {
			return nil
		}
		// Personalization plan item 6 ("Stats-visibility toggles"): this
		// entire function exists to synthesize the same rating/warning/
		// category/fandom/relationships/characters/series/stats block the
		// toggle is meant to hide, so when it's off there's nothing left
		// here worth rendering -- same shared AppDefaults.shared.statsVisible
		// gate MainTimelineCellData.init(article:...) uses, so hiding stats
		// in the timeline and hiding them in the reader always agree.
		guard AppDefaults.shared.statsVisible else {
			return nil
		}
		guard article.fandoms != nil || article.ratings != nil || article.warnings != nil || article.categories != nil else {
			return nil
		}

		var rows: [AO3PrefaceRow] = []
		func appendRow(_ label: String, _ values: [String]?, kind: String, isWide: Bool = false) {
			guard let values, !values.isEmpty else {
				return
			}
			rows.append(AO3PrefaceRow(label: label, values: values.map { AO3TagEntry(text: $0) }, isWide: isWide, kind: kind))
		}

		appendRow("Rating:", article.ratings, kind: "rating")
		// isWide: matches AO3ChapterHTMLExtractor's real-fetch path -- see
		// its comment on the "warning" class token for why (long fixed
		// AO3 phrases, often two or three at once, not merely many
		// values).
		appendRow("Archive Warning:", article.warnings, kind: "warning", isWide: true)
		appendRow("Category:", article.categories, kind: "category")
		// Fandom/Relationships/Characters render wide (full preface width,
		// own line below the label) -- matching AO3ChapterHTMLExtractor's
		// real-fetch path, since these can carry dozens of values just as
		// easily in Ambrosia's own parsed fields as off a live AO3 page.
		appendRow("Fandom:", article.fandoms, kind: "fandom", isWide: true)
		appendRow("Relationships:", article.relationships, kind: "relationship", isWide: true)
		appendRow("Characters:", article.characters, kind: "character", isWide: true)
		// Additional Tags (AO3's freeform tags) has no home on Article at
		// all -- Workstream 1 doesn't parse a distinct freeform-tags bucket
		// from the Atom feed, so there's nothing to synthesize this row
		// from. Flagged here rather than silently dropped: if this becomes
		// a priority, it needs a Workstream 1 change first, not a change
		// here.

		if let series = article.series, !series.isEmpty {
			// isSeriesNavigation: true, same as AO3ChapterHTMLExtractor's
			// real-fetch path -- ao3ID comes through even here (Ambrosia's
			// `_ambrosia.series` entries do carry `ao3_id`, see
			// docs/ambrosia-feed.md), so a synthetic-preface First
			// link can still be live. previousWorkURL/nextWorkURL are
			// always nil on an Ambrosia-sourced entry (no such key in
			// that wire format), so Previous/Next fall out of
			// AO3PrefaceRenderer's own nil-check as the grayed, unlinked
			// state for every row built here -- nothing special-cased
			// for that, it's just what an always-nil field produces.
			let entries = series.map { entry in
				AO3TagEntry(text: entry.name, prefix: "Part \(entry.index) of ", ao3ID: entry.ao3ID, previousWorkURL: entry.previousWorkURL, nextWorkURL: entry.nextWorkURL, index: entry.index)
			}
			rows.append(AO3PrefaceRow(label: "Series:", values: entries, isSeriesNavigation: true, kind: "series"))
		}

		// Collections: deliberately not synthesized here -- flagged as an
		// open decision (no Workstream 1 field exists for it; Ambrosia's
		// own collections list comes from a different data source than the
		// Atom feed this app parses). Revisit once that's decided.

		// Each stat is its own row -- matching AO3's own dt/dd-per-stat
		// shape (and AO3PrefaceRenderer's rendering of it) rather than a
		// single bundled "Stats:" row, so the two paths produce identical
		// markup (see AO3PrefaceRenderer).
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
			// "?" for an unposted/unknown total, matching AO3's own
			// "Chapters: N/?" convention for an in-progress work whose
			// planned length the author hasn't declared.
			let total = article.chapterTotal.map(String.init) ?? "?"
			statsRows.append(AO3PrefaceStatsRow(label: "Chapters:", value: "\(chapterCurrent)/\(total)"))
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
		guard isSingleAO3Work || isAnthology else {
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
				return "<div class='ao3ChapterFetchNotice'><p>\(escapedMessage)</p><a class='ao3ChapterFetchButton' href='nectar-ao3-fetch://retry'>\(retryLabel)</a></div>"
			}
			return "<div class='ao3ChapterFetchNotice'><p>\(escapedMessage)</p></div>"
		}

		let message: String
		let action: (href: String, label: String)?
		let canFetchManually = AO3FetchPolicy.canCheckForUpdates(for: article) && AO3FetchPolicy.isNetworkRequestAllowed(for: article)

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
			return "<div class='ao3ChapterFetchNotice'><p>\(escapedMessage)</p><a class='ao3ChapterFetchButton' href='\(action.href)'>\(escapedLabel)</a></div>"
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
