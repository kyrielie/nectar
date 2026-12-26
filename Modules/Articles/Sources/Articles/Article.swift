//
//  Article.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 7/1/17.
//  Copyright © 2017 Ranchero Software, LLC. All rights reserved.
//

import Foundation
import RSCore

public typealias ArticleSetBlock = (Set<Article>) -> Void

public final class Article: Hashable, Sendable {
	public let articleID: String // Unique database ID (possibly sync service ID)
	public let accountID: String
	public let feedID: String // Likely a URL, but not necessarily
	public let uniqueID: String // Unique per feed (RSS guid, for example)
	public let title: String?
	public let contentHTML: String?
	public let contentText: String?
	public let markdown: String?
	public let rawLink: String? // We store raw source value, but use computed url or link other than where raw value required.
    public let rawExternalLink: String? // We store raw source value, but use computed externalURL or externalLink other than where raw value required.
	public let summary: String?
	public let rawImageLink: String? // We store raw source value, but use computed imageURL or imageLink other than where raw value required.
	public let datePublished: Date?
	public let dateModified: Date?
	public let authors: Set<Author>?
	// MARK: - Ambrosia extension (persisted from ParsedItem's `_ambrosia` fields)
	public let wordCount: Int?
	public let chapterCurrent: Int?
	public let chapterTotal: Int?
	public let isComplete: Bool?
	public let fandoms: [String]?
	public let relationships: [String]?
	public let characters: [String]?
	public let ratings: [String]?
	public let warnings: [String]?
	public let categories: [String]?
	// Freeform "Additional Tags" -- distinct from the fandom/relationship/
	// character/rating/warning/category groups above, which each map to
	// AO3's own discrete `dl.work.meta.group` row. Filled from
	// ParsedItem.tags (an AO3 search/series row's freeform tags, or the
	// work page's Additional Tags via AO3WorkPageMetadata) and stored as a
	// JSON-encoded array.
	public let additionalTags: [String]?
	public let series: [ArticleSeriesEntry]?
	// Comments/Kudos/Bookmarks/Hits, read off AO3's live dl.stats block by
	// AO3ChapterFetcher on each successful chapter fetch (see
	// AO3ChapterHTMLExtractor.AO3ChapterExtractionResult) -- not part of
	// the `_ambrosia` extension object Workstream 1 parses, so these are
	// populated later than the fields above, only once a chapter fetch has
	// succeeded at least once.
	public let commentCount: Int?
	public let kudosCount: Int?
	public let bookmarkCount: Int?
	public let hitCount: Int?
	// AO3 archive lock ("Restricted": visible only to signed-in users).
	// Tri-state: nil means unknown (never fetched with lock data, or the
	// source carries none), never "not restricted". Only a live work-page
	// fetch or an AO3 listing row sets it; see AO3ChapterExtractionResult.
	public let isRestricted: Bool?
	// AO3's display name for the work's language (for example "English"),
	// text only, not a language code, so it must not feed an HTML `lang`
	// attribute. nil is unknown. Only AO3 page/listing extractors set it
	// (via ParsedItem.ao3Language); feed-level language codes are never stored.
	public let language: String?
	// Collections the work belongs to, read from the work page. Tri-state:
	// nil is unknown (never fetched with a work-page header), an empty
	// array is "known to be in no collections". Stored as a JSON array of
	// {name, slug}.
	public let collections: [ArticleCollectionEntry]?
	// Date this article was bookmarked (AO3 bookmarks-page rows only,
	// via ParsedItem.dateBookmarked) -- distinct from dateModified. nil
	// for every article not sourced from a bookmarks listing.
	public let dateBookmarked: Date?
	// Prev/next-work navigation used to live here as a single article-wide
	// pair (Task 10, superseded). Inline series navigation folds
	// previous/next into each `ArticleSeriesEntry` instead (see below),
	// since a work in more than one series can have a different
	// previous/next work per series -- collapsing to one pair silently
	// discarded every series membership but the first with a link. The
	// `previousWorkURL`/`nextWorkURL` SQLite columns still exist
	// (`Constants.previousWorkURL`/`nextWorkURL`) but are no longer
	// written or read by this type -- see app-chrome-palette.md's
	// "SurfacePalette.HexSet" section for the precedent on leaving a dead
	// column in place rather than migrating it away.
	// The most recent successful AO3ChapterFetcher fetch's completion time
	// for this article, if any -- distinct from datePublished/dateModified
	// (feed-derived). Used to decide whether a "settled" (non-stale) AO3
	// article is nonetheless due for a refetch under the user's chosen
	// refetch cadence (see AO3PrefaceRefetchPreference). nil for an article
	// that has never had a successful chapter fetch.
	public let lastPrefaceFetchDate: Date?
	// Task 8 ("Content archival & destructive-update protection"). A single
	// pending-update slot: non-nil only while AO3ChapterFetcher's
	// regression guard has flagged a live fetch as a likely destructive
	// edit and is holding it back from overwriting contentHTML. Written
	// only through the dedicated Account.setPendingContentUpdateAsync/
	// resolvePendingContentUpdateAsync path (direct SQL, not the ordinary
	// ParsedItem/changesFrom diff -- ParsedItem carries no such field, so a
	// ParsedItem-rebuilt Article always reconstructs this as nil, which is
	// intentionally a no-op write under changesFrom's "only write non-nil"
	// rule rather than a silent clear). A non-nil value here also means
	// "don't auto-fetch this article again" -- see
	// AO3FetchPolicy.isStale.
	public let pendingUpdateContentHTML: String?
	public let pendingUpdateDetectedAt: Date?
	// Task 8's cheaper, separate metadata-only watch: set by
	// Article+Database.changesFrom when an incoming feed-reported
	// wordCount alone looks like a regression against the previously
	// stored wordCount, with no contentHTML fetch involved. Checked by
	// AO3FetchPolicy.isStale before the on-open fetch,
	// same as pendingUpdateContentHTML above.
	public let wordCountRegressionFlaggedAt: Date?
	// Set only through a dedicated Account call (AO3ChapterFetcher.download's
	// "AO3 confirms gone" branches), not the ordinary ParsedItem/changesFrom
	// diff -- a fetch that hits .notFound never reaches
	// rebuildParsedItem/updateAsync at all, so there's no diff path to hook
	// into even if we wanted one. A non-nil value here also means "don't
	// auto-fetch this article again" -- see AO3FetchPolicy.isStale.
	public let ao3ConfirmedMissingAt: Date?
	// True whenever this article's originating ParsedItem carried an
	// `_ambrosia` extension object at all (regardless of which fields
	// inside it were populated) -- i.e. it arrived from an Ambrosia feed or
	// SQLite import, as opposed to a native AO3 Atom feed. Distinguishes an
	// Ambrosia-sourced row (whose contentHTML is Ambrosia's own epub-derived
	// preface until/unless a chapter fetch overwrites it) from a native AO3
	// item, for AO3ChapterFetcher/ArticleRenderer.
	public let isAmbrosiaItem: Bool
	// Ambrosia v3 on-demand content fetch metadata (`GET /book/<calibreID>.html`).
	public let ambrosiaContentURL: String?
	public let ambrosiaContentHash: String?
	public let ambrosiaCalibreID: Int?
	// Book-level read-state identity key (see ParsedItem.bookKey). Always
	// resolves to at least uniqueID, so this is non-optional.
	public let bookKey: String
	public let membershipDateAdded: Date?
	/// True when compressed story HTML exists in `workContent`, even if this
	/// `Article` was fetched metadata-only (`isBodyLoaded == false`).
	public let hasContent: Bool
	/// True when a staged pending-update diff exists in `workContent`, even if
	/// `pendingUpdateContentHTML` was not loaded into memory.
	public let hasPendingUpdate: Bool
	/// False when hydrated from a metadata-only timeline or search query that
	/// intentionally omitted `workContent` BLOBs.
	public let isBodyLoaded: Bool
	public let status: ArticleStatus

