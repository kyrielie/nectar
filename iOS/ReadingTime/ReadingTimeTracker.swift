import Foundation
import ReadingTime
import UIKit
import Account

@MainActor final class ReadingTimeTracker {
	static let shared = ReadingTimeTracker()
	static var now: () -> Date = { Date() }

	private let ticker = ForegroundTicker(interval: 5, tolerance: 1.0)
	private let activeTime = ActiveTimeAccumulator(isActive: UIApplication.shared.applicationState != .background, maxCreditPerTick: 12)
	private var isLimitLockout = false
	private var isBedtimeLockout = false
	private var isShowingBreak = false
	private var isRecurringBreakLockout = false

	private var cachedMinutesUsedTodaySeconds: Int?
	private var cachedSecondsSinceLastBreak: Int?
	private var hasPendingUsageFlush = false
	private var lastUsageFlushDate: Date?
	private static let usageFlushInterval: TimeInterval = 15

	/// In-memory mirror of `AppDefaults.shared.readingTimeSecondsSinceLastBreak`.
	/// Persisted on flush so time away from the app (including a force-quit) is
	/// accounted for -- see `didBecomeActive`'s away-reset check.
	private var secondsSinceLastBreak: Int {
		get {
			if let cachedSecondsSinceLastBreak { return cachedSecondsSinceLastBreak }
			let loaded = AppDefaults.shared.readingTimeSecondsSinceLastBreak
			cachedSecondsSinceLastBreak = loaded
			return loaded
		}
		set {
			cachedSecondsSinceLastBreak = newValue
			hasPendingUsageFlush = true
		}
	}

	private var minutesUsedTodaySeconds: Int {
		get {
			if let cachedMinutesUsedTodaySeconds { return cachedMinutesUsedTodaySeconds }
			let loaded = AppDefaults.shared.readingTimeMinutesUsedTodaySeconds
			cachedMinutesUsedTodaySeconds = loaded
			return loaded
		}
		set {
			cachedMinutesUsedTodaySeconds = newValue
			hasPendingUsageFlush = true
		}
	}

	/// In-memory mirror of `AppDefaults.shared.readingTimeRecurringBreakEndDate`.
	private var recurringBreakEndDate: Date? {
		get { AppDefaults.shared.readingTimeRecurringBreakEndDate }
		set { AppDefaults.shared.readingTimeRecurringBreakEndDate = newValue }
	}

	enum Reason: Equatable { case limit, bedtime, recurringBreak }

	private init() {}

	func start() {
		ticker.start(target: self, tick: #selector(tick), willResignActive: #selector(willResignActive), didBecomeActive: #selector(didBecomeActive)) {
			if UIApplication.shared.applicationState != .background {
				activeTime.becomeActive(now: Self.now())
			}
			// Closes the force-quit loophole: read any persisted enforced break
			// back into memory rather than defaulting to "not locked." An
			// end date already in the past is cleared via the same expiry path.
			if let endDate = recurringBreakEndDate {
				if endDate > Self.now() {
					isRecurringBreakLockout = true
				} else {
					recurringBreakEndDate = nil
					secondsSinceLastBreak = 0
				}
			}
		}
		refreshTickerPolicy()
	}

	func refreshTickerPolicy() {
		let shouldRun = AppDefaults.shared.readingTimeEnabled
		let wasRunning = ticker.isRunning
		ticker.setPolicyPaused(!shouldRun)
		if shouldRun, !wasRunning, UIApplication.shared.applicationState != .background {
			activeTime.becomeActive(now: Self.now())
		}
	}

	@objc private func willResignActive() {
		tick()
		activeTime.resignActive()
		AppDefaults.shared.readingTimeLastResignDate = Self.now()
		flushPendingUsage()
	}

	@objc private func didBecomeActive() {
		let now = Self.now()
		evaluateRecurringBreakExpiry(at: now) // clears an expired persisted break first
		if let lastResign = AppDefaults.shared.readingTimeLastResignDate,
		   now.timeIntervalSince(lastResign) >= TimeInterval(AppDefaults.shared.readingTimeBreakEnforcedMinutes * 60) {
			secondsSinceLastBreak = 0
			if isShowingBreak { dismissBreak() }
			flushPendingUsage()
		}
		activeTime.becomeActive(now: now)
		tick()
	}

