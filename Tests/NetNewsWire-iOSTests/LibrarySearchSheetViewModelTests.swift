//
//  LibrarySearchSheetViewModelTests.swift
//  NetNewsWire-iOSTests
//

import XCTest
import ArticlesDatabase
@testable import Nectar

@MainActor
final class LibrarySearchSheetViewModelTests: XCTestCase {

	func testWordCountParsingAndResetFilters() {
		let vm = LibrarySearchSheetViewModel(
			defaultIncludeOrphanedWorks: false,
			isFTSEnabled: true,
			fetchTagSuggestions: { _, _, _ in [] },
			fetchAvailableLanguages: { _ in [] },
			saveIncludeOrphanedPreference: { _ in }
		)

		vm.wordsFromText = " 5000 "
		vm.syncWordsFrom(vm.wordsFromText)
		vm.wordsToText = "25000"
		vm.syncWordsTo(vm.wordsToText)
		XCTAssertEqual(vm.state.wordsFrom, 5000)
		XCTAssertEqual(vm.state.wordsTo, 25000)

		vm.wordsFromText = "not-a-number"
		vm.syncWordsFrom(vm.wordsFromText)
		XCTAssertNil(vm.state.wordsFrom)

		vm.resetFilters()
		XCTAssertEqual(vm.wordsFromText, "")
		XCTAssertEqual(vm.wordsToText, "")
		XCTAssertNil(vm.state.wordsTo)
	}

	func testCycleTagTransitionsAndSavedSearchFallbackNames() {
		let vm = LibrarySearchSheetViewModel(
			defaultIncludeOrphanedWorks: false,
			isFTSEnabled: false,
			fetchTagSuggestions: { _, _, _ in [] },
			fetchAvailableLanguages: { _ in [] },
			saveIncludeOrphanedPreference: { _ in }
		)

		XCTAssertEqual(vm.defaultSavedSearchName(), "Saved Search")
		XCTAssertEqual(vm.tagState(for: "Fandom A", category: .fandom), .clear)

		vm.cycleTag("Fandom A", category: .fandom)
		XCTAssertEqual(vm.tagState(for: "Fandom A", category: .fandom), .included)
		XCTAssertEqual(vm.defaultSavedSearchName(), "Fandom A")

		vm.cycleTag("Fandom A", category: .fandom)
		XCTAssertEqual(vm.tagState(for: "Fandom A", category: .fandom), .excluded)
		XCTAssertEqual(vm.defaultSavedSearchName(), "Saved Search")

		vm.cycleTag("Fandom A", category: .fandom)
		XCTAssertEqual(vm.tagState(for: "Fandom A", category: .fandom), .clear)
	}

	func testDisplayedSortFallsBackWhenFTSDisabledAndLoadsFacetsAndLanguages() async {
		var capturedOrphanFlags = [Bool]()
		let vm = LibrarySearchSheetViewModel(
			defaultIncludeOrphanedWorks: false,
			isFTSEnabled: false,
			fetchTagSuggestions: { category, _, _ in
				[TagSuggestion(name: "\(category.rawValue)-1", category: category, articleCount: 4)]
			},
			fetchAvailableLanguages: { includeOrphaned in
				capturedOrphanFlags.append(includeOrphaned)
				return includeOrphaned ? ["English", "French"] : ["English"]
			},
			saveIncludeOrphanedPreference: { _ in }
		)

		vm.state.sort = .relevance
		XCTAssertEqual(vm.displayedSort, .dateModified)

		await vm.loadInitialFacets()
		XCTAssertEqual(vm.availableRatings.map(\.name), ["rating-1"])
		XCTAssertEqual(vm.availableWarnings.map(\.name), ["warning-1"])

		await vm.loadAvailableLanguages()
		XCTAssertEqual(vm.availableLanguages, ["English"])

		vm.state.includeOrphanedWorks = true
		await vm.loadAvailableLanguages()
		XCTAssertEqual(vm.availableLanguages, ["English", "French"])
		XCTAssertEqual(capturedOrphanFlags, [false, true])
	}
}