	public init(accountID: String, articleID: String?, feedID: String, uniqueID: String, title: String?, contentHTML: String?, contentText: String?, markdown: String?, url: String?, externalURL: String?, summary: String?, imageURL: String?, datePublished: Date?, dateModified: Date?, authors: Set<Author>?, wordCount: Int? = nil, chapterCurrent: Int? = nil, chapterTotal: Int? = nil, isComplete: Bool? = nil, fandoms: [String]? = nil, relationships: [String]? = nil, characters: [String]? = nil, ratings: [String]? = nil, warnings: [String]? = nil, categories: [String]? = nil, additionalTags: [String]? = nil, series: [ArticleSeriesEntry]? = nil, commentCount: Int? = nil, kudosCount: Int? = nil, bookmarkCount: Int? = nil, hitCount: Int? = nil, isRestricted: Bool? = nil, language: String? = nil, collections: [ArticleCollectionEntry]? = nil, dateBookmarked: Date? = nil, lastPrefaceFetchDate: Date? = nil, pendingUpdateContentHTML: String? = nil, pendingUpdateDetectedAt: Date? = nil, wordCountRegressionFlaggedAt: Date? = nil, ao3ConfirmedMissingAt: Date? = nil, isAmbrosiaItem: Bool = false, ambrosiaContentURL: String? = nil, ambrosiaContentHash: String? = nil, ambrosiaCalibreID: Int? = nil, bookKey: String? = nil, membershipDateAdded: Date? = nil, hasContent: Bool? = nil, hasPendingUpdate: Bool? = nil, isBodyLoaded: Bool = true, status: ArticleStatus) {
		self.accountID = accountID
		self.feedID = feedID
		self.uniqueID = uniqueID
		self.title = title
		self.contentHTML = contentHTML
		self.contentText = contentText
		self.markdown = markdown
		self.rawLink = url
		self.rawExternalLink = externalURL
		self.summary = summary
		self.rawImageLink = imageURL
		self.datePublished = datePublished
		self.dateModified = dateModified
		self.authors = authors
		self.wordCount = wordCount
		self.chapterCurrent = chapterCurrent
		self.chapterTotal = chapterTotal
		self.isComplete = isComplete
		self.fandoms = fandoms
		self.relationships = relationships
		self.characters = characters
		self.ratings = ratings
		self.warnings = warnings
		self.categories = categories
		self.additionalTags = additionalTags
		self.series = series
		self.commentCount = commentCount
		self.kudosCount = kudosCount
		self.bookmarkCount = bookmarkCount
		self.hitCount = hitCount
		self.isRestricted = isRestricted
		self.language = language
		self.collections = collections
		self.dateBookmarked = dateBookmarked
		self.lastPrefaceFetchDate = lastPrefaceFetchDate
		self.pendingUpdateContentHTML = pendingUpdateContentHTML
		self.pendingUpdateDetectedAt = pendingUpdateDetectedAt
		self.wordCountRegressionFlaggedAt = wordCountRegressionFlaggedAt
		self.ao3ConfirmedMissingAt = ao3ConfirmedMissingAt
		self.isAmbrosiaItem = isAmbrosiaItem
		self.ambrosiaContentURL = ambrosiaContentURL
		self.ambrosiaContentHash = ambrosiaContentHash
		self.ambrosiaCalibreID = ambrosiaCalibreID
		self.bookKey = (bookKey?.isEmpty == false) ? bookKey! : uniqueID
		self.membershipDateAdded = membershipDateAdded
		self.hasContent = hasContent ?? !(contentHTML?.isEmpty ?? true)
		self.hasPendingUpdate = hasPendingUpdate ?? (pendingUpdateContentHTML != nil)
		self.isBodyLoaded = isBodyLoaded
		self.status = status

		if let articleID = articleID {
			self.articleID = articleID
		} else {
			self.articleID = Article.calculatedArticleID(feedID: feedID, uniqueID: uniqueID)
		}
	}

