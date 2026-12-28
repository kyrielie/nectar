//
//  LibrarySearchTests.swift
//  ArticlesDatabaseTests
//

import Testing
import Foundation
import RSParser
import Articles
@testable import ArticlesDatabase

@Suite("Normalized tags and LibrarySearchState queries")
@MainActor
struct LibrarySearchTests {

	private static let feedID = "feed-library-search"
	private static let feedURL = "https://archiveofourown.org/tags/test/works"

	@Test("indexes normalized tags and filters metadata-only and hybrid FTS queries")
	func filtersByTagsCompletionCrossoverWordCountAndFTS() async throws {
		let db = TestFixtures.makeDatabase()

		let matchingWork = ParsedItem(
			syncServiceID: "work-1",
			uniqueID: "work-1",
			feedURL: Self.feedURL,
			url: "https://archiveofourown.org/works/101",
			externalURL: nil,
			title: "Starlight Protocol",
			language: "English",
			contentHTML: "<p>They met beside the observatory lantern at midnight.</p>",
			contentText: nil,
			markdown: nil,
			summary: "Summary 1",
			imageURL: nil,
			bannerImageURL: nil,
			datePublished: Date(timeIntervalSince1970: 1_700_000_000),
			dateModified: Date(timeIntervalSince1970: 1_700_001_000),
			authors: [ParsedAuthor(name: "AuthorA", url: nil, avatarURL: nil, emailAddress: nil)],
			tags: ["Slow Burn", "Observatory"],
			attachments: nil,
			wordCount: 15_000,
			chapterCurrent: 5,
			chapterTotal: 5,
			isComplete: true,
			fandoms: ["Fandom Alpha", "Fandom Beta"],
			relationships: ["Ship X"],
			characters: ["Char One"],
			ratings: ["Teen And Up Audiences"],
			warnings: ["No Archive Warnings Apply"],
			categories: ["Gen"],
			kudosCount: 120,
			ao3Language: "English"
		)

		let excludedWork = ParsedItem(
			syncServiceID: "work-2",
			uniqueID: "work-2",
			feedURL: Self.feedURL,
			url: "https://archiveofourown.org/works/102",
			externalURL: nil,
			title: "Harbor Watch",
			language: "English",
			contentHTML: "<p>Another observatory lantern story.</p>",
			contentText: nil,
			markdown: nil,
			summary: "Summary 2",
			imageURL: nil,
			bannerImageURL: nil,
			datePublished: Date(timeIntervalSince1970: 1_700_000_000),
			dateModified: Date(timeIntervalSince1970: 1_700_002_000),
			authors: [ParsedAuthor(name: "AuthorB", url: nil, avatarURL: nil, emailAddress: nil)],
			tags: ["Angst"],
			attachments: nil,
			wordCount: 4_000,
			chapterCurrent: 2,
			chapterTotal: nil,
			isComplete: false,
			fandoms: ["Fandom Alpha"],
			relationships: ["Ship X"],
			characters: ["Char One"],
			ratings: ["Explicit"],
			warnings: ["Major Character Death"],
			categories: ["Gen"],
			kudosCount: 300,
			ao3Language: "English"
		)

		_ = await db.updateAsync(parsedItems: [matchingWork, excludedWork], feedID: Self.feedID, deleteOlder: false)

		// Metadata-only filter (empty query): include Ship X, exclude Major Character Death, crossover only, complete only, >= 10k words.
		var metadataState = LibrarySearchState()
		metadataState.includeTag("Ship X", category: .relationship)
		metadataState.excludeTag("Major Character Death", category: .warning)
		metadataState.completion = .completeOnly
		metadataState.crossover = .crossoverOnly
		metadataState.wordsFrom = 10_000
		metadataState.language = "english"

		let metadataMatches = await db.fetchArticleSearchMatchesAsync(for: metadataState, feedIDs: [Self.feedID])
		#expect(metadataMatches.map(\.article.uniqueID) == ["work-1"])
		#expect(metadataMatches.first?.snippet == nil)

		// Hybrid FTS + tag filter: query "lantern" + include AuthorA.
		var hybridState = LibrarySearchState(query: "lantern")
		hybridState.includeTag("AuthorA", category: .author)
		let hybridMatches = await db.fetchArticleSearchMatchesAsync(for: hybridState, feedIDs: [Self.feedID])
		#expect(hybridMatches.map(\.article.uniqueID) == ["work-1"])
		let snippet = try #require(hybridMatches.first?.snippet)
		#expect(snippet.contains(ArticleSearchMatch.matchStartDelimiter))

		// Tag suggestions prefix query.
		let fandomSuggestions = await db.fetchTagSuggestionsAsync(category: .fandom, prefix: "Fandom", feedIDs: [Self.feedID])
		#expect(fandomSuggestions.first?.name == "Fandom Alpha")
		#expect(fandomSuggestions.first?.articleCount == 2)

		// Scoped tag suggestions should only include tags co-occurring with the selected fandom.
		let scopedCharacterSuggestions = await db.fetchTagSuggestionsAsync(
			category: .character,
			prefix: "",
			feedIDs: [Self.feedID],
			scopedFandoms: ["Fandom Alpha"]
		)
		#expect(scopedCharacterSuggestions.allSatisfy { $0.category == .character && $0.articleCount > 0 })
		let emptyScopeSuggestions = await db.fetchTagSuggestionsAsync(
			category: .character,
			prefix: "",
			feedIDs: [Self.feedID],
			scopedFandoms: ["Nonexistent Fandom"]
		)
		#expect(emptyScopeSuggestions.isEmpty)

		let languages = await db.fetchAvailableLanguagesAsync(feedIDs: [Self.feedID])
		#expect(languages == ["English"])

		// Multiple included tags in the same category OR-combine (e.g. multiple ratings), while different categories AND-combine.
		var multiRatingState = LibrarySearchState()
		multiRatingState.includeTag("Teen And Up Audiences", category: .rating)
		multiRatingState.includeTag("Explicit", category: .rating)
		let multiRatingMatches = await db.fetchArticleSearchMatchesAsync(for: multiRatingState, feedIDs: [Self.feedID])
		#expect(Set(multiRatingMatches.map(\.article.uniqueID)) == ["work-1", "work-2"])

		var multiRatingPlusCategory = multiRatingState
		multiRatingPlusCategory.includeTag("No Archive Warnings Apply", category: .warning)
		let filteredMatches = await db.fetchArticleSearchMatchesAsync(for: multiRatingPlusCategory, feedIDs: [Self.feedID])
		#expect(filteredMatches.map(\.article.uniqueID) == ["work-1"])
	}

