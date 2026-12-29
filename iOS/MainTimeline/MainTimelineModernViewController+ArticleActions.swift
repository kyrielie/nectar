//
//  MainTimelineModernViewController+ArticleActions.swift
//  Nectar
//

import AO3Kit
import UIKit
import SwiftUI
import SafariServices
import os
import WebKit
import RSCore
import RSWeb
import HTMLMetadata
import Account
import Articles
import Images

// MARK: Article Actions
extension MainTimelineModernViewController {
	func toggleRead(_ article: Article) {
		assert(coordinator != nil)
		coordinator?.toggleRead(article)
	}

	func toggleArticleReadStatusAction(_ article: Article) -> UIAction? {
		guard !article.status.read || article.isAvailableToMarkUnread else { return nil }

		let title = article.status.read ?
			NSLocalizedString("Mark as Unread", comment: "Command") :
			NSLocalizedString("Mark as Read", comment: "Command")
		let image = article.status.read ? Assets.Images.circleClosed : Assets.Images.circleOpen

		let action = UIAction(title: title, image: image) { [weak self] _ in
			// Post the accessibility announcement immediately so VoiceOver
			// doesn't lag behind user actions.
			let announcement = article.status.read ?
				NSLocalizedString("Marked as Unread", comment: "Accessibility announcement") :
				NSLocalizedString("Marked as Read", comment: "Accessibility announcement")
			UIAccessibility.post(notification: .announcement, argument: announcement)

			self?.toggleRead(article)
		}

		return action
	}

	func toggleStar(_ article: Article) {
		assert(coordinator != nil)
		coordinator?.toggleStar(article)
	}

	func toggleArticleStarStatusAction(_ article: Article) -> UIAction {

		let title = article.status.starred ?
			NSLocalizedString("Remove from Read Later", comment: "Command") :
			NSLocalizedString("Add to Read Later", comment: "Command")
		let image = article.status.starred ? Assets.Images.starOpen : Assets.Images.starClosed

		let action = UIAction(title: title, image: image) { [weak self] _ in
			// Post the accessibility announcement immediately so VoiceOver
			// doesn't lag behind user actions.
			let announcement = article.status.starred ?
				NSLocalizedString("Removed from Read Later", comment: "Accessibility announcement") :
				NSLocalizedString("Added to Read Later", comment: "Read Later")
			UIAccessibility.post(notification: .announcement, argument: announcement)

			self?.toggleStar(article)
		}

		return action
	}

	func markAboveAsRead(_ article: Article) {
		assert(coordinator != nil)
		coordinator?.markAboveAsRead(article)
	}

	func canMarkAboveAsRead(for article: Article) -> Bool {
		assert(coordinator != nil)
		return coordinator?.canMarkAboveAsRead(for: article) ?? false
	}

	func markAboveAsReadAction(_ article: Article, indexPath: IndexPath) -> UIAction? {
		guard canMarkAboveAsRead(for: article), let collectionView, let contentView = collectionView.cellForItem(at: indexPath)?.contentView else {
			return nil
		}

		let title = NSLocalizedString("Mark Above as Read", comment: "Command")
		let image = Assets.Images.markAboveAsRead
		let action = UIAction(title: title, image: image) { [weak self] _ in
			MarkAsReadAlertController.confirm(self, coordinator: self?.coordinator, confirmTitle: title, sourceType: contentView) { [weak self] in
				self?.markAboveAsRead(article)
			}
		}
		return action
	}

	func markBelowAsRead(_ article: Article) {
		assert(coordinator != nil)
		coordinator?.markBelowAsRead(article)
	}

	func canMarkBelowAsRead(for article: Article) -> Bool {
		assert(coordinator != nil)
		return coordinator?.canMarkBelowAsRead(for: article) ?? false
	}

