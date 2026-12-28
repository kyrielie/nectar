//
//  ReadingStatsTrackerAccountingTests.swift
//  NetNewsWire-iOSTests
//
//  Regression coverage for Phase 3 of the Reading Stats fix plan: baseline
//  seeding from persisted reading progress, the per-sample reading-speed
//  cap, the per-session net-displacement credit model (replacing the old
//  persistent-high-water-mark model, which never re-credited a finished
//  work), and the worksByFandom/worksByTag migration.
//
//  Time is driven deterministically through ReadingStatsTracker.now, the
//  same injection point ReadingTimeTrackerTests uses for its sibling
//  tracker. .serialized: every test drives the same shared singleton.
//

import Testing
import Foundation
import Articles
import ReadingStats
@testable import Nectar
@testable import Account

@Suite(.serialized) @MainActor struct ReadingStatsTrackerAccountingTests {

	private func resetState() {
		AppDefaults.shared.readingStatsTrackingEnabled = true
		AppDefaults.shared.readingStatsDailyHistory = [:]
		AppDefaults.shared.readingStatsDailyWords = [:]
		AppDefaults.shared.readingStatsProgressByBookKey = [:]
		AppDefaults.shared.readingStatsAllTimeWords = 0
		ReadingStatsTracker.shared.resetForTesting()
		ReadingStatsTracker.shared.setArticle(nil)
		ReadingStatsTracker.now = { Date() }
	}

	private func makeArticle(bookKey: String, wordCount: Int, readingProgress: Double? = nil) -> Article {
		let articleID = "test-article-id-\(UUID().uuidString)"
		let dateArrived = Date(timeIntervalSince1970: 1_500_000_000)
		let status = ArticleStatus(articleID: articleID, read: false, starred: false, dateArrived: dateArrived, readingProgress: readingProgress)
		return Article(
			accountID: "test-account-id",
			articleID: articleID,
			feedID: "test-feed-id",
			uniqueID: "test-unique-id",
			title: "Test Title",
			contentHTML: "<p>content</p>",
			contentText: nil,
			markdown: nil,
			url: nil,
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: nil,
			wordCount: wordCount,
			fandoms: ["Test Fandom"],
			additionalTags: ["Fluff"],
			bookKey: bookKey,
			status: status
		)
	}

	@Test func baselineSeeding_usesArticleStatusReadingProgress_whenNoPersistedHighWaterMark() {
		resetState()
		defer { resetState() }

		let start = Date(timeIntervalSince1970: 1_700_000_000)
		ReadingStatsTracker.now = { start }

		// No persisted readingStatsProgressByBookKey entry, but the article
		// itself already reports 40% read (e.g. via a fresh sync).
		let article = makeArticle(bookKey: "book-1", wordCount: 10_000, readingProgress: 0.4)
		ReadingStatsTracker.shared.setArticle(article)

		// First sample just past the baseline: only the small net movement
		// should be credited, not the entire 0...0.41 jump.
		ReadingStatsTracker.shared.recordProgress(0.41)
		ReadingStatsTracker.shared.flushPendingStats()

		#expect(AppDefaults.shared.readingStatsAllTimeWords <= 200)
	}

	@Test func perSampleCap_hugeInstantaneousJumpIsCapped() {
		resetState()
		defer { resetState() }

		let start = Date(timeIntervalSince1970: 1_700_000_000)
		ReadingStatsTracker.now = { start }
		let article = makeArticle(bookKey: "book-2", wordCount: 100_000)
		ReadingStatsTracker.shared.setArticle(article)

		// First sample of the session establishes lastSampleDate with no cap.
		ReadingStatsTracker.shared.recordProgress(0.01)
		ReadingStatsTracker.shared.flushPendingStats()
		let afterFirst = AppDefaults.shared.readingStatsAllTimeWords

		// Second sample: a TOC-jump-style huge instantaneous move, no time
		// elapsed. Credited words must be capped near zero, not the full jump.
		ReadingStatsTracker.shared.recordProgress(0.9)
		ReadingStatsTracker.shared.flushPendingStats()
		let creditedForJump = AppDefaults.shared.readingStatsAllTimeWords - afterFirst

		#expect(creditedForJump < 100)
	}

