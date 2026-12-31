//
//  AO3PrefaceRenderer.swift
//  RSParser
//
//  Created for the Nectar fork.
//

import Foundation
import RSParser

/// One value in an `AO3PrefaceRow` -- a tag/fandom/series/etc entry. `href`
/// is nil for plain text (such as language or non-AO3 stub rows) and
/// populated for AO3 tag/series/collection links, either extracted from a
/// fetched page's `<a>` elements or synthesized via `AO3Link` for AO3 stubs. `prefix` is unlinked text that sits ahead of `text` in
/// the same value -- used only by series rows ("Part 1 of " ahead of the
/// linked series name); every other row leaves it empty.
///
/// `ao3ID`/`previousWorkURL`/`nextWorkURL` are inline-series-navigation
/// data, populated only on entries belonging to a `AO3PrefaceRow` with
/// `isSeriesNavigation == true` -- every other row's entries leave all
/// three nil. Carried here (rather than as a separate parallel array)
/// so the renderer can build each series entry's own First/Previous/Next
/// links right alongside its name in a single per-entry pass.
public struct AO3TagEntry: Sendable, Equatable {
	public let text: String
	public let href: String?
	public let prefix: String
	public let ao3ID: String?
	public let previousWorkURL: String?
	public let nextWorkURL: String?
	public let index: Int

	public init(text: String, href: String? = nil, prefix: String = "", ao3ID: String? = nil, previousWorkURL: String? = nil, nextWorkURL: String? = nil, index: Int = 0) {
		self.text = text
		self.href = href
		self.prefix = prefix
		self.ao3ID = ao3ID
		self.previousWorkURL = previousWorkURL
		self.nextWorkURL = nextWorkURL
		self.index = index
	}
}

/// One renderable row of the preface -- rating/warning/category/fandom/
/// relationships/characters/freeform/language/series/collections. `label`
/// already carries its own trailing colon (AO3's own `<dt>` text does, e.g.
/// "Rating:", and the pre-fetch synthetic path supplies it the same way),
/// so the renderer doesn't add one.
public struct AO3PrefaceRow: Sendable, Equatable {
	public let label: String
	public let values: [AO3TagEntry]

	/// True for rows that can carry a large, unbounded number of values --
	/// Fandom, Relationships, Characters, Additional Tags (freeform) -- as
	/// opposed to short/bounded rows like Rating or Category. A wide row
	/// renders its `<dd>` spanning the full preface width on its own line
	/// below the label, instead of squeezed into the label-adjacent grid
	/// column alongside every other row: a work with dozens of relationship
	/// or freeform tags otherwise wraps its tag list inside a column that's
	/// only as wide as "1fr" of the label column leaves free, wasting the
	/// row's own label-height line and most of the preface's width.
	public let isWide: Bool

	/// True only for the Series row. Inline series navigation needs one
	/// `<dt>Series:</dt><dd>...</dd>` pair *per entry* (each with its own
	/// trailing First/Previous/Next links), not the generic
	/// comma-joined-into-one-`<dd>` shape every other row uses -- a work
	/// in two series has two separately-navigable rows, not one row
	/// listing two names. `AO3PrefaceRenderer.html(id:data:)` special-cases
	/// this flag rather than joining `values` with the generic renderer.
	public let isSeriesNavigation: Bool

	/// Row type for theme styling: one of `rating`, `category`, `warning`,
	/// `fandom`, `relationship`, `character`, `freeform`, `language`,
	/// `series`, `collections`. Rendered as `data-kind` on the row's `<dt>`
	/// and `<dd>`; nil renders nothing, so output for a row without a kind
	/// is unchanged. Themes must treat a missing `data-kind` as the default
	/// (single-color) look, because preface HTML already stored in
	/// `contentHTML` predates this attribute until its next refetch.
	public let kind: String?

	public init(label: String, values: [AO3TagEntry], isWide: Bool = false, isSeriesNavigation: Bool = false, kind: String? = nil) {
		self.label = label
		self.values = values
		self.isWide = isWide
		self.isSeriesNavigation = isSeriesNavigation
		self.kind = kind
	}
}

/// One stats line (Published/Updated/Words/Chapters/Comments/Kudos/
/// Bookmarks/Hits) as an already-formatted label/value pair, rendered as
/// its own inline `<dt>`/`<dd>` row rather than bundled together, so a
/// long value never wraps under its label.
public struct AO3PrefaceStatsRow: Sendable, Equatable {
	public let label: String
	public let value: String

	public init(label: String, value: String) {
		self.label = label
		self.value = value
	}
}

/// Everything needed to render one preface: the tag-style rows, then the
/// stats rows, in that order.
public struct AO3PrefaceData: Sendable, Equatable {
	public let rows: [AO3PrefaceRow]
	public let statsRows: [AO3PrefaceStatsRow]

