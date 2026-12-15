//
//  AO3WorkHeaderParser.swift
//  AO3Kit
//

import Foundation
import RSParser

// MARK: - Work Header parsing

/// Result of parsing `<dl class="work meta group">` into structured data:
/// the renderable preface rows, plus the four stats counts worth
/// persisting to the database separately from however the preface itself
/// is displayed.
struct AO3WorkHeaderExtraction {
	let data: AO3PrefaceData
	let commentCount: Int?
	let kudosCount: Int?
	let bookmarkCount: Int?
	let hitCount: Int?
	let wordCount: Int?
	let seriesEntries: [AO3SeriesSpanResult]
	// Tag-group rows, discrete text values (not display-formatted
	// AO3TagEntry) -- for AO3FetchPolicy.rebuildParsedItem to populate
	// Article's own fandoms/relationships/etc fields, independent of
	// whatever the generic AO3PrefaceRow rendering above does with the
	// same rows.
	let fandoms: [String]
	let relationships: [String]
	let characters: [String]
	let ratings: [String]
	let warnings: [String]
	let categories: [String]
	let additionalTags: [String]
	let language: String?
	// Always non-nil here: a parsed header with no dd.collections means the
	// work is in no collections.
	let collections: [ParsedCollectionEntry]
	// dl.stats' Published:/Updated:(or Completed:) rows, parsed as Date --
	// distinct from the four count fields above, which come from the same
	// dl.stats but stay Int.
	let datePublished: Date?
	let dateModified: Date?
	let chapterCurrent: Int?
	let chapterTotal: Int?
	let isComplete: Bool?
}

/// One `<span class="series">` block's full data: `entry` is the
/// persistable/navigable data (name/index/ao3ID/previousWorkURL/
/// nextWorkURL, as a `ParsedSeriesEntry` -- see that type's doc comment
/// for why previous/next live here now instead of as a single article-wide
/// pair). `href`/`prefix` are the display-only fields the top preface's
/// `<dt>Series:</dt><dd>` row needs (the linked series name's own href,
/// and the unlinked "Part N of " prefix text) -- kept alongside `entry`
/// rather than folded into it, since neither is meaningful outside a
/// rendered row.
public struct AO3SeriesSpanResult: Sendable, Equatable {
	public let entry: ParsedSeriesEntry
	public let href: String?
	public let prefix: String

	public init(entry: ParsedSeriesEntry, href: String?, prefix: String) {
		self.entry = entry
		self.href = href
		self.prefix = prefix
	}
}

extension AO3ChapterHTMLExtractor {

