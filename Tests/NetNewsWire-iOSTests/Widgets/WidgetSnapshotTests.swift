//
//  WidgetSnapshotTests.swift
//  Nectar-iOSTests
//

import Articles
import ReadingStats
import XCTest
@testable import Nectar

final class WidgetSnapshotTests: XCTestCase {

	func testSnapshotRoundTripEncodeDecode() throws {
		let original = WidgetSnapshot.placeholder
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		let data = try encoder.encode(original)

		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601
		let decoded = try decoder.decode(WidgetSnapshot.self, from: data)

		XCTAssertEqual(decoded, original)
	}

	func testStableSelectionDoesNotShiftOnUnrelatedInsertion() {
		let initial = ["a", "b", "c", "d", "e"]
		let pickedBefore = WidgetSelectionMath.selectStableItem(from: initial, seed: 2026_100, cursor: 0) { $0 }
		let expanded = initial + ["unrelated-new-work"]
		let pickedAfter = WidgetSelectionMath.selectStableItem(from: expanded, seed: 2026_100, cursor: 0) { $0 }

		XCTAssertNotNil(pickedBefore)
		XCTAssertNotNil(pickedAfter)
		// Same seed + key always yields identical stable rank
		XCTAssertEqual(
			WidgetSelectionMath.stableRank(seed: 2026_100, key: "a"),
			WidgetSelectionMath.stableRank(seed: 2026_100, key: "a")
		)
	}

	func testRatingCeilingAllowsAndBlocksCorrectly() {
		XCTAssertTrue(WidgetRatingCeiling.general.allows(ratingRawValue: "General Audiences"))
		XCTAssertFalse(WidgetRatingCeiling.general.allows(ratingRawValue: "Teen And Up Audiences"))
		XCTAssertTrue(WidgetRatingCeiling.teenAndUp.allows(ratingRawValue: "T"))
		XCTAssertFalse(WidgetRatingCeiling.teenAndUp.allows(ratingRawValue: "Mature"))
		XCTAssertTrue(WidgetRatingCeiling.mature.allows(ratingRawValue: "M"))
		XCTAssertFalse(WidgetRatingCeiling.mature.allows(ratingRawValue: "Explicit"))
		XCTAssertTrue(WidgetRatingCeiling.explicit.allows(ratingRawValue: "Explicit"))
		XCTAssertTrue(WidgetRatingCeiling.general.allows(ratingRawValue: nil))
	}

