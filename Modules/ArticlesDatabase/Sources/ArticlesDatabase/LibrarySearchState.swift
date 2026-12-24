//
//  LibrarySearchState.swift
//  ArticlesDatabase
//
//  Persistent, Codable search and AO3-style facet filter state for local
//  library queries over ArticlesDatabase.
//

import Foundation

public enum LibrarySearchCompletionFilter: String, Codable, Sendable, CaseIterable, Hashable {
	case any
	case completeOnly
	case wipOnly
}

public enum LibrarySearchCrossoverFilter: String, Codable, Sendable, CaseIterable, Hashable {
	case any
	case crossoverOnly
	case singleFandomOnly
}

public enum LibrarySearchRelationshipCountFilter: String, Codable, Sendable, CaseIterable, Hashable {
	case any
	case solo
	case twoOrFewer
	case threeOrMore
}

public enum LibrarySearchSort: String, Codable, Sendable, CaseIterable, Hashable {
	case relevance
	case datePublished
	case dateModified
	case dateAdded
	case wordCount
	case title
	case author
	case kudosCount
	case commentCount
	case bookmarkCount
	case hitCount
	case dateBookmarked
}

public struct LibrarySearchState: Codable, Sendable, Hashable {

	public var query: String
	public var includedTags: [ArticleTagCategory: Set<String>]
	public var excludedTags: [ArticleTagCategory: Set<String>]
	public var primaryRelationship: String?
	public var primaryCharacter: String?
	public var completion: LibrarySearchCompletionFilter
	public var crossover: LibrarySearchCrossoverFilter
	public var relationshipCount: LibrarySearchRelationshipCountFilter
	public var language: String?
	public var wordsFrom: Int?
	public var wordsTo: Int?
	public var sort: LibrarySearchSort
	public var includeOrphanedWorks: Bool

	public init(
		query: String = "",
		includedTags: [ArticleTagCategory: Set<String>] = [:],
		excludedTags: [ArticleTagCategory: Set<String>] = [:],
		primaryRelationship: String? = nil,
		primaryCharacter: String? = nil,
		completion: LibrarySearchCompletionFilter = .any,
		crossover: LibrarySearchCrossoverFilter = .any,
		relationshipCount: LibrarySearchRelationshipCountFilter = .any,
		language: String? = nil,
		wordsFrom: Int? = nil,
		wordsTo: Int? = nil,
		sort: LibrarySearchSort = .relevance,
		includeOrphanedWorks: Bool = true
	) {
		self.query = query
		self.includedTags = includedTags
		self.excludedTags = excludedTags
		self.primaryRelationship = primaryRelationship
		self.primaryCharacter = primaryCharacter
		self.completion = completion
		self.crossover = crossover
		self.relationshipCount = relationshipCount
		self.language = language
		self.wordsFrom = wordsFrom
		self.wordsTo = wordsTo
		self.sort = sort
		self.includeOrphanedWorks = includeOrphanedWorks
	}

