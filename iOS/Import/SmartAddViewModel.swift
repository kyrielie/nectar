//
//  SmartAddViewModel.swift
//  Nectar
//

import UIKit
import SwiftUI
import Account
import AO3Kit

@MainActor
final class SmartAddViewModel: ObservableObject {

	@Published var rawText: String = "" {
		didSet {
			reparse()
		}
	}
	@Published var isEditingText: Bool = false
	@Published var triageResult: LinkTriageParser.Result = LinkTriageParser.parse("")

	@Published var selectedOneTimeIDs: Set<String> = []
	@Published var selectedLiveShelfIDs: Set<String> = []
	@Published var selectedIgnoredIDs: Set<String> = []
	@Published var longURLConfirmedIDs: Set<String> = []

	@Published var shelfTitles: [String: String] = [:]

	@Published var useExistingShelf: Bool = false
	@Published var selectedExistingShelf: Feed?
	@Published var newShelfName: String = "Imported Links"
	@Published var newShelfIcon: CustomIcon?
	@Published var newShelfContainer: Container?
	@Published var fetchMetadataInBackground: Bool = AO3PrefetchNewWorksPreference.isEnabled
	@Published var pasteFeedback: String?

	@Published var isSubmitting: Bool = false
	@Published var hasSubmitted: Bool = false
	@Published var importedFeed: Feed?
	@Published var importedWorkCount: Int = 0
	@Published var importedSeriesCount: Int = 0
	@Published var truncatedSeriesCount: Int = 0
	@Published var liveShelfResults: [SmartAddImportCoordinator.LiveShelfResult] = []

	@Published var queueCompleted: Int = 0
	@Published var queueTotal: Int = 0
	@Published var queueIsDraining: Bool = false
	@Published var queueIsPaused: Bool = false
	@Published var rateLimitResumeDate: Date?
	@Published private(set) var isAO3SignedIn: Bool = AO3SessionStore.isSignedIn

	var hasAnySelection: Bool {
		!selectedOneTimeIDs.isEmpty || !selectedLiveShelfIDs.isEmpty || !selectedIgnoredIDs.isEmpty
	}

	let account: Account
	private var hasCheckedClipboardOnAppear = false
	private var liveShelvesTask: Task<Void, Never>?
	nonisolated(unsafe) private var ao3SessionObserver: NSObjectProtocol?

	init(account: Account, initialText: String? = nil) {
		self.account = account
		self.newShelfContainer = account
		self.rateLimitResumeDate = AO3RateLimit.activeResumeDate()

		let manualShelves = account.manualImportShelves
		if let lastID = AppDefaults.shared.lastImportManualShelfFeedID,
		   let match = manualShelves.first(where: { $0.feedID == lastID }) {
			self.selectedExistingShelf = match
			self.useExistingShelf = true
		} else if let first = manualShelves.first {
			self.selectedExistingShelf = first
		}

		if let initialText, !initialText.isEmpty {
			self.rawText = initialText
			self.hasCheckedClipboardOnAppear = true
		}

		ao3SessionObserver = NotificationCenter.default.addObserver(forName: .ao3SessionDidChange, object: nil, queue: .main) { [weak self] _ in
			Task { @MainActor in
				self?.isAO3SignedIn = AO3SessionStore.isSignedIn
			}
		}
	}

	deinit {
		if let ao3SessionObserver {
			NotificationCenter.default.removeObserver(ao3SessionObserver)
		}
	}

	func checkClipboardOnAppearIfNeeded() {
		guard !hasCheckedClipboardOnAppear else { return }
		hasCheckedClipboardOnAppear = true

		guard UIPasteboard.general.hasURLs,
			  rawText.isEmpty,
			  let text = UIPasteboard.general.string,
			  !text.isEmpty else {
			return
		}
		rawText = text
	}