	/// Parses AO3's real `<dl class="work meta group">` -- confirmed against
	/// six independent fetched-page fixtures (entire.html,
	/// ao3-work-single-chapter.html, plus fullworkseries.html,
	/// twoauthors.html, and twoseries.html, all sampled specifically to
	/// confirm the Series row's real shape) -- into row/stats data ready for
	/// `AO3PrefaceRenderer`.
	///
	/// Row identification is by each `<dt>`'s class token, not its label
	/// text: label text varies by row content in ways that don't affect
	/// meaning ("Category:" vs "Categories:" depending on count, confirmed
	/// in twoseries.html; "Updated:" vs "Completed:" for the same `dt
	/// class="status"`, confirmed comparing fullworkseries.html against
	/// twoauthors.html) -- keying on class is what AO3's own site CSS does
	/// too, and is stable across both variations.
	static func parseWorkHeader(root: HTMLLiteElement) -> AO3WorkHeaderExtraction? {
		guard let metaGroup = firstDescendant(of: root, where: {
			$0.tag == "dl" && $0.attributes["class"] == "work meta group"
		}) else {
			return nil
		}

		var rows: [AO3PrefaceRow] = []
		var statsRows: [AO3PrefaceStatsRow] = []
		var commentCount: Int?
		var kudosCount: Int?
		var bookmarkCount: Int?
		var hitCount: Int?
		var wordCount: Int?
		var seriesEntries: [AO3SeriesSpanResult] = []
		var fandoms: [String] = []
		var relationships: [String] = []
		var characters: [String] = []
		var ratings: [String] = []
		var warnings: [String] = []
		var categories: [String] = []
		var additionalTags: [String] = []
		var language: String?
		var collections: [ParsedCollectionEntry] = []
		var datePublished: Date?
		var dateModified: Date?
		var chapterCurrent: Int?
		var chapterTotal: Int?
		var isComplete: Bool?

		var pendingDT: HTMLLiteElement?
		for element in directChildElements(of: metaGroup) {
			if element.tag == "dt" {
				pendingDT = element
				continue
			}
			guard element.tag == "dd", let dt = pendingDT else {
				continue
			}
			let dd = element
			pendingDT = nil

			let classTokens = Set((dt.attributes["class"] ?? "").split(separator: " ").map(String.init))
			let label = flattenedText(dt).trimmingCharacters(in: .whitespacesAndNewlines)

			if classTokens.contains("tags") {
				// rating / warning / category / fandom / relationship /
				// character / freeform -- each a <ul class="commas"><li>
				// of <a class="tag" href="...">.
				let entries = tagEntries(fromLinksIn: dd)
				guard !entries.isEmpty else { continue }
				// fandom/relationship/character/freeform can carry dozens
				// or hundreds of tags on a heavily-tagged work -- rendered
				// wide (full preface width, own line) rather than confined
				// to the label-adjacent column like the bounded rows
				// (rating/category, usually one or two short values).
				// warning is bounded the same way value-count-wise, but
				// each value is a long fixed AO3 phrase (up to "Creator
				// Chose Not To Use Archive Warnings") and works commonly
				// carry two or three at once -- wide for the same reason
				// as the others, just long text instead of many entries.
				let isWide = classTokens.contains("fandom") || classTokens.contains("relationship") || classTokens.contains("character") || classTokens.contains("freeform") || classTokens.contains("warning")
				let kinds = ["rating", "category", "warning", "fandom", "relationship", "character", "freeform"]
				let kind = kinds.first(where: { classTokens.contains($0) })
				rows.append(AO3PrefaceRow(label: label, values: entries, isWide: isWide, kind: kind))

				// Same rows, discrete text values -- for
				// AO3FetchPolicy.rebuildParsedItem, independent of the
				// AO3PrefaceRow rendering above. Keyed on class the same
				// way the row-shape switch above already is, not label
				// text (see parseWorkHeader's own doc comment on "Rating:"
				// vs "Ratings:" etc.).
				let texts = entries.map(\.text)
				if classTokens.contains("fandom") {
					fandoms.append(contentsOf: texts)
				} else if classTokens.contains("relationship") {
					relationships.append(contentsOf: texts)
				} else if classTokens.contains("character") {
					characters.append(contentsOf: texts)
				} else if classTokens.contains("rating") {
					ratings.append(contentsOf: texts)
				} else if classTokens.contains("warning") {
					warnings.append(contentsOf: texts)
				} else if classTokens.contains("category") {
					categories.append(contentsOf: texts)
				} else if classTokens.contains("freeform") {
					additionalTags.append(contentsOf: texts)
				}
			} else if classTokens.contains("language") {
				let text = flattenedText(dd).trimmingCharacters(in: .whitespacesAndNewlines)
				guard !text.isEmpty else { continue }
				language = text
				rows.append(AO3PrefaceRow(label: label, values: [AO3TagEntry(text: text)], kind: "language"))
			} else if classTokens.contains("series") {
				let spanResults = seriesEntriesWithNavigation(fromDD: dd)
				guard !spanResults.isEmpty else { continue }
				// isSeriesNavigation: true routes this row through
				// AO3PrefaceRenderer.html(id:data:)'s per-entry dt/dd
				// rendering (Phase 3b) instead of the generic
				// comma-joined-into-one-dd path every other row uses --
				// each entry's ao3ID/previousWorkURL/nextWorkURL come
				// straight off the same per-span parse the footer below
				// (seriesEntries) also uses, so the top row's First/
				// Previous/Next links and the bottom "This work is part
				// of" block always agree.
				let displayEntries = spanResults.map { result in
					AO3TagEntry(text: result.entry.name, href: result.href, prefix: result.prefix, ao3ID: result.entry.ao3ID, previousWorkURL: result.entry.previousWorkURL, nextWorkURL: result.entry.nextWorkURL, index: result.entry.index)
				}
				rows.append(AO3PrefaceRow(label: label, values: displayEntries, isSeriesNavigation: true, kind: "series"))
				seriesEntries = spanResults
			} else if classTokens.contains("collections") {
				// Plain comma-separated <a> links directly in the dd, no
				// <ul><li> wrapper -- confirmed a different shape from the
				// tag rows above (ao3-work-single-chapter.html). isWide:
				// true for the same reason as fandom/relationship/
				// character/freeform above -- a work in several
				// collections otherwise wraps inside the narrow
				// label-adjacent column instead of using the preface's
				// full width.
				let entries = tagEntries(fromLinksIn: dd)
				guard !entries.isEmpty else { continue }
				collections = entries.compactMap { entry in
					guard !entry.text.isEmpty else { return nil }
					return ParsedCollectionEntry(name: entry.text, slug: collectionSlug(fromHref: entry.href))
				}
				rows.append(AO3PrefaceRow(label: label, values: entries, isWide: true, kind: "collections"))
			} else if classTokens.contains("stats") {
				guard let statsDL = firstDescendant(of: dd, where: { $0.tag == "dl" && $0.attributes["class"] == "stats" }) else {
					continue
				}
				var pendingStatDT: HTMLLiteElement?
				for statElement in directChildElements(of: statsDL) {
					if statElement.tag == "dt" {
						pendingStatDT = statElement
						continue
					}
					guard statElement.tag == "dd", let statDT = pendingStatDT else {
						continue
					}
					pendingStatDT = nil

					let statLabel = flattenedText(statDT).trimmingCharacters(in: .whitespacesAndNewlines)
					// flattenedText, not just the dd's own text, since
					// Bookmarks wraps its number in an <a href=".../bookmarks">
					// (confirmed: entire.html) -- reading only direct text
					// would silently drop it.
					let statValue = flattenedText(statElement).trimmingCharacters(in: .whitespacesAndNewlines)
					guard !statValue.isEmpty else { continue }
					statsRows.append(AO3PrefaceStatsRow(label: statLabel, value: statValue))

					let numeric = Int(statValue.replacingOccurrences(of: ",", with: ""))
					switch statDT.attributes["class"] {
					case "comments": commentCount = numeric
					case "kudos": kudosCount = numeric
					case "bookmarks": bookmarkCount = numeric
					case "hits": hitCount = numeric
					case "words": wordCount = numeric
					case "published": datePublished = Self.workPageDate(fromStatValue: statValue)
					// "status" covers both "Updated:" and "Completed:"
					// labels (same dt/dd class either way -- see this
					// function's own doc comment) -- either way it's the
					// work's current dateModified.
					case "status":
						dateModified = Self.workPageDate(fromStatValue: statValue)
						if statLabel.lowercased().contains("completed") {
							isComplete = true
						} else if statLabel.lowercased().contains("updated") {
							isComplete = false
						}
					case "chapters":
						let parts = statValue.components(separatedBy: "/")
						if parts.count == 2 {
							chapterCurrent = Int(parts[0].trimmingCharacters(in: .whitespacesAndNewlines))
							let totalString = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
							if totalString == "?" {
								chapterTotal = nil
								isComplete = false
							} else if let total = Int(totalString) {
								chapterTotal = total
								isComplete = (chapterCurrent == total)
							}
						}
					default: break
					}
				}
			}
		}

		if isComplete == nil, let chapterCurrent, let chapterTotal {
			isComplete = (chapterCurrent == chapterTotal)
		}

		// Words is still part of statsRows' display text regardless (nothing
		// is lost visually), and Article.wordCount itself stays Workstream
		// 1's (feed-derived) territory, same as chapterTotal/isComplete --
		// AO3FetchPolicy.rebuildParsedItem always passes
		// existingArticle.wordCount through unchanged, so this parsed value
		// never silently overrides what the feed parser already owns. It's
		// surfaced on AO3WorkHeaderExtraction/AO3ChapterExtractionResult
		// purely for Task 8's content-regression guard to compare a fresh
		// fetch's word count against the stored content's re-derived one.

		guard !rows.isEmpty || !statsRows.isEmpty else {
			return nil
		}
		return AO3WorkHeaderExtraction(
			data: AO3PrefaceData(rows: rows, statsRows: statsRows),
			commentCount: commentCount,
			kudosCount: kudosCount,
			bookmarkCount: bookmarkCount,
			hitCount: hitCount,
			wordCount: wordCount,
			seriesEntries: seriesEntries,
			fandoms: fandoms,
			relationships: relationships,
			characters: characters,
			ratings: ratings,
			warnings: warnings,
			categories: categories,
			additionalTags: additionalTags,
			language: language,
			collections: collections,
			datePublished: datePublished,
			dateModified: dateModified,
			chapterCurrent: chapterCurrent,
			chapterTotal: chapterTotal,
			isComplete: isComplete
		)
	}

