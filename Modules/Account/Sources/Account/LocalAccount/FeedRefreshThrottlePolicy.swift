//
//  FeedRefreshThrottlePolicy.swift
//  Account
//
//  Per-feed refresh throttling, host blocklist, and error classification helpers
//  for LocalAccountRefresher.
//

import Foundation
import AO3Kit
import RSWeb

// MARK: - Private

extension LocalAccountRefresher {

	/// These hosts will never return a feed.
	///
	/// People may still have feeds pointing to Twitter due to our prior
	/// use of the Twitter API. (Which Twitter took away.)
	private static let badHosts = ["twitter.com", "www.twitter.com", "x.com", "www.x.com"]

	/// Returns whether this feed should be skipped and the reason if so.
	///
	/// Most Nectar feeds are routes on the user's own local Ambrosia server
	/// (this fork restricts account creation to `.onMyMac`), which is why
	/// there is deliberately no general minimum-time-between-checks /
	/// Cache-Control throttle here of the kind upstream NetNewsWire applies
	/// to every feed host: refreshing on demand (pull-to-refresh, or right
	/// after a re-scan on the Mac) must always go through for those feeds.
	///
	/// AO3's public tag/user RSS and Atom feeds receive a 15-minute
	/// per-feed courtesy interval below. Ordinary Ambrosia feeds remain
	/// immediately refreshable.
	static func feedShouldBeSkipped(_ feed: Feed, _ redditURLToRefresh: String?, forceRefresh: Bool = false) -> (Bool, String?) {
		let (skipForDisallowedHost, disallowedHostReason) = feedShouldBeSkippedForDisallowedHostReasons(feed)
		if skipForDisallowedHost {
			return (true, disallowedHostReason)
		}
		if !forceRefresh {
			let (skipForAO3Search, ao3SearchReason) = feedShouldBeSkippedForAO3SearchResultsReasons(feed)
			if skipForAO3Search {
				return (true, ao3SearchReason)
			}
			let (skipForAO3NativeFeed, ao3NativeFeedReason) = feedShouldBeSkippedForAO3NativeFeedReasons(feed)
			if skipForAO3NativeFeed {
				return (true, ao3NativeFeedReason)
			}
		}
		let (skipForReddit, redditReason) = feedShouldBeSkippedForRedditReasons(feed, redditURLToRefresh)
		if skipForReddit {
			return (true, redditReason)
		}
		return (false, nil)
	}

	/// AO3 listing feeds (search/tag results, author works, bookmarks,
	/// marked-for-later, subscriptions, collections, series -- see
	/// `AO3Link.isListingFeed(_:)`) are a deliberate, permanent exception to
	/// this file's stated "no minimum time between checks" design (see this
	/// function's siblings below, and the `nectar-import://` scheme's
	/// permanent exclusion in feedShouldBeSkippedForDisallowedHostReasons,
	/// which this cross-references). A normal scheduled/background/
	/// pull-to-refresh pass never re-fetches an AO3 listing feed's page 1 --
	/// only the one-off add-time fetch (lastCheckDate == nil) and the
	/// explicit "load more" / future "check for new results" paths
	/// (AO3SearchResultsPaginator) touch it after that.
	private static func feedShouldBeSkippedForAO3SearchResultsReasons(_ feed: Feed) -> (Bool, String?) {
		guard let url = url(for: feed), AO3Link.isListingFeed(url), !AO3Link.isNativeRSSOrAtomFeed(url) else {
			return (false, nil)
		}
		guard feed.lastCheckDate != nil else {
			return (false, nil) // first fetch (add-time) always goes through
		}
		return (true, "Skipped — AO3 listing pages only refresh when added, checked manually, or paginated")
	}

	static let minimumAO3NativeFeedRefreshInterval: TimeInterval = 15 * 60

	static func shouldThrottleAO3NativeFeed(lastCheckDate: Date?, now: Date) -> Bool {
		guard let lastCheckDate else {
			return false
		}
		return now.timeIntervalSince(lastCheckDate) < minimumAO3NativeFeedRefreshInterval
	}

	private static func feedShouldBeSkippedForAO3NativeFeedReasons(_ feed: Feed) -> (Bool, String?) {
		guard let url = url(for: feed), AO3Link.isNativeRSSOrAtomFeed(url),
			  shouldThrottleAO3NativeFeed(lastCheckDate: feed.lastCheckDate, now: Date()) else {
			return (false, nil)
		}
		return (true, "Skipped — AO3 RSS/Atom feeds are checked no more than once every 15 minutes")
	}

