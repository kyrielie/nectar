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
}
