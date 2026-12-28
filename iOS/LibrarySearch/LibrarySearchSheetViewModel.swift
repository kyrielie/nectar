//
//  LibrarySearchSheetViewModel.swift
//  NetNewsWire
//
//  ViewModel for LibrarySearchSheetView, owning search filter state, word-count
//  range parsing, facet/language loading, tag cycling, and saved-search assembly.
//

import Foundation
import Account
import ArticlesDatabase
import AO3Kit

@MainActor
final class LibrarySearchSheetViewModel: ObservableObject {

	static let canonicalCategories: [TagSuggestion] = [
		"F/F", "F/M", "Gen", "M/M", "Multi", "Other"
	].map { TagSuggestion(name: $0, category: .category, articleCount: 0) }

	@Published var state: LibrarySearchState
	@Published var wordsFromText: String
	@Published var wordsToText: String
	@Published private(set) var availableLanguages = [String]()
	@Published private(set) var availableRatings = [TagSuggestion]()
	@Published private(set) var availableWarnings = [TagSuggestion]()
	@Published var showingSavePrompt = false
	@Published var saveName: String
	@Published var isFTSEnabled: Bool
	@Published var expandedCategories = Set<ArticleTagCategory>()

	let editingSavedSearch: SavedSearch?

	private let fetchTagSuggestions: @MainActor (ArticleTagCategory, String, Int) async -> [TagSuggestion]
	private let fetchAvailableLanguages: @MainActor (Bool) async -> [String]
	private let saveIncludeOrphanedPreference: (Bool) -> Void

	init(
		initialState: LibrarySearchState = LibrarySearchState(),
		editingSavedSearch: SavedSearch? = nil,
		defaultIncludeOrphanedWorks: Bool? = nil,
		isFTSEnabled: Bool = FullTextSearchPreference.isEnabled,
		fetchTagSuggestions: @escaping @MainActor (ArticleTagCategory, String, Int) async -> [TagSuggestion] = { category, prefix, limit in
			await AccountManager.shared.fetchTagSuggestionsAsync(category: category, prefix: prefix, limit: limit)
		},
		fetchAvailableLanguages: @escaping @MainActor (Bool) async -> [String] = { includeOrphaned in
			await AccountManager.shared.fetchAvailableLanguagesAsync(includeOrphanedWorks: includeOrphaned)
		},
		saveIncludeOrphanedPreference: @escaping (Bool) -> Void = { newValue in
			AppDefaults.shared.includeOrphanedWorksInSearch = newValue
		}
	) {
		var resolvedState = editingSavedSearch?.state ?? initialState
		if editingSavedSearch == nil && !initialState.hasActiveFilters && initialState.query.isEmpty {
			resolvedState.includeOrphanedWorks = defaultIncludeOrphanedWorks ?? AppDefaults.shared.includeOrphanedWorksInSearch
		}
		self.state = resolvedState
		self.wordsFromText = resolvedState.wordsFrom.map(String.init) ?? ""
		self.wordsToText = resolvedState.wordsTo.map(String.init) ?? ""
		self.saveName = editingSavedSearch?.name ?? resolvedState.query
		self.editingSavedSearch = editingSavedSearch
		self.isFTSEnabled = isFTSEnabled
		self.fetchTagSuggestions = fetchTagSuggestions
		self.fetchAvailableLanguages = fetchAvailableLanguages
		self.saveIncludeOrphanedPreference = saveIncludeOrphanedPreference
	}

	var scopedFandoms: Set<String> {
		state.includedTags[.fandom] ?? []
	}

	var displayedSort: LibrarySearchSort {
		get { (!isFTSEnabled && state.sort == .relevance) ? .dateModified : state.sort }
		set { state.sort = newValue }
	}

	func loadInitialFacets() async {
		async let ratings = fetchTagSuggestions(.rating, "", 20)
		async let warnings = fetchTagSuggestions(.warning, "", 20)
		availableRatings = await ratings
		availableWarnings = await warnings
	}

	func loadAvailableLanguages() async {
		availableLanguages = await fetchAvailableLanguages(state.includeOrphanedWorks)
	}

	func syncWordsFrom(_ newValue: String) {
		state.wordsFrom = Int(newValue.trimmingCharacters(in: .whitespaces))
	}

	func syncWordsTo(_ newValue: String) {
		state.wordsTo = Int(newValue.trimmingCharacters(in: .whitespaces))
	}

	func persistIncludeOrphanedWorks(_ newValue: Bool) {
		saveIncludeOrphanedPreference(newValue)
	}

	func resetFilters() {
		state.resetFilters()
		wordsFromText = ""
		wordsToText = ""
	}

	func tagState(for name: String, category: ArticleTagCategory) -> LibraryTagSelectionState {
		if state.includedTags[category]?.contains(name) == true { return .included }
		if state.excludedTags[category]?.contains(name) == true { return .excluded }
		return .clear
	}

	func cycleTag(_ name: String, category: ArticleTagCategory) {
		switch tagState(for: name, category: category).next {
		case .included:
			state.includeTag(name, category: category)
		case .excluded:
			state.excludeTag(name, category: category)
		case .clear:
			state.removeTag(name, category: category)
		}
	}

	func toggleExpanded(category: ArticleTagCategory) {
		if expandedCategories.contains(category) {
			expandedCategories.remove(category)
		} else {
			expandedCategories.insert(category)
		}
	}

	func prepareSavePrompt() {
		if saveName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			saveName = defaultSavedSearchName()
		}
		showingSavePrompt = true
	}

	func buildSavedSearch(now: Date = Date()) -> SavedSearch {
		let trimmed = saveName.trimmingCharacters(in: .whitespacesAndNewlines)
		let finalName = trimmed.isEmpty ? defaultSavedSearchName() : trimmed
		return SavedSearch(
			id: editingSavedSearch?.id ?? UUID(),
			name: finalName,
			state: state,
			createdAt: editingSavedSearch?.createdAt ?? now,
			updatedAt: now
		)
	}

	func defaultSavedSearchName() -> String {
		let trimmedQuery = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmedQuery.isEmpty {
			return trimmedQuery
		}
		if let firstFandom = state.includedTags[.fandom]?.sorted().first {
			return firstFandom
		}
		if let firstShip = state.includedTags[.relationship]?.sorted().first {
			return firstShip
		}
		return "Saved Search"
	}

	nonisolated static func summaryText(includeCount: Int, excludeCount: Int) -> String {
		var parts = [String]()
		if includeCount > 0 { parts.append("\(includeCount) included") }
		if excludeCount > 0 { parts.append("\(excludeCount) excluded") }
		return parts.joined(separator: " · ")
	}
}
