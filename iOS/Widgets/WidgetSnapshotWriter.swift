//
//  WidgetSnapshotWriter.swift
//  Nectar
//

import Account
import AppChrome
import Articles
import CryptoKit
import ErrorLog
import Foundation
import ReadingStats
import ReadingTime
import RSCore
import UIKit
import WidgetKit

// MARK: - Widget Kind Identifiers

public enum WidgetKindID {
	public static let currentlyReading = "com.kyrielie.nectar.widgets.currently-reading"
	public static let dailyReading     = "com.kyrielie.nectar.widgets.daily-reading"
	public static let readingInsights  = "com.kyrielie.nectar.widgets.reading-insights"
	public static let plainSentence    = "com.kyrielie.nectar.widgets.plain-sentence"
	public static let readLater        = "com.kyrielie.nectar.widgets.read-later"
	public static let randomBook       = "com.kyrielie.nectar.widgets.random-book"
	public static let randomTag        = "com.kyrielie.nectar.widgets.random-tag"

	public static let rotatingKinds: [String] = [
		plainSentence,
		randomBook,
		readLater,
		randomTag
	]
}

// MARK: - WidgetSnapshotWriter

/// Coalesces library and reading-stats updates over an 8-second debounce window
/// (300ms for style-only changes), enforces `WidgetRatingCeiling` privacy rules,
/// and writes `widget_snapshot.json` atomically to the shared App Group container
/// only when the normalized SHA-256 content hash changes.
@MainActor
final class WidgetSnapshotWriter {

	static let shared = WidgetSnapshotWriter()

	var hasPendingWrite: Bool { debounceTask != nil }
	var hasPendingStyleWrite: Bool { styleDebounceTask != nil }
	var hasPendingStatsWrite: Bool { statsDebounceTask != nil }

	private let debounceNanoseconds: UInt64
	private let styleDebounceNanoseconds: UInt64
	private let statsDebounceNanoseconds: UInt64
	private let onReloadTimelines: ([String]?) -> Void
	private var debounceTask: Task<Void, Never>?
	private var pendingKinds: Set<String> = []
	private var reloadAllPending = false
	private var styleDebounceTask: Task<Void, Never>?
	private var pendingStyleKinds: Set<String> = []
	private var reloadAllStylePending = false
	private var statsDebounceTask: Task<Void, Never>?
	private var pendingStatsKinds: Set<String> = []
	private var reloadAllStatsPending = false
	private var lastContentHash: String?
	private(set) var lastWrittenSnapshot: WidgetSnapshot?
	private var writeGeneration: UInt64 = 0
	private var observerTokens: [NSObjectProtocol] = []
	private var isObserving = false
	private var backgroundFlushTaskID: UIBackgroundTaskIdentifier = .invalid
	private var hasLoggedUnavailableContainer = false
	private var isDrainingPendingActions = false
	private var cachedCompletedWorksYear: Int?
	private var cachedCompletedWorksCount: Int?

	init(
		debounceNanoseconds: UInt64 = 8_000_000_000,
		styleDebounceNanoseconds: UInt64 = 300_000_000,
		statsDebounceNanoseconds: UInt64 = 500_000_000,
		onReloadTimelines: (([String]?) -> Void)? = nil
	) {
		self.debounceNanoseconds = debounceNanoseconds
		self.styleDebounceNanoseconds = styleDebounceNanoseconds
		self.statsDebounceNanoseconds = statsDebounceNanoseconds
		self.onReloadTimelines = onReloadTimelines ?? { kinds in
			if let kinds, !kinds.isEmpty {
				for kind in kinds {
					WidgetCenter.shared.reloadTimelines(ofKind: kind)
				}
			} else {
				WidgetCenter.shared.reloadAllTimelines()
			}
		}
	}

	func startObservingIfNeeded() {
		guard !isObserving, !Platform.isRunningUnitTests else { return }
		isObserving = true

		let dataRoutes: [(Notification.Name, [String]?)] = [
			(.AccountDidDownloadArticles, nil),
			(.TagIgnoreRulesDidChange, nil),
			(.StatusesDidChange, [
				WidgetKindID.currentlyReading,
				WidgetKindID.readLater,
				WidgetKindID.randomBook
			]),
			(.ReadingProgressDidChange, [WidgetKindID.currentlyReading]),
			(.BookOpenedDidChange, [WidgetKindID.currentlyReading]),
			(.AnnotationsDidChange, [WidgetKindID.plainSentence])
		]
		for (name, kinds) in dataRoutes {
			let token = NotificationCenter.default.addObserver(
				forName: name,
				object: nil,
				queue: .main
			) { [weak self] _ in
				guard let self else { return }
				Task { @MainActor in
					self.scheduleWrite(affectedKinds: kinds)
				}
			}
			observerTokens.append(token)
		}

		let styleNames: [Notification.Name] = [
			.accentColorDidChange,
			.highlightPaletteDidChange,
			.badgeColorModeDidChange
		]
		for name in styleNames {
			let token = NotificationCenter.default.addObserver(
				forName: name,
				object: nil,
				queue: .main
			) { [weak self] _ in
				guard let self else { return }
				Task { @MainActor in
					self.scheduleStyleRefresh()
				}
			}
			observerTokens.append(token)
		}

		let statsRoutes: [(Notification.Name, [String], UInt64)] = [
			(.readingStatsDidChange, [WidgetKindID.dailyReading, WidgetKindID.readingInsights], debounceNanoseconds),
			(.readingTimeUsageDidChange, [WidgetKindID.dailyReading], debounceNanoseconds),
			(.readingGoalDidChange, [WidgetKindID.dailyReading, WidgetKindID.readingInsights], statsDebounceNanoseconds),
			(.readingTimeSettingsDidChange, [WidgetKindID.dailyReading], statsDebounceNanoseconds),
			(.readingTimeLimitReached, [WidgetKindID.dailyReading], statsDebounceNanoseconds),
			(.readingTimeEnforcementDidClear, [WidgetKindID.dailyReading], statsDebounceNanoseconds)
		]
		for (name, kinds, delay) in statsRoutes {
			let token = NotificationCenter.default.addObserver(
				forName: name,
				object: nil,
				queue: .main
			) { [weak self] _ in
				guard let self else { return }
				Task { @MainActor in
					self.scheduleStatsRefresh(affectedKinds: kinds, debounceNanoseconds: delay)
				}
			}
			observerTokens.append(token)
		}

		let dayChangedToken = NotificationCenter.default.addObserver(
			forName: .NSCalendarDayChanged,
			object: nil,
			queue: .main
		) { [weak self] _ in
			guard let self else { return }
			Task { @MainActor in
				let kinds = WidgetKindID.rotatingKinds + [
					WidgetKindID.dailyReading,
					WidgetKindID.readingInsights
				]
				self.scheduleWrite(affectedKinds: kinds)
			}
		}
		observerTokens.append(dayChangedToken)

		let backgroundToken = NotificationCenter.default.addObserver(
			forName: .appDidGoToBackground,
			object: nil,
			queue: .main
		) { [weak self] _ in
			guard let self else { return }
			Task { @MainActor in
				self.endBackgroundFlushTask()
				self.backgroundFlushTaskID = UIApplication.shared.beginBackgroundTask(withName: "WidgetSnapshotFlush") { [weak self] in
					Task { @MainActor in
						self?.endBackgroundFlushTask()
					}
				}
				defer { self.endBackgroundFlushTask() }
				if self.hasPendingWrite || self.lastWrittenSnapshot == nil {
					await self.flushNow()
				} else {
					if self.hasPendingStatsWrite {
						await self.flushTodayStatsOnly()
					}
					if self.hasPendingStyleWrite {
						await self.flushStyleOnly()
					}
				}
			}
		}
		observerTokens.append(backgroundToken)
	}

