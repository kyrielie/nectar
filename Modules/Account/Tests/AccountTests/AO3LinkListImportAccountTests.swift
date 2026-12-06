//
//  AO3LinkListImportAccountTests.swift
//  AccountTests
//
//  Nectar AO3 direct-reading support -- pasted-link-list import (Task 3).
//  Exercises Account.importPastedAO3Links(_:) end-to-end against a real
//  (temp-directory-backed) local account: feed reuse across separate
//  imports, and dedup at the database level (not just within one paste).
//

import XCTest
import RSParser
import RSWeb
import AO3Kit
@testable import Account

@MainActor final class AO3LinkListImportAccountTests: XCTestCase {

	private var account: Account!

	override func setUp() async throws {
		account = TestAccountManager.shared.createAccount(type: .onMyMac)
	}

	override func tearDown() async throws {
		TestAccountManager.shared.deleteAccount(account)
		account = nil
	}

	func testImportCreatesFeedAndArticles() async {
		let newCount = await account.importPastedAO3Links("https://archiveofourown.org/works/111 and https://archiveofourown.org/works/222")
		XCTAssertEqual(newCount, 2)

		let feed = account.existingFeed(withURL: Account.importedLinksFeedURL)
		XCTAssertNotNil(feed)

		let articles = await account.fetchArticlesAsync(.feed(feed!))
		XCTAssertEqual(articles.count, 2)
		XCTAssertEqual(Set(articles.map { $0.uniqueID }), ["111", "222"])
	}

	func testTextWithNoRecognizedLinksImportsNothingAndCreatesNoFeed() async {
		let newCount = await account.importPastedAO3Links("no links in here")
		XCTAssertEqual(newCount, 0)
		XCTAssertNil(account.existingFeed(withURL: Account.importedLinksFeedURL))
	}

	func testSecondImportReusesSameFeed() async {
		_ = await account.importPastedAO3Links("https://archiveofourown.org/works/111")
		let feedAfterFirst = account.existingFeed(withURL: Account.importedLinksFeedURL)
		XCTAssertNotNil(feedAfterFirst)

		_ = await account.importPastedAO3Links("https://archiveofourown.org/works/222")
		let feedAfterSecond = account.existingFeed(withURL: Account.importedLinksFeedURL)

		XCTAssertEqual(feedAfterFirst?.feedID, feedAfterSecond?.feedID)
		XCTAssertEqual(account.flattenedFeeds().filter { $0.url == Account.importedLinksFeedURL }.count, 1)
	}

	func testRePastingSameLinkAcrossSeparateImportsIsANoOp() async {
		let firstCount = await account.importPastedAO3Links("https://archiveofourown.org/works/111")
		XCTAssertEqual(firstCount, 1)

		// Same link pasted again in a completely separate call -- articleID is
		// derived from (feedID, uniqueID), and both are stable across imports,
		// so this must add nothing new.
		let secondCount = await account.importPastedAO3Links("https://archiveofourown.org/works/111")
		XCTAssertEqual(secondCount, 0)

		let feed = account.existingFeed(withURL: Account.importedLinksFeedURL)!
		let articles = await account.fetchArticlesAsync(.feed(feed))
		XCTAssertEqual(articles.count, 1)
	}

	func testEarlierImportedArticleSurvivesALaterUnrelatedImport() async {
		// deleteOlder: false -- a later import must never prune an article
		// from an earlier one, unlike an ordinary feed refresh.
		_ = await account.importPastedAO3Links("https://archiveofourown.org/works/111")
		_ = await account.importPastedAO3Links("https://archiveofourown.org/works/222")

		let feed = account.existingFeed(withURL: Account.importedLinksFeedURL)!
		let articles = await account.fetchArticlesAsync(.feed(feed))
		XCTAssertEqual(Set(articles.map { $0.uniqueID }), ["111", "222"])
	}

	// Not covered here: LocalAccountRefresher.feedShouldBeSkippedForDisallowedHostReasons's
	// nectar-import scheme check. That function lives in a `private extension`
	// in the same file, unreachable even via @testable import, and refreshAll()
	// itself goes through DownloadSession, which (unlike Downloader.shared,
	// now stubbable -- see AO3SeriesNavigatorTests.swift) still has no
	// TestingURLProtocol seam of its own. Verified by reading
	// LocalAccountRefresher.swift directly instead: the scheme check is the
	// first branch in feedShouldBeSkippedForDisallowedHostReasons, returning
	// (true, ...) before any host-based logic runs.

	// MARK: - destination: .newFolder

	func testNewFolderDestinationCreatesFolderAndFeedInsideIt() async {
		let newCount = await account.importPastedAO3Links("https://archiveofourown.org/works/111", destination: .newFolder(name: "09-13-26"))
		XCTAssertEqual(newCount, 1)

		let folder = account.existingFolder(withDisplayName: "09-13-26")
		XCTAssertNotNil(folder, "Destination folder should be created if it doesn't already exist")

		// The shared top-level feed must be untouched by a folder import.
		XCTAssertNil(account.existingFeed(withURL: Account.importedLinksFeedURL))

		let feed = folder?.topLevelFeeds.first
		XCTAssertNotNil(feed)
		let articles = await account.fetchArticlesAsync(.feed(feed!))
		XCTAssertEqual(articles.map(\.uniqueID), ["111"])
	}

