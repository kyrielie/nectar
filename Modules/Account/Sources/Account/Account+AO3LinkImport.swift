//
//  Account+AO3LinkImport.swift
//  Account
//
//  One-time AO3 work and series import helpers on Account.
//

import Foundation
import Articles
import AO3Kit
import RSCore
import RSParser

extension Account {

	public enum AO3LinkImportDestination: Equatable {
		/// The long-standing default: the single shared, top-level
		/// "Imported Links" feed, reused across every import regardless
		/// of when it happened. Unchanged behavior from before this
		/// destination picker existed.
		case sharedTopLevel

		/// Create (or reuse, if a folder with this exact name already
		/// exists at the account's top level) a folder, then import into
		/// a feed inside it. `name` is the mockup's editable, date-
		/// prefilled folder name.
		case newFolder(name: String)

		/// An already-existing folder (or, in principle, an account's
		/// own top level) picked via `FolderPickerView`.
		case existingContainer(Container)

		/// An existing manual shelf (`isManualImportShelf == true`).
		case existingShelf(Feed)

		/// Create (or reuse same-name manual shelf in `container`) a new manual shelf.
		case newShelf(name: String, container: Container, customIcon: CustomIcon? = nil)

		public static func == (lhs: AO3LinkImportDestination, rhs: AO3LinkImportDestination) -> Bool {
			switch (lhs, rhs) {
			case (.sharedTopLevel, .sharedTopLevel):
				return true
			case (.newFolder(let lhsName), .newFolder(let rhsName)):
				return lhsName == rhsName
			case (.existingContainer(let lhsContainer), .existingContainer(let rhsContainer)):
				return lhsContainer === rhsContainer
			case (.existingShelf(let lhsFeed), .existingShelf(let rhsFeed)):
				return lhsFeed === rhsFeed
			case (.newShelf(let lhsName, let lhsContainer, let lhsIcon), .newShelf(let rhsName, let rhsContainer, let rhsIcon)):
				return lhsName == rhsName && lhsContainer === rhsContainer && lhsIcon == rhsIcon
			default:
				return false
			}
		}
	}

	/// What an AO3 link-list import found and did -- see `importAO3Links(_:destination:)`.
	public struct AO3LinkImportResult {
		/// Distinct AO3 work links recognized in the pasted text. 0 means the text
		/// held nothing importable.
		public let recognizedCount: Int

		/// Links that were not already present, i.e. actually added. Always
		/// `<= recognizedCount`; the difference was imported previously.
		public let newCount: Int

		/// The "Imported Links" feed the links landed in, so callers can navigate to
		/// it. `nil` only when `recognizedCount == 0`.
		public let feed: Feed?
	}

	public struct AO3BatchImportResult {
		public let feed: Feed?
		public let recognizedWorkCount: Int
		public let newWorkCount: Int
		public let existingWorkCount: Int
		public let importedSeriesCount: Int
		public let truncatedSeriesCount: Int
		public let failure: AO3FetchFailure?
		public let unprocessedSeriesIDs: [String]
		public let firstUnprocessedSeriesStartPage: Int
	}

	/// The `nectar-import:` scheme used for the one-time pasted-AO3-link-list
	/// import feed's synthetic URL -- see `importPastedAO3Links(_:destination:)`
	/// below and `LocalAccountRefresher.feedShouldBeSkippedForDisallowedHostReasons`,
	/// which permanently excludes this scheme from every refresh pass. Unlike
	/// every other feed in this codebase, this feed has no real server to
	/// fetch from -- its articles are written directly via `updateAsync`,
	/// never through `LocalAccountRefresher`/`DownloadSession`.
	static let importedLinksFeedURL = "nectar-import://pasted-ao3-links"

