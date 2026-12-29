//
//  AmbrosiaPrefetchQueue.swift
//  Account
//
//  LAN background pre-caching queue for Ambrosia v3 `?mode=summary` shelves.
//  Runs up to 3 concurrent requests with zero artificial sleep and trips a
//  fail-fast circuit breaker after 2 consecutive connection-level failures so
//  an asleep or unreachable Mac stops background prefetching immediately.
//

import Foundation
import Articles

actor AmbrosiaPrefetchQueue {

	static let shared = AmbrosiaPrefetchQueue()

	static let maxConcurrentFetches = 3
	static let circuitBreakerFailureThreshold = 2

	typealias FetchExecutor = @Sendable (Article) async -> Result<AmbrosiaContentFetcher.FetchOutcome, AmbrosiaContentFetcher.FetchError>

	private var pending: [Article] = []
	private var queuedArticleIDs: Set<String> = []
	private var isDraining = false
	private var consecutiveConnectionFailures = 0
	private var isCircuitOpen = false
	private var cycleGeneration: UInt64 = 0
	private var executor: FetchExecutor

	init(executor: @escaping FetchExecutor = { article in
		await AmbrosiaContentFetcher.shared.fetch(for: article, forceUpdateCheck: false)
	}) {
		self.executor = executor
	}

	func resetForNewRefreshCycle() {
		cycleGeneration &+= 1
		consecutiveConnectionFailures = 0
		isCircuitOpen = false
	}

	func circuitStateForTesting() -> (isOpen: Bool, consecutiveFailures: Int, pendingCount: Int) {
		(isCircuitOpen, consecutiveConnectionFailures, pending.count)
	}

	@discardableResult
	func enqueue(_ articles: [Article]) -> Set<String> {
		guard AmbrosiaFeedPreferences.lanAutoPrefetchEnabled, !isCircuitOpen, !articles.isEmpty else {
			return []
		}
		var acceptedIDs = Set<String>()
		for article in articles {
			guard article.ambrosiaContentURL != nil,
			      !article.hasContent,
			      !queuedArticleIDs.contains(article.articleID) else {
				continue
			}
			queuedArticleIDs.insert(article.articleID)
			pending.append(article)
			acceptedIDs.insert(article.articleID)
		}
		guard !acceptedIDs.isEmpty else {
			return []
		}
		if !isDraining {
			isDraining = true
			Task {
				await drain()
			}
		}
		return acceptedIDs
	}

	func drainNowForTesting() async {
		if !isDraining {
			isDraining = true
			await drain()
		}
	}

	private func drain() async {
		defer {
			isDraining = false
		}

		while !pending.isEmpty && !isCircuitOpen {
			let batchCount = min(Self.maxConcurrentFetches, pending.count)
			let batch = Array(pending.prefix(batchCount))
			pending.removeFirst(batchCount)
			let currentExecutor = executor
			let batchGeneration = cycleGeneration

			let results = await withTaskGroup(of: Result<AmbrosiaContentFetcher.FetchOutcome, AmbrosiaContentFetcher.FetchError>.self) { group in
				for article in batch {
					group.addTask {
						await currentExecutor(article)
					}
				}
				var collected: [Result<AmbrosiaContentFetcher.FetchOutcome, AmbrosiaContentFetcher.FetchError>] = []
				for await result in group {
					collected.append(result)
				}
				return collected
			}

			for article in batch {
				queuedArticleIDs.remove(article.articleID)
			}

			// Ignore results from a prior refresh cycle so stale connection
			// failures cannot immediately trip a freshly reset circuit breaker.
			guard batchGeneration == cycleGeneration else {
				continue
			}

			resultLoop: for result in results {
				switch result {
				case .success:
					consecutiveConnectionFailures = 0
				case .failure(let error) where error.isConnectionFailure:
					consecutiveConnectionFailures += 1
					if consecutiveConnectionFailures >= Self.circuitBreakerFailureThreshold {
						isCircuitOpen = true
						pending.removeAll()
						queuedArticleIDs.removeAll()
						break resultLoop
					}
				case .failure:
					// Per-book HTTP 404/410/503 does not indicate an unreachable host.
					break
				}
			}
		}
	}
}
