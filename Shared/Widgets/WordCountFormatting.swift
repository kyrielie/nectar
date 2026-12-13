//
//  WordCountFormatting.swift
//  Nectar
//

import Foundation

/// Compact display formatting for word counts in widgets and summaries.
public enum WordCountFormatting {

	/// `"850 words"`, `"12.3k words"`, `"1.25M words"`.
	public static func label(_ count: Int) -> String {
		"\(compact(count)) words"
	}

	/// `"850"`, `"12.3k"`, `"1.25M"`.
	public static func compact(_ count: Int) -> String {
		switch count {
		case ..<1_000:
			return "\(count)"
		case 1_000..<1_000_000:
			return String(format: "%.1fk", Double(count) / 1_000)
		default:
			return String(format: "%.2fM", Double(count) / 1_000_000)
		}
	}

	/// Tight compact format for narrow widget goal rings and 2x2 tiles:
	/// `"850"`, `"12.3k"`, `"25k"`, `"450k"`, `"1.2M"`, `"2M"`, `"10M"`.
	public static func compactGoal(_ count: Int) -> String {
		let clamped = max(0, count)
		switch clamped {
		case ..<1_000:
			return "\(clamped)"
		case 1_000..<100_000:
			return formatOneDecimalTrimmingZero(Double(clamped) / 1_000.0, suffix: "k")
		case 100_000..<1_000_000:
			let roundedK = Int((Double(clamped) / 1_000.0).rounded())
			if roundedK >= 1_000 {
				return "1M"
			}
			return "\(roundedK)k"
		default:
			return formatOneDecimalTrimmingZero(Double(clamped) / 1_000_000.0, suffix: "M")
		}
	}

	private static func formatOneDecimalTrimmingZero(_ value: Double, suffix: String) -> String {
		let formatted = String(format: "%.1f", value)
		if formatted.hasSuffix(".0") {
			return "\(formatted.dropLast(2))\(suffix)"
		}
		return "\(formatted)\(suffix)"
	}
}