	@objc func tick() {
		guard AppDefaults.shared.readingTimeEnabled else { return }
		let now = Self.now()
		rolloverIfNeeded(at: now)
		let wasLockedBeforeThisTick = isLimitLockout || isBedtimeLockout || isRecurringBreakLockout
		let wasShowingBreak = isShowingBreak
		if let elapsed = activeTime.tick(now: now) {
			if !wasLockedBeforeThisTick {
				minutesUsedTodaySeconds += elapsed
			}
			evaluate(at: now)
			evaluateRecurringBreakExpiry(at: now)
			if !wasLockedBeforeThisTick {
				evaluateBreak(elapsed: elapsed)
			}
		} else {
			evaluate(at: now)
			evaluateRecurringBreakExpiry(at: now)
		}
		let isLockedNow = isLimitLockout || isBedtimeLockout || isRecurringBreakLockout
		let transitioned = (isLockedNow != wasLockedBeforeThisTick) || (isShowingBreak != wasShowingBreak)
		if transitioned || lastUsageFlushDate == nil || now.timeIntervalSince(lastUsageFlushDate!) >= Self.usageFlushInterval {
			flushPendingUsage(at: now)
		}
	}

	func flushPendingUsage(at date: Date = ReadingTimeTracker.now()) {
		guard hasPendingUsageFlush else { return }
		let didChangeUsedSeconds = cachedMinutesUsedTodaySeconds != nil
		if let minutesUsed = cachedMinutesUsedTodaySeconds {
			AppDefaults.shared.readingTimeMinutesUsedTodaySeconds = minutesUsed
		}
		if let secondsBreak = cachedSecondsSinceLastBreak {
			AppDefaults.shared.readingTimeSecondsSinceLastBreak = secondsBreak
		}
		hasPendingUsageFlush = false
		lastUsageFlushDate = date
		if didChangeUsedSeconds {
			NotificationCenter.default.post(name: .readingTimeUsageDidChange, object: self)
		}
	}

	private func evaluateBreak(elapsed: Int) {
		let mode = AppDefaults.shared.readingTimeTakeABreakMode
		guard mode != .off else { return }
		// A daily-limit or bedtime lockout takes priority: don't start (or
		// keep counting toward) a recurring break underneath a stricter
		// lockout that's already blocking reading for an unrelated reason.
		guard !isLimitLockout, !isBedtimeLockout else {
			if isShowingBreak { isShowingBreak = false }
			return
		}
		guard !isRecurringBreakLockout else { return }
		secondsSinceLastBreak += elapsed
		let intervalSeconds = AppDefaults.shared.readingTimeBreakReadingMinutes * 60
		guard secondsSinceLastBreak >= intervalSeconds else { return }

		switch mode {
		case .off:
			break
		case .reminder:
			guard !isShowingBreak else { return }
			isShowingBreak = true
			NotificationCenter.default.post(name: .readingTimeBreakReached, object: self)
		case .enforced:
			isRecurringBreakLockout = true
			recurringBreakEndDate = Self.now().addingTimeInterval(TimeInterval(AppDefaults.shared.readingTimeBreakEnforcedMinutes * 60))
			// Reuses the same enforcement-overlay notifications the daily
			// limit and bedtime lockouts post -- SceneDelegate's overlay
			// show/hide wiring already keys off `activeReasons`, which now
			// includes `.recurringBreak` (see `activeReasons` below), so
			// no separate presentation path is needed.
			NotificationCenter.default.post(name: .readingTimeLimitReached, object: self, userInfo: ["reason": String(describing: Reason.recurringBreak)])
		}
	}

	/// Enforced breaks end after a fixed duration rather than a dismiss
	/// tap, so -- unlike the daily-limit/bedtime lockouts, which clear the
	/// moment their underlying condition (usage under the limit, outside
	/// the bedtime window) stops being true -- this needs its own
	/// elapsed-time check each tick.
	private func evaluateRecurringBreakExpiry(at date: Date) {
		guard isRecurringBreakLockout, let endDate = recurringBreakEndDate, date >= endDate else { return }
		isRecurringBreakLockout = false
		recurringBreakEndDate = nil
		secondsSinceLastBreak = 0
		// Observers hide the overlay and clear their reasons outright, so only
		// post once nothing else (limit, bedtime) is still locking reading.
		if activeReasons.isEmpty {
			NotificationCenter.default.post(name: .readingTimeEnforcementDidClear, object: self)
		}
	}