	public static func calculatedArticleID(feedID: String, uniqueID: String) -> String {
		return "\(feedID) \(uniqueID)".md5String
	}

	// MARK: - Hashable

	public func hash(into hasher: inout Hasher) {
		hasher.combine(articleID)
	}

	// MARK: - Equatable

	static public func ==(lhs: Article, rhs: Article) -> Bool {
		return lhs.articleID == rhs.articleID && lhs.accountID == rhs.accountID && lhs.feedID == rhs.feedID && lhs.uniqueID == rhs.uniqueID && lhs.title == rhs.title && lhs.contentHTML == rhs.contentHTML && lhs.contentText == rhs.contentText && lhs.rawLink == rhs.rawLink && lhs.rawExternalLink == rhs.rawExternalLink && lhs.summary == rhs.summary && lhs.rawImageLink == rhs.rawImageLink && lhs.datePublished == rhs.datePublished && lhs.dateModified == rhs.dateModified && lhs.authors == rhs.authors && lhs.wordCount == rhs.wordCount && lhs.chapterCurrent == rhs.chapterCurrent && lhs.chapterTotal == rhs.chapterTotal && lhs.isComplete == rhs.isComplete && lhs.fandoms == rhs.fandoms && lhs.relationships == rhs.relationships && lhs.characters == rhs.characters && lhs.ratings == rhs.ratings && lhs.warnings == rhs.warnings && lhs.categories == rhs.categories && lhs.additionalTags == rhs.additionalTags && lhs.series == rhs.series && lhs.commentCount == rhs.commentCount && lhs.kudosCount == rhs.kudosCount && lhs.bookmarkCount == rhs.bookmarkCount && lhs.hitCount == rhs.hitCount && lhs.isRestricted == rhs.isRestricted && lhs.language == rhs.language && lhs.collections == rhs.collections && lhs.dateBookmarked == rhs.dateBookmarked && lhs.lastPrefaceFetchDate == rhs.lastPrefaceFetchDate && lhs.pendingUpdateContentHTML == rhs.pendingUpdateContentHTML && lhs.pendingUpdateDetectedAt == rhs.pendingUpdateDetectedAt && lhs.wordCountRegressionFlaggedAt == rhs.wordCountRegressionFlaggedAt && lhs.ao3ConfirmedMissingAt == rhs.ao3ConfirmedMissingAt && lhs.isAmbrosiaItem == rhs.isAmbrosiaItem && lhs.ambrosiaContentURL == rhs.ambrosiaContentURL && lhs.ambrosiaContentHash == rhs.ambrosiaContentHash && lhs.ambrosiaCalibreID == rhs.ambrosiaCalibreID && lhs.bookKey == rhs.bookKey && lhs.hasContent == rhs.hasContent && lhs.hasPendingUpdate == rhs.hasPendingUpdate && lhs.isBodyLoaded == rhs.isBodyLoaded
	}
}

