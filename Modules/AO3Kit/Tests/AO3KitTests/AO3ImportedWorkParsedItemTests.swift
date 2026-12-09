//
//  AO3ImportedWorkParsedItemTests.swift
//  AO3KitTests
//
//  Unit tests for AO3ImportedWorkParsedItem.build: metadata override precedence,
//  carry-forward from an existing Article, tri-state collections semantics,
//  fallbackTitle precedence, and the never-store-contentHTML invariant.
//

import Foundation
import Testing
import Articles
import RSParser
import AO3Kit

@Suite struct AO3ImportedWorkParsedItemTests {

	private static let publishedDate = Date(timeIntervalSince1970: 1_700_000_000)
	private static let modifiedDate = Date(timeIntervalSince1970: 1_700_100_000)
	private static let newerPublishedDate = Date(timeIntervalSince1970: 1_700_200_000)
	private static let newerModifiedDate = Date(timeIntervalSince1970: 1_700_300_000)

	private func makeExistingArticle(title: String? = "Existing Title", isAmbrosiaItem: Bool = true) -> Article {
		let status = ArticleStatus(articleID: "art-1", read: false, starred: false, dateArrived: Self.publishedDate)
		let existingAuthor = Author(authorID: nil, name: "existing_author", url: "https://archiveofourown.org/users/existing_author", avatarURL: nil, emailAddress: nil)
		return Article(
			accountID: "acct-1",
			articleID: "art-1",
			feedID: "feed-1",
			uniqueID: "ao3-work-12345",
			title: title,
			contentHTML: "<p>Existing cached chapter text</p>",
			contentText: "Existing cached chapter text",
			markdown: nil,
			url: "https://archiveofourown.org/works/12345",
			externalURL: "https://archiveofourown.org/works/12345",
			summary: "Existing summary",
			imageURL: nil,
			datePublished: Self.publishedDate,
			dateModified: Self.modifiedDate,
			authors: Set([existingAuthor].compactMap { $0 }),
			wordCount: 5000,
			chapterCurrent: 2,
			chapterTotal: 4,
			isComplete: false,
			fandoms: ["Old Fandom"],
			relationships: ["A/B"],
			characters: ["Char A"],
			ratings: ["Teen And Up Audiences"],
			warnings: ["No Archive Warnings Apply"],
			categories: ["Gen"],
			additionalTags: ["Existing Tag"],
			series: [ArticleSeriesEntry(name: "Old Series", index: 1, ao3ID: "101", previousWorkURL: nil, nextWorkURL: nil)],
			commentCount: 10,
			kudosCount: 20,
			bookmarkCount: 5,
			hitCount: 100,
			isRestricted: false,
			language: "English",
			collections: [ArticleCollectionEntry(name: "Old Collection", slug: "old_coll")],
			isAmbrosiaItem: isAmbrosiaItem,
			status: status
		)
	}

	@Test func metadataOverridesExistingArticleFieldsAndNeverStoresContentHTML() {
		let existing = makeExistingArticle(isAmbrosiaItem: true)
		let newAuthor = ParsedAuthor(name: "fresh_author", url: "https://archiveofourown.org/users/fresh_author", avatarURL: nil, emailAddress: nil)
		let newSeries = AO3SeriesSpanResult(
			entry: ParsedSeriesEntry(name: "Fresh Series", index: 2, ao3ID: "202", previousWorkURL: "https://archiveofourown.org/works/111", nextWorkURL: nil),
			href: "/series/202",
			prefix: "Part 2 of "
		)
		let metadata = AO3LightweightMetadata(
			title: "Fresh Title",
			authors: Set([newAuthor]),
			summary: "Fresh summary",
			datePublished: Self.newerPublishedDate,
			dateModified: Self.newerModifiedDate,
			fandoms: ["New Fandom"],
			relationships: ["C/D"],
			characters: ["Char C"],
			ratings: ["Mature"],
			warnings: ["Creator Chose Not To Use Archive Warnings"],
			categories: ["M/M"],
			additionalTags: ["Slow Burn", "Fluff"],
			language: "French",
			collections: [ParsedCollectionEntry(name: "New Collection", slug: "new_coll")],
			chapterCurrent: 4,
			chapterTotal: 4,
			isComplete: true,
			commentCount: 40,
			kudosCount: 80,
			bookmarkCount: 15,
			hitCount: 500,
			wordCount: 12000,
			isRestricted: true,
			seriesEntries: [newSeries]
		)

		let item = AO3ImportedWorkParsedItem.build(
			workID: "12345",
			metadata: metadata,
			existing: existing,
			syncServiceID: "sync-1",
			uniqueID: "ao3-work-12345",
			feedURL: "ao3-imports://shelf",
			url: "https://archiveofourown.org/works/12345",
			externalURL: "https://archiveofourown.org/works/12345",
			fallbackTitle: "Fallback Title"
		)

		#expect(item.title == "Fresh Title")
		#expect(item.contentHTML == nil)
		#expect(item.contentText == nil)
		#expect(item.markdown == nil)
		#expect(item.summary == "Fresh summary")
		#expect(item.datePublished == Self.newerPublishedDate)
		#expect(item.dateModified == Self.newerModifiedDate)
		#expect(item.authors == Set([newAuthor]))
		#expect(item.tags == Set(["Slow Burn", "Fluff"]))
		#expect(item.isAmbrosiaItem == true)
		#expect(item.wordCount == 12000)
		#expect(item.chapterCurrent == 4)
		#expect(item.chapterTotal == 4)
		#expect(item.isComplete == true)
		#expect(item.fandoms == ["New Fandom"])
		#expect(item.relationships == ["C/D"])
		#expect(item.characters == ["Char C"])
		#expect(item.ratings == ["Mature"])
		#expect(item.warnings == ["Creator Chose Not To Use Archive Warnings"])
		#expect(item.categories == ["M/M"])
		#expect(item.series == [newSeries.entry])
		#expect(item.commentCount == 40)
		#expect(item.kudosCount == 80)
		#expect(item.bookmarkCount == 15)
		#expect(item.hitCount == 500)
		#expect(item.isRestricted == true)
		#expect(item.ao3Language == "French")
		#expect(item.collections == [ParsedCollectionEntry(name: "New Collection", slug: "new_coll")])
		#expect(item.lastPrefaceFetchDate != nil)
		#expect(item.ao3WorkID == "12345")
		#expect(item.ao3SeriesID == nil)
		#expect(item.isAnthology == nil)
	}