	public init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		query = try container.decodeIfPresent(String.self, forKey: .query) ?? ""
		includedTags = try container.decodeIfPresent([ArticleTagCategory: Set<String>].self, forKey: .includedTags) ?? [:]
		excludedTags = try container.decodeIfPresent([ArticleTagCategory: Set<String>].self, forKey: .excludedTags) ?? [:]
		primaryRelationship = try container.decodeIfPresent(String.self, forKey: .primaryRelationship)
		primaryCharacter = try container.decodeIfPresent(String.self, forKey: .primaryCharacter)
		completion = try container.decodeIfPresent(LibrarySearchCompletionFilter.self, forKey: .completion) ?? .any
		crossover = try container.decodeIfPresent(LibrarySearchCrossoverFilter.self, forKey: .crossover) ?? .any
		relationshipCount = try container.decodeIfPresent(LibrarySearchRelationshipCountFilter.self, forKey: .relationshipCount) ?? .any
		language = try container.decodeIfPresent(String.self, forKey: .language)
		wordsFrom = try container.decodeIfPresent(Int.self, forKey: .wordsFrom)
		wordsTo = try container.decodeIfPresent(Int.self, forKey: .wordsTo)
		sort = try container.decodeIfPresent(LibrarySearchSort.self, forKey: .sort) ?? .relevance
		includeOrphanedWorks = try container.decodeIfPresent(Bool.self, forKey: .includeOrphanedWorks) ?? true
	}

	public var hasActiveFilters: Bool {
		let hasIncluded = includedTags.values.contains { !$0.isEmpty }
		let hasExcluded = excludedTags.values.contains { !$0.isEmpty }
		let hasLanguage = !(language?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
		let hasPrimaryRel = !(primaryRelationship?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
		let hasPrimaryChar = !(primaryCharacter?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
		return hasIncluded
			|| hasExcluded
			|| hasPrimaryRel
			|| hasPrimaryChar
			|| completion != .any
			|| crossover != .any
			|| relationshipCount != .any
			|| hasLanguage
			|| wordsFrom != nil
			|| wordsTo != nil
	}

	public var hasExecutableCriteria: Bool {
		query.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3 || hasActiveFilters
	}

	public var activeFilterCount: Int {
		var count = includedTags.values.reduce(0) { $0 + $1.count }
		count += excludedTags.values.reduce(0) { $0 + $1.count }
		if completion != .any { count += 1 }
		if crossover != .any { count += 1 }
		if relationshipCount != .any { count += 1 }
		if !(language?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) { count += 1 }
		if wordsFrom != nil || wordsTo != nil { count += 1 }
		return count
	}

	public mutating func includeTag(_ name: String, category: ArticleTagCategory) {
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return }
		excludedTags[category]?.remove(trimmed)
		var set = includedTags[category] ?? []
		set.insert(trimmed)
		includedTags[category] = set
	}

	public mutating func excludeTag(_ name: String, category: ArticleTagCategory) {
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return }
		includedTags[category]?.remove(trimmed)
		clearPrimaryIfMatches(trimmed, category: category)
		var set = excludedTags[category] ?? []
		set.insert(trimmed)
		excludedTags[category] = set
	}

	public mutating func removeTag(_ name: String, category: ArticleTagCategory) {
		includedTags[category]?.remove(name)
		excludedTags[category]?.remove(name)
		clearPrimaryIfMatches(name, category: category)
	}

	public mutating func setPrimaryTag(_ name: String?, category: ArticleTagCategory) {
		let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
		let resolved = (trimmed?.isEmpty == false) ? trimmed : nil
		switch category {
		case .relationship:
			primaryRelationship = resolved
			if let resolved { includeTag(resolved, category: .relationship) }
		case .character:
			primaryCharacter = resolved
			if let resolved { includeTag(resolved, category: .character) }
		default:
			break
		}
	}

	public func isPrimaryTag(_ name: String, category: ArticleTagCategory) -> Bool {
		switch category {
		case .relationship:
			return primaryRelationship == name
		case .character:
			return primaryCharacter == name
		default:
			return false
		}
	}

	private mutating func clearPrimaryIfMatches(_ name: String, category: ArticleTagCategory) {
		if category == .relationship && primaryRelationship == name {
			primaryRelationship = nil
		} else if category == .character && primaryCharacter == name {
			primaryCharacter = nil
		}
	}

	public mutating func resetFilters() {
		includedTags = [:]
		excludedTags = [:]
		primaryRelationship = nil
		primaryCharacter = nil
		completion = .any
		crossover = .any
		relationshipCount = .any
		language = nil
		wordsFrom = nil
		wordsTo = nil
	}
}

public struct SavedSearch: Codable, Sendable, Hashable, Identifiable {
	public let id: UUID
	public var name: String
	public var state: LibrarySearchState
	public var createdAt: Date
	public var updatedAt: Date

	public init(
		id: UUID = UUID(),
		name: String,
		state: LibrarySearchState,
		createdAt: Date = Date(),
		updatedAt: Date = Date()
	) {
		self.id = id
		self.name = name
		self.state = state
		self.createdAt = createdAt
		self.updatedAt = updatedAt
	}
}
