//
//  AO3ChapterHTMLExtractor.swift
//  RSParser
//
//  Created for the Nectar fork.
//

import Foundation
import RSParser

/// One posted chapter found in a fetched AO3 work page, in document order.
/// Used only to drive the table-of-contents UI -- the chapter's actual
/// rendered content lives in `AO3ChapterExtractionResult.contentHTML`, not
/// here (see that type's doc comment).
public struct AO3ExtractedChapter: Sendable {
	public let id: String       // e.g. "chapter-1", from the source div's own id
	public let title: String    // flattened text of the chapter's h3.title, e.g. "Chapter 2: Livermore, California"
}

public struct AO3ChapterExtractionResult: Sendable {

	/// The Work Header metadata block (rating/warning/category/fandom/
	/// relationships/characters/tags/language/series/collections/stats),
	/// when found, followed by the `#workskin` wrapper (plus its preceding
	/// `<style>` block, when the work has a custom skin), re-serialized as a
	/// single unit. This is what actually gets rendered -- metadata, title,
	/// work-level summary, and every posted chapter concatenated, exactly
	/// as the live page groups them (except the metadata block, which is
	/// relocated here from elsewhere on the page -- see
	/// `AO3ChapterHTMLExtractor`'s header comment). Splitting the
	/// style+workskin portion into per-chapter HTML and discarding the
	/// wrapper would break the workskin's styling, since every one of its
	/// rules is scoped under `#workskin`.
	public let contentHTML: String

	/// Per-chapter boundaries/titles, in document order, for the TOC only.
	public let chapters: [AO3ExtractedChapter]

	/// Structured counts read off the Work Header's `dl.stats` block (see
	/// `AO3PrefaceRenderer`/`parseWorkHeader` below), for persisting to the
	/// database independent of however the preface itself ends up
	/// displayed. Nil when the metadata block itself was absent (gated
	/// pages) or didn't include that particular stat -- Comments and
	/// Bookmarks are both known to be sometimes absent even on a normal
	/// work page (confirmed: ao3-work-single-chapter.html's fixture has no
	/// Comments row).
	public let commentCount: Int?
	public let kudosCount: Int?
	public let bookmarkCount: Int?
	public let hitCount: Int?

	/// The Work Header stats block's Words count, read the same way as the
	/// four counts above. Distinct from `Article.wordCount`, which stays
	/// Workstream 1's (feed-derived) territory and is never overwritten by
	/// a chapter fetch (see `AO3FetchPolicy.rebuildParsedItem`, which
	/// always passes `existingArticle.wordCount` through unchanged) --
	/// this field exists purely for Task 8's content-regression guard
	/// (`AO3FetchPolicy.detectRegression`), which needs the fetched
	/// page's own word count to compare against the stored content's
	/// re-derived one, independent of whatever the feed last reported.
	public let wordCount: Int?

	/// The page's Rails CSRF token (`<meta name="csrf-token" content="...">`,
	/// present on every AO3 page regardless of sign-in state), scraped for
	/// Task 6 (kudos-on-like) -- see `AO3KudosManager`. `nil` only if the
	/// meta tag itself was missing, which shouldn't happen on a real AO3
	/// page but isn't treated as an extraction failure by itself, since
	/// everything else in `AO3ChapterExtractionResult` is still valid
	/// without it.
	public let csrfToken: String?

	/// Inline series navigation: per-series-membership previous/next-work
	/// data, read off each `<span class="series">` block's own
	/// `<a class="previous">`/`<a class="next">` -- see
	/// `seriesEntriesWithNavigation(fromDD:)`. Superseded Task 10's single
	/// article-wide `previousWorkURL`/`nextWorkURL` pair, which collapsed
	/// a work's multiple series memberships down to whichever span had a
	/// link first. Empty when the work has no series membership at all;
	/// otherwise one entry per membership, each with its own (possibly
	/// nil, for first/last-in-that-series) previous/next pair.
	public let seriesEntries: [AO3SeriesSpanResult]

	/// The work's own title, from its `<h2 class="title heading">` --
	/// captured at the same site `stripPhantomTitleHeadingClass` already
	/// locates that heading (see that function's own doc comment), before
	/// it's mutated. Separate from `AO3WorkPageMetadata` (which lives in
	/// the Work Header's `dl.stats` block) since the title itself lives in
	/// a different part of the page -- the work-level `div.preface.group`,
	/// not the metadata table. Used by `AO3FetchPolicy.rebuildParsedItem`
	/// to correct a series-nav stub's placeholder "AO3 Work N" title (or
	/// refresh any existingArticle's title on an ordinary refetch) with
	/// the real one, matching every other field's live-wins policy in that
	/// function.
	public let title: String?