	func markBelowAsReadAction(_ article: Article, indexPath: IndexPath) -> UIAction? {
		guard canMarkBelowAsRead(for: article), let collectionView, let contentView = collectionView.cellForItem(at: indexPath)?.contentView else {
			return nil
		}

		let title = NSLocalizedString("Mark Below as Read", comment: "Command")
		let image = Assets.Images.markBelowAsRead
		let action = UIAction(title: title, image: image) { [weak self] _ in
			MarkAsReadAlertController.confirm(self, coordinator: self?.coordinator, confirmTitle: title, sourceType: contentView) { [weak self] in
				self?.markBelowAsRead(article)
			}
		}
		return action
	}

	func markAboveAsReadAlertAction(_ article: Article, indexPath: IndexPath, completion: @escaping (Bool) -> Void) -> UIAlertAction? {
		guard canMarkAboveAsRead(for: article), let collectionView, let contentView = collectionView.cellForItem(at: indexPath)?.contentView else {
			return nil
		}

		let title = NSLocalizedString("Mark Above as Read", comment: "Command")
		let cancel = {
			completion(true)
		}

		let action = UIAlertAction(title: title, style: .default) { [weak self] _ in
			MarkAsReadAlertController.confirm(self, coordinator: self?.coordinator, confirmTitle: title, sourceType: contentView, cancelCompletion: cancel) { [weak self] in
				self?.markAboveAsRead(article)
				completion(true)
			}
		}
		return action
	}

	func markBelowAsReadAlertAction(_ article: Article, indexPath: IndexPath, completion: @escaping (Bool) -> Void) -> UIAlertAction? {
		guard canMarkBelowAsRead(for: article), let collectionView, let contentView = collectionView.cellForItem(at: indexPath)?.contentView else {
			return nil
		}

		let title = NSLocalizedString("Mark Below as Read", comment: "Command")
		let cancel = {
			completion(true)
		}

		let action = UIAlertAction(title: title, style: .default) { [weak self] _ in
			MarkAsReadAlertController.confirm(self, coordinator: self?.coordinator, confirmTitle: title, sourceType: contentView, cancelCompletion: cancel) { [weak self] in
				self?.markBelowAsRead(article)
				completion(true)
			}
		}
		return action
	}

	func timelineFeedIsEqualTo(_ feed: Feed) -> Bool {
		assert(coordinator != nil)
		return coordinator?.timelineFeedIsEqualTo(feed) ?? false
	}

	func discloseFeed(_ feed: Feed, animations: Animations = []) {
		assert(coordinator != nil)
		coordinator?.discloseFeed(feed, animations: animations)
	}

	func discloseFeedAction(_ article: Article) -> UIAction? {
		guard let feed = article.feed,
			!timelineFeedIsEqualTo(feed) else { return nil }

		let title = NSLocalizedString("Go to Shelf", comment: "Go to Feed")
		let action = UIAction(title: title, image: Assets.Images.openInSidebar) { [weak self] _ in
			self?.discloseFeed(feed, animations: [.scroll, .navigation])
		}
		return action
	}

	func discloseFeedAlertAction(_ article: Article, completion: @escaping (Bool) -> Void) -> UIAlertAction? {
		guard let feed = article.feed,
			!timelineFeedIsEqualTo(feed) else { return nil }

		let title = NSLocalizedString("Go to Shelf", comment: "Go to Feed")
		let action = UIAlertAction(title: title, style: .default) { [weak self] _ in
			self?.discloseFeed(feed, animations: [.scroll, .navigation])
			completion(true)
		}
		return action
	}

	func markAllAsRead(_ articles: ArticleArray) {
		assert(coordinator != nil)
		coordinator?.markAllAsRead(articles)
	}