	/// Drops the in-memory copies of the persisted usage counters without
	/// flushing them, then re-evaluates against what `AppDefaults` now holds.
	/// Used after a settings restore: flushing the old cache would overwrite
	/// the restored values, and a restored usage total may already be over
	/// (or back under) a limit. The recurring-break end date is not part of
	/// the backup, so it is left alone.
	func invalidateCaches() {
		cachedMinutesUsedTodaySeconds = nil
		cachedSecondsSinceLastBreak = nil
		hasPendingUsageFlush = false
		lastUsageFlushDate = nil
		refreshTickerPolicy()
		guard AppDefaults.shared.readingTimeEnabled else { return }
		let now = Self.now()
		rolloverIfNeeded(at: now)
		evaluate(at: now)
	}

	func dismissBreak() {
		guard isShowingBreak else { return }
		isShowingBreak = false
		secondsSinceLastBreak = 0
		flushPendingUsage()
		NotificationCenter.default.post(name: .readingTimeBreakDidClear, object: self)
	}

	private static func usageDayKey(for date: Date) -> String {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = .autoupdatingCurrent
		let formatter = DateFormatter()
		formatter.calendar = calendar
		formatter.timeZone = .autoupdatingCurrent
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "yyyy-MM-dd"
		return formatter.string(from: date)
	}

	private static func formattedShortTime(_ date: Date) -> String {
		let formatter = DateFormatter()
		formatter.timeZone = .autoupdatingCurrent
		formatter.timeStyle = .short
		return formatter.string(from: date)
	}

	func rolloverIfNeeded(at date: Date) {
		guard let usageDate = AppDefaults.shared.readingTimeUsageDate else {
			AppDefaults.shared.readingTimeUsageDate = date
			return
		}
		guard !ReadingTimeCalendar.isSameUsageDay(usageDate, date) else { return }
		var history = AppDefaults.shared.readingTimeDailyUsageHistory
		history[Self.usageDayKey(for: usageDate)] = minutesUsedTodaySeconds / 60
		AppDefaults.shared.readingTimeDailyUsageHistory = history
		minutesUsedTodaySeconds = 0
		AppDefaults.shared.readingTimeUsageDate = date
		flushPendingUsage(at: date)
	}

	private func evaluate(at date: Date) {
		let calendar = Calendar.current
		let weekday = calendar.component(.weekday, from: date)
		let limitReached = AppDefaults.shared.readingTimeDailyLimitEnabled && minutesUsedTodaySeconds >= AppDefaults.shared.readingTimeDailyLimitMinutes(for: weekday) * 60
		let bedtimeReached = AppDefaults.shared.readingTimeBedtimeEnabled && ReadingTimeCalendar.isWithinBedtimeWindow(date, startMinutes: AppDefaults.shared.readingTimeBedtimeStartMinutesFromMidnight, endMinutes: AppDefaults.shared.readingTimeBedtimeEndMinutesFromMidnight)

		let wasLocked = isLimitLockout || isBedtimeLockout

		if limitReached, !isLimitLockout {
			isLimitLockout = true
			NotificationCenter.default.post(name: .readingTimeLimitReached, object: self, userInfo: ["reason": String(describing: Reason.limit)])
		} else if !limitReached, isLimitLockout {
			isLimitLockout = false
		}
		if bedtimeReached, !isBedtimeLockout {
			isBedtimeLockout = true
			NotificationCenter.default.post(name: .readingTimeLimitReached, object: self, userInfo: ["reason": String(describing: Reason.bedtime)])
		}
		if !bedtimeReached, isBedtimeLockout {
			isBedtimeLockout = false
		}

		// A running recurring-break lockout still needs the overlay; its own
		// expiry posts the clear once everything is released.
		let isLocked = isLimitLockout || isBedtimeLockout || isRecurringBreakLockout
		if wasLocked, !isLocked {
			NotificationCenter.default.post(name: .readingTimeEnforcementDidClear, object: self)
		}
	}

