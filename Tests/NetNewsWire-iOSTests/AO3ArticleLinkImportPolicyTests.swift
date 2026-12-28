//
//  AO3ArticleLinkImportPolicyTests.swift
//  NetNewsWire-iOSTests
//

import Foundation
import Testing
@testable import Account
import AO3Kit
import Articles
@testable import Nectar

@Suite("AO3ArticleLinkImportPolicy and Settings", .serialized)
struct AO3ArticleLinkImportPolicyTests {

	@Test("Recognizes AO3 work URLs including chapter and collection paths")
	func recognizesWorkURLs() {
		let urls = [
			URL(string: "https://archiveofourown.org/works/123456")!,
			URL(string: "https://archiveofourown.org/works/123456/chapters/789")!,
			URL(string: "https://archiveofourown.org/collections/best_fics/works/123456")!,
			URL(string: "https://ao3.org/works/123456?view_full_work=true")!
		]
		for url in urls {
			let result = AO3ArticleLinkImportPolicy.importableLink(
				for: url,
				currentArticleWorkID: "999999",
				currentArticleSeriesIDs: []
			)
			#expect(result == .work(id: "123456", url: url))
			#expect(result?.canonicalURLString == "https://archiveofourown.org/works/123456")
		}
	}

	@Test("Excludes links pointing to the currently open work")
	func excludesSameWork() {
		let url = URL(string: "https://archiveofourown.org/works/123456/chapters/789")!
		let result = AO3ArticleLinkImportPolicy.importableLink(
			for: url,
			currentArticleWorkID: "123456",
			currentArticleSeriesIDs: []
		)
		#expect(result == nil)
	}

	@Test("Recognizes AO3 series URLs unless current work already belongs to that series")
	func handlesSeriesURLsAndMembershipGuard() {
		let seriesURL = URL(string: "https://archiveofourown.org/series/4242")!

		let otherSeries = AO3ArticleLinkImportPolicy.importableLink(
			for: seriesURL,
			currentArticleWorkID: "123456",
			currentArticleSeriesIDs: ["1111"]
		)
		#expect(otherSeries == .series(id: "4242", url: seriesURL))
		#expect(otherSeries?.canonicalURLString == "https://archiveofourown.org/series/4242")

		let memberSeries = AO3ArticleLinkImportPolicy.importableLink(
			for: seriesURL,
			currentArticleWorkID: "123456",
			currentArticleSeriesIDs: ["4242"]
		)
		#expect(memberSeries == nil)
	}

	@Test("Context menu link classification preserves member series links for View Series")
	func classifiesMemberAndNonMemberSeriesForContextMenu() {
		let seriesURL = URL(string: "https://archiveofourown.org/series/4242")!
		let entry = ArticleSeriesEntry(name: "Starlight Saga", index: 2, ao3ID: "4242")

		let member = AO3ArticleLinkImportPolicy.contextMenuLink(
			for: seriesURL,
			currentArticleWorkID: "123456",
			currentArticleSeries: [entry]
		)
		#expect(member == .memberSeries(entry: entry, url: seriesURL))
		#expect(member?.canonicalURLString == "https://archiveofourown.org/series/4242")

		let nonMember = AO3ArticleLinkImportPolicy.contextMenuLink(
			for: seriesURL,
			currentArticleWorkID: "123456",
			currentArticleSeries: [ArticleSeriesEntry(name: "Other", index: 1, ao3ID: "1111")]
		)
		#expect(nonMember == .nonMemberSeries(id: "4242", url: seriesURL))
	}

	@Test("Ignores non-work AO3 URLs and non-AO3 URLs")
	func ignoresNonImportableURLs() {
		let ignoredURLs = [
			URL(string: "https://archiveofourown.org/tags/Fluff/works")!,
			URL(string: "https://archiveofourown.org/users/someauthor/works")!,
			URL(string: "https://archiveofourown.org/works/search?work_search%5Bquery%5D=test")!,
			URL(string: "https://example.com/works/123456")!
		]
		for url in ignoredURLs {
			let result = AO3ArticleLinkImportPolicy.importableLink(
				for: url,
				currentArticleWorkID: nil,
				currentArticleSeriesIDs: []
			)
			#expect(result == nil)
		}
	}