	/// Structured metadata read off the live work page, surfaced here (not
	/// just rendered into `contentHTML`'s preface) so
	/// `AO3FetchPolicy.rebuildParsedItem` can populate `Article`'s own
	/// summary/authors/date/tag-group fields for a work reached only
	/// through `AO3SeriesNavigator`'s stub-then-fetch flow, whose stub
	/// never has this data (see that type's doc comment on why series-
	/// listing rows are deliberately left bare). Also used for a refetch
	/// of an article that already has real metadata (search-results/
	/// Ambrosia import) -- `rebuildParsedItem` always prefers this fresh
	/// data over whatever's already stored, treating the live page as the
	/// source of truth.
	public let metadata: AO3WorkPageMetadata

	/// AO3 archive lock ("Restricted": visible only to signed-in users),
	/// read from the lock icon in the work-level title heading. Tri-state:
	/// `true` when the icon was present, `false` when the heading was found
	/// without it, `nil` when the heading itself was missing (unknown, not
	/// "not restricted").
	///
	/// Only meaningful on a result extracted from a live fetch. The icon is
	/// stripped from `contentHTML` at extraction time, so re-extracting
	/// stored `contentHTML` (as `AO3FetchPolicy.detectRegression` does)
	/// reports `false` even for a locked work. Never read this from a
	/// re-extract of stored HTML.
	public let isRestricted: Bool?

	/// Deterministic SHA-256 hex hash over normalized `#workskin` prose
	/// (excluding `#ao3Preface` and engagement stats).
	public let contentHash: String?

	/// Per-chapter prose fingerprints in document order, used to distinguish
	/// pure chapter appends from edits to existing chapters.
	public let chapterFingerprints: [AO3ChapterFingerprint]

	public init(contentHTML: String, chapters: [AO3ExtractedChapter], commentCount: Int? = nil, kudosCount: Int? = nil, bookmarkCount: Int? = nil, hitCount: Int? = nil, wordCount: Int? = nil, csrfToken: String? = nil, seriesEntries: [AO3SeriesSpanResult] = [], title: String? = nil, metadata: AO3WorkPageMetadata = AO3WorkPageMetadata(), isRestricted: Bool? = nil, contentHash: String? = nil, chapterFingerprints: [AO3ChapterFingerprint] = []) {
		self.contentHTML = contentHTML
		self.chapters = chapters
		self.commentCount = commentCount
		self.kudosCount = kudosCount
		self.bookmarkCount = bookmarkCount
		self.hitCount = hitCount
		self.wordCount = wordCount
		self.csrfToken = csrfToken
		self.seriesEntries = seriesEntries
		self.title = title
		self.metadata = metadata
		self.isRestricted = isRestricted
		self.contentHash = contentHash
		self.chapterFingerprints = chapterFingerprints
	}
}

/// Structured fields read off a live work page's byline, summary, and
/// `dl.work.meta.group` tag rows/stats -- everything `rebuildParsedItem`
/// needs to fill in what a series-nav stub leaves nil, or to refresh what
/// an already-real article has on a normal "Check for updates" refetch.
/// Every field is nil/empty when the page shape it comes from wasn't
/// found (gated page, or a shape not yet sampled) -- same "optional,
/// absence isn't a hard failure" precedent `parseWorkHeader` already
/// follows for the metadata block as a whole.
public struct AO3WorkPageMetadata: Sendable {
	/// `h3.byline.heading`'s `a[rel=author]` anchors, in `div.preface.group`
	/// (the work-level one, before any chapter's own preface) -- same
	/// row shape `AO3SearchResultsExtractor` reads off a listing row's
	/// heading, just a different container on the full work page.
	public let authors: Set<ParsedAuthor>
	/// `div.summary.module`'s `blockquote.userstuff`, serialized as HTML
	/// the same way `AO3SearchResultsExtractor.summaryHTML` does for a
	/// listing row's `blockquote.summary`, so both sources produce the
	/// same shape `ArticleStringFormatter` already expects.
	public let summary: String?
	/// `dt.published`/`dd.published` inside the meta group's `dl.stats` --
	/// present on every real work page (unlike the search-listing page,
	/// which exposes only "last updated"), so this is the one place
	/// `datePublished` can be recovered for a series-nav stub.
	public let datePublished: Date?
	/// `dt.status`/`dd.status` in the same `dl.stats` -- labeled
	/// "Updated:" or "Completed:" depending on the work's state (same
	/// `dt`/`dd` class either way, see `parseWorkHeader`'s own doc
	/// comment on why class, not label text, is what's keyed on here).
	public let dateModified: Date?
	public let fandoms: [String]
	public let relationships: [String]
	public let characters: [String]
	public let ratings: [String]
	public let warnings: [String]
	public let categories: [String]
	/// Freeform "Additional Tags" -- `dt.freeform.tags`/`dd.freeform.tags`.
	/// Carried to `ParsedItem.tags` by `AO3FetchPolicy.rebuildParsedItem` and
	/// persisted as `Article.additionalTags`.
	public let additionalTags: [String]
	/// `dd.language` text (for example "English"), nil when the header had
	/// no language row or no header was parsed.
	public let language: String?
	/// `dd.collections` links. Tri-state: nil when no work-page header was
	/// parsed (unknown), an empty array when the header was parsed and the
	/// work is in no collections, so a removed membership can clear.
	public let collections: [ParsedCollectionEntry]?