	/// The `.sharedTopLevel` destination keeps the original constant URL
	/// unchanged, so existing installs' already-imported articles/statuses
	/// stay attached to the same feed identity they always had. A folder
	/// destination gets its own URL keyed by the folder's `pathNames`, so
	/// re-importing into the *same* folder reuses that folder's own feed
	/// rather than creating a duplicate each time.
	private static func importedLinksFeedURL(inContainer container: Container) -> String {
		guard let folder = container as? Folder else {
			return importedLinksFeedURL
		}
		return "\(importedLinksFeedURL)/\(folder.pathNames.joined(separator: "/"))"
	}

	private func resolveManualImportFeed(for destination: AO3LinkImportDestination) -> Feed {
		switch destination {
		case .sharedTopLevel:
			let feedURL = Self.importedLinksFeedURL(inContainer: self)
			if let existing = existingFeed(withURL: feedURL) {
				return existing
			}
			let feed = createFeed(with: NSLocalizedString("Imported Links", comment: "Pasted AO3 link-list import feed name"), url: feedURL, feedID: feedURL, homePageURL: nil)
			feed.timelineSortFieldRawValue = 9
			feed.timelineSortDirectionRawValue = ComparisonResult.orderedDescending.rawValue
			addFeedToTreeAtTopLevel(feed)
			return feed

		case .newFolder(let name):
			let container: Container = ensureFolder(with: name) ?? self
			let feedURL = Self.importedLinksFeedURL(inContainer: container)
			if let existing = container.existingFeed(withURL: feedURL) {
				return existing
			}
			let feed = createFeed(with: NSLocalizedString("Imported Links", comment: "Pasted AO3 link-list import feed name"), url: feedURL, feedID: feedURL, homePageURL: nil)
			feed.timelineSortFieldRawValue = 9
			feed.timelineSortDirectionRawValue = ComparisonResult.orderedDescending.rawValue
			container.addFeedToTreeAtTopLevel(feed)
			return feed

		case .existingContainer(let existingContainer):
			let feedURL = Self.importedLinksFeedURL(inContainer: existingContainer)
			if let existing = existingContainer.existingFeed(withURL: feedURL) {
				return existing
			}
			let feed = createFeed(with: NSLocalizedString("Imported Links", comment: "Pasted AO3 link-list import feed name"), url: feedURL, feedID: feedURL, homePageURL: nil)
			feed.timelineSortFieldRawValue = 9
			feed.timelineSortDirectionRawValue = ComparisonResult.orderedDescending.rawValue
			existingContainer.addFeedToTreeAtTopLevel(feed)
			return feed

		case .existingShelf(let existing):
			return existing

		case .newShelf(let name, let container, let customIcon):
			let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
			let resolvedName = trimmed.isEmpty ? NSLocalizedString("Imported Links", comment: "Pasted AO3 link-list import feed name") : trimmed
			if let existing = container.topLevelFeeds.first(where: {
				$0.isManualImportShelf && $0.nameForDisplay.caseInsensitiveCompare(resolvedName) == .orderedSame
			}) {
				return existing
			}
			let feedURL = Self.makeManualImportShelfURL()
			let feed = createFeed(with: resolvedName, url: feedURL, feedID: feedURL, homePageURL: nil)
			feed.customIcon = customIcon
			feed.timelineSortFieldRawValue = 9
			feed.timelineSortDirectionRawValue = ComparisonResult.orderedDescending.rawValue
			container.addFeedToTreeAtTopLevel(feed)
			return feed
		}
	}

	/// Scans `pastedText` for AO3 work links (known-host allowlist, work id
	/// via `AO3Link.workID(fromPermalink:)`, deduped within the paste) and
	/// adds each as a bare-link article under a feed at `destination`.
	public func importAO3Links(_ pastedText: String, destination: AO3LinkImportDestination = .sharedTopLevel) async -> AO3LinkImportResult {
		let links = AO3LinkListImporter.importedLinks(fromPastedText: pastedText)
		guard !links.isEmpty else {
			return AO3LinkImportResult(recognizedCount: 0, newCount: 0, feed: nil)
		}
		let result = await importAO3Items(workLinks: links, seriesIDs: [], destination: destination, fetchMetadataInBackground: true)
		return AO3LinkImportResult(recognizedCount: result.recognizedWorkCount, newCount: result.newWorkCount, feed: result.feed)
	}

