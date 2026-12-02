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
	private var timer: Timer?
	private var isStarted = false
	private weak var target: AnyObject?
	private var tickSelector: Selector?
	private var lifecycleTokens: [NSObjectProtocol] = []

	/// True once `start(...)` has run and until `stopForTesting(target:)`.
	var isRunning: Bool {
		timer != nil
	}

	/// True once `start(...)` has run (even while paused in background) until `stopForTesting(target:)`.
	var isActiveSession: Bool {
		isStarted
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
				self?.pause()
			}
		}
		let activeToken = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
			Task { @MainActor in
				self?.resume()
			}
		}
		lifecycleTokens = [resignToken, activeToken]
		prepare()
		scheduleTimerIfNeeded()
	}

	func pause() {
		timer?.invalidate()
		timer = nil
	}

	func resume() {
		guard isStarted else { return }
		scheduleTimerIfNeeded()
	}

	private func scheduleTimerIfNeeded() {
		guard timer == nil, let target, let tickSelector else { return }
		let newTimer = Timer(timeInterval: 1, target: target, selector: tickSelector, userInfo: nil, repeats: true)
		RunLoop.current.add(newTimer, forMode: .common)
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
		self.target = nil
		self.tickSelector = nil
	}
#endif
}
