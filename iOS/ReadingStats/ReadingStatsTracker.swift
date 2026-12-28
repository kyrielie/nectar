import Foundation
import ReadingStats
import UIKit
import Articles
import Account

@MainActor final class ReadingStatsTracker {
	static let shared = ReadingStatsTracker()
	static var now: () -> Date = { Date() }
	static var maxWordsPerMinute: Double { ReadingStatsEngine.maxWordsPerMinute }

	typealias ArticleSnapshot = ReadingStatsArticle

	private let ticker = ForegroundTicker(interval: 5, tolerance: 1.0)
	private let activeTime = ActiveTimeAccumulator(isActive: UIApplication.shared.applicationState != .background, maxCreditPerTick: 12)
	private var session = ReadingStatsSession()

	private var cachedProgressByBookKey: [String: Double]?
	private var cachedDailyHistory: [String: ReadingStatsDailyEntry]?
	private var cachedDailyWords: [String: Int]?
	private var cachedAllTimeWords: Int?
	private var isProgressDirty = false
	private var isDailyHistoryDirty = false
	private var isDailyWordsDirty = false
	private var isAllTimeWordsDirty = false
	private var hasPendingChanges: Bool {
		isProgressDirty || isDailyHistoryDirty || isDailyWordsDirty || isAllTimeWordsDirty
	}
	private var lastFlushDate: Date?
	private static let flushInterval: TimeInterval = 15

	private var activeArticleID: String?
	private var activeArticleTitle: String?
	private var activeArticleAuthor: String?
	private var pendingActivityWords = 0
	private var pendingActivitySeconds = 0
	private var pendingActivityStartDate: Date?
	private var pendingActivityStartProgress: Double?
	private var pendingActivityEndProgress: Double?

	private init() {}

	func start() {
		ticker.start(target: self, tick: #selector(tick), willResignActive: #selector(willResignActive), didBecomeActive: #selector(didBecomeActive)) {
			if UIApplication.shared.applicationState != .background {
				activeTime.becomeActive(now: Self.now())
			}
		}
		refreshTickerPolicy()
	}

	func refreshTickerPolicy() {
		let shouldRun = AppDefaults.shared.readingStatsTrackingEnabled && session.article != nil && session.isSessionActive
		let wasRunning = ticker.isRunning
		ticker.setPolicyPaused(!shouldRun)
		if shouldRun, !wasRunning, UIApplication.shared.applicationState != .background {
			activeTime.becomeActive(now: Self.now())
		}
	}

	/// Called with a non-provisional article to start (or continue) a
	/// session; called with `nil` or a different bookKey to end one.
	/// `WebViewController` withholds `recordProgress` calls while its own
	/// `isContentProvisional` guard is set, so a session never starts
	/// against stub content -- that's enforced at the call site, not here.
	func setArticle(_ article: Article?) {
		guard let article, !GuideSampleWork.isSampleArticle(article), let wordCount = article.wordCount, wordCount > 0 else {
			flushActivitySession()
			session.endSession()
			session.article = nil
			activeArticleID = nil
			activeArticleTitle = nil
			activeArticleAuthor = nil
			flushPendingStats()
			refreshTickerPolicy()
			return
		}
		let key = article.bookKey.isEmpty ? article.articleID : article.bookKey
		if key != session.article?.bookKey {
			flushActivitySession()
			session.endSession()
			flushPendingStats()
		}
		activeArticleID = article.articleID
		activeArticleTitle = article.title
		activeArticleAuthor = article.authors?.compactMap(\.name).sorted().joined(separator: ", ")
		session.article = ReadingStatsArticle(
			bookKey: key,
			wordCount: wordCount,
			fandoms: article.fandoms ?? [],
			tags: article.additionalTags ?? [],
			relationships: article.relationships ?? []
		)
		let persistedHighWater = progressByBookKeyCache()[key]
		session.sessionBaseline = ReadingStatsEngine.computeBaseline(
			articleReadingProgress: article.status.readingProgress,
			persistedHighWaterMark: persistedHighWater
		)
		if session.sessionStartProgress == nil {
			session.sessionStartProgress = session.sessionBaseline
			session.sessionCreditedWords = 0
			session.sessionStartDate = Self.now()
		}
		refreshTickerPolicy()
	}

