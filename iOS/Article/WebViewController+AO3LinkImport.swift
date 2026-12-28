//
//  WebViewController+AO3LinkImport.swift
//  Nectar
//
//  In-reader AO3 work and series link tap interception, existing-work
//  "Open in Nectar" navigation, long-press context menu, and direct
//  manual-shelf import with floating banner feedback.
//

import SwiftUI
import UIKit
import WebKit
import Account
import AO3Kit
import Articles

extension WebViewController {

	var currentManualShelfForLinkImport: Feed? {
		guard let feed = coordinator?.timelineFeed as? Feed, feed.isManualImportShelf else {
			return nil
		}
		return feed
	}

	var activeAccountForLinkImport: Account? {
		currentManualShelfForLinkImport?.account
			?? article?.account
			?? AccountManager.shared.sortedActiveAccounts.first
	}

	/// Looks up an existing local `Article` matching an AO3 work link's
	/// `ao3-work:<id>` bookKey. Returns `nil` for series links or works not yet
	/// in the database.
	struct ExistingAO3SeriesTarget {
		let entry: ArticleSeriesEntry
		let anchorArticle: Article
	}

	func existingArticle(for link: AO3ArticleImportableLink) async -> Article? {
		guard case .work(let workID, _) = link,
			  let bookKey = AO3Link.workBookKey(forWorkID: workID),
			  let account = activeAccountForLinkImport else {
			return nil
		}
		let matches = await account.fetchArticlesAsync(bookKeys: [bookKey])
		let preferredFeedID = (coordinator?.timelineFeed as? Feed)?.feedID ?? article?.feedID
		return AO3ArticleLinkImportPolicy.preferredExistingArticle(from: matches, preferredFeedID: preferredFeedID)
	}

	/// Looks up an existing local series membership matching `seriesID` so
	/// long-pressing a non-member series link can offer "View Series" without
	/// polluting an unrelated feed with placeholder stubs.
	func existingSeriesTarget(forSeriesID seriesID: String) async -> ExistingAO3SeriesTarget? {
		guard let account = activeAccountForLinkImport else {
			return nil
		}
		let matches = await account.fetchArticlesAsync(ao3SeriesID: seriesID)
		let preferredFeedID = (coordinator?.timelineFeed as? Feed)?.feedID ?? article?.feedID
		guard let anchor = AO3ArticleLinkImportPolicy.preferredExistingArticle(from: matches, preferredFeedID: preferredFeedID),
			  let entry = anchor.series?.first(where: { $0.ao3ID == seriesID }) else {
			return nil
		}
		return ExistingAO3SeriesTarget(entry: entry, anchorArticle: anchor)
	}

