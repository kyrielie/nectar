//
//  ShelfInspectorViewModel.swift
//  Nectar
//

import Foundation
import SwiftUI
import UserNotifications
import Account
import Articles
import AO3Kit
import Images

@MainActor
final class ShelfInspectorViewModel: ObservableObject {

	let feed: Feed
	weak var coordinator: SceneCoordinator?

	@Published var name: String
	@Published var customIcon: CustomIcon?
	@Published var selectedContainer: Container?
	@Published var usesCustomSort: Bool
	@Published var sortField: ArticleSorter.SortField
	@Published var sortDirection: ComparisonResult
	@Published var notificationsEnabled: Bool
	@Published var notificationAuthStatus: UNAuthorizationStatus = .notDetermined
	@Published var workCount: Int?
	@Published var isRefreshing: Bool = false

	@Published var ao3PageInput: String = ""
	@Published var isFetchingAO3Page: Bool = false
	@Published var ao3PageError: String?
	@Published var fetchedAO3Pages: [Int]
	@Published var totalAO3Pages: Int?

	@Published var isEditingURL: Bool = false
	@Published var editedURLString: String
	@Published var showNotificationDeniedAlert: Bool = false
	@Published var isShowingDeleteConfirm: Bool = false
	@Published var hasTouchedWorks: Bool = false
	@Published var showAO3ChallengeAlert: Bool = false
	@Published var challengedAO3URL: URL?
	@Published var pendingChallengedPage: Int?

	nonisolated(unsafe) private var feedSettingObserver: NSObjectProtocol?
	private var activeTasks: [Task<Void, Never>] = []

	init(feed: Feed, coordinator: SceneCoordinator?) {
		self.feed = feed
		self.coordinator = coordinator
		self.name = feed.nameForDisplay
		self.customIcon = feed.customIcon
		self.selectedContainer = feed.account?.existingContainers(withFeed: feed).first ?? feed.account
		self.usesCustomSort = feed.hasCustomSortOrder
		self.sortField = feed.timelineSortField ?? AppDefaults.shared.timelineSortField
		self.sortDirection = feed.timelineSortDirection ?? AppDefaults.shared.timelineSortDirection
		self.notificationsEnabled = feed.newArticleNotificationsEnabled
		self.fetchedAO3Pages = (feed.ao3SearchFetchedPages ?? []).sorted()
		self.totalAO3Pages = feed.ao3SearchTotalPages
		self.editedURLString = feed.url

		feedSettingObserver = NotificationCenter.default.addObserver(forName: .feedSettingDidChange, object: feed, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated {
				self?.refreshAO3PagesFromFeed()
			}
		}
	}

	deinit {
		if let feedSettingObserver {
			NotificationCenter.default.removeObserver(feedSettingObserver)
		}
		for task in activeTasks {
			task.cancel()
		}
	}

	private func refreshAO3PagesFromFeed() {
		fetchedAO3Pages = (feed.ao3SearchFetchedPages ?? []).sorted()
		totalAO3Pages = feed.ao3SearchTotalPages
	}

	var defaultPreviewIcon: IconImage? {
		CustomIconRenderer.defaultAutoIcon(for: feed) ?? IconImageCache.shared.imageForFeed(feed)
	}

	var shelfTypeDisplayName: String {
		if feed.isManualImportShelf {
			return NSLocalizedString("Manual Shelf", comment: "Shelf type: manual")
		}
		if let url = URL(string: feed.url), let kind = AO3Link.listingKind(for: url) {
			switch kind {
			case .tag: return NSLocalizedString("AO3 Tag Shelf", comment: "Shelf type: AO3 tag")
			case .search: return NSLocalizedString("AO3 Search Shelf", comment: "Shelf type: AO3 search")
			case .author: return NSLocalizedString("AO3 Author Shelf", comment: "Shelf type: AO3 author")
			case .bookmarks: return NSLocalizedString("AO3 Bookmarks Shelf", comment: "Shelf type: AO3 bookmarks")
			case .markedForLater: return NSLocalizedString("Marked for Later", comment: "Shelf type: AO3 MFL")
			case .subscriptions: return NSLocalizedString("AO3 Subscriptions", comment: "Shelf type: AO3 subscriptions")
			case .collection: return NSLocalizedString("AO3 Collection Shelf", comment: "Shelf type: AO3 collection")
			case .series: return NSLocalizedString("AO3 Series Shelf", comment: "Shelf type: AO3 series")
			case .nativeFeed: return NSLocalizedString("AO3 Native Feed", comment: "Shelf type: AO3 native feed")
			}
		}
		return NSLocalizedString("RSS / Atom Shelf", comment: "Shelf type: RSS/Atom")
	}

	var openInBrowserURL: URL? {
		guard !feed.isManualImportShelf else { return nil }
		return URL(string: feed.homePageURL ?? feed.url)
	}

	func onAppear() {
		refreshNotificationStatus()
		let task = Task { [weak self] in
			guard let self, let articles = await self.feed.account?.fetchArticlesAsync(.feed(self.feed)) else { return }
			guard !Task.isCancelled else { return }
			self.workCount = articles.count
		}
		activeTasks.append(task)
	}

	func commitNameIfChanged() {
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		let resolved = trimmed.isEmpty ? (feed.name ?? NSLocalizedString("Untitled", comment: "Feed name")) : trimmed
		guard resolved != feed.nameForDisplay else { return }
		name = resolved
		feed.rename(to: resolved) { _ in }
	}

	func updateCustomIcon(_ newIcon: CustomIcon?) {
		customIcon = newIcon
		feed.customIcon = newIcon
	}

