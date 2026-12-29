//
//  SmartAddViewModel.swift
//  Nectar
//

import UIKit
import SwiftUI
import Account
import ActivityLog
import Articles
import AO3Kit
import RSWeb

@MainActor
final class SmartAddViewModel: ObservableObject {

	enum ResolvedItemState: Equatable {
		case work(AO3LightweightMetadata)
		case series(AO3SeriesListingExtractor.SeriesOverview)
		case requiresSignIn
		case failed(String)
	}

	enum ResolutionState: Equatable {
		case idle
		case running(completed: Int, total: Int)
		case paused(completed: Int, total: Int)
		case rateLimited(completed: Int, total: Int, resumeDate: Date?)
	}

	enum WorksImportStatus: Equatable {
		case none
		case saving
		case expandingSeries(processed: Int, total: Int)
		case rateLimited(unprocessedSeries: Int, resumeDate: Date?)
		case done(newWorks: Int, existingWorks: Int, seriesProcessed: Int)
	}

	struct Toast: Identifiable, Equatable {
		let id = UUID()
		let message: String
	}

	typealias WorkFetcher = @Sendable (String) async -> Result<AO3LightweightMetadata, AO3FetchFailure>
	typealias SeriesFetcher = @Sendable (String) async -> Result<AO3SeriesListingExtractor.SeriesOverview, AO3FetchFailure>

	@Published var rawText: String = "" {
		didSet {
			reparse()
		}
	}
	@Published var triageResult: LinkTriageParser.Result = LinkTriageParser.parse("")

	@Published var selectedOneTimeIDs: Set<String> = []
	@Published var selectedLiveShelfIDs: Set<String> = []
	@Published var selectedIgnoredIDs: Set<String> = []

	@Published var shelfTitles: [String: String] = [:]
	private(set) var userEditedShelfTitleIDs: Set<String> = []

	@Published var useExistingShelf: Bool = false
	@Published var selectedExistingShelf: Feed?
	@Published var newShelfName: String = "Imported Links"
	@Published var newShelfIcon: CustomIcon?
	@Published var newShelfContainer: Container?

	@Published private(set) var resolvedItems: [String: ResolvedItemState] = [:]
	@Published private(set) var resolution: ResolutionState = .idle
	@Published private(set) var worksImportStatus: WorksImportStatus = .none
	@Published private(set) var targetShelfDisplayName: String = ""
	@Published private(set) var unprocessedSeriesIDs: [String] = []
	@Published private(set) var unprocessedSeriesStartPage: Int = 1
	@Published var toast: Toast?
	@Published private(set) var pasteStatusMessage: String?
	@Published private(set) var pasteStatusIsWarning: Bool = false
	@Published private(set) var recentlyAddedIDs: Set<String> = []
	@Published private(set) var rawTextScrollNonce: Int = 0

	private var batchOrderByID: [String: Int] = [:]
	private var nextBatchSequence: Int = 0

	@Published var isSubmitting: Bool = false
	@Published var hasSubmitted: Bool = false
	@Published var importedFeed: Feed?
	@Published var importedWorkCount: Int = 0
	@Published var importedExistingWorkCount: Int = 0
	@Published var importedSeriesCount: Int = 0
	@Published var truncatedSeriesCount: Int = 0
	@Published var liveShelfResults: [SmartAddImportCoordinator.LiveShelfResult] = []

	@Published var rateLimitResumeDate: Date?
	@Published private(set) var isAO3SignedIn: Bool = AO3SessionStore.isSignedIn

	var displayedOneTimeItems: [LinkTriageParser.OneTimeItem] {
		let indexed = Array(triageResult.oneTimeItems.enumerated())
		return indexed.sorted { lhs, rhs in
			let lhsBatch = batchOrderByID[lhs.element.id] ?? 0
			let rhsBatch = batchOrderByID[rhs.element.id] ?? 0
			if lhsBatch != rhsBatch {
				return lhsBatch > rhsBatch
			}
			return lhs.offset < rhs.offset
		}.map(\.element)
	}

	var selectedTotalCount: Int {
		let liveCount = triageResult.liveShelves.filter { !$0.exceedsLongURLLimit && selectedLiveShelfIDs.contains($0.id) }.count
		let ignoredCount = triageResult.ignoredLinks.filter { !$0.exceedsLongURLLimit && selectedIgnoredIDs.contains($0.id) }.count
		return selectedOneTimeIDs.count + liveCount + ignoredCount
	}