	/// Handles tapped `http`/`https` links in the article body (both normal taps
	/// and `target="_blank"` navigations). Intercepts importable AO3 work and
	/// non-member series links according to `AppDefaults.shared.ao3WorkLinkTapBehavior`,
	/// opening already-imported AO3 works directly in Nectar when import mode is
	/// active, and falling through to `openExternalLink(_:)` otherwise.
	func handleArticleHTTPLinkTap(_ url: URL) {
		let behavior = AppDefaults.shared.ao3WorkLinkTapBehavior
		guard behavior != .openInBrowser,
			  let importableLink = AO3ArticleLinkImportPolicy.importableLink(for: url, currentArticle: article) else {
			openExternalLink(url)
			return
		}

		let manualShelf = currentManualShelfForLinkImport

		// Series links do not map to a single local article; resolve synchronously.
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
			guard self.article?.articleID == originatingArticleID else { return }

			let resolution = AO3ArticleLinkImportPolicy.tapResolution(
				for: url,
				currentArticle: originatingArticle,
				behavior: behavior,
				isCurrentTimelineManualShelf: manualShelf != nil,
				existingWorkArticleID: existing?.articleID
			)
			self.applyTapResolution(resolution, originalURL: url, manualShelf: manualShelf, account: existing?.account ?? account)
		}
	}

	private func applyTapResolution(
		_ resolution: AO3ArticleLinkResolution,
		originalURL: URL,
		manualShelf: Feed?,
		account: Account?
	) {
		switch resolution {
		case .openInBrowser:
			openExternalLink(originalURL)
		case .openExistingWork(let articleID):
			openExistingWorkInNectar(articleID: articleID, account: account)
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

	func openExistingWorkInNectar(articleID: String, account: Account?) {
		guard let targetAccount = account ?? activeAccountForLinkImport else {
			return
		}
		Task { @MainActor [weak self] in
			guard let self else { return }
			await self.coordinator?.selectArticleDirectly(articleID, account: targetAccount)
		}
	}

	func openSeriesTimelineInNectar(entry: ArticleSeriesEntry, anchorArticle: Article) {
		Task { @MainActor [weak self] in
			await self?.coordinator?.openAO3SeriesTimeline(for: entry, article: anchorArticle)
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
					self?.openExternalLink(url)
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
		present(hosting, animated: true)
	}

	func openSmartAddSheet(for link: AO3ArticleImportableLink) {
		coordinator?.presentSmartAddFromReader(
			initialText: link.canonicalURLString,
			preferredManualShelf: currentManualShelfForLinkImport,
			from: self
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
			self.notificationBannerPresenter.show(
				message: banner.text,
				style: banner.isError ? .error : .success,
				in: self.view
			)
		}
	}

	/// Builds the long-press context menu for an importable AO3 work or series link.
	/// When `existingArticle` is provided, "Open in Nectar" appears as the first action.
	/// When `existingSeriesTarget` is provided, "View Series" appears as the first action.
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
				self?.openExternalLink(link.originalURL)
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
				guard let self else { return }
				let activityVC = UIActivityViewController(activityItems: [link.originalURL], applicationActivities: nil)
				if let popover = activityVC.popoverPresentationController {
					popover.sourceView = self.view
					popover.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 1, height: 1)
				}
				self.present(activityVC, animated: true)
			}
		]

		let groups: [UIMenuElement] = [
			UIMenu(title: "", options: .displayInline, children: actions),
			UIMenu(title: "", options: .displayInline, children: urlActions)
		]
		return UIMenu(title: link.canonicalURLString, children: groups)
	}

	/// Builds the long-press context menu for a series link belonging to the
	/// currently open work (such as the preface Series title link). Offers
	/// "View Series" plus standard URL actions without redundant Import options.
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
				self?.openExternalLink(url)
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
				guard let self else { return }
				let activityVC = UIActivityViewController(activityItems: [url], applicationActivities: nil)
				if let popover = activityVC.popoverPresentationController {
					popover.sourceView = self.view
					popover.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 1, height: 1)
				}
				self.present(activityVC, animated: true)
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

// MARK: - Read-Only Ephemeral AO3 Series Preview

@MainActor
final class AO3SeriesPreviewViewModel: ObservableObject {

	enum LoadState: Equatable {
		case idle
		case loading
		case loaded
		case failed(String)
	}

	let seriesID: String
	private let account: Account?

	@Published private(set) var seriesTitle: String?
	@Published private(set) var entries: [AO3SeriesListingExtractor.WorkListingEntry] = []
	@Published private(set) var localArticleIDsByWorkID: [String: String] = [:]
	@Published private(set) var hasNextPage = false
	@Published private(set) var totalPages: Int?
	@Published private(set) var currentPage = 0
	@Published private(set) var isLoadingMore = false
	@Published private(set) var loadState: LoadState = .idle

	init(seriesID: String, account: Account?) {
		self.seriesID = seriesID
		self.account = account
	}

	var navigationTitle: String {
		if let seriesTitle, !seriesTitle.isEmpty {
			return seriesTitle
		}
		return String(format: NSLocalizedString("Series %@", comment: "Fallback title for AO3 series preview"), seriesID)
	}

	var localAccount: Account? {
		account
	}

	func loadInitialIfNeeded() async {
		guard case .idle = loadState else { return }
		await reload()
	}

	func reload() async {
		loadState = .loading
		currentPage = 0
		entries = []
		localArticleIDsByWorkID = [:]
		hasNextPage = false
		totalPages = nil
		await fetchPage(1, isInitial: true)
	}

	func loadNextPage() async {
		guard hasNextPage, !isLoadingMore else { return }
		isLoadingMore = true
		defer { isLoadingMore = false }
		await fetchPage(currentPage + 1, isInitial: false)
	}