	public init(rows: [AO3PrefaceRow], statsRows: [AO3PrefaceStatsRow]) {
		self.rows = rows
		self.statsRows = statsRows
	}
}

/// Renders `AO3PrefaceData` into the same markup shape regardless of
/// caller: `AO3ChapterHTMLExtractor` feeds it real, structured data parsed
/// off a fetched AO3 page (real tag hrefs included); `ArticleRenderer`
/// feeds it a synthesized `AO3PrefaceData` built from `Article`'s
/// already-parsed fields before any chapter fetch has succeeded (including
/// synthesized `AO3Link` URLs for AO3 works). Only the caller-supplied `id`
/// (`ao3Preface` vs
/// `ao3SyntheticPreface`) distinguishes them, so the stylesheet can share
/// one rule set (see stylesheet.css) instead of two.
///
/// No sanitizer exists anywhere in this app's rendering pipeline (see
/// `ArticleRenderer`/`MacroProcessor`) -- every value substituted here is
/// escaped by hand, whether it came from a live AO3 fetch or from
/// already-parsed feed content.
public enum AO3PrefaceRenderer {

	public static func html(id: String, data: AO3PrefaceData) -> String? {
		var rowsHTML = ""

		for row in data.rows {
			if row.isSeriesNavigation {
				rowsHTML += seriesNavigationRowsHTML(row)
				continue
			}
			let isCategory = row.kind == "category"
			let joined = row.values.map { isCategory ? renderedCategoryEntry($0) : renderedEntry($0) }.joined(separator: ", ")
			guard !joined.isEmpty else { continue }
			let classAttribute = row.isWide ? " class='wide'" : ""
			let kindAttr = kindAttribute(for: row)
			rowsHTML += "<dt\(classAttribute)\(kindAttr)>\(escape(row.label))</dt><dd\(classAttribute)\(kindAttr)>\(joined)</dd>"
		}
		for stat in data.statsRows {
			guard !stat.value.isEmpty else { continue }
			rowsHTML += "<dt>\(escape(stat.label))</dt><dd>\(escape(stat.value))</dd>"
		}

		guard !rowsHTML.isEmpty else {
			return nil
		}
		return "<div id='\(escapeAttribute(id))' class='ao3Preface'><dl class='tags'>\(rowsHTML)</dl></div>"
	}

	/// One `<dt>Series:</dt><dd>...</dd>` pair per entry, not the generic
	/// comma-joined single `<dd>` every other row uses (Phase 3b) -- a
	/// work in two series gets two separately-navigable rows, each with
	/// its own trailing First / Previous / Next links, instead of one row
	/// listing two names with no way to tell which link belongs to which
	/// series. Each entry's own `ao3ID`/`previousWorkURL`/`nextWorkURL`
	/// (populated by `AO3ChapterHTMLExtractor.parseWorkHeader`'s series
	/// branch and `ArticleRenderer.ao3SyntheticPrefaceHTML`, both setting
	/// `AO3PrefaceRow.isSeriesNavigation`) feeds the same
	/// `seriesNavigationLinksHTML(ao3ID:index:previousWorkURL:nextWorkURL:)`
	/// helper the bottom footer (`seriesFooterHTML`) uses, so a future
	/// markup tweak to the link line itself only happens once.
	private static func seriesNavigationRowsHTML(_ row: AO3PrefaceRow) -> String {
		var result = ""
		for entry in row.values {
			let nameHTML = renderedEntry(entry)
			guard !nameHTML.isEmpty else { continue }
			let linksHTML = seriesNavigationLinksHTML(ao3ID: entry.ao3ID, index: entry.index, previousWorkURL: entry.previousWorkURL, nextWorkURL: entry.nextWorkURL, asButton: false)
			// class='wide', same as every other multi-value tag row (Fandom/
			// Relationships/Characters/Additional Tags, see the generic branch
			// above): drops this row to its own full-width line below the
			// label instead of confining it to the narrow 1fr value column,
			// where .ao3SeriesPrefaceLinks's white-space: nowrap would
			// otherwise push the row (and the whole preface) past the
			// container's width.
			let kindAttr = kindAttribute(for: row)
			result += "<dt class='wide'\(kindAttr)>\(escape(row.label))</dt><dd class='wide'\(kindAttr)><span class='ao3SeriesPrefaceEntry'>\(nameHTML)</span> <span class='ao3SeriesPrefaceLinks'>\(linksHTML)</span></dd>"
		}
		return result
	}

	private static func renderedEntry(_ entry: AO3TagEntry) -> String {
		let prefix = escape(entry.prefix)
		let text = escape(entry.text)
		guard let href = entry.href else {
			return prefix + text
		}
		return "\(prefix)<a href='\(escapeAttribute(href))'>\(text)</a>"
	}