	public init(authors: Set<ParsedAuthor> = [], summary: String? = nil, datePublished: Date? = nil, dateModified: Date? = nil, fandoms: [String] = [], relationships: [String] = [], characters: [String] = [], ratings: [String] = [], warnings: [String] = [], categories: [String] = [], additionalTags: [String] = [], language: String? = nil, collections: [ParsedCollectionEntry]? = nil) {
		self.authors = authors
		self.summary = summary
		self.datePublished = datePublished
		self.dateModified = dateModified
		self.fandoms = fandoms
		self.relationships = relationships
		self.characters = characters
		self.ratings = ratings
		self.warnings = warnings
		self.categories = categories
		self.additionalTags = additionalTags
		self.language = language
		self.collections = collections
	}
}

/// Lightweight metadata extracted from an AO3 work page (Page 1 / Preface)
/// without downloading full chapter bodies (`contentHTML` is omitted).
public struct AO3LightweightMetadata: Sendable, Equatable {
	public let title: String?
	public let authors: Set<ParsedAuthor>
	public let summary: String?
	public let datePublished: Date?
	public let dateModified: Date?
	public let fandoms: [String]
	public let relationships: [String]
	public let characters: [String]
	public let ratings: [String]
	public let warnings: [String]
	public let categories: [String]
	public let additionalTags: [String]
	public let language: String?
	public let collections: [ParsedCollectionEntry]?
	public let chapterCurrent: Int?
	public let chapterTotal: Int?
	public let isComplete: Bool?
	public let commentCount: Int?
	public let kudosCount: Int?
	public let bookmarkCount: Int?
	public let hitCount: Int?
	public let wordCount: Int?
	public let isRestricted: Bool?
	public let seriesEntries: [AO3SeriesSpanResult]

	public init(
		title: String? = nil,
		authors: Set<ParsedAuthor> = [],
		summary: String? = nil,
		datePublished: Date? = nil,
		dateModified: Date? = nil,
		fandoms: [String] = [],
		relationships: [String] = [],
		characters: [String] = [],
		ratings: [String] = [],
		warnings: [String] = [],
		categories: [String] = [],
		additionalTags: [String] = [],
		language: String? = nil,
		collections: [ParsedCollectionEntry]? = nil,
		chapterCurrent: Int? = nil,
		chapterTotal: Int? = nil,
		isComplete: Bool? = nil,
		commentCount: Int? = nil,
		kudosCount: Int? = nil,
		bookmarkCount: Int? = nil,
		hitCount: Int? = nil,
		wordCount: Int? = nil,
		isRestricted: Bool? = nil,
		seriesEntries: [AO3SeriesSpanResult] = []
	) {
		self.title = title
		self.authors = authors
		self.summary = summary
		self.datePublished = datePublished
		self.dateModified = dateModified
		self.fandoms = fandoms
		self.relationships = relationships
		self.characters = characters
		self.ratings = ratings
		self.warnings = warnings
		self.categories = categories
		self.additionalTags = additionalTags
		self.language = language
		self.collections = collections
		self.chapterCurrent = chapterCurrent
		self.chapterTotal = chapterTotal
		self.isComplete = isComplete
		self.commentCount = commentCount
		self.kudosCount = kudosCount
		self.bookmarkCount = bookmarkCount
		self.hitCount = hitCount
		self.wordCount = wordCount
		self.isRestricted = isRestricted
		self.seriesEntries = seriesEntries
	}