	@Test("orphan-only Library Search and languages work when feedIDs is empty and includeOrphanedWorks is true")
	func orphanOnlySearchAndLanguagesWithEmptyFeedIDs() async throws {
		let db = TestFixtures.makeDatabase()
		let orphanItem = TestFixtures.makeParsedItem(
			uniqueID: "orphan-work-1",
			feedURL: "https://archiveofourown.org/works/9901",
			title: "Orphaned Constellation",
			contentHTML: "<p>Distinctive orphan body text</p>",
			summary: "A quiet orphan work",
			language: "Spanish"
		)
		_ = await db.updateAsync(parsedItems: [orphanItem], feedID: Self.feedID, deleteOlder: false)
		let workID = TestFixtures.workID(feedID: Self.feedID, uniqueID: "orphan-work-1")
		await db.updateAO3Metadata(AO3MetadataUpdate(language: "Spanish"), forWorkID: workID)
		await db.removeMembership(workID: workID, fromFeedID: Self.feedID)

		db.articlesTable.indexUnindexedArticles()
		try await TestFixtures.waitForIndexing(db, workID: workID)

		var state = LibrarySearchState()
		state.query = "Constellation"
		state.includeOrphanedWorks = true

		let orphanMatches = await db.fetchArticleSearchMatchesAsync(for: state, feedIDs: [])
		#expect(orphanMatches.map(\.article.articleID) == [workID])

		state.includeOrphanedWorks = false
		let excludedMatches = await db.fetchArticleSearchMatchesAsync(for: state, feedIDs: [])
		#expect(excludedMatches.isEmpty)

		let orphanLanguages = await db.fetchAvailableLanguagesAsync(feedIDs: [], includeOrphanedWorks: true)
		#expect(orphanLanguages == ["Spanish"])

		let noOrphanLanguages = await db.fetchAvailableLanguagesAsync(feedIDs: [], includeOrphanedWorks: false)
		#expect(noOrphanLanguages.isEmpty)
	}

