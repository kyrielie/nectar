//
//  AO3ChapterFetcherRegressionFlagTests.swift
//  AccountTests
//
//  wordCountRegressionFlaggedAt lifecycle through AO3ChapterFetcher: a
//  successful non-regression fetch clears the flag; a regression fetch
//  leaves it set (the flag clears only when the pending update is
//  resolved).
//

import XCTest
import RSParser
import RSWeb
import Articles
import ArticlesDatabase
import AO3Kit
@testable import Account

final class AO3ChapterFetcherRegressionFlagTests: XCTestCase {

	private static let workID = "87955347"
	private var account: Account!
	private var feedID: String!
	private var articleID: String!

	@MainActor override func setUp() async throws {
		TestingURLProtocol.reset()
		DownloadCache.shared.removeAll()
		account = TestAccountManager.shared.createAccount(type: .onMyMac)
		_ = await account.importPastedAO3Links("https://archiveofourown.org/works/\(Self.workID)")
		let feed = try XCTUnwrap(account.existingFeed(withURL: Account.importedLinksFeedURL))
		feedID = feed.feedID
		articleID = WorkIdentity.workID(feedID: feedID, uniqueID: Self.workID, ao3WorkID: Self.workID)
	}

	@MainActor override func tearDown() async throws {
		TestingURLProtocol.reset()
		TestAccountManager.shared.deleteAccount(account)
		account = nil
	}

	private func fixtureHTML() throws -> String {
		let url = try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("ao3-work-single-chapter.html")
		return try String(contentsOf: url, encoding: .utf8)
	}

	private func item(contentHTML: String, wordCount: Int) -> ParsedItem {
		ParsedItem(syncServiceID: nil, uniqueID: Self.workID, feedURL: feedID,
		           url: "https://archiveofourown.org/works/\(Self.workID)", externalURL: nil,
		           title: "Flag Test", language: nil, contentHTML: contentHTML,
		           contentText: nil, markdown: nil, summary: nil, imageURL: nil, bannerImageURL: nil,
		           datePublished: nil, dateModified: nil, authors: nil, tags: nil, attachments: nil,
		           wordCount: wordCount, ao3WorkID: Self.workID)
	}

	/// Same as `item(contentHTML:wordCount:)` but carries the fixture's
	/// chapter (1/1) and completion metadata, so a lightweight update check
	/// against `ao3-work-single-chapter.html` finds nothing changed and
	/// takes the up-to-date branch rather than a full download.
	private func upToDateItem(contentHTML: String, wordCount: Int) -> ParsedItem {
		ParsedItem(syncServiceID: nil, uniqueID: Self.workID, feedURL: feedID,
		           url: "https://archiveofourown.org/works/\(Self.workID)", externalURL: nil,
		           title: "Flag Test", language: nil, contentHTML: contentHTML,
		           contentText: nil, markdown: nil, summary: nil, imageURL: nil, bannerImageURL: nil,
		           datePublished: nil, dateModified: nil, authors: nil, tags: nil, attachments: nil,
		           wordCount: wordCount, chapterCurrent: 1, chapterTotal: 1, isComplete: true,
		           ao3WorkID: Self.workID)
	}

	/// Stores `storedHTML`, then re-imports with a large feed word count
	/// drop so wordCountRegressionFlaggedAt is set.
	private func storeFlaggedArticle(storedHTML: String) async throws {
		_ = await account.updateAsync(feedID: feedID, parsedItems: [item(contentHTML: storedHTML, wordCount: 5000)], deleteOlder: false)
		_ = await account.updateAsync(feedID: feedID, parsedItems: [item(contentHTML: storedHTML, wordCount: 100)], deleteOlder: false)
		let article = try await XCTUnwrapAsync(await account.fetchArticlesAsync(.articleIDs([articleID])).first)
		XCTAssertNotNil(article.wordCountRegressionFlaggedAt)
	}

	private func XCTUnwrapAsync<T>(_ value: @autoclosure () async throws -> T?) async throws -> T {
		let resolved = try await value()
		return try XCTUnwrap(resolved)
	}

	private func runDownload() async {
		let completed = expectation(forNotification: .ao3ChapterFetchDidComplete, object: nil)
		AO3ChapterFetcher.shared.download(workID: Self.workID, articleID: articleID, accountID: account.accountID, feedID: feedID)
		await fulfillment(of: [completed], timeout: 5.0)
	}

	func testSuccessfulNonRegressionFetchClearsFlag() async throws {
		// Stored content matches the fixture, so the fetch is not a regression.
		try await storeFlaggedArticle(storedHTML: fixtureHTML())
		TestingURLProtocol.setResponse("archiveofourown.org/works/\(Self.workID)", file: "ao3-work-single-chapter.html")

		await runDownload()

		let article = try await XCTUnwrapAsync(await account.fetchArticlesAsync(.articleIDs([articleID])).first)
		XCTAssertNil(article.wordCountRegressionFlaggedAt)
		XCTAssertNil(article.pendingUpdateContentHTML)
	}

