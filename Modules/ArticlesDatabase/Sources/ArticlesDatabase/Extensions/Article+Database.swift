//
//  Article+Database.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 7/3/17.
//  Copyright © 2017 Ranchero Software. All rights reserved.
//

import Foundation
import os
import RSDatabase
import RSDatabaseObjC
import Articles
import RSParser

extension Article {

	convenience init?(accountID: String, row: FMResultSet, status: ArticleStatus) {
		guard let articleID = row.swiftString(forColumn: DatabaseKey.workID) ?? row.swiftString(forColumn: DatabaseKey.articleID) else {
			assertionFailure("Expected workID/articleID.")
			return nil
		}
		let feedID = row.swiftString(forColumn: DatabaseKey.feedID) ?? ""
		guard let uniqueID = row.swiftString(forColumn: DatabaseKey.uniqueID) else {
			assertionFailure("Expected uniqueID.")
			return nil
		}
		let hasDateAdded = row.columnNameToIndexMap?["dateadded"] != nil
		let membershipDateAdded = hasDateAdded ? row.date(forColumn: "dateAdded") : nil

		let title = row.swiftString(forColumn: DatabaseKey.title)
		let isBodyLoaded = row.columnIndex(forName: DatabaseKey.contentHTML) >= 0
		// contentHTML is stored as raw LZFSE-compressed binary Data (BLOB)
		// with backward-compatible fallback for legacy Base64 rows.
		let contentHTML = isBodyLoaded ? ContentHTMLCompression.decompressAny(row.object(forColumnName: DatabaseKey.contentHTML)) : nil
		let contentText = row.swiftString(forColumn: DatabaseKey.contentText)
		let markdown = row.swiftString(forColumn: DatabaseKey.markdown)
		let url = row.swiftString(forColumn: DatabaseKey.url)
		let externalURL = row.swiftString(forColumn: DatabaseKey.externalURL)
		let summary = row.swiftString(forColumn: DatabaseKey.summary)
		let imageURL = row.swiftString(forColumn: DatabaseKey.imageURL)
		let datePublished = row.date(forColumn: DatabaseKey.datePublished)
		let dateModified = row.date(forColumn: DatabaseKey.dateModified)
		let authors = Self.authorsFromRow(row)

		let wordCount = row.columnIsNull(DatabaseKey.wordCount) ? nil : Int(row.longLongInt(forColumn: DatabaseKey.wordCount))
		let chapterCurrent = row.columnIsNull(DatabaseKey.chapterCurrent) ? nil : Int(row.longLongInt(forColumn: DatabaseKey.chapterCurrent))
		let chapterTotal = row.columnIsNull(DatabaseKey.chapterTotal) ? nil : Int(row.longLongInt(forColumn: DatabaseKey.chapterTotal))
		let isComplete = row.columnIsNull(DatabaseKey.isComplete) ? nil : row.bool(forColumn: DatabaseKey.isComplete)
		let fandoms = Self.stringArrayFromRow(row, DatabaseKey.fandoms)
		let relationships = Self.stringArrayFromRow(row, DatabaseKey.relationships)
		let characters = Self.stringArrayFromRow(row, DatabaseKey.characters)
		let ratings = Self.stringArrayFromRow(row, DatabaseKey.ratings)
		let warnings = Self.stringArrayFromRow(row, DatabaseKey.warnings)
		let categories = Self.stringArrayFromRow(row, DatabaseKey.categories)
		let additionalTags = Self.stringArrayFromRow(row, DatabaseKey.additionalTags)
		let series = Self.seriesFromRow(row)
		let bookKey = row.swiftString(forColumn: DatabaseKey.bookKey)

		let commentCount = row.columnIsNull(DatabaseKey.commentCount) ? nil : Int(row.longLongInt(forColumn: DatabaseKey.commentCount))
		let kudosCount = row.columnIsNull(DatabaseKey.kudosCount) ? nil : Int(row.longLongInt(forColumn: DatabaseKey.kudosCount))
		let bookmarkCount = row.columnIsNull(DatabaseKey.bookmarkCount) ? nil : Int(row.longLongInt(forColumn: DatabaseKey.bookmarkCount))
		let hitCount = row.columnIsNull(DatabaseKey.hitCount) ? nil : Int(row.longLongInt(forColumn: DatabaseKey.hitCount))
		let dateBookmarked = row.date(forColumn: DatabaseKey.dateBookmarked)
		// DatabaseKey.previousWorkURL/nextWorkURL columns still exist but are
		// dead: Article no longer has singular previousWorkURL/nextWorkURL
		// fields (see Article.swift's doc comment) -- previous/next
		// navigation is per-series now, inside `series` itself.
		let lastPrefaceFetchDate = row.date(forColumn: DatabaseKey.lastPrefaceFetchDate)
		let isRestricted = row.columnIsNull(DatabaseKey.isRestricted) ? nil : row.bool(forColumn: DatabaseKey.isRestricted)
		let language = row.swiftString(forColumn: DatabaseKey.language)
		let collections = Self.collectionsFromRow(row)
		let isAmbrosiaItem: Bool
		if row.columnIndex(forName: "effectiveIsAmbrosiaItem") >= 0 {
			isAmbrosiaItem = row.bool(forColumn: "effectiveIsAmbrosiaItem")
		} else {
			isAmbrosiaItem = row.columnIsNull(DatabaseKey.isAmbrosiaItem) ? false : row.bool(forColumn: DatabaseKey.isAmbrosiaItem)
		}

		// Task 8: pendingUpdateContentHTML gets the same compression
		// treatment as contentHTML above (see ContentHTMLCompression).
		let pendingUpdateContentHTML = isBodyLoaded ? ContentHTMLCompression.decompressAny(row.object(forColumnName: DatabaseKey.pendingUpdateContentHTML)) : nil
		let hasContent: Bool
		if isBodyLoaded {
			hasContent = !(contentHTML?.isEmpty ?? true)
		} else if row.columnIndex(forName: "hasContent") >= 0 {
			hasContent = row.bool(forColumn: "hasContent")
		} else {
			hasContent = false
		}
		let hasPendingUpdate: Bool
		if isBodyLoaded {
			hasPendingUpdate = pendingUpdateContentHTML != nil
		} else if row.columnIndex(forName: "hasPendingUpdate") >= 0 {
			hasPendingUpdate = row.bool(forColumn: "hasPendingUpdate")
		} else {
			hasPendingUpdate = false
		}
		let pendingUpdateDetectedAt = row.date(forColumn: DatabaseKey.pendingUpdateDetectedAt)
		let wordCountRegressionFlaggedAt = row.date(forColumn: DatabaseKey.wordCountRegressionFlaggedAt)
		let ao3ConfirmedMissingAt = row.date(forColumn: DatabaseKey.ao3ConfirmedMissingAt)
		let ambrosiaContentURL = row.swiftString(forColumn: DatabaseKey.ambrosiaContentURL)
		let ambrosiaContentHash = row.swiftString(forColumn: DatabaseKey.ambrosiaContentHash)
		let ambrosiaCalibreID: Int? = row.columnIsNull(DatabaseKey.ambrosiaCalibreID) ? nil : Int(row.longLongInt(forColumn: DatabaseKey.ambrosiaCalibreID))

		self.init(accountID: accountID, articleID: articleID, feedID: feedID, uniqueID: uniqueID, title: title, contentHTML: contentHTML, contentText: contentText, markdown: markdown, url: url, externalURL: externalURL, summary: summary, imageURL: imageURL, datePublished: datePublished, dateModified: dateModified, authors: authors, wordCount: wordCount, chapterCurrent: chapterCurrent, chapterTotal: chapterTotal, isComplete: isComplete, fandoms: fandoms, relationships: relationships, characters: characters, ratings: ratings, warnings: warnings, categories: categories, additionalTags: additionalTags, series: series, commentCount: commentCount, kudosCount: kudosCount, bookmarkCount: bookmarkCount, hitCount: hitCount, isRestricted: isRestricted, language: language, collections: collections, dateBookmarked: dateBookmarked, lastPrefaceFetchDate: lastPrefaceFetchDate, pendingUpdateContentHTML: pendingUpdateContentHTML, pendingUpdateDetectedAt: pendingUpdateDetectedAt, wordCountRegressionFlaggedAt: wordCountRegressionFlaggedAt, ao3ConfirmedMissingAt: ao3ConfirmedMissingAt, isAmbrosiaItem: isAmbrosiaItem, ambrosiaContentURL: ambrosiaContentURL, ambrosiaContentHash: ambrosiaContentHash, ambrosiaCalibreID: ambrosiaCalibreID, bookKey: bookKey, membershipDateAdded: membershipDateAdded, hasContent: hasContent, hasPendingUpdate: hasPendingUpdate, isBodyLoaded: isBodyLoaded, status: status)
	}

