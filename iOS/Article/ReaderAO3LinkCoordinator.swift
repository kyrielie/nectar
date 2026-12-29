//
//  ReaderAO3LinkCoordinator.swift
//  Nectar
//
//  Owns in-reader AO3 link tap interception, nectar-series: navigation,
//  nectar-ao3-fetch: update triggers, AO3 long-press context menus, direct
//  manual-shelf imports, and ephemeral series preview presentation.
//

import SwiftUI
import UIKit
import WebKit
import os
import Account
import AO3Kit
import Articles

@MainActor
protocol ReaderAO3LinkPresentationDelegate: AnyObject {
	var currentTimelineFeed: Feed? { get }
	func openExternalLink(_ url: URL)
	func selectArticleDirectly(_ articleID: String, account: Account) async
	func selectPreloadedArticle(_ article: Article, account: Account) async
	func openAO3SeriesTimeline(for entry: ArticleSeriesEntry, article: Article) async
	func presentSmartAdd(initialText: String, preferredManualShelf: Feed?)
	func presentViewController(_ viewController: UIViewController, animated: Bool)
	func presentShareSheet(for url: URL)
	func showBanner(message: String, style: NotificationBannerStyle, systemImage: String?)
}

extension ReaderAO3LinkPresentationDelegate {
	func selectPreloadedArticle(_ article: Article, account: Account) async {
		await selectArticleDirectly(article.articleID, account: account)
	}
}

@MainActor
final class ReaderAO3LinkCoordinator {

	nonisolated static let nectarSeriesScheme = "nectar-series"
	static let nectarAO3FetchScheme = "nectar-ao3-fetch"

	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.kyrielie.nectar", category: "ReaderAO3LinkCoordinator")

	struct ExistingAO3SeriesTarget {
		let entry: ArticleSeriesEntry
		let anchorArticle: Article
	}

	struct SeriesNavKey: Hashable {
		let ao3SeriesID: String
		let direction: AO3SeriesNavigator.Direction
	}

	enum SeriesNavState: Equatable {
		case inFlight
		case failed(String)
	}

	struct ParsedNectarSeriesLink: Equatable {
		let ao3SeriesID: String
		let direction: AO3SeriesNavigator.Direction
		let workURL: String?
	}

	private struct UpdateNectarSeriesLinkOptions: Encodable {
		let seriesKey: String
		let label: String
		let disabled: Bool
	}

	private let jsBridge: ReaderJSBridge
	private let currentArticle: () -> Article?
	private let tapBehaviorProvider: () -> AO3WorkLinkTapBehavior

	weak var presentationDelegate: ReaderAO3LinkPresentationDelegate?

	private(set) var seriesNavState: [SeriesNavKey: SeriesNavState] = [:]

	init(
		jsBridge: ReaderJSBridge,
		currentArticle: @escaping () -> Article?,
		tapBehaviorProvider: @escaping () -> AO3WorkLinkTapBehavior = { AppDefaults.shared.ao3WorkLinkTapBehavior }
	) {
		self.jsBridge = jsBridge
		self.currentArticle = currentArticle
		self.tapBehaviorProvider = tapBehaviorProvider
	}

	func resetSeriesNavState() {
		seriesNavState.removeAll()
	}

	func beginSeriesNav(for key: SeriesNavKey) -> Bool {
		if case .inFlight = seriesNavState[key] {
			return false
		}
		seriesNavState[key] = .inFlight
		updateNectarSeriesLinkUI(key: key, disabled: true)
		return true
	}

	func completeSeriesNav(for key: SeriesNavKey, errorMessage: String? = nil) {
		if let errorMessage {
			seriesNavState[key] = .failed(errorMessage)
		} else {
			seriesNavState[key] = nil
		}
		updateNectarSeriesLinkUI(key: key, disabled: false)
	}

	nonisolated static func parseNectarSeriesURL(_ url: URL) -> ParsedNectarSeriesLink? {
		guard url.scheme == nectarSeriesScheme,
			  let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
			return nil
		}
		let directionString = components.path
		let queryItems = components.queryItems ?? []
		guard let ao3ID = queryItems.first(where: { $0.name == "ao3id" })?.value, !ao3ID.isEmpty else {
			return nil
		}
		let workURL = queryItems.first(where: { $0.name == "workurl" })?.value

