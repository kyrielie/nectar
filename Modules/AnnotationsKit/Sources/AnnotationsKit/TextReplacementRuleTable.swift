import Articles
//
//  TextReplacementRuleTable.swift
//  Articles
//
//  Shared word-boundary, case-insensitive matching engine for reader-insert
//  placeholders (Y/N, F/N, etc.), global custom rules, and per-work rule
//  overrides (see TextReplacementPerWorkOverride and docs/text-replacement.md).
//
//  Quote normalization (see TextReplacementQuoteConversion) is implemented
//  independently because balanced quote-pair detection is not a token
//  find/replace.
//
//  Pure and storage-agnostic: no UserDefaults or AppDefaults dependency.
//

import Foundation

/// A single user-editable find/replace rule: one or more comma-separated
/// input tokens sharing one replacement, matched case-insensitively with
/// word boundaries against a paragraph of text.
public struct TextReplacementRule: Codable, Sendable, Hashable, Identifiable {
	public let id: UUID
	/// Comma-separated input tokens, e.g. "(Y/N), Y/N, (F/N), F/N". Split
	/// and trimmed by the engine at match time so the raw user-edited string
	/// round-trips cleanly through the rule editor.
	public var input: String
	public var output: String

	public init(id: UUID = UUID(), input: String, output: String) {
		self.id = id
		self.input = input
		self.output = output
	}
}

/// An ordered collection of find/replace rules.
public struct TextReplacementRuleTable: Codable, Sendable, Hashable {
	public var rules: [TextReplacementRule]

	public init(rules: [TextReplacementRule] = []) {
		self.rules = rules
	}

	/// The shipped default reader-insert placeholder table. `output` is left
	/// empty so unfilled rows are inert until the user sets a name or adds a
	/// per-work override.
	public static let defaultReaderInsertTable = TextReplacementRuleTable(rules: [
		TextReplacementRule(input: "(Y/N), Y/N, (F/N), F/N, (G/N), G/N", output: ""),
		TextReplacementRule(input: "(Y/L/N), Y/L/N, (L/N), L/N", output: "")
	])
}

/// One match found by `TextReplacementRuleEngine.findMatches(applying:to:)`.
public struct TextReplacementMatch: Sendable, Equatable {
	public let startOffset: Int
	public let endOffset: Int
	public let originalText: String
	public let replacementText: String
	public let ruleID: UUID

	public init(startOffset: Int, endOffset: Int, originalText: String, replacementText: String, ruleID: UUID) {
		self.startOffset = startOffset
		self.endOffset = endOffset
		self.originalText = originalText
		self.replacementText = replacementText
		self.ruleID = ruleID
	}
}

/// Word-boundary, case-insensitive matching engine for token replacement rules.
public enum TextReplacementRuleEngine {

	/// Finds every non-overlapping match of every rule in `table` against
	/// `text`, in left-to-right document order. Rules with an empty `output`
	/// are skipped. When two rules overlap, the earlier rule in `table.rules`
	/// wins.
	public static func findMatches(applying table: TextReplacementRuleTable, to text: String) -> [TextReplacementMatch] {
		guard !text.isEmpty else { return [] }
		let nsText = text as NSString
		var claimedRanges: [NSRange] = []
		var matches: [TextReplacementMatch] = []

		for rule in table.rules {
			guard !rule.output.isEmpty else { continue }
			let tokens = rule.input
				.split(separator: ",")
				.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
				.filter { !$0.isEmpty }
			guard !tokens.isEmpty else { continue }

			for token in tokens {
				let escaped = NSRegularExpression.escapedPattern(for: token)
				let leadingBoundary = token.first.map { $0.isLetter || $0.isNumber || $0 == "_" } == true ? "\\b" : "(?<!\\w)"
				let trailingBoundary = token.last.map { $0.isLetter || $0.isNumber || $0 == "_" } == true ? "\\b" : "(?!\\w)"
				guard let regex = try? NSRegularExpression(pattern: "\(leadingBoundary)\(escaped)\(trailingBoundary)", options: [.caseInsensitive]) else {
					continue
				}
				let fullRange = NSRange(location: 0, length: nsText.length)
				regex.enumerateMatches(in: text, options: [.withTransparentBounds], range: fullRange) { result, _, _ in
					guard let result, let range = result.range.toOptionalRangeIfValid(), range.length > 0 else { return }
					guard !claimedRanges.contains(where: { NSIntersectionRange($0, range).length > 0 }) else { return }
					claimedRanges.append(range)
					let matchedText = nsText.substring(with: range)
					matches.append(TextReplacementMatch(
						startOffset: range.location,
						endOffset: range.location + range.length,
						originalText: matchedText,
						replacementText: rule.output,
						ruleID: rule.id
					))
				}
			}
		}

		return matches.sorted { $0.startOffset < $1.startOffset }
	}
}

private extension NSRange {
	func toOptionalRangeIfValid() -> NSRange? {
		location == NSNotFound ? nil : self
	}
}
