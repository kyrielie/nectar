//
//  ParsedItem.swift
//  RSParser
//
//  Created by Brent Simmons on 6/20/17.
//  Copyright © 2017 Ranchero Software, LLC. All rights reserved.
//

import Foundation

public struct ParsedItem: Hashable, Sendable {
	public let syncServiceID: String? // Nil when not syncing
	public let uniqueID: String // RSS guid, for instance; may be calculated
	public let feedURL: String
	public let url: String?
	public let externalURL: String?
	public let title: String?
	public let language: String?
	public let contentHTML: String?
	public let contentText: String?
	public let markdown: String?
	public let summary: String?
	public let imageURL: String?
	public let bannerImageURL: String?
	public let datePublished: Date?
	public let dateModified: Date?
	public let authors: Set<ParsedAuthor>?
	public let tags: Set<String>?
	public let attachments: Set<ParsedAttachment>?

	// True when the item carries an `_ambrosia` extension object on the wire
	// (a book), regardless of whether any field inside it is populated --
	// a book with zero AO3 metadata is still a book, not a blog post.
	// Not persisted; consulted only by ArticlesTable.update for the
	// unread-on-import default.
	public let isAmbrosiaItem: Bool

	// MARK: - Ambrosia extension (`_ambrosia` in JSON Feed 1.1 items)
	//
	// Ambrosia's LocalFeedServer sends no `_ambrosia_schema_version` field
	// (confirmed by reading LocalFeedServer.swift directly) so there is
	// nothing to gate parsing on yet; these fields are simply nil for any
	// feed that doesn't include `_ambrosia`. `_ambrosia.date_modified` is
	// folded into the top-level `dateModified` above rather than kept as a
	// separate property, since JSON Feed 1.1 already has a `date_modified`
	// concept and Ambrosia only puts it under `_ambrosia` because nothing
	// else in the item is populating it.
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
	public let additionalTags: [String]?
	public let series: [ParsedSeriesEntry]?

	// AO3 Work Header stats (Comments/Kudos/Bookmarks/Hits), read off AO3's
	// live dl.stats block. Two independent sources populate these: a
	// friend's self-hosted Ambrosia server can publish its own
	// already-scraped stats under `_ambrosia` (JSONFeedParser), and
	// AO3FetchPolicy.rebuildParsedItem populates them from a live
	// chapter fetch's AO3ChapterExtractionResult. Neither source is
	// gated by AmbrosiaAO3NetworkPreference.updatesEnabled once the data
	// is already in hand -- that preference only controls whether a live
	// AO3 request happens at all (see its own doc comment and
	// AO3FetchPolicy.isNetworkRequestAllowed); it was never meant
	// to hide already-downloaded metadata from display.
	public let commentCount: Int?
	public let kudosCount: Int?
	public let bookmarkCount: Int?
	public let hitCount: Int?
	// AO3 archive lock ("Restricted": visible only to signed-in users),
	// read from the lock icon beside the work's title. Tri-state: nil means
	// unknown (no heading was seen, or the source carries no lock data, as
	// with RSS/Atom and Ambrosia feeds), never "not restricted".
	public let isRestricted: Bool?
	// AO3's own display name for the work's language (for example
	// "English"), read from `dd.language` on a work page, listing row or
	// blurb. Deliberately separate from `language` above: that field is the
	// feed-level language each parser reports (an Atom `xml:lang`, an RSS
	// channel language, a JSON Feed item language) and is a language *code*
	// for non-AO3 sources, so persisting it would mix codes and display
	// names in one column. Only AO3 page/listing extractors set this.
	public let ao3Language: String?
	// Collections the work belongs to (work page only). Tri-state: nil is
	// unknown (no work-page header was parsed, or the source carries no
	// collection data), an empty array is "parsed, in no collections".
	public let collections: [ParsedCollectionEntry]?
	// Date this article was bookmarked, distinct from dateModified (the
	// work's own last-updated date). Only ever populated from an AO3
	// bookmarks-page row (`div.user p.datetime`, see
	// AO3SearchResultsExtractor.dateBookmarked(fromLI:)) -- nil for every
	// other listing shape (search results, series, a plain /works row).
	public let dateBookmarked: Date?
	// Prev/next-work navigation used to live here as a single article-wide
	// pair (Task 10, superseded by inline per-series navigation -- see
	// ParsedSeriesEntry.previousWorkURL/nextWorkURL). A work in more than
	// one series can have a different previous/next work per series, which
	// a single pair here could never represent correctly.
	// Completion time of the AO3ChapterFetcher fetch that produced this
	// ParsedItem, for the refetch-cadence setting. Same "fetcher-only,
	// never feed-derived" precedent as the stats above: set only by
	// AO3FetchPolicy.rebuildParsedItem on success, nil otherwise, and
	// threaded straight through to Article.lastPrefaceFetchDate.
	public let lastPrefaceFetchDate: Date?

	// Read-state identity fields (see LocalFeedServer's JSONFeedAmbrosiaExtension
	// on the Ambrosia side). Deliberately separate from `uniqueID`, which stays
	// "ambrosia-book-<calibre_id>" forever -- ao3WorkID may only become known
	// after a later re-extraction.
	public let ao3WorkID: String?
	// True only when this Calibre book's own description is a merge-plugin
	// "Anthology containing:" comment -- this book IS an entire compiled
	// series, not a normal work that happens to belong to one.
	public let isAnthology: Bool?
	// Populated when isAnthology is true (an anthology's own AO3 series id),
	// and also on series-group items (Ambrosia's own runtime grouping of
	// multiple Calibre books sharing an AO3 series), which set ao3SeriesID
	// from the group's series key without setting isAnthology at all.
	// seriesName is the Calibre-derived fallback for an anthology with no
	// AO3 series id -- series-group items never need it, since they always
	// carry ao3SeriesID.
	public let ao3SeriesID: String?
	public let seriesName: String?