	func recordProgress(_ progress: Double) {
		guard AppDefaults.shared.readingStatsTrackingEnabled,
		      let article = session.article else { return }

		let now = Self.now()
		var progressByKey = progressByBookKeyCache()
		let persistedHighWater = progressByKey[article.bookKey]

		let sampleResult = ReadingStatsEngine.processSample(
			session: &session,
			progress: progress,
			now: now,
			persistedHighWaterMark: persistedHighWater
		)
		if !ticker.isRunning {
			refreshTickerPolicy()
		}
		guard let result = sampleResult else { return }

		let words = result.words
		let clamped = result.clampedProgress

		progressByKey[article.bookKey] = max(progressByKey[article.bookKey] ?? 0, clamped)
		cachedProgressByBookKey = progressByKey
		isProgressDirty = true

		var history = dailyHistoryCache()
		let key = ReadingStatsEngine.dateKey(now)
		var entry = history[key] ?? ReadingStatsDailyEntry()
		entry.wordsRead += words
		for fandom in article.fandoms { entry.wordsByFandom[fandom, default: 0] += words }
		for tag in article.tags { entry.wordsByTag[tag, default: 0] += words }
		for relationship in article.relationships { entry.wordsByRelationship[relationship, default: 0] += words }

		if result.isCompleted {
			entry.completedBookKeys.insert(article.bookKey)
			for fandom in article.fandoms { entry.worksByFandom[fandom, default: []].insert(article.bookKey) }
			for tag in article.tags { entry.worksByTag[tag, default: []].insert(article.bookKey) }
			for relationship in article.relationships { entry.worksByRelationship[relationship, default: []].insert(article.bookKey) }
		}
		history[key] = entry
		cachedDailyHistory = history
		isDailyHistoryDirty = true

		var dailyWords = dailyWordsCache()
		dailyWords[key, default: 0] += words
		cachedDailyWords = dailyWords
		isDailyWordsDirty = true

		cachedAllTimeWords = allTimeWordsCache() + words
		isAllTimeWordsDirty = true

		if pendingActivityStartDate == nil {
			pendingActivityStartDate = now
			pendingActivityStartProgress = session.sessionStartProgress
		}
		pendingActivityWords += words
		pendingActivityEndProgress = clamped
	}

	private func flushActivitySession() {
		guard pendingActivityWords > 0 || pendingActivitySeconds > 0,
		      let workID = activeArticleID else {
			pendingActivityWords = 0
			pendingActivitySeconds = 0
			pendingActivityStartDate = nil
			pendingActivityStartProgress = nil
			pendingActivityEndProgress = nil
			return
		}
		let now = Self.now()
		let startedAt = pendingActivityStartDate ?? now
		ActivityHistoryRecorder.recordSession(
			workID: workID,
			bookKey: session.article?.bookKey,
			occurredAt: startedAt,
			endedAt: now,
			percentStart: pendingActivityStartProgress,
			percentEnd: pendingActivityEndProgress,
			wordsReadDelta: pendingActivityWords,
			activeSecondsDelta: pendingActivitySeconds,
			title: activeArticleTitle,
			author: activeArticleAuthor
		)
		pendingActivityWords = 0
		pendingActivitySeconds = 0
		pendingActivityStartDate = nil
		pendingActivityStartProgress = nil
		pendingActivityEndProgress = nil
	}

	func flushPendingStats() {
		flushActivitySession()
		guard hasPendingChanges else { return }
		if isProgressDirty, let progressByKey = cachedProgressByBookKey {
			let trimmed = AppDefaults.trimmedProgressByBookKey(progressByKey)
			cachedProgressByBookKey = trimmed
			AppDefaults.shared.readingStatsProgressByBookKey = trimmed
		}
		if isDailyHistoryDirty, let history = cachedDailyHistory {
			AppDefaults.shared.readingStatsDailyHistory = history
		}
		if isDailyWordsDirty, let dailyWords = cachedDailyWords {
			AppDefaults.shared.readingStatsDailyWords = dailyWords
		}
		if isAllTimeWordsDirty, let allTimeWords = cachedAllTimeWords {
			AppDefaults.shared.readingStatsAllTimeWords = allTimeWords
		}
		isProgressDirty = false
		isDailyHistoryDirty = false
		isDailyWordsDirty = false
		isAllTimeWordsDirty = false
		lastFlushDate = Self.now()
		NotificationCenter.default.post(name: .readingStatsDidChange, object: self)
	}

