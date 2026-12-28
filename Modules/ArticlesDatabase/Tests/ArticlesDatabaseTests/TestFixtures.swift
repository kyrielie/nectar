//
//  TestFixtures.swift
//  ArticlesDatabaseTests
//
//  Phase 0.2: a real in-memory ArticlesDatabase per test (SQLite's ":memory:"
//  path, same pattern RSDatabaseTests uses for FMDatabase directly), plus a
//  ParsedItem builder that fills in every required field with an inert
//  default so each test only has to specify what it's actually exercising.
//

import Foundation
import Testing
import RSParser
import Articles
@testable import ArticlesDatabase

@MainActor
enum TestFixtures {

	static func makeDatabase(accountID: String = "test-account") -> ArticlesDatabase {
		ArticlesDatabase(databaseFilePath: ":memory:", accountID: accountID)
	}

	/// `uniqueID` and `feedURL` default to caller-supplied values because
	/// `ParsedItem.articleID` (and therefore `Article.articleID`) is derived
	/// from `Article.calculatedArticleID(feedID: feedURL, uniqueID:)` -- two
	/// items that are meant to be "the same article" across two different
	/// test calls must share both, and two items meant to be siblings on
	/// different feeds must differ on `feedURL` even while sharing whatever
	/// makes their `bookKey`s equal.
	static func makeParsedItem(
		uniqueID: String,
		feedURL: String,
		title: String? = "Test Title",
		contentHTML: String? = "<p>content</p>",
		summary: String? = nil,
		isAmbrosiaItem: Bool = true,
		wordCount: Int? = nil,
		fandoms: [String]? = nil,
		relationships: [String]? = nil,
		ao3WorkID: String? = nil,
		isAnthology: Bool? = nil,
		ao3SeriesID: String? = nil,
		seriesName: String? = nil,
		datePublished: Date? = nil,
		dateModified: Date? = nil,
		isRestricted: Bool? = nil,
		language: String? = nil,
		ao3Language: String? = nil,
		collections: [ParsedCollectionEntry]? = nil,
		chapterCurrent: Int? = nil,
		chapterTotal: Int? = nil,
		isComplete: Bool? = nil,
		tags: Set<String>? = nil
	) -> ParsedItem {
		ParsedItem(
			syncServiceID: nil,
			uniqueID: uniqueID,
			feedURL: feedURL,
			url: nil,
			externalURL: nil,
			title: title,
			language: language,
			contentHTML: contentHTML,
			contentText: nil,
			markdown: nil,
			summary: summary,
			imageURL: nil,
			bannerImageURL: nil,
			datePublished: datePublished,
			dateModified: dateModified,
			authors: nil,
			tags: tags,
			attachments: nil,
			isAmbrosiaItem: isAmbrosiaItem,
			wordCount: wordCount,
			chapterCurrent: chapterCurrent,
			chapterTotal: chapterTotal,
			isComplete: isComplete,
			fandoms: fandoms,
			relationships: relationships,
			isRestricted: isRestricted,
			ao3Language: ao3Language,
			collections: collections,
			ao3WorkID: ao3WorkID,
			isAnthology: isAnthology,
			ao3SeriesID: ao3SeriesID,
			seriesName: seriesName
		)
	}

	static func workID(
		feedID: String,
		uniqueID: String,
		ao3WorkID: String? = nil,
		bookKey: String? = nil,
		isAmbrosiaItem: Bool = true
	) -> String {
		WorkIdentity.workID(
			feedID: feedID,
			uniqueID: uniqueID,
			ao3WorkID: ao3WorkID,
			bookKey: bookKey,
			isAmbrosiaItem: isAmbrosiaItem
		)
	}

	static func waitForIndexing(_ db: ArticlesDatabase, workID: String) async throws {
		for _ in 0..<50 {
			nonisolated(unsafe) var isIndexed = false
			nonisolated(unsafe) var queryFailed = false
			db.queue.runInDatabaseSync { database in
				guard let resultSet = database.executeQuery("SELECT searchRowID FROM works WHERE workID = ?;", withArgumentsIn: [workID]) else {
					queryFailed = true
					return
				}
				defer { resultSet.close() }
				if resultSet.next() {
					isIndexed = !resultSet.columnIsNull("searchRowID")
				}
			}
			try #require(!queryFailed, "searchRowID query against works failed")
			if isIndexed {
				return
			}
			await Task.yield()
		}
		Issue.record("works.searchRowID was never populated for \(workID)")
	}
}
