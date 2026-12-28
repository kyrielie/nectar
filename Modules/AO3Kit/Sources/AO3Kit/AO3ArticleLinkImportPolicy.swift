//
//  AO3ArticleLinkImportPolicy.swift
//  Nectar
//
//  Pure decision logic for intercepting AO3 work and series links inside the
//  article reader (both single-tap handling and long-press context menu).
//

import Foundation
import Articles

public enum AO3WorkLinkTapBehavior: String, CaseIterable, Identifiable, Sendable {
	case openAddLinks
	case importToShelf
	case openInBrowser

	public var id: String { rawValue }

	public var localizedTitle: String {
		switch self {
		case .openAddLinks:
			return NSLocalizedString("Open Add Links", comment: "AO3 work link tap behavior: open Add Links sheet")
		case .importToShelf:
			return NSLocalizedString("Import to Current Shelf", comment: "AO3 work link tap behavior: import directly into current manual shelf")
		case .openInBrowser:
			return NSLocalizedString("Open in Browser", comment: "AO3 work link tap behavior: open in browser")
		}
	}
}

public enum AO3ArticleImportableLink: Equatable, Sendable {
	case work(id: String, url: URL)
	case series(id: String, url: URL)

	/// Normalized AO3 URL string suitable for pre-filling Smart Add or importing.
	public var canonicalURLString: String {
		switch self {
		case .work(let id, let url):
			return AO3Link.workURL(id: id, fullWork: false, adultView: false)?.absoluteString ?? url.absoluteString
		case .series(let id, let url):
			return AO3Link.seriesURL(id: id)?.absoluteString ?? url.absoluteString
		}
	}

	public var originalURL: URL {
		switch self {
		case .work(_, let url), .series(_, let url):
			return url
		}
	}
}

public enum AO3ArticleContextMenuLink: Equatable, Sendable {
	case work(id: String, url: URL)
	case nonMemberSeries(id: String, url: URL)
	case memberSeries(entry: ArticleSeriesEntry, url: URL)

	public var canonicalURLString: String {
		switch self {
		case .work(let id, let url):
			return AO3Link.workURL(id: id, fullWork: false, adultView: false)?.absoluteString ?? url.absoluteString
		case .nonMemberSeries(let id, let url):
			return AO3Link.seriesURL(id: id)?.absoluteString ?? url.absoluteString
		case .memberSeries(let entry, let url):
			return entry.ao3ID.flatMap { AO3Link.seriesURL(id: $0)?.absoluteString } ?? url.absoluteString
		}
	}

	public var originalURL: URL {
		switch self {
		case .work(_, let url), .nonMemberSeries(_, let url), .memberSeries(_, let url):
			return url
		}
	}
}

public enum AO3ArticleLinkResolution: Equatable, Sendable {
	case openInBrowser
	case openExistingWork(articleID: String)
	case openAddLinks(AO3ArticleImportableLink)
	case importToCurrentManualShelf(AO3ArticleImportableLink)
}

public enum AO3ArticleLinkImportPolicy {

	/// Classifies `url` as an importable AO3 work or series link, excluding:
	/// - links to the same AO3 work currently open in the reader
	/// - links to a series that the currently open work already belongs to
	///   (those are already handled by inline series navigation)
	public nonisolated static func importableLink(
		for url: URL,
		currentArticleWorkID: String?,
		currentArticleSeriesIDs: Set<String>
	) -> AO3ArticleImportableLink? {
		if let workID = AO3Link.workID(from: url) {
			guard workID != currentArticleWorkID else {
				return nil
			}
			return .work(id: workID, url: url)
		}
		if let seriesID = AO3Link.seriesID(from: url) {
			guard !currentArticleSeriesIDs.contains(seriesID) else {
				return nil
			}
			return .series(id: seriesID, url: url)
		}
		return nil
	}

	/// Convenience helper extracting the current work ID and series IDs from an `Article`.
	public nonisolated static func importableLink(for url: URL, currentArticle: Article?) -> AO3ArticleImportableLink? {
		let currentWorkID = currentArticle.flatMap { AO3Link.workID(fromBookKey: $0.bookKey) }
		let currentSeriesIDs = Set(currentArticle?.series?.compactMap(\.ao3ID) ?? [])
		return importableLink(
			for: url,
			currentArticleWorkID: currentWorkID,
			currentArticleSeriesIDs: currentSeriesIDs
		)
	}