	func discardPendingStats() {
		cachedProgressByBookKey = nil
		cachedDailyHistory = nil
		cachedDailyWords = nil
		cachedAllTimeWords = nil
		isProgressDirty = false
		isDailyHistoryDirty = false
		isDailyWordsDirty = false
		isAllTimeWordsDirty = false
		lastFlushDate = nil
		pendingActivityWords = 0
		pendingActivitySeconds = 0
		pendingActivityStartDate = nil
		pendingActivityStartProgress = nil
		pendingActivityEndProgress = nil
	}

	private func progressByBookKeyCache() -> [String: Double] {
		if let cachedProgressByBookKey { return cachedProgressByBookKey }
		let loaded = AppDefaults.shared.readingStatsProgressByBookKey
		cachedProgressByBookKey = loaded
		return loaded
	}

	private func dailyHistoryCache() -> [String: ReadingStatsDailyEntry] {
		if let cachedDailyHistory { return cachedDailyHistory }
		let loaded = AppDefaults.shared.readingStatsDailyHistory
		cachedDailyHistory = loaded
		return loaded
	}

	private func dailyWordsCache() -> [String: Int] {
		if let cachedDailyWords { return cachedDailyWords }
		let loaded = AppDefaults.shared.readingStatsDailyWords
		cachedDailyWords = loaded
		return loaded
	}

	private func allTimeWordsCache() -> Int {
		if let cachedAllTimeWords { return cachedAllTimeWords }
		let loaded = AppDefaults.shared.readingStatsAllTimeWords
		cachedAllTimeWords = loaded
		return loaded
	}

	@objc private func willResignActive() {
		tick()
		activeTime.resignActive()
		session.endSession()
		flushPendingStats()
	}

	@objc private func didBecomeActive() {
		activeTime.becomeActive(now: Self.now())
		tick()
	}

	@objc private func tick() {
		guard AppDefaults.shared.readingStatsTrackingEnabled, session.article != nil else {
			refreshTickerPolicy()
			return
		}
		let now = Self.now()

		// Idle-session end: no scroll sample in the idle window means
		// the session is over even though the app is still foregrounded.
		if ReadingStatsEngine.shouldEndIdleSession(session: session, now: now) {
			session.endSession()
			flushPendingStats()
			refreshTickerPolicy()
		}

		guard let elapsed = activeTime.tick(now: now) else { return }

		// Interaction-gated seconds: only credit active time if
		// there's been a scroll sample within the idle window.
		guard ReadingStatsEngine.isInteractionActive(session: session, now: now) else { return }

		var history = dailyHistoryCache()
		let key = ReadingStatsEngine.dateKey(now)
		var entry = history[key] ?? ReadingStatsDailyEntry()
		entry.secondsActive += elapsed
		history[key] = entry
		cachedDailyHistory = history
		isDailyHistoryDirty = true

		if pendingActivityStartDate == nil {
			pendingActivityStartDate = now
			pendingActivityStartProgress = session.sessionStartProgress
		}
		pendingActivitySeconds += elapsed

		if let lastFlushDate, now.timeIntervalSince(lastFlushDate) < Self.flushInterval {
			return
		}
		flushPendingStats()
	}

#if DEBUG
	var isTickerRunningForTesting: Bool {
		ticker.isRunning
	}

	func tickForTesting() {
		tick()
	}

	func becomeActiveForTesting(now: Date) {
		activeTime.becomeActive(now: now)
	}

	func resignActiveForTesting() {
		willResignActive()
	}

	func resetForTesting() {
		session = ReadingStatsSession()
		discardPendingStats()
		activeTime.resetForTesting(isActive: UIApplication.shared.applicationState != .background)
		refreshTickerPolicy()
	}
#endif
}
