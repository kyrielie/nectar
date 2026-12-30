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
import RSWeb

@MainActor
final class ShelfInspectorViewModel: ObservableObject {

	struct URLValidationResult: Equatable {
		let isValid: Bool
		let errorMessage: String?
		let utf8ByteCount: Int
		let isAO3Host: Bool
		let detectedSortLabel: String?
		let canonicalURLString: String?
		let didStripPageParameter: Bool
	}

	let feed: Feed
	weak var coordinator: SceneCoordinator?

	@Published var name: String
	@Published var customIcon: CustomIcon?
	@Published var selectedContainer: Container?
	@Published var sortMode: Feed.TimelineSortMode
	@Published var sortField: ArticleSorter.SortField
	@Published var sortDirection: ComparisonResult
	@Published var notificationsEnabled: Bool
	@Published var notificationAuthStatus: UNAuthorizationStatus = .notDetermined
	@Published var workCount: Int?
	@Published var isRefreshing: Bool = false
	@Published var refreshError: String?
	@Published var rateLimitResumeDate: Date?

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

	private let observerBag = ObserverBag()
	private var activeTasks: [Task<Void, Never>] = []

	var usesCustomSort: Bool {
		get { sortMode == .custom }
		set {
			if newValue {
				sortMode = .custom
			} else {
				sortMode = feed.supportsURLInferredSort ? .fromURL : .global
			}
		}
	}

	var isAO3ListingShelf: Bool {
		feed.isAO3SearchResultsFeed
	}

	var isRSSOrAtomShelf: Bool {
		!feed.isManualImportShelf && !isAO3ListingShelf
	}

	var supportsURLInferredSort: Bool {
		feed.supportsURLInferredSort
	}

	var isRateLimited: Bool {
		guard isAO3ListingShelf, let resume = rateLimitResumeDate else { return false }
		return resume > Date()
	}

	var resolvedSortSummary: String {
		switch sortMode {
		case .fromURL:
			if let inferred = feed.inferredTimelineSort {
				return Self.formatSortSummary(field: inferred.field, direction: inferred.direction)
			}
			return Self.formatSortSummary(
				field: AppDefaults.shared.timelineSortField,
				direction: AppDefaults.shared.timelineSortDirection
			)
		case .global:
			return Self.formatSortSummary(
				field: AppDefaults.shared.timelineSortField,
				direction: AppDefaults.shared.timelineSortDirection
			)
		case .custom:
			return Self.formatSortSummary(field: sortField, direction: sortDirection)
		}
	}

	var formattedFetchedPages: String {
		Self.formatFetchedPages(fetchedAO3Pages, totalPages: totalAO3Pages)
	}

	var formattedLastHTTPStatus: String? {
		guard isRSSOrAtomShelf, let code = feed.lastResponseCode else { return nil }
		let phrase = HTTPURLResponse.localizedString(forStatusCode: code)
		return "\(code) \(phrase.capitalized)"
	}

	init(feed: Feed, coordinator: SceneCoordinator?) {
		self.feed = feed
		self.coordinator = coordinator
		self.name = feed.nameForDisplay
		self.customIcon = feed.customIcon
		self.selectedContainer = feed.account?.existingContainers(withFeed: feed).first ?? feed.account
		let initialMode = feed.timelineSortMode
		self.sortMode = initialMode
		if let customField = feed.timelineSortField {
			self.sortField = customField
		} else if let inferred = feed.inferredTimelineSort {
			self.sortField = inferred.field
		} else {
			self.sortField = AppDefaults.shared.timelineSortField
		}
		if let customDir = feed.timelineSortDirection {
			self.sortDirection = customDir
		} else if let inferred = feed.inferredTimelineSort {
			self.sortDirection = inferred.direction
		} else {
			self.sortDirection = AppDefaults.shared.timelineSortDirection
		}
		self.notificationsEnabled = feed.newArticleNotificationsEnabled
		self.fetchedAO3Pages = (feed.ao3SearchFetchedPages ?? []).sorted()
		self.totalAO3Pages = feed.ao3SearchTotalPages
		self.editedURLString = feed.url
		self.rateLimitResumeDate = AO3RateLimit.activeResumeDate()

		observerBag.observe(name: .feedSettingDidChange, object: feed, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated {
				self?.refreshAO3PagesFromFeed()
			}
		}

		observerBag.observe(name: .hostRateLimitDidChange, object: nil, queue: .main) { [weak self] _ in
			Task { @MainActor in
				self?.rateLimitResumeDate = AO3RateLimit.activeResumeDate()
			}
		}
	}