	/// AO3's `dl.stats` Published/Updated/Completed values are plain
	/// `YYYY-MM-DD` (confirmed: ao3-work-multi-chapter.html's
	/// `"2026-07-07"`/`"2026-08-01"`) -- no time component, unlike the
	/// search-listing page's `<time datetime="...">` attribute
	/// `AO3SearchResultsExtractor.datetime(fromLI:)` reads instead. A
	/// fixed-format parser rather than ISO8601DateFormatter, which expects
	/// a full date-time and would reject a bare date.
	static func workPageDate(fromStatValue value: String) -> Date? {
		let formatter = DateFormatter()
		formatter.calendar = Calendar(identifier: .gregorian)
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.timeZone = TimeZone(identifier: "UTC")
		formatter.dateFormat = "yyyy-MM-dd"
		return formatter.date(from: value)
	}
}

// Internal rather than private so `@testable import AO3Kit` tests can reach it.
extension AO3ChapterHTMLExtractor {

	/// The `<slug>` of a `/collections/<slug>` (or absolute
	/// `https://.../collections/<slug>`) link, percent-decoded, or nil when
	/// the href does not have that shape. The slug is what AO3 builds the
	/// collection URL from; the link text is the editable display title.
	static func collectionSlug(fromHref href: String?) -> String? {
		guard let href else { return nil }
		let path = href.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? href
		let parts = path.split(separator: "/").map(String.init)
		guard let index = parts.lastIndex(of: "collections"), index + 1 < parts.count else { return nil }
		let raw = parts[index + 1]
		let slug = raw.removingPercentEncoding ?? raw
		return slug.isEmpty ? nil : slug
	}
}