	var hasAnySelection: Bool {
		selectedTotalCount > 0
	}

	var hasUnresolvedSelectedOneTimeItems: Bool {
		triageResult.oneTimeItems.contains { item in
			selectedOneTimeIDs.contains(item.id) && isEligibleForResolution(item)
		}
	}

	var showLargeBatchNudge: Bool {
		validSelectedLiveShelfCount > 3
	}

	var estimatedBatchSeconds: Int {
		validSelectedLiveShelfCount * 4
	}

	var isImportInFlight: Bool {
		if isSubmitting {
			return true
		}
		if liveShelfResults.contains(where: {
			if case .pending = $0.outcome { return true }
			return false
		}) {
			return true
		}
		switch worksImportStatus {
		case .saving, .expandingSeries:
			return true
		case .none, .rateLimited, .done:
			return false
		}
	}

	let account: Account
	private let workFetcher: WorkFetcher
	private let seriesFetcher: SeriesFetcher
	private let isConnected: @MainActor () -> Bool
	private var hasCheckedClipboardOnAppear = false
	private var isRetryingImport = false
	nonisolated(unsafe) private var liveShelvesTask: Task<Void, Never>?
	private var pendingResolutionItems: [LinkTriageParser.OneTimeItem] = []
	private var resolutionCompleted: Int = 0
	private var resolutionTotal: Int = 0
	nonisolated(unsafe) private var resolutionTask: Task<Void, Never>?
	nonisolated(unsafe) private var toastTask: Task<Void, Never>?
	private let observerBag = ObserverBag()

	init(
		account: Account,
		initialText: String? = nil,
		preferredManualShelf: Feed? = nil,
		workFetcher: @escaping WorkFetcher = { await AO3LightweightMetadataFetcher.fetchWorkMetadata(workID: $0) },
		seriesFetcher: @escaping SeriesFetcher = { await AO3SeriesListingFetcher.fetchSeriesOverview(ao3SeriesID: $0) },
		isConnected: @escaping @MainActor () -> Bool = { NetworkMonitor.shared.isConnected }
	) {
		self.account = account
		self.workFetcher = workFetcher
		self.seriesFetcher = seriesFetcher
		self.isConnected = isConnected
		self.newShelfContainer = account
		self.rateLimitResumeDate = AO3RateLimit.activeResumeDate()

		let manualShelves = account.manualImportShelves
		if let preferredManualShelf, preferredManualShelf.isManualImportShelf {
			self.selectedExistingShelf = preferredManualShelf
			self.useExistingShelf = true
		} else if let lastID = AppDefaults.shared.lastImportManualShelfFeedID,
		   let match = manualShelves.first(where: { $0.feedID == lastID }) {
			self.selectedExistingShelf = match
			self.useExistingShelf = true
		} else if let first = manualShelves.first {
			self.selectedExistingShelf = first
		}

		if let initialText, !initialText.isEmpty {
			self.rawText = initialText
			self.hasCheckedClipboardOnAppear = true
			reparse()
		}

		observerBag.observe(name: .ao3SessionDidChange, object: nil, queue: .main) { [weak self] _ in
			Task { @MainActor in
				self?.isAO3SignedIn = AO3SessionStore.isSignedIn
			}
		}

		observerBag.observe(name: .hostRateLimitDidChange, object: nil, queue: .main) { [weak self] _ in
			Task { @MainActor in
				self?.refreshRateLimitState()
			}
		}
	}

	deinit {
		liveShelvesTask?.cancel()
		resolutionTask?.cancel()
		toastTask?.cancel()
	}

	// MARK: - Input & Selection