	// Ambrosia v3 feed metadata for summary-mode feeds and on-demand book
	// HTML fetching (`GET /book/<calibre_id>.html`).
	public let ambrosiaVersion: Int?
	public let ambrosiaCalibreID: Int?
	public let ambrosiaContentURL: String?
	public let ambrosiaContentHash: String?

	/// Book-level identity key for read-state dedup across feeds/re-subscriptions.
	/// Precedence: AO3 series id (anthology or series-group), then anthology
	/// series name, then AO3 work id, then the bare stable `uniqueID`
	/// ("ambrosia-book-<calibre_id>") as last resort. Mirrors the client-side
	/// `book_key()` precedence finalized against Ambrosia's LocalFeedServer
	/// output -- do not reorder without re-checking that source, since the
	/// precedence exists specifically to survive Calibre re-imports and late
	/// AO3 extraction without treating either as a new article.
	public var bookKey: String {
		// Required parity gate: BookKeySQLParityTests. Changes to this
		// implementation require running that test.
		// Routes on ao3SeriesID's presence, not isAnthology -- an
		// Ambrosia series-group item (multiple Calibre books sharing an
		// AO3 series, merged at request time) sets ao3SeriesID but never
		// isAnthology, and needs the same single-pre-merged-row keying an
		// anthology-with-a-series-id gets. seriesName stays anthology-gated:
		// it's the Calibre-derived fallback for an anthology with no AO3
		// series id, not a fallback series-group items ever need, since a
		// series group always has ao3SeriesID set from group.seriesKey.
		if let sid = ao3SeriesID, !sid.isEmpty {
			return "\(BookKeyPrefix.ao3Series)\(sid)"
		}
		if isAnthology == true, let name = seriesName {
			return "\(BookKeyPrefix.calibreSeries)\(name)"
		}
		if let wid = ao3WorkID, !wid.isEmpty {
			return "\(BookKeyPrefix.ao3Work)\(wid)"
		}
		return uniqueID
	}

	public init(syncServiceID: String?,
	            uniqueID: String,
	            feedURL: String,
	            url: String?,
	            externalURL: String?,
	            title: String?,
	            language: String?,
	            contentHTML: String?,
	            contentText: String?,
	            markdown: String?,
	            summary: String?,
	            imageURL: String?,
	            bannerImageURL: String?,
	            datePublished: Date?,
	            dateModified: Date?,
	            authors: Set<ParsedAuthor>?,
	            tags: Set<String>?,
	            attachments: Set<ParsedAttachment>?,
	            isAmbrosiaItem: Bool = false,
	            wordCount: Int? = nil,
	            chapterCurrent: Int? = nil,
	            chapterTotal: Int? = nil,
	            isComplete: Bool? = nil,
	            fandoms: [String]? = nil,
	            relationships: [String]? = nil,
	            characters: [String]? = nil,
	            ratings: [String]? = nil,
	            warnings: [String]? = nil,
	            categories: [String]? = nil,
	            additionalTags: [String]? = nil,
	            series: [ParsedSeriesEntry]? = nil,
	            commentCount: Int? = nil,
	            kudosCount: Int? = nil,
	            bookmarkCount: Int? = nil,
	            hitCount: Int? = nil,
	            isRestricted: Bool? = nil,
	            ao3Language: String? = nil,
	            collections: [ParsedCollectionEntry]? = nil,
	            dateBookmarked: Date? = nil,
	            lastPrefaceFetchDate: Date? = nil,
	            ao3WorkID: String? = nil,
	            isAnthology: Bool? = nil,
	            ao3SeriesID: String? = nil,
	            seriesName: String? = nil,
	            ambrosiaVersion: Int? = nil,
	            ambrosiaCalibreID: Int? = nil,
	            ambrosiaContentURL: String? = nil,
	            ambrosiaContentHash: String? = nil) {
		self.syncServiceID = syncServiceID
		self.uniqueID = uniqueID
		self.feedURL = feedURL
		self.url = url
		self.externalURL = externalURL
		self.title = title
		self.language = language
		self.contentText = contentText
		self.markdown = markdown
		self.summary = summary
		self.imageURL = imageURL
		self.bannerImageURL = bannerImageURL
		self.datePublished = datePublished
		self.dateModified = dateModified
		self.authors = authors
		self.tags = tags
		self.attachments = attachments
		self.isAmbrosiaItem = isAmbrosiaItem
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
		self.ao3Language = ao3Language
		self.collections = collections
		self.dateBookmarked = dateBookmarked
		self.lastPrefaceFetchDate = lastPrefaceFetchDate
		self.ao3WorkID = ao3WorkID
		self.isAnthology = isAnthology
		self.ao3SeriesID = ao3SeriesID
		self.seriesName = seriesName
		self.ambrosiaVersion = ambrosiaVersion
		self.ambrosiaCalibreID = ambrosiaCalibreID
		self.ambrosiaContentURL = ambrosiaContentURL
		self.ambrosiaContentHash = ambrosiaContentHash

		// `markdown` is carried and persisted but not rendered (Tidemark was removed to allow an iOS 16 target).
		self.contentHTML = contentHTML
	}

	// MARK: - Hashable

	public func hash(into hasher: inout Hasher) {
		if let syncServiceID = syncServiceID {
			hasher.combine(syncServiceID)
		} else {
			hasher.combine(uniqueID)
			hasher.combine(feedURL)
		}
	}
}