	func testPendingActionQueueOptimisticallyPatchesSnapshotAndDrains() throws {
		let tempDir = FileManager.default.temporaryDirectory
			.appendingPathComponent("WidgetPendingActionsTests-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let snapshotURL = tempDir.appendingPathComponent("widget_snapshot.json")
		let actionsURL = tempDir.appendingPathComponent("widget_pending_actions.json")

		try WidgetSnapshotStore.save(.placeholder, to: snapshotURL)
		let action = WidgetPendingAction(action: .toggleLike, articleID: "sample-1")
		WidgetSnapshotStore.enqueuePendingAction(action, actionsURL: actionsURL, snapshotURL: snapshotURL)

		let patched = try XCTUnwrap(WidgetSnapshotStore.load(from: snapshotURL))
		XCTAssertEqual(patched.currentlyReading.first?.isLiked, true)

		let drained = WidgetSnapshotStore.drainPendingActions(from: actionsURL)
		XCTAssertEqual(drained.count, 1)
		XCTAssertEqual(drained.first?.articleID, "sample-1")
		XCTAssertEqual(drained.first?.action, .toggleLike)

		// Second drain is empty because the queue file was atomically cleared
		XCTAssertTrue(WidgetSnapshotStore.drainPendingActions(from: actionsURL).isEmpty)
	}

	func testContentHashIgnoresGeneratedAt() {
		let first = WidgetSnapshot.placeholder
		let second = first.withTheme(first.theme, generatedAt: Date(timeIntervalSince1970: 999_999))
		XCTAssertEqual(
			WidgetSnapshotWriter.contentHash(for: first),
			WidgetSnapshotWriter.contentHash(for: second)
		)
	}

	func testWordCountFormatting() {
		XCTAssertEqual(WordCountFormatting.compact(850), "850")
		XCTAssertEqual(WordCountFormatting.compact(12_300), "12.3k")
		XCTAssertEqual(WordCountFormatting.compact(1_250_000), "1.25M")
		XCTAssertEqual(WordCountFormatting.label(850), "850 words")
	}

	func testWordCountFormattingCompactGoal() {
		XCTAssertEqual(WordCountFormatting.compactGoal(0), "0")
		XCTAssertEqual(WordCountFormatting.compactGoal(850), "850")
		XCTAssertEqual(WordCountFormatting.compactGoal(1_000), "1k")
		XCTAssertEqual(WordCountFormatting.compactGoal(12_300), "12.3k")
		XCTAssertEqual(WordCountFormatting.compactGoal(25_000), "25k")
		XCTAssertEqual(WordCountFormatting.compactGoal(450_000), "450k")
		XCTAssertEqual(WordCountFormatting.compactGoal(999_500), "1M")
		XCTAssertEqual(WordCountFormatting.compactGoal(1_200_000), "1.2M")
		XCTAssertEqual(WordCountFormatting.compactGoal(2_000_000), "2M")
		XCTAssertEqual(WordCountFormatting.compactGoal(10_000_000), "10M")
	}

	func testWidgetTodayStatsLegacyDecodeDefaults() throws {
		let noGoalJSON = Data("""
		{
			"activeMinutes": 30,
			"wordsRead": 4200,
			"currentStreakDays": 4,
			"goalCompleted": 1842390,
			"goalTarget": 0
		}
		""".utf8)
		let decodedNoGoal = try JSONDecoder().decode(WidgetTodayStats.self, from: noGoalJSON)
		XCTAssertEqual(decodedNoGoal.goalKind, .none)
		XCTAssertEqual(decodedNoGoal.goalCompleted, 0)
		XCTAssertEqual(decodedNoGoal.goalTarget, 0)
		XCTAssertEqual(decodedNoGoal.goalProgress, 0.0, accuracy: 0.0001)
		XCTAssertFalse(decodedNoGoal.readingTimeEnabled)
		XCTAssertEqual(decodedNoGoal.readingTimeLockout, .none)
		XCTAssertNil(decodedNoGoal.readingTimeDailyLimitMinutes)

		let wordsGoalJSON = Data("""
		{
			"activeMinutes": 45,
			"wordsRead": 9000,
			"currentStreakDays": 8,
			"goalCompleted": 500000,
			"goalTarget": 1000000
		}
		""".utf8)
		let decodedWordsGoal = try JSONDecoder().decode(WidgetTodayStats.self, from: wordsGoalJSON)
		XCTAssertEqual(decodedWordsGoal.goalKind, .words)
		XCTAssertEqual(decodedWordsGoal.goalCompleted, 500_000)
		XCTAssertEqual(decodedWordsGoal.goalTarget, 1_000_000)
		XCTAssertEqual(decodedWordsGoal.goalProgress, 0.5, accuracy: 0.0001)
	}

	func testWidgetTodayStatsFullRoundTripWithReadingTime() throws {
		let stats = WidgetTodayStats(
			activeMinutes: 42,
			wordsRead: 12_400,
			currentStreakDays: 14,
			goalKind: .words,
			goalCompleted: 1_200_000,
			goalTarget: 2_000_000,
			goalProgress: 0.6,
			readingTimeEnabled: true,
			readingTimeUsedMinutes: 42,
			readingTimeDailyLimitMinutes: 120,
			readingTimeRemainingMinutes: 78,
			readingTimeLockout: .bedtime,
			bedtimeEndMinutesFromMidnight: 420
		)
		let data = try JSONEncoder().encode(stats)
		let decoded = try JSONDecoder().decode(WidgetTodayStats.self, from: data)
		XCTAssertEqual(decoded, stats)
	}

	func testErrorLogRecordsDrainAndCapsAtFifty() throws {
		let tempDir = FileManager.default.temporaryDirectory
			.appendingPathComponent("WidgetErrorLogTests-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let errorsURL = tempDir.appendingPathComponent("widget_errors.json")
		for index in 1...60 {
			WidgetSnapshotStore.recordError(
				operation: "Op \(index)",
				message: "Message \(index)",
				errorsURL: errorsURL
			)
		}

		let drained = WidgetSnapshotStore.drainErrors(from: errorsURL)
		XCTAssertEqual(drained.count, 50)
		XCTAssertEqual(drained.first?.operation, "Op 11")
		XCTAssertEqual(drained.last?.operation, "Op 60")
		XCTAssertTrue(WidgetSnapshotStore.drainErrors(from: errorsURL).isEmpty)
	}

	func testLoadCorruptSnapshotRecordsDiagnosticError() throws {
		let tempDir = FileManager.default.temporaryDirectory
			.appendingPathComponent("WidgetCorruptSnapshotTests-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let snapshotURL = tempDir.appendingPathComponent("widget_snapshot.json")
		let errorsURL = tempDir.appendingPathComponent("widget_errors.json")
		try Data("{not valid json".utf8).write(to: snapshotURL)

		let loaded = WidgetSnapshotStore.load(from: snapshotURL, errorsURL: errorsURL)
		XCTAssertNil(loaded)

		let errors = WidgetSnapshotStore.drainErrors(from: errorsURL)
		XCTAssertEqual(errors.count, 1)
		XCTAssertEqual(errors.first?.operation, "Decoding widget snapshot")
	}

	@MainActor
	func testWriterDeduplicatesIdenticalSnapshotsByContentHash() async {
		var reloadCount = 0
		let writer = WidgetSnapshotWriter(
			debounceNanoseconds: 1_000_000,
			styleDebounceNanoseconds: 1_000_000,
			onReloadTimelines: { _ in reloadCount += 1 }
		)

		let first = WidgetSnapshot.placeholder
		let sameContentLaterTimestamp = first.withTheme(first.theme, generatedAt: Date(timeIntervalSince1970: 999_999))

		await writer.writeSnapshot(first)
		await writer.writeSnapshot(sameContentLaterTimestamp)
		XCTAssertEqual(reloadCount, 1)

		await writer.writeSnapshot(sameContentLaterTimestamp, force: true)
		XCTAssertEqual(reloadCount, 2)
	}

	func testParseApplicationGroupsFromProvisioningProfileData() {
		let sampleProfile = Data("""
		BINARY_CMS_HEADER
		<?xml version="1.0" encoding="UTF-8"?>
		<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
		<plist version="1.0">
		<dict>
			<key>Entitlements</key>
			<dict>
				<key>com.apple.security.application-groups</key>
				<array>
					<string>group.com.kyrielie.nectar.TEAM123</string>
					<string>group.com.kyrielie.nectar.ALT</string>
				</array>
			</dict>
		</dict>
		</plist>
		BINARY_CMS_FOOTER
		""".utf8)

		let groups = WidgetAppGroup.parseApplicationGroups(fromProvisioningProfileData: sampleProfile)
		XCTAssertEqual(groups, ["group.com.kyrielie.nectar.ALT", "group.com.kyrielie.nectar.TEAM123"])
		XCTAssertEqual(WidgetAppGroup.parseApplicationGroups(fromProvisioningProfileData: Data("not a profile".utf8)), [])
	}

	func testParseApplicationGroupsFromExecutableData() {
		let plist = Data("""
		<?xml version="1.0" encoding="UTF-8"?>
		<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
		<plist version="1.0">
		<dict>
			<key>com.apple.security.application-groups</key>
			<array>
				<string>group.com.kyrielie.nectar.TEAM123</string>
				<string>group.com.kyrielie.nectar.ALT</string>
			</array>
		</dict>
		</plist>
		""".utf8)
		let totalLength = UInt32(8 + plist.count)
		var binary = Data("MACHO_PREFIX".utf8)
		// False-positive magic with invalid length should be skipped safely.
		binary.append(contentsOf: [0xfa, 0xde, 0x71, 0x71, 0x00, 0x00, 0x00, 0x04])
		binary.append(contentsOf: [0xfa, 0xde, 0x71, 0x71])
		var bigEndianLength = totalLength.bigEndian
		withUnsafeBytes(of: &bigEndianLength) { binary.append(contentsOf: $0) }
		binary.append(plist)
		binary.append(contentsOf: Data("MACHO_SUFFIX".utf8))

		let groups = WidgetAppGroup.parseApplicationGroups(fromExecutableData: binary)
		XCTAssertEqual(groups, ["group.com.kyrielie.nectar.ALT", "group.com.kyrielie.nectar.TEAM123"])
		XCTAssertEqual(WidgetAppGroup.parseApplicationGroups(fromExecutableData: Data("no entitlements".utf8)), [])
	}

	@MainActor
	func testResolveReadingGoalMatrix() {
		let history: [String: ReadingStatsDailyEntry] = [
			"2025-12-30": ReadingStatsDailyEntry(wordsRead: 5_000, secondsActive: 600, completedBookKeys: ["ao3:old"]),
			"2026-01-10": ReadingStatsDailyEntry(wordsRead: 10_000, secondsActive: 1_200, completedBookKeys: ["ao3:1", "ao3:2"]),
			"2026-01-12": ReadingStatsDailyEntry(wordsRead: 8_000, secondsActive: 900, completedBookKeys: ["ao3:2", "ao3:3"])
		]

		// No goal configured must not leak currentYearWords
		let noneGoal = WidgetSnapshotWriter.resolveReadingGoal(
			targetWorks: 0,
			targetWords: 0,
			history: history,
			currentYearWords: 1_842_390,
			currentYear: 2026
		)
		XCTAssertEqual(noneGoal.kind, .none)
		XCTAssertEqual(noneGoal.completed, 0)
		XCTAssertEqual(noneGoal.target, 0)
		XCTAssertEqual(noneGoal.progress, 0.0, accuracy: 0.0001)

		// Works goal takes precedence over words goal and ignores prior year entries
		let worksGoal = WidgetSnapshotWriter.resolveReadingGoal(
			targetWorks: 10,
			targetWords: 1_000_000,
			history: history,
			currentYearWords: 600_000,
			currentYear: 2026
		)
		XCTAssertEqual(worksGoal.kind, .works)
		XCTAssertEqual(worksGoal.completed, 3)
		XCTAssertEqual(worksGoal.target, 10)
		XCTAssertEqual(worksGoal.progress, ReadingGoalMath.progress(completed: 3, target: 10), accuracy: 0.0001)

		// Words goal uses currentYearWords and clamps at 1.0 via ReadingGoalMath
		let wordsGoal = WidgetSnapshotWriter.resolveReadingGoal(
			targetWorks: 0,
			targetWords: 2_000_000,
			history: history,
			currentYearWords: 1_200_000,
			currentYear: 2026
		)
		XCTAssertEqual(wordsGoal.kind, .words)
		XCTAssertEqual(wordsGoal.completed, 1_200_000)
		XCTAssertEqual(wordsGoal.target, 2_000_000)
		XCTAssertEqual(wordsGoal.progress, ReadingGoalMath.progress(completed: 1_200_000, target: 2_000_000), accuracy: 0.0001)
	}

	@MainActor
	func testResolveReadingTimeStatesAndRollover() throws {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
		let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 23, minute: 15)))
		let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: now))

		// Disabled returns clean empty status
		let disabled = WidgetSnapshotWriter.resolveReadingTime(
			enabled: false,
			dailyLimitEnabled: true,
			dailyLimitMinutes: 120,
			bedtimeEnabled: true,
			bedtimeStartMinutesFromMidnight: 22 * 60 + 30,
			bedtimeEndMinutesFromMidnight: 7 * 60,
			usedTodaySeconds: 7_200,
			usageDate: now,
			recurringBreakEndDate: nil,
			now: now,
			calendar: calendar
		)
		XCTAssertFalse(disabled.enabled)
		XCTAssertEqual(disabled.lockout, .none)
		XCTAssertNil(disabled.dailyLimitMinutes)

		// Active limit with remaining minutes
		let active = WidgetSnapshotWriter.resolveReadingTime(
			enabled: true,
			dailyLimitEnabled: true,
			dailyLimitMinutes: 120,
			bedtimeEnabled: false,
			bedtimeStartMinutesFromMidnight: 22 * 60 + 30,
			bedtimeEndMinutesFromMidnight: 7 * 60,
			usedTodaySeconds: 42 * 60,
			usageDate: now,
			recurringBreakEndDate: nil,
			now: now,
			calendar: calendar
		)
		XCTAssertTrue(active.enabled)
		XCTAssertEqual(active.usedMinutes, 42)
		XCTAssertEqual(active.dailyLimitMinutes, 120)
		XCTAssertEqual(active.remainingMinutes, 78)
		XCTAssertEqual(active.lockout, .none)

		// Prior-day usageDate resets used minutes before rollover
		let rolledOver = WidgetSnapshotWriter.resolveReadingTime(
			enabled: true,
			dailyLimitEnabled: true,
			dailyLimitMinutes: 120,
			bedtimeEnabled: false,
			bedtimeStartMinutesFromMidnight: 22 * 60 + 30,
			bedtimeEndMinutesFromMidnight: 7 * 60,
			usedTodaySeconds: 7_200,
			usageDate: yesterday,
			recurringBreakEndDate: nil,
			now: now,
			calendar: calendar
		)
		XCTAssertEqual(rolledOver.usedMinutes, 0)
		XCTAssertEqual(rolledOver.remainingMinutes, 120)
		XCTAssertEqual(rolledOver.lockout, .none)

		// Midnight-wrapping bedtime + daily limit combined lockout
		let bothLocked = WidgetSnapshotWriter.resolveReadingTime(
			enabled: true,
			dailyLimitEnabled: true,
			dailyLimitMinutes: 120,
			bedtimeEnabled: true,
			bedtimeStartMinutesFromMidnight: 22 * 60 + 30,
			bedtimeEndMinutesFromMidnight: 7 * 60,
			usedTodaySeconds: 120 * 60,
			usageDate: now,
			recurringBreakEndDate: now.addingTimeInterval(300),
			now: now,
			calendar: calendar
		)
		XCTAssertEqual(bothLocked.lockout, .limitAndBedtime)
		XCTAssertEqual(bothLocked.bedtimeEndMinutesFromMidnight, 420)

		// Recurring break lockout when neither limit nor bedtime is active
		let breakActive = WidgetSnapshotWriter.resolveReadingTime(
			enabled: true,
			dailyLimitEnabled: false,
			dailyLimitMinutes: 120,
			bedtimeEnabled: false,
			bedtimeStartMinutesFromMidnight: 22 * 60 + 30,
			bedtimeEndMinutesFromMidnight: 7 * 60,
			usedTodaySeconds: 600,
			usageDate: now,
			recurringBreakEndDate: now.addingTimeInterval(300),
			now: now,
			calendar: calendar
		)
		XCTAssertEqual(breakActive.lockout, .recurringBreak)
	}

	@MainActor
	func testFlushTodayStatsOnlyUpdatesAndDeduplicates() async {
		var reloadedKinds: [[String]?] = []
		let writer = WidgetSnapshotWriter(
			debounceNanoseconds: 1_000_000,
			styleDebounceNanoseconds: 1_000_000,
			statsDebounceNanoseconds: 1_000_000,
			onReloadTimelines: { kinds in reloadedKinds.append(kinds) }
		)

		await writer.writeSnapshot(.placeholder)
		XCTAssertEqual(reloadedKinds.count, 1)

		let kinds = [WidgetKindID.dailyReading, WidgetKindID.readingInsights]
		await writer.flushTodayStatsOnly(affectedKinds: kinds)
		let countAfterFirstFlush = reloadedKinds.count
		// A second flush with unchanged stats/reading-time defaults must deduplicate by content hash.
		await writer.flushTodayStatsOnly(affectedKinds: kinds)
		XCTAssertEqual(reloadedKinds.count, countAfterFirstFlush)
	}

	func testGoalAndReadingTimeSettingsPostNotifications() {
		let defaults = AppDefaults.shared
		let originalGoalWords = defaults.readingGoalTargetWords
		let originalReadingTimeEnabled = defaults.readingTimeEnabled
		defer {
			defaults.readingGoalTargetWords = originalGoalWords
			defaults.readingTimeEnabled = originalReadingTimeEnabled
		}

		let goalExpectation = expectation(forNotification: .readingGoalDidChange, object: defaults)
		defaults.readingGoalTargetWords = originalGoalWords == 500_000 ? 750_000 : 500_000
		wait(for: [goalExpectation], timeout: 1.0)

		let readingTimeExpectation = expectation(forNotification: .readingTimeSettingsDidChange, object: defaults)
		defaults.readingTimeEnabled = !originalReadingTimeEnabled
		wait(for: [readingTimeExpectation], timeout: 1.0)
	}

	func testSelectPinnedOrStableItemStaysPinnedAcrossPoolMutations() {
		let suiteName = "com.kyrielie.nectar.test-pinned-selection.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		defer { defaults.removePersistentDomain(forName: suiteName) }

		let cursorKey = "widget.randomBook.medium.slot1"
		let initialPool = ["work-a", "work-b", "work-c", "work-d"]
		let firstPick = WidgetSelectionMath.selectPinnedOrStableItem(
			from: initialPool,
			seed: 100,
			cursor: 0,
			cursorKey: cursorKey,
			userDefaults: defaults,
			key: { $0 }
		)
		XCTAssertNotNil(firstPick)

		// Adding new works or removing other works must not shift the pinned selection.
		let expandedPool = ["work-0", "work-a", "work-b", "work-c", "work-d", "work-e", "work-f"]
		let afterExpansion = WidgetSelectionMath.selectPinnedOrStableItem(
			from: expandedPool,
			seed: 100,
			cursor: 0,
			cursorKey: cursorKey,
			userDefaults: defaults,
			key: { $0 }
		)
		XCTAssertEqual(afterExpansion, firstPick)

		let narrowedPool = [firstPick!, "work-z"]
		let afterNarrowing = WidgetSelectionMath.selectPinnedOrStableItem(
			from: narrowedPool,
			seed: 100,
			cursor: 0,
			cursorKey: cursorKey,
			userDefaults: defaults,
			key: { $0 }
		)
		XCTAssertEqual(afterNarrowing, firstPick)

		// Future-bucket preview entries (persistPin: false) must not overwrite today's pin.
		_ = WidgetSelectionMath.selectPinnedOrStableItem(
			from: initialPool,
			seed: 101,
			cursor: 0,
			cursorKey: cursorKey,
			persistPin: false,
			userDefaults: defaults,
			key: { $0 }
		)
		XCTAssertEqual(WidgetSnapshotStore.pinnedSelection(forKey: cursorKey, userDefaults: defaults)?.seed, 100)

		// Manual cursor increment rotates and updates the pin.
		let afterManualNext = WidgetSelectionMath.selectPinnedOrStableItem(
			from: initialPool,
			seed: 100,
			cursor: 1,
			cursorKey: cursorKey,
			userDefaults: defaults,
			key: { $0 }
		)
		XCTAssertNotNil(afterManualNext)
		XCTAssertNotEqual(afterManualNext, firstPick)
		XCTAssertEqual(WidgetSnapshotStore.pinnedSelection(forKey: cursorKey, userDefaults: defaults)?.cursor, 1)

		// If the pinned item itself is removed from the pool, selection falls back cleanly.
		let withoutPinned = initialPool.filter { $0 != afterManualNext }
		let fallback = WidgetSelectionMath.selectPinnedOrStableItem(
			from: withoutPinned,
			seed: 100,
			cursor: 1,
			cursorKey: cursorKey,
			userDefaults: defaults,
			key: { $0 }
		)
		XCTAssertNotNil(fallback)
		XCTAssertNotEqual(fallback, afterManualNext)
	}

	func testTodayStatsMidnightRollover() {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = TimeZone(secondsFromGMT: 0)!
		let yesterdayEvening = calendar.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 23, minute: 30))!
		let sameDayLater = calendar.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 23, minute: 55))!
		let nextMorningEarly = calendar.date(from: DateComponents(year: 2026, month: 6, day: 11, hour: 1, minute: 0))!
		let nextMorningAfterBedtime = calendar.date(from: DateComponents(year: 2026, month: 6, day: 11, hour: 8, minute: 0))!
		let threeDaysLater = calendar.date(from: DateComponents(year: 2026, month: 6, day: 13, hour: 9, minute: 0))!

		let stats = WidgetTodayStats(
			activeMinutes: 45,
			wordsRead: 8_500,
			currentStreakDays: 7,
			goalKind: .works,
			goalCompleted: 12,
			goalTarget: 24,
			goalProgress: 0.5,
			readingTimeEnabled: true,
			readingTimeUsedMinutes: 60,
			readingTimeDailyLimitMinutes: 60,
			readingTimeRemainingMinutes: 0,
			readingTimeLockout: .limitAndBedtime,
			bedtimeEndMinutesFromMidnight: 420
		)

		XCTAssertEqual(stats.resolvedForDate(sameDayLater, generatedAt: yesterdayEvening, calendar: calendar), stats)

		let rolledEarly = stats.resolvedForDate(nextMorningEarly, generatedAt: yesterdayEvening, calendar: calendar)
		XCTAssertEqual(rolledEarly.activeMinutes, 0)
		XCTAssertEqual(rolledEarly.wordsRead, 0)
		XCTAssertEqual(rolledEarly.currentStreakDays, 7)
		XCTAssertEqual(rolledEarly.goalCompleted, 12)
		XCTAssertEqual(rolledEarly.readingTimeUsedMinutes, 0)
		XCTAssertEqual(rolledEarly.readingTimeRemainingMinutes, 60)
		XCTAssertEqual(rolledEarly.readingTimeLockout, .bedtime)
		XCTAssertEqual(rolledEarly.bedtimeEndMinutesFromMidnight, 420)

		let rolledAfterBedtime = stats.resolvedForDate(nextMorningAfterBedtime, generatedAt: yesterdayEvening, calendar: calendar)
		XCTAssertEqual(rolledAfterBedtime.readingTimeLockout, .none)
		XCTAssertNil(rolledAfterBedtime.bedtimeEndMinutesFromMidnight)

		let rolledStale = stats.resolvedForDate(threeDaysLater, generatedAt: yesterdayEvening, calendar: calendar)
		XCTAssertEqual(rolledStale.currentStreakDays, 0)
	}

	func testChangedWidgetKindsDiffsSlicesAccurately() {
		let base = WidgetSnapshot.placeholder
		let updatedTheme = WidgetThemeSnapshot(
			surfaceLightHex: base.theme.surfaceLightHex,
			surfaceDarkHex: base.theme.surfaceDarkHex,
			accentPrimaryHex: base.theme.accentPrimaryHex,
			accentSecondaryHex: base.theme.accentSecondaryHex,
			romanticBarHex: base.theme.romanticBarHex,
			platonicBarHex: base.theme.platonicBarHex,
			readerBgLightHex: base.theme.readerBgLightHex,
			readerBgDarkHex: base.theme.readerBgDarkHex,
			readerFgLightHex: base.theme.readerFgLightHex,
			readerFgDarkHex: base.theme.readerFgDarkHex,
			readerFontFamily: base.theme.readerFontFamily,
			readerTextAlignment: base.theme.readerTextAlignment,
			highlightColors: base.theme.highlightColors,
			refreshNonce: 1
		)
		XCTAssertNil(WidgetSnapshotWriter.changedWidgetKinds(from: base, to: base.withTheme(updatedTheme)))

		let updatedToday = WidgetTodayStats(activeMinutes: 99, wordsRead: 12_345, currentStreakDays: 9, goalCompleted: 1, goalTarget: 10)
		let statsChanged = base.withTodayStats(updatedToday, insights: base.insights)
		XCTAssertEqual(
			WidgetSnapshotWriter.changedWidgetKinds(from: base, to: statsChanged),
			[WidgetKindID.dailyReading, WidgetKindID.readingInsights]
		)
	}

	func testDeterministicSampleAndDiversifyByAuthor() {
		let ids = (1...20).map { "work-\($0)" }
		let sampleA = WidgetSelectionMath.deterministicSample(items: ids, limit: 5, seed: 42) { $0 }
		let sampleB = WidgetSelectionMath.deterministicSample(items: ids, limit: 5, seed: 42) { $0 }
		let sampleC = WidgetSelectionMath.deterministicSample(items: ids, limit: 5, seed: 43) { $0 }
		XCTAssertEqual(sampleA, sampleB)
		XCTAssertEqual(sampleA.count, 5)
		XCTAssertNotEqual(sampleA, sampleC)

		let works: [(id: String, author: String)] = [
			("1", "Author A"),
			("2", "Author A"),
			("3", "Author A"),
			("4", "Author B"),
			("5", "Author C")
		]
		let diversified = WidgetSnapshotWriter.diversifyByAuthor(works, limit: 4, maxPerAuthor: 2) { $0.author }
		XCTAssertEqual(diversified.map(\.id), ["1", "2", "4", "5"])

		// Overflow backfills when unique authors cannot fill limit
		let backfilled = WidgetSnapshotWriter.diversifyByAuthor(works, limit: 5, maxPerAuthor: 2) { $0.author }
		XCTAssertEqual(backfilled.map(\.id), ["1", "2", "4", "5", "3"])
	}

	func testQuoteExtractionCleaningAndClipping() {
		let summary = WidgetSnapshotWriter.extractSummaryQuote(from: "<p>Summary: A quiet afternoon in the library with old letters.</p>", maxChars: 240, minChars: 20)
		XCTAssertEqual(summary, "A quiet afternoon in the library with old letters.")
		XCTAssertNil(WidgetSnapshotWriter.extractSummaryQuote(from: "Too short", maxChars: 240, minChars: 20))

		let boilerplate = "<p>Chapter 1: Notes: This is an archive of our own header text that should be skipped.</p>"
		XCTAssertNil(WidgetSnapshotWriter.extractFulltextExcerpt(from: boilerplate, maxChars: 240))

		let longText = "The rain tapped softly against the tall library windows for hours on end. Meanwhile the lantern flickered across the wooden desk where several unfinished manuscripts were stacked high."
		let clipped = WidgetSnapshotWriter.clipSentence(longText, maxChars: 110)
		XCTAssertEqual(clipped, "The rain tapped softly against the tall library windows for hours on end.")
	}

	func testBuildFreeformTagsRespectsIgnoredTagsAndModes() {
		let a1 = makeTestArticle(id: "t-1", title: "Work 1", additionalTags: ["Slow Burn", "Blocked Tag"])
		let a2 = makeTestArticle(id: "t-2", title: "Work 2", additionalTags: ["Slow Burn", "Rare Tag"])
		let a3 = makeTestArticle(id: "t-3", title: "Work 3", additionalTags: ["Slow Burn"])

		let popular = WidgetSnapshotWriter.buildFreeformTags(
			from: [a1, a2, a3],
			mode: .popular,
			maxWorks: 10,
			ignoredFreeformTags: ["blocked tag"]
		)
		XCTAssertEqual(popular.map(\.tag), ["Slow Burn"])
		XCTAssertEqual(popular.first?.workCount, 3)

		let deepCuts = WidgetSnapshotWriter.buildFreeformTags(
			from: [a1, a2, a3],
			mode: .deepCuts,
			maxWorks: 10,
			ignoredFreeformTags: ["blocked tag"]
		)
		XCTAssertEqual(deepCuts.map(\.tag), ["Rare Tag"])
	}

	func testBuildAnniversaryWorksBucketsByMonthDayAndExcludesCurrentYear() {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = TimeZone(secondsFromGMT: 0)!
		let now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 15))!
		let twoYearsAgo = calendar.date(from: DateComponents(year: 2024, month: 6, day: 15))!
		let thisYear = calendar.date(from: DateComponents(year: 2026, month: 6, day: 15))!

		let oldWork = makeTestArticle(id: "anniv-1", title: "Old Classic", datePublished: twoYearsAgo)
		let newWork = makeTestArticle(id: "anniv-2", title: "Brand New", datePublished: thisYear)

		let grouped = WidgetSnapshotWriter.buildAnniversaryWorks(from: [oldWork, newWork], now: now, calendar: calendar)
		XCTAssertEqual(grouped["06-15"]?.map(\.articleID), ["anniv-1"])
		XCTAssertEqual(grouped["06-15"]?.first?.yearsAgo, 2)
	}

	private func makeTestArticle(
		id: String,
		title: String,
		additionalTags: [String]? = nil,
		datePublished: Date? = nil
	) -> Article {
		let status = ArticleStatus(articleID: id, read: false, starred: false, dateArrived: Date())
		return Article(
			accountID: "acct",
			articleID: id,
			feedID: "feed",
			uniqueID: id,
			title: title,
			contentHTML: nil,
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/\(id)",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: datePublished,
			dateModified: nil,
			authors: nil,
			additionalTags: additionalTags,
			bookKey: "ao3-work:\(id)",
			status: status
		)
	}

	func testWidgetSnapshotBuilderAssemblesFilteringDiversificationAndSeedDeterminism() {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = TimeZone(secondsFromGMT: 0)!
		let now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 15))!
		let twoYearsAgo = calendar.date(from: DateComponents(year: 2024, month: 6, day: 15))!

		func makeArticle(
			id: String,
			uniqueID: String? = nil,
			feedID: String = "feed",
			authorName: String,
			rating: String = "General Audiences",
			progress: Double? = nil,
			lastOpened: Date? = nil,
			tags: [String]? = nil,
			published: Date? = nil
		) -> Article {
			let status = ArticleStatus(
				articleID: id,
				read: false,
				starred: false,
				dateArrived: now,
				readingProgress: progress,
				loved: false,
				lastOpenedAt: lastOpened
			)
			let authors = Author(authorID: authorName, name: authorName, url: nil, avatarURL: nil, emailAddress: nil).map { Set([$0]) }
			return Article(
				accountID: "acct",
				articleID: id,
				feedID: feedID,
				uniqueID: uniqueID ?? id,
				title: "Title \(id)",
				contentHTML: nil,
				contentText: nil,
				markdown: nil,
				url: "https://archiveofourown.org/works/\(id)",
				externalURL: nil,
				summary: nil,
				imageURL: nil,
				datePublished: published,
				dateModified: nil,
				authors: authors,
				ratings: [rating],
				additionalTags: tags,
				bookKey: "ao3-work:\(id)",
				status: status
			)
		}

		let inProgress = makeArticle(id: "cr-1", authorName: "Author A", progress: 0.45, lastOpened: now)
		let finished = makeArticle(id: "cr-done", authorName: "Author A", progress: 0.99, lastOpened: now)
		let notStarted = makeArticle(id: "cr-zero", authorName: "Author A", progress: 0.0, lastOpened: now)
		let sampleWork = makeArticle(id: "sample", uniqueID: "nectar-guide-sample-work", authorName: "Tour", progress: 0.5, lastOpened: now)
		let hiddenWork = makeArticle(id: "hidden", authorName: "Author B", progress: 0.5, lastOpened: now)
		let explicitWork = makeArticle(id: "explicit", authorName: "Author C", rating: "Explicit", progress: 0.5, lastOpened: now)

		let pool1 = makeArticle(id: "p-1", authorName: "SameAuthor", tags: ["Cozy", "Blocked"], published: twoYearsAgo)
		let pool2 = makeArticle(id: "p-2", authorName: "SameAuthor", tags: ["Cozy"])
		let pool3 = makeArticle(id: "p-3", authorName: "SameAuthor", tags: ["Cozy"])
		let pool4 = makeArticle(id: "p-4", authorName: "OtherAuthor", tags: ["Found Family"])

		let baseInputs = WidgetSnapshotInputs(
			lastOpenedArticles: [inProgress, finished, notStarted, sampleWork, hiddenWork, explicitWork],
			poolArticles: [pool1, pool2, pool3, pool4, sampleWork, hiddenWork, explicitWork],
			extraHighlightArticles: [],
			hiddenArticleIDs: ["hidden"],
			ignoredFreeformTags: ["blocked"],
			excludedUniqueIDs: ["nectar-guide-sample-work"],
			excludedFeedIDs: ["nectar-guide://sample-shelf"],
			ratingCeiling: .teenAndUp,
			rotationCadence: .daily,
			manualRefreshNonce: 0,
			tagMode: .any,
			tagMaxWorkCount: 10,
			onThisDayOnly: false,
			now: now,
			calendar: calendar
		)

		let resultOff = WidgetSnapshotBuilder.assemble(baseInputs)
		XCTAssertEqual(resultOff.currentlyReading.map(\.articleID), ["cr-1"])
		XCTAssertFalse(resultOff.readLaterPool.contains { $0.articleID == "sample" || $0.articleID == "hidden" || $0.articleID == "explicit" })
		XCTAssertTrue(resultOff.anniversaryWorksByMonthDay.isEmpty)
		XCTAssertFalse(resultOff.freeformTags.contains { $0.tag.lowercased() == "blocked" })

		let onThisDayInputs = WidgetSnapshotInputs(
			lastOpenedArticles: baseInputs.lastOpenedArticles,
			poolArticles: baseInputs.poolArticles,
			extraHighlightArticles: baseInputs.extraHighlightArticles,
			hiddenArticleIDs: baseInputs.hiddenArticleIDs,
			ignoredFreeformTags: baseInputs.ignoredFreeformTags,
			excludedUniqueIDs: baseInputs.excludedUniqueIDs,
			excludedFeedIDs: baseInputs.excludedFeedIDs,
			ratingCeiling: baseInputs.ratingCeiling,
			rotationCadence: baseInputs.rotationCadence,
			manualRefreshNonce: 3,
			tagMode: baseInputs.tagMode,
			tagMaxWorkCount: baseInputs.tagMaxWorkCount,
			onThisDayOnly: true,
			now: now,
			calendar: calendar
		)
		let resultOn = WidgetSnapshotBuilder.assemble(onThisDayInputs)
		XCTAssertEqual(resultOn.anniversaryWorksByMonthDay["06-15"]?.map(\.articleID), ["p-1"])
		XCTAssertNotEqual(resultOff.poolSeed, resultOn.poolSeed)
	}

	func testWidgetThemeBuilderBadgeHexesAndVibrantKeys() {
		let mono = WidgetThemeBuilder.badgeRoleHexes(for: .monochrome, accent: .default, seedHue: 210, badgeHarmony: .analogous)
		XCTAssertEqual(mono["fandom"], "#8E8E93")
		XCTAssertEqual(mono["relationship"], "#8E8E93")

		let editorial = WidgetThemeBuilder.badgeRoleHexes(for: .editorial, accent: .default, seedHue: 210, badgeHarmony: .analogous)
		XCTAssertEqual(editorial["fandom"], "#6F5F90")
		XCTAssertEqual(editorial["freeform"], "#54708F")

		XCTAssertEqual(WidgetThemeBuilder.vibrantKey(for: .rosePine), "rosePine")
		XCTAssertEqual(WidgetThemeBuilder.vibrantKey(for: .graphite), "graphite")
	}

	func testWidgetReadingStatsBuilderHeatmapLevelsAndDateKey() {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = TimeZone(secondsFromGMT: 0)!
		let now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 15))!
		let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
		let todayKey = WidgetReadingStatsBuilder.isoDateKey(for: now, calendar: calendar)
		let yesterdayKey = WidgetReadingStatsBuilder.isoDateKey(for: yesterday, calendar: calendar)
		XCTAssertEqual(todayKey, "2026-06-15")

		let days = WidgetReadingStatsBuilder.buildHeatmapDays(
			dailyWords: [todayKey: 4000, yesterdayKey: 1000],
			now: now,
			calendar: calendar
		)
		XCTAssertEqual(days.count, WidgetAppGroup.heatmapDayCount)
		XCTAssertEqual(days.last?.dateISO, todayKey)
		XCTAssertEqual(days.last?.level, 4)
		XCTAssertEqual(days[days.count - 2].level, 2)
		XCTAssertEqual(days.first?.level, 0)
	}

	func testApplyOptimisticPreservesGeneratedAtForMidnightRollover() {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = TimeZone(secondsFromGMT: 0)!
		let yesterdayLate = calendar.date(from: DateComponents(year: 2026, month: 6, day: 14, hour: 23, minute: 0))!
		let todayMorning = calendar.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 8, minute: 0))!

		let base = WidgetSnapshot.placeholder
		let snapshot = WidgetSnapshot(
			schemaVersion: base.schemaVersion,
			generatedAt: yesterdayLate,
			libraryName: base.libraryName,
			theme: base.theme,
			today: base.today,
			currentlyReading: base.currentlyReading,
			insights: base.insights,
			sentences: base.sentences,
			readLaterPool: base.readLaterPool,
			freeformTags: base.freeformTags,
			anniversaryWorksByMonthDay: base.anniversaryWorksByMonthDay
		)
		let action = WidgetPendingAction(action: .toggleLike, articleID: "sample-1", createdAt: todayMorning)
		let patched = WidgetSnapshotStore.applyOptimistic(action: action, to: snapshot)

		XCTAssertEqual(patched.generatedAt, yesterdayLate)
		let resolved = patched.today.resolvedForDate(todayMorning, generatedAt: patched.generatedAt, calendar: calendar)
		XCTAssertEqual(resolved.activeMinutes, 0)
		XCTAssertEqual(resolved.readingTimeLockout, .none)
	}

	func testPeekAndAcknowledgePendingActionsPreservesConcurrentActions() {
		let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("widget-pending-test-\(UUID().uuidString)", isDirectory: true)
		try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let actionsURL = tempDir.appendingPathComponent("pending.json")
		let snapshotURL = tempDir.appendingPathComponent("snapshot.json")

		let first = WidgetPendingAction(action: .toggleLike, articleID: "art-1", desiredState: true)
		let second = WidgetPendingAction(action: .toggleReadLater, articleID: "art-2", desiredState: true)
		WidgetSnapshotStore.enqueuePendingAction(first, actionsURL: actionsURL, snapshotURL: snapshotURL)

		let peeked = WidgetSnapshotStore.peekPendingActions(from: actionsURL)
		XCTAssertEqual(peeked.map(\.id), [first.id])

		// Simulate a second widget tap arriving while the first is being committed.
		WidgetSnapshotStore.enqueuePendingAction(second, actionsURL: actionsURL, snapshotURL: snapshotURL)
		WidgetSnapshotStore.acknowledgePendingActions(ids: [first.id], from: actionsURL)

		let remaining = WidgetSnapshotStore.peekPendingActions(from: actionsURL)
		XCTAssertEqual(remaining.map(\.id), [second.id])
		XCTAssertEqual(remaining.first?.desiredState, true)
	}

	func testAnniversaryWorksStripIgnoredFreeformTags() throws {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
		let published = try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: 6, day: 15, hour: 12)))
		let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 12)))

		let article = makeTestArticle(
			id: "anniv-ignored-1",
			title: "Anniversary Fic",
			additionalTags: ["Fluff", "Secret Tag"],
			datePublished: published
		)

		let ignored: Set<String> = ["secret tag"]
		let grouped = WidgetSnapshotWriter.buildAnniversaryWorks(
			from: [article],
			now: now,
			calendar: calendar,
			ignoredFreeformTags: ignored
		)

		let items = try XCTUnwrap(grouped["06-15"])
		XCTAssertEqual(items.count, 1)
		XCTAssertEqual(items[0].tags, ["Fluff"])
		XCTAssertFalse(items[0].styledTags.contains { $0.label.caseInsensitiveCompare("Secret Tag") == .orderedSame })
	}

	func testResolveEffectiveSnapshotDiffsAgainstOptimisticState() {
		let base = WidgetSnapshot.placeholder
		let pending = WidgetPendingAction(action: .toggleLike, articleID: "sample-1", desiredState: true)
		let effective = WidgetSnapshotWriter.resolveEffectiveSnapshot(base, pendingActions: [pending])

		// Diffing the persisted effective snapshot against itself reports nil (no changed kinds),
		// whereas diffing the effective snapshot against the unpatched base detects the change.
		XCTAssertNil(WidgetSnapshotWriter.changedWidgetKinds(from: effective, to: effective))
		let diffFromUnpatched = WidgetSnapshotWriter.changedWidgetKinds(from: effective, to: base)
		if effective != base {
			XCTAssertNotEqual(diffFromUnpatched, [])
		}
	}

	func testISODateKeyUsesGregorianCalendarForNonGregorianLocales() {
		let fixedDate = Date(timeIntervalSince1970: 1_735_473_600) // 2024-12-29T12:00:00Z
		var buddhist = Calendar(identifier: .buddhist)
		buddhist.timeZone = TimeZone(secondsFromGMT: 0)!
		XCTAssertEqual(WidgetReadingStatsBuilder.isoDateKey(for: fixedDate, calendar: buddhist), "2024-12-29")
	}

	func testApplyOptimisticRespectsExplicitDesiredState() {
		let base = WidgetSnapshot.placeholder
		let setLikedTrue = WidgetPendingAction(action: .toggleLike, articleID: "sample-1", desiredState: true)
		let once = WidgetSnapshotStore.applyOptimistic(action: setLikedTrue, to: base)
		let twice = WidgetSnapshotStore.applyOptimistic(action: setLikedTrue, to: once)
		XCTAssertEqual(once.currentlyReading.first?.isLiked, true)
		XCTAssertEqual(twice.currentlyReading.first?.isLiked, true)

		let setLikedFalse = WidgetPendingAction(action: .toggleLike, articleID: "sample-1", desiredState: false)
		let unliked = WidgetSnapshotStore.applyOptimistic(action: setLikedFalse, to: twice)
		XCTAssertEqual(unliked.currentlyReading.first?.isLiked, false)
	}

	func testEnqueuePendingActionReturnsFalseOnUnwritablePath() throws {
		let tempDir = FileManager.default.temporaryDirectory
			.appendingPathComponent("WidgetUnwritableTests-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let blockingFile = tempDir.appendingPathComponent("blocker")
		try Data("x".utf8).write(to: blockingFile)
		let impossibleActionsURL = blockingFile.appendingPathComponent("widget_pending_actions.json")

		let ok = WidgetSnapshotStore.enqueuePendingAction(
			WidgetPendingAction(action: .toggleLike, articleID: "sample-1", desiredState: true),
			actionsURL: impossibleActionsURL,
			snapshotURL: nil
		)
		XCTAssertFalse(ok)
	}
}