	func appendPastedText(_ text: String) {
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			pasteFeedback = "Clipboard had no text."
			return
		}
		let beforeCount = triageResult.oneTimeItems.count + triageResult.liveShelves.count + triageResult.ignoredLinks.count
		if rawText.isEmpty {
			rawText = trimmed
		} else {
			rawText += "\n" + trimmed
		}
		let afterCount = triageResult.oneTimeItems.count + triageResult.liveShelves.count + triageResult.ignoredLinks.count
		let added = afterCount - beforeCount
		if added > 0 {
			pasteFeedback = "Added \(added) link(s)."
		} else if afterCount > 0 {
			pasteFeedback = "Link(s) already in list."
		} else {
			pasteFeedback = "No supported links found."
		}
	}

	func clearText() {
		rawText = ""
		pasteFeedback = nil
		isEditingText = false
	}

	func appendTodayDateToShelfName() {
		let formatter = DateFormatter()
		formatter.dateFormat = "yyyy-MM-dd"
		let dateString = formatter.string(from: Date())
		if !newShelfName.contains(dateString) {
			newShelfName = "\(newShelfName.trimmingCharacters(in: .whitespaces)) \(dateString)"
		}
	}

	var showLargeBatchNudge: Bool {
		(fetchMetadataInBackground && selectedOneTimeIDs.count > 10) || selectedLiveShelfIDs.count > 3
	}

	var estimatedBatchSeconds: Int {
		let oneTimeSeconds = fetchMetadataInBackground
			? Int((Double(selectedOneTimeIDs.count) * AO3ImportMetadataQueue.defaultDelayBetweenRequests).rounded())
			: 0
		return oneTimeSeconds + (selectedLiveShelfIDs.count * 4)
	}

	func submit() async {
		guard !isSubmitting else { return }
		isSubmitting = true
		defer { isSubmitting = false }

		let oneTimeSelected = triageResult.oneTimeItems.filter { selectedOneTimeIDs.contains($0.id) }
		if !oneTimeSelected.isEmpty {
			var workLinks: [AO3ImportedLink] = []
			var seriesIDs: [String] = []
			for item in oneTimeSelected {
				switch item.kind {
				case .work(let workID):
					workLinks.append(AO3ImportedLink(permalink: item.url.absoluteString, ao3WorkID: workID))
				case .series(let seriesID):
					seriesIDs.append(seriesID)
				}
			}
			let destination: Account.AO3LinkImportDestination
			if useExistingShelf, let existing = selectedExistingShelf {
				destination = .existingShelf(existing)
			} else {
				let name = newShelfName.trimmingCharacters(in: .whitespacesAndNewlines)
				destination = .newShelf(
					name: name.isEmpty ? "Imported Links" : name,
					container: newShelfContainer ?? account,
					customIcon: newShelfIcon
				)
			}
			let result = await account.importAO3Items(
				workLinks: workLinks,
				seriesIDs: seriesIDs,
				destination: destination,
				fetchMetadataInBackground: fetchMetadataInBackground
			)
			importedWorkCount = result.newWorkCount
			importedSeriesCount = result.importedSeriesCount
			truncatedSeriesCount = result.truncatedSeriesCount
			importedFeed = result.feed
			if let feed = result.feed {
				AppDefaults.shared.lastImportManualShelfFeedID = feed.feedID
			}
		}

		var liveCandidates = triageResult.liveShelves.filter { candidate in
			guard selectedLiveShelfIDs.contains(candidate.id) else { return false }
			if candidate.exceedsLongURLLimit && !longURLConfirmedIDs.contains(candidate.id) {
				return false
			}
			return true
		}

		for ignored in triageResult.ignoredLinks where selectedIgnoredIDs.contains(ignored.id) {
			let exceedsLimit = ignored.url.absoluteString.count > LinkTriageParser.longURLCharacterLimit
			if exceedsLimit && !longURLConfirmedIDs.contains(ignored.id) {
				continue
			}
			liveCandidates.append(LinkTriageParser.LiveShelfCandidate(
				url: ignored.url,
				originalURL: ignored.url,
				suggestedTitle: ignored.url.host() ?? ignored.url.absoluteString,
				requiresAO3SignIn: false,
				exceedsLongURLLimit: exceedsLimit,
				wasNormalizedFromBareProfileOrCollection: false,
				isAutodiscoveryCandidate: true
			))
		}

		if fetchMetadataInBackground {
			await refreshQueueState()
		} else {
			queueCompleted = 0
			queueTotal = 0
			queueIsDraining = false
			queueIsPaused = false
		}

		hasSubmitted = true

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
			let accountRef = account
			liveShelvesTask = Task { @MainActor [weak self] in
				let finalResults = await SmartAddImportCoordinator.createLiveShelvesSerially(
					candidates: liveCandidates,
					titles: titlesSnapshot,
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

	func refreshQueueState() async {
		let queue = AO3ImportMetadataQueue.shared
		queueCompleted = await queue.completedCount
		queueTotal = await queue.totalCount
		queueIsDraining = await queue.isDraining
		queueIsPaused = await queue.isPaused
		rateLimitResumeDate = await queue.cooldownUntil ?? AO3RateLimit.activeResumeDate()
	}

	func togglePauseMetadataQueue() async {
		let queue = AO3ImportMetadataQueue.shared
		if await queue.isPaused {
			await queue.resume()
		} else {
			await queue.pause()
		}
		await refreshQueueState()
	}

	func cancelMetadataQueue() async {
		await AO3ImportMetadataQueue.shared.cancelPending()
		await refreshQueueState()
	}

	private func reparse() {
		let previousOneTimeIDs = Set(triageResult.oneTimeItems.map(\.id))

		let parsed = LinkTriageParser.parse(rawText)
		let newOneTimeIDs = Set(parsed.oneTimeItems.map(\.id))
		let newLiveShelfIDs = Set(parsed.liveShelves.map(\.id))
		let newIgnoredIDs = Set(parsed.ignoredLinks.map(\.id))

		triageResult = parsed
		selectedOneTimeIDs = selectedOneTimeIDs
			.intersection(newOneTimeIDs)
			.union(newOneTimeIDs.subtracting(previousOneTimeIDs))
		// Live/subscribable shelves default to OFF unless the user explicitly toggled one on.
		selectedLiveShelfIDs = selectedLiveShelfIDs
			.intersection(newLiveShelfIDs)
		selectedIgnoredIDs.formIntersection(newIgnoredIDs)
		longURLConfirmedIDs.formIntersection(newLiveShelfIDs.union(newIgnoredIDs))

		for candidate in parsed.liveShelves where shelfTitles[candidate.id] == nil {
			shelfTitles[candidate.id] = candidate.suggestedTitle
		}
	}
}