	/// Reddit rate-limits to one feed per minute, so we
	/// refresh the least recently checked one.
	static func redditURLToRefresh(in feeds: Set<Feed>) -> String? {
		let redditFeeds = feeds.filter { SpecialCase.urlStringMatchesDomain($0.url, [SpecialCase.redditHostName]) }
		let winner = redditFeeds.min { ($0.lastCheckDate ?? .distantPast) < ($1.lastCheckDate ?? .distantPast) }
		return winner?.url
	}

	private static func feedShouldBeSkippedForRedditReasons(_ feed: Feed, _ redditURLToRefresh: String?) -> (Bool, String?) {
		guard SpecialCase.urlStringMatchesDomain(feed.url, [SpecialCase.redditHostName]) else {
			return (false, nil)
		}
		if feed.url == redditURLToRefresh {
			return (false, nil)
		}
		var reason = "Skipped — Reddit allows only one feed per minute"
		if let redditURLToRefresh {
			reason += " — refreshing \(redditURLToRefresh) this time"
		}
		return (true, reason)
	}

	private static func feedShouldBeSkippedForDisallowedHostReasons(_ feed: Feed) -> (Bool, String?) {
		guard let url = url(for: feed) else {
			return (true, "Skipped — invalid URL")
		}

		// The pasted-AO3-link-list import feed (Account.importedLinksFeedURL)
		// has no real server behind it -- its articles are written directly
		// via updateAsync, never fetched. Permanently excluded here, not just
		// this-pass-skipped: unlike badHosts below, a later refresh attempt
		// would never succeed, so there's no reason to keep retrying it.
		if url.scheme?.lowercased() == "nectar-import" {
			return (true, "Skipped — one-time import, no server to refresh from")
		}

		guard let lowercaseHost = url.host()?.lowercased() else {
			return (true, "Skipped — no host")
		}

		for badHost in badHosts {
			if lowercaseHost == badHost {
				Self.logger.info("LocalAccountRefresher: Dropping request because it’s X/Twitter, which doesn’t provide feeds: \(feed.url)")
				return (true, "Skipped — host does not provide feeds")
			}
		}

		return (false, nil)
	}

	/// Resolves the URL actually fetched for `feed`. When the Ambrosia
	/// transfer-format preference is set to `.sqlite` and `feed.url` is a
	/// recognized Ambrosia JSON route (per `AmbrosiaFeedIdentity`), swaps the
	/// `.json` suffix for `.sqlite` -- applies uniformly to every
	/// Ambrosia-paired feed, no per-feed override. Note: this only
	/// affects which URL DownloadSession is asked to fetch; DownloadSession
	/// itself still treats the result as an ordinary feed request; the actual
	/// `.sqlite`-vs-`.json` handling (decompression, import) happens where
	/// callers act on the fetched feed URL for Ambrosia-identified accounts,
	/// not inside DownloadSession.
	static func url(for feed: Feed) -> URL? {
		guard let url = URL(string: feed.url) else {
			return nil
		}
		guard AmbrosiaTransferFormatPreference.current == .sqlite,
		      AmbrosiaFeedIdentity.collectionKey(for: feed.url) != nil,
		      var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
		      components.path.hasSuffix(".json") else {
			return url
		}
		components.path = String(components.path.dropLast(".json".count)) + ".sqlite"
		return components.url ?? url
	}

	/// Whether `error` represents a connection-level failure (couldn't reach the host
	/// at all) as opposed to the host responding with an HTTP-level error. Used to
	/// distinguish "your library's Mac is asleep/off" from an actual feed problem.
	static func isConnectionLevelError(_ error: NSError) -> Bool {
		guard error.domain == NSURLErrorDomain else {
			return false
		}
		let connectionLevelCodes: Set<Int> = [
			NSURLErrorTimedOut,
			NSURLErrorCannotFindHost,
			NSURLErrorCannotConnectToHost,
			NSURLErrorNetworkConnectionLost,
			NSURLErrorNotConnectedToInternet,
			NSURLErrorDNSLookupFailed
		]
		return connectionLevelCodes.contains(error.code)
	}

	/// Whether `error` is a plain `NSURLErrorCancelled` -- i.e. something (our own
	/// `suspend()`, or the system) cancelled the request rather than the request
	/// failing on its own. Cancellation is not a feed error: it means the feed
	/// simply wasn't fetched this pass and needs retrying, not that anything is
	/// wrong with it.
	static func isCancellationError(_ error: NSError) -> Bool {
		error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled
	}
}

// MARK: - Utility

extension Data {

	func isDefinitelyNotFeed() -> Bool {
		// We only detect a few image types for now. This should get fleshed-out at some later date.
		return self.isImage
	}
}
