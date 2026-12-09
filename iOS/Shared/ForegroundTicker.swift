import Foundation
import UIKit

/// The one-second timer and the resign/become-active observer wiring that
/// `ReadingStatsTracker` and `ReadingTimeTracker` each need. Each tracker
/// owns one (composition, not a base class).
///
/// This deliberately owns only the lifecycle. What happens inside `tick`,
/// `willResignActive`, and `didBecomeActive` stays with the owner, because
/// the two trackers differ in ways that matter: `ReadingTimeTracker.tick()`
/// must evaluate bedtime and break expiry even on a tick that credits no
/// foreground time, while `ReadingStatsTracker.tick()` returns early in that
/// case. A shared template `tick()` would have to encode that difference, and
/// the accounting logic in both trackers is correct as written.
///
/// Callbacks are selector-based, matching what the trackers did inline before:
/// the owner passes `#selector`s for its own `@objc` methods, and this type
/// hands them to `NotificationCenter` and `Timer`.
@MainActor final class ForegroundTicker {
	let interval: TimeInterval
	let tolerance: TimeInterval

	private var timer: Timer?
	private var isStarted = false
	private var isPolicyPaused = false
	private var isBackgrounded = false
	private weak var target: AnyObject?
	private var tickSelector: Selector?
	private var lifecycleTokens: [NSObjectProtocol] = []

	init(interval: TimeInterval = 5, tolerance: TimeInterval = 1.0) {
		self.interval = interval
		self.tolerance = tolerance
	}

	/// True once `start(...)` has run and a timer is currently scheduled.
	var isRunning: Bool {
		timer != nil
	}

	/// True once `start(...)` has run (even while paused in background or by policy) until `stopForTesting(target:)`.
	var isActiveSession: Bool {
		isStarted
	}

	var scheduledTimerTolerance: TimeInterval? {
		timer?.tolerance
	}

	var scheduledTimerInterval: TimeInterval? {
		timer?.timeInterval
	}

	func start(
		target: AnyObject,
		tick: Selector,
		willResignActive: Selector,
		didBecomeActive: Selector,
		prepare: () -> Void = {}
	) {
		guard !isStarted else {
			return
		}
		isStarted = true
		self.target = target
		self.tickSelector = tick
		NotificationCenter.default.addObserver(target, selector: willResignActive, name: UIApplication.willResignActiveNotification, object: nil)
		NotificationCenter.default.addObserver(target, selector: didBecomeActive, name: UIApplication.didBecomeActiveNotification, object: nil)
		let resignToken = NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
			Task { @MainActor in
				self?.handleWillResignActive()
			}
		}
		let activeToken = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
			Task { @MainActor in
				self?.handleDidBecomeActive()
			}
		}
		lifecycleTokens = [resignToken, activeToken]
		prepare()
		scheduleTimerIfNeeded()
	}

	func setPolicyPaused(_ paused: Bool) {
		isPolicyPaused = paused
		if paused {
			pause()
		} else if isStarted, !isBackgrounded {
			scheduleTimerIfNeeded()
		}
	}

	func pause() {
		timer?.invalidate()
		timer = nil
	}

	func resume() {
		guard isStarted, !isPolicyPaused, !isBackgrounded else { return }
		scheduleTimerIfNeeded()
	}

	private func handleWillResignActive() {
		isBackgrounded = true
		pause()
	}

	private func handleDidBecomeActive() {
		isBackgrounded = false
		if !isPolicyPaused {
			resume()
		}
	}

	private func scheduleTimerIfNeeded() {
		guard timer == nil, !isPolicyPaused, !isBackgrounded, let target, let tickSelector else { return }
		let newTimer = Timer(timeInterval: interval, target: target, selector: tickSelector, userInfo: nil, repeats: true)
		newTimer.tolerance = tolerance
		RunLoop.current.add(newTimer, forMode: .default)
		timer = newTimer
	}

#if DEBUG
	func stopForTesting(target: AnyObject) {
		NotificationCenter.default.removeObserver(target)
		for token in lifecycleTokens {
			NotificationCenter.default.removeObserver(token)
		}
		lifecycleTokens.removeAll()
		timer?.invalidate()
		timer = nil
		isStarted = false
		isPolicyPaused = false
		isBackgrounded = false
		self.target = nil
		self.tickSelector = nil
	}

	func simulateLifecycleForTesting(isBackgrounded: Bool) {
		if isBackgrounded {
			handleWillResignActive()
		} else {
			handleDidBecomeActive()
		}
	}
#endif
}
