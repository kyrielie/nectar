//
//  ReadingGoalMath.swift
//  ReadingStats
//

import Foundation

/// Pure-Swift goal progress, calendar pace, and bounded reading-speed math.
public enum ReadingGoalMath {

	/// Minimum and maximum per-session speeds (words/hour) considered plausible
	/// reading rather than idle time or instant scrollbar flings.
	public static let minSessionWPH: Double = 3_000
	public static let maxSessionWPH: Double = 60_000
	public static let minSessionDurationSeconds: TimeInterval = 60

	/// Aggregate display clamp bounds (words/hour) matching Ambrosia's `ReadingSpeedMath`.
	public static let minAggregateWPH: Double = 6_000
	public static let maxAggregateWPH: Double = 45_000

	/// Clamped progress fraction in `[0.0, 1.0]`. Returns `0.0` when `target <= 0`.
	public static func progress(completed: Int, target: Int) -> Double {
		guard target > 0 else { return 0.0 }
		let clampedCompleted = max(0, completed)
		return min(1.0, Double(clampedCompleted) / Double(target))
	}

	/// Clamped integer percentage in `0...100`.
	public static func percentage(completed: Int, target: Int) -> Int {
		Int((progress(completed: completed, target: target) * 100.0).rounded())
	}

	/// Fraction of the calendar year elapsed on `date` in `(0.0, 1.0]`.
	public static func expectedProgressFraction(on date: Date = Date(), calendar: Calendar = .current) -> Double {
		guard let dayRange = calendar.range(of: .day, in: .year, for: date),
			  let dayOfYear = calendar.ordinality(of: .day, in: .year, for: date),
			  !dayRange.isEmpty else {
			return 0.0
		}
		return min(1.0, max(0.0, Double(dayOfYear) / Double(dayRange.count)))
	}

	/// Difference between `completed` and the expected calendar-pace count on `date`.
	/// Positive values indicate ahead of pace; negative values indicate behind pace.
	public static func paceDelta(
		completed: Int,
		target: Int,
		on date: Date = Date(),
		calendar: Calendar = .current
	) -> Int {
		guard target > 0 else { return 0 }
		let expected = Int((Double(target) * expectedProgressFraction(on: date, calendar: calendar)).rounded())
		return max(0, completed) - expected
	}

	/// Computes an outlier-filtered, bounded words-per-hour average from `(words, durationSeconds)` samples.
	/// Returns `0` if no samples meet minimum duration and plausible speed bounds.
	public static func wordsPerHour(from samples: [(words: Int, durationSeconds: TimeInterval)]) -> Double {
		var totalWords = 0
		var totalSeconds: TimeInterval = 0

		for sample in samples {
			guard sample.words > 0, sample.durationSeconds >= minSessionDurationSeconds else {
				continue
			}
			let sessionWPH = (Double(sample.words) / sample.durationSeconds) * 3_600.0
			guard sessionWPH >= minSessionWPH, sessionWPH <= maxSessionWPH else {
				continue
			}
			totalWords += sample.words
			totalSeconds += sample.durationSeconds
		}

		guard totalSeconds > 0 else { return 0 }
		let aggregateWPH = (Double(totalWords) / totalSeconds) * 3_600.0
		return min(maxAggregateWPH, max(minAggregateWPH, aggregateWPH))
	}
}