	/// Reading Stats counts a work as completed on the same predicate
	/// WebViewController uses to mark it read (ReadingProgressEvaluator's
	/// completion threshold). Driving the tracker with values derived from
	/// that constant means this fails if either side is changed alone.
	@Test func completion_isCountedAtTheSharedThreshold() {
		resetState()
		defer { resetState() }

		let start = Date(timeIntervalSince1970: 1_700_000_000)
		ReadingStatsTracker.now = { start }
		let article = makeArticle(bookKey: "book-threshold-at", wordCount: 1_000)
		ReadingStatsTracker.shared.setArticle(article)
		ReadingStatsTracker.now = { start.addingTimeInterval(120) }
		ReadingStatsTracker.shared.recordProgress(ReadingProgressEvaluator.completionThreshold)
		ReadingStatsTracker.shared.flushPendingStats()

		let history = AppDefaults.shared.readingStatsDailyHistory
		#expect(history.values.contains { $0.completedBookKeys.contains("book-threshold-at") })
	}

	@Test func completion_isNotCountedJustBelowTheSharedThreshold() {
		resetState()
		defer { resetState() }

		let start = Date(timeIntervalSince1970: 1_700_000_000)
		ReadingStatsTracker.now = { start }
		let article = makeArticle(bookKey: "book-threshold-below", wordCount: 1_000)
		ReadingStatsTracker.shared.setArticle(article)
		ReadingStatsTracker.now = { start.addingTimeInterval(120) }
		ReadingStatsTracker.shared.recordProgress(ReadingProgressEvaluator.completionThreshold - 0.001)
		ReadingStatsTracker.shared.flushPendingStats()

		// Words are credited (so the completion branch is actually reached),
		// but the work isn't counted as completed.
		#expect(AppDefaults.shared.readingStatsAllTimeWords > 0)
		let history = AppDefaults.shared.readingStatsDailyHistory
		#expect(!history.values.contains { $0.completedBookKeys.contains("book-threshold-below") })
	}

	@Test func sessionReread_creditsWordsAfterFullCompletion() {
		resetState()
		defer { resetState() }

		let start = Date(timeIntervalSince1970: 1_700_000_000)
		ReadingStatsTracker.now = { start }
		let article = makeArticle(bookKey: "book-3", wordCount: 1_000)
		ReadingStatsTracker.shared.setArticle(article)
		let finishedAt = start.addingTimeInterval(120)
		ReadingStatsTracker.now = { finishedAt }
		ReadingStatsTracker.shared.recordProgress(1.0) // finishes the work
		ReadingStatsTracker.shared.flushPendingStats()

		let history = AppDefaults.shared.readingStatsDailyHistory
		let key = history.keys.first
		#expect(key.flatMap { history[$0]?.completedBookKeys.contains("book-3") } == true)

		ReadingStatsTracker.shared.setArticle(nil)
		let later = finishedAt.addingTimeInterval(60)
		ReadingStatsTracker.now = { later }
		let rereadArticle = makeArticle(bookKey: "book-3", wordCount: 1_000, readingProgress: 0.0)
		ReadingStatsTracker.shared.setArticle(rereadArticle)
		let beforeReread = AppDefaults.shared.readingStatsAllTimeWords
		ReadingStatsTracker.shared.recordProgress(0.0)

		// 60 seconds later, read to 50%
		let readTime = later.addingTimeInterval(60)
		ReadingStatsTracker.now = { readTime }
		ReadingStatsTracker.shared.recordProgress(0.5)
		ReadingStatsTracker.shared.flushPendingStats()

		// Net displacement credits 500 words for the re-read session
		#expect(AppDefaults.shared.readingStatsAllTimeWords == beforeReread + 500)
	}

	@Test func migration_preMigrationHistoryDecodesWithEmptyWorksBreakdown() {
		resetState()
		defer { resetState() }

		let json = """
		{"2026-01-01":{"wordsRead":500,"secondsActive":120,"wordsByFandom":{"Test Fandom":500},"wordsByTag":{"Fluff":500},"completedBookKeys":["book-x"]}}
		"""
		AppDefaults.store.set(json, forKey: "readingStatsDailyHistory")

		let history = AppDefaults.shared.readingStatsDailyHistory
		#expect(!history.isEmpty)
		let entry = history["2026-01-01"]
		#expect(entry?.wordsRead == 500)
		#expect(entry?.worksByFandom.isEmpty == true)
		#expect(entry?.worksByTag.isEmpty == true)
	}

