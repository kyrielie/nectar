//
//  AO3SeriesStubBuilder.swift
//  Account
//
//  Series walk-state recency cache and placeholder stub builders for AO3SeriesNavigator.
//

import Foundation
import os
import AO3Kit
import RSCore
import RSParser

/// A recorded page-1 walk for one series: when it happened, and the
/// pagination shape observed at the time (`pageSize` == the listing's
/// per-page work count, `totalPages` == AO3SeriesListingExtractor's parsed
/// total, `nil` if that page's listing didn't expose one -- mirrors
/// `page1TotalPages`'s existing optionality in Step 2/3 below). Read back
/// by `walkedPagination(feedID:ao3SeriesID:)` to let `.previous`/`.next`
/// skip Step 2's page-1 fetch when the cached shape already answers the
/// "which page is the target on" question (Fix 5) -- see that function's
/// own doc comment for the recency/safety reasoning.
struct SeriesWalkRecord {
	let date: Date
	let pageSize: Int
	let totalPages: Int?
}

// Same file-scope-not-a-member reasoning as ao3SeriesNavigatorLogger above:
// AO3ChapterFetcher.checkForUpdates(for:) is itself `nonisolated` (it's a
// member of the `nonisolated` Sendable AO3ChapterFetcher class) and needs
// to invalidate this cache when an article's series content changes (see
// invalidateWalk below) -- routing that through a `Task { @MainActor in
// ... }` hop would make an otherwise-synchronous call site asynchronous
// just to touch this one piece of state. Lock-protected at file scope
// instead, mirroring the pattern AO3ChapterFetcher.attemptDates already
// uses for its own cross-call anti-hammering state, rather than changing
// AO3SeriesNavigator's own actor isolation (openSeriesWork's UI-facing
// call sites are unaffected either way).
let seriesWalkedRecords = OSAllocatedUnfairLock(initialState: [String: SeriesWalkRecord]())

extension AO3SeriesNavigator {

	nonisolated static func walkKey(feedID: String, ao3SeriesID: String) -> String {
		"\(feedID)|\(ao3SeriesID)"
	}

	static func isWalkRecent(feedID: String, ao3SeriesID: String) -> Bool {
		let key = walkKey(feedID: feedID, ao3SeriesID: ao3SeriesID)
		guard let record = seriesWalkedRecords.withLock({ $0[key] }) else {
			return false
		}
		return Date().timeIntervalSince(record.date) < AO3PrefaceRefetchPreference.current.timeInterval
	}

	private nonisolated(unsafe) static let pruningObserverTokens: [NSObjectProtocol] = {
		let prune: @Sendable (Notification) -> Void = { _ in
			let ttl = AO3PrefaceRefetchPreference.current.timeInterval
			let cutoff = Date().addingTimeInterval(-ttl)
			seriesWalkedRecords.withLock { records in
				records = records.filter { $0.value.date > cutoff }
			}
		}
		return [
			NotificationCenter.default.addObserver(forName: .lowMemory, object: nil, queue: nil, using: prune),
			NotificationCenter.default.addObserver(forName: .appDidGoToBackground, object: nil, queue: nil, using: prune)
		]
	}()

	static func markWalked(feedID: String, ao3SeriesID: String, pageSize: Int, totalPages: Int?) {
		guard pageSize > 0 else { return }
		_ = pruningObserverTokens
		let key = walkKey(feedID: feedID, ao3SeriesID: ao3SeriesID)
		let record = SeriesWalkRecord(date: Date(), pageSize: pageSize, totalPages: totalPages)
		seriesWalkedRecords.withLock { $0[key] = record }
	}

	/// The cached pagination shape from the most recent walk, only when
	/// that walk is still recent by the same cadence `isWalkRecent` checks
	/// -- a stale walk's pagination is exactly as untrustworthy as a stale
	/// walk's target-membership assumption, so this deliberately reuses
	/// the same recency gate rather than having its own. `nil` whenever
	/// `isWalkRecent` would also be `nil`/`false`, or when no walk has
	/// happened at all for this feed/series pair.
	static func walkedPagination(feedID: String, ao3SeriesID: String) -> (pageSize: Int, totalPages: Int?)? {
		let key = walkKey(feedID: feedID, ao3SeriesID: ao3SeriesID)
		guard let record = seriesWalkedRecords.withLock({ $0[key] }) else {
			return nil
		}
		guard record.pageSize > 0 else {
			return nil
		}
		guard Date().timeIntervalSince(record.date) < AO3PrefaceRefetchPreference.current.timeInterval else {
			return nil
		}
		return (record.pageSize, record.totalPages)
	}