	@Test("Tap resolution honors behavior and falls back to Add Links when not on a manual shelf")
	func tapResolutionModesAndFallback() {
		let workURL = URL(string: "https://archiveofourown.org/works/555")!
		let expectedLink = AO3ArticleImportableLink.work(id: "555", url: workURL)

		#expect(
			AO3ArticleLinkImportPolicy.tapResolution(
				for: workURL,
				currentArticleWorkID: "111",
				currentArticleSeriesIDs: [],
				behavior: .openInBrowser,
				isCurrentTimelineManualShelf: true
			) == .openInBrowser
		)

		#expect(
			AO3ArticleLinkImportPolicy.tapResolution(
				for: workURL,
				currentArticleWorkID: "111",
				currentArticleSeriesIDs: [],
				behavior: .openAddLinks,
				isCurrentTimelineManualShelf: true
			) == .openAddLinks(expectedLink)
		)

		#expect(
			AO3ArticleLinkImportPolicy.tapResolution(
				for: workURL,
				currentArticleWorkID: "111",
				currentArticleSeriesIDs: [],
				behavior: .importToShelf,
				isCurrentTimelineManualShelf: true
			) == .importToCurrentManualShelf(expectedLink)
		)

		#expect(
			AO3ArticleLinkImportPolicy.tapResolution(
				for: workURL,
				currentArticleWorkID: "111",
				currentArticleSeriesIDs: [],
				behavior: .importToShelf,
				isCurrentTimelineManualShelf: false
			) == .openAddLinks(expectedLink)
		)
	}

	@Test("Tap resolution skips import and opens existing work in Nectar when already in DB")
	func tapResolutionOpensExistingWorkByDefault() {
		let workURL = URL(string: "https://archiveofourown.org/works/555")!
		let seriesURL = URL(string: "https://archiveofourown.org/series/777")!
		let expectedSeries = AO3ArticleImportableLink.series(id: "777", url: seriesURL)

		#expect(
			AO3ArticleLinkImportPolicy.tapResolution(
				for: workURL,
				currentArticleWorkID: "111",
				currentArticleSeriesIDs: [],
				behavior: .openAddLinks,
				isCurrentTimelineManualShelf: false,
				existingWorkArticleID: "article-555"
			) == .openExistingWork(articleID: "article-555")
		)

		#expect(
			AO3ArticleLinkImportPolicy.tapResolution(
				for: workURL,
				currentArticleWorkID: "111",
				currentArticleSeriesIDs: [],
				behavior: .importToShelf,
				isCurrentTimelineManualShelf: true,
				existingWorkArticleID: "article-555"
			) == .openExistingWork(articleID: "article-555")
		)

		#expect(
			AO3ArticleLinkImportPolicy.tapResolution(
				for: workURL,
				currentArticleWorkID: "111",
				currentArticleSeriesIDs: [],
				behavior: .openInBrowser,
				isCurrentTimelineManualShelf: true,
				existingWorkArticleID: "article-555"
			) == .openInBrowser
		)

		#expect(
			AO3ArticleLinkImportPolicy.tapResolution(
				for: seriesURL,
				currentArticleWorkID: "111",
				currentArticleSeriesIDs: [],
				behavior: .openAddLinks,
				isCurrentTimelineManualShelf: false,
				existingWorkArticleID: "article-555"
			) == .openAddLinks(expectedSeries)
		)
	}

	@Test("Preferred existing article favors downloaded content and current shelf")
	func preferredExistingArticleRanking() {
		let now = Date()
		let otherStub = Article(
			accountID: "acc",
			articleID: "a-other-stub",
			feedID: "feed-other",
			uniqueID: "u1",
			title: "Work",
			contentHTML: nil,
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/555",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: now,
			dateModified: now,
			authors: nil,
			bookKey: "ao3-work:555",
			status: ArticleStatus(articleID: "a-other-stub", read: false, dateArrived: now)
		)
		let preferredStub = Article(
			accountID: "acc",
			articleID: "z-preferred-stub",
			feedID: "feed-current",
			uniqueID: "u2",
			title: "Work",
			contentHTML: nil,
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/555",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: now,
			dateModified: now,
			authors: nil,
			bookKey: "ao3-work:555",
			status: ArticleStatus(articleID: "z-preferred-stub", read: false, dateArrived: now)
		)
		let otherDownloaded = Article(
			accountID: "acc",
			articleID: "b-other-downloaded",
			feedID: "feed-other",
			uniqueID: "u3",
			title: "Work",
			contentHTML: "<p>Full chapter text</p>",
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/555",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: now,
			dateModified: now,
			authors: nil,
			bookKey: "ao3-work:555",
			status: ArticleStatus(articleID: "b-other-downloaded", read: false, dateArrived: now)
		)
		let preferredDownloaded = Article(
			accountID: "acc",
			articleID: "c-preferred-downloaded",
			feedID: "feed-current",
			uniqueID: "u4",
			title: "Work",
			contentHTML: "<p>Full chapter text</p>",
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/555",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: now,
			dateModified: now,
			authors: nil,
			bookKey: "ao3-work:555",
			status: ArticleStatus(articleID: "c-preferred-downloaded", read: false, dateArrived: now)
		)

		#expect(
			AO3ArticleLinkImportPolicy.preferredExistingArticle(
				from: [otherStub, preferredStub],
				preferredFeedID: "feed-current"
			)?.articleID == "z-preferred-stub"
		)

		#expect(
			AO3ArticleLinkImportPolicy.preferredExistingArticle(
				from: [otherStub, preferredStub, otherDownloaded],
				preferredFeedID: "feed-current"
			)?.articleID == "b-other-downloaded"
		)

		#expect(
			AO3ArticleLinkImportPolicy.preferredExistingArticle(
				from: [otherStub, preferredStub, otherDownloaded, preferredDownloaded],
				preferredFeedID: "feed-current"
			)?.articleID == "c-preferred-downloaded"
		)
	}

	@MainActor
	@Test("AppDefaults ao3WorkLinkTapBehavior defaults to openAddLinks and is backup-eligible")
	func defaultsPersistenceAndBackupAllowlist() {
		withIsolatedAppDefaults {
			let key = AppDefaults.Key.ao3WorkLinkTapBehavior
			AppDefaults.store.removeObject(forKey: key)
			#expect(AppDefaults.shared.ao3WorkLinkTapBehavior == .openAddLinks)

			AppDefaults.shared.ao3WorkLinkTapBehavior = .importToShelf
			#expect(AppDefaults.shared.ao3WorkLinkTapBehavior == .importToShelf)

			AppDefaults.shared.ao3WorkLinkTapBehavior = .openInBrowser
			#expect(AppDefaults.shared.ao3WorkLinkTapBehavior == .openInBrowser)

			#expect(AppDefaults.backupEligibleKeys.contains(key))
		}
	}

	@MainActor
	@Test("SmartAddViewModel pre-selects preferredManualShelf over default destination")
	func smartAddPreselectsPreferredManualShelf() throws {
		let dir = FileManager.default.temporaryDirectory.appendingPathComponent("SmartAddPreferredShelfTest-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		let account = Account(dataFolder: dir.path, type: .onMyMac, accountID: "test-\(UUID().uuidString)")

		let shelfURL = Account.makeManualImportShelfURL()
		let manualShelf = account.createFeed(with: "Reading Queue", url: shelfURL, feedID: shelfURL, homePageURL: nil)
		account.addFeedToTreeAtTopLevel(manualShelf)

		let vm = SmartAddViewModel(
			account: account,
			initialText: "https://archiveofourown.org/works/123456",
			preferredManualShelf: manualShelf
		)

		#expect(vm.useExistingShelf == true)
		#expect(vm.selectedExistingShelf === manualShelf)
		#expect(vm.selectedOneTimeIDs == ["work:123456"])
	}
}