	func testRegressionFetchLeavesFlagSetAndStashesPendingUpdate() async throws {
		// Stored content claims far more words than the fixture, so the
		// fetch trips the content-level regression guard.
		let inflated = try fixtureHTML().replacingOccurrences(of: ">45</dd>", with: ">5000</dd>")
		XCTAssertNotEqual(inflated, try fixtureHTML(), "fixture word count marker not found")
		try await storeFlaggedArticle(storedHTML: inflated)
		TestingURLProtocol.setResponse("archiveofourown.org/works/\(Self.workID)", file: "ao3-work-single-chapter.html")

		await runDownload()

		let article = try await XCTUnwrapAsync(await account.fetchArticlesAsync(.articleIDs([articleID])).first)
		XCTAssertNotNil(article.wordCountRegressionFlaggedAt)
		XCTAssertNil(article.pendingUpdateContentHTML)

		let revisions = await account.workRevisions.fetchWorkRevisionsAsync(forArticleID: articleID)
		XCTAssertEqual(revisions.count, 1)
		XCTAssertTrue(revisions[0].isRegressed)
	}

	@MainActor
	func testUpToDateUpdateCheckClearsMissingAndRegressionFlagsWithoutPendingUpdate() async throws {
		// Store a work matching the single-chapter fixture (chapter 1/1, wordCount 45, complete)
		// so downloadWithUpdateGate takes the up-to-date branch.
		let html = try fixtureHTML()
		_ = await account.updateAsync(feedID: feedID, parsedItems: [upToDateItem(contentHTML: html, wordCount: 45)], deleteOlder: false)
		// Trip the regression flag via a large feed word count drop, then set confirmed-missing.
		_ = await account.updateAsync(feedID: feedID, parsedItems: [upToDateItem(contentHTML: html, wordCount: 5000)], deleteOlder: false)
		_ = await account.updateAsync(feedID: feedID, parsedItems: [upToDateItem(contentHTML: html, wordCount: 45)], deleteOlder: false)
		await account.setAO3ConfirmedMissingAsync(forArticleID: articleID)

		let initialFetched = await account.fetchArticlesAsync(.articleIDs([articleID]))
		var article = try XCTUnwrap(initialFetched.first)
		XCTAssertNotNil(article.ao3ConfirmedMissingAt)
		XCTAssertNotNil(article.wordCountRegressionFlaggedAt)
		XCTAssertNil(article.pendingUpdateContentHTML)

		TestingURLProtocol.setResponse("archiveofourown.org/works/\(Self.workID)", file: "ao3-work-single-chapter.html")
		let finished = expectation(forNotification: .ao3UpdateCheckDidFinish, object: nil)
		AO3ChapterFetcher.shared.downloadWithUpdateGate(workID: Self.workID, articleID: articleID, accountID: account.accountID, feedID: feedID)
		await fulfillment(of: [finished], timeout: 5.0)

		let updatedFetched = await account.fetchArticlesAsync(.articleIDs([articleID]))
		article = try XCTUnwrap(updatedFetched.first)
		XCTAssertNil(article.ao3ConfirmedMissingAt)
		XCTAssertNil(article.wordCountRegressionFlaggedAt)
	}

	@MainActor
	func testUpToDateUpdateCheckKeepsRegressionFlagWhenPendingUpdateExists() async throws {
		let html = try fixtureHTML()
		_ = await account.updateAsync(feedID: feedID, parsedItems: [upToDateItem(contentHTML: html, wordCount: 45)], deleteOlder: false)
		_ = await account.updateAsync(feedID: feedID, parsedItems: [upToDateItem(contentHTML: html, wordCount: 5000)], deleteOlder: false)
		_ = await account.updateAsync(feedID: feedID, parsedItems: [upToDateItem(contentHTML: html, wordCount: 45)], deleteOlder: false)
		await account.setPendingContentUpdateAsync("<p>pending</p>", forArticleID: articleID)
		await account.setAO3ConfirmedMissingAsync(forArticleID: articleID)

		let initialFetched = await account.fetchArticlesAsync(.articleIDs([articleID]))
		var article = try XCTUnwrap(initialFetched.first)
		XCTAssertNotNil(article.ao3ConfirmedMissingAt)
		XCTAssertNotNil(article.wordCountRegressionFlaggedAt)
		XCTAssertNotNil(article.pendingUpdateContentHTML)

		TestingURLProtocol.setResponse("archiveofourown.org/works/\(Self.workID)", file: "ao3-work-single-chapter.html")
		let finished = expectation(forNotification: .ao3UpdateCheckDidFinish, object: nil)
		AO3ChapterFetcher.shared.downloadWithUpdateGate(workID: Self.workID, articleID: articleID, accountID: account.accountID, feedID: feedID)
		await fulfillment(of: [finished], timeout: 5.0)

		let updatedFetched = await account.fetchArticlesAsync(.articleIDs([articleID]))
		article = try XCTUnwrap(updatedFetched.first)
		XCTAssertNil(article.ao3ConfirmedMissingAt)
		XCTAssertNotNil(article.wordCountRegressionFlaggedAt)
	}
}