	private func endBackgroundFlushTask() {
		guard backgroundFlushTaskID != .invalid else { return }
		let id = backgroundFlushTaskID
		backgroundFlushTaskID = .invalid
		UIApplication.shared.endBackgroundTask(id)
	}

	func scheduleWrite(affectedKinds: [String]? = nil) {
		if let affectedKinds {
			pendingKinds.formUnion(affectedKinds)
		} else {
			reloadAllPending = true
		}
		debounceTask?.cancel()
		debounceTask = Task { @MainActor [weak self] in
			do {
				try await Task.sleep(nanoseconds: self?.debounceNanoseconds ?? 8_000_000_000)
			} catch {
				return
			}
			guard let self, !Task.isCancelled else { return }
			self.debounceTask = nil
			let kinds = self.reloadAllPending ? nil : Array(self.pendingKinds)
			await self.flushNow(affectedKinds: kinds)
		}
	}

	func scheduleStyleRefresh(affectedKinds: [String]? = nil) {
		if let affectedKinds {
			pendingStyleKinds.formUnion(affectedKinds)
		} else {
			reloadAllStylePending = true
		}
		styleDebounceTask?.cancel()
		styleDebounceTask = Task { @MainActor [weak self] in
			do {
				try await Task.sleep(nanoseconds: self?.styleDebounceNanoseconds ?? 300_000_000)
			} catch {
				return
			}
			guard let self, !Task.isCancelled else { return }
			self.styleDebounceTask = nil
			let kinds = self.reloadAllStylePending ? nil : Array(self.pendingStyleKinds)
			await self.flushStyleOnly(affectedKinds: kinds)
		}
	}

	/// Rewrites only `snapshot.theme` on the cached snapshot with zero SQLite queries.
	func flushStyleOnly(affectedKinds: [String]? = nil, force: Bool = false) async {
		styleDebounceTask?.cancel()
		styleDebounceTask = nil
		let generation = writeGeneration

		let kindsToReload = reloadAllStylePending
			? nil
			: (affectedKinds ?? (pendingStyleKinds.isEmpty ? nil : Array(pendingStyleKinds)))
		pendingStyleKinds.removeAll()
		reloadAllStylePending = false

		if await drainPendingActionsToDatabase() {
			await flushNow(affectedKinds: kindsToReload, force: true)
			return
		}

		guard let base = lastWrittenSnapshot ?? WidgetSnapshotStore.load() else {
			return
		}
		let updated = base.withTheme(buildThemeSnapshot())
		guard generation == writeGeneration else { return }
		await writeCanonicalSnapshot(updated, affectedKinds: kindsToReload, force: force, expectedGeneration: generation)
	}

	func scheduleStatsRefresh(affectedKinds: [String]? = nil, debounceNanoseconds: UInt64? = nil) {
		if let affectedKinds {
			pendingStatsKinds.formUnion(affectedKinds)
		} else {
			reloadAllStatsPending = true
		}
		let delay = debounceNanoseconds ?? self.debounceNanoseconds
		statsDebounceTask?.cancel()
		statsDebounceTask = Task { @MainActor [weak self] in
			do {
				try await Task.sleep(nanoseconds: delay)
			} catch {
				return
			}
			guard let self, !Task.isCancelled else { return }
			self.statsDebounceTask = nil
			let kinds = self.reloadAllStatsPending ? nil : Array(self.pendingStatsKinds)
			await self.flushTodayStatsOnly(affectedKinds: kinds)
		}
	}

	/// Rewrites only `snapshot.today` and `snapshot.insights` on the cached snapshot with zero SQLite queries.
	func flushTodayStatsOnly(affectedKinds: [String]? = nil, force: Bool = false) async {
		statsDebounceTask?.cancel()
		statsDebounceTask = nil
		let generation = writeGeneration

		let kindsToReload = reloadAllStatsPending
			? nil
			: (affectedKinds ?? (pendingStatsKinds.isEmpty ? nil : Array(pendingStatsKinds)))
		pendingStatsKinds.removeAll()
		reloadAllStatsPending = false

		if await drainPendingActionsToDatabase() {
			await flushNow(affectedKinds: kindsToReload, force: true)
			return
		}

		guard let base = lastWrittenSnapshot ?? WidgetSnapshotStore.load() else {
			await flushNow(affectedKinds: kindsToReload, force: force)
			return
		}
		let now = Date()
		let calendar = Calendar.current
		let currentYear = calendar.component(.year, from: now)
		let completedWorks = cachedCompletedWorksYear == currentYear ? cachedCompletedWorksCount : nil
		let (todayStats, insights) = buildReadingStatsSnapshot(
			now: now,
			calendar: calendar,
			currentYearCompletedWorks: completedWorks
		)
		let updated = base.withTodayStats(todayStats, insights: insights)
		guard generation == writeGeneration else { return }
		await writeCanonicalSnapshot(updated, affectedKinds: kindsToReload, force: force, expectedGeneration: generation)
	}

	/// Drains pending interactive toggles written by `NectarWidgets` into `ArticlesDatabase`
	/// via `Account.markArticles`, then flushes a fresh canonical snapshot if any actions ran.
	func drainPendingActionsAndRefreshIfNeeded() async {
		let didDrain = await drainPendingActionsToDatabase()
		if didDrain {
			await flushNow(force: true)
			return
		}
		guard WidgetAppGroup.containerURL != nil else { return }
		let existing = lastWrittenSnapshot ?? WidgetSnapshotStore.load()
		if existing == nil {
			await flushNow(force: true)
		} else if let existing, !Calendar.current.isDate(existing.generatedAt, inSameDayAs: Date()) {
			let kinds = WidgetKindID.rotatingKinds + [
				WidgetKindID.dailyReading,
				WidgetKindID.readingInsights
			]
			await flushNow(affectedKinds: kinds, force: true)
		}
	}

