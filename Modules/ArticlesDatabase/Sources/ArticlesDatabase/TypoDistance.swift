//
//  TypoDistance.swift
//  ArticlesDatabase
//

import Foundation

/// Allocation-efficient Optimal String Alignment (Damerau-Levenshtein) calculator
/// with early exit and prefix-tolerant comparison for tag autocomplete suggestions.
public enum TypoDistance: Sendable {

	/// Adaptive maximum typo edit distance based on query token length:
	/// - Length <= 3: 0 (exact / prefix match only to avoid short noise)
	/// - Length 4...6: 1 edit
	/// - Length >= 7: 2 edits
	public static func maxDistance(forQueryLength length: Int) -> Int {
		if length <= 3 { return 0 }
		if length <= 6 { return 1 }
		return 2
	}

	/// Computes the Optimal String Alignment (OSA) distance between two strings,
	/// bounded by `maxDistance`. Returns `maxDistance + 1` if exceeded.
	public static func distance(_ s1: String, _ s2: String, maxDistance: Int = 2) -> Int {
		if s1 == s2 { return 0 }
		let sourceChars = Array(s1.utf8)
		let targetChars = Array(s2.utf8)
		return distance(sourceSlice: sourceChars[...], targetSlice: targetChars[...], maxDistance: maxDistance)
	}

	public struct ScratchBuffers: Sendable {
		public var prevPrev: [Int] = []
		public var prev: [Int] = []
		public var curr: [Int] = []

		public init() {}

		mutating func ensureCapacity(_ capacity: Int) {
			if prevPrev.count < capacity {
				prevPrev = [Int](repeating: 0, count: capacity)
				prev = [Int](repeating: 0, count: capacity)
				curr = [Int](repeating: 0, count: capacity)
			}
		}
	}

	private static func distance(
		sourceSlice: ArraySlice<UInt8>,
		targetSlice: ArraySlice<UInt8>,
		maxDistance: Int
	) -> Int {
		var scratch = ScratchBuffers()
		return distance(
			sourceSlice: sourceSlice,
			targetSlice: targetSlice,
			maxDistance: maxDistance,
			scratch: &scratch
		)
	}

	private static func distance(
		sourceSlice: ArraySlice<UInt8>,
		targetSlice: ArraySlice<UInt8>,
		maxDistance: Int,
		scratch: inout ScratchBuffers
	) -> Int {
		let sourceLength = sourceSlice.count
		let targetLength = targetSlice.count

		if abs(sourceLength - targetLength) > maxDistance { return maxDistance + 1 }
		if sourceLength == 0 { return targetLength }
		if targetLength == 0 { return sourceLength }

		let rowWidth = targetLength + 1
		scratch.ensureCapacity(rowWidth)
		for colIdx in 0...targetLength {
			scratch.prev[colIdx] = colIdx
		}

		let sBase = sourceSlice.startIndex
		let tBase = targetSlice.startIndex

		for rowIdx in 1...sourceLength {
			scratch.curr[0] = rowIdx
			var minInRow = rowIdx
			let sChar = sourceSlice[sBase + rowIdx - 1]
			let sPrevChar: UInt8 = rowIdx > 1 ? sourceSlice[sBase + rowIdx - 2] : 0

			for colIdx in 1...targetLength {
				let tChar = targetSlice[tBase + colIdx - 1]
				let cost = sChar == tChar ? 0 : 1
				var val = min(
					scratch.prev[colIdx] + 1,
					scratch.curr[colIdx - 1] + 1,
					scratch.prev[colIdx - 1] + cost
				)

				if rowIdx > 1 && colIdx > 1 &&
					sChar == targetSlice[tBase + colIdx - 2] &&
					sPrevChar == tChar {
					val = min(val, scratch.prevPrev[colIdx - 2] + 1)
				}

				scratch.curr[colIdx] = val
				if val < minInRow { minInRow = val }
			}

			if minInRow > maxDistance {
				return maxDistance + 1
			}

			swap(&scratch.prevPrev, &scratch.prev)
			swap(&scratch.prev, &scratch.curr)
		}

		let result = scratch.prev[targetLength]
		return result <= maxDistance ? result : maxDistance + 1
	}

	/// Tests if `query` matches a prefix of `candidate` within `maxDistance`.
	public static func prefixDistance(
		query: String,
		candidate: String,
		maxDistance: Int = 2
	) -> Int {
		if candidate.hasPrefix(query) { return 0 }
		let queryBytes = Array(query.utf8)
		let candidateBytes = Array(candidate.utf8)
		let qLen = queryBytes.count
		let cLen = candidateBytes.count

		if qLen <= 3 {
			return candidate.hasPrefix(query) ? 0 : maxDistance + 1
		}

		let minPref = max(1, qLen - maxDistance)
		let maxPref = min(cLen, qLen + maxDistance)
		guard minPref <= maxPref else { return maxDistance + 1 }

		var scratch = ScratchBuffers()
		var best = maxDistance + 1
		for prefLen in minPref...maxPref {
			let dist = distance(
				sourceSlice: queryBytes[...],
				targetSlice: candidateBytes[0..<prefLen],
				maxDistance: maxDistance,
				scratch: &scratch
			)
			if dist < best {
				best = dist
				if best == 0 { return 0 }
			}
		}
		return best
	}
}
