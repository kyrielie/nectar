//
//  WebViewControllerAO3LinkImportTests.swift
//  NetNewsWire-iOSTests
//

import Foundation
import Testing
import UIKit
@testable import Account
import AO3Kit
import Articles
@testable import Nectar

@Suite("WebViewController AO3 Link Import", .serialized)
struct WebViewControllerAO3LinkImportTests {

	@Test("Formats banner messages for work and series direct imports")
	func formatsDirectImportBannerMessages() {
		let workLink = AO3ArticleImportableLink.work(id: "123", url: URL(string: "https://archiveofourown.org/works/123")!)
		let seriesLink = AO3ArticleImportableLink.series(id: "456", url: URL(string: "https://archiveofourown.org/series/456")!)

		let addedWork = Account.AO3BatchImportResult(
			feed: nil,
			recognizedWorkCount: 1,
			newWorkCount: 1,
			existingWorkCount: 0,
			importedSeriesCount: 0,
			truncatedSeriesCount: 0,
			failure: nil,
			unprocessedSeriesIDs: [],
			firstUnprocessedSeriesStartPage: 1
		)
		let addedWorkBanner = WebViewController.directImportBannerMessage(for: workLink, result: addedWork, shelfName: "Reading Queue")
		#expect(addedWorkBanner.text == "Imported to Reading Queue")
		#expect(addedWorkBanner.isError == false)

		let existingWork = Account.AO3BatchImportResult(
			feed: nil,
			recognizedWorkCount: 1,
			newWorkCount: 0,
			existingWorkCount: 1,
			importedSeriesCount: 0,
			truncatedSeriesCount: 0,
			failure: nil,
			unprocessedSeriesIDs: [],
			firstUnprocessedSeriesStartPage: 1
		)
		let existingWorkBanner = WebViewController.directImportBannerMessage(for: workLink, result: existingWork, shelfName: "Reading Queue")
		#expect(existingWorkBanner.text == "Already in Reading Queue")
		#expect(existingWorkBanner.isError == false)

		let seriesOneWork = Account.AO3BatchImportResult(
			feed: nil,
			recognizedWorkCount: 1,
			newWorkCount: 1,
			existingWorkCount: 0,
			importedSeriesCount: 1,
			truncatedSeriesCount: 0,
			failure: nil,
			unprocessedSeriesIDs: [],
			firstUnprocessedSeriesStartPage: 1
		)
		let seriesOneBanner = WebViewController.directImportBannerMessage(for: seriesLink, result: seriesOneWork, shelfName: "Reading Queue")
		#expect(seriesOneBanner.text == "Imported 1 work to Reading Queue")
		#expect(seriesOneBanner.isError == false)

		let seriesMultiWork = Account.AO3BatchImportResult(
			feed: nil,
			recognizedWorkCount: 3,
			newWorkCount: 3,
			existingWorkCount: 0,
			importedSeriesCount: 1,
			truncatedSeriesCount: 0,
			failure: nil,
			unprocessedSeriesIDs: [],
			firstUnprocessedSeriesStartPage: 1
		)
		let seriesMultiBanner = WebViewController.directImportBannerMessage(for: seriesLink, result: seriesMultiWork, shelfName: "Reading Queue")
		#expect(seriesMultiBanner.text == "Imported 3 works to Reading Queue")
		#expect(seriesMultiBanner.isError == false)

		let failedImport = Account.AO3BatchImportResult(
			feed: nil,
			recognizedWorkCount: 0,
			newWorkCount: 0,
			existingWorkCount: 0,
			importedSeriesCount: 0,
			truncatedSeriesCount: 0,
			failure: .rateLimited(until: nil),
			unprocessedSeriesIDs: ["456"],
			firstUnprocessedSeriesStartPage: 1
		)
		let failedBanner = WebViewController.directImportBannerMessage(for: seriesLink, result: failedImport, shelfName: "Reading Queue")
		#expect(failedBanner.isError == true)
	}

	@MainActor
	@Test("Builds context menu actions for work and series links when not on a manual shelf")
	func buildsContextMenuActionsForNonManualShelf() {
		let controller = WebViewController()
		let workLink = AO3ArticleImportableLink.work(id: "777", url: URL(string: "https://archiveofourown.org/works/777")!)
		let seriesLink = AO3ArticleImportableLink.series(id: "888", url: URL(string: "https://archiveofourown.org/series/888")!)

		let workMenu = controller.makeAO3LinkContextMenu(for: workLink)
		let workTitles = actionTitles(in: workMenu)
		#expect(workTitles == ["Import Work…", "Open on AO3", "Copy Link", "Share…"])

		let seriesMenu = controller.makeAO3LinkContextMenu(for: seriesLink)
		let seriesTitles = actionTitles(in: seriesMenu)
		#expect(seriesTitles == ["View Series", "Import Series…", "Open on AO3", "Copy Link", "Share…"])
	}

	@MainActor
	@Test("Prepends Open in Nectar to context menu when work already exists in database")
	func prependsOpenInNectarWhenExistingArticlePresent() {
		let controller = WebViewController()
		let workLink = AO3ArticleImportableLink.work(id: "777", url: URL(string: "https://archiveofourown.org/works/777")!)
		let now = Date()
		let existing = Article(
			accountID: "acc",
			articleID: "existing-777",
			feedID: "shelf-1",
			uniqueID: "777",
			title: "Existing Work",
			contentHTML: "<p>Story</p>",
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/777",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: now,
			dateModified: now,
			authors: nil,
			bookKey: "ao3-work:777",
			status: ArticleStatus(articleID: "existing-777", read: false, dateArrived: now)
		)

		let workMenu = controller.makeAO3LinkContextMenu(for: workLink, existingArticle: existing)
		let workTitles = actionTitles(in: workMenu)
		#expect(workTitles == ["Open in Nectar", "Import Work…", "Open on AO3", "Copy Link", "Share…"])
	}