extension AO3ChapterHTMLExtractor {

	/// `<a class="tag" href="...">Name</a>` entries, wherever they sit
	/// (inside `ul.commas > li`, or directly in the dd for
	/// language/collections rows) -- descendant search finds either shape
	/// without needing to special-case the wrapper.
	static func tagEntries(fromLinksIn dd: HTMLLiteElement) -> [AO3TagEntry] {
		descendants(of: dd, where: { $0.tag == "a" }).map {
			AO3TagEntry(text: flattenedText($0).trimmingCharacters(in: .whitespacesAndNewlines), href: $0.attributes["href"])
		}
	}

	/// `<dd class="series">` holds one or more `<span class="series">`
	/// entries (comma-separated in the source when a work belongs to more
	/// than one series -- confirmed in twoseries.html), each wrapping
	/// optional Previous/Next Work navigation links around the one that
	/// actually matters: `<span class="position">Part <N> of
	/// <a href="/series/<id>">Name</a></span>`.
	///
	/// Merges what used to be two independent walks of the same span list
	/// (`seriesEntries(fromDD:)` for the display name/index/ao3ID,
	/// `previousNextWorkURLs(fromDD:)` for prev/next) into one pass, so
	/// each span's own previous/next pairs with its own series membership
	/// instead of collapsing every membership's navigation down to
	/// whichever span happened to have a link first (Task 10's original,
	/// now-superseded "first span wins" behavior). One `AO3SeriesSpanResult`
	/// per span, in document order; a span this can't parse a position/name
	/// out of is dropped (matches the old `seriesEntries(fromDD:)`'s
	/// `compactMap` behavior).
	static func seriesEntriesWithNavigation(fromDD dd: HTMLLiteElement) -> [AO3SeriesSpanResult] {
		let spans = descendants(of: dd, where: { $0.tag == "span" && $0.attributes["class"] == "series" })
		return spans.compactMap { span -> AO3SeriesSpanResult? in
			guard let positionSpan = firstDescendant(of: span, where: { $0.tag == "span" && $0.attributes["class"] == "position" }) else {
				return nil
			}
			guard let anchor = firstDescendant(of: positionSpan, where: { $0.tag == "a" }) else {
				return nil
			}
			let name = flattenedText(anchor).trimmingCharacters(in: .whitespacesAndNewlines)
			guard !name.isEmpty else {
				return nil
			}
			let fullText = flattenedText(positionSpan).trimmingCharacters(in: .whitespacesAndNewlines)
			// Everything before the linked name -- "Part 6 of " -- stays
			// unlinked, matching Ambrosia's own preface style (confirmed:
			// test2.json's Series row links only the series name, not the
			// "Part 1 of" prefix).
			let prefix: String
			if let nameRange = fullText.range(of: name) {
				prefix = String(fullText[fullText.startIndex..<nameRange.lowerBound])
			} else {
				prefix = ""
			}

			let ao3ID = AO3Link.seriesID(fromHref: anchor.attributes["href"])
			// "Part <N> of " -- same regex-free digit scan as the prefix
			// text itself, since fullText already has it isolated. A work
			// reached only via a refetch of an *existing* article carries
			// its already-known index straight through unchanged
			// (AO3FetchPolicy.rebuildParsedItem maps existingArticle.series
			// through as-is); this parse only matters for a work with no
			// prior ArticleSeriesEntry to carry forward from (first-ever
			// import via Phase 4's bulk series import) -- treat a failed
			// parse there as 0 rather than silently guessing, since a wrong
			// index would pick the wrong series-listing page in that flow.
			let index = Self.parsedIndex(fromPositionText: fullText) ?? 0

			var previousWorkURL: String?
			var nextWorkURL: String?
			if let previousAnchor = firstDescendant(of: span, where: { $0.tag == "a" && $0.attributes["class"] == "previous" }) {
				previousWorkURL = AO3Link.absoluteURL(previousAnchor.attributes["href"])
			}
			if let nextAnchor = firstDescendant(of: span, where: { $0.tag == "a" && $0.attributes["class"] == "next" }) {
				nextWorkURL = AO3Link.absoluteURL(nextAnchor.attributes["href"])
			}

			let entry = ParsedSeriesEntry(name: name, index: index, ao3ID: ao3ID, previousWorkURL: previousWorkURL, nextWorkURL: nextWorkURL)
			return AO3SeriesSpanResult(entry: entry, href: anchor.attributes["href"], prefix: prefix)
		}
	}

