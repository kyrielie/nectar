//
//  TagSuggestionScorer.swift
//  ArticlesDatabase
//

import Foundation

/// Match quality tier for tag autocomplete suggestions (lower rawValue = higher priority).
public enum TagSuggestionMatchClass: Int, Comparable, Sendable {
	case exact = 1
	case prefix = 2
	case wordPrefix = 3
	case substring = 4
	case relationshipPermuted = 5
	case fuzzyDistance1 = 6
	case fuzzyDistance2 = 7

	public static func < (lhs: TagSuggestionMatchClass, rhs: TagSuggestionMatchClass) -> Bool {
		lhs.rawValue < rhs.rawValue
	}
}

/// Entity-aware relationship and token query matcher for tag autocomplete.
public enum RelationshipQuery: Sendable, Equatable {
	case explicitEntities([[String]])
	case tokenSet([String])

	private static let separatorChars: Set<Character> = ["/", "&", "+", "|", ","]

	public static func fold(_ raw: String) -> String {
		raw.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
			.replacingOccurrences(of: "\u{201C}", with: "")
			.replacingOccurrences(of: "\u{201D}", with: "")
			.replacingOccurrences(of: "\"", with: "")
			.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	public static func tokens(of folded: String) -> [String] {
		let cleaned = folded.replacingOccurrences(of: "\\s*\\([^)]*\\)", with: " ", options: .regularExpression)
		return cleaned
			.components(separatedBy: CharacterSet.alphanumerics.inverted)
			.filter { !$0.isEmpty }
	}

	public static func splitEntities(_ folded: String) -> [String] {
		let readerNorm = folded.replacingOccurrences(
			of: "(?i)(?<=^|[\\s/&,])y/n(?=[\\s/&,]|$)",
			with: "reader",
			options: .regularExpression
		)
		let hasPrimary = readerNorm.contains("/") || readerNorm.contains("&")
			|| readerNorm.components(separatedBy: .whitespaces).contains("x")

		var segments: [String] = []
		var wordBuffer: [String] = []
		for word in readerNorm.components(separatedBy: .whitespaces) where !word.isEmpty {
			if word == "x" {
				if !wordBuffer.isEmpty {
					segments.append(wordBuffer.joined(separator: " "))
					wordBuffer.removeAll()
				}
			} else {
				wordBuffer.append(word)
			}
		}
		if !wordBuffer.isEmpty {
			segments.append(wordBuffer.joined(separator: " "))
		}

		var result: [String] = []
		for segment in segments {
			var current = ""
			for char in segment {
				let isSep = hasPrimary ? (char == "/" || char == "&") : separatorChars.contains(char)
				if isSep {
					let trimmed = current.trimmingCharacters(in: .whitespaces)
					if !trimmed.isEmpty { result.append(trimmed) }
					current = ""
				} else {
					current.append(char)
				}
			}
			let trimmed = current.trimmingCharacters(in: .whitespaces)
			if !trimmed.isEmpty { result.append(trimmed) }
		}
		return result
	}

	public static func parse(_ rawQuery: String) -> RelationshipQuery {
		let folded = fold(rawQuery)
		let hasSep = folded.contains(where: { separatorChars.contains($0) })
			|| folded.components(separatedBy: .whitespaces).contains("x")

		if hasSep {
			let entities = splitEntities(folded).compactMap { raw -> [String]? in
				let toks = tokens(of: raw)
				return toks.isEmpty ? nil : toks
			}
			if entities.count > 1 {
				return .explicitEntities(entities)
			}
		}
		return .tokenSet(tokens(of: folded))
	}

	public func matches(candidateName: String, allowTypos: Bool = true) -> (matches: Bool, maxTypoDistance: Int) {
		let folded = Self.fold(candidateName)
		switch self {
		case .explicitEntities(let queryEntities):
			let candidateEntities = Self.splitEntities(folded).compactMap { raw -> [String]? in
				let toks = Self.tokens(of: raw)
				return toks.isEmpty ? nil : toks
			}
			guard candidateEntities.count >= queryEntities.count else {
				return (false, 0)
			}
			var used = Set<Int>()
			var worstDist = 0
			for qEntity in queryEntities {
				var bestIdx: Int?
				var bestDist = Int.max
				for (idx, cEntity) in candidateEntities.enumerated() where !used.contains(idx) {
					let res = matchTokenGroup(queryTokens: qEntity, candidateTokens: cEntity, allowTypos: allowTypos)
					if res.matches && res.maxDist < bestDist {
						bestDist = res.maxDist
						bestIdx = idx
					}
				}
				guard let matchedIdx = bestIdx else { return (false, 0) }
				used.insert(matchedIdx)
				worstDist = max(worstDist, bestDist)
			}
			return (true, worstDist)

		case .tokenSet(let queryTokens):
			guard !queryTokens.isEmpty else { return (false, 0) }
			let candidateTokens = Self.tokens(of: folded)
			let res = matchTokenGroup(queryTokens: queryTokens, candidateTokens: candidateTokens, allowTypos: allowTypos)
			return (res.matches, res.maxDist)
		}
	}

	private func matchTokenGroup(
		queryTokens: [String],
		candidateTokens: [String],
		allowTypos: Bool
	) -> (matches: Bool, maxDist: Int) {
		guard candidateTokens.count >= queryTokens.count else { return (false, 0) }
		var used = Set<Int>()
		var worstDist = 0
		for qTok in queryTokens {
			let maxD = allowTypos ? TypoDistance.maxDistance(forQueryLength: qTok.count) : 0
			var bestIdx: Int?
			var bestDist = maxD + 1
			for (idx, cTok) in candidateTokens.enumerated() where !used.contains(idx) {
				if cTok == qTok || cTok.hasPrefix(qTok) {
					bestIdx = idx
					bestDist = 0
					break
				}
				if maxD > 0 {
					let dist = TypoDistance.prefixDistance(query: qTok, candidate: cTok, maxDistance: maxD)
					if dist <= maxD && dist < bestDist {
						bestDist = dist
						bestIdx = idx
					}
				}
			}
			guard let matchedIdx = bestIdx else { return (false, 0) }
			used.insert(matchedIdx)
			worstDist = max(worstDist, bestDist)
		}
		return (true, worstDist)
	}
}

/// Ranks `TagSuggestion` candidates using exact, prefix, word-prefix, substring,
/// relationship-permuted, and typo-tolerant matching with frequency tie-breaking.
public enum TagSuggestionScorer: Sendable {