	@discardableResult
	private func drainPendingActionsToDatabase() async -> Bool {
		guard !isDrainingPendingActions,
		      !Platform.isRunningUnitTests,
		      WidgetAppGroup.containerURL != nil else {
			return false
		}
		isDrainingPendingActions = true
		defer { isDrainingPendingActions = false }

		let extensionErrors = WidgetSnapshotStore.drainErrors()
		for record in extensionErrors {
			let error = NSError(
				domain: "com.kyrielie.nectar.widgets",
				code: 2,
				userInfo: [NSLocalizedDescriptionKey: record.message]
			)
			ErrorLogNotification.post(
				sourceName: "Widgets",
				sourceID: .widgets,
				operation: record.operation,
				error: error
			)
		}

		let actions = WidgetSnapshotStore.drainPendingActions()
		guard !actions.isEmpty else {
			return false
		}

		let accounts = AccountManager.shared.activeAccounts
		for pending in actions {
			let idSet: Set<String> = [pending.articleID]
			var matched: (Account, Article)?
			for account in accounts {
				if let article = await account.fetchArticlesAsync(articleIDs: idSet, includeContent: false).first {
					matched = (account, article)
					break
				}
			}
			guard let (account, article) = matched else {
				continue
			}
			do {
				switch pending.action {
				case .toggleLike:
					try await account.markArticles(articleIDs: idSet, statusKey: .loved, flag: !article.status.loved)
				case .toggleReadLater:
					try await account.markArticles(articleIDs: idSet, statusKey: .starred, flag: !article.status.starred)
				}
			} catch {
				ErrorLogNotification.post(
					sourceName: "Widgets",
					sourceID: .widgets,
					operation: "Applying pending widget action",
					error: error
				)
			}
		}
		return true
	}

	func flushNow(affectedKinds: [String]? = nil, force: Bool = false) async {
		debounceTask?.cancel()
		debounceTask = nil

		let didDrain = await drainPendingActionsToDatabase()
		writeGeneration &+= 1
		let generation = writeGeneration

		let kindsToReload = reloadAllPending
			? nil
			: (affectedKinds ?? (pendingKinds.isEmpty ? nil : Array(pendingKinds)))
		pendingKinds.removeAll()
		reloadAllPending = false

		let signpost = PerformanceSignposts.begin("WidgetSnapshotBuild")
		let snapshot = await buildSnapshot()
		PerformanceSignposts.end("WidgetSnapshotBuild", signpost)

		guard generation == writeGeneration else { return }
		await writeCanonicalSnapshot(
			snapshot,
			affectedKinds: kindsToReload,
			force: force || didDrain,
			expectedGeneration: generation
		)
	}

	func writeSnapshot(_ snapshot: WidgetSnapshot, affectedKinds: [String]? = nil, force: Bool = false) async {
		await writeCanonicalSnapshot(snapshot, affectedKinds: affectedKinds, force: force)
	}

	private func writeCanonicalSnapshot(
		_ snapshot: WidgetSnapshot,
		affectedKinds: [String]? = nil,
		force: Bool = false,
		expectedGeneration: UInt64? = nil
	) async {
		if let expectedGeneration, expectedGeneration != writeGeneration {
			return
		}
		let previousHash = lastContentHash
		let shouldPersist = !Platform.isRunningUnitTests
		if shouldPersist && WidgetAppGroup.containerURL == nil {
			if !hasLoggedUnavailableContainer {
				hasLoggedUnavailableContainer = true
				let error = NSError(
					domain: "com.kyrielie.nectar.widgets",
					code: 1,
					userInfo: [
						NSLocalizedDescriptionKey: "Widget App Group container is unavailable for \(WidgetAppGroup.resolvedGroupIdentifier)."
					]
				)
				ErrorLogNotification.post(
					sourceName: "Widgets",
					sourceID: .widgets,
					operation: "Saving widget snapshot",
					error: error
				)
			}
			return
		}
		let outcome: (hash: String, didWrite: Bool, saveError: Error?) = await Task.detached(priority: .utility) {
			let hash = Self.contentHash(for: snapshot)
			if !force, hash == previousHash {
				return (hash, false, nil)
			}
			guard shouldPersist else {
				return (hash, true, nil)
			}
			do {
				try WidgetSnapshotStore.save(snapshot)
				return (hash, true, nil)
			} catch {
				return (hash, true, error)
			}
		}.value

		if let expectedGeneration, expectedGeneration != writeGeneration {
			return
		}
		guard outcome.didWrite else {
			return
		}
		let previousSnapshot = lastWrittenSnapshot
		let resolvedKinds: [String]? = {
			if force {
				return affectedKinds
			}
			guard let previousSnapshot else {
				return affectedKinds
			}
			guard let diffed = Self.changedWidgetKinds(from: previousSnapshot, to: snapshot) else {
				return affectedKinds
			}
			if let affectedKinds {
				let intersected = diffed.filter { affectedKinds.contains($0) }
				return intersected.isEmpty ? diffed : intersected
			}
			return diffed
		}()

		lastContentHash = outcome.hash
		lastWrittenSnapshot = snapshot

		if let error = outcome.saveError {
			ErrorLogNotification.post(
				sourceName: "Widgets",
				sourceID: .widgets,
				operation: "Saving widget snapshot",
				error: error
			)
		}
		onReloadTimelines(resolvedKinds)
	}

	/// Computes which widget kinds actually changed between two snapshots.
	/// Returns `nil` when `previous` is absent or `theme` changed (all kinds affected).
	nonisolated static func changedWidgetKinds(
		from previous: WidgetSnapshot?,
		to next: WidgetSnapshot
	) -> [String]? {
		guard let previous else { return nil }
		if previous.theme != next.theme {
			return nil
		}
		var kinds: [String] = []
		if previous.currentlyReading != next.currentlyReading {
			kinds.append(WidgetKindID.currentlyReading)
		}
		if previous.today != next.today {
			kinds.append(WidgetKindID.dailyReading)
			kinds.append(WidgetKindID.readingInsights)
		} else if previous.insights != next.insights {
			kinds.append(WidgetKindID.readingInsights)
		}
		if previous.sentences != next.sentences {
			kinds.append(WidgetKindID.plainSentence)
		}
		if previous.readLaterPool != next.readLaterPool
			|| previous.anniversaryWorksByMonthDay != next.anniversaryWorksByMonthDay {
			kinds.append(WidgetKindID.readLater)
			kinds.append(WidgetKindID.randomBook)
		}
		if previous.freeformTags != next.freeformTags {
			kinds.append(WidgetKindID.randomTag)
		}
		return kinds.isEmpty ? nil : kinds
	}

	nonisolated static func contentHash(for snapshot: WidgetSnapshot) -> String {
		let normalized = WidgetSnapshot(
			schemaVersion: snapshot.schemaVersion,
			generatedAt: Date(timeIntervalSince1970: 0),
			libraryName: snapshot.libraryName,
			theme: snapshot.theme,
			today: snapshot.today,
			currentlyReading: snapshot.currentlyReading,
			insights: snapshot.insights,
			sentences: snapshot.sentences,
			readLaterPool: snapshot.readLaterPool,
			freeformTags: snapshot.freeformTags,
			anniversaryWorksByMonthDay: snapshot.anniversaryWorksByMonthDay
		)
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		encoder.outputFormatting = [.sortedKeys]
		guard let data = try? encoder.encode(normalized) else { return "" }
		let digest = SHA256.hash(data: data)
		return digest.map { String(format: "%02x", $0) }.joined()
	}

	// MARK: - Snapshot Construction