	func appendPastedText(_ text: String) {
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		let incoming = LinkTriageParser.parse(trimmed)
		guard !incoming.isEmpty else {
			Haptics.notification(.warning)
			pasteStatusIsWarning = true
			pasteStatusMessage = "No supported links found"
			return
		}

		let currentIDs = Set(triageResult.oneTimeItems.map(\.id))
			.union(triageResult.liveShelves.map(\.id))
			.union(triageResult.ignoredLinks.map(\.id))
		let incomingIDs = Set(incoming.oneTimeItems.map(\.id))
			.union(incoming.liveShelves.map(\.id))
			.union(incoming.ignoredLinks.map(\.id))

		let addedIDs = incomingIDs.subtracting(currentIDs)
		let duplicateCount = incomingIDs.intersection(currentIDs).count

		if addedIDs.isEmpty {
			Haptics.notification(.warning)
			pasteStatusIsWarning = true
			pasteStatusMessage = "Link(s) already in list"
			return
		}

		nextBatchSequence += 1
		for id in addedIDs {
			batchOrderByID[id] = nextBatchSequence
		}
		recentlyAddedIDs = addedIDs

		if rawText.isEmpty {
			rawText = trimmed
		} else {
			rawText += "\n" + trimmed
		}
		rawTextScrollNonce += 1

		Haptics.notification(.success)
		pasteStatusIsWarning = false
		let noun = addedIDs.count == 1 ? "link" : "links"
		if duplicateCount > 0 {
			pasteStatusMessage = "Added \(addedIDs.count) \(noun) (\(duplicateCount) skipped)"
		} else {
			pasteStatusMessage = "Added \(addedIDs.count) \(noun)"
		}
	}

	func clearText() {
		Haptics.impact(.light)
		rawText = ""
		recentlyAddedIDs = []
		batchOrderByID = [:]
		pasteStatusMessage = nil
		pasteStatusIsWarning = false
		cancelResolution()
	}

	func toggleOneTime(_ id: String) {
		Haptics.selection()
		if selectedOneTimeIDs.contains(id) {
			selectedOneTimeIDs.remove(id)
		} else {
			selectedOneTimeIDs.insert(id)
		}
	}

	func toggleLiveShelf(_ candidate: LinkTriageParser.LiveShelfCandidate) {
		guard !candidate.exceedsLongURLLimit else { return }
		Haptics.selection()
		if selectedLiveShelfIDs.contains(candidate.id) {
			selectedLiveShelfIDs.remove(candidate.id)
		} else {
			selectedLiveShelfIDs.insert(candidate.id)
		}
	}

	func toggleIgnored(_ link: LinkTriageParser.IgnoredLink) {
		guard !link.exceedsLongURLLimit else { return }
		if selectedIgnoredIDs.contains(link.id) {
			selectedIgnoredIDs.remove(link.id)
		} else {
			selectedIgnoredIDs.insert(link.id)
		}
	}

	func appendTodayDateToShelfName() {
		let formatter = DateFormatter()
		formatter.dateFormat = "yyyy-MM-dd"
		let dateString = formatter.string(from: Date())
		if !newShelfName.contains(dateString) {
			newShelfName = "\(newShelfName.trimmingCharacters(in: .whitespaces)) \(dateString)"
		}
	}

	// MARK: - In-Triage Metadata Resolution

	func startResolution() {
		let eligible = triageResult.oneTimeItems.filter { item in
			selectedOneTimeIDs.contains(item.id) && isEligibleForResolution(item)
		}
		guard !eligible.isEmpty else { return }

		pendingResolutionItems = eligible
		resolutionCompleted = 0
		resolutionTotal = eligible.count
		resolution = .running(completed: 0, total: resolutionTotal)
		runResolution()
	}

	func pauseResolution() {
		guard case .running(let completed, let total) = resolution else { return }
		resolution = .paused(completed: completed, total: total)
	}

	func resumeResolution() {
		guard case .paused(let completed, let total) = resolution else { return }
		resolution = .running(completed: completed, total: total)
		runResolution()
	}

	func retryRemainingResolution() {
		guard case .rateLimited(let completed, let total, _) = resolution else { return }
		refreshRateLimitState()
		if let resume = AO3RateLimit.activeResumeDate(), resume > Date() {
			showToast("AO3 is still rate limited until \(resume.formatted(date: .omitted, time: .shortened))")
			return
		}
		resolution = .running(completed: completed, total: total)
		runResolution()
	}

	func cancelResolution() {
		resolutionTask?.cancel()
		resolutionTask = nil
		pendingResolutionItems.removeAll()
		resolution = .idle
	}

	func refreshRateLimitState() {
		rateLimitResumeDate = AO3RateLimit.activeResumeDate()
	}

	func awaitResolutionForTesting() async {
		await resolutionTask?.value
	}