	/// "Part <N> of " -> `N`, reading only the digits between "Part " and
	/// " of " in the span's own flattened text (the same text
	/// `seriesEntriesWithNavigation(fromDD:)` already has in hand -- no
	/// separate DOM walk needed). `nil` if the text doesn't start with
	/// "Part " or the digits between don't parse, so the caller can treat
	/// a genuinely unparseable index as distinct from a real "0".
	static func parsedIndex(fromPositionText text: String) -> Int? {
		guard text.hasPrefix("Part ") else {
			return nil
		}
		guard let ofRange = text.range(of: " of ") else {
			return nil
		}
		let indexString = text[text.index(text.startIndex, offsetBy: "Part ".count)..<ofRange.lowerBound]
			.trimmingCharacters(in: .whitespacesAndNewlines)
		return Int(indexString)
	}

	/// `element.children` filtered down to just the `.element` nodes, in
	/// order -- `dl.work.meta.group`'s and the inner `dl.stats`' direct
	/// children alternate dt/dd with only whitespace text nodes between
	/// them, so this is enough to pair them up sequentially without needing
	/// a "next sibling" lookup.
	static func directChildElements(of element: HTMLLiteElement) -> [HTMLLiteElement] {
		element.children.compactMap {
			if case .element(let el) = $0 {
				return el
			}
			return nil
		}
	}
}