	@Test func emptyMetadataFallsBackToExistingArticleFields() {
		let existing = makeExistingArticle(isAmbrosiaItem: true)
		let emptyMetadata = AO3LightweightMetadata()

		let item = AO3ImportedWorkParsedItem.build(
			workID: "12345",
			metadata: emptyMetadata,
			existing: existing,
			syncServiceID: nil,
			uniqueID: "ao3-work-12345",
			feedURL: "ao3-imports://shelf",
			url: "https://archiveofourown.org/works/12345",
			externalURL: nil,
			fallbackTitle: "Fallback Title"
		)

		#expect(item.title == "Existing Title")
		#expect(item.contentHTML == nil)
		#expect(item.summary == "Existing summary")
		#expect(item.datePublished == Self.publishedDate)
		#expect(item.dateModified == Self.modifiedDate)
		#expect(item.authors?.map(\.name) == ["existing_author"])
		#expect(item.tags == Set(["Existing Tag"]))
		#expect(item.isAmbrosiaItem == true)
		#expect(item.wordCount == 5000)
		#expect(item.chapterCurrent == 2)
		#expect(item.chapterTotal == 4)
		#expect(item.isComplete == false)
		#expect(item.fandoms == ["Old Fandom"])
		#expect(item.relationships == ["A/B"])
		#expect(item.characters == ["Char A"])
		#expect(item.ratings == ["Teen And Up Audiences"])
		#expect(item.warnings == ["No Archive Warnings Apply"])
		#expect(item.categories == ["Gen"])
		#expect(item.series == [ParsedSeriesEntry(name: "Old Series", index: 1, ao3ID: "101", previousWorkURL: nil, nextWorkURL: nil)])
		#expect(item.commentCount == 10)
		#expect(item.kudosCount == 20)
		#expect(item.bookmarkCount == 5)
		#expect(item.hitCount == 100)
		#expect(item.isRestricted == false)
		#expect(item.ao3Language == "English")
		#expect(item.collections == [ParsedCollectionEntry(name: "Old Collection", slug: "old_coll")])
	}

	@Test func fallbackTitleUsedOnlyWhenBothMetadataAndExistingLackTitle() {
		let existingWithoutTitle = makeExistingArticle(title: nil, isAmbrosiaItem: false)
		let itemWithExistingNil = AO3ImportedWorkParsedItem.build(
			workID: "12345",
			metadata: AO3LightweightMetadata(),
			existing: existingWithoutTitle,
			syncServiceID: nil,
			uniqueID: "ao3-work-12345",
			feedURL: "ao3-imports://shelf",
			url: "https://archiveofourown.org/works/12345",
			externalURL: nil,
			fallbackTitle: "AO3 Work #12345"
		)
		#expect(itemWithExistingNil.title == "AO3 Work #12345")
		#expect(itemWithExistingNil.isAmbrosiaItem == false)

		let itemWithoutExisting = AO3ImportedWorkParsedItem.build(
			workID: "12345",
			metadata: AO3LightweightMetadata(),
			existing: nil,
			syncServiceID: nil,
			uniqueID: "ao3-work-12345",
			feedURL: "ao3-imports://shelf",
			url: "https://archiveofourown.org/works/12345",
			externalURL: nil,
			fallbackTitle: "AO3 Work #12345"
		)
		#expect(itemWithoutExisting.title == "AO3 Work #12345")
		#expect(itemWithoutExisting.authors == nil)
		#expect(itemWithoutExisting.tags == nil)
		#expect(itemWithoutExisting.series == nil)
		#expect(itemWithoutExisting.collections == nil)
		#expect(itemWithoutExisting.isAmbrosiaItem == false)
	}

	@Test func explicitEmptyCollectionsOverridesExistingCollections() {
		let existing = makeExistingArticle()
		let metadata = AO3LightweightMetadata(collections: [])

		let item = AO3ImportedWorkParsedItem.build(
			workID: "12345",
			metadata: metadata,
			existing: existing,
			syncServiceID: nil,
			uniqueID: "ao3-work-12345",
			feedURL: "ao3-imports://shelf",
			url: "https://archiveofourown.org/works/12345",
			externalURL: nil
		)

		#expect(item.collections == [])
	}
}