	// MARK: - Submit & Post-Import

	func submit() async {
		guard !isSubmitting else { return }
		isSubmitting = true
		defer { isSubmitting = false }

		cancelResolution()
		hasSubmitted = true

		let oneTimeSelected = triageResult.oneTimeItems.filter { selectedOneTimeIDs.contains($0.id) }
		if !oneTimeSelected.isEmpty {
			var workLinks: [AO3ImportedLink] = []
			var seriesIDs: [String] = []
			var resolvedWorkMetadata: [String: AO3LightweightMetadata] = [:]

			for item in oneTimeSelected {
				switch item.kind {
				case .work(let workID):
					workLinks.append(AO3ImportedLink(permalink: item.url.absoluteString, ao3WorkID: workID))
					if case .work(let metadata) = resolvedItems[item.id] {
						resolvedWorkMetadata[workID] = metadata
					}
				case .series(let seriesID):
					seriesIDs.append(seriesID)
				}
			}

			let destination: Account.AO3LinkImportDestination
			let fallbackShelfName: String
			if useExistingShelf, let existing = selectedExistingShelf {
				destination = .existingShelf(existing)
				fallbackShelfName = existing.nameForDisplay
			} else {
				let name = newShelfName.trimmingCharacters(in: .whitespacesAndNewlines)
				let resolvedName = name.isEmpty ? "Imported Links" : name
				destination = .newShelf(
					name: resolvedName,
					container: newShelfContainer ?? account,
					customIcon: newShelfIcon
				)
				fallbackShelfName = resolvedName
			}

			targetShelfDisplayName = fallbackShelfName
			if !workLinks.isEmpty {
				worksImportStatus = .saving
			} else {
				worksImportStatus = .expandingSeries(processed: 0, total: seriesIDs.count)
			}

			let result = await ActivityLog.shared.logActivity(
				owner: .app,
				kind: .importAO3Links,
				detail: fallbackShelfName,
				successMessage: { importResult in
					"\(importResult.newWorkCount) new, \(importResult.existingWorkCount) existing"
				}
			// swiftlint:disable:next multiple_closures_with_trailing_closure
			) {
				await account.importAO3Items(
					workLinks: workLinks,
					seriesIDs: seriesIDs,
					resolvedWorkMetadata: resolvedWorkMetadata,
					destination: destination,
					expandSeries: true,
					fetchMetadataInBackground: false,
					onSeriesProcessed: { [weak self] processed, total in
						self?.worksImportStatus = .expandingSeries(processed: processed, total: total)
					}
				)
			}

			importedWorkCount = result.newWorkCount
			importedExistingWorkCount = result.existingWorkCount
			importedSeriesCount = result.importedSeriesCount
			truncatedSeriesCount = result.truncatedSeriesCount
			importedFeed = result.feed
			targetShelfDisplayName = result.feed?.nameForDisplay ?? fallbackShelfName
			unprocessedSeriesIDs = result.unprocessedSeriesIDs
			unprocessedSeriesStartPage = result.firstUnprocessedSeriesStartPage

			if let feed = result.feed {
				AppDefaults.shared.lastImportManualShelfFeedID = feed.feedID
			}
			if result.newWorkCount > 0 || result.importedSeriesCount > 0 {
				var recordedWorkID: String?
				var recordedBookKey: String?
				var recordedTitle = result.feed?.nameForDisplay ?? fallbackShelfName
				var recordedAuthor: String?
				if workLinks.count == 1, seriesIDs.isEmpty,
				   let singleWork = workLinks.first,
				   let bookKey = AO3Link.workBookKey(forWorkID: singleWork.ao3WorkID) {
					recordedBookKey = bookKey
					let matches = await account.fetchArticlesAsync(bookKeys: [bookKey])
					let imported = matches.first(where: { $0.feedID == result.feed?.feedID }) ?? matches.first
					if let imported {
						recordedWorkID = imported.articleID
						if let title = imported.title, !title.isEmpty {
							recordedTitle = title
						}
						recordedAuthor = Self.recordedAuthorName(for: imported)
					}
				}
				ActivityHistoryRecorder.recordImport(
					source: "Smart Add",
					workID: recordedWorkID,
					bookKey: recordedBookKey,
					title: recordedTitle,
					author: recordedAuthor
				)
			}

			if !result.unprocessedSeriesIDs.isEmpty {
				refreshRateLimitState()
				Haptics.notification(.warning)
			worksImportStatus = .rateLimited(
					unprocessedSeries: result.unprocessedSeriesIDs.count,
					resumeDate: AO3RateLimit.activeResumeDate()
				)
			} else {
				Haptics.notification(.success)
			worksImportStatus = .done(
					newWorks: result.newWorkCount,
					existingWorks: result.existingWorkCount,
					seriesProcessed: result.importedSeriesCount
				)
			}
		}

		var liveCandidates = triageResult.liveShelves.filter { candidate in
			!candidate.exceedsLongURLLimit && selectedLiveShelfIDs.contains(candidate.id)
		}

		for ignored in triageResult.ignoredLinks where !ignored.exceedsLongURLLimit && selectedIgnoredIDs.contains(ignored.id) {
			liveCandidates.append(LinkTriageParser.LiveShelfCandidate(
				url: ignored.url,
				originalURL: ignored.url,
				suggestedTitle: ignored.url.host() ?? ignored.url.absoluteString,
				requiresAO3SignIn: false,
				exceedsLongURLLimit: false,
				wasNormalizedFromBareProfileOrCollection: false,
				isAutodiscoveryCandidate: true
			))
		}

		if !liveCandidates.isEmpty {
			liveShelfResults = liveCandidates.map { candidate in
				let title = shelfTitles[candidate.id]?.trimmingCharacters(in: .whitespacesAndNewlines)
				let resolvedTitle = (title?.isEmpty == false ? title! : candidate.suggestedTitle)
				return SmartAddImportCoordinator.LiveShelfResult(
					id: candidate.id,
					url: candidate.url,
					title: resolvedTitle,
					outcome: .pending
				)
			}
			let titlesSnapshot = shelfTitles
			let editedTitleIDsSnapshot = userEditedShelfTitleIDs
			let accountRef = account
			liveShelvesTask?.cancel()
			liveShelvesTask = Task { @MainActor [weak self] in
				let finalResults = await SmartAddImportCoordinator.createLiveShelvesSerially(
					candidates: liveCandidates,
					titles: titlesSnapshot,
					userEditedTitleIDs: editedTitleIDsSnapshot,
					containers: [:],
					icons: [:],
					account: accountRef
				) { [weak self] updated in
					self?.liveShelfResults = updated
				}
				self?.liveShelfResults = finalResults
			}
		}
	}

