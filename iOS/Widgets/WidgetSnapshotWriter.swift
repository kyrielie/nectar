//
//  WidgetSnapshotWriter.swift
//  Nectar
//

import Account
import AppChrome
import Articles
import ArticlesDatabase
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

		let actions = WidgetSnapshotStore.peekPendingActions()
		guard !actions.isEmpty else {
			return false
		}

		let accounts = AccountManager.shared.activeAccounts
		var acknowledgedIDs = Set<UUID>()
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
				acknowledgedIDs.insert(pending.id)
				continue
			}
			do {
				switch pending.action {
				case .toggleLike:
					let target = pending.desiredState ?? !article.status.loved
					try await account.markArticles(articleIDs: idSet, statusKey: .loved, flag: target)
				case .toggleReadLater:
					let target = pending.desiredState ?? !article.status.starred
					try await account.markArticles(articleIDs: idSet, statusKey: .starred, flag: target)
				}
				acknowledgedIDs.insert(pending.id)
			} catch {
				ErrorLogNotification.post(
					sourceName: "Widgets",
					sourceID: .widgets,
					operation: "Applying pending widget action",
					error: error
				)
			}
		}
		WidgetSnapshotStore.acknowledgePendingActions(ids: acknowledgedIDs)
		return !acknowledgedIDs.isEmpty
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
		let outcome: (effectiveSnapshot: WidgetSnapshot, hash: String, didWrite: Bool, saveError: Error?) = await Task.detached(priority: .utility) {
			let effectiveSnapshot = shouldPersist
				? Self.resolveEffectiveSnapshot(snapshot, pendingActions: WidgetSnapshotStore.peekPendingActions())
				: snapshot
			let hash = Self.contentHash(for: effectiveSnapshot)
			if !force, hash == previousHash {
				return (effectiveSnapshot, hash, false, nil)
			}
			guard shouldPersist else {
				return (effectiveSnapshot, hash, true, nil)
			}
			do {
				let saved = try WidgetSnapshotStore.saveResolvingPendingActions(snapshot) { base, pending in
					Self.resolveEffectiveSnapshot(base, pendingActions: pending)
				}
				let savedHash = Self.contentHash(for: saved)
				return (saved, savedHash, true, nil)
			} catch {
				return (effectiveSnapshot, hash, true, error)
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
			guard let diffed = Self.changedWidgetKinds(from: previousSnapshot, to: outcome.effectiveSnapshot) else {
				return affectedKinds
			}
			if let affectedKinds {
				let intersected = diffed.filter { affectedKinds.contains($0) }
				return intersected.isEmpty ? diffed : intersected
			}
			return diffed
		}()

		lastContentHash = outcome.hash
		lastWrittenSnapshot = outcome.effectiveSnapshot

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

	/// Applies any unacknowledged optimistic widget actions to a canonical snapshot.
	nonisolated static func resolveEffectiveSnapshot(
		_ snapshot: WidgetSnapshot,
		pendingActions: [WidgetPendingAction]
	) -> WidgetSnapshot {
		var effectiveSnapshot = snapshot
		for pending in pendingActions {
			effectiveSnapshot = WidgetSnapshotStore.applyOptimistic(action: pending, to: effectiveSnapshot)
		}
		return effectiveSnapshot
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
			let rules = await account.tagRules.fetchTagIgnoreRulesAsync()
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
				let annotations = await account.annotations.fetchAllAnnotations()
				allAnnotations.append(contentsOf: annotations)
				let missingIDs = Set(annotations.map(\.articleID)).subtracting(candidateIDs)
				if !missingIDs.isEmpty {
					let fetched = await account.fetchArticlesAsync(articleIDs: missingIDs, includeContent: false)
					extraHighlightArticles.append(contentsOf: fetched)
					candidateIDs.formUnion(fetched.map(\.articleID))
				}
			}

			if !candidateIDs.isEmpty {
				let hidden = await account.tagRules.hiddenArticleIDsAsync(among: candidateIDs)
				hiddenArticleIDs.formUnion(hidden)
			}
		}

		let inputs = WidgetSnapshotInputs(
			lastOpenedArticles: lastOpenedArticles,
			poolArticles: poolArticles,
			extraHighlightArticles: extraHighlightArticles,
			hiddenArticleIDs: hiddenArticleIDs,
			ignoredFreeformTags: ignoredFreeformTags,
			excludedUniqueIDs: [GuideSampleWork.uniqueID],
			excludedFeedIDs: [GuideSampleWork.shelfURL],
			ratingCeiling: ceiling,
			rotationCadence: WidgetPreferences.rotationCadence,
			manualRefreshNonce: WidgetPreferences.manualRefreshNonce,
			tagMode: WidgetPreferences.tagMode,
			tagMaxWorkCount: WidgetPreferences.tagMaxWorkCount,
			onThisDayOnly: WidgetPreferences.onThisDayOnly,
			now: now,
			calendar: calendar
		)
		let core = WidgetSnapshotBuilder.assemble(inputs)

		// Sentences / quotes
		let account = AccountManager.shared.defaultAccount
		let sentences = await buildSentences(
			annotations: allAnnotations,
			articles: core.sentenceArticles,
			ceiling: ceiling,
			account: account,
			poolSeed: core.poolSeed
		)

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
			currentlyReading: core.currentlyReading,
			insights: insights,
			sentences: sentences,
			readLaterPool: core.readLaterPool,
			freeformTags: core.freeformTags,
			anniversaryWorksByMonthDay: core.anniversaryWorksByMonthDay
		)
	}

	func buildThemeSnapshot() -> WidgetThemeSnapshot {
		WidgetThemeBuilder.buildThemeSnapshot()
	}

	private func buildReadingStatsSnapshot(now: Date, calendar: Calendar, currentYearCompletedWorks: Int? = nil) -> (WidgetTodayStats, WidgetInsightsSnapshot) {
		WidgetReadingStatsBuilder.buildReadingStatsSnapshot(
			now: now,
			calendar: calendar,
			currentYearCompletedWorks: currentYearCompletedWorks
		)
	}

	private func buildSentences(
		annotations: [Annotation],
		articles: [Article],
		ceiling: WidgetRatingCeiling,
		account: Account,
		poolSeed: Int
	) async -> [WidgetSentenceItem] {
		await WidgetQuoteBuilder.buildSentences(
			annotations: annotations,
			articles: articles,
			ceiling: ceiling,
			account: account,
			poolSeed: poolSeed
		)
	}

	// MARK: - Pure Static Helpers (Unit-Testable)

	typealias ResolvedReadingGoal = WidgetReadingStatsBuilder.ResolvedReadingGoal
	typealias ResolvedReadingTime = WidgetReadingStatsBuilder.ResolvedReadingTime

	static func resolveReadingGoal(
		targetWorks: Int,
		targetWords: Int,
		history: [String: ReadingStatsDailyEntry],
		currentYearWords: Int,
		currentYear: Int,
		currentYearCompletedWorks: Int? = nil
	) -> ResolvedReadingGoal {
		WidgetReadingStatsBuilder.resolveReadingGoal(
			targetWorks: targetWorks,
			targetWords: targetWords,
			history: history,
			currentYearWords: currentYearWords,
			currentYear: currentYear,
			currentYearCompletedWorks: currentYearCompletedWorks
		)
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
		WidgetReadingStatsBuilder.resolveReadingTime(
			enabled: enabled,
			dailyLimitEnabled: dailyLimitEnabled,
			dailyLimitMinutes: dailyLimitMinutes,
			bedtimeEnabled: bedtimeEnabled,
			bedtimeStartMinutesFromMidnight: bedtimeStartMinutesFromMidnight,
			bedtimeEndMinutesFromMidnight: bedtimeEndMinutesFromMidnight,
			usedTodaySeconds: usedTodaySeconds,
			usageDate: usageDate,
			recurringBreakEndDate: recurringBreakEndDate,
			now: now,
			calendar: calendar
		)
	}

	nonisolated static func deduplicatedArticles(_ articles: [Article]) -> [Article] {
		var seen = Set<String>()
		seen.reserveCapacity(articles.count)
		return articles.filter { seen.insert($0.articleID).inserted }
	}

	nonisolated static func allows(article: Article, ceiling: WidgetRatingCeiling) -> Bool {
		guard let ratings = article.ratings, !ratings.isEmpty else { return true }
		return ratings.allSatisfy { ceiling.allows(ratingRawValue: $0) }
	}

	nonisolated static func makeWorkItem(
		from article: Article,
		ignoredFreeformTags: Set<String> = []
	) -> WidgetWorkItem {
		let author = article.authors?.compactMap(\.name).sorted().joined(separator: ", ") ?? ""
		let primaryFandom = article.fandoms?.first ?? ""
		let readPercent = Int(((article.status.readingProgress ?? 0) * 100.0).rounded())
		let rating = shortRating(from: article.ratings?.first)
		let category = article.categories?.first ?? "Gen"
		let hasWarning = (article.warnings ?? []).contains { warning in
			let lower = warning.lowercased()
			return !lower.contains("no archive warnings") && !lower.isEmpty
		}
		let visibleAdditionalTags = (article.additionalTags ?? []).filter { rawTag in
			let normalized = TagNormalizer.normalize(rawTag)
			return !normalized.isEmpty && !ignoredFreeformTags.contains(normalized)
		}
		let tags = Array(visibleAdditionalTags.prefix(6))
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

	nonisolated static func shortRating(from raw: String?) -> String {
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

	nonisolated static func extractFulltextExcerpt(from rawHTML: String?, maxChars: Int = 240) -> String? {
		WidgetQuoteBuilder.extractFulltextExcerpt(from: rawHTML, maxChars: maxChars)
	}

	nonisolated static func extractSummaryQuote(from rawHTML: String?, maxChars: Int = 240, minChars: Int = 0) -> String? {
		WidgetQuoteBuilder.extractSummaryQuote(from: rawHTML, maxChars: maxChars, minChars: minChars)
	}

	nonisolated static func clipSentence(_ text: String, maxChars: Int) -> String {
		WidgetQuoteBuilder.clipSentence(text, maxChars: maxChars)
	}

	nonisolated static func buildFreeformTags(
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
				let key = TagNormalizer.normalize(cleaned)
				guard !key.isEmpty, !ignoredFreeformTags.contains(key) else { continue }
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

	nonisolated static func buildAnniversaryWorks(
		from articles: [Article],
		now: Date,
		calendar: Calendar,
		ignoredFreeformTags: Set<String> = []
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
			let base = makeWorkItem(from: article, ignoredFreeformTags: ignoredFreeformTags)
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
		WidgetReadingStatsBuilder.buildHeatmapDays(dailyWords: dailyWords, now: now, calendar: calendar)
	}

	static func isoDateKey(for date: Date, calendar: Calendar = .current) -> String {
		WidgetReadingStatsBuilder.isoDateKey(for: date, calendar: calendar)
	}
}