	/// Creates lightweight metadata using only Foundation/Swift standard library types
	/// so callers in targets that do not link `RSParser` directly avoid referencing
	/// `RSParser` symbols through default arguments.
	public static func basic(
		title: String? = nil,
		authorNames: [String] = [],
		summary: String? = nil,
		fandoms: [String] = [],
		relationships: [String] = [],
		characters: [String] = [],
		ratings: [String] = [],
		warnings: [String] = [],
		categories: [String] = [],
		additionalTags: [String] = [],
		language: String? = nil,
		chapterCurrent: Int? = nil,
		chapterTotal: Int? = nil,
		isComplete: Bool? = nil,
		commentCount: Int? = nil,
		kudosCount: Int? = nil,
		bookmarkCount: Int? = nil,
		hitCount: Int? = nil,
		wordCount: Int? = nil,
		isRestricted: Bool? = nil
	) -> AO3LightweightMetadata {
		let parsedAuthors = Set(authorNames.map { ParsedAuthor(name: $0, url: nil, avatarURL: nil, emailAddress: nil) })
		return AO3LightweightMetadata(
			title: title,
			authors: parsedAuthors,
			summary: summary,
			fandoms: fandoms,
			relationships: relationships,
			characters: characters,
			ratings: ratings,
			warnings: warnings,
			categories: categories,
			additionalTags: additionalTags,
			language: language,
			chapterCurrent: chapterCurrent,
			chapterTotal: chapterTotal,
			isComplete: isComplete,
			commentCount: commentCount,
			kudosCount: kudosCount,
			bookmarkCount: bookmarkCount,
			hitCount: hitCount,
			wordCount: wordCount,
			isRestricted: isRestricted
		)
	}
}

/// The ways a fetched AO3 work page can come back, distinguished by
/// document shape alone. HTTP status is handled one layer up, in
/// `AO3WorkPageClassifier`; whether AO3 really returns 200 for each gate
/// shape below has not been verified against live captures, so every case is
/// matched on page content only.
public enum AO3ChapterExtractionOutcome: Sendable {
	/// `#workskin` plus at least one `.chapter` div were found -- the normal
	/// case.
	case success(AO3ChapterExtractionResult)
	/// The Adult Content Warning interstitial -- expected to be unreachable
	/// now that every fetch sends `view_adult=true` unconditionally, so
	/// seeing this outcome in practice means that parameter didn't do its
	/// job (redirect stripping it, an AO3 behavior change, or a gate this
	/// hasn't been sampled against yet).
	case adultContentGate
	/// AO3's "restricted to registered users" login wall
	/// (`div#signin`, "This work is only available to registered users of
	/// the Archive."). Authenticated retry fires specifically on this
	/// outcome.
	case registrationRequired
	/// A Cloudflare interstitial served in place of the page.
	case cloudflareChallenge
	/// AO3's own 503 page ("Error 503 - Service unavailable", or the beta
	/// banner it carries).
	case serviceUnavailable
	/// "This work is part of an ongoing challenge and will be revealed
	/// soon!"
	case hiddenUntilRevealed
	/// AO3's explicit "Sorry, we couldn't find the work you were looking
	/// for." copy. Positive evidence the work is gone.
	case workNotFound
	/// AO3's explicit "you don't have permission to access the page" copy.
	case permissionDenied
	/// Nothing above matched. A deleted work with a page shape not sampled
	/// yet lands here, and so does any other unseen interstitial, so this
	/// is never evidence that a work is missing.
	case unrecognizedPage
}

/// Extracts storable article content from a fetched AO3 work page
/// (`GET .../works/<id>?view_full_work=true&view_adult=true`).
///
/// AO3 wraps a work's title, its own summary, and every concatenated posted
/// chapter in a single `<div id="workskin">`, unconditionally -- present and
/// non-empty even for works with no custom skin. Immediately before it, still
/// outside `#workskin`, sits the work's own `<style>` block when (and only
/// when) the work has a custom skin; every one of that stylesheet's rules is
/// scoped `#workskin .classname { ... }`, so it and the wrapper have to be
/// captured and stored together as one unit -- neither means anything to a
/// renderer without the other.
///
/// Separately, the work's rating/warning/category/fandom/relationships/
/// characters/tags/language/series/collections/stats live in their own
/// `<dl class="work meta group">`, entirely outside `#workskin` (a sibling
/// of `#work-skin` under `#main`) -- AO3's own live page renders this table
/// as the "Work Header" landmark. Parsed into structured data (see
/// `parseWorkHeader`/`AO3PrefaceRenderer`), re-rendered in this app's own
/// preface style, and prepended to `contentHTML` as its own unit, unrelated
/// positionally to the style+workskin capture.