	/// `uniqueID: workID` (not the row's own `permalink`) -- matching
	/// `downloadAndAwait`'s `Article.calculatedArticleID(feedID:uniqueID:)`
	/// fallback and every other AO3-work `bookKey` derivation in this
	/// file. `AO3SearchResultsExtractor.parsedItem(fromWorkLI:)` uses
	/// `permalink` for its own `uniqueID` instead, but that's a different
	/// call site (search-results feed import) with its own established
	/// identity scheme; reusing its row-metadata helpers here doesn't
	/// mean reusing that convention too.
	static func placeholderStub(from entry: AO3SeriesListingExtractor.WorkListingEntry, feedID: String, series: [ParsedSeriesEntry]? = nil) -> ParsedItem {
		let parsedAuthors: Set<ParsedAuthor>? = entry.authors.isEmpty ? nil : Set(entry.authors.map {
			ParsedAuthor(name: $0, url: nil, avatarURL: nil, emailAddress: nil)
		})
		return ParsedItem(
			syncServiceID: nil,
			uniqueID: entry.workID,
			feedURL: feedID,
			url: entry.permalink,
			externalURL: nil,
			title: entry.title,
			language: nil,
			contentHTML: nil,
			contentText: nil,
			markdown: nil,
			summary: entry.summary,
			imageURL: nil,
			bannerImageURL: nil,
			datePublished: nil,
			dateModified: entry.dateModified,
			authors: parsedAuthors,
			tags: entry.freeformTags.isEmpty ? nil : Set(entry.freeformTags),
			attachments: nil,
			wordCount: entry.wordCount,
			chapterCurrent: entry.chapterCurrent,
			chapterTotal: entry.chapterTotal,
			isComplete: entry.isComplete,
			fandoms: entry.fandoms.isEmpty ? nil : entry.fandoms,
			relationships: entry.relationships.isEmpty ? nil : entry.relationships,
			characters: entry.characters.isEmpty ? nil : entry.characters,
			ratings: entry.ratings.isEmpty ? nil : entry.ratings,
			warnings: entry.warnings.isEmpty ? nil : entry.warnings,
			categories: entry.categories.isEmpty ? nil : entry.categories,
			series: series,
			isRestricted: entry.isRestricted,
			ao3Language: entry.language,
			ao3WorkID: entry.workID
		)
	}

	/// Generic placeholder for the no-listing-row case (a bare `workID`
	/// with no parsed metadata at all) -- `downloadAndAwait`'s own
	/// belt-and-suspenders stub when it's called without an existing row.
	/// Kept separate from `placeholderStub(from:feedID:)` above rather
	/// than threading a synthetic all-nil `WorkListingEntry` through it,
	/// since this path never has real listing data to lose.
	static func placeholderStub(workID: String, permalink: String, title: String, feedID: String) -> ParsedItem {
		ParsedItem(
			syncServiceID: nil,
			uniqueID: workID,
			feedURL: feedID,
			url: permalink,
			externalURL: nil,
			title: title,
			language: nil,
			contentHTML: nil,
			contentText: nil,
			markdown: nil,
			summary: nil,
			imageURL: nil,
			bannerImageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: nil,
			tags: nil,
			attachments: nil,
			ao3WorkID: workID
		)
	}

}

// MARK: - Cross-file walk-cache invalidation

extension AO3SeriesNavigator {

	/// Invalidates any recorded walk for the given series IDs under
	/// `feedID` -- called by AO3ChapterFetcher.checkForUpdates(for:) when a
	/// fetch changes an article's own chapter content, since that content
	/// change can shift the article's position within any series it
	/// belongs to (a new chapter can itself be posted as a new series
	/// entry) in a way a stale cached walk wouldn't reflect. `nonisolated`
	/// rather than a member of the `@MainActor` AO3SeriesNavigator type
	/// above, since checkForUpdates(for:) is itself nonisolated and calls
	/// this synchronously, with no actor hop -- safe because the
	/// underlying storage (seriesWalkedRecords) is lock-protected at file
	/// scope, not actor-isolated. Deliberately declared in a plain
	/// (internal-access) extension rather than alongside walkKey/
	/// isWalkRecent/markWalked/walkedPagination in the `private extension`
	/// above: those are only ever called from within this file, but this
	/// one is called from AO3ChapterFetcher.swift, and `private extension`
	/// caps every member's effective access at `fileprivate` -- file-scoped,
	/// not just extension-scoped -- which would make this uncallable from
	/// another file in the same module despite `nonisolated static` looking
	/// unrestricted. Static rather than a member of AO3SeriesNavigator for
	/// the same reason walkKey/isWalkRecent/markWalked are: this is
	/// namespaced under AO3SeriesNavigator for discoverability, not because
	/// it needs the type's own actor isolation.
	nonisolated static func invalidateWalk(feedID: String, ao3SeriesIDs: [String]) {
		guard !ao3SeriesIDs.isEmpty else {
			return
		}
		let keys = ao3SeriesIDs.map { walkKey(feedID: feedID, ao3SeriesID: $0) }
		seriesWalkedRecords.withLock { records in
			for key in keys {
				records.removeValue(forKey: key)
			}
		}
	}

	static func walkedPaginationForTesting(feedID: String, ao3SeriesID: String) -> (pageSize: Int, totalPages: Int?)? {
		walkedPagination(feedID: feedID, ao3SeriesID: ao3SeriesID)
	}

}