	func retryRemainingImport() async {
		guard !isRetryingImport, !unprocessedSeriesIDs.isEmpty, let feed = importedFeed else { return }
		guard isConnected() else {
			showToast(NSLocalizedString("You're offline. Connect to the internet to retry.", comment: "SmartAdd retry offline toast"))
			return
		}
		isRetryingImport = true
		defer { isRetryingImport = false }
		refreshRateLimitState()
		if let resume = AO3RateLimit.activeResumeDate(), resume > Date() {
			showToast("AO3 is still rate limited until \(resume.formatted(date: .omitted, time: .shortened))")
			return
		}

		let remaining = unprocessedSeriesIDs
		let startPage = unprocessedSeriesStartPage
		worksImportStatus = .expandingSeries(processed: 0, total: remaining.count)

		let result = await account.importAO3Items(
			workLinks: [],
			seriesIDs: remaining,
			destination: .existingShelf(feed),
			expandSeries: true,
			fetchMetadataInBackground: false,
			firstSeriesStartPage: startPage,
			onSeriesProcessed: { [weak self] processed, total in
				self?.worksImportStatus = .expandingSeries(processed: processed, total: total)
			}
		)

		importedWorkCount += result.newWorkCount
		importedExistingWorkCount += result.existingWorkCount
		importedSeriesCount += result.importedSeriesCount
		truncatedSeriesCount += result.truncatedSeriesCount
		unprocessedSeriesIDs = result.unprocessedSeriesIDs
		unprocessedSeriesStartPage = result.firstUnprocessedSeriesStartPage

		if !result.unprocessedSeriesIDs.isEmpty {
			refreshRateLimitState()
			Haptics.notification(.warning)
			worksImportStatus = .rateLimited(
				unprocessedSeries: result.unprocessedSeriesIDs.count,
				resumeDate: AO3RateLimit.activeResumeDate()
			)
		} else {
			Haptics.notification(.success)
			worksImportStatus = .done(
				newWorks: importedWorkCount,
				existingWorks: importedExistingWorkCount,
				seriesProcessed: importedSeriesCount
			)
		}
	}

