//
//  WebViewController+AO3LinkImport.swift
//  Nectar
//
//  In-reader AO3 work and series link tap interception, existing-work
//  "Open in Nectar" navigation, long-press context menu, and direct
//  manual-shelf import with floating banner feedback.
//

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
	func makeAO3LinkContextMenu(for link: AO3ArticleImportableLink, existingArticle: Article? = nil) -> UIMenu {
		var actions: [UIAction] = []

		if let existingArticle {
			actions.append(UIAction(
				title: NSLocalizedString("Open in Nectar", comment: "Context menu: open an already-imported AO3 work in Nectar"),
				image: UIImage(systemName: "book")
			) { [weak self] _ in
				self?.openExistingWorkInNectar(articleID: existingArticle.articleID, account: existingArticle.account)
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
