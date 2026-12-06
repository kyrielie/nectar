//
//  SmartFeedArticleGrouping.swift
//  NetNewsWire
//
//  Tracks cross-feed shelf memberships for smart feeds (`SmartFeed`, `UnreadFeed`)
//  so the timeline can render a combined "In: Shelf A, Shelf B" label for works
//  that belong to more than one shelf.
//

import Articles

/// Tracks the most recent bookKey -> feedIDs grouping for a smart feed, so
/// the timeline can render a combined feed name for rows that came from more
/// than one feed. Owned by each smart-feed type (`SmartFeed`, `UnreadFeed`)
/// and refreshed every time articles are (re)fetched.
@MainActor final class SmartFeedBookKeyIndex {

	private(set) var feedIDsByBookKey = [String: Set<String>]()

	func update(_ feedIDsByBookKey: [String: Set<String>]) {
		self.feedIDsByBookKey = feedIDsByBookKey
	}

	func update(for articles: Set<Article>, membershipsByWorkID: [String: Set<String>]) {
		var byBookKey = [String: Set<String>]()
		for article in articles {
			if let feedIDs = membershipsByWorkID[article.articleID], !feedIDs.isEmpty {
				byBookKey[article.bookKey, default: []].formUnion(feedIDs)
			}
		}
		self.feedIDsByBookKey = byBookKey
	}

	/// The set of feedIDs a given bookKey appeared in as of the last fetch,
	/// or nil if that bookKey wasn't part of it (or nothing's been fetched
	/// yet). A single-element set means "not actually shared" -- callers
	/// should treat that the same as no combined name needed.
	func feedIDs(forBookKey bookKey: String) -> Set<String>? {
		feedIDsByBookKey[bookKey]
	}
}

/// Conformed to by smart-feed types that expose a `SmartFeedBookKeyIndex`, so
/// the timeline can look up combined feed membership without caring whether
/// it's looking at a `SmartFeed` or `UnreadFeed` instance.
@MainActor protocol SmartFeedArticleGroupProviding: AnyObject {
	var bookKeyIndex: SmartFeedBookKeyIndex { get }
}
