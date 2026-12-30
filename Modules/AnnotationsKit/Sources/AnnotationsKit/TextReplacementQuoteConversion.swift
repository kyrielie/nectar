//
//  TextReplacementQuoteConversion.swift
//  Articles
//
//  Balanced quote-pair normalization supporting both single-to-double
//  ('...' / ‘...’ -> "..." / “…”) and double-to-single ("..." / “...” ->
//  '...' / ‘...’), while preserving contractions, possessives, leading
//  elisions, and unpaired inch/prime marks.
//

import Foundation

/// Target quote normalization style for automatic render-time replacement.
public enum TextReplacementQuoteStyle: String, Codable, Sendable, CaseIterable, Hashable {
	case original
	case double
	case single
}

/// Pure, storage-agnostic balanced-quote-pair detector.
public enum TextReplacementQuoteConversion {

	private static let quoteConversionRuleID = UUID(uuidString: "00000000-0000-0000-0000-0000000000C2")!

	/// Finds every genuine dialogue-quote span in `text` for the requested
	/// normalization `style`. Defaults to `.double` for compatibility with
	/// existing single-to-double callers.
	public static func findMatches(in text: String, style: TextReplacementQuoteStyle = .double) -> [TextReplacementMatch] {
		guard !text.isEmpty else { return [] }
		let nsText = text as NSString
		guard nsText.length > 0 else { return [] }

		switch style {
		case .original:
			return []
		case .double:
			return findSingleToDoubleMatches(in: nsText)
		case .single:
			return findDoubleToSingleMatches(in: nsText)
		}
	}

	// MARK: - Single to Double

	private struct SingleQuoteOpen {
		let location: Int
		let isCurly: Bool
	}

	private static func findSingleToDoubleMatches(in nsText: NSString) -> [TextReplacementMatch] {
		let length = nsText.length
		var matches: [TextReplacementMatch] = []
		var searchStart = 0

		while searchStart < length {
			guard let open = nextSingleOpeningCandidate(in: nsText, from: searchStart) else {
				break
			}
			guard let closeLocation = nextSingleClosingCandidate(in: nsText, after: open) else {
				searchStart = open.location + 1
				continue
			}

			let contentRange = NSRange(location: open.location + 1, length: closeLocation - open.location - 1)
			let content = nsText.substring(with: contentRange)

			guard content.contains(where: { $0 == " " || $0 == "\n" || $0 == "\t" }) else {
				searchStart = open.location + 1
				continue
			}

			let fullRange = NSRange(location: open.location, length: closeLocation - open.location + 1)
			let originalText = nsText.substring(with: fullRange)
			let openReplacement = open.isCurly ? "\u{201C}" : "\""
			let closeReplacement = open.isCurly ? "\u{201D}" : "\""
			let replacementText = openReplacement + content + closeReplacement

			matches.append(TextReplacementMatch(
				startOffset: fullRange.location,
				endOffset: fullRange.location + fullRange.length,
				originalText: originalText,
				replacementText: replacementText,
				ruleID: quoteConversionRuleID
			))

			searchStart = closeLocation + 1
		}

		return matches
	}

	// MARK: - Double to Single

	private struct DoubleQuoteOpen {
		let location: Int
		let isCurly: Bool
	}