	func markAllInFeedAsReadAction(_ article: Article, indexPath: IndexPath) -> UIAction? {
		guard let feed = article.feed,
		      feed.unreadCount > 0,
		      let collectionView,
		      let contentView = collectionView.cellForItem(at: indexPath)?.contentView else {
			return nil
		}

		let localizedMenuText = NSLocalizedString("Mark All as Read in “%@”", comment: "Command")
		let title = NSString.localizedStringWithFormat(localizedMenuText as NSString, feed.nameForDisplay) as String

		let action = UIAction(title: title, image: Assets.Images.markAllAsRead) { [weak self] _ in
			MarkAsReadAlertController.confirm(self, coordinator: self?.coordinator, confirmTitle: title, sourceType: contentView) { [weak self] in
				Task { @MainActor [weak self] in
					let fetchedArticles = await feed.fetchArticlesAsync()
					self?.markAllAsRead(Array(fetchedArticles))
				}
			}
		}
		return action
	}

	func markAllInFeedAsReadAlertAction(_ article: Article, indexPath: IndexPath, completion: @escaping (Bool) -> Void) -> UIAlertAction? {
		guard let feed = article.feed,
		      feed.unreadCount > 0,
		      let collectionView,
		      let contentView = collectionView.cellForItem(at: indexPath)?.contentView else {
			return nil
		}

		let localizedMenuText = NSLocalizedString("Mark All as Read in “%@”", comment: "Command")
		let title = NSString.localizedStringWithFormat(localizedMenuText as NSString, feed.nameForDisplay) as String
		let cancel = {
			completion(true)
		}

		let action = UIAlertAction(title: title, style: .default) { [weak self] _ in
			MarkAsReadAlertController.confirm(self, coordinator: self?.coordinator, confirmTitle: title, sourceType: contentView, cancelCompletion: cancel) { [weak self] in
				Task { @MainActor [weak self] in
					let fetchedArticles = await feed.fetchArticlesAsync()
					self?.markAllAsRead(Array(fetchedArticles))
					completion(true)
				}
			}
		}
		return action
	}

	func copyArticleURLAction(_ article: Article) -> UIAction? {
		guard let url = article.preferredURL else { return nil }
		let title = NSLocalizedString("Copy Work Link", comment: "Command")
		let action = UIAction(title: title, image: Assets.Images.copy) { _ in
			UIPasteboard.general.url = url
			Haptics.notification(.success)
		}
		return action
	}

	func copyExternalURLAction(_ article: Article) -> UIAction? {
		guard let externalLink = article.externalLink, externalLink != article.preferredLink, let url = URL(string: externalLink) else { return nil }
		let title = NSLocalizedString("Copy External URL", comment: "Command")
		let action = UIAction(title: title, image: Assets.Images.copy) { _ in
			UIPasteboard.general.url = url
			Haptics.notification(.success)
		}
		return action
	}

	func showBrowserForArticle(_ article: Article) {
		assert(coordinator != nil)
		coordinator?.showBrowserForArticle(article)
	}

	func openInBrowserAction(_ article: Article) -> UIAction? {
		guard let url = article.preferredURL else {
			return nil
		}
		let title = AO3Link.isAO3Host(url) ?
			NSLocalizedString("Open on AO3", comment: "Command") :
			NSLocalizedString("Open in Browser", comment: "Command")
		let action = UIAction(title: title, image: Assets.Images.safari) { [weak self] _ in
			self?.showBrowserForArticle(article)
		}
		return action
	}

	func checkForUpdatesAction(_ article: Article) -> UIAction? {
		if article.hasPendingUpdate, article.account != nil {
			let title = NSLocalizedString("Review Pending Update", comment: "Command: a fetched AO3 update is waiting for the person to accept or keep")
			return UIAction(title: title, image: Assets.Images.checkForUpdates) { [weak self] _ in
				self?.coordinator?.selectArticle(article, animations: [.scroll, .select, .navigation])
			}
		}
		guard AO3FetchPolicy.canCheckForUpdates(for: article) else {
			return nil
		}
		guard AO3FetchPolicy.isNetworkRequestAllowed(for: article) else {
			let title = NSLocalizedString("Check for Updates (Enable AO3 Updates in Settings)", comment: "Command, disabled: Ambrosia article with the AO3 network toggle off")
			return UIAction(title: title, image: Assets.Images.checkForUpdates, attributes: .disabled) { _ in }
		}
		let title = NSLocalizedString("Check for Updates", comment: "Command")
		return UIAction(title: title, image: Assets.Images.checkForUpdates) { [weak self] _ in
			let startResult = AO3ChapterFetcher.shared.checkForUpdatesWithResult(for: article)
			guard let self else { return }
			if let message = AO3UpdateCheckMessaging.message(for: startResult) {
				self.notificationBannerPresenter.show(message: message, style: .error, in: self.view)
			} else if startResult == .started {
				self.notificationBannerPresenter.show(
					message: NSLocalizedString("Checking for updates...", comment: "AO3 update check started banner"),
					style: .info,
					systemImage: "arrow.clockwise.circle.fill",
					in: self.view
				)
			}
		}
	}