	private func buildSnapshot(now: Date = Date(), calendar: Calendar = .current) async -> WidgetSnapshot {
		let theme = buildThemeSnapshot()
		let ceiling = WidgetRatingCeilingPreference.current()
		let accounts = AccountManager.shared.activeAccounts

		var lastOpenedArticles: [Article] = []
		var poolArticles: [Article] = []
		var allAnnotations: [Annotation] = []
		var hiddenArticleIDs: Set<String> = []
		var ignoredFreeformTags: Set<String> = []
		var extraHighlightArticles: [Article] = []

		for account in accounts {
			let rules = await account.fetchTagIgnoreRulesAsync()
			for rule in rules where rule.kind == .freeform {
				ignoredFreeformTags.insert(rule.normalizedValue)
			}

			let opened = await account.fetchArticlesAsync(.lastOpened(30))
			lastOpenedArticles.append(contentsOf: opened)

			let poolSet: Set<Article>
			switch WidgetPreferences.bookPool {
			case .readLater:
				poolSet = await account.fetchArticlesAsync(.starred(100))
			case .loved:
				poolSet = await account.fetchArticlesAsync(.loved(100))
			case .unread:
				poolSet = await account.fetchArticlesAsync(.unread(100))
			case .completeOnly:
				let unread = await account.fetchArticlesAsync(.unread(100))
				let starred = await account.fetchArticlesAsync(.starred(100))
				poolSet = unread.union(starred).filter { $0.isComplete == true }
			case .entireLibrary:
				let unread = await account.fetchArticlesAsync(.unread(80))
				let starred = await account.fetchArticlesAsync(.starred(80))
				let read = await account.fetchArticlesAsync(.read(80))
				poolSet = unread.union(starred).union(read)
			}
			poolArticles.append(contentsOf: poolSet)

			var candidateIDs = Set(opened.map(\.articleID))
			candidateIDs.formUnion(poolSet.map(\.articleID))

			if WidgetPreferences.quoteField == .highlights {
				let annotations = await account.fetchAllAnnotations()
				allAnnotations.append(contentsOf: annotations)
				let missingIDs = Set(annotations.map(\.articleID)).subtracting(candidateIDs)
				if !missingIDs.isEmpty {
					let fetched = await account.fetchArticlesAsync(articleIDs: missingIDs, includeContent: false)
					extraHighlightArticles.append(contentsOf: fetched)
					candidateIDs.formUnion(fetched.map(\.articleID))
				}
			}

			if !candidateIDs.isEmpty {
				let hidden = await account.hiddenArticleIDsAsync(among: candidateIDs)
				hiddenArticleIDs.formUnion(hidden)
			}
		}

		// Currently reading: in-progress works (0 < progress < 0.99), rating- and blocklist-filtered
		let visibleLastOpened = lastOpenedArticles.filter { !hiddenArticleIDs.contains($0.articleID) && !GuideSampleWork.isSampleArticle($0) }
		let currentlyReading = visibleLastOpened
			.filter { article in
				let progress = article.status.readingProgress ?? 0
				return progress > 0.0 && progress < 0.99 && Self.allows(article: article, ceiling: ceiling)
			}
			.sorted { ($0.status.lastOpenedAt ?? .distantPast) > ($1.status.lastOpenedAt ?? .distantPast) }
			.prefix(6)
			.map { Self.makeWorkItem(from: $0) }

		// Discovery / Read Later pool (rating- and blocklist-filtered, deterministically sampled & author-diversified)
		let eligiblePool = poolArticles
			.filter { !hiddenArticleIDs.contains($0.articleID) && !GuideSampleWork.isSampleArticle($0) && Self.allows(article: $0, ceiling: ceiling) }
			.sorted { ($0.dateModified ?? $0.datePublished ?? .distantPast) > ($1.dateModified ?? $1.datePublished ?? .distantPast) }
		let basePoolSeed = WidgetPreferences.rotationCadence == .manualOnly
			? 0
			: WidgetSelectionMath.dailySeed(for: now, calendar: calendar)
		let poolSeed = basePoolSeed &+ (WidgetPreferences.manualRefreshNonce &* 7_919)
		let sampledPool = WidgetSelectionMath.deterministicSample(
			items: eligiblePool,
			limit: 240,
			seed: poolSeed
		) { $0.articleID }
		let candidateWorkItems = sampledPool.map { Self.makeWorkItem(from: $0) }
		let readLaterPool = Self.diversifyByAuthor(candidateWorkItems, limit: 60, maxPerAuthor: 2) { $0.author }

		let combinedArticles = Self.deduplicatedArticles(eligiblePool + visibleLastOpened)
		let sentenceArticles = Self.deduplicatedArticles(combinedArticles + extraHighlightArticles.filter { !hiddenArticleIDs.contains($0.articleID) && !GuideSampleWork.isSampleArticle($0) })

		// Sentences / quotes
		let account = AccountManager.shared.defaultAccount
		let sentences = await buildSentences(
			annotations: allAnnotations,
			articles: sentenceArticles,
			ceiling: ceiling,
			account: account,
			poolSeed: poolSeed
		)

		// Freeform tags (excludes blacklisted freeform tags and hidden works)
		let freeformTags = Self.buildFreeformTags(
			from: combinedArticles,
			mode: WidgetPreferences.tagMode,
			maxWorks: WidgetPreferences.tagMaxWorkCount,
			ignoredFreeformTags: ignoredFreeformTags
		)

		// Anniversaries ("On This Day" - only populated when toggle is enabled)
		let anniversaries: [String: [WidgetWorkItem]] = WidgetPreferences.onThisDayOnly
			? Self.buildAnniversaryWorks(from: eligiblePool, now: now, calendar: calendar)
			: [:]

		// Today stats & insights from ReadingStats
		let currentYear = calendar.component(.year, from: now)
		let startOfYear = calendar.date(from: DateComponents(year: currentYear, month: 1, day: 1)) ?? now
		let completedWorksThisYear = await account.fetchCompletedWorksCountAsync(
			since: startOfYear,
			excludingUniqueIDs: [GuideSampleWork.uniqueID]
		)
		cachedCompletedWorksYear = currentYear
		cachedCompletedWorksCount = completedWorksThisYear
		let (todayStats, insights) = buildReadingStatsSnapshot(
			now: now,
			calendar: calendar,
			currentYearCompletedWorks: completedWorksThisYear
		)

		return WidgetSnapshot(
			schemaVersion: 1,
			generatedAt: now,
			libraryName: "Nectar",
			theme: theme,
			today: todayStats,
			currentlyReading: Array(currentlyReading),
			insights: insights,
			sentences: sentences,
			readLaterPool: readLaterPool,
			freeformTags: freeformTags,
			anniversaryWorksByMonthDay: anniversaries
		)
	}