	private func fetchPage(_ page: Int, isInitial: Bool) async {
		switch await AO3SeriesListingFetcher.fetchListingPage(ao3SeriesID: seriesID, page: page) {
		case .html(let html):
			let parsedTitle = AO3SeriesListingExtractor.extractSeriesTitle(fromSeriesListingHTML: html)
			let (works, nextPage, pages) = AO3SeriesListingExtractor.workPermalinks(fromSeriesListingHTML: html)
			if isInitial, let parsedTitle, !parsedTitle.isEmpty {
				seriesTitle = parsedTitle
			}
			let existingWorkIDs = Set(entries.map(\.workID))
			let newWorks = works.filter { !existingWorkIDs.contains($0.workID) }
			entries.append(contentsOf: newWorks)
			currentPage = page
			hasNextPage = nextPage
			totalPages = pages
			loadState = .loaded
			await resolveLocalMatches(for: newWorks)

		case .failure(let failure):
			if isInitial {
				loadState = .failed(Self.message(for: failure))
			}
		}
	}

	private func resolveLocalMatches(for works: [AO3SeriesListingExtractor.WorkListingEntry]) async {
		guard let account, !works.isEmpty else { return }
		let bookKeys = Set(works.compactMap { AO3Link.workBookKey(forWorkID: $0.workID) })
		guard !bookKeys.isEmpty else { return }
		let matches = await account.fetchArticlesAsync(bookKeys: bookKeys)
		for article in matches {
			if let workID = AO3Link.workID(fromBookKey: article.bookKey), localArticleIDsByWorkID[workID] == nil {
				localArticleIDsByWorkID[workID] = article.articleID
			}
		}
	}

	private static func message(for failure: AO3FetchFailure) -> String {
		switch failure {
		case .rateLimited:
			return NSLocalizedString("AO3 is rate limiting requests right now. Try again in a moment.", comment: "AO3 series preview rate limited")
		case .challenge:
			return NSLocalizedString("AO3 requested verification before showing this series.", comment: "AO3 series preview Cloudflare challenge")
		case .listingRestricted, .signInRequired, .sessionEnded:
			return NSLocalizedString("Sign in to your AO3 account to view this series.", comment: "AO3 series preview restricted")
		default:
			return NSLocalizedString("Couldn't load this series right now.", comment: "AO3 series preview generic failure")
		}
	}
}

private struct AO3SeriesPreviewSheet: View {
	@ObservedObject var viewModel: AO3SeriesPreviewViewModel
	let seriesURL: URL
	let onOpenLocalWork: (String, Account?) -> Void
	let onOpenExternalURL: (URL) -> Void
	let onImportSeries: () -> Void
	let onDismiss: () -> Void

	var body: some View {
		NavigationStack {
			content
				.navigationTitle(viewModel.navigationTitle)
				.navigationBarTitleDisplayMode(.inline)
				.toolbar {
					ToolbarItem(placement: .cancellationAction) {
						Button(NSLocalizedString("Done", comment: "Done")) {
							onDismiss()
						}
					}
					ToolbarItem(placement: .primaryAction) {
						Button(NSLocalizedString("Import", comment: "Import series")) {
							onImportSeries()
						}
					}
				}
		}
		.task {
			await viewModel.loadInitialIfNeeded()
		}
	}