	func viewSeriesMenuElement(_ article: Article) -> UIMenuElement? {
		guard let series = article.series, !series.isEmpty else {
			return nil
		}
		let icon = UIImage(systemName: "books.vertical")
		if series.count == 1, let entry = series.first {
			let title = NSLocalizedString("View Series", comment: "Context menu: open ephemeral series timeline")
			return UIAction(title: title, image: icon) { [weak self] _ in
				self?.presentSeriesTimeline(for: entry, article: article)
			}
		}
		let children = series.map { entry in
			let itemTitle = String(format: NSLocalizedString("%@ (Part %d)", comment: "Series submenu item"), entry.name, entry.index)
			return UIAction(title: itemTitle) { [weak self] _ in
				self?.presentSeriesTimeline(for: entry, article: article)
			}
		}
		let title = NSLocalizedString("View Series", comment: "Context menu: open ephemeral series timeline submenu")
		return UIMenu(title: title, image: icon, children: children)
	}

	func presentSeriesTimeline(for entry: ArticleSeriesEntry, article: Article) {
		Task { @MainActor [weak self] in
			await self?.coordinator?.openAO3SeriesTimeline(for: entry, article: article)
		}
	}

	func openInBrowserAlertAction(_ article: Article, completion: @escaping (Bool) -> Void) -> UIAlertAction? {
		guard article.preferredURL != nil else {
			return nil
		}

		let title = NSLocalizedString("Open in Browser", comment: "Command")
		let action = UIAlertAction(title: title, style: .default) { [weak self] _ in
			self?.showBrowserForArticle(article)
			completion(true)
		}
		return action
	}

	func shareDialogForTableCell(indexPath: IndexPath, article: Article, url: URL, title: String?) {
		let applicationActivities: [UIActivity] = [
			OpenInBrowserActivity(),
			ShareAO3SeriesLinkActivity(seriesURL: article.ao3SeriesURL),
			ShareEPUBActivity(article: article, account: article.account, presentingViewController: self)
		]
		let activityViewController = UIActivityViewController(url: url, title: title, applicationActivities: applicationActivities)

		let popoverController = activityViewController.popoverPresentationController
		if let collectionView, let cell = collectionView.cellForItem(at: indexPath) {
			popoverController?.sourceView = cell
			popoverController?.sourceRect = CGRect(x: 0, y: 0, width: cell.frame.size.width, height: cell.frame.size.height)
		} else {
			popoverController?.sourceView = view
			popoverController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
		}

		present(activityViewController, animated: true)
	}