	private static func findDoubleToSingleMatches(in nsText: NSString) -> [TextReplacementMatch] {
		let length = nsText.length
		var matches: [TextReplacementMatch] = []
		var searchStart = 0

		while searchStart < length {
			guard let open = nextDoubleOpeningCandidate(in: nsText, from: searchStart) else {
				break
			}
			guard let closeLocation = nextDoubleClosingCandidate(in: nsText, after: open) else {
				searchStart = open.location + 1
				continue
			}

			let contentRange = NSRange(location: open.location + 1, length: closeLocation - open.location - 1)
			let rawContent = nsText.substring(with: contentRange)
			guard !rawContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
				searchStart = open.location + 1
				continue
			}

			let swappedContent = swapInnerSingleQuotesToDouble(in: rawContent)
			let fullRange = NSRange(location: open.location, length: closeLocation - open.location + 1)
			let originalText = nsText.substring(with: fullRange)
			let openReplacement = open.isCurly ? "\u{2018}" : "'"
			let closeReplacement = open.isCurly ? "\u{2019}" : "'"
			let replacementText = openReplacement + swappedContent + closeReplacement

			matches.append(TextReplacementMatch(
				startOffset: fullRange.location,
				endOffset: fullRange.location + fullRange.length,
				originalText: originalText,
				replacementText: replacementText,
				ruleID: quoteConversionRuleID
			))

			searchStart = closeLocation + 1
		}

