//
//  ArticlesWithResultSetIdentityColumnTests.swift
//  ArticlesDatabaseTests
//
//  Regression coverage for ArticlesTable.articlesWithResultSet reading the
//  row identity. Under Schema v6 the `works.*` selects expose `workID`, not
//  `articleID`; the reader used to require `articleID` and hit
//  assertionFailure("Expected articleID.") on the first row of any
//  real-database fetch (a crash in Debug, silently dropped rows in Release).
//

import Testing
import Foundation
import RSParser
import Articles
@testable import ArticlesDatabase

@Suite("ArticlesTable.articlesWithResultSet identity column")
@MainActor
struct ArticlesWithResultSetIdentityColumnTests {

	private func insertOne() async -> (ArticlesDatabase, String) {
		let db = TestFixtures.makeDatabase()
		let item = TestFixtures.makeParsedItem(uniqueID: "u1", feedURL: "https://example.com/feed", title: "Identity Row")
		_ = await db.updateAsync(parsedItems: [item], feedID: "feed-1", deleteOlder: false)
		return (db, Article.calculatedArticleID(feedID: "feed-1", uniqueID: "u1"))
	}

	// `select works.*, workState.*, ... as feedID` (fetchArticlesWithWhereClause).
	@Test("fetch by articleIDs produces the article from a works.* row")
	func fetchByArticleIDsUsesWorksStarRow() async throws {
		let (db, articleID) = await insertOne()
		let articles = await db.fetchArticlesAsync(articleIDs: [articleID])
		let article = try #require(articles.first)
		#expect(articles.count == 1)
		#expect(article.articleID == articleID)
		#expect(article.title == "Identity Row")
	}

	// `select works.*, workState.*, shelfMemberships.feedID ...` (fetchArticlesForFeedID).
	@Test("fetch by feedID produces the article from a works.* row joined to shelfMemberships")
	func fetchByFeedIDUsesShelfMembershipRow() async throws {
		let (db, articleID) = await insertOne()
		let articles = await db.fetchArticlesAsync(feedID: "feed-1")
		let article = try #require(articles.first)
		#expect(articles.count == 1)
		#expect(article.articleID == articleID)
	}
}