	static func recordedAuthorName(for article: Article) -> String? {
		let authorNames = article.authors?.compactMap(\.name).filter { !$0.isEmpty }.sorted() ?? []
		return authorNames.isEmpty ? nil : authorNames.joined(separator: ", ")
	}

	func resetToEmpty() {
		guard !isImportInFlight else { return }
		cancelResolution()

		if let feed = importedFeed {
			useExistingShelf = true
			selectedExistingShelf = feed
		}
		importedFeed = nil
		rawText = ""
		hasSubmitted = false
		resolvedItems = [:]
		liveShelfResults = []
		worksImportStatus = .none
		unprocessedSeriesIDs = []
		unprocessedSeriesStartPage = 1
		importedWorkCount = 0
		importedExistingWorkCount = 0
		importedSeriesCount = 0
		truncatedSeriesCount = 0
		targetShelfDisplayName = ""
		selectedOneTimeIDs.removeAll()
		selectedLiveShelfIDs.removeAll()
		selectedIgnoredIDs.removeAll()
	}

	// MARK: - Private

	private var validSelectedLiveShelfCount: Int {
		triageResult.liveShelves.filter { !$0.exceedsLongURLLimit && selectedLiveShelfIDs.contains($0.id) }.count
	}

	private func isEligibleForResolution(_ item: LinkTriageParser.OneTimeItem) -> Bool {
		switch resolvedItems[item.id] {
		case nil, .failed:
			return true
		case .requiresSignIn:
			return isAO3SignedIn
		case .work, .series:
			return false
		}
	}

	private func runResolution() {
		resolutionTask?.cancel()
		resolutionTask = Task { @MainActor [weak self] in
			while let self, !Task.isCancelled {
				guard case .running = self.resolution else { return }
				guard let item = self.pendingResolutionItems.first else {
					self.resolution = .idle
					return
				}

				guard self.isConnected() else {
					self.resolution = .paused(completed: self.resolutionCompleted, total: self.resolutionTotal)
					self.showToast(NSLocalizedString("Paused while offline.", comment: "SmartAdd offline pause toast"))
					return
				}

				guard self.selectedOneTimeIDs.contains(item.id),
				      self.triageResult.oneTimeItems.contains(where: { $0.id == item.id }) else {
					self.pendingResolutionItems.removeFirst()
					continue
				}

				switch item.kind {
				case .work(let workID):
					let result = await self.workFetcher(workID)
					guard !Task.isCancelled else { return }
					if !self.applyWorkResolution(result, for: item) {
						return
					}
				case .series(let seriesID):
					let result = await self.seriesFetcher(seriesID)
					guard !Task.isCancelled else { return }
					if !self.applySeriesResolution(result, for: item) {
						return
					}
				}

				if self.pendingResolutionItems.isEmpty {
					self.resolution = .idle
					return
				}
				if case .paused = self.resolution {
					self.resolution = .paused(completed: self.resolutionCompleted, total: self.resolutionTotal)
					return
				}
				self.resolution = .running(completed: self.resolutionCompleted, total: self.resolutionTotal)
			}
		}
	}

	private func applyWorkResolution(
		_ result: Result<AO3LightweightMetadata, AO3FetchFailure>,
		for item: LinkTriageParser.OneTimeItem
	) -> Bool {
		switch result {
		case .success(let metadata):
			resolvedItems[item.id] = .work(metadata)
			popResolvedHead(matching: item.id)
			resolutionCompleted += 1
			return true
		case .failure(let failure):
			switch failure {
			case .rateLimited(let until):
				refreshRateLimitState()
				resolution = .rateLimited(
					completed: resolutionCompleted,
					total: resolutionTotal,
					resumeDate: until ?? AO3RateLimit.activeResumeDate()
				)
				return false
			case .network:
				resolution = .paused(completed: resolutionCompleted, total: resolutionTotal)
				showToast(NSLocalizedString("Paused while offline.", comment: "SmartAdd offline pause toast"))
				return false
			case .registrationRequired, .sessionEnded, .signInRequired:
				resolvedItems[item.id] = .requiresSignIn
				popResolvedHead(matching: item.id)
				resolutionCompleted += 1
				return true
			default:
				resolvedItems[item.id] = .failed(failure.localizedMessage)
				popResolvedHead(matching: item.id)
				resolutionCompleted += 1
				return true
			}
		}
	}