	func testNewFolderDestinationReusesExistingFolderOfTheSameName() async {
		_ = await account.importPastedAO3Links("https://archiveofourown.org/works/111", destination: .newFolder(name: "09-13-26"))
		_ = await account.importPastedAO3Links("https://archiveofourown.org/works/222", destination: .newFolder(name: "09-13-26"))

		// One folder, not two, and both links land in its one feed --
		// this is the "same name reused... appends to the same feed"
		// behavior the destination picker's own design review flagged
		// as an open question.
		XCTAssertEqual(account.folders?.count, 1)
		let folder = account.existingFolder(withDisplayName: "09-13-26")!
		XCTAssertEqual(folder.topLevelFeeds.count, 1)

		let articles = await account.fetchArticlesAsync(.feed(folder.topLevelFeeds.first!))
		XCTAssertEqual(Set(articles.map(\.uniqueID)), ["111", "222"])
	}

	func testDifferentNewFolderNamesGetSeparateFeeds() async {
		_ = await account.importPastedAO3Links("https://archiveofourown.org/works/111", destination: .newFolder(name: "09-13-26"))
		_ = await account.importPastedAO3Links("https://archiveofourown.org/works/222", destination: .newFolder(name: "09-14-26"))

		XCTAssertEqual(account.folders?.count, 2)
		let firstFeed = account.existingFolder(withDisplayName: "09-13-26")?.topLevelFeeds.first
		let secondFeed = account.existingFolder(withDisplayName: "09-14-26")?.topLevelFeeds.first
		XCTAssertNotNil(firstFeed)
		XCTAssertNotNil(secondFeed)
		XCTAssertNotEqual(firstFeed?.feedID, secondFeed?.feedID)
	}

	// MARK: - destination: .existingContainer

	func testExistingContainerDestinationImportsIntoThatFolder() async {
		let folder = account.ensureFolder(with: "Fandom")!

		let newCount = await account.importPastedAO3Links("https://archiveofourown.org/works/111", destination: .existingContainer(folder))
		XCTAssertEqual(newCount, 1)

		let feed = folder.topLevelFeeds.first
		XCTAssertNotNil(feed)
		XCTAssertNil(account.existingFeed(withURL: Account.importedLinksFeedURL), "Shared top-level feed should be untouched")

		let articles = await account.fetchArticlesAsync(.feed(feed!))
		XCTAssertEqual(articles.map(\.uniqueID), ["111"])
	}

	func testExistingContainerDestinationIntoNestedFolderReusesItsFeedOnReimport() async {
		let nested = account.ensureFolder(withFolderNames: ["Parent", "Child"])!

		_ = await account.importPastedAO3Links("https://archiveofourown.org/works/111", destination: .existingContainer(nested))
		_ = await account.importPastedAO3Links("https://archiveofourown.org/works/222", destination: .existingContainer(nested))

		XCTAssertEqual(nested.topLevelFeeds.count, 1, "Re-importing into the same nested folder must reuse its feed, not duplicate it")
		let articles = await account.fetchArticlesAsync(.feed(nested.topLevelFeeds.first!))
		XCTAssertEqual(Set(articles.map(\.uniqueID)), ["111", "222"])
	}

	// MARK: - importAO3Links (result with counts and feed)

	func testResultReportsRecognizedAndNewCountsAndFeed() async {
		let result = await account.importAO3Links("https://archiveofourown.org/works/111 and https://archiveofourown.org/works/222")
		XCTAssertEqual(result.recognizedCount, 2)
		XCTAssertEqual(result.newCount, 2)
		XCTAssertTrue(result.feed === account.existingFeed(withURL: Account.importedLinksFeedURL))
	}

	func testResultForAlreadyImportedLinkIsRecognizedButNotNew() async {
		_ = await account.importAO3Links("https://archiveofourown.org/works/111")
		let result = await account.importAO3Links("https://archiveofourown.org/works/111")
		XCTAssertEqual(result.recognizedCount, 1)
		XCTAssertEqual(result.newCount, 0)
		XCTAssertNotNil(result.feed, "A repeat import still reports the feed the work lives in")
	}

	func testResultForTextWithNoLinksHasNoFeed() async {
		let result = await account.importAO3Links("no links in here")
		XCTAssertEqual(result.recognizedCount, 0)
		XCTAssertEqual(result.newCount, 0)
		XCTAssertNil(result.feed)
	}