	private static func kindAttribute(for row: AO3PrefaceRow) -> String {
		guard let kind = row.kind, !kind.isEmpty else {
			return ""
		}
		return " data-kind='\(escapeAttribute(kind))'"
	}

	/// Fixed AO3 category label to `data-value` slug map. Unknown text gets
	/// no attribute and renders exactly like `renderedEntry`.
	private static let categorySlugs: [String: String] = [
		"F/F": "ff", "F/M": "fm", "M/M": "mm", "Gen": "gen", "Multi": "multi", "Other": "other"
	]

	/// Category values carry `data-value` so a theme can color each one
	/// (F/F, Gen, and so on). A linked value gets the attribute on its `<a>`;
	/// plain text (the pre-fetch synthetic preface) is wrapped in a `<span>`
	/// carrying it.
	private static func renderedCategoryEntry(_ entry: AO3TagEntry) -> String {
		guard let slug = categorySlugs[entry.text] else {
			return renderedEntry(entry)
		}
		let prefix = escape(entry.prefix)
		let text = escape(entry.text)
		guard let href = entry.href else {
			return "\(prefix)<span data-value='\(slug)'>\(text)</span>"
		}
		return "\(prefix)<a href='\(escapeAttribute(href))' data-value='\(slug)'>\(text)</a>"
	}

	static func escape(_ string: String) -> String {
		AO3HTMLHelpers.escapeHTMLText(string)
	}

	private static func escapeAttribute(_ string: String) -> String {
		AO3HTMLHelpers.escapeHTMLAttribute(string)
	}

	// MARK: - Inline series navigation footer (Phase 3b)

	/// "This work is part of ..." block, appended after the article body --
	/// one entry per series membership, each with its own First / Previous /
	/// Next links (inline-series-navigation plan, Phase 3a/3b). Typed
	/// against `[ParsedSeriesEntry]`, not `[ArticleSeriesEntry]`, since this
	/// module (RSParser) can't depend on the Articles module -- the two
	/// types carry identical navigation fields, so nothing is lost typing
	/// against the RSParser-local one here. Both `AO3ChapterHTMLExtractor.
	/// serializedContentHTML` (real-fetch path) and, once Phase 3b's
	/// synthetic-preface caller is wired up, `ArticleRenderer` call this
	/// same builder so a future markup tweak only happens once.
	///
	/// Returns nil (renders nothing) when `entries` is empty, matching the
	/// no-fandom/no-warnings "don't emit an empty row" precedent elsewhere
	/// in this preface pipeline -- there is no bare `#ao3SeriesFooter` div
	/// for a non-series work.
	///
	/// NOTE: as of Phase 3b the preface's own top Series row also renders
	/// through `html(id:data:)`'s `isSeriesNavigation` branch (one
	/// `<dt>/<dd>` pair per entry, matching this footer's per-entry
	/// shape), and `WebViewController` intercepts the `nectar-series:`
	/// links both places emit (Phase 3a) with an interim single-work
	/// fetch. What's still not done: Phase 4's bounded two-page
	/// series-listing walk, batch stub-import of every other series
	/// member encountered along the way, and the navigateToTimeline()
	/// return-to-timeline flow (4d) -- tapping a link today fetches only
	/// the tapped work itself and stays inside the reader, same as the
	/// context-menu actions it's meant to replace.
	public static func seriesFooterHTML(entries: [ParsedSeriesEntry]) -> String? {
		guard !entries.isEmpty else {
			return nil
		}

		var entriesHTML = ""
		for entry in entries {
			entriesHTML += "<div class='ao3SeriesFooterEntry'>"
			entriesHTML += "<span class='ao3SeriesFooterName'>Part \(entry.index) of \(escape(entry.name))</span>"
			entriesHTML += "<span class='ao3SeriesFooterLinks'>\(seriesNavigationLinksHTML(entry: entry))</span>"
			entriesHTML += "</div>"
		}

		return "<div id='ao3SeriesFooter'><p class='ao3SeriesFooterHeading'>This work is part of a series:</p>\(entriesHTML)</div>"
	}

	/// `ParsedSeriesEntry`-typed convenience for the footer builder above
	/// -- delegates straight to the three-field overload below, which is
	/// also what the top preface row (`seriesNavigationRowsHTML`) calls
	/// directly against an `AO3TagEntry`'s matching fields, so both
	/// places render from the exact same three values with no separate
	/// copy of the link-building logic.
	static func seriesNavigationLinksHTML(entry: ParsedSeriesEntry) -> String {
		seriesNavigationLinksHTML(ao3ID: entry.ao3ID, index: entry.index, previousWorkURL: entry.previousWorkURL, nextWorkURL: entry.nextWorkURL)
	}