	public static func matchClass(for candidateName: String, query: String, parsedQuery: RelationshipQuery? = nil) -> TagSuggestionMatchClass? {
		let qFolded = RelationshipQuery.fold(query)
		guard !qFolded.isEmpty else { return nil }

		let cFolded = RelationshipQuery.fold(candidateName)
		if cFolded == qFolded || TagVariantKey.key(for: candidateName) == TagVariantKey.key(for: query) {
			return .exact
		}
		if cFolded.hasPrefix(qFolded) {
			return .prefix
		}

		let cWords = RelationshipQuery.tokens(of: cFolded)
		if cWords.contains(where: { $0.hasPrefix(qFolded) }) {
			return .wordPrefix
		}

		if cFolded.contains(qFolded) {
			return .substring
		}

		let relQuery = parsedQuery ?? RelationshipQuery.parse(query)
		let relResult = relQuery.matches(candidateName: candidateName, allowTypos: true)
		if relResult.matches {
			if case .explicitEntities = relQuery, relResult.maxTypoDistance == 0 {
				return .relationshipPermuted
			}
			if relResult.maxTypoDistance == 0 {
				return .wordPrefix
			}
			return relResult.maxTypoDistance == 1 ? .fuzzyDistance1 : .fuzzyDistance2
		}

		let maxD = TypoDistance.maxDistance(forQueryLength: qFolded.count)
		if maxD > 0 {
			let compactQ = qFolded.replacingOccurrences(of: " ", with: "")
			let compactC = cFolded.replacingOccurrences(of: " ", with: "")
			var bestDist = TypoDistance.prefixDistance(query: compactQ, candidate: compactC, maxDistance: maxD)
			for word in cWords {
				bestDist = min(bestDist, TypoDistance.prefixDistance(query: compactQ, candidate: word, maxDistance: maxD))
			}
			if bestDist == 1 { return .fuzzyDistance1 }
			if bestDist == 2 { return .fuzzyDistance2 }
		}

		return nil
	}

	public static func rank(
		candidates: [TagSuggestion],
		query: String,
		limit: Int
	) -> [TagSuggestion] {
		guard limit > 0 else { return [] }
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			return Array(candidates.prefix(limit))
		}

		let parsedQuery = RelationshipQuery.parse(trimmed)
		var scored: [(suggestion: TagSuggestion, matchClass: TagSuggestionMatchClass, folded: String)] = []
		scored.reserveCapacity(min(candidates.count, limit * 2))

		for candidate in candidates {
			if let matchClass = matchClass(for: candidate.name, query: trimmed, parsedQuery: parsedQuery) {
				scored.append((candidate, matchClass, RelationshipQuery.fold(candidate.name)))
			}
		}

		scored.sort { lhs, rhs in
			if lhs.matchClass != rhs.matchClass {
				return lhs.matchClass < rhs.matchClass
			}
			if lhs.suggestion.articleCount != rhs.suggestion.articleCount {
				return lhs.suggestion.articleCount > rhs.suggestion.articleCount
			}
			return lhs.folded < rhs.folded
		}

		return scored.prefix(limit).map(\.suggestion)
	}
}