	// MARK: - Daily words store (feeds Streaks/Monthly)

	@Test func recordProgress_writesDailyWordsStore() {
		resetState()
		defer { resetState() }

		let start = Date(timeIntervalSince1970: 1_700_000_000)
		ReadingStatsTracker.now = { start }
		let article = makeArticle(bookKey: "book-daily", wordCount: 100_000)
		ReadingStatsTracker.shared.setArticle(article)
		ReadingStatsTracker.now = { start.addingTimeInterval(120) }
		ReadingStatsTracker.shared.recordProgress(0.01)
		ReadingStatsTracker.shared.flushPendingStats()

		let credited = AppDefaults.shared.readingStatsAllTimeWords
		#expect(credited > 0)
		let daily = AppDefaults.shared.readingStatsDailyWords
		#expect(daily.count == 1)
		#expect(daily.values.reduce(0, +) == credited)
	}

	@Test func dailyWordCounts_takeTheLargerOfStoreAndHistory() {
		resetState()
		defer { resetState() }

		// A day recorded before the daily store existed, a day the store
		// only partly saw (the day of the upgrade), and a store-only day.
		AppDefaults.shared.readingStatsDailyHistory = [
			"2026-01-01": ReadingStatsDailyEntry(wordsRead: 100),
			"2026-01-02": ReadingStatsDailyEntry(wordsRead: 80)
		]
		AppDefaults.shared.readingStatsDailyWords = ["2026-01-02": 30, "2026-01-03": 60]

		let merged = AppDefaults.shared.readingStatsDailyWordCounts
		#expect(merged == ["2026-01-01": 100, "2026-01-02": 80, "2026-01-03": 60])
	}

	@Test func dailyWordsStore_keepsOnlyTheLast371Days() {
		resetState()
		defer { resetState() }

		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = TimeZone(secondsFromGMT: 0)!
		let formatter = DateFormatter()
		formatter.calendar = calendar
		formatter.timeZone = calendar.timeZone
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "yyyy-MM-dd"
		let first = calendar.date(from: DateComponents(year: 2025, month: 1, day: 1))!
		let keys = (0..<400).map { formatter.string(from: calendar.date(byAdding: .day, value: $0, to: first)!) }
		AppDefaults.shared.readingStatsDailyWords = Dictionary(uniqueKeysWithValues: keys.map { ($0, 1) })

		let stored = AppDefaults.shared.readingStatsDailyWords
		#expect(stored.count == 371)
		#expect(stored[keys[0]] == nil)
		#expect(stored[keys[399]] == 1)
	}

	@Test func resetReadingStats_clearsDailyWordsStore() {
		resetState()
		defer { resetState() }

		AppDefaults.shared.readingStatsDailyWords = ["2026-01-01": 10]
		AppDefaults.shared.resetReadingStats()
		#expect(AppDefaults.shared.readingStatsDailyWords.isEmpty)
	}

	@Test func recordProgress_batchesPersistenceUntilFlush() {
		resetState()
		defer { resetState() }

		let start = Date(timeIntervalSince1970: 1_700_000_000)
		ReadingStatsTracker.now = { start }
		let article = makeArticle(bookKey: "book-batch", wordCount: 1_000)
		ReadingStatsTracker.shared.setArticle(article)

		ReadingStatsTracker.now = { start.addingTimeInterval(30) }
		ReadingStatsTracker.shared.recordProgress(0.2)
		ReadingStatsTracker.now = { start.addingTimeInterval(60) }
		ReadingStatsTracker.shared.recordProgress(0.4)

		// Rapid progress samples stay buffered in memory until flushed.
		#expect(AppDefaults.shared.readingStatsAllTimeWords == 0)

		ReadingStatsTracker.shared.flushPendingStats()
		#expect(AppDefaults.shared.readingStatsAllTimeWords == 400)
	}

