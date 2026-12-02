//
//  AO3ChapterNotification.swift
//  Account
//
//  Created for the Nectar fork's AO3 direct-reading support, Workstream 2.
//

import Foundation

public extension Notification.Name {

	/// Posted when AO3ChapterFetcher begins a fetch (automatic or manual) for
	/// an article. Posted on the main thread so reader views showing a stub
	/// can immediately reflect the active fetch state.
	nonisolated static let ao3ChapterFetchDidStart = Notification.Name("ao3ChapterFetchDidStart")

	/// Posted when AO3ChapterFetcher successfully persists newly fetched
	/// chapter content for an article. Posted on the main thread. Mirrors
	/// HTMLMetadata's `.htmlMetadataAvailable` notification pattern.
	nonisolated static let ao3ChapterFetchDidComplete = Notification.Name("ao3ChapterFetchDidComplete")

	/// Posted when a chapter fetch for an article ends without persisting
	/// new content -- any of the `AO3ChapterExtractionOutcome` failure
	/// cases, a bad HTTP response, or a pre-response network error.
	/// `AO3ChapterFetchUserInfoKey.message` carries a human-readable reason
	/// (also retrievable afterward via
	/// `AO3ChapterFetcher.lastFetchFailureMessage(forArticleID:)`), so a
	/// view showing the article can explain why full text isn't available
	/// instead of silently sitting on the feed-derived blurb forever.
	/// Posted on the main thread.
	nonisolated static let ao3ChapterFetchDidFail = Notification.Name("ao3ChapterFetchDidFail")

	/// Posted when an update check finishes (whether new content was fetched,
	/// the work was already up to date, an update was held for review, or the
	/// check failed). Carries `AO3ChapterFetchUserInfoKey.articleID`, `.outcome`,
	/// and `.isExplicit`. Does not reload the web view on up-to-date results.
	nonisolated static let ao3UpdateCheckDidFinish = Notification.Name("ao3UpdateCheckDidFinish")
}

public enum AO3UpdateCheckOutcome: Sendable, Equatable {
	case newChapters(added: Int)
	case upToDate(chapterCurrent: Int?, chapterTotal: Int?)
	case refreshed
	case heldForReview
	case failed(message: String, workMissing: Bool)
}

public enum AO3UpdateCheckStart: Sendable, Equatable {
	case started
	case throttled
	case inFlight
	case noWorkID
	case anthologyUnsupported
	case pendingUpdate
	case updatesDisabled
}

public struct AO3ChapterFetchUserInfoKey {

	public static let articleID = "articleID" // String value
	public static let message = "message" // String value, .ao3ChapterFetchDidFail only
	public static let outcome = "outcome" // AO3UpdateCheckOutcome, .ao3UpdateCheckDidFinish only
	public static let isExplicit = "isExplicit" // Bool, .ao3UpdateCheckDidFinish only
}