		return matches
	}

	/// Swaps balanced nested single quotes inside a double-quoted span to
	/// double quotes (e.g. `He said ‘no’` -> `He said “no”`, `He said 'no'` ->
	/// `He said "no"`) while preserving mid-word contractions and possessives.
	private static func swapInnerSingleQuotesToDouble(in content: String) -> String {
		let nsContent = content as NSString
		let length = nsContent.length
		guard length > 0 else { return content }

		var replacements: [(range: NSRange, text: String)] = []
		var searchStart = 0

		while searchStart < length {
			guard let open = nextSingleOpeningCandidate(in: nsContent, from: searchStart) else {
				break
			}
			guard let closeLocation = nextSingleClosingCandidate(in: nsContent, after: open) else {
				searchStart = open.location + 1
				continue
			}
			let innerRange = NSRange(location: open.location + 1, length: closeLocation - open.location - 1)
			let innerText = nsContent.substring(with: innerRange)
			guard !innerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
				searchStart = open.location + 1
				continue
			}
			let fullRange = NSRange(location: open.location, length: closeLocation - open.location + 1)
			let openMark = open.isCurly ? "\u{201C}" : "\""
			let closeMark = open.isCurly ? "\u{201D}" : "\""
			replacements.append((range: fullRange, text: openMark + innerText + closeMark))
			searchStart = closeLocation + 1
		}

		guard !replacements.isEmpty else { return content }
		let mutable = NSMutableString(string: content)
		for item in replacements.reversed() {
			mutable.replaceCharacters(in: item.range, with: item.text)
		}
		return mutable as String
	}

	// MARK: - Code-unit tables and boundary scanners

	private static let openingPrecedingCodeUnits: Set<UInt16> = [
		0x0020, 0x0009, 0x000A, 0x000D, // space, tab, \n, \r
		0x0028, // (
		0x0022, // "
		0x201C, // “
		0x2014, // —
		0x002D  // -
	]

	private static let closingFollowingCodeUnits: Set<UInt16> = [
		0x0020, 0x0009, 0x000A, 0x000D, // space, tab, \n, \r
		0x002E, // .
		0x002C, // ,
		0x0021, // !
		0x003F, // ?
		0x003B, // ;
		0x003A, // :
		0x0029, // )
		0x0022, // "
		0x201D, // ”
		0x2014, // —
		0x002D  // -
	]

	private static let apostropheCodeUnit: UInt16 = 0x0027 // '
	private static let leftSingleQuoteCodeUnit: UInt16 = 0x2018 // ‘
	private static let rightSingleQuoteCodeUnit: UInt16 = 0x2019 // ’
	private static let straightDoubleQuoteCodeUnit: UInt16 = 0x0022 // "
	private static let leftDoubleQuoteCodeUnit: UInt16 = 0x201C // “
	private static let rightDoubleQuoteCodeUnit: UInt16 = 0x201D // ”

	private static let leadingElisions: Set<String> = [
		"cause", "til", "till", "em", "twas", "tis", "n", "round", "bout",
		"fraid", "course", "kay"
	]

	private static let maxClosingSearchDistance = 500

	private static func nextSingleOpeningCandidate(in nsText: NSString, from: Int) -> SingleQuoteOpen? {
		var i = from
		let length = nsText.length
		while i < length {
			let unit = nsText.character(at: i)
			if unit == apostropheCodeUnit || unit == leftSingleQuoteCodeUnit {
				if i == 0 || openingPrecedingCodeUnits.contains(nsText.character(at: i - 1)) {
					if !isLeadingElision(in: nsText, apostropheLocation: i) {
						return SingleQuoteOpen(location: i, isCurly: unit == leftSingleQuoteCodeUnit)
					}
				}
			}
			i += 1
		}
		return nil
	}

	private static func nextSingleClosingCandidate(in nsText: NSString, after open: SingleQuoteOpen) -> Int? {
		var i = open.location + 1
		let length = nsText.length
		let searchLimit = min(length, open.location + 1 + maxClosingSearchDistance)
		let expectedClose = open.isCurly ? rightSingleQuoteCodeUnit : apostropheCodeUnit
		while i < searchLimit {
			let unit = nsText.character(at: i)
			if unit == expectedClose {
				if i == length - 1 || closingFollowingCodeUnits.contains(nsText.character(at: i + 1)) {
					return i
				}
			}
			if unit == 0x000A, i + 1 < length, nsText.character(at: i + 1) == 0x000A {
				return nil
			}
			i += 1
		}
		return nil
	}

	private static func nextDoubleOpeningCandidate(in nsText: NSString, from: Int) -> DoubleQuoteOpen? {
		var i = from
		let length = nsText.length
		while i < length {
			let unit = nsText.character(at: i)
			if unit == straightDoubleQuoteCodeUnit || unit == leftDoubleQuoteCodeUnit {
				if i == 0 || openingPrecedingCodeUnits.contains(nsText.character(at: i - 1)) {
					// Avoid treating trailing inch/prime marks (e.g. `5"`) as an opening quote.
					if i + 1 < length, !isWhitespace(nsText.character(at: i + 1)) {
						return DoubleQuoteOpen(location: i, isCurly: unit == leftDoubleQuoteCodeUnit)
					}
				}
			}
			i += 1
		}
		return nil
	}

	private static func nextDoubleClosingCandidate(in nsText: NSString, after open: DoubleQuoteOpen) -> Int? {
		var i = open.location + 1
		let length = nsText.length
		let searchLimit = min(length, open.location + 1 + maxClosingSearchDistance)
		let expectedClose = open.isCurly ? rightDoubleQuoteCodeUnit : straightDoubleQuoteCodeUnit
		while i < searchLimit {
			let unit = nsText.character(at: i)
			if unit == expectedClose {
				if i == length - 1 || closingFollowingCodeUnits.contains(nsText.character(at: i + 1)) {
					return i
				}
			}
			if unit == 0x000A, i + 1 < length, nsText.character(at: i + 1) == 0x000A {
				return nil
			}
			i += 1
		}
		return nil
	}

	private static func isWhitespace(_ unit: UInt16) -> Bool {
		unit == 0x0020 || unit == 0x0009 || unit == 0x000A || unit == 0x000D
	}

	private static func isLeadingElision(in nsText: NSString, apostropheLocation: Int) -> Bool {
		let length = nsText.length
		var end = apostropheLocation + 1
		while end < length {
			let unit = nsText.character(at: end)
			let scalar = UnicodeScalar(unit)
			guard let scalar, CharacterSet.alphanumerics.contains(scalar) else {
				break
			}
			end += 1
		}
		guard end > apostropheLocation + 1 else { return false }

		let run = nsText.substring(with: NSRange(location: apostropheLocation + 1, length: end - apostropheLocation - 1))
		let lowercasedRun = run.lowercased()

		if leadingElisions.contains(lowercasedRun) {
			return true
		}

		if lowercasedRun.count == 3,
		   lowercasedRun.hasSuffix("s"),
		   lowercasedRun.prefix(2).allSatisfy({ $0.isNumber }) {
			return true
		}

		return false
	}
}