	deinit {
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
		rateLimitResumeDate = AO3RateLimit.activeResumeDate()
		let task = Task { [weak self] in
			guard let self, let count = await self.feed.account?.fetchWorkCountAsync(for: self.feed) else { return }
			guard !Task.isCancelled else { return }
			self.workCount = count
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
		switch sortMode {
		case .fromURL:
			feed.setTimelineSortMode(.fromURL)
		case .global:
			feed.setTimelineSortMode(.global)
		case .custom:
			feed.setTimelineSortMode(.custom, customField: sortField, customDirection: sortDirection)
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
				} else {
					self.notificationsEnabled = self.feed.newArticleNotificationsEnabled
				}
			}
		}
	}

	func validateURL(_ raw: String) -> URLValidationResult {
		let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		let byteCount = trimmed.utf8.count
		guard !trimmed.isEmpty,
		      let parsedURL = AO3Link.parsePreservingExistingPercentEncoding(trimmed),
		      let scheme = parsedURL.scheme?.lowercased(),
		      scheme == "http" || scheme == "https",
		      parsedURL.host?.isEmpty == false else {
			return URLValidationResult(
				isValid: false,
				errorMessage: NSLocalizedString("Enter a valid http:// or https:// URL.", comment: "Edit shelf URL validation"),
				utf8ByteCount: byteCount,
				isAO3Host: false,
				detectedSortLabel: nil,
				canonicalURLString: nil,
				didStripPageParameter: false
			)
		}

		let isAO3 = AO3Link.isAO3Host(parsedURL)
		let canonicalURL = isAO3 ? AO3Link.canonicalListingURL(from: parsedURL) : parsedURL
		let canonicalString = canonicalURL.absoluteString
		let canonicalByteCount = canonicalString.utf8.count
		let didStripPage = isAO3 && (URLComponents(url: parsedURL, resolvingAgainstBaseURL: false)?.queryItems?.contains { $0.name.lowercased() == "page" } ?? false)

		if isAO3 && AO3FilterURLLength.exceedsLimit(canonicalURL) {
			return URLValidationResult(
				isValid: false,
				errorMessage: NSLocalizedString("Exceeds AO3's 4,096-byte filter URL limit.", comment: "Edit shelf URL AO3 length validation"),
				utf8ByteCount: canonicalByteCount,
				isAO3Host: true,
				detectedSortLabel: nil,
				canonicalURLString: canonicalString,
				didStripPageParameter: didStripPage
			)
		}

		if let existing = feed.account?.existingFeed(withURL: canonicalString), existing !== feed {
			return URLValidationResult(
				isValid: false,
				errorMessage: NSLocalizedString("Another shelf already uses this URL.", comment: "Edit shelf URL duplicate validation"),
				utf8ByteCount: canonicalByteCount,
				isAO3Host: isAO3,
				detectedSortLabel: nil,
				canonicalURLString: canonicalString,
				didStripPageParameter: didStripPage
			)
		}

		let detectedLabel: String?
		if let inferred = AO3Link.inferredSortOrder(for: canonicalURL) {
			let field: ArticleSorter.SortField
			switch inferred.column {
			case .author: field = .author
			case .title: field = .title
			case .datePosted, .dateUpdated: field = .date
			case .dateBookmarked: field = .dateBookmarked
			case .wordCount: field = .wordCount
			case .hits: field = .hitCount
			case .kudos: field = .kudosCount
			case .comments: field = .commentCount
			case .bookmarks: field = .bookmarkCount
			}
			let dir: ComparisonResult = inferred.direction == .ascending ? .orderedAscending : .orderedDescending
			detectedLabel = Self.formatSortSummary(field: field, direction: dir)
		} else {
			detectedLabel = nil
		}

		return URLValidationResult(
			isValid: true,
			errorMessage: nil,
			utf8ByteCount: canonicalByteCount,
			isAO3Host: isAO3,
			detectedSortLabel: detectedLabel,
			canonicalURLString: canonicalString,
			didStripPageParameter: didStripPage
		)
	}

	func commitEditedURL() {
		let trimmed = editedURLString.trimmingCharacters(in: .whitespacesAndNewlines)
		let validation = validateURL(trimmed)
		let targetURLString = validation.canonicalURLString ?? trimmed
		guard validation.isValid, targetURLString != feed.url else {
			editedURLString = feed.url
			return
		}
		refreshError = nil
		editedURLString = targetURLString
		fetchedAO3Pages = []
		totalAO3Pages = nil
		feed.account?.repointFeed(feed, to: targetURLString)
		if sortMode == .fromURL && !feed.supportsURLInferredSort {
			sortMode = .global
		}
		guard NetworkMonitor.shared.isConnected else {
			refreshError = NSLocalizedString("URL saved. Connect to the internet to refresh this shelf.", comment: "Shelf inspector offline URL edit notice")
			return
		}
		let task = Task { [weak self] in
			guard let self else { return }
			await self.feed.account?.refreshFeed(self.feed)
		}
		activeTasks.append(task)
	}

	func refreshNow() async {
		guard !isRefreshing, isRSSOrAtomShelf, let account = feed.account else { return }
		refreshError = nil
		guard NetworkMonitor.shared.isConnected else {
			refreshError = NSLocalizedString("You're offline. Connect to the internet to refresh this shelf.", comment: "Shelf inspector offline refresh error")
			return
		}
		isRefreshing = true
		await account.refreshFeed(feed)
		workCount = await account.fetchWorkCountAsync(for: feed)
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
				self.feed.lastCheckDate = Date()
				self.ao3PageInput = ""
				self.workCount = await account.fetchWorkCountAsync(for: self.feed)
			case .cloudflareChallenge(let challengedURL):
				self.challengedAO3URL = challengedURL
				self.pendingChallengedPage = page
				self.showAO3ChallengeAlert = true
			case .registrationRequired, .rateLimited, .notSignedIn, .filtersNotApplied, .networkError:
				self.ao3PageError = outcome.failure?.localizedMessage
			}
		}
		activeTasks.append(task)
	}

	func solveAO3Challenge() {
		guard let challengedURL = challengedAO3URL,
		      let page = pendingChallengedPage,
		      let account = feed.account,
		      let presenter = coordinator?.rootSplitViewController.topmostPresentedViewController else {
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
			guard !Task.isCancelled else { return }
			self.isFetchingAO3Page = false
			switch outcome {
			case .imported, .noResults:
				self.feed.lastCheckDate = Date()
				self.ao3PageInput = ""
				self.challengedAO3URL = nil
				self.pendingChallengedPage = nil
				self.workCount = await account.fetchWorkCountAsync(for: self.feed)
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
		let task = Task { @MainActor [weak self] in
			guard let self else { return }
			if let hasTouched = await self.feed.account?.hasTouchedWorksAsync(for: self.feed) {
				guard !Task.isCancelled else { return }
				self.hasTouchedWorks = hasTouched
			}
			guard !Task.isCancelled else { return }
			self.isShowingDeleteConfirm = true
		}
		activeTasks.append(task)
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

	nonisolated static func formatSortSummary(field: ArticleSorter.SortField, direction: ComparisonResult) -> String {
		let dirLabel = direction == .orderedAscending ? field.ascendingLabel : field.descendingLabel
		return "\(field.displayName) (\(dirLabel))"
	}

	nonisolated static func formatFetchedPages(_ pages: [Int], totalPages: Int?) -> String {
		let sorted = Array(Set(pages)).sorted()
		guard !sorted.isEmpty else {
			return NSLocalizedString("None", comment: "AO3 pages: none")
		}
		var ranges: [String] = []
		var start = sorted[0]
		var prev = sorted[0]
		for page in sorted.dropFirst() {
			if page == prev + 1 {
				prev = page
			} else {
				ranges.append(start == prev ? "\(start)" : "\(start)-\(prev)")
				start = page
				prev = page
			}
		}
		ranges.append(start == prev ? "\(start)" : "\(start)-\(prev)")
		let joined = ranges.joined(separator: ", ")
		if let totalPages {
			return "Pages \(joined) of \(totalPages.formatted())"
		}
		return "Pages \(joined)"
	}
}