/// One entry in an article's `_ambrosia.series` array. Mirrors `ParsedSeriesEntry`
/// from RSParser, but lives in Articles so this module doesn't need to depend
/// on RSParser just to store the persisted, already-parsed value.
///
/// `previousWorkURL`/`nextWorkURL` are per-series-membership, not a single
/// article-wide pair -- see `ParsedSeriesEntry`'s doc comment. `Codable`'s
/// default memberwise decode treats a missing key as `nil` for an
/// `Optional` property, so a JSON blob persisted before these two fields
/// existed still decodes cleanly (see `ArticleSeriesEntryTests`).
public struct ArticleSeriesEntry: Codable, Hashable, Sendable {
	public let name: String
	public let index: Int
	public let ao3ID: String?
	public let previousWorkURL: String?
	public let nextWorkURL: String?

	public init(name: String, index: Int, ao3ID: String?, previousWorkURL: String? = nil, nextWorkURL: String? = nil) {
		self.name = name
		self.index = index
		self.ao3ID = ao3ID
		self.previousWorkURL = previousWorkURL
		self.nextWorkURL = nextWorkURL
	}
}

/// One entry in an article's `collections` array. Mirrors
/// `ParsedCollectionEntry` from RSParser (see `ArticleSeriesEntry` for why
/// the persisted shape lives here). `slug` is optional so a JSON blob whose
/// entry lacks one still decodes.
public struct ArticleCollectionEntry: Codable, Hashable, Sendable {
	public let name: String
	public let slug: String?

	public init(name: String, slug: String?) {
		self.name = name
		self.slug = slug
	}
}

public extension Set where Element == Article {

	func articleIDs() -> Set<String> {
		return Set<String>(map { $0.articleID })
	}

	func unreadArticles() -> Set<Article> {
		let articles = self.filter { !$0.status.read }
		return Set(articles)
	}

	func contains(accountID: String, articleID: String) -> Bool {
		return contains(where: { $0.accountID == accountID && $0.articleID == articleID})
	}
}

public extension Array where Element == Article {

	func articleIDs() -> [String] {
		return map { $0.articleID }
	}
}
