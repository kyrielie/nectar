//
//  AmbrosiaSearchPortsTests.swift
//  ArticlesDatabaseTests
//

import XCTest
@testable import ArticlesDatabase

final class AmbrosiaSearchPortsTests: XCTestCase {

	func testTypoDistanceTranspositionAndAdaptiveCap() {
		XCTAssertEqual(TypoDistance.maxDistance(forQueryLength: 3), 0)
		XCTAssertEqual(TypoDistance.maxDistance(forQueryLength: 5), 1)
		XCTAssertEqual(TypoDistance.maxDistance(forQueryLength: 8), 2)
		XCTAssertEqual(TypoDistance.distance("slowbrun", "slowburn", maxDistance: 2), 1)
		XCTAssertEqual(TypoDistance.prefixDistance(query: "enemise", candidate: "enemies", maxDistance: 2), 1)
	}

	func testTagVariantKeyCanonicalization() {
		XCTAssertEqual(TagVariantKey.key(for: "Pokémon"), TagVariantKey.key(for: "Pokemon"))
		XCTAssertEqual(TagVariantKey.key(for: "Crowley (Good Omens)"), TagVariantKey.key(for: "Crowley"))
		XCTAssertEqual(
			TagVariantKey.key(for: "Tony Stark/Steve Rogers"),
			TagVariantKey.key(for: "Steve Rogers/Tony Stark")
		)
		XCTAssertEqual(
			TagVariantKey.key(for: "Y/N/Steve Rogers"),
			TagVariantKey.key(for: "Steve Rogers/Reader")
		)
		XCTAssertEqual(
			TagVariantKey.key(for: "Implied Steve Rogers/Tony Stark - Relationship"),
			TagVariantKey.key(for: "Steve Rogers/Tony Stark")
		)
	}

	func testTagSuggestionScorerShipOrderAndTypoTolerance() {
		let candidates = [
			TagSuggestion(name: "Steve Rogers/Tony Stark", category: .relationship, articleCount: 412),
			TagSuggestion(name: "Tony Stark & Peter Parker", category: .relationship, articleCount: 298),
			TagSuggestion(name: "Slow Burn", category: .freeform, articleCount: 520),
			TagSuggestion(name: "Hurt/Comfort", category: .freeform, articleCount: 615)
		]

		let shipMatches = TagSuggestionScorer.rank(candidates: candidates, query: "tony/steve", limit: 5)
		XCTAssertEqual(shipMatches.first?.name, "Steve Rogers/Tony Stark")

		let typoMatches = TagSuggestionScorer.rank(candidates: candidates, query: "slowbrun", limit: 5)
		XCTAssertEqual(typoMatches.first?.name, "Slow Burn")
	}

	func testLibrarySearchStateDefaultsPrimaryTagsAndBackwardDecoding() throws {
		var state = LibrarySearchState()
		XCTAssertTrue(state.includeOrphanedWorks)
		XCTAssertEqual(state.relationshipCount, .any)
		XCTAssertNil(state.primaryRelationship)

		state.setPrimaryTag("Steve Rogers/Tony Stark", category: .relationship)
		XCTAssertTrue(state.isPrimaryTag("Steve Rogers/Tony Stark", category: .relationship))
		XCTAssertTrue(state.includedTags[.relationship]?.contains("Steve Rogers/Tony Stark") == true)

		// Setting a second primary replaces the first (single 1st-listed relationship per work)
		state.setPrimaryTag("Bucky Barnes/Steve Rogers", category: .relationship)
		XCTAssertFalse(state.isPrimaryTag("Steve Rogers/Tony Stark", category: .relationship))
		XCTAssertTrue(state.isPrimaryTag("Bucky Barnes/Steve Rogers", category: .relationship))

		// Backward-compatible decoding of legacy saved search JSON without new fields
		let legacyJSON = #"{"query":"test","includedTags":[],"excludedTags":[],"completion":"any","crossover":"any","sort":"dateModified"}"#
		let decoded = try JSONDecoder().decode(LibrarySearchState.self, from: Data(legacyJSON.utf8))
		XCTAssertEqual(decoded.relationshipCount, .any)
		XCTAssertNil(decoded.primaryRelationship)
		XCTAssertNil(decoded.primaryCharacter)
		XCTAssertTrue(decoded.includeOrphanedWorks)
	}
}
