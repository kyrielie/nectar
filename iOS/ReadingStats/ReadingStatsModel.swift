//
//  ReadingStatsModel.swift
//  NetNewsWire-iOS
//
//  Observable state behind `ReadingStatsView`: owns tracking toggle,
//  period/metric selection, and live stats reloading after reset.
//

import Foundation
import Account
import ReadingStats

@MainActor final class ReadingStatsModel: ObservableObject {

	@Published var trackingEnabled: Bool {
		didSet {
			AppDefaults.shared.readingStatsTrackingEnabled = trackingEnabled
			ReadingStatsTracker.shared.refreshTickerPolicy()
		}
	}

	@Published var isMonthlyPeriod = false
	@Published var statsMetric: StatsMetric = .words

	@Published private(set) var dailyHistory: [String: ReadingStatsDailyEntry]
	@Published private(set) var dailyWords: [String: Int]
	@Published private(set) var allTimeWords: Int
	@Published private(set) var currentYearWorksCompleted: Int = 0
	@Published private(set) var ignoredFandoms: Set<String> = []
	@Published private(set) var ignoredTags: Set<String> = []
	@Published var goalTargetWorks: Int {
		didSet { AppDefaults.shared.readingGoalTargetWorks = max(0, goalTargetWorks) }
	}
	@Published var goalTargetWords: Int {
		didSet { AppDefaults.shared.readingGoalTargetWords = max(0, goalTargetWords) }
	}

	init() {
		self.trackingEnabled = AppDefaults.shared.readingStatsTrackingEnabled
		self.dailyHistory = AppDefaults.shared.readingStatsDailyHistory
		self.dailyWords = AppDefaults.shared.readingStatsDailyWordCounts
		self.allTimeWords = AppDefaults.shared.readingStatsAllTimeWords
		self.goalTargetWorks = AppDefaults.shared.readingGoalTargetWorks
		self.goalTargetWords = AppDefaults.shared.readingGoalTargetWords
	}

	var currentYearWordsRead: Int {
		let currentYear = Calendar.current.component(.year, from: Date())
		return yearlyMonthData.first(where: { $0.year == currentYear })?.data.total ?? 0
	}

	var totals: ReadingStatsTotals {
		let end = Date()
		let start = Calendar.current.date(byAdding: .day, value: isMonthlyPeriod ? -29 : -6, to: Calendar.current.startOfDay(for: end)) ?? end
		return ReadingStatsCalendar.totals(history: dailyHistory, range: start...end, calendar: .current)
	}

	var streaks: (current: Int, longest: Int) {
		ReadingStatsCalendar.streakLengths(dailyWords: dailyWords)
	}

	var yearlyMonthData: [ReadingYearlyMonthData] {
		ReadingStatsCalendar.yearlyMonthData(dailyWords: dailyWords)
	}

	var fandomSlices: [(name: String, value: Int)] {
		let source = statsMetric == .works ? totals.worksByFandom : totals.byFandom
		let filtered = ignoredFandoms.isEmpty ? source : source.filter { !ignoredFandoms.contains($0.key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) }
		let sorted = filtered.sorted { $0.value > $1.value }
		guard sorted.count > 4 else { return sorted.map { ($0.key, $0.value) } }
		let top = sorted.prefix(4).map { ($0.key, $0.value) }
		let other = sorted.dropFirst(4).reduce(0) { $0 + $1.value }
		return other > 0 ? top + [("Other", other)] : top
	}

	var topTags: [(name: String, value: Int)] {
		let source = statsMetric == .works ? totals.worksByTag : totals.byTag
		let filtered = ignoredTags.isEmpty ? source : source.filter { !ignoredTags.contains($0.key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) }
		let sorted = filtered.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
		return Array(sorted.prefix(5).map { ($0.key, $0.value) })
	}

	private var worksCompletedRefreshGeneration: UInt64 = 0

	func reload() {
		dailyHistory = AppDefaults.shared.readingStatsDailyHistory
		dailyWords = AppDefaults.shared.readingStatsDailyWordCounts
		allTimeWords = AppDefaults.shared.readingStatsAllTimeWords
		refreshCurrentYearWorksCompleted()
	}

	private func refreshCurrentYearWorksCompleted() {
		worksCompletedRefreshGeneration &+= 1
		let generation = worksCompletedRefreshGeneration
		let account = AccountManager.shared.defaultAccount
		let calendar = Calendar.current
		let now = Date()
		let startOfYear = calendar.date(from: DateComponents(year: calendar.component(.year, from: now), month: 1, day: 1)) ?? now
		Task { [weak self] in
			let count = await account.fetchCompletedWorksCountAsync(
				since: startOfYear,
				excludingUniqueIDs: [GuideSampleWork.uniqueID]
			)
			let rules = await account.tagRules.fetchTagIgnoreRulesAsync()
			guard let self, generation == self.worksCompletedRefreshGeneration, !Task.isCancelled else {
				return
			}
			var fandoms = Set<String>()
			var tags = Set<String>()
			for rule in rules {
				let normalized = rule.normalizedValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
				guard !normalized.isEmpty else { continue }
				switch rule.kind {
				case .fandom:
					fandoms.insert(normalized)
				case .freeform:
					tags.insert(normalized)
				default:
					break
				}
			}
			self.currentYearWorksCompleted = count
			self.ignoredFandoms = fandoms
			self.ignoredTags = tags
		}
	}

	func resetReadingStats() {
		ReadingStatsTracker.shared.discardPendingStats()
		AppDefaults.shared.resetReadingStats()
		reload()
	}
}