	private func applySeriesResolution(
		_ result: Result<AO3SeriesListingExtractor.SeriesOverview, AO3FetchFailure>,
		for item: LinkTriageParser.OneTimeItem
	) -> Bool {
		switch result {
		case .success(let overview):
			resolvedItems[item.id] = .series(overview)
			popResolvedHead(matching: item.id)
			resolutionCompleted += 1
			return true
		case .failure(let failure):
			switch failure {
			case .rateLimited(let until):
				refreshRateLimitState()
				resolution = .rateLimited(
					completed: resolutionCompleted,
					total: resolutionTotal,
					resumeDate: until ?? AO3RateLimit.activeResumeDate()
				)
				return false
			case .network:
				resolution = .paused(completed: resolutionCompleted, total: resolutionTotal)
				showToast(NSLocalizedString("Paused while offline.", comment: "SmartAdd offline pause toast"))
				return false
			case .registrationRequired, .sessionEnded, .signInRequired:
				resolvedItems[item.id] = .requiresSignIn
				popResolvedHead(matching: item.id)
				resolutionCompleted += 1
				return true
			default:
				break
			}
			resolvedItems[item.id] = .failed(failure.localizedMessage)
			popResolvedHead(matching: item.id)
			resolutionCompleted += 1
			return true
		}
	}

	private func popResolvedHead(matching id: String) {
		if pendingResolutionItems.first?.id == id {
			pendingResolutionItems.removeFirst()
		} else {
			pendingResolutionItems.removeAll { $0.id == id }
		}
	}

	func dismissToast() {
		toastTask?.cancel()
		toastTask = nil
		toast = nil
	}

	private func showToast(_ message: String) {
		let next = Toast(message: message)
		toast = next
		toastTask?.cancel()
		toastTask = Task { @MainActor [weak self] in
			try? await Task.sleep(nanoseconds: 2_400_000_000)
			guard !Task.isCancelled, self?.toast?.id == next.id else { return }
			self?.toast = nil
		}
	}

	private func reparse() {
		let previousOneTimeIDs = Set(triageResult.oneTimeItems.map(\.id))
		let previousLiveShelfIDs = Set(triageResult.liveShelves.map(\.id))

		let parsed = LinkTriageParser.parse(rawText)
		let newOneTimeIDs = Set(parsed.oneTimeItems.map(\.id))
		let validLiveShelfIDs = Set(parsed.liveShelves.filter { !$0.exceedsLongURLLimit }.map(\.id))
		let validIgnoredIDs = Set(parsed.ignoredLinks.filter { !$0.exceedsLongURLLimit }.map(\.id))

		triageResult = parsed
		selectedOneTimeIDs = selectedOneTimeIDs
			.intersection(newOneTimeIDs)
			.union(newOneTimeIDs.subtracting(previousOneTimeIDs))

		selectedLiveShelfIDs.formIntersection(validLiveShelfIDs)
		if parsed.liveShelves.count == 1,
		   let single = parsed.liveShelves.first,
		   !single.exceedsLongURLLimit,
		   !previousLiveShelfIDs.contains(single.id) {
			selectedLiveShelfIDs.insert(single.id)
		}

		selectedIgnoredIDs.formIntersection(validIgnoredIDs)
		pendingResolutionItems.removeAll { !newOneTimeIDs.contains($0.id) }

		for candidate in parsed.liveShelves where shelfTitles[candidate.id] == nil {
			shelfTitles[candidate.id] = candidate.suggestedTitle
		}
	}

	func setShelfTitle(_ title: String, for candidate: LinkTriageParser.LiveShelfCandidate) {
		shelfTitles[candidate.id] = title
		let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed.isEmpty || trimmed == candidate.suggestedTitle {
			userEditedShelfTitleIDs.remove(candidate.id)
		} else {
			userEditedShelfTitleIDs.insert(candidate.id)
		}
	}
}