	private static func authorsFromRow(_ row: FMResultSet) -> Set<Author>? {
		guard let json = row.swiftString(forColumn: DatabaseKey.authors), !json.isEmpty, let data = json.data(using: .utf8) else {
			return nil
		}
		return Author.authorsWithJSON(data)
	}

	// MARK: - Ambrosia extension (de)serialization
	//
	// String-array and series fields are stored as JSON-encoded TEXT columns,
	// mirroring the existing `authors` column's JSON-in-TEXT approach.

	private static func stringArrayFromRow(_ row: FMResultSet, _ key: String) -> [String]? {
		guard let json = row.swiftString(forColumn: key), !json.isEmpty, let data = json.data(using: .utf8) else {
			return nil
		}
		return try? JSONDecoder().decode([String].self, from: data)
	}

	/// nil for a NULL or empty column (unknown); a stored "[]" decodes to an
	/// empty array (known to be in no collections).
	private static func collectionsFromRow(_ row: FMResultSet) -> [ArticleCollectionEntry]? {
		guard let json = row.swiftString(forColumn: DatabaseKey.collections), !json.isEmpty, let data = json.data(using: .utf8) else {
			return nil
		}
		return try? JSONDecoder().decode([ArticleCollectionEntry].self, from: data)
	}

	private static func seriesFromRow(_ row: FMResultSet) -> [ArticleSeriesEntry]? {
		guard let json = row.swiftString(forColumn: DatabaseKey.series), !json.isEmpty, let data = json.data(using: .utf8) else {
			return nil
		}
		return try? JSONDecoder().decode([ArticleSeriesEntry].self, from: data)
	}