	func testAccountRootAsExistingContainerLandsInTheSharedTopLevelFeed() async {
		let result = await account.importAO3Links("https://archiveofourown.org/works/111", destination: .existingContainer(account))
		XCTAssertEqual(result.newCount, 1)
		XCTAssertTrue(result.feed === account.existingFeed(withURL: Account.importedLinksFeedURL))
	}

	func testCreateManualShelfOfflineWithValidateFeedFalse() async throws {
		let url = Account.makeManualImportShelfURL()
		let feed = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Feed, Error>) in
			account.createFeed(url: url, name: "My Manual Shelf", container: account, validateFeed: false) { result in
				continuation.resume(with: result)
			}
		}
		XCTAssertEqual(feed.url, url)
		XCTAssertEqual(feed.editedName, "My Manual Shelf")
		XCTAssertTrue(account.flattenedFeeds().contains(where: { $0.feedID == feed.feedID }))
	}

	func testImportAO3ItemsPrefetchEnabledWithBackgroundFetchDisabledCreatesPlaceholderWithoutNetwork() async throws {
		TestingURLProtocol.reset()
		defer { TestingURLProtocol.reset() }

		let previousPrefetch = AO3PrefetchNewWorksPreference.isEnabled
		AO3PrefetchNewWorksPreference.isEnabled = true
		defer { AO3PrefetchNewWorksPreference.isEnabled = previousPrefetch }

		let result = await account.importAO3Items(
			workLinks: [],
			seriesIDs: ["22222"],
			destination: .newShelf(name: "Flag Divergence 1", container: account),
			fetchMetadataInBackground: false
		)
		let shelf = try XCTUnwrap(result.feed)
		let articles = await account.fetchArticlesAsync(.feed(shelf))

		XCTAssertTrue(TestingURLProtocol.requestedURLs.isEmpty)
		XCTAssertTrue(articles.contains(where: { $0.uniqueID == "series-placeholder-22222" }))
	}

	func testImportAO3ItemsPrefetchDisabledWithBackgroundFetchEnabledExpandsSeries() async throws {
		TestingURLProtocol.reset()
		DownloadCache.shared.removeAll()
		for host in AO3Link.recognizedHosts {
			Downloader.shared.clearCooldown(forHost: host)
		}
		defer {
			TestingURLProtocol.reset()
			DownloadCache.shared.removeAll()
			for host in AO3Link.recognizedHosts {
				Downloader.shared.clearCooldown(forHost: host)
			}
		}
		TestingURLProtocol.setResponse("archiveofourown.org/series/43794", file: "ao3-series-nav-43794-page1.html")

		let previousPrefetch = AO3PrefetchNewWorksPreference.isEnabled
		AO3PrefetchNewWorksPreference.isEnabled = false
		defer { AO3PrefetchNewWorksPreference.isEnabled = previousPrefetch }

		let result = await account.importAO3Items(
			workLinks: [],
			seriesIDs: ["43794"],
			destination: .newShelf(name: "Flag Divergence 2", container: account),
			fetchMetadataInBackground: true
		)
		let shelf = try XCTUnwrap(result.feed)
		let articles = await account.fetchArticlesAsync(.feed(shelf))

		XCTAssertTrue(TestingURLProtocol.requestedURLs.contains { $0.absoluteString.contains("archiveofourown.org/series/43794") })
		XCTAssertFalse(articles.contains(where: { $0.uniqueID == "series-placeholder-43794" }))
		XCTAssertFalse(articles.isEmpty)
	}

	func testImportAO3ItemsPreservesRealTitleOfAlreadyImportedWorkOnNewManualShelf() async throws {
		// Seed an existing work with a real (non-placeholder) title on an initial shelf.
		let initialFeed = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Feed, Error>) in
			account.createFeed(url: Account.makeManualImportShelfURL(), name: "Initial Shelf", container: account, validateFeed: false) { result in
				continuation.resume(with: result)
			}
		}
		let existingItem = ParsedItem(
			syncServiceID: nil,
			uniqueID: "777999",
			feedURL: initialFeed.url,
			url: "https://archiveofourown.org/works/777999",
			externalURL: nil,
			title: "The Real Work Title",
			language: nil,
			contentHTML: nil,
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
			ao3WorkID: "777999"
		)
		_ = await account.updateAsync(feedID: initialFeed.feedID, parsedItems: [existingItem], deleteOlder: false)

		// Re-import the same work link onto a new manual shelf via importAO3Items.
		let result = await account.importAO3Items(
			workLinks: [AO3ImportedLink(permalink: "https://archiveofourown.org/works/777999", ao3WorkID: "777999")],
			seriesIDs: [],
			destination: .newShelf(name: "Second Shelf", container: account),
			fetchMetadataInBackground: false
		)
		let secondShelf = try XCTUnwrap(result.feed)
		let articles = await account.fetchArticlesAsync(.feed(secondShelf))
		let imported = try XCTUnwrap(articles.first(where: { $0.bookKey == "ao3-work:777999" }))
		XCTAssertEqual(imported.title, "The Real Work Title")
	}
}