	@MainActor
	@Test("Builds View Series context menu actions for member and locally imported series links")
	func buildsViewSeriesContextMenuActions() {
		let controller = WebViewController()
		let seriesURL = URL(string: "https://archiveofourown.org/series/888")!
		let seriesLink = AO3ArticleImportableLink.series(id: "888", url: seriesURL)
		let entry = ArticleSeriesEntry(name: "Starlight Saga", index: 1, ao3ID: "888")
		let now = Date()
		let anchor = Article(
			accountID: "acc",
			articleID: "series-anchor-1",
			feedID: "shelf-1",
			uniqueID: "901",
			title: "Part One",
			contentHTML: "<p>Story</p>",
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/901",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: now,
			dateModified: now,
			authors: nil,
			series: [entry],
			bookKey: "ao3-work:901",
			status: ArticleStatus(articleID: "series-anchor-1", read: false, dateArrived: now)
		)

		let nonMemberWithLocal = controller.makeAO3LinkContextMenu(
			for: seriesLink,
			existingSeriesTarget: WebViewController.ExistingAO3SeriesTarget(entry: entry, anchorArticle: anchor)
		)
		#expect(actionTitles(in: nonMemberWithLocal) == ["View Series", "Import Series…", "Open on AO3", "Copy Link", "Share…"])

		let memberMenu = controller.makeAO3MemberSeriesContextMenu(for: entry, url: seriesURL, anchorArticle: anchor)
		#expect(actionTitles(in: memberMenu) == ["View Series", "Open on AO3", "Copy Link", "Share…"])
	}

	@MainActor
	private func actionTitles(in menu: UIMenu) -> [String] {
		menu.children.flatMap { element -> [String] in
			if let action = element as? UIAction {
				return [action.title]
			}
			if let submenu = element as? UIMenu {
				return actionTitles(in: submenu)
			}
			return []
		}
	}

	@MainActor
	@Test("Direct work import persists into an existing manual shelf, resolves via bookKey, and deduplicates on repeat")
	func directWorkImportPersistsAndDeduplicates() async throws {
		let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DirectAO3LinkImportTest-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		let account = Account(dataFolder: dir.path, type: .onMyMac, accountID: "test-\(UUID().uuidString)")

		let shelfURL = Account.makeManualImportShelfURL()
		let shelf = account.createFeed(with: "Inspired By", url: shelfURL, feedID: shelfURL, homePageURL: nil)
		account.addFeedToTreeAtTopLevel(shelf)

		let link = AO3ImportedLink(permalink: "https://archiveofourown.org/works/54321", ao3WorkID: "54321")
		let first = await account.importAO3Items(
			workLinks: [link],
			seriesIDs: [],
			destination: .existingShelf(shelf),
			fetchMetadataInBackground: false
		)
		#expect(first.newWorkCount == 1)
		#expect(first.existingWorkCount == 0)

		let bookKey = try #require(AO3Link.workBookKey(forWorkID: "54321"))
		let fetched = await account.fetchArticlesAsync(bookKeys: [bookKey])
		let preferred = AO3ArticleLinkImportPolicy.preferredExistingArticle(from: fetched, preferredFeedID: shelf.feedID)
		#expect(preferred != nil)
		#expect(preferred?.feedID == shelf.feedID)

		let second = await account.importAO3Items(
			workLinks: [link],
			seriesIDs: [],
			destination: .existingShelf(shelf),
			fetchMetadataInBackground: false
		)
		#expect(second.newWorkCount == 0)
		#expect(second.existingWorkCount == 1)
	}

	@MainActor
	@Test("WebView security helpers reject non-AO3 challenge harvest and non-HTTP schemes")
	func webViewSecurityHelpersEnforceHostAndSchemeGuards() {
		let nonAO3 = URL(string: "https://example.com/results")!
		let ao3 = URL(string: "https://archiveofourown.org/works/search")!
		#expect(!AO3ChallengeSolverViewController.shouldHarvest(url: nonAO3, html: "<html><body>ok</body></html>"))
		#expect(AO3ChallengeSolverViewController.shouldHarvest(url: ao3, html: "<html><body>ok</body></html>"))
		#expect(AO3ChallengeSolverViewController.isAllowedNavigationURL(ao3))
		#expect(!AO3ChallengeSolverViewController.isAllowedNavigationURL(URL(string: "javascript:alert(1)")!))

		#expect(AO3AuthenticatedWebViewController.isAllowedBrowserURL(ao3))
		#expect(!AO3AuthenticatedWebViewController.isAllowedBrowserURL(URL(string: "file:///etc/passwd")!))
		#expect(!AO3AuthenticatedWebViewController.isAllowedBrowserURL(URL(string: "javascript:alert(1)")!))

		#expect(WebViewController.isAllowedExternalLinkURL(ao3))
		#expect(!WebViewController.isAllowedExternalLinkURL(URL(string: "custom://open")!))
		#expect(!WebViewController.isAllowedExternalLinkURL(URL(string: "file:///etc/passwd")!))
	}
}