	private static func jsonString<T: Encodable>(_ value: T) -> String? {
		guard let data = try? JSONEncoder().encode(value) else {
			return nil
		}
		return String(data: data, encoding: .utf8)
	}

	convenience init(parsedItem: ParsedItem, maximumDateAllowed: Date, accountID: String, feedID: String, status: ArticleStatus) {
		let authors = Author.authorsWithParsedAuthors(parsedItem.authors)

		// Deal with future datePublished and dateModified dates. Deliberately not falling back
		// to dateModified when datePublished is nil here -- Article.logicalDatePublished (and
		// ArticlesTable.logicalDatePublishedSQL) already do that fallback at read time. Doing
		// it here too meant the persisted datePublished column held a placeholder (a copy of
		// dateModified) rather than staying nil, so changesFrom(_:) below couldn't tell "no
		// real datePublished yet" apart from "a real datePublished that happens to equal
		// dateModified" -- when a later fetch (e.g. an AO3 content fetch following an earlier
		// search-results-only fetch) supplied the real datePublished, it always looked like a
		// genuine change and overwrote the placeholder, even when the placeholder (the earlier
		// "last updated" date) was the more useful value to keep showing until then -- see
		// database.md.
		var datePublished = parsedItem.datePublished
		if datePublished != nil, datePublished! > maximumDateAllowed {
			datePublished = nil
		}

		var dateModified = parsedItem.dateModified
		if dateModified != nil, dateModified! > maximumDateAllowed {
			dateModified = nil
		}

		let series = parsedItem.series?.map { ArticleSeriesEntry(name: $0.name, index: $0.index, ao3ID: $0.ao3ID, previousWorkURL: $0.previousWorkURL, nextWorkURL: $0.nextWorkURL) }
		// additionalTags: ParsedItem.tags is a Set<String>? (the standard
		// JSON Feed field), converted to Article's own [String]? here the
		// same way `authors`/`series` are converted from their ParsedItem
		// shapes just above. Sorted for a stable, deterministic order --
		// Set has none of its own, and an unstable order would make every
		// refetch look like a change to changesFrom even when the tags
		// themselves didn't change.
		let additionalTags = parsedItem.additionalTags ?? parsedItem.tags.map { $0.sorted() }

		self.init(accountID: accountID, articleID: parsedItem.articleID(feedID: feedID), feedID: feedID, uniqueID: parsedItem.uniqueID, title: parsedItem.title, contentHTML: parsedItem.contentHTML, contentText: parsedItem.contentText, markdown: parsedItem.markdown, url: parsedItem.url, externalURL: parsedItem.externalURL, summary: parsedItem.summary, imageURL: parsedItem.imageURL, datePublished: datePublished, dateModified: dateModified, authors: authors, wordCount: parsedItem.wordCount, chapterCurrent: parsedItem.chapterCurrent, chapterTotal: parsedItem.chapterTotal, isComplete: parsedItem.isComplete, fandoms: parsedItem.fandoms, relationships: parsedItem.relationships, characters: parsedItem.characters, ratings: parsedItem.ratings, warnings: parsedItem.warnings, categories: parsedItem.categories, additionalTags: additionalTags, series: series, commentCount: parsedItem.commentCount, kudosCount: parsedItem.kudosCount, bookmarkCount: parsedItem.bookmarkCount, hitCount: parsedItem.hitCount, isRestricted: parsedItem.isRestricted, language: parsedItem.ao3Language, collections: parsedItem.collections?.map { ArticleCollectionEntry(name: $0.name, slug: $0.slug) }, dateBookmarked: parsedItem.dateBookmarked, lastPrefaceFetchDate: parsedItem.lastPrefaceFetchDate, isAmbrosiaItem: parsedItem.isAmbrosiaItem, ambrosiaContentURL: parsedItem.ambrosiaContentURL, ambrosiaContentHash: parsedItem.ambrosiaContentHash, ambrosiaCalibreID: parsedItem.ambrosiaCalibreID, bookKey: parsedItem.bookKey, status: status)
	}

