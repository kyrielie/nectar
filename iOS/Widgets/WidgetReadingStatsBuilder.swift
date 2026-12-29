//
//  WidgetReadingStatsBuilder.swift
//  Nectar
//
//  Builds WidgetTodayStats, WidgetInsightsSnapshot, reading goal progress,
//  reading time allowance/lockout, and activity heatmaps from AppDefaults
//  and ReadingStatsCalendar.
//

import Foundation
import ReadingStats
import ReadingTime

enum WidgetReadingStatsBuilder {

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

	@MainActor
	static func buildReadingStatsSnapshot(
		defaults: AppDefaults = .shared,
		now: Date,
		calendar: Calendar,
		currentYearCompletedWorks: Int? = nil
	) -> (WidgetTodayStats, WidgetInsightsSnapshot) {
		let history = defaults.readingStatsDailyHistory
		let dailyWords = defaults.readingStatsDailyWordCounts
		let todayKey = isoDateKey(for: now, calendar: calendar)
		let todayEntry = history[todayKey]

		let streaks = ReadingStatsCalendar.streakLengths(dailyWords: dailyWords, asOf: now, calendar: calendar)
		let yearly = ReadingStatsCalendar.yearlyMonthData(dailyWords: dailyWords, calendar: calendar)
		let currentYear = calendar.component(.year, from: now)
		let gregorianYear = gregorianCalendar(matching: calendar).component(.year, from: now)
		let currentYearData = yearly.first(where: { $0.year == currentYear })?.data

		let resolvedGoal = resolveReadingGoal(
			targetWorks: defaults.readingGoalTargetWorks,
			targetWords: defaults.readingGoalTargetWords,
			history: history,
			currentYearWords: currentYearData?.total ?? 0,
			currentYear: gregorianYear,
			currentYearCompletedWorks: currentYearCompletedWorks
		)

		let weekday = calendar.component(.weekday, from: now)
		let resolvedReadingTime = resolveReadingTime(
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

		let heatmapDays = buildHeatmapDays(dailyWords: dailyWords, now: now, calendar: calendar)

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

	static func gregorianCalendar(matching calendar: Calendar) -> Calendar {
		var gregorian = Calendar(identifier: .gregorian)
		gregorian.timeZone = calendar.timeZone
		gregorian.locale = Locale(identifier: "en_US_POSIX")
		return gregorian
	}

	static func isoDateKey(for date: Date, calendar: Calendar = .current) -> String {
		let gregorian = gregorianCalendar(matching: calendar)
		let comps = gregorian.dateComponents([.year, .month, .day], from: date)
		return String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
	}
}