	@Test func timeOnlyTick_creditsCoalescedSixSecondIntervalWithoutClipping_andFlushesOnlyDirtyHistory() {
		resetState()
		defer { resetState() }

		let start = Date(timeIntervalSince1970: 1_700_000_000)
		ReadingStatsTracker.now = { start }
		let article = makeArticle(bookKey: "book-coalesced", wordCount: 1_000)
		ReadingStatsTracker.shared.setArticle(article)
		ReadingStatsTracker.shared.becomeActiveForTesting(now: start)
		ReadingStatsTracker.shared.recordProgress(0.1)
		ReadingStatsTracker.shared.flushPendingStats()

		// Simulate a sentinel value in readingStatsProgressByBookKey written externally;
		// a subsequent time-only tick should not overwrite it because progress is not dirty.
		AppDefaults.shared.readingStatsProgressByBookKey = ["external-sentinel": 0.75]

		// 6 seconds later (5s timer + 1s coalescing tolerance): full 6s should be credited without clipping.
		let afterCoalescedTick = start.addingTimeInterval(6)
		ReadingStatsTracker.now = { afterCoalescedTick }
		ReadingStatsTracker.shared.tickForTesting()
		ReadingStatsTracker.shared.flushPendingStats()

		let key = ReadingStatsEngine.dateKey(afterCoalescedTick)
		#expect(AppDefaults.shared.readingStatsDailyHistory[key]?.secondsActive == 6)
		#expect(AppDefaults.shared.readingStatsProgressByBookKey["external-sentinel"] == 0.75)
	}

	@Test func tickerPolicy_pausesWhenNoArticleIsOpen() {
		resetState()
		defer { resetState() }

		ReadingStatsTracker.shared.start()
		ReadingStatsTracker.shared.setArticle(nil)
		#expect(!ReadingStatsTracker.shared.isTickerRunningForTesting)

		let article = makeArticle(bookKey: "book-active", wordCount: 1_000)
		ReadingStatsTracker.shared.setArticle(article)
		#expect(ReadingStatsTracker.shared.isTickerRunningForTesting)

		ReadingStatsTracker.shared.setArticle(nil)
		#expect(!ReadingStatsTracker.shared.isTickerRunningForTesting)
	}

	@Test func backgroundAndIdleSessionEnd_doesNotDoubleCountAlreadyReadWords() {
		resetState()
		defer { resetState() }

		let start = Date(timeIntervalSince1970: 1_700_000_000)
		ReadingStatsTracker.now = { start }
		let article = makeArticle(bookKey: "book-no-double-count", wordCount: 10_000)
		ReadingStatsTracker.shared.setArticle(article)
		ReadingStatsTracker.shared.becomeActiveForTesting(now: start)

		// Read steadily from 0% to 50% over 10 minutes (500 wpm cap allows 5,000 words).
		ReadingStatsTracker.now = { start.addingTimeInterval(600) }
		ReadingStatsTracker.shared.recordProgress(0.5)
		ReadingStatsTracker.shared.flushPendingStats()
		#expect(AppDefaults.shared.readingStatsAllTimeWords == 5_000)

		// Background the app (ends session), return, anchor the new session at 50%,
		// and scroll slightly forward to 51% after 60s of reading.
		ReadingStatsTracker.shared.resignActiveForTesting()
		let resume = start.addingTimeInterval(700)
		ReadingStatsTracker.now = { resume }
		ReadingStatsTracker.shared.becomeActiveForTesting(now: resume)
		ReadingStatsTracker.shared.recordProgress(0.5)
		ReadingStatsTracker.now = { resume.addingTimeInterval(60) }
		ReadingStatsTracker.shared.recordProgress(0.51)
		ReadingStatsTracker.shared.flushPendingStats()

		// Only the new 1% (100 words) should be credited, not the prior 50%.
		#expect(AppDefaults.shared.readingStatsAllTimeWords == 5_100)

		// Exceed the 180s idle threshold, anchor the new session at 51%,
		// then scroll slightly forward to 52% after 60s of reading.
		let afterIdle = resume.addingTimeInterval(300)
		ReadingStatsTracker.now = { afterIdle }
		ReadingStatsTracker.shared.tickForTesting()
		ReadingStatsTracker.shared.recordProgress(0.51)
		ReadingStatsTracker.now = { afterIdle.addingTimeInterval(60) }
		ReadingStatsTracker.shared.recordProgress(0.52)
		ReadingStatsTracker.shared.flushPendingStats()

		#expect(AppDefaults.shared.readingStatsAllTimeWords == 5_200)
	}
}
