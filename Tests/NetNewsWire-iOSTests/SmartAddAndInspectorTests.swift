//
//  SmartAddAndInspectorTests.swift
//  NetNewsWire-iOSTests
//

import Foundation
import Testing
import Articles
@testable import Nectar
@testable import Account
import AO3Kit
import RSWeb

@Suite("SmartAdd and ShelfInspector")
@MainActor
struct SmartAddAndInspectorTests {

	private func makeTestAccount() throws -> Account {
		let dir = FileManager.default.temporaryDirectory.appendingPathComponent("SmartAddTest-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		return Account(dataFolder: dir.path, type: .onMyMac, accountID: "test-\(UUID().uuidString)")
	}

	@Test("SmartAddViewModel.reparse preserves unchecked items across edits")
	func reparsePreservesUncheckedItems() throws {
		let account = try makeTestAccount()
		let vm = SmartAddViewModel(account: account)

		vm.rawText = """
		https://archiveofourown.org/works/111
		https://archiveofourown.org/works/222
		"""
		#expect(vm.selectedOneTimeIDs == ["work:111", "work:222"])

		// Uncheck work:111, then append work:333
		vm.selectedOneTimeIDs.remove("work:111")
		vm.appendPastedText("https://archiveofourown.org/works/333")

		#expect(!vm.selectedOneTimeIDs.contains("work:111"))
		#expect(vm.selectedOneTimeIDs.contains("work:222"))
		#expect(vm.selectedOneTimeIDs.contains("work:333"))
	}

	@Test("SmartAddImportCoordinator continues non-AO3 candidates under AO3RateLimit")
	func coordinatorRateLimitContinuesNonAO3() async throws {
		let account = try makeTestAccount()
		let ao3URL = URL(string: "https://archiveofourown.org/tags/Fluff/works")!
		_ = AO3RateLimit.record(url: ao3URL, response: nil)
		defer {
			for host in AO3Link.recognizedHosts {
				Downloader.shared.clearCooldown(forHost: host)
			}
		}

		let rssURL = URL(string: "https://example.invalid/feed.xml")!

		let candidates = [
			LinkTriageParser.LiveShelfCandidate(
				url: ao3URL,
				originalURL: ao3URL,
				suggestedTitle: "AO3 Tag",
				requiresAO3SignIn: false,
				exceedsLongURLLimit: false,
				wasNormalizedFromBareProfileOrCollection: false,
				isAutodiscoveryCandidate: false
			),
			LinkTriageParser.LiveShelfCandidate(
				url: rssURL,
				originalURL: rssURL,
				suggestedTitle: "Example RSS",
				requiresAO3SignIn: false,
				exceedsLongURLLimit: false,
				wasNormalizedFromBareProfileOrCollection: false,
				isAutodiscoveryCandidate: false
			)
		]

		let results = await SmartAddImportCoordinator.createLiveShelvesSerially(
			candidates: candidates,
			titles: [:],
			containers: [:],
			icons: [:],
			account: account,
			onProgress: { _ in }
		)

		#expect(results.count == 2)
		if case .pausedForRateLimit = results[0].outcome {
			// Expected
		} else {
			Issue.record("Expected AO3 candidate to be pausedForRateLimit, got \(results[0].outcome)")
		}
		if case .pending = results[1].outcome {
			Issue.record("Non-AO3 candidate should not remain stranded in .pending")
		}
	}

	@Test("ShelfInspectorViewModel rejects invalid URLs and updates sort selection")
	func shelfInspectorValidationAndSort() throws {
		let account = try makeTestAccount()
		let url = "https://example.com/feed.xml"
		let settings = account.feedSettings(feedURL: url, feedID: "test-feed-1")
		let feed = Feed(account: account, url: url, settings: settings)
		let vm = ShelfInspectorViewModel(feed: feed, coordinator: nil)

		// Scheme-less URL should be rejected and revert editedURLString
		vm.editedURLString = "not-a-url"
		vm.commitEditedURL()
		#expect(vm.editedURLString == url)

		// Non-http(s) scheme should also be rejected
		vm.editedURLString = "javascript:alert(1)"
		vm.commitEditedURL()
		#expect(vm.editedURLString == url)

		// Sort selection
		vm.usesCustomSort = true
		vm.sortField = ArticleSorter.SortField.title
		vm.sortDirection = ComparisonResult.orderedAscending
		vm.applySortSelection()
		#expect(feed.hasCustomSortOrder == true)
		#expect(feed.timelineSortField == ArticleSorter.SortField.title)
		#expect(feed.timelineSortDirection == ComparisonResult.orderedAscending)

		vm.usesCustomSort = false
		vm.applySortSelection()
		#expect(feed.hasCustomSortOrder == false)
	}

	@Test("SmartAddViewModel.submit sets hasSubmitted immediately before live shelves finish")
	func submitSetsHasSubmittedImmediately() async throws {
		let account = try makeTestAccount()
		let vm = SmartAddViewModel(account: account)
		let ao3URL = URL(string: "https://archiveofourown.org/tags/Fluff/works")!
		_ = AO3RateLimit.record(url: ao3URL, response: nil)
		defer {
			for host in AO3Link.recognizedHosts {
				Downloader.shared.clearCooldown(forHost: host)
			}
		}

		vm.rawText = ao3URL.absoluteString
		let candidate = try #require(vm.triageResult.liveShelves.first)
		vm.selectedLiveShelfIDs.insert(candidate.id)
		#expect(!vm.selectedLiveShelfIDs.isEmpty)
		#expect(vm.hasSubmitted == false)

		await vm.submit()

		#expect(vm.hasSubmitted == true)
		#expect(vm.liveShelfResults.count == 1)
	}

	@Test("SolverDelegate.finish invokes onFinish only once across repeated calls")
	func solverDelegateFinishIsIdempotent() {
		let delegate = SolverDelegate()
		var callCount = 0
		delegate.onFinish = { callCount += 1 }
		delegate.finish()
		delegate.finish()
		#expect(callCount == 1)
	}

	@Test("MainTimelineModernViewController.survivingItems drops articles absent from snapshot")
	func survivingItemsFiltersStaleArticles() {
		let makeArticle: (String) -> Article = { id in
			let status = ArticleStatus(articleID: id, read: false, starred: false, dateArrived: Date(timeIntervalSince1970: 1_500_000_000))
			return Article(accountID: "acct", articleID: id, feedID: "feed", uniqueID: id, title: id, contentHTML: nil, contentText: nil, markdown: nil, url: nil, externalURL: nil, summary: nil, imageURL: nil, datePublished: nil, dateModified: nil, authors: nil, bookKey: id, status: status)
		}
		let kept = makeArticle("kept")
		let stale = makeArticle("stale")
		let result = MainTimelineModernViewController.survivingItems([kept, stale], in: [kept])
		#expect(result == [kept])
	}
}