	private func addPossibleStringChangeWithKeyPath(_ comparisonKeyPath: KeyPath<Article, String?>, _ otherArticle: Article, _ key: String, _ dictionary: inout DatabaseDictionary) {
		if let newValue = self[keyPath: comparisonKeyPath], newValue != otherArticle[keyPath: comparisonKeyPath] {
			dictionary[key] = newValue
		}
	}

	func changesFrom(_ existingArticle: Article) -> DatabaseDictionary? {
		if self == existingArticle {
			return nil
		}

		var d = DatabaseDictionary()
		if uniqueID != existingArticle.uniqueID {
			d[DatabaseKey.uniqueID] = uniqueID
		}

		addPossibleStringChangeWithKeyPath(\Article.title, existingArticle, DatabaseKey.title, &d)
		// contentHTML needs compressing before it lands in the update dictionary --
		// addPossibleStringChangeWithKeyPath would otherwise write the decompressed
		// in-memory string straight to the TEXT column (Phase 3).
		//
		// Only write when the incoming value is non-nil (same "don't blank out
		// data we already have" rule as wordCount/fandoms/etc. below). A
		// ParsedItem rebuilt from an ordinary feed refresh has contentHTML == nil
		// by design (e.g. AO3 items, where chapter text is fetched on demand
		// separately) -- without this guard, every ordinary refresh after a
		// successful chapter fetch would silently wipe the cached content.
		if contentHTML != existingArticle.contentHTML, let contentHTML {
			if let compressed = ContentHTMLCompression.compress(contentHTML) {
				d[DatabaseKey.contentHTML] = compressed
			}
		}
		addPossibleStringChangeWithKeyPath(\Article.contentText, existingArticle, DatabaseKey.contentText, &d)
		addPossibleStringChangeWithKeyPath(\Article.rawLink, existingArticle, DatabaseKey.url, &d)
		addPossibleStringChangeWithKeyPath(\Article.rawExternalLink, existingArticle, DatabaseKey.externalURL, &d)
		addPossibleStringChangeWithKeyPath(\Article.summary, existingArticle, DatabaseKey.summary, &d)
		addPossibleStringChangeWithKeyPath(\Article.rawImageLink, existingArticle, DatabaseKey.imageURL, &d)

		if authors != existingArticle.authors {
			if let authors, !authors.isEmpty, let json = authors.json() {
				d[DatabaseKey.authors] = json
			} else {
				d[DatabaseKey.authors] = ""
			}
		}

		// If updated versions of dates are nil, and we have existing dates, keep the existing dates.
		// This is data that’s good to have, and it’s likely that a feed removing dates is doing so in error.
		if datePublished != existingArticle.datePublished {
			if let updatedDatePublished = datePublished {
				d[DatabaseKey.datePublished] = updatedDatePublished
			}
		}
		if dateModified != existingArticle.dateModified {
			if let updatedDateModified = dateModified {
				d[DatabaseKey.dateModified] = updatedDateModified
			}
		}

		// Ambrosia extension. Word count/chapter/completion follow the same
		// "only write when a new non-nil value shows up" rule as the dates
		// above — a feed that stops sending `_ambrosia` shouldn't blank out
		// data we already have.
		// Task 8's metadata-level watch: still writes the new (smaller)
		// wordCount through -- it's the best number the feed currently
		// reports, and nothing is destroyed by writing a number -- but
		// additionally flags wordCountRegressionFlaggedAt so
		// AO3FetchPolicy.isStale leaves contentHTML alone (skips
		// on-open fetching) until "Check for updates" runs the real fetch
		// through the content-level guard. Scoped to this diff path
		// only -- it does not extend to the search-extractor/link-import
		// paths, since there's no contentHTML in play there, only this
		// same feed-reported number.
		if wordCount != existingArticle.wordCount, let wordCount {
			d[DatabaseKey.wordCount] = wordCount
			if let existingWordCount = existingArticle.wordCount,
			   AO3RegressionThreshold.isRegression(from: existingWordCount, to: wordCount) {
				d[DatabaseKey.wordCountRegressionFlaggedAt] = Date()
			}
		}
		if chapterCurrent != existingArticle.chapterCurrent, let chapterCurrent {
			d[DatabaseKey.chapterCurrent] = chapterCurrent
		}
		if chapterTotal != existingArticle.chapterTotal, let chapterTotal {
			d[DatabaseKey.chapterTotal] = chapterTotal
		}
		if isComplete != existingArticle.isComplete, let isComplete {
			d[DatabaseKey.isComplete] = isComplete
		}

		if fandoms != existingArticle.fandoms, let fandoms, !fandoms.isEmpty, let json = Self.jsonString(fandoms) {
			d[DatabaseKey.fandoms] = json
		}
		if relationships != existingArticle.relationships, let relationships, !relationships.isEmpty, let json = Self.jsonString(relationships) {
			d[DatabaseKey.relationships] = json
		}
		if characters != existingArticle.characters, let characters, !characters.isEmpty, let json = Self.jsonString(characters) {
			d[DatabaseKey.characters] = json
		}
		if ratings != existingArticle.ratings, let ratings, !ratings.isEmpty, let json = Self.jsonString(ratings) {
			d[DatabaseKey.ratings] = json
		}
		if warnings != existingArticle.warnings, let warnings, !warnings.isEmpty, let json = Self.jsonString(warnings) {
			d[DatabaseKey.warnings] = json
		}
		if categories != existingArticle.categories, let categories, !categories.isEmpty, let json = Self.jsonString(categories) {
			d[DatabaseKey.categories] = json
		}
		if additionalTags != existingArticle.additionalTags, let additionalTags, !additionalTags.isEmpty, let json = Self.jsonString(additionalTags) {
			d[DatabaseKey.additionalTags] = json
		}
		if series != existingArticle.series, let series, !series.isEmpty, let json = Self.jsonString(series) {
			d[DatabaseKey.series] = json
		}
		if bookKey != existingArticle.bookKey {
			d[DatabaseKey.bookKey] = bookKey
		}

		// AO3 Work Header stats. Same "only write when a new non-nil value
		// shows up" rule as wordCount/etc. above -- a rebuilt ParsedItem
		// whose extraction found no dl.stats block (or no chapter fetch has
		// run since these columns were added) shouldn't blank out counts
		// already stored from an earlier successful fetch.
		if commentCount != existingArticle.commentCount, let commentCount {
			d[DatabaseKey.commentCount] = commentCount
		}
		if kudosCount != existingArticle.kudosCount, let kudosCount {
			d[DatabaseKey.kudosCount] = kudosCount
		}
		if bookmarkCount != existingArticle.bookmarkCount, let bookmarkCount {
			d[DatabaseKey.bookmarkCount] = bookmarkCount
		}
		if hitCount != existingArticle.hitCount, let hitCount {
			d[DatabaseKey.hitCount] = hitCount
		}
		// Write when the incoming value is non-nil and differs, so an author
		// unlocking a work moves true to false, and nil (unknown) never
		// blanks a stored value.
		if isRestricted != existingArticle.isRestricted, let isRestricted {
			d[DatabaseKey.isRestricted] = isRestricted
		}
		// language: same non-nil-and-differs rule as isRestricted.
		if language != existingArticle.language, let language {
			d[DatabaseKey.language] = language
		}
		// collections: unlike the tag groups above, an empty array IS written.
		// It is "parsed, in no collections" (nil is the unknown state and never
		// writes), so a membership the author or a moderator removed clears
		// instead of showing forever.
		if collections != existingArticle.collections, let collections, let json = Self.jsonString(collections) {
			d[DatabaseKey.collections] = json
		}
		// Same "always take the newest known non-nil value" rule as the
		// four stats above -- a re-extraction that doesn't touch a
		// bookmarks page shouldn't blank out a dateBookmarked already
		// stored from an earlier bookmarks-page fetch.
		if dateBookmarked != existingArticle.dateBookmarked, let dateBookmarked {
			d[DatabaseKey.dateBookmarked] = dateBookmarked
		}
		// DatabaseKey.previousWorkURL/nextWorkURL are no longer written --
		// see Article.swift's doc comment; previous/next now lives inside
		// each `series` entry, covered by the `series` diff above.
		if lastPrefaceFetchDate != existingArticle.lastPrefaceFetchDate, let lastPrefaceFetchDate {
			d[DatabaseKey.lastPrefaceFetchDate] = lastPrefaceFetchDate
		}

		// isAmbrosiaItem is set once at import time and shouldn't flip back to
		// false on a later AO3ChapterFetcher rebuild (which always copies it
		// forward from the existing article -- see rebuildParsedItem) or any
		// other update that happens not to carry it; only ever write `true`.
		if isAmbrosiaItem != existingArticle.isAmbrosiaItem, isAmbrosiaItem {
			d[DatabaseKey.isAmbrosiaItem] = isAmbrosiaItem
		}
		if ambrosiaContentURL != existingArticle.ambrosiaContentURL, let ambrosiaContentURL {
			d[DatabaseKey.ambrosiaContentURL] = ambrosiaContentURL
		}
		if ambrosiaContentHash != existingArticle.ambrosiaContentHash, let ambrosiaContentHash {
			d[DatabaseKey.ambrosiaContentHash] = ambrosiaContentHash
		}
		if ambrosiaCalibreID != existingArticle.ambrosiaCalibreID, let ambrosiaCalibreID {
			d[DatabaseKey.ambrosiaCalibreID] = ambrosiaCalibreID
		}

		return d.count < 1 ? nil : d
	}