	func move(to destination: Container) {
		guard let account = feed.account else { return }
		let current = selectedContainer ?? account.existingContainers(withFeed: feed).first ?? account
		guard current !== destination else { return }
		account.moveFeed(feed, from: current, to: destination, targetIndex: nil) { [weak self] result in
			if case .success = result {
				Task { @MainActor in
					self?.selectedContainer = destination
				}
			}
		}
	}

	func applySortSelection() {
		if usesCustomSort {
			feed.timelineSortField = sortField
			feed.timelineSortDirection = sortDirection
		} else {
			feed.resetSortOrderToDefault()
		}
	}

	func refreshNotificationStatus() {
		UNUserNotificationCenter.current().getNotificationSettings { settings in
			let status = settings.authorizationStatus
			Task { @MainActor [weak self] in
				self?.notificationAuthStatus = status
			}
		}
	}

	func setNotificationsEnabled(_ enabled: Bool) {
		if notificationAuthStatus == .denied {
			notificationsEnabled = feed.newArticleNotificationsEnabled
			showNotificationDeniedAlert = true
			return
		}
		if notificationAuthStatus == .authorized {
			notificationsEnabled = enabled
			feed.newArticleNotificationsEnabled = enabled
			return
		}
		UNUserNotificationCenter.current().requestAuthorization(options: [.badge, .sound, .alert]) { granted, _ in
			Task { @MainActor [weak self] in
				guard let self else { return }
				self.refreshNotificationStatus()
				if granted {
					self.notificationsEnabled = enabled
					self.feed.newArticleNotificationsEnabled = enabled
					UIApplication.shared.registerForRemoteNotifications()
				} else {
					self.notificationsEnabled = self.feed.newArticleNotificationsEnabled
				}
			}
		}
	}

	func commitEditedURL() {
		let trimmed = editedURLString.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty,
		      let url = URL(string: trimmed),
		      let scheme = url.scheme?.lowercased(),
		      scheme == "http" || scheme == "https",
		      url.host?.isEmpty == false,
		      trimmed != feed.url else {
			editedURLString = feed.url
			return
		}
		feed.account?.repointFeed(feed, to: trimmed)
		let task = Task { [weak self] in
			guard let self else { return }
			await self.feed.account?.refreshFeed(self.feed)
		}
		activeTasks.append(task)
	}

	func refreshNow() async {
		guard !isRefreshing, let account = feed.account else { return }
		isRefreshing = true
		await account.refreshFeed(feed)
		let articles = await account.fetchArticlesAsync(.feed(feed))
		workCount = articles.count
		isRefreshing = false
	}

	func fetchAO3Page() {
		let trimmedInput = ao3PageInput.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !isFetchingAO3Page, let page = Int(trimmedInput), page > 0 else { return }
		guard let account = feed.account else {
			ao3PageError = NSLocalizedString("This shelf's account is unavailable", comment: "AO3 arbitrary-page-fetch: missing account")
			return
		}
		ao3PageError = nil
		if case .outOfRange(let totalPages) = AO3SearchResultsPaginator.validate(page: page, against: feed) {
			ao3PageError = String(format: NSLocalizedString("AO3 reports %d pages for this search.", comment: "AO3 arbitrary-page-fetch: page out of range"), totalPages)
			return
		}

		isFetchingAO3Page = true
		let task = Task { @MainActor [weak self] in
			guard let self else { return }
			let outcome = await AO3SearchResultsPaginator.fetchSpecificPage(page, for: self.feed, account: account)
			guard !Task.isCancelled else {
				self.isFetchingAO3Page = false
				return
			}
			self.isFetchingAO3Page = false
			switch outcome {
			case .loaded, .noResults:
				self.ao3PageInput = ""
			case .cloudflareChallenge(let challengedURL):
				self.challengedAO3URL = challengedURL
				self.pendingChallengedPage = page
				self.showAO3ChallengeAlert = true
			case .registrationRequired, .rateLimited, .notSignedIn, .filtersNotApplied:
				self.ao3PageError = outcome.failure?.localizedMessage
			}
		}
		activeTasks.append(task)
	}

	func solveAO3Challenge() {
		guard let challengedURL = challengedAO3URL,
		      let page = pendingChallengedPage,
		      let account = feed.account,
		      let presenter = coordinator?.rootSplitViewController else {
			return
		}
		isFetchingAO3Page = true
		let task = Task { @MainActor [weak self] in
			guard let self else { return }
			let solver = AO3SearchResultsFetchCoordinator()
			let outcome = await solver.presentSolverAndRetry(
				challengedURL: challengedURL,
				feedURL: self.feed.url,
				feed: self.feed,
				account: account,
				advancePageTo: page,
				updatesFeedName: false,
				presentingViewController: presenter
			)
			self.isFetchingAO3Page = false
			switch outcome {
			case .imported, .noResults:
				self.ao3PageInput = ""
				self.challengedAO3URL = nil
				self.pendingChallengedPage = nil
			case .cancelled:
				break
			case .needsVerification:
				self.ao3PageError = NSLocalizedString("Verification did not complete.", comment: "AO3 verification incomplete")
			case .failed(let failure):
				self.ao3PageError = failure.localizedMessage
			}
		}
		activeTasks.append(task)
	}

	func prepareDelete() {
		Task { @MainActor in
			if let articles = await feed.account?.fetchArticlesAsync(.feed(feed)) {
				hasTouchedWorks = articles.contains { article in
					article.status.read || article.status.starred || article.status.loved || (article.status.readingProgress ?? 0) > 0
				}
			}
			isShowingDeleteConfirm = true
		}
	}

	func confirmDelete(dismiss: () -> Void) {
		guard let account = feed.account else {
			dismiss()
			return
		}
		let container = account.existingContainers(withFeed: feed).first ?? account
		account.removeFeed(feed, from: container) { _ in }
		dismiss()
	}
}