	func buildThemeSnapshot() -> WidgetThemeSnapshot {
		let defaults = AppDefaults.shared
		let accent = defaults.accentColor
		let lightSurface = defaults.resolvedOKLCHSurface(isDark: false)
		let darkSurface = defaults.resolvedOKLCHSurface(isDark: true)
		let primaryHex = lightSurface.accent
		let secondaryHex = lightSurface.secondaryAccent
		let paletteKey = Self.vibrantKey(for: accent)

		let highlightLight = defaults.highlightPalette.hexSet(isDark: false).byColorKey
		let highlightDark = defaults.highlightPalette.hexSet(isDark: true).byColorKey
		let badgeIsTinted = defaults.badgeColorMode != .monochrome && defaults.badgePillStyle != .outline

		return WidgetThemeSnapshot(
			surfaceLightHex: lightSurface.card,
			surfaceDarkHex: darkSurface.card,
			accentPrimaryHex: primaryHex,
			accentSecondaryHex: secondaryHex,
			romanticBarHex: "#EC4899",
			platonicBarHex: "#3B82F6",
			readerBgLightHex: "#FFFDF6",
			readerBgDarkHex: "#1C1C1E",
			readerFgLightHex: "#1A1A1A",
			readerFgDarkHex: "#E8E0D4",
			readerFontFamily: "Iowan Old Style",
			readerTextAlignment: "left",
			highlightColors: highlightLight,
			highlightColorsDark: highlightDark,
			defaultWidgetStyle: WidgetDefaultStylePreference.current(),
			vibrantPaletteKey: paletteKey,
			badgeRoleHexes: Self.widgetBadgeRoleHexes(
				for: defaults.badgeColorMode,
				accent: accent,
				seedHue: defaults.surfaceSeedHue,
				badgeHarmony: defaults.badgeHarmony
			),
			badgeStyleIsTinted: badgeIsTinted,
			tagPillStyle: WidgetPreferences.tagPillStyle,
			rotationCadence: WidgetPreferences.rotationCadence,
			sentencePaperStyle: WidgetPreferences.sentencePaperStyle,
			sentenceFontStyle: WidgetPreferences.sentenceFontStyle,
			sentenceAlignment: WidgetPreferences.sentenceAlignment,
			sentenceTextSize: WidgetPreferences.sentenceTextSize,
			refreshNonce: WidgetPreferences.manualRefreshNonce
		)
	}