	private static func _maximumDateAllowed() -> Date {
		return Date().addingTimeInterval(60 * 60 * 24) // Allow dates up to about 24 hours ahead of now
	}

	private static let articleDatabaseLogger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.ranchero.NetNewsWire", category: "ArticleDatabase")

	static func articlesWithFeedIDsAndItems(_ feedIDsAndItems: [String: Set<ParsedItem>], _ accountID: String, _ statusesDictionary: [String: ArticleStatus]) -> Set<Article> {
		let maximumDateAllowed = _maximumDateAllowed()
		var feedArticles = Set<Article>()
		for (feedID, parsedItems) in feedIDsAndItems {
			for parsedItem in parsedItems {
				let id = parsedItem.articleID(feedID: feedID)
				guard let status = statusesDictionary[id] else {
					articleDatabaseLogger.error("Missing ArticleStatus for articleID \(id, privacy: .public) in feedID \(feedID, privacy: .public)")
					continue
				}
				let article = Article(parsedItem: parsedItem, maximumDateAllowed: maximumDateAllowed, accountID: accountID, feedID: feedID, status: status)
				feedArticles.insert(article)
			}
		}
		return feedArticles
	}

	static func articlesWithParsedItems(_ parsedItems: Set<ParsedItem>, _ feedID: String, _ accountID: String, _ statusesDictionary: [String: ArticleStatus]) -> Set<Article> {
		let maximumDateAllowed = _maximumDateAllowed()
		return Set(parsedItems.compactMap { parsedItem in
			let id = parsedItem.articleID(feedID: feedID)
			guard let status = statusesDictionary[id] else {
				articleDatabaseLogger.error("Missing ArticleStatus for articleID \(id, privacy: .public) in feedID \(feedID, privacy: .public)")
				return nil
			}
			return Article(parsedItem: parsedItem, maximumDateAllowed: maximumDateAllowed, accountID: accountID, feedID: feedID, status: status)
		})
	}
}