	@ViewBuilder
	private var content: some View {
		switch viewModel.loadState {
		case .idle, .loading:
			ProgressView()
				.frame(maxWidth: .infinity, maxHeight: .infinity)

		case .failed(let message):
			if #available(iOS 17, *) {
				ContentUnavailableView {
					Label(NSLocalizedString("Series Unavailable", comment: "AO3 series preview error title"), systemImage: "books.vertical")
				} description: {
					Text(message)
				} actions: {
					Button(NSLocalizedString("Retry", comment: "Retry loading AO3 series")) {
						Task { await viewModel.reload() }
					}
					Button(NSLocalizedString("Open on AO3", comment: "Open series on AO3")) {
						onOpenExternalURL(seriesURL)
					}
				}
			} else {
				VStack(spacing: 12) {
					EmptyStateFallbackView(
						title: Text(NSLocalizedString("Series Unavailable", comment: "AO3 series preview error title")),
						systemImage: "books.vertical",
						message: Text(message)
					)
					HStack(spacing: 12) {
						Button(NSLocalizedString("Retry", comment: "Retry loading AO3 series")) {
							Task { await viewModel.reload() }
						}
						.buttonStyle(.borderedProminent)
						Button(NSLocalizedString("Open on AO3", comment: "Open series on AO3")) {
							onOpenExternalURL(seriesURL)
						}
						.buttonStyle(.bordered)
					}
				}
				.frame(maxWidth: .infinity, maxHeight: .infinity)
			}

		case .loaded:
			if viewModel.entries.isEmpty {
				if #available(iOS 17, *) {
					ContentUnavailableView {
						Label(NSLocalizedString("No Works Found", comment: "Empty AO3 series preview"), systemImage: "books.vertical")
					} actions: {
						Button(NSLocalizedString("Open on AO3", comment: "Open series on AO3")) {
							onOpenExternalURL(seriesURL)
						}
					}
				} else {
					VStack(spacing: 12) {
						EmptyStateFallbackView(
							title: Text(NSLocalizedString("No Works Found", comment: "Empty AO3 series preview")),
							systemImage: "books.vertical",
							message: nil
						)
						Button(NSLocalizedString("Open on AO3", comment: "Open series on AO3")) {
							onOpenExternalURL(seriesURL)
						}
						.buttonStyle(.bordered)
					}
					.frame(maxWidth: .infinity, maxHeight: .infinity)
				}
			} else {
				List {
					Section {
						ForEach(Array(viewModel.entries.enumerated()), id: \.element.workID) { index, entry in
							let localArticleID = viewModel.localArticleIDsByWorkID[entry.workID]
							Button {
								if let localArticleID {
									onOpenLocalWork(localArticleID, viewModel.localAccount)
								} else if let url = URL(string: entry.permalink) {
									onOpenExternalURL(url)
								}
							} label: {
								AO3SeriesPreviewRow(
									partNumber: entry.partIndex ?? (index + 1),
									entry: entry,
									isInLibrary: localArticleID != nil
								)
							}
							.buttonStyle(.plain)
						}

						if viewModel.hasNextPage {
							Button {
								Task { await viewModel.loadNextPage() }
							} label: {
								HStack {
									Spacer()
									if viewModel.isLoadingMore {
										ProgressView()
									} else {
										Text(NSLocalizedString("Load More", comment: "Load next page of AO3 series"))
											.foregroundStyle(Color.accentColor)
									}
									Spacer()
								}
							}
							.disabled(viewModel.isLoadingMore)
						}
					} header: {
						if let totalPages = viewModel.totalPages, totalPages > 1 {
							Text(String(format: NSLocalizedString("%d works (Page %d of %d)", comment: "AO3 series preview header with pages"), viewModel.entries.count, viewModel.currentPage, totalPages))
						} else {
							Text(String(format: NSLocalizedString("%d works", comment: "AO3 series preview work count"), viewModel.entries.count))
						}
					}
				}
				.listStyle(.insetGrouped)
			}
		}
	}
}

private struct AO3SeriesPreviewRow: View {
	let partNumber: Int
	let entry: AO3SeriesListingExtractor.WorkListingEntry
	let isInLibrary: Bool

	var body: some View {
		VStack(alignment: .leading, spacing: 4) {
			HStack(alignment: .firstTextBaseline, spacing: 6) {
				Text(String(format: NSLocalizedString("Part %d", comment: "AO3 series part number"), partNumber))
					.font(.caption.weight(.semibold))
					.foregroundStyle(.secondary)
				if entry.isRestricted == true {
					Image(systemName: "lock.fill")
						.font(.caption2)
						.foregroundStyle(.secondary)
				}
				Spacer()
				if isInLibrary {
					Text(NSLocalizedString("In Library", comment: "Badge indicating series work is already imported"))
						.font(.caption2.weight(.medium))
						.foregroundStyle(Color.accentColor)
				}
			}

			Text(entry.title)
				.font(.headline)
				.foregroundStyle(.primary)

			if !entry.authors.isEmpty {
				Text(entry.authors.joined(separator: ", "))
					.font(.subheadline)
					.foregroundStyle(.secondary)
			}

			if let summary = entry.summary, !summary.isEmpty {
				Text(summary)
					.font(.footnote)
					.foregroundStyle(.secondary)
					.lineLimit(3)
			}

			if !metadataLine.isEmpty {
				Text(metadataLine)
					.font(.caption)
					.foregroundStyle(.tertiary)
			}
		}
		.padding(.vertical, 2)
		.contentShape(Rectangle())
	}

	private var metadataLine: String {
		var parts: [String] = []
		if let wordCount = entry.wordCount {
			parts.append("\(wordCount.formatted()) words")
		}
		if let current = entry.chapterCurrent {
			if let total = entry.chapterTotal {
				parts.append("\(current)/\(total) ch")
			} else {
				parts.append("\(current)/? ch")
			}
		}
		if entry.isComplete == true {
			parts.append("Complete")
		}
		return parts.joined(separator: " · ")
	}
}
