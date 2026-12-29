//
//  AO3ImportMetadataQueue.swift
//  Account
//
//  Paced, serialized metadata fetcher for newly-imported AO3 work links.
//  Enforces a 1-slot concurrency cap with a 3.0-second delay between requests,
//  pauses on HTTP 429 cooldowns, and populates article placeholder stubs
//  without downloading or storing chapter bodies.
//

import Foundation
import os
import Articles
import ArticlesDatabase
import ActivityLog
import AO3Kit
import ErrorLog
import RSParser
import RSWeb

public actor AO3ImportMetadataQueue {

	public static let shared = AO3ImportMetadataQueue()

	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Nectar", category: "AO3ImportMetadataQueue")

	public static let defaultDelayBetweenRequests: TimeInterval = 5.5
	public static let maxRateLimitRetriesPerItem: Int = 3

	// MARK: - Notifications

	public static let progressNotification = Notification.Name("AO3ImportMetadataQueueProgressDidChange")
	public static let progressCompletedKey = "completed"
	public static let progressTotalKey = "total"
	public static let progressIsDrainingKey = "isDraining"

	// MARK: - Work Item

	public struct WorkItem: Sendable, Hashable {
		public let workID: String
		public let accountID: String
		public let feedID: String

		public init(workID: String, accountID: String, feedID: String) {
			self.workID = workID
			self.accountID = accountID
			self.feedID = feedID
		}
	}

	// MARK: - State

	private var pending: [WorkItem] = []
	private var queuedWorkIDs: Set<String> = []
	private var rateLimitRetriesByWorkID: [String: Int] = [:]
	public private(set) var completedCount: Int = 0
	public private(set) var totalCount: Int = 0
	public private(set) var isDraining: Bool = false
	public private(set) var isPaused: Bool = false
	private var isManuallyPaused: Bool = false
	private var isPausedForOffline: Bool = false
	public private(set) var cooldownUntil: Date?

	public var delayBetweenRequests: TimeInterval

	public typealias FetchHandler = @Sendable (URL) async throws -> (Data?, HTTPURLResponse?)
	public typealias AccountLookup = @MainActor @Sendable (String) -> Account?
	public typealias ActivityLogProvider = @MainActor @Sendable () -> ActivityLog

	public typealias ConnectivityProvider = @Sendable () -> Bool

	private var customFetchHandler: FetchHandler?
	private let accountLookup: AccountLookup
	private let activityLogProvider: ActivityLogProvider
	private var isConnectedProvider: ConnectivityProvider
	nonisolated(unsafe) private var networkObserver: NSObjectProtocol?

	public init(
		delayBetweenRequests: TimeInterval = defaultDelayBetweenRequests,
		fetchHandler: FetchHandler? = nil,
		accountLookup: @escaping AccountLookup = { AccountManager.shared.existingAccount(accountID: $0) },
		activityLogProvider: @escaping ActivityLogProvider = { ActivityLog.shared },
		isConnectedProvider: @escaping ConnectivityProvider = { NetworkMonitor.shared.isConnected }
	) {
		self.delayBetweenRequests = delayBetweenRequests
		self.customFetchHandler = fetchHandler
		self.accountLookup = accountLookup
		self.activityLogProvider = activityLogProvider
		self.isConnectedProvider = isConnectedProvider
		self.networkObserver = NotificationCenter.default.addObserver(
			forName: .networkStatusDidChange,
			object: nil,
			queue: nil
		) { [weak self] _ in
			Task {
				await self?.handleNetworkStatusChange()
			}
		}
	}

	deinit {
		if let networkObserver {
			NotificationCenter.default.removeObserver(networkObserver)
		}
	}

	private func handleNetworkStatusChange() {
		guard isPausedForOffline, !isManuallyPaused, isConnectedProvider() else { return }
		resume()
	}

	private static func isConnectionError(_ error: Error) -> Bool {
		guard let urlError = error as? URLError else { return false }
		switch urlError.code {
		case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .cannotFindHost, .cannotConnectToHost:
			return true
		default:
			return false
		}
	}

	// MARK: - Enqueue

	/// Enqueues imported work IDs into the metadata queue.
	public func enqueue(workIDs: [String], accountID: String, feedID: String) {
		guard !workIDs.isEmpty else { return }

		if !isDraining && pending.isEmpty {
			completedCount = 0
			totalCount = 0
			queuedWorkIDs.removeAll()
			rateLimitRetriesByWorkID.removeAll()
		}

		var addedCount = 0
		for workID in workIDs {
			guard !queuedWorkIDs.contains(workID) else { continue }
			queuedWorkIDs.insert(workID)
			pending.append(WorkItem(workID: workID, accountID: accountID, feedID: feedID))
			addedCount += 1
		}

		guard addedCount > 0 else { return }
		totalCount += addedCount
		notifyProgress()

		if !isDraining {
			isDraining = true
			drainTask = Task {
				await drain()
			}
		}
	}

	public func pause() {
		isManuallyPaused = true
		isPaused = true
		notifyProgress()
	}

	public func resume() {
		isManuallyPaused = false
		isPausedForOffline = false
		isPaused = false
		notifyProgress()
		if !isDraining && !pending.isEmpty {
			isDraining = true
			drainTask = Task {
				await drain()
			}
		}
	}

	public func pauseForBackground() {
		isPaused = true
		notifyProgress()
	}

	public func resumeFromBackground() {
		guard !isManuallyPaused else { return }
		resume()
	}

	private var drainTask: Task<Void, Never>?

	public func cancelPending() {
		pending.removeAll()
		queuedWorkIDs.removeAll()
		rateLimitRetriesByWorkID.removeAll()
		drainTask?.cancel()
		drainTask = nil
		isPaused = false
		isManuallyPaused = false
		isPausedForOffline = false
		notifyProgress()
	}

	// MARK: - Drain Loop

	private func drain() async {
		defer {
			isDraining = false
			drainTask = nil
			notifyProgress()
			if !pending.isEmpty && !isPaused {
				isDraining = true
				drainTask = Task {
					await drain()
				}
			}
		}

		drainLoop: while !pending.isEmpty {
			if Task.isCancelled || isPaused {
				break
			}

			// 1. Wait for any active 429 cooldown to clear before sending the request
			_ = await waitForCooldownIfNeeded()

			if Task.isCancelled || isPaused {
				break
			}

			if !isConnectedProvider() {
				isPausedForOffline = true
				isPaused = true
				notifyProgress()
				break
			}

			let item = pending.removeFirst()
			let outcome = await fetchAndProcess(item: item)
			switch outcome {
			case .completed:
				rateLimitRetriesByWorkID.removeValue(forKey: item.workID)
				completedCount += 1
				notifyProgress()
			case .requeuedForRateLimit:
				let retries = (rateLimitRetriesByWorkID[item.workID] ?? 0) + 1
				if retries > Self.maxRateLimitRetriesPerItem {
					rateLimitRetriesByWorkID.removeValue(forKey: item.workID)
					completedCount += 1
					Self.logger.warning("AO3ImportMetadataQueue dropping work \(item.workID, privacy: .public) after \(Self.maxRateLimitRetriesPerItem) rate-limit retries")
					notifyProgress()
				} else {
					rateLimitRetriesByWorkID[item.workID] = retries
					pending.insert(item, at: 0)
					notifyProgress()
					let didWaitForCooldown = await waitForCooldownIfNeeded()
					if !didWaitForCooldown && !Task.isCancelled && !isPaused {
						let fallbackDelay = max(delayBetweenRequests, 0.05)
						do {
							try await Task.sleep(nanoseconds: UInt64(fallbackDelay * 1_000_000_000))
						} catch {
							break drainLoop
						}
					}
					continue
				}
			case .pausedForOffline:
				pending.insert(item, at: 0)
				isPausedForOffline = true
				isPaused = true
				notifyProgress()
				break drainLoop
			}

			// 2. Pace between requests: delayBetweenRequests + 0.0...1.5s jitter
			if !pending.isEmpty && !isPaused {
				let jitter = delayBetweenRequests > 0 ? Double.random(in: 0.0...1.5) : 0
				let totalDelay = delayBetweenRequests + jitter
				do {
					try await Task.sleep(nanoseconds: UInt64(totalDelay * 1_000_000_000))
				} catch {
					break // Cancelled
				}
			}
		}
	}

	@discardableResult
	private func waitForCooldownIfNeeded() async -> Bool {
		var didWait = false
		while true {
			let resumeDate = await MainActor.run {
				AO3RateLimit.activeResumeDate()
			}
			guard let resumeDate, resumeDate > Date() else {
				cooldownUntil = nil
				return didWait
			}
			cooldownUntil = resumeDate
			let waitTime = resumeDate.timeIntervalSince(Date())
			Self.logger.info("AO3ImportMetadataQueue paused for rate limit cooldown: waiting \(waitTime, format: .fixed(precision: 1))s until \(resumeDate)")
			do {
				try await Task.sleep(nanoseconds: UInt64(waitTime * 1_000_000_000))
				didWait = true
			} catch {
				return didWait
			}
		}
	}

	private enum FetchItemOutcome {
		case completed
		case requeuedForRateLimit
		case pausedForOffline
	}

	private enum PerformFetchResult {
		case httpResponse(Data?, HTTPURLResponse?)
		case rateLimited(until: Date)
	}

	private func fetchAndProcess(item: WorkItem) async -> FetchItemOutcome {
		guard let url = AO3Link.workURL(id: item.workID, fullWork: false, adultView: true) else {
			Self.logger.warning("Invalid work ID: \(item.workID, privacy: .public)")
			return .completed
		}

		let activityLogProvider = self.activityLogProvider
		let activityID = await MainActor.run {
			let activityLog = activityLogProvider()
			let id = activityLog.createActivity(owner: .app, kind: .downloadHTMLMetadata(urlString: url.absoluteString), detail: item.workID)
			activityLog.didStart(id: id)
			return id
		}

		do {
			let fetchResult = try await performFetch(url: url)
			let data: Data?
			let response: HTTPURLResponse?

			switch fetchResult {
			case .rateLimited(let until):
				Self.logger.warning("AO3ImportMetadataQueue received 429 for work \(item.workID, privacy: .public); re-queueing")
				cooldownUntil = until
				await MainActor.run {
					activityLogProvider().didComplete(id: activityID, message: "Rate limited, queued to retry", durationIsSignificant: false)
				}
				return .requeuedForRateLimit
			case .httpResponse(let fetchedData, let httpResponse):
				data = fetchedData
				response = httpResponse
			}

			if let response, response.statusCode == 429 {
				Self.logger.warning("AO3ImportMetadataQueue received 429 for work \(item.workID, privacy: .public); re-queueing")
				let resumeDate: Date? = await MainActor.run {
					if response.value(forHTTPHeaderField: "Retry-After") == nil,
					   let existingResume = AO3RateLimit.activeResumeDate() {
						return existingResume
					}
					return AO3RateLimit.record(url: url, response: response)
				}
				if let resumeDate {
					cooldownUntil = resumeDate
				}
				await MainActor.run {
					activityLogProvider().didComplete(id: activityID, message: "Rate limited, queued to retry", durationIsSignificant: false)
				}
				return .requeuedForRateLimit
			}

			guard let data, let html = String(data: data, encoding: .utf8) else {
				queuedWorkIDs.remove(item.workID)
				await MainActor.run {
					activityLogProvider().didComplete(id: activityID, message: "Empty response", durationIsSignificant: false)
				}
				return .completed
			}

			if AO3WorkPageClassifier.isInterstitial(html) {
				queuedWorkIDs.remove(item.workID)
				Self.logger.info("Skipping metadata update for work \(item.workID, privacy: .public): received interstitial page")
				await MainActor.run {
					activityLogProvider().didComplete(id: activityID, message: "Interstitial page", durationIsSignificant: false)
				}
				return .completed
			}

			guard let metadata = AO3ChapterHTMLExtractor.extractLightweightMetadata(fromWorkPageHTML: html) else {
				queuedWorkIDs.remove(item.workID)
				Self.logger.info("Could not extract metadata for work \(item.workID, privacy: .public)")
				await MainActor.run {
					activityLogProvider().didComplete(id: activityID, message: "Metadata unavailable", durationIsSignificant: false)
				}
				return .completed
			}

			await applyMetadata(metadata, for: item)
			await MainActor.run {
				activityLogProvider().didComplete(id: activityID, message: metadata.title)
			}
		} catch {
			if Self.isConnectionError(error) || !isConnectedProvider() {
				Self.logger.info("AO3ImportMetadataQueue pausing for offline error on work \(item.workID, privacy: .public): \(error.localizedDescription, privacy: .public)")
				await MainActor.run {
					activityLogProvider().didFail(id: activityID, error: error)
				}
				return .pausedForOffline
			}
			queuedWorkIDs.remove(item.workID)
			Self.logger.error("Error fetching metadata for work \(item.workID, privacy: .public): \(error.localizedDescription, privacy: .public)")
			await MainActor.run {
				activityLogProvider().didFail(id: activityID, error: error)
			}
			ErrorLogNotification.post(sourceName: "AO3", sourceID: .ao3, operation: "Fetching metadata for work \(item.workID)", error: error)
		}
		return .completed
	}

	private func performFetch(url: URL) async throws -> PerformFetchResult {
		if let customFetchHandler {
			let (data, response) = try await customFetchHandler(url)
			return .httpResponse(data, response)
		}

		let isSignedIn = await MainActor.run { AO3SessionStore.isSignedIn }
		if isSignedIn {
			let result = try await AO3AuthenticatedFetcher.fetch(url)
			switch result {
			case .response(let data, let response):
				return .httpResponse(data, response)
			case .rateLimited(let until):
				return .rateLimited(until: until)
			case .noSession:
				break
			}
		}

		// Production anonymous transport: routed through coordinator for global AO3 pacing and slot bounding
		let downloadResponse = try await AO3RequestCoordinator.shared.execute(
			key: AO3RequestKey(url: url, method: .get, sessionScope: .guest),
			policy: .defaultPaced
		) {
			try await Downloader.shared.download(url, shouldCache: { data, _ in
				guard let data, let html = String(data: data, encoding: .utf8) else { return true }
				return !AO3WorkPageClassifier.isInterstitial(html)
			})
		}
		return .httpResponse(downloadResponse.data, downloadResponse.response as? HTTPURLResponse)
	}

	@MainActor
	private func applyMetadata(_ metadata: AO3LightweightMetadata, for item: WorkItem) async {
		guard let account = accountLookup(item.accountID) else {
			return
		}

		let articles = await account.fetchArticlesAsync(bookKeys: ["ao3-work:\(item.workID)"])
		guard let existingArticle = articles.first(where: { $0.feedID == item.feedID }) else {
			return
		}

		let updatedItem = AO3ImportedWorkParsedItem.build(
			workID: item.workID,
			metadata: metadata,
			existing: existingArticle,
			syncServiceID: existingArticle.articleID,
			uniqueID: existingArticle.uniqueID,
			feedURL: item.feedID,
			url: existingArticle.rawLink ?? "https://archiveofourown.org/works/\(item.workID)",
			externalURL: existingArticle.rawExternalLink
		)

		let articleChanges = await account.updateAsync(feedID: item.feedID, parsedItems: [updatedItem], deleteOlder: false)
		account.sendNotificationAbout(articleChanges)
	}

	private func notifyProgress() {
		let completed = completedCount
		let total = totalCount
		let draining = isDraining
		Task { @MainActor in
			NotificationCenter.default.post(
				name: Self.progressNotification,
				object: nil,
				userInfo: [
					Self.progressCompletedKey: completed,
					Self.progressTotalKey: total,
					Self.progressIsDrainingKey: draining
				]
			)
		}
	}
}

// MARK: - Test Hooks

extension AO3ImportMetadataQueue {

	public func pendingCountForTesting() -> Int {
		pending.count
	}

	public func setCustomFetchHandlerForTesting(_ handler: FetchHandler?) {
		self.customFetchHandler = handler
	}

	public func setDelayBetweenRequestsForTesting(_ delay: TimeInterval) {
		self.delayBetweenRequests = delay
	}

	public func setIsConnectedProviderForTesting(_ provider: ConnectivityProvider?) {
		self.isConnectedProvider = provider ?? { NetworkMonitor.shared.isConnected }
	}

	public func resetForTesting() {
		pending.removeAll()
		queuedWorkIDs.removeAll()
		rateLimitRetriesByWorkID.removeAll()
		completedCount = 0
		totalCount = 0
		isDraining = false
		isPaused = false
		isManuallyPaused = false
		isPausedForOffline = false
		delayBetweenRequests = Self.defaultDelayBetweenRequests
		customFetchHandler = nil
		isConnectedProvider = { NetworkMonitor.shared.isConnected }
	}
}