	/// Builds the "First · Previous · Next" line for one series
	/// membership, linked via the `nectar-series:` scheme (Phase 3a) so
	/// `WebViewController` can act on a tap without a JS bridge. First is
	/// tappable whenever `ao3ID` is known and `index != 1` -- when this
	/// entry already *is* the first work in the series, First renders as
	/// the same disabled/muted label as the `ao3ID == nil` case, since
	/// there's nowhere further to navigate. Its target is otherwise
	/// resolved lazily on tap (Phase 4), since AO3's work page has no
	/// "first work" link to read a URL off directly, unlike Previous/Next.
	/// Previous/Next are
	/// only tappable when their URL was actually captured off the live
	/// fetch; otherwise they render as plain, unlinked muted text (Phase
	/// 3c) rather than being hidden outright, so a per-row label still
	/// communicates "you're at the start/end of *this* series."
	///
	/// Every tappable link also carries `data-nectar-series-key="<ao3ID>|
	/// <direction>"` (Phase 4e) -- the same key
	/// `WebViewController`'s per-`(seriesID, direction)` nav-state store
	/// uses, so a single small JS snippet can find and repaint every
	/// on-page occurrence of "this series' Previous link" (it appears
	/// twice: once in the preface's top row, once in the "This work is
	/// part of" footer) without a full page reload. A work can belong to
	/// more than one series row -- e.g. the same series' Previous link
	/// appearing once per row that names it -- so this is deliberately
	/// `querySelectorAll`-shaped (repaint every match), not a single-id
	/// lookup.
	static func seriesNavigationLinksHTML(ao3ID: String?, index: Int, previousWorkURL: String?, nextWorkURL: String?, asButton: Bool = true) -> String {
		var parts: [String] = []

		if let ao3ID, index != 1 {
			parts.append(link(label: "First", href: "nectar-series:first?ao3id=\(percentEncodedQueryValue(ao3ID))", seriesKey: seriesNavKey(ao3ID: ao3ID, direction: "first"), asButton: asButton))
		} else {
			parts.append(disabledLabel("First"))
		}

		parts.append(directionLink(label: "Previous", direction: "previous", ao3ID: ao3ID, workURL: previousWorkURL, asButton: asButton))
		parts.append(directionLink(label: "Next", direction: "next", ao3ID: ao3ID, workURL: nextWorkURL, asButton: asButton))

		return parts.joined(separator: "<span class='ao3SeriesNavSep' aria-hidden='true'> · </span>")
	}

	private static func directionLink(label: String, direction: String, ao3ID: String?, workURL: String?, asButton: Bool) -> String {
		guard let ao3ID, let workURL else {
			return disabledLabel(label)
		}
		let href = "nectar-series:\(direction)?ao3id=\(percentEncodedQueryValue(ao3ID))&workurl=\(percentEncodedQueryValue(workURL))"
		return link(label: label, href: href, seriesKey: seriesNavKey(ao3ID: ao3ID, direction: direction), asButton: asButton)
	}

	private static func seriesNavKey(ao3ID: String, direction: String) -> String {
		"\(ao3ID)|\(direction)"
	}

	private static func link(label: String, href: String, seriesKey: String, asButton: Bool) -> String {
		let classes = asButton ? "nectarButton ao3SeriesNavLink" : "ao3SeriesNavLink"
		return "<a class='\(classes)' href='\(escapeAttribute(href))' data-nectar-series-key='\(escapeAttribute(seriesKey))'>\(escape(label))</a>"
	}

	private static func disabledLabel(_ label: String) -> String {
		"<span class='ao3SeriesNavDisabled'>\(escape(label))</span>"
	}

	/// Percent-encodes one query value before the assembled href reaches
	/// `escapeAttribute`'s HTML-attribute escaping. `escapeAttribute` only
	/// escapes `&`/`<`/`>`/`'` for safe HTML embedding -- it does not
	/// percent-encode URL-reserved characters, so a series name or work
	/// permalink containing `&` (or `?`/`=`) would otherwise corrupt this
	/// query string's own delimiters before HTML-escaping ever runs (Phase
	/// 3a's escaping-gap note).
	private static func percentEncodedQueryValue(_ value: String) -> String {
		value.addingPercentEncoding(withAllowedCharacters: .nectarSeriesQueryValueAllowed) ?? value
	}
}

private extension CharacterSet {
	/// `.urlQueryAllowed` still permits `&`/`=`/`?`, which would corrupt
	/// this app's own `nectar-series:` query string if present in an
	/// encoded value (e.g. a work permalink containing a query already, or
	/// -- defensively -- a series id). Stripped from the allowed set so
	/// every occurrence gets percent-encoded instead.
	static let nectarSeriesQueryValueAllowed: CharacterSet = {
		var set = CharacterSet.urlQueryAllowed
		set.remove(charactersIn: "&=?")
		return set
	}()
}
