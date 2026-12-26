//
//  Keys.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 7/3/17.
//  Copyright © 2017 Ranchero Software. All rights reserved.
//

import Foundation

// MARK: - Database structure

struct DatabaseTableName {
	static let articles = "works"
	static let works = "works"
	static let statuses = "workState"
	static let workState = "workState"
	static let bookState = "workState"
	static let shelfMemberships = "shelfMemberships"
	static let annotations = "annotations"
	static let workContent = "workContent"
}

struct DatabaseKey {
	// Shared
	static let articleID = "articleID"
	static let workID = "workID"
	static let url = "url"
	static let title = "title"

	// Article
	static let feedID = "feedID"
	static let uniqueID = "uniqueID"
	static let contentHTML = "contentHTML"
	static let contentText = "contentText"
	static let markdown = "markdown"
	static let externalURL = "externalURL"
	static let summary = "summary"
	static let imageURL = "imageURL"
	static let datePublished = "datePublished"
	static let dateModified = "dateModified"
	static let authors = "authors"
	static let searchRowID = "searchRowID"

	// Ambrosia extension
	static let wordCount = "wordCount"
	static let chapterCurrent = "chapterCurrent"
	static let chapterTotal = "chapterTotal"
	static let isComplete = "isComplete"
	static let fandoms = "fandoms"
	static let relationships = "relationships"
	static let characters = "characters"
	static let ratings = "ratings"
	static let warnings = "warnings"
	static let categories = "categories"
	static let additionalTags = "additionalTags"
	static let series = "series"
	static let bookKey = "bookKey"

	// AO3 Work Header stats (populated by AO3ChapterFetcher, not part of
	// the `_ambrosia` extension above)
	static let commentCount = "commentCount"
	static let kudosCount = "kudosCount"
	static let bookmarkCount = "bookmarkCount"
	static let hitCount = "hitCount"
	// AO3 archive lock ("Restricted"). Nullable BOOL in the CREATE TABLE
	// literal, no migration; NULL means unknown.
	static let isRestricted = "isRestricted"
	// AO3's display language name ("English"), TEXT, and the work's
	// collections, a JSON array of {name, slug} in TEXT. Both NULL = unknown;
	// a collections value of "[]" = known to be in none.
	static let language = "language"
	static let collections = "collections"
	// Date this article was bookmarked -- AO3 bookmarks-page rows only,
	// via AO3SearchResultsExtractor.dateBookmarked(fromLI:). Not part of
	// the four stats above (those come from a live chapter fetch; this
	// comes from the search/bookmarks-listing extractor).
	static let dateBookmarked = "dateBookmarked"
	// Task 10 ("Prev/next/first navigation") -- previous/next work in
	// series, read off the same live work-page fetch as the four stats
	// above.
	// Dead: Article no longer has singular previousWorkURL/nextWorkURL
	// fields (superseded by per-series navigation on ArticleSeriesEntry).
	// Kept, unwritten/unread, rather than migrated away -- see
	// app-chrome-palette.md's "SurfacePalette.HexSet" section for the
	// precedent. Do not reuse these column names for anything else.
	static let previousWorkURL = "previousWorkURL"
	static let nextWorkURL = "nextWorkURL"
	static let lastPrefaceFetchDate = "lastPrefaceFetchDate"
	static let isAmbrosiaItem = "isAmbrosiaItem"
	static let ambrosiaContentURL = "ambrosiaContentURL"
	static let ambrosiaContentHash = "ambrosiaContentHash"
	static let ambrosiaCalibreID = "ambrosiaCalibreID"

	// Task 8 (content archival & destructive-update protection)
	static let pendingUpdateContentHTML = "pendingUpdateContentHTML"
	static let contentBytes = "contentBytes"
	static let pendingUpdateBytes = "pendingUpdateBytes"
	static let pendingUpdateDetectedAt = "pendingUpdateDetectedAt"
	static let wordCountRegressionFlaggedAt = "wordCountRegressionFlaggedAt"
	static let ao3ConfirmedMissingAt = "ao3ConfirmedMissingAt"

	// ArticleStatus
	static let read = "read"
	static let starred = "starred"
	static let dateArrived = "dateArrived"

	// Reading behavior (Phase 2 fork addition)
	static let scrollPosition = "scrollPosition"

	// Reading progress, 0...1 fraction (Phase A1 fork addition). Nullable: nil means
	// never computed, distinct from 0 (computed, at the very top).
	static let readingProgress = "readingProgress"

	// Loved status (Phase 5 fork addition). Joins starred in the "never
	// auto-delete" set.
	static let loved = "loved"

	// Last Opened smart feed: bookState-primary, statuses-propagated, same
	// tier as scrollPosition/loved above.
	static let lastOpenedAt = "lastOpenedAt"

	// Kudos-on-like (Task 6 fork addition). kudosAttemptedAt is nil until a
	// kudos POST has actually been attempted for this book;
	// kudosAttemptedAuthenticated only means something once
	// kudosAttemptedAt is non-nil -- it records whether that attempt was a
	// logged-in (permanent, never re-attempted) or guest (retriable once an
	// AO3 account is configured) kudos. bookState-only, no statuses-table
	// mirror -- unlike loved/lastOpenedAt this isn't read per-articleID
	// anywhere, only per-bookKey when deciding whether to fire a kudos
	// attempt.
	static let kudosAttemptedAt = "kudosAttemptedAt"
	static let kudosAttemptedAuthenticated = "kudosAttemptedAuthenticated"

	static let updatedAt = "updatedAt"

	// Author
	static let authorID = "authorID"
	static let name = "name"
	static let avatarURL = "avatarURL"
	static let emailAddress = "emailAddress"

	// Search
	static let body = "body"
	static let rowID = "rowid"

	// Annotations (highlights + notes)
	static let annotationID = "annotationID"
	static let quoteExact = "quoteExact"
	static let quotePrefix = "quotePrefix"
	static let quoteSuffix = "quoteSuffix"
	static let rootSelector = "rootSelector"
	static let startOffset = "startOffset"
	static let endOffset = "endOffset"
	static let color = "color"
	static let note = "note"
	static let chapterTitle = "chapterTitle"
	static let createdAt = "createdAt"
	static let orphanedAt = "orphanedAt"
	static let lastReanchoredAt = "lastReanchoredAt"
	static let hasHighlight = "hasHighlight"
	static let originalText = "originalText"
	static let replacementText = "replacementText"
}
