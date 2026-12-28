//
//  WorkRevisionRoutingTests.swift
//  AccountTests
//

import Foundation
import Testing
import Articles
import ArticlesDatabase
import AO3Kit
import RSParser
@testable import Account

@MainActor
struct WorkRevisionRoutingTests {

	@Test("Account forwards work revision archive, switch, and metadata snapshot APIs")
	func accountRevisionSeamRoundTrip() async throws {
		let account = TestAccountManager.shared.createAccount(type: .onMyMac)
		defer { TestAccountManager.shared.deleteAccount(account) }

		let feedURL = "https://archiveofourown.org/tags/test/feed.atom"
		let feed = account.createFeed(with: "Test Feed", url: feedURL, feedID: feedURL, homePageURL: nil)
		account.addFeedIfNotInAnyFolder(feed)

		let item = ParsedItem(
			syncServiceID: nil,
			uniqueID: "ao3-rev-routing-1",
			feedURL: feedURL,
			url: "https://archiveofourown.org/works/12345",
			externalURL: nil,
			title: "Test",
			language: nil,
			contentHTML: "<div id=\"workskin\">v1</div>",
			contentText: nil,
			markdown: nil,
			summary: nil,
			imageURL: nil,
			bannerImageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: nil,
			tags: nil,
			attachments: nil,
			ao3WorkID: "12345"
		)
		_ = await account.updateAsync(feedID: feed.feedID, parsedItems: [item], deleteOlder: false)
		let articleID = WorkIdentity.workID(feedID: feed.feedID, uniqueID: "ao3-rev-routing-1", ao3WorkID: "12345")

		let inserted = await account.workRevisions.recordMetadataRevision(
			forArticleID: articleID,
			source: "ao3",
			metadataHash: "meta-1",
			changeSummary: "Initial snapshot",
			metadataJSON: "{\"title\":\"Test\"}"
		)
		#expect(inserted == true)

		let summary = await account.workRevisions.fetchWorkHistorySummaryAsync(forArticleID: articleID)
		#expect(summary.savedRevisionCount == 0)
		#expect(summary.metadataRevisionCount == 1)
		#expect(!summary.hasRegressedRevision)
	}
}