extension Article {

	func databaseDictionary() -> DatabaseDictionary {
		var d = DatabaseDictionary()

		d[DatabaseKey.workID] = articleID
		d[DatabaseKey.uniqueID] = uniqueID

		if let title = title {
			d[DatabaseKey.title] = title
		}
		if let contentText = contentText {
			d[DatabaseKey.contentText] = contentText
		}
		if let markdown = markdown {
			d[DatabaseKey.markdown] = markdown
		}
		if let rawLink = rawLink {
			d[DatabaseKey.url] = rawLink
		}
		if let rawExternalLink = rawExternalLink {
			d[DatabaseKey.externalURL] = rawExternalLink
		}
		if let summary = summary {
			d[DatabaseKey.summary] = summary
		}
		if let rawImageLink = rawImageLink {
			d[DatabaseKey.imageURL] = rawImageLink
		}
		if let datePublished = datePublished {
			d[DatabaseKey.datePublished] = datePublished
		}
		if let dateModified = dateModified {
			d[DatabaseKey.dateModified] = dateModified
		}
		if let authors, !authors.isEmpty, let json = authors.json() {
			d[DatabaseKey.authors] = json
		}

		if let wordCount {
			d[DatabaseKey.wordCount] = wordCount
		}
		if let chapterCurrent {
			d[DatabaseKey.chapterCurrent] = chapterCurrent
		}
		if let chapterTotal {
			d[DatabaseKey.chapterTotal] = chapterTotal
		}
		if let isComplete {
			d[DatabaseKey.isComplete] = isComplete
		}
		if let fandoms, !fandoms.isEmpty, let json = Self.jsonString(fandoms) {
			d[DatabaseKey.fandoms] = json
		}
		if let relationships, !relationships.isEmpty, let json = Self.jsonString(relationships) {
			d[DatabaseKey.relationships] = json
		}
		if let characters, !characters.isEmpty, let json = Self.jsonString(characters) {
			d[DatabaseKey.characters] = json
		}
		if let ratings, !ratings.isEmpty, let json = Self.jsonString(ratings) {
			d[DatabaseKey.ratings] = json
		}
		if let warnings, !warnings.isEmpty, let json = Self.jsonString(warnings) {
			d[DatabaseKey.warnings] = json
		}
		if let categories, !categories.isEmpty, let json = Self.jsonString(categories) {
			d[DatabaseKey.categories] = json
		}
		if let additionalTags, !additionalTags.isEmpty, let json = Self.jsonString(additionalTags) {
			d[DatabaseKey.additionalTags] = json
		}
		if let series, !series.isEmpty, let json = Self.jsonString(series) {
			d[DatabaseKey.series] = json
		}
		if let commentCount {
			d[DatabaseKey.commentCount] = commentCount
		}
		if let kudosCount {
			d[DatabaseKey.kudosCount] = kudosCount
		}
		if let bookmarkCount {
			d[DatabaseKey.bookmarkCount] = bookmarkCount
		}
		if let hitCount {
			d[DatabaseKey.hitCount] = hitCount
		}
		if let isRestricted {
			d[DatabaseKey.isRestricted] = isRestricted
		}
		if let language {
			d[DatabaseKey.language] = language
		}
		if let collections, let json = Self.jsonString(collections) {
			d[DatabaseKey.collections] = json
		}
		if let dateBookmarked {
			d[DatabaseKey.dateBookmarked] = dateBookmarked
		}
		// DatabaseKey.previousWorkURL/nextWorkURL are no longer written --
		// see the comment in changesFrom above.
		if let lastPrefaceFetchDate {
			d[DatabaseKey.lastPrefaceFetchDate] = lastPrefaceFetchDate
		}
		d[DatabaseKey.isAmbrosiaItem] = isAmbrosiaItem
		if let ambrosiaContentURL {
			d[DatabaseKey.ambrosiaContentURL] = ambrosiaContentURL
		}
		if let ambrosiaContentHash {
			d[DatabaseKey.ambrosiaContentHash] = ambrosiaContentHash
		}
		if let ambrosiaCalibreID {
			d[DatabaseKey.ambrosiaCalibreID] = ambrosiaCalibreID
		}
		d[DatabaseKey.bookKey] = bookKey
		return d
	}
}

extension Set where Element == Article {

	func dictionary() -> [String: Article] {
		var d = [String: Article]()
		for article in self {
			d[article.articleID] = article
		}
		return d
	}

	func databaseDictionaries() -> [DatabaseDictionary] {
		return self.map { $0.databaseDictionary() }
	}
}