	var activeReasons: Set<Reason> {
		var result: Set<Reason> = []
		if isLimitLockout { result.insert(.limit) }
		if isBedtimeLockout { result.insert(.bedtime) }
		if isRecurringBreakLockout { result.insert(.recurringBreak) }
		return result
	}

#if DEBUG
	/// Also tears down the ticker's timer and NotificationCenter observers
	/// (`ForegroundTicker.stopForTesting(target:)`) rather than leaving them
	/// running -- `start()` is guarded by `ticker.isRunning` so it only runs
	/// its one-time setup (observer registration, reading a persisted
	/// `recurringBreakEndDate` back in) once per process. Without this, any
	/// test after the first to call `start()` would hit that guard and
	/// silently no-op, never re-running the break-persistence read-back
	/// logic `start()` is actually testing. This is a #if DEBUG test-only
	/// reset, not a deinit path: it exists so a test-created observer
	/// registration from a prior `start()` call doesn't leak into the next
	/// test.
	func resetForTesting() {
		ticker.stopForTesting(target: self)
		isLimitLockout = false
		isBedtimeLockout = false
		cachedSecondsSinceLastBreak = nil
		cachedMinutesUsedTodaySeconds = nil
		hasPendingUsageFlush = false
		lastUsageFlushDate = nil
		AppDefaults.shared.readingTimeSecondsSinceLastBreak = 0
		isShowingBreak = false
		isRecurringBreakLockout = false
		recurringBreakEndDate = nil
		AppDefaults.shared.readingTimeLastResignDate = nil
		activeTime.resetForTesting(isActive: UIApplication.shared.applicationState != .background)
	}

	/// Calls the real `didBecomeActive()` rather than re-implementing part
	/// of its sequence -- a prior version here only replayed the
	/// `activeTime.becomeActive(now:)`/`tick()` pair and skipped
	/// `didBecomeActive()`'s away-time reset check entirely, so tests
	/// exercising that check (via this helper) silently exercised nothing.
	/// Tests simulating "app was backgrounded, a day passed, app resumed"
	/// should drive time forward through this helper rather than a raw
	/// tick() call: `ActiveTimeAccumulator.tick(now:)` returns nil while
	/// inactive rather than crediting against a stale timestamp, so a bare
	/// tick() with no preceding becomeActive(now:) call has no reference
	/// point to measure from.
	func simulateDidBecomeActiveForTesting() {
		didBecomeActive()
	}

	/// Exposes the private `willResignActive()` sequence for tests that
	/// need to simulate a resign/suspend without a real notification.
	func willResignActiveForTesting() {
		willResignActive()
	}

	var isTickerRunningForTesting: Bool {
		ticker.isRunning
	}
#endif
}

extension ReadingTimeTracker {
	/// SF Symbol name and friendly copy for the current lockout reason(s).
	/// Used by both the status banner in ReadingTimeSettingsView and
	/// ReadingTimeEnforcementOverlay -- previously the overlay kept its own
	/// separate, differently-worded `text(for:)` switch over the same
	/// cases, which let the two surfaces' wording drift out of sync;
	/// they're now unified onto this one function. Returns nil when
	/// there's nothing to show (`reasons` empty).
	///
	/// Daily-limit and bedtime lockouts take priority in the message over
	/// a concurrent recurring break: `.recurringBreak` only shows on its
	/// own, since it can't outrank a stricter lockout that's also active
	/// (see evaluateBreak's guard against starting a break under an
	/// existing limit/bedtime lockout) -- the rare case where a limit or
	/// bedtime starts *while* an enforced break is already showing just
	/// takes over the message, which is the same "stricter reason wins"
	/// behavior the two-case switch already had.
	static func lockoutStatus(for reasons: Set<Reason>, bedtimeEndMinutesFromMidnight: Int) -> (systemImageName: String, message: String)? {
		let endTime = Self.timeString(minutesFromMidnight: bedtimeEndMinutesFromMidnight)
		switch (reasons.contains(.limit), reasons.contains(.bedtime)) {
		case (true, true):
			return ("bed.double.fill", "It's bedtime, and today's reading time is up too. More time tomorrow, after \(endTime).")
		case (true, false):
			return ("clock.fill", "Today's reading time is up. More time starts tomorrow.")
		case (false, true):
			return ("bed.double.fill", "It's bedtime. Reading resumes at \(endTime).")
		case (false, false):
			return reasons.contains(.recurringBreak) ? ("pause.circle.fill", "Taking a break. Reading resumes shortly.") : nil
		}
	}

	private static func timeString(minutesFromMidnight: Int) -> String {
		let date = Calendar.current.date(from: DateComponents(hour: minutesFromMidnight / 60, minute: minutesFromMidnight % 60)) ?? Date()
		return formattedShortTime(date)
	}
}