	private func buildReadingStatsSnapshot(now: Date, calendar: Calendar, currentYearCompletedWorks: Int? = nil) -> (WidgetTodayStats, WidgetInsightsSnapshot) {
		let defaults = AppDefaults.shared
		let history = defaults.readingStatsDailyHistory
		let dailyWords = defaults.readingStatsDailyWordCounts
		let todayKey = Self.isoDateKey(for: now, calendar: calendar)
		let todayEntry = history[todayKey]

		let streaks = ReadingStatsCalendar.streakLengths(dailyWords: dailyWords, asOf: now, calendar: calendar)
		let yearly = ReadingStatsCalendar.yearlyMonthData(dailyWords: dailyWords, calendar: calendar)
		let currentYear = calendar.component(.year, from: now)
		let currentYearData = yearly.first(where: { $0.year == currentYear })?.data

		let resolvedGoal = Self.resolveReadingGoal(
			targetWorks: defaults.readingGoalTargetWorks,
			targetWords: defaults.readingGoalTargetWords,
			history: history,
			currentYearWords: currentYearData?.total ?? 0,
			currentYear: currentYear,
			currentYearCompletedWorks: currentYearCompletedWorks
		)

		let weekday = calendar.component(.weekday, from: now)
		let resolvedReadingTime = Self.resolveReadingTime(
			enabled: defaults.readingTimeEnabled,
			dailyLimitEnabled: defaults.readingTimeDailyLimitEnabled,
			dailyLimitMinutes: defaults.readingTimeDailyLimitMinutes(for: weekday),
			bedtimeEnabled: defaults.readingTimeBedtimeEnabled,
			bedtimeStartMinutesFromMidnight: defaults.readingTimeBedtimeStartMinutesFromMidnight,
			bedtimeEndMinutesFromMidnight: defaults.readingTimeBedtimeEndMinutesFromMidnight,
			usedTodaySeconds: defaults.readingTimeMinutesUsedTodaySeconds,
			usageDate: defaults.readingTimeUsageDate,
			recurringBreakEndDate: defaults.readingTimeRecurringBreakEndDate,
			now: now,
			calendar: calendar
		)

		let todayStats = WidgetTodayStats(
			activeMinutes: (todayEntry?.secondsActive ?? 0) / 60,
			wordsRead: todayEntry?.wordsRead ?? dailyWords[todayKey] ?? 0,
			currentStreakDays: streaks.current,
			goalKind: resolvedGoal.kind,
			goalCompleted: resolvedGoal.completed,
			goalTarget: resolvedGoal.target,
			goalProgress: resolvedGoal.progress,
			readingTimeEnabled: resolvedReadingTime.enabled,
			readingTimeUsedMinutes: resolvedReadingTime.usedMinutes,
			readingTimeDailyLimitMinutes: resolvedReadingTime.dailyLimitMinutes,
			readingTimeRemainingMinutes: resolvedReadingTime.remainingMinutes,
			readingTimeLockout: resolvedReadingTime.lockout,
			bedtimeEndMinutesFromMidnight: resolvedReadingTime.bedtimeEndMinutesFromMidnight
		)

		let heatmapDays = Self.buildHeatmapDays(dailyWords: dailyWords, now: now, calendar: calendar)

		let monthSymbols = calendar.shortMonthSymbols
		let monthlyStats: [WidgetMonthlyStat] = ReadingMonth.allCases.map { month in
			let label = monthSymbols.indices.contains(month.rawValue - 1) ? monthSymbols[month.rawValue - 1] : "\(month.rawValue)"
			return WidgetMonthlyStat(
				monthIndex: month.rawValue,
				label: label,
				words: currentYearData?.value(for: month) ?? 0
			)
		}

		let thirtyDaysAgo = calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: now)) ?? now
		let totals = ReadingStatsCalendar.totals(history: history, range: thirtyDaysAgo...now, calendar: calendar)
		let topFandoms = totals.byFandom
			.sorted { $0.value > $1.value }
			.prefix(5)
			.map { WidgetFandomStat(name: $0.key, words: $0.value, works: totals.worksByFandom[$0.key] ?? 0) }
		let topRelationships = totals.byRelationship
			.sorted { $0.value > $1.value }
			.prefix(5)
			.map { WidgetRelationshipStat(name: $0.key, words: $0.value, works: totals.worksByRelationship[$0.key] ?? 0, isRomantic: $0.key.contains("/")) }

		let insights = WidgetInsightsSnapshot(
			wordsPerHour: totals.wordsPerHour,
			activeSeconds: Double(totals.secondsActive),
			heatmapDays: heatmapDays,
			topFandoms: Array(topFandoms),
			topRelationships: Array(topRelationships),
			monthlyWords: monthlyStats
		)
		return (todayStats, insights)
	}

	private func buildSentences(
		annotations: [Annotation],
		articles: [Article],
		ceiling: WidgetRatingCeiling,
		account: Account,
		poolSeed: Int
	) async -> [WidgetSentenceItem] {
		let articleByID = Dictionary(articles.map { ($0.articleID, $0) }, uniquingKeysWith: { first, _ in first })

		switch WidgetPreferences.quoteField {
		case .highlights:
			let eligible = annotations
				.filter { $0.hasHighlight && $0.orphanedAt == nil && !$0.quoteExact.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
				.compactMap { annotation -> WidgetSentenceItem? in
					guard let article = articleByID[annotation.articleID],
					      Self.allows(article: article, ceiling: ceiling) else {
						return nil
					}
					let quote = Self.clipSentence(annotation.quoteExact, maxChars: 240)
					return WidgetSentenceItem(
						id: annotation.annotationID,
						articleID: annotation.articleID,
						title: article.title ?? "Untitled",
						author: article.authors?.compactMap(\.name).sorted().joined(separator: ", ") ?? "",
						sentence: quote,
						highlightStartUTF16: 0,
						highlightLengthUTF16: quote.utf16.count,
						colorKey: annotation.color.rawValue,
						annotationID: annotation.annotationID,
						offsetUTF16: annotation.startOffset,
						sourceLabel: "Highlight"
					)
				}
			let sampled = WidgetSelectionMath.deterministicSample(items: eligible, limit: 160, seed: poolSeed) { $0.id }
			return Self.diversifyByAuthor(sampled, limit: 40, maxPerAuthor: 2) { $0.author }

		case .summaries:
			let allowedArticles = articles.filter { Self.allows(article: $0, ceiling: ceiling) }
			let sampledArticles = WidgetSelectionMath.deterministicSample(items: allowedArticles, limit: 160, seed: poolSeed) { $0.articleID }
			let candidates = sampledArticles.compactMap { article -> WidgetSentenceItem? in
				guard let rawSummary = article.summary,
				      let cleaned = Self.extractSummaryQuote(from: rawSummary, maxChars: 240, minChars: 20) else {
					return nil
				}
				return WidgetSentenceItem(
					id: "summary-\(article.articleID)",
					articleID: article.articleID,
					title: article.title ?? "Untitled",
					author: article.authors?.compactMap(\.name).sorted().joined(separator: ", ") ?? "",
					sentence: cleaned,
					highlightStartUTF16: nil,
					highlightLengthUTF16: nil,
					colorKey: "yellow",
					annotationID: nil,
					offsetUTF16: 0,
					sourceLabel: "Summary"
				)
			}
			return Self.diversifyByAuthor(candidates, limit: 40, maxPerAuthor: 2) { $0.author }

		case .fulltext:
			let allowedArticles = articles.filter { Self.allows(article: $0, ceiling: ceiling) }
			let sampledArticles = WidgetSelectionMath.deterministicSample(items: allowedArticles, limit: 30, seed: poolSeed) { $0.articleID }
			let candidateIDs = Set(sampledArticles.map(\.articleID))
			guard !candidateIDs.isEmpty else { return [] }
			let loadedWithContent = await account.fetchArticlesAsync(articleIDs: candidateIDs, includeContent: true)
			let loadedByID = Dictionary(loadedWithContent.map { ($0.articleID, $0) }, uniquingKeysWith: { first, _ in first })
			let candidates = sampledArticles.compactMap { sampled -> WidgetSentenceItem? in
				guard let article = loadedByID[sampled.articleID],
				      Self.allows(article: article, ceiling: ceiling),
				      let excerpt = Self.extractFulltextExcerpt(from: article.contentHTML ?? article.contentText, maxChars: 240) else {
					return nil
				}
				return WidgetSentenceItem(
					id: "fulltext-\(article.articleID)",
					articleID: article.articleID,
					title: article.title ?? "Untitled",
					author: article.authors?.compactMap(\.name).sorted().joined(separator: ", ") ?? "",
					sentence: excerpt,
					highlightStartUTF16: nil,
					highlightLengthUTF16: nil,
					colorKey: "yellow",
					annotationID: nil,
					offsetUTF16: 0,
					sourceLabel: "Excerpt"
				)
			}
			return Self.diversifyByAuthor(candidates, limit: 15, maxPerAuthor: 2) { $0.author }
		}
	}

	// MARK: - Pure Static Helpers (Unit-Testable)

	struct ResolvedReadingGoal: Equatable, Sendable {
		let kind: WidgetReadingGoalKind
		let completed: Int
		let target: Int
		let progress: Double
	}

	struct ResolvedReadingTime: Equatable, Sendable {
		let enabled: Bool
		let usedMinutes: Int
		let dailyLimitMinutes: Int?
		let remainingMinutes: Int?
		let lockout: WidgetReadingTimeLockoutReason
		let bedtimeEndMinutesFromMidnight: Int?
	}

	static func resolveReadingGoal(
		targetWorks: Int,
		targetWords: Int,
		history: [String: ReadingStatsDailyEntry],
		currentYearWords: Int,
		currentYear: Int,
		currentYearCompletedWorks: Int? = nil
	) -> ResolvedReadingGoal {
		if targetWorks > 0 {
			let completed: Int
			if let currentYearCompletedWorks {
				completed = max(0, currentYearCompletedWorks)
			} else {
				let yearPrefix = "\(currentYear)-"
				let completedKeys = history.reduce(into: Set<String>()) { result, pair in
					guard pair.key.hasPrefix(yearPrefix) else { return }
					result.formUnion(pair.value.completedBookKeys)
				}
				completed = completedKeys.count
			}
			return ResolvedReadingGoal(
				kind: .works,
				completed: completed,
				target: targetWorks,
				progress: ReadingGoalMath.progress(completed: completed, target: targetWorks)
			)
		}
		if targetWords > 0 {
			let completed = max(0, currentYearWords)
			return ResolvedReadingGoal(
				kind: .words,
				completed: completed,
				target: targetWords,
				progress: ReadingGoalMath.progress(completed: completed, target: targetWords)
			)
		}
		return ResolvedReadingGoal(kind: .none, completed: 0, target: 0, progress: 0.0)
	}

	static func resolveReadingTime(
		enabled: Bool,
		dailyLimitEnabled: Bool,
		dailyLimitMinutes: Int,
		bedtimeEnabled: Bool,
		bedtimeStartMinutesFromMidnight: Int,
		bedtimeEndMinutesFromMidnight: Int,
		usedTodaySeconds: Int,
		usageDate: Date?,
		recurringBreakEndDate: Date?,
		now: Date,
		calendar: Calendar = .current
	) -> ResolvedReadingTime {
		guard enabled else {
			return ResolvedReadingTime(
				enabled: false,
				usedMinutes: 0,
				dailyLimitMinutes: nil,
				remainingMinutes: nil,
				lockout: .none,
				bedtimeEndMinutesFromMidnight: nil
			)
		}

		let effectiveUsedSeconds: Int
		if let usageDate, !ReadingTimeCalendar.isSameUsageDay(usageDate, now, calendar: calendar) {
			effectiveUsedSeconds = 0
		} else {
			effectiveUsedSeconds = max(0, usedTodaySeconds)
		}

		let usedMinutes = effectiveUsedSeconds / 60
		let limitMinutes: Int? = dailyLimitEnabled ? max(1, dailyLimitMinutes) : nil
		let remainingMinutes: Int? = limitMinutes.map { max(0, $0 - usedMinutes) }

		let limitReached = dailyLimitEnabled && effectiveUsedSeconds >= max(1, dailyLimitMinutes) * 60
		let bedtimeReached = bedtimeEnabled && ReadingTimeCalendar.isWithinBedtimeWindow(
			now,
			startMinutes: bedtimeStartMinutesFromMidnight,
			endMinutes: bedtimeEndMinutesFromMidnight,
			calendar: calendar
		)
		let recurringBreakActive = recurringBreakEndDate.map { $0 > now } ?? false

		let lockout: WidgetReadingTimeLockoutReason
		switch (limitReached, bedtimeReached) {
		case (true, true):
			lockout = .limitAndBedtime
		case (true, false):
			lockout = .dailyLimit
		case (false, true):
			lockout = .bedtime
		case (false, false):
			lockout = recurringBreakActive ? .recurringBreak : .none
		}

		return ResolvedReadingTime(
			enabled: true,
			usedMinutes: usedMinutes,
			dailyLimitMinutes: limitMinutes,
			remainingMinutes: remainingMinutes,
			lockout: lockout,
			bedtimeEndMinutesFromMidnight: bedtimeReached ? bedtimeEndMinutesFromMidnight : nil
		)
	}

	static func deduplicatedArticles(_ articles: [Article]) -> [Article] {
		var seen = Set<String>()
		seen.reserveCapacity(articles.count)
		return articles.filter { seen.insert($0.articleID).inserted }
	}

	static func allows(article: Article, ceiling: WidgetRatingCeiling) -> Bool {
		guard let ratings = article.ratings, !ratings.isEmpty else { return true }
		return ratings.allSatisfy { ceiling.allows(ratingRawValue: $0) }
	}

	static func makeWorkItem(from article: Article) -> WidgetWorkItem {
		let author = article.authors?.compactMap(\.name).sorted().joined(separator: ", ") ?? ""
		let primaryFandom = article.fandoms?.first ?? ""
		let readPercent = Int(((article.status.readingProgress ?? 0) * 100.0).rounded())
		let rating = shortRating(from: article.ratings?.first)
		let category = article.categories?.first ?? "Gen"
		let hasWarning = (article.warnings ?? []).contains { warning in
			let lower = warning.lowercased()
			return !lower.contains("no archive warnings") && !lower.isEmpty
		}
		let tags = Array((article.additionalTags ?? []).prefix(6))
		var styled: [WidgetStyledTag] = []
		if !primaryFandom.isEmpty {
			styled.append(WidgetStyledTag(label: primaryFandom, role: .fandom))
		}
		for rel in (article.relationships ?? []).prefix(2) {
			styled.append(WidgetStyledTag(label: rel, role: .relationship))
		}
		for tag in tags.prefix(3) {
			styled.append(WidgetStyledTag(label: tag, role: .freeform))
		}
		let chapterText: String?
		if let current = article.chapterCurrent {
			if let total = article.chapterTotal {
				chapterText = "\(current)/\(total)"
			} else {
				chapterText = "\(current)/?"
			}
		} else {
			chapterText = nil
		}

		return WidgetWorkItem(
			articleID: article.articleID,
			title: article.title ?? "Untitled",
			author: author,
			primaryFandom: primaryFandom,
			wordCount: article.wordCount ?? 0,
			readPercent: max(0, min(100, readPercent)),
			lastOpenedDate: article.status.lastOpenedAt,
			rating: rating,
			category: category,
			hasArchiveWarning: hasWarning,
			isComplete: article.isComplete ?? true,
			tags: tags,
			styledTags: styled,
			summary: extractSummaryQuote(from: article.summary, maxChars: 180),
			chapterText: chapterText,
			isLiked: article.status.loved,
			isInReadLater: article.status.starred
		)
	}

	static func shortRating(from raw: String?) -> String {
		guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
			return "NR"
		}
		switch raw {
		case "General Audiences", "G": return "G"
		case "Teen And Up Audiences", "T": return "T"
		case "Mature", "M": return "M"
		case "Explicit", "E": return "E"
		default: return "NR"
		}
	}

	/// Selects up to `limit` items while capping any single author at `maxPerAuthor`
	/// in the primary pass, backfilling remaining slots from skipped items in order.
	nonisolated static func diversifyByAuthor<T>(
		_ items: [T],
		limit: Int,
		maxPerAuthor: Int = 2,
		authorKey: (T) -> String
	) -> [T] {
		guard limit > 0, !items.isEmpty else { return [] }
		let cap = max(1, maxPerAuthor)
		var selected: [T] = []
		var overflow: [T] = []
		var counts: [String: Int] = [:]
		selected.reserveCapacity(min(limit, items.count))

		for item in items {
			let key = authorKey(item).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
			let current = counts[key, default: 0]
			if current < cap {
				counts[key] = current + 1
				selected.append(item)
				if selected.count >= limit {
					return selected
				}
			} else {
				overflow.append(item)
			}
		}

		if selected.count < limit && !overflow.isEmpty {
			let remaining = limit - selected.count
			selected.append(contentsOf: overflow.prefix(remaining))
		}
		return selected
	}

	/// Extracts a clean prose passage from stored `contentHTML`, stripping
	/// `<style>` / `<script>` blocks, HTML tags, and AO3 boilerplate prefixes before clipping.
	nonisolated static func extractFulltextExcerpt(from rawHTML: String?, maxChars: Int = 240) -> String? {
		guard let rawHTML, !rawHTML.isEmpty else { return nil }
		let withoutStyles = rawHTML
			.replacingOccurrences(of: "<style[^>]*>[\\s\\S]*?</style>", with: " ", options: [.regularExpression, .caseInsensitive])
			.replacingOccurrences(of: "<script[^>]*>[\\s\\S]*?</script>", with: " ", options: [.regularExpression, .caseInsensitive])
		let cleaned = stripHTMLForQuote(withoutStyles)
		guard cleaned.count >= 40 else { return nil }
		let lowered = cleaned.lowercased()
		let boilerplatePrefixes = ["chapter ", "archive of our own", "notes:", "rating:", "table of contents"]
		if boilerplatePrefixes.contains(where: { lowered.hasPrefix($0) }) {
			return nil
		}
		return clipSentence(cleaned, maxChars: maxChars)
	}

	nonisolated static func extractSummaryQuote(from rawHTML: String?, maxChars: Int = 240, minChars: Int = 0) -> String? {
		guard let rawHTML, !rawHTML.isEmpty else { return nil }
		var stripped = stripHTMLForQuote(rawHTML)
		if stripped.lowercased().hasPrefix("summary:") {
			stripped = String(stripped.dropFirst("summary:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
		}
		guard !stripped.isEmpty, stripped.count >= minChars else { return nil }
		return clipSentence(stripped, maxChars: maxChars)
	}

	nonisolated private static func stripHTMLForQuote(_ rawHTML: String) -> String {
		rawHTML
			.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
			.replacingOccurrences(of: "&nbsp;", with: " ")
			.replacingOccurrences(of: "&amp;", with: "&")
			.replacingOccurrences(of: "&quot;", with: "\"")
			.replacingOccurrences(of: "&#39;", with: "'")
			.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
			.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	nonisolated static func clipSentence(_ text: String, maxChars: Int) -> String {
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard trimmed.count > maxChars else { return trimmed }
		let prefix = String(trimmed.prefix(maxChars))
		if let lastPunct = prefix.lastIndex(where: { $0 == "." || $0 == "!" || $0 == "?" }),
		   prefix.distance(from: prefix.startIndex, to: lastPunct) >= 40 {
			return String(prefix[...lastPunct]).trimmingCharacters(in: .whitespacesAndNewlines)
		}
		if let lastSpace = prefix.lastIndex(of: " ") {
			return String(prefix[..<lastSpace]).trimmingCharacters(in: .whitespacesAndNewlines) + "..."
		}
		return prefix + "..."
	}

	static func buildFreeformTags(
		from articles: [Article],
		mode: WidgetTagMode,
		maxWorks: Int,
		ignoredFreeformTags: Set<String> = []
	) -> [WidgetTagItem] {
		var counts: [String: (display: String, count: Int, titles: [String])] = [:]
		for article in articles {
			let title = article.title ?? "Untitled"
			for rawTag in article.additionalTags ?? [] {
				let cleaned = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
				guard !cleaned.isEmpty else { continue }
				let key = cleaned.lowercased()
				guard !ignoredFreeformTags.contains(key) else { continue }
				var entry = counts[key] ?? (cleaned, 0, [])
				entry.count += 1
				if entry.titles.count < 3 && !entry.titles.contains(title) {
					entry.titles.append(title)
				}
				counts[key] = entry
			}
		}

		let filtered = counts.values.filter { entry in
			switch mode {
			case .any: return true
			case .popular: return entry.count >= 3
			case .deepCuts: return entry.count <= 2
			case .customMaxWorks: return entry.count < max(2, maxWorks)
			}
		}
		return filtered
			.sorted { lhs, rhs in
				if lhs.count != rhs.count { return lhs.count > rhs.count }
				return lhs.display < rhs.display
			}
			.prefix(80)
			.map { WidgetTagItem(tag: $0.display, workCount: $0.count, sampleTitles: $0.titles) }
	}

	static func buildAnniversaryWorks(
		from articles: [Article],
		now: Date,
		calendar: Calendar
	) -> [String: [WidgetWorkItem]] {
		let currentYear = calendar.component(.year, from: now)
		var grouped: [String: [WidgetWorkItem]] = [:]

		for article in articles {
			guard let date = article.datePublished ?? article.dateModified else { continue }
			let year = calendar.component(.year, from: date)
			let yearsAgo = currentYear - year
			guard yearsAgo >= 1 else { continue }
			let month = calendar.component(.month, from: date)
			let day = calendar.component(.day, from: date)
			let key = String(format: "%02d-%02d", month, day)
			var list = grouped[key] ?? []
			guard list.count < 8 else { continue }
			let base = makeWorkItem(from: article)
			let item = WidgetWorkItem(
				articleID: base.articleID,
				title: base.title,
				author: base.author,
				primaryFandom: base.primaryFandom,
				wordCount: base.wordCount,
				readPercent: base.readPercent,
				lastOpenedDate: base.lastOpenedDate,
				rating: base.rating,
				category: base.category,
				hasArchiveWarning: base.hasArchiveWarning,
				isComplete: base.isComplete,
				tags: base.tags,
				styledTags: base.styledTags,
				yearsAgo: yearsAgo,
				anniversaryKind: article.datePublished != nil ? "Published" : "Updated",
				summary: base.summary,
				chapterText: base.chapterText,
				isLiked: base.isLiked,
				isInReadLater: base.isInReadLater
			)
			list.append(item)
			grouped[key] = list
		}
		return grouped
	}

	static func buildHeatmapDays(
		dailyWords: [String: Int],
		now: Date,
		calendar: Calendar
	) -> [WidgetHeatmapDay] {
		let totalDays = WidgetAppGroup.heatmapDayCount
		let todayStart = calendar.startOfDay(for: now)
		let startDay = calendar.date(byAdding: .day, value: -(totalDays - 1), to: todayStart) ?? todayStart

		var rawDays: [(String, Int)] = []
		rawDays.reserveCapacity(totalDays)
		for offset in 0..<totalDays {
			let day = calendar.date(byAdding: .day, value: offset, to: startDay) ?? startDay
			let key = isoDateKey(for: day, calendar: calendar)
			rawDays.append((key, max(0, dailyWords[key] ?? 0)))
		}

		let maxWords = max(1, rawDays.map(\.1).max() ?? 1)
		return rawDays.map { key, words in
			let level: Int
			if words == 0 {
				level = 0
			} else {
				let ratio = Double(words) / Double(maxWords)
				if ratio < 0.25 {
					level = 1
				} else if ratio < 0.50 {
					level = 2
				} else if ratio < 0.75 {
					level = 3
				} else {
					level = 4
				}
			}
			return WidgetHeatmapDay(dateISO: key, words: words, level: level)
		}
	}

	static func isoDateKey(for date: Date, calendar: Calendar = .current) -> String {
		let comps = calendar.dateComponents([.year, .month, .day], from: date)
		return String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
	}

	private static func widgetBadgeRoleHexes(
		for mode: BadgeColorPalette,
		accent: AccentColor,
		seedHue: Double,
		badgeHarmony: AccentHarmony
	) -> [String: String] {
		switch mode {
		case .monochrome:
			return [
				"fandom": "#8E8E93",
				"relationship": "#8E8E93",
				"character": "#8E8E93",
				"freeform": "#8E8E93"
			]
		case .default:
			return [
				"fandom": "#8E8E93",
				"relationship": "#eb6f92",
				"character": "#3e8fb0",
				"freeform": "#9ccfd8"
			]
		case .semantic, .transparent:
			return [
				"fandom": "#6d8ba7",
				"relationship": "#a8618f",
				"character": "#4d8f8b",
				"freeform": "#8E8E93"
			]
		case .editorial:
			return [
				"fandom": "#6F5F90",
				"relationship": "#9E4747",
				"character": "#8B5E3C",
				"freeform": "#54708F"
			]
		case .harmony:
			let triple = OKLCHColorEngine.computeHarmonyBadgeHexes(
				seedHue: seedHue,
				harmony: badgeHarmony,
				cardHex: "#FFFFFF",
				isDark: false
			)
			return [
				"fandom": triple.fandom,
				"relationship": triple.warning,
				"character": triple.rating,
				"freeform": "#8E8E93"
			]
		case .accent:
			let primary = accent.primaryHex ?? "#3e8fb0"
			let secondary = accent.secondaryHex ?? "#9ccfd8"
			return [
				"fandom": "#8E8E93",
				"relationship": primary,
				"character": secondary,
				"freeform": "#8E8E93"
			]
		}
	}

	private static func vibrantKey(for accent: AccentColor) -> String {
		switch accent {
		case .default: return "default"
		case .rosePine: return "rosePine"
		case .sepia: return "sepia"
		case .forest: return "forest"
		case .slate: return "slate"
		case .berry: return "berry"
		case .ocean: return "ocean"
		case .sunset: return "sunset"
		case .lavender: return "lavender"
		case .graphite: return "graphite"
		}
	}
}