	/// Imports AO3 work links and series links into `destination`, deduplicating
	/// background metadata fetches against works already accepted by `AO3PrefetchQueue`.
	public func importAO3Items(
		workLinks: [AO3ImportedLink],
		seriesIDs: [String],
		resolvedWorkMetadata: [String: AO3LightweightMetadata] = [:],
		destination: AO3LinkImportDestination = .sharedTopLevel,
		expandSeries: Bool? = nil,
		fetchMetadataInBackground: Bool = true,
		firstSeriesStartPage: Int = 1,
		onSeriesProcessed: (@MainActor (_ processed: Int, _ total: Int) -> Void)? = nil
	) async -> AO3BatchImportResult {
		guard !workLinks.isEmpty || !seriesIDs.isEmpty else {
			return AO3BatchImportResult(feed: nil, recognizedWorkCount: 0, newWorkCount: 0, existingWorkCount: 0, importedSeriesCount: 0, truncatedSeriesCount: 0, failure: nil, unprocessedSeriesIDs: [], firstUnprocessedSeriesStartPage: 1)
		}

		let feed = resolveManualImportFeed(for: destination)
		var newWorkCount = 0
		var existingWorkCount = 0
		var importedSeriesCount = 0
		var truncatedSeriesCount = 0
		var firstFailure: AO3FetchFailure?

		if !workLinks.isEmpty {
			let incomingBookKeys = Set(workLinks.map { "ao3-work:\($0.ao3WorkID)" })
			let existingArticles = await fetchArticlesAsync(bookKeys: incomingBookKeys)
			var existingByBookKey: [String: Article] = [:]
			for article in existingArticles {
				if existingByBookKey[article.bookKey] == nil {
					existingByBookKey[article.bookKey] = article
				}
			}

			let parsedItems = Set(workLinks.map { link in
				let bookKey = "ao3-work:\(link.ao3WorkID)"
				let placeholderTitle = String(format: NSLocalizedString("AO3 Work %@", comment: "Imported-link placeholder title, before the work is opened and its real title fetched"), link.ao3WorkID)
				let existing = existingByBookKey[bookKey]
				let canApplyResolvedMetadata = existing == nil
					|| (existing?.contentHTML == nil && (existing?.title == nil || existing?.title == placeholderTitle))
				if canApplyResolvedMetadata, let metadata = resolvedWorkMetadata[link.ao3WorkID] {
					return AO3ImportedWorkParsedItem.build(
						workID: link.ao3WorkID,
						metadata: metadata,
						existing: existing,
						syncServiceID: existing?.articleID,
						uniqueID: existing?.uniqueID ?? link.ao3WorkID,
						feedURL: feed.url,
						url: link.permalink,
						externalURL: existing?.rawExternalLink,
						fallbackTitle: placeholderTitle
					)
				}
				let resolvedTitle = existingByBookKey[bookKey]?.title ?? placeholderTitle
				return ParsedItem(syncServiceID: nil,
				                  uniqueID: link.ao3WorkID,
				                  feedURL: feed.url,
				                  url: link.permalink,
				                  externalURL: nil,
				                  title: resolvedTitle,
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
				                  ao3WorkID: link.ao3WorkID)
			})

			let articleChanges = await updateAsync(feedID: feed.feedID, parsedItems: parsedItems, deleteOlder: false)
			let addedDirect = articleChanges.new?.count ?? 0
			newWorkCount += addedDirect
			existingWorkCount += max(0, workLinks.count - addedDirect)

			var acceptedByPrefetch = Set<String>()
			if let newArticles = articleChanges.new, !newArticles.isEmpty {
				acceptedByPrefetch = await enqueueAO3PrefetchIfEnabledAsync(for: newArticles)
			}
			if fetchMetadataInBackground, !Platform.isRunningUnitTests {
				let metadataWorkIDs = workLinks.map(\.ao3WorkID).filter { workID in
					let bookKey = "ao3-work:\(workID)"
					if acceptedByPrefetch.contains(bookKey) {
						return false
					}
					guard let existing = existingByBookKey[bookKey] else {
						return true
					}
					let placeholderTitle = String(format: NSLocalizedString("AO3 Work %@", comment: "Imported-link placeholder title, before the work is opened and its real title fetched"), workID)
					return existing.title == nil || existing.title == placeholderTitle
				}
				if !metadataWorkIDs.isEmpty {
					await AO3ImportMetadataQueue.shared.enqueue(workIDs: metadataWorkIDs, accountID: accountID, feedID: feed.feedID)
				}
			}
		}

		var unprocessedSeriesIDs: [String] = []
		var firstUnprocessedSeriesStartPage = 1
		if !seriesIDs.isEmpty {
			let shouldExpand = expandSeries ?? fetchMetadataInBackground
			if shouldExpand {
				for (index, seriesID) in seriesIDs.enumerated() {
					let startPage = (index == 0) ? max(1, firstSeriesStartPage) : 1
					let seriesResult = await AO3SeriesNavigator.importSeriesOneTime(ao3SeriesID: seriesID, feedID: feed.feedID, account: self, startPage: startPage, maxPages: 3)
					newWorkCount += seriesResult.newWorkCount
					existingWorkCount += seriesResult.existingWorkCount
					if seriesResult.newWorkCount > 0 || seriesResult.existingWorkCount > 0 {
						importedSeriesCount += 1
					}
					if seriesResult.truncatedAtPageLimit {
						truncatedSeriesCount += 1
					}
					if let failure = seriesResult.failure {
						firstFailure = firstFailure ?? failure
						if case .rateLimited = failure {
							unprocessedSeriesIDs = Array(seriesIDs[index...])
							firstUnprocessedSeriesStartPage = seriesResult.nextUnfetchedPage ?? startPage
							break
						}
					}
					onSeriesProcessed?(index + 1, seriesIDs.count)
				}
			} else {
				let placeholders = Set(seriesIDs.compactMap { seriesID -> ParsedItem? in
					guard let seriesURL = AO3Link.seriesURL(id: seriesID)?.absoluteString else { return nil }
					return ParsedItem(
						syncServiceID: nil,
						uniqueID: "series-placeholder-\(seriesID)",
						feedURL: feed.url,
						url: seriesURL,
						externalURL: nil,
						title: String(format: NSLocalizedString("AO3 Series %@", comment: "Unfetched series placeholder title"), seriesID),
						language: nil,
						contentHTML: nil,
						contentText: nil,
						markdown: nil,
						summary: NSLocalizedString("Tap to load works in this series from AO3.", comment: "Unfetched series placeholder summary"),
						imageURL: nil,
						bannerImageURL: nil,
						datePublished: nil,
						dateModified: nil,
						authors: nil,
						tags: nil,
						attachments: nil,
						series: [ParsedSeriesEntry(name: "AO3 Series \(seriesID)", index: 0, ao3ID: seriesID)],
						ao3WorkID: nil,
						ao3SeriesID: nil
					)
				})
				if !placeholders.isEmpty {
					let changes = await updateAsync(feedID: feed.feedID, parsedItems: placeholders, deleteOlder: false)
					importedSeriesCount += changes.new?.count ?? placeholders.count
				}
			}
		}

		return AO3BatchImportResult(
			feed: feed,
			recognizedWorkCount: workLinks.count,
			newWorkCount: newWorkCount,
			existingWorkCount: existingWorkCount,
			importedSeriesCount: importedSeriesCount,
			truncatedSeriesCount: truncatedSeriesCount,
			failure: firstFailure,
			unprocessedSeriesIDs: unprocessedSeriesIDs,
			firstUnprocessedSeriesStartPage: firstUnprocessedSeriesStartPage
		)
	}
}