		let direction: AO3SeriesNavigator.Direction
		switch directionString {
		case "first":
			direction = .first
		case "previous":
			direction = .previous
		case "next":
			direction = .next
		default:
			return nil
		}

		if direction != .first, workURL == nil {
			return nil
		}

		return ParsedNectarSeriesLink(ao3SeriesID: ao3ID, direction: direction, workURL: workURL)
	}

	var currentManualShelfForLinkImport: Feed? {
		guard let feed = presentationDelegate?.currentTimelineFeed, feed.isManualImportShelf else {
			return nil
		}
		return feed
	}

	var activeAccountForLinkImport: Account? {
		currentManualShelfForLinkImport?.account
			?? currentArticle()?.account
			?? AccountManager.shared.sortedActiveAccounts.first
	}

	// MARK: - Custom Schemes

	func handleNectarAO3Fetch() {
		guard let article = currentArticle() else { return }
		let startResult = AO3ChapterFetcher.shared.checkForUpdatesWithResult(for: article)
		if let message = AO3UpdateCheckMessaging.message(for: startResult) {
			presentationDelegate?.showBanner(message: message, style: .error, systemImage: nil)
		} else if startResult == .started {
			presentationDelegate?.showBanner(
				message: NSLocalizedString("Checking for updates...", comment: "AO3 update check started banner"),
				style: .info,
				systemImage: "arrow.clockwise.circle.fill"
			)
		}
	}

	func handleNectarSeriesLink(_ url: URL) {
		guard let article = currentArticle(), let account = article.account else { return }
		guard let parsed = Self.parseNectarSeriesURL(url) else {
			Self.logger.debug("handleNectarSeriesLink: unrecognized or incomplete nectar-series URL \(url.absoluteString, privacy: .public)")
			return
		}

		let key = SeriesNavKey(ao3SeriesID: parsed.ao3SeriesID, direction: parsed.direction)
		guard beginSeriesNav(for: key) else {
			Self.logger.debug("handleNectarSeriesLink: ignored, already in flight for ao3ID=\(parsed.ao3SeriesID, privacy: .public)")
			return
		}

		var targetIndex: Int?
		if parsed.direction != .first, let matchingEntry = article.series?.first(where: { $0.ao3ID == parsed.ao3SeriesID }) {
			targetIndex = parsed.direction == .previous ? matchingEntry.index - 1 : matchingEntry.index + 1
		}

		Task { @MainActor [weak self] in
			let result = await AO3SeriesNavigator.openSeriesWorkArticle(
				ao3SeriesID: parsed.ao3SeriesID,
				direction: parsed.direction,
				targetWorkURL: parsed.workURL,
				targetIndex: targetIndex,
				existingArticle: article,
				account: account
			)

			guard let self, self.currentArticle()?.articleID == article.articleID else { return }

			switch result {
			case .success(let target):
				Self.logger.debug("handleNectarSeriesLink: openSeriesWork succeeded, newArticleID=\(target.articleID, privacy: .public)")
				self.completeSeriesNav(for: key)
				if let preloaded = target.preloadedArticle, preloaded.articleID == target.articleID {
					await self.presentationDelegate?.selectPreloadedArticle(preloaded, account: account)
				} else {
					await self.presentationDelegate?.selectArticleDirectly(target.articleID, account: account)
				}
			case .failure(let error):
				self.completeSeriesNav(for: key, errorMessage: error.displayMessage)
				self.presentationDelegate?.showBanner(message: error.displayMessage, style: .error, systemImage: nil)
				UIAccessibility.post(notification: .announcement, argument: error.displayMessage)
				Self.logger.debug("nectar-series link navigation failed: \(error.displayMessage, privacy: .public)")
			}
		}
	}

	private func seriesNavLabel(for direction: AO3SeriesNavigator.Direction) -> String {
		switch direction {
		case .first: return NSLocalizedString("First", comment: "Inline series navigation link")
		case .previous: return NSLocalizedString("Previous", comment: "Inline series navigation link")
		case .next: return NSLocalizedString("Next", comment: "Inline series navigation link")
		}
	}

	private func updateNectarSeriesLinkUI(key: SeriesNavKey, disabled: Bool) {
		let directionString: String
		switch key.direction {
		case .first: directionString = "first"
		case .previous: directionString = "previous"
		case .next: directionString = "next"
		}
		let options = UpdateNectarSeriesLinkOptions(
			seriesKey: "\(key.ao3SeriesID)|\(directionString)",
			label: seriesNavLabel(for: key.direction),
			disabled: disabled
		)
		guard let json = try? JSONEncoder().encode(options) else { return }
		let encoded = json.base64EncodedString()
		jsBridge.evaluate("updateNectarSeriesLink(\"\(encoded)\");")
	}

	// MARK: - HTTP AO3 Link Interception

	func existingArticle(for link: AO3ArticleImportableLink) async -> Article? {
		guard case .work(let workID, _) = link,
			  let bookKey = AO3Link.workBookKey(forWorkID: workID),
			  let account = activeAccountForLinkImport else {
			return nil
		}
		let matches = await account.fetchArticlesAsync(bookKeys: [bookKey], includeContent: true)
		let preferredFeedID = presentationDelegate?.currentTimelineFeed?.feedID ?? currentArticle()?.feedID
		return AO3ArticleLinkImportPolicy.preferredExistingArticle(from: matches, preferredFeedID: preferredFeedID)
	}

	func existingSeriesTarget(forSeriesID seriesID: String) async -> ExistingAO3SeriesTarget? {
		guard let account = activeAccountForLinkImport else {
			return nil
		}
		let matches = await account.fetchArticlesAsync(ao3SeriesID: seriesID)
		let preferredFeedID = presentationDelegate?.currentTimelineFeed?.feedID ?? currentArticle()?.feedID
		guard let anchor = AO3ArticleLinkImportPolicy.preferredExistingArticle(from: matches, preferredFeedID: preferredFeedID),
			  let entry = anchor.series?.first(where: { $0.ao3ID == seriesID }) else {
			return nil
		}
		return ExistingAO3SeriesTarget(entry: entry, anchorArticle: anchor)
	}

	func handleArticleHTTPLinkTap(_ url: URL) {
		let behavior = tapBehaviorProvider()
		let article = currentArticle()
		guard behavior != .openInBrowser,
			  let importableLink = AO3ArticleLinkImportPolicy.importableLink(for: url, currentArticle: article) else {
			presentationDelegate?.openExternalLink(url)
			return
		}

		let manualShelf = currentManualShelfForLinkImport

		if case .series = importableLink {
			let resolution = AO3ArticleLinkImportPolicy.tapResolution(
				for: url,
				currentArticle: article,
				behavior: behavior,
				isCurrentTimelineManualShelf: manualShelf != nil
			)
			applyTapResolution(resolution, originalURL: url, manualShelf: manualShelf, account: activeAccountForLinkImport)
			return
		}

		let originatingArticleID = article?.articleID
		let originatingArticle = article
		let account = activeAccountForLinkImport

		Task { @MainActor [weak self] in
			guard let self else { return }
			let existing = await self.existingArticle(for: importableLink)
			guard self.currentArticle()?.articleID == originatingArticleID else { return }

			let resolution = AO3ArticleLinkImportPolicy.tapResolution(
				for: url,
				currentArticle: originatingArticle,
				behavior: behavior,
				isCurrentTimelineManualShelf: manualShelf != nil,
				existingWorkArticleID: existing?.articleID
			)
			self.applyTapResolution(resolution, originalURL: url, manualShelf: manualShelf, account: existing?.account ?? account, existingArticle: existing)
		}
	}

	private func applyTapResolution(
		_ resolution: AO3ArticleLinkResolution,
		originalURL: URL,
		manualShelf: Feed?,
		account: Account?,
		existingArticle: Article? = nil
	) {
		switch resolution {
		case .openInBrowser:
			presentationDelegate?.openExternalLink(originalURL)
		case .openExistingWork(let articleID):
			openExistingWorkInNectar(articleID: articleID, account: account, preloadedArticle: existingArticle)
		case .openAddLinks(let link):
			openSmartAddSheet(for: link)
		case .importToCurrentManualShelf(let link):
			if let manualShelf {
				importAO3LinkDirectly(link, into: manualShelf)
			} else {
				openSmartAddSheet(for: link)
			}
		}
	}

	func openExistingWorkInNectar(articleID: String, account: Account?, preloadedArticle: Article? = nil) {
		guard let targetAccount = account ?? activeAccountForLinkImport else {
			return
		}
		Task { @MainActor [weak self] in
			if let preloadedArticle, preloadedArticle.articleID == articleID, preloadedArticle.isBodyLoaded {
				await self?.presentationDelegate?.selectPreloadedArticle(preloadedArticle, account: targetAccount)
			} else {
				await self?.presentationDelegate?.selectArticleDirectly(articleID, account: targetAccount)
			}
		}
	}

	func openSeriesTimelineInNectar(entry: ArticleSeriesEntry, anchorArticle: Article) {
		Task { @MainActor [weak self] in
			await self?.presentationDelegate?.openAO3SeriesTimeline(for: entry, article: anchorArticle)
		}
	}

	func presentEphemeralSeriesPreview(seriesID: String, seriesURL: URL) {
		let link = AO3ArticleImportableLink.series(id: seriesID, url: seriesURL)
		let manualShelf = currentManualShelfForLinkImport
		let account = activeAccountForLinkImport
		let viewModel = AO3SeriesPreviewViewModel(seriesID: seriesID, account: account)

		weak var weakHost: UIViewController?
		let sheet = AO3SeriesPreviewSheet(
			viewModel: viewModel,
			seriesURL: seriesURL,
			onOpenLocalWork: { [weak self] articleID, targetAccount in
				weakHost?.dismiss(animated: true) {
					self?.openExistingWorkInNectar(articleID: articleID, account: targetAccount)
				}
			},
			onOpenExternalURL: { [weak self] url in
				weakHost?.dismiss(animated: true) {
					self?.presentationDelegate?.openExternalLink(url)
				}
			},
			onImportSeries: { [weak self] in
				weakHost?.dismiss(animated: true) {
					guard let self else { return }
					if let manualShelf {
						self.importAO3LinkDirectly(link, into: manualShelf)
					} else {
						self.openSmartAddSheet(for: link)
					}
				}
			},
			onDismiss: {
				weakHost?.dismiss(animated: true)
			}
		)

		let hosting = UIHostingController(rootView: sheet)
		hosting.modalPresentationStyle = .pageSheet
		weakHost = hosting
		presentationDelegate?.presentViewController(hosting, animated: true)
	}

	func openSmartAddSheet(for link: AO3ArticleImportableLink) {
		presentationDelegate?.presentSmartAdd(
			initialText: link.canonicalURLString,
			preferredManualShelf: currentManualShelfForLinkImport
		)
	}

	func importAO3LinkDirectly(_ link: AO3ArticleImportableLink, into shelf: Feed) {
		guard let account = shelf.account ?? activeAccountForLinkImport else {
			return
		}
		let shelfName = shelf.nameForDisplay

		Task { @MainActor [weak self] in
			let result: Account.AO3BatchImportResult
			switch link {
			case .work(let id, _):
				let importedLink = AO3ImportedLink(permalink: link.canonicalURLString, ao3WorkID: id)
				result = await account.importAO3Items(
					workLinks: [importedLink],
					seriesIDs: [],
					destination: .existingShelf(shelf),
					fetchMetadataInBackground: true
				)
			case .series(let id, _):
				result = await account.importAO3Items(
					workLinks: [],
					seriesIDs: [id],
					destination: .existingShelf(shelf),
					expandSeries: true,
					fetchMetadataInBackground: true
				)
			}

			guard let self else { return }
			let banner = Self.directImportBannerMessage(for: link, result: result, shelfName: shelfName)
			if !banner.isError {
				var recordedWorkID: String?
				var recordedBookKey: String?
				var recordedTitle = link.canonicalURLString
				var recordedAuthor: String?
				if case .work(let id, _) = link,
				   let bookKey = AO3Link.workBookKey(forWorkID: id) {
					recordedBookKey = bookKey
					let matches = await account.fetchArticlesAsync(bookKeys: [bookKey])
					if let imported = AO3ArticleLinkImportPolicy.preferredExistingArticle(from: matches, preferredFeedID: shelf.feedID) {
						recordedWorkID = imported.articleID
						if let title = imported.title, !title.isEmpty {
							recordedTitle = title
						}
						let authorNames = imported.authors?.compactMap(\.name).filter { !$0.isEmpty }.sorted() ?? []
						if !authorNames.isEmpty {
							recordedAuthor = authorNames.joined(separator: ", ")
						}
					}
				}
				ActivityHistoryRecorder.recordImport(
					source: "ao3_link",
					workID: recordedWorkID,
					bookKey: recordedBookKey,
					title: recordedTitle,
					author: recordedAuthor
				)
			}
			self.presentationDelegate?.showBanner(
				message: banner.text,
				style: banner.isError ? .error : .success,
				systemImage: nil
			)
		}
	}

	// MARK: - Context Menus

	func makeAO3LinkContextMenu(
		for link: AO3ArticleImportableLink,
		existingArticle: Article? = nil,
		existingSeriesTarget: ExistingAO3SeriesTarget? = nil
	) -> UIMenu {
		var actions: [UIAction] = []

		if let existingArticle {
			actions.append(UIAction(
				title: NSLocalizedString("Open in Nectar", comment: "Context menu: open an already-imported AO3 work in Nectar"),
				image: UIImage(systemName: "book")
			) { [weak self] _ in
				self?.openExistingWorkInNectar(articleID: existingArticle.articleID, account: existingArticle.account)
			})
		}

		if let existingSeriesTarget {
			actions.append(UIAction(
				title: NSLocalizedString("View Series", comment: "Context menu: open ephemeral series timeline"),
				image: UIImage(systemName: "books.vertical")
			) { [weak self] _ in
				self?.openSeriesTimelineInNectar(entry: existingSeriesTarget.entry, anchorArticle: existingSeriesTarget.anchorArticle)
			})
		} else if case .series(let seriesID, let seriesURL) = link {
			actions.append(UIAction(
				title: NSLocalizedString("View Series", comment: "Context menu: open read-only ephemeral series preview"),
				image: UIImage(systemName: "books.vertical")
			) { [weak self] _ in
				self?.presentEphemeralSeriesPreview(seriesID: seriesID, seriesURL: seriesURL)
			})
		}

		if let manualShelf = currentManualShelfForLinkImport {
			let directTitle = String(
				format: NSLocalizedString("Import to %@", comment: "Context menu: import AO3 link directly to current manual shelf"),
				manualShelf.nameForDisplay
			)
			actions.append(UIAction(title: directTitle, image: UIImage(systemName: "square.and.arrow.down")) { [weak self] _ in
				self?.importAO3LinkDirectly(link, into: manualShelf)
			})
			actions.append(UIAction(
				title: NSLocalizedString("Add Links…", comment: "Context menu: open Add Links sheet prefilled with AO3 link"),
				image: UIImage(systemName: "plus.circle")
			) { [weak self] _ in
				self?.openSmartAddSheet(for: link)
			})
		} else {
			let importTitle: String
			switch link {
			case .work:
				importTitle = NSLocalizedString("Import Work…", comment: "Context menu: open Add Links sheet for an AO3 work")
			case .series:
				importTitle = NSLocalizedString("Import Series…", comment: "Context menu: open Add Links sheet for an AO3 series")
			}
			actions.append(UIAction(title: importTitle, image: UIImage(systemName: "square.and.arrow.down")) { [weak self] _ in
				self?.openSmartAddSheet(for: link)
			})
		}

		let urlActions: [UIAction] = [
			UIAction(
				title: NSLocalizedString("Open on AO3", comment: "Context menu: open AO3 link in browser"),
				image: Assets.Images.safari
			) { [weak self] _ in
				self?.presentationDelegate?.openExternalLink(link.originalURL)
			},
			UIAction(
				title: NSLocalizedString("Copy Link", comment: "Context menu: copy link URL"),
				image: UIImage(systemName: "doc.on.doc")
			) { _ in
				UIPasteboard.general.string = link.originalURL.absoluteString
				Haptics.notification(.success)
			},
			UIAction(
				title: NSLocalizedString("Share…", comment: "Context menu: share link URL"),
				image: UIImage(systemName: "square.and.arrow.up")
			) { [weak self] _ in
				self?.presentationDelegate?.presentShareSheet(for: link.originalURL)
			}
		]

		let groups: [UIMenuElement] = [
			UIMenu(title: "", options: .displayInline, children: actions),
			UIMenu(title: "", options: .displayInline, children: urlActions)
		]
		return UIMenu(title: link.canonicalURLString, children: groups)
	}

	func makeAO3MemberSeriesContextMenu(for entry: ArticleSeriesEntry, url: URL, anchorArticle: Article?) -> UIMenu {
		var groups: [UIMenuElement] = []
		if let anchorArticle {
			let viewAction = UIAction(
				title: NSLocalizedString("View Series", comment: "Context menu: open ephemeral series timeline"),
				image: UIImage(systemName: "books.vertical")
			) { [weak self] _ in
				self?.openSeriesTimelineInNectar(entry: entry, anchorArticle: anchorArticle)
			}
			groups.append(UIMenu(title: "", options: .displayInline, children: [viewAction]))
		}

		let urlActions: [UIAction] = [
			UIAction(
				title: NSLocalizedString("Open on AO3", comment: "Context menu: open AO3 link in browser"),
				image: Assets.Images.safari
			) { [weak self] _ in
				self?.presentationDelegate?.openExternalLink(url)
			},
			UIAction(
				title: NSLocalizedString("Copy Link", comment: "Context menu: copy link URL"),
				image: UIImage(systemName: "doc.on.doc")
			) { _ in
				UIPasteboard.general.string = url.absoluteString
				Haptics.notification(.success)
			},
			UIAction(
				title: NSLocalizedString("Share…", comment: "Context menu: share link URL"),
				image: UIImage(systemName: "square.and.arrow.up")
			) { [weak self] _ in
				self?.presentationDelegate?.presentShareSheet(for: url)
			}
		]
		groups.append(UIMenu(title: "", options: .displayInline, children: urlActions))
		let canonicalTitle = entry.ao3ID.flatMap { AO3Link.seriesURL(id: $0)?.absoluteString } ?? url.absoluteString
		return UIMenu(title: canonicalTitle, children: groups)
	}

	nonisolated static func directImportBannerMessage(
		for link: AO3ArticleImportableLink,
		result: Account.AO3BatchImportResult,
		shelfName: String
	) -> (text: String, isError: Bool) {
		if result.failure != nil && result.newWorkCount == 0 && result.importedSeriesCount == 0 {
			return (
				NSLocalizedString("Couldn't import link right now.", comment: "Reader banner when direct AO3 link import fails"),
				true
			)
		}

		switch link {
		case .work:
			if result.newWorkCount > 0 {
				let format = NSLocalizedString("Imported to %@", comment: "Reader banner when an AO3 work is imported to a shelf")
				return (String(format: format, shelfName), false)
			}
			let format = NSLocalizedString("Already in %@", comment: "Reader banner when an AO3 work is already in the target shelf")
			return (String(format: format, shelfName), false)

		case .series:
			if result.newWorkCount == 1 {
				let format = NSLocalizedString("Imported 1 work to %@", comment: "Reader banner when 1 work from an AO3 series is imported")
				return (String(format: format, shelfName), false)
			}
			if result.newWorkCount > 1 {
				let format = NSLocalizedString("Imported %d works to %@", comment: "Reader banner when multiple works from an AO3 series are imported")
				return (String(format: format, result.newWorkCount, shelfName), false)
			}
			if result.existingWorkCount > 0 {
				let format = NSLocalizedString("Series works already in %@", comment: "Reader banner when all works from an AO3 series are already in the shelf")
				return (String(format: format, shelfName), false)
			}
			let format = NSLocalizedString("Imported series to %@", comment: "Reader banner fallback when an AO3 series is imported")
			return (String(format: format, shelfName), false)
		}
	}
}