	func shareEPUBAction(_ article: Article, indexPath: IndexPath) -> UIAction? {
		let title = NSLocalizedString("Export as EPUB", comment: "Export as EPUB")
		let action = UIAction(title: title, image: UIImage(systemName: "book.pages")) { [weak self] _ in
			guard self != nil else { return }
			Task { @MainActor [weak self] in
				do {
					let account = article.account
					let epubURL = try await EPUB3Generator.generateEPUB(for: article, account: account)
					let exportDirectory = epubURL.deletingLastPathComponent()
					guard let self, self.viewIfLoaded?.window != nil, self.presentedViewController == nil else {
						try? FileManager.default.removeItem(at: exportDirectory)
						return
					}
					let activityVC = UIActivityViewController(activityItems: [epubURL], applicationActivities: nil)
					activityVC.completionWithItemsHandler = { _, _, _, _ in
						try? FileManager.default.removeItem(at: exportDirectory)
					}
					if let collectionView = self.collectionView,
					   let cell = collectionView.cellForItem(at: indexPath) {
						activityVC.popoverPresentationController?.sourceView = cell
						activityVC.popoverPresentationController?.sourceRect = cell.bounds
					} else {
						activityVC.popoverPresentationController?.sourceView = self.view
						activityVC.popoverPresentationController?.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 0, height: 0)
					}
					self.present(activityVC, animated: true)
				} catch {
					guard let self, self.viewIfLoaded?.window != nil, self.presentedViewController == nil else { return }
					let alert = UIAlertController(
						title: NSLocalizedString("EPUB Export Failed", comment: "Alert title"),
						message: error.localizedDescription,
						preferredStyle: .alert
					)
					alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Dismiss"), style: .default))
					self.present(alert, animated: true)
				}
			}
		}
		return action
	}

	func shareAction(_ article: Article, indexPath: IndexPath) -> UIAction? {
		guard let url = article.preferredURL else { return nil }
		let title = NSLocalizedString("Share…", comment: "Share button")
		let action = UIAction(title: title, image: Assets.Images.share) { [weak self] _ in
			self?.shareDialogForTableCell(indexPath: indexPath, article: article, url: url, title: article.title)
		}
		return action
	}

	func shareAlertAction(_ article: Article, indexPath: IndexPath, completion: @escaping (Bool) -> Void) -> UIAlertAction? {
		guard let url = article.preferredURL else { return nil }
		let title = NSLocalizedString("Share", comment: "Share button")
		let action = UIAlertAction(title: title, style: .default) { [weak self] _ in
			completion(true)
			self?.shareDialogForTableCell(indexPath: indexPath, article: article, url: url, title: article.title)
		}
		return action
	}
}

// MARK: - Manual Shelf Move / Copy

extension MainTimelineModernViewController {

	func manualShelfMenuElement(for article: Article) -> UIMenuElement? {
		let actions = manualShelfActions(for: article)
		guard !actions.isEmpty else { return nil }
		if actions.count == 1 {
			return actions[0]
		}
		return UIMenu(
			title: NSLocalizedString("Shelves…", comment: "Work context menu: submenu for moving or adding to manual shelves"),
			image: UIImage(systemName: "folder"),
			children: actions
		)
	}

	func manualShelfActions(for article: Article) -> [UIAction] {
		guard let account = article.account else { return [] }
		if let activeFeed = coordinator?.timelineFeed as? Feed, activeFeed.isManualImportShelf {
			return [
				UIAction(
					title: NSLocalizedString("Move to Shelf…", comment: "Work context menu: move to another manual shelf"),
					image: UIImage(systemName: "folder")
				) { [weak self] _ in
					self?.presentManualShelfPicker(article: article, account: account, mode: .move(from: activeFeed))
				},
				UIAction(
					title: NSLocalizedString("Add to Shelf…", comment: "Work context menu: copy to another manual shelf"),
					image: UIImage(systemName: "plus.rectangle.on.folder")
				) { [weak self] _ in
					self?.presentManualShelfPicker(article: article, account: account, mode: .copy)
				}
			]
		}
		return [
			UIAction(
				title: NSLocalizedString("Add to Manual Shelf…", comment: "Work context menu: add to a manual shelf"),
				image: UIImage(systemName: "plus.rectangle.on.folder")
			) { [weak self] _ in
				self?.presentManualShelfPicker(article: article, account: account, mode: .copy)
			}
		]
	}

	private func presentManualShelfPicker(article: Article, account: Account, mode: ManualShelfPickerSheet.Mode) {
		let hostingController = UIHostingController(rootView: ManualShelfPickerSheet(article: article, account: account, mode: mode))
		hostingController.modalPresentationStyle = .formSheet
		present(hostingController, animated: true)
	}
}