	/// Classifies `url` for the reader's long-press context menu. Unlike
	/// `importableLink(for:currentArticle:)`, preserves series links that the
	/// currently open work already belongs to as `.memberSeries` so long-pressing
	/// them offers "View Series" without falling back to WebKit's default menu.
	public nonisolated static func contextMenuLink(
		for url: URL,
		currentArticleWorkID: String?,
		currentArticleSeries: [ArticleSeriesEntry]
	) -> AO3ArticleContextMenuLink? {
		if let workID = AO3Link.workID(from: url) {
			guard workID != currentArticleWorkID else {
				return nil
			}
			return .work(id: workID, url: url)
		}
		if let seriesID = AO3Link.seriesID(from: url) {
			if let memberEntry = currentArticleSeries.first(where: { $0.ao3ID == seriesID }) {
				return .memberSeries(entry: memberEntry, url: url)
			}
			return .nonMemberSeries(id: seriesID, url: url)
		}
		return nil
	}

	/// Convenience helper extracting the current work ID and series entries from an `Article`.
	public nonisolated static func contextMenuLink(for url: URL, currentArticle: Article?) -> AO3ArticleContextMenuLink? {
		let currentWorkID = currentArticle.flatMap { AO3Link.workID(fromBookKey: $0.bookKey) }
		return contextMenuLink(
			for: url,
			currentArticleWorkID: currentWorkID,
			currentArticleSeries: currentArticle?.series ?? []
		)
	}

	/// Picks the best local `Article` when the same AO3 work exists in multiple
	/// shelves: prefers an article with downloaded `contentHTML` in
	/// `preferredFeedID`, then any article with `contentHTML`, then a stub in
	/// `preferredFeedID`, tie-breaking deterministically by `articleID`.
	public nonisolated static func preferredExistingArticle(
		from candidates: Set<Article>,
		preferredFeedID: String?
	) -> Article? {
		candidates.min { lhs, rhs in
			let lhsHasContent = lhs.hasContent
			let rhsHasContent = rhs.hasContent
			if lhsHasContent != rhsHasContent {
				return lhsHasContent
			}

			let lhsPreferredFeed = preferredFeedID != nil && lhs.feedID == preferredFeedID
			let rhsPreferredFeed = preferredFeedID != nil && rhs.feedID == preferredFeedID
			if lhsPreferredFeed != rhsPreferredFeed {
				return lhsPreferredFeed
			}

			return lhs.articleID < rhs.articleID
		}
	}

	/// Decides what should happen when a user taps `url` inside a work.
	/// When `behavior` is `.openAddLinks` or `.importToShelf` and the tapped
	/// AO3 work already exists in the local database (`existingWorkArticleID`),
	/// skips the import process and opens the existing work directly in Nectar.
	/// When `behavior == .importToShelf` for a new work/series and the current
	/// timeline is not a manual shelf, falls back to `.openAddLinks`.
	public nonisolated static func tapResolution(
		for url: URL,
		currentArticleWorkID: String?,
		currentArticleSeriesIDs: Set<String>,
		behavior: AO3WorkLinkTapBehavior,
		isCurrentTimelineManualShelf: Bool,
		existingWorkArticleID: String? = nil
	) -> AO3ArticleLinkResolution {
		guard let link = importableLink(
			for: url,
			currentArticleWorkID: currentArticleWorkID,
			currentArticleSeriesIDs: currentArticleSeriesIDs
		) else {
			return .openInBrowser
		}

		switch behavior {
		case .openInBrowser:
			return .openInBrowser
		case .openAddLinks:
			if case .work = link, let existingWorkArticleID {
				return .openExistingWork(articleID: existingWorkArticleID)
			}
			return .openAddLinks(link)
		case .importToShelf:
			if case .work = link, let existingWorkArticleID {
				return .openExistingWork(articleID: existingWorkArticleID)
			}
			return isCurrentTimelineManualShelf
				? .importToCurrentManualShelf(link)
				: .openAddLinks(link)
		}
	}

	/// Convenience overload taking an `Article?`.
	public nonisolated static func tapResolution(
		for url: URL,
		currentArticle: Article?,
		behavior: AO3WorkLinkTapBehavior,
		isCurrentTimelineManualShelf: Bool,
		existingWorkArticleID: String? = nil
	) -> AO3ArticleLinkResolution {
		let currentWorkID = currentArticle.flatMap { AO3Link.workID(fromBookKey: $0.bookKey) }
		let currentSeriesIDs = Set(currentArticle?.series?.compactMap(\.ao3ID) ?? [])
		return tapResolution(
			for: url,
			currentArticleWorkID: currentWorkID,
			currentArticleSeriesIDs: currentSeriesIDs,
			behavior: behavior,
			isCurrentTimelineManualShelf: isCurrentTimelineManualShelf,
			existingWorkArticleID: existingWorkArticleID
		)
	}
}