	@Test("fetchTagSuggestionsAsync supports mostCommon, leastCommon, and alphabetical ordering")
	func tagSuggestionsSortOrders() async throws {
		let db = TestFixtures.makeDatabase()
		let items = [
			TestFixtures.makeParsedItem(
				uniqueID: "sort-1",
				feedURL: "https://archiveofourown.org/works/8101",
				title: "Sort Work 1",
				contentHTML: "<p>Body 1</p>",
				tags: Set(["Zebra Trope", "Alpha Trope"])
			),
			TestFixtures.makeParsedItem(
				uniqueID: "sort-2",
				feedURL: "https://archiveofourown.org/works/8102",
				title: "Sort Work 2",
				contentHTML: "<p>Body 2</p>",
				tags: Set(["Zebra Trope", "Middle Trope"])
			),
			TestFixtures.makeParsedItem(
				uniqueID: "sort-3",
				feedURL: "https://archiveofourown.org/works/8103",
				title: "Sort Work 3",
				contentHTML: "<p>Body 3</p>",
				tags: Set(["Zebra Trope", "Middle Trope"])
			)
		]
		_ = await db.updateAsync(parsedItems: Set(items), feedID: Self.feedID, deleteOlder: false)
		db.articlesTable.indexUnindexedArticles()
		try await TestFixtures.waitForIndexing(db, workID: TestFixtures.workID(feedID: Self.feedID, uniqueID: "sort-3"))

		let mostCommon = await db.fetchTagSuggestionsAsync(
			category: .freeform,
			prefix: "",
			limit: 10,
			feedIDs: [Self.feedID],
			sortOrder: .mostCommon
		)
		#expect(mostCommon.map(\.name) == ["Zebra Trope", "Middle Trope", "Alpha Trope"])

		let leastCommon = await db.fetchTagSuggestionsAsync(
			category: .freeform,
			prefix: "",
			limit: 10,
			feedIDs: [Self.feedID],
			sortOrder: .leastCommon
		)
		#expect(leastCommon.map(\.name) == ["Alpha Trope", "Middle Trope", "Zebra Trope"])

		let alphabetical = await db.fetchTagSuggestionsAsync(
			category: .freeform,
			prefix: "",
			limit: 10,
			feedIDs: [Self.feedID],
			sortOrder: .alphabetical
		)
		#expect(alphabetical.map(\.name) == ["Alpha Trope", "Middle Trope", "Zebra Trope"])
	}

	@Test("fetchArticleSearchMatchesAsync supports dateAdded sort using shelfMemberships.dateAdded")
	func sortByDateAddedOrdersByShelfMembershipDateAdded() async throws {
		let db = TestFixtures.makeDatabase()
		let olderItem = TestFixtures.makeParsedItem(
			uniqueID: "added-older",
			feedURL: "https://archiveofourown.org/works/8201",
			title: "Added Older",
			contentHTML: "<p>Older arrival body</p>",
			datePublished: Date(timeIntervalSince1970: 1_750_000_000)
		)
		let newerItem = TestFixtures.makeParsedItem(
			uniqueID: "added-newer",
			feedURL: "https://archiveofourown.org/works/8202",
			title: "Added Newer",
			contentHTML: "<p>Newer arrival body</p>",
			datePublished: Date(timeIntervalSince1970: 1_700_000_000)
		)
		_ = await db.updateAsync(parsedItems: [olderItem, newerItem], feedID: Self.feedID, deleteOlder: false)

		let feedID = Self.feedID
		let olderID = TestFixtures.workID(feedID: feedID, uniqueID: "added-older")
		let newerID = TestFixtures.workID(feedID: feedID, uniqueID: "added-newer")
		db.queue.runInDatabaseSync { database in
			_ = database.executeUpdate(
				"UPDATE shelfMemberships SET dateAdded = ? WHERE feedID = ? AND workID = ?;",
				withArgumentsIn: [Date(timeIntervalSince1970: 1_710_000_000), feedID, olderID]
			)
			_ = database.executeUpdate(
				"UPDATE shelfMemberships SET dateAdded = ? WHERE feedID = ? AND workID = ?;",
				withArgumentsIn: [Date(timeIntervalSince1970: 1_720_000_000), feedID, newerID]
			)
		}

		var state = LibrarySearchState()
		state.wordsFrom = 0
		state.sort = .dateAdded
		let matches = await db.fetchArticleSearchMatchesAsync(for: state, feedIDs: [Self.feedID])
		#expect(matches.map(\.article.articleID) == [newerID, olderID])
	}

	@Test("fetchTagSuggestionsAsync unions scopedFandoms with OR to match search filter semantics")
	func fetchTagSuggestionsUnionsMultipleScopedFandoms() async {
		let db = TestFixtures.makeDatabase()
		let itemA = TestFixtures.makeParsedItem(
			uniqueID: "or-fandom-a",
			feedURL: "https://archiveofourown.org/works/9101",
			title: "Fandom A Work",
			contentHTML: "<p>Body A</p>",
			fandoms: ["Fandom One"],
			relationships: ["Ship Alpha"]
		)
		let itemB = TestFixtures.makeParsedItem(
			uniqueID: "or-fandom-b",
			feedURL: "https://archiveofourown.org/works/9102",
			title: "Fandom B Work",
			contentHTML: "<p>Body B</p>",
			fandoms: ["Fandom Two"],
			relationships: ["Ship Beta"]
		)
		_ = await db.updateAsync(parsedItems: [itemA, itemB], feedID: Self.feedID, deleteOlder: false)

		let suggestions = await db.fetchTagSuggestionsAsync(
			category: .relationship,
			prefix: "",
			feedIDs: [Self.feedID],
			scopedFandoms: ["Fandom One", "Fandom Two"]
		)
		let names = Set(suggestions.map(\.name))
		#expect(names.contains("Ship Alpha"))
		#expect(names.contains("Ship Beta"))
	}
}
