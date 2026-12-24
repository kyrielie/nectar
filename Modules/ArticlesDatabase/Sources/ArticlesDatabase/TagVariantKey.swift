//
//  TagVariantKey.swift
//  ArticlesDatabase
//

import Foundation

/// Pure Swift Level 1 deterministic tag variant normalizer.
///
/// Converts tag variants (different character order in relationships, parenthetical
/// fandom qualifiers, reader aliases, accents, spacing, suffixes) into a canonical key.
public enum TagVariantKey: Sendable {

	private static let parentheticalRegex: NSRegularExpression? = try? NSRegularExpression(
		pattern: "\\s*\\([^)]*\\)",
		options: []
	)

	private static let ynRegex: NSRegularExpression? = try? NSRegularExpression(
		pattern: "(?i)(?<=^|[\\s/&,])y/n(?=[\\s/&,]|$)",
		options: []
	)

	private static let leadingImpliedRegex: NSRegularExpression? = try? NSRegularExpression(
		pattern: "^implied\\s+",
		options: [.caseInsensitive]
	)

	private static let whitespaceRegex: NSRegularExpression? = try? NSRegularExpression(
		pattern: "\\s+",
		options: []
	)

	private static func replacing(
		_ regex: NSRegularExpression?,
		in text: String,
		with template: String
	) -> String {
		guard let regex else { return text }
		return regex.stringByReplacingMatches(
			in: text,
			options: [],
			range: NSRange(location: 0, length: text.utf16.count),
			withTemplate: template
		)
	}

	/// Normalizes a tag to its Level 1 canonical variant key.
	public static func key(for tag: String) -> String {
		var text = tag.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)

		text = text.replacingOccurrences(of: "\"", with: "")
			.replacingOccurrences(of: "\u{201C}", with: "")
			.replacingOccurrences(of: "\u{201D}", with: "")
		text = replacing(whitespaceRegex, in: text, with: " ")
			.trimmingCharacters(in: .whitespacesAndNewlines)

		guard !text.isEmpty else { return "" }

		if text.hasSuffix(" - relationship") {
			text = String(text.dropLast(" - relationship".count)).trimmingCharacters(in: .whitespaces)
		}

		if let lastPipeIndex = text.lastIndex(of: "|") {
			let afterPipe = text[text.index(after: lastPipeIndex)...]
			if !afterPipe.contains("/") && !afterPipe.contains("&") {
				text = String(text[..<lastPipeIndex]).trimmingCharacters(in: .whitespaces)
			}
		}

		text = replacing(ynRegex, in: text, with: "reader")

		enum DelimiterClass {
			case slash
			case ampersand
			case none
		}

		let delimiterClass: DelimiterClass
		let delimiterString: String

		if text.contains("/") {
			delimiterClass = .slash
			delimiterString = "/"
		} else if text.contains("&") {
			delimiterClass = .ampersand
			delimiterString = "&"
		} else if text.contains(" x ") {
			delimiterClass = .slash
			delimiterString = " x "
		} else {
			delimiterClass = .none
			delimiterString = ""
		}

		if delimiterClass != .none {
			let rawSides = text.components(separatedBy: delimiterString)
			var normalizedSides: [String] = []

			for side in rawSides {
				var cleanSide = side.trimmingCharacters(in: .whitespaces)
				cleanSide = replacing(parentheticalRegex, in: cleanSide, with: "")
					.trimmingCharacters(in: .whitespaces)
				cleanSide = replacing(leadingImpliedRegex, in: cleanSide, with: "")
					.trimmingCharacters(in: .whitespaces)

				switch cleanSide {
				case "you", "your name", "female reader", "male reader", "fem!reader":
					cleanSide = "reader"
				default:
					break
				}

				if !cleanSide.isEmpty {
					normalizedSides.append(cleanSide)
				}
			}

			normalizedSides.sort()
			let delimiter = delimiterClass == .slash ? "/" : "&"
			return "\(delimiter)\(normalizedSides.joined(separator: delimiter))"
		}

		let single = replacing(parentheticalRegex, in: text, with: "")
			.trimmingCharacters(in: .whitespaces)
		return single
	}
}
