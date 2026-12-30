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

@Suite("SmartAdd and ShelfInspector", .serialized)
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

	// MARK: - SmartAddViewModel Pass 3 Tests

	private func paddedURL(prefix: String, length: Int) -> String {
		let padding = length - prefix.utf8.count
		precondition(padding >= 0)
		return prefix + String(repeating: "a", count: padding)
	}

	private func clearAO3State() {
		TestingURLProtocol.reset()
		DownloadCache.shared.removeAll()
		for host in AO3Link.recognizedHosts {
			Downloader.shared.clearCooldown(forHost: host)
		}
		AO3SessionStore.clearSession()
	}

	@Test("Single valid live shelf auto-selects; multiple stay unselected; deselection persists across edits")
	func liveShelfSelectionRules() throws {
		let account = try makeTestAccount()
		let vm = SmartAddViewModel(account: account)

		vm.rawText = "https://archiveofourown.org/tags/Fluff/works"
		let single = try #require(vm.triageResult.liveShelves.first)
		#expect(vm.selectedLiveShelfIDs == [single.id])

		// Deselecting the single shelf and editing unrelated text does not re-select it.
		vm.toggleLiveShelf(single)
		#expect(vm.selectedLiveShelfIDs.isEmpty)
		vm.rawText += "\nhttps://archiveofourown.org/works/101"
		#expect(vm.selectedLiveShelfIDs.isEmpty)

		// Two live shelves default to unselected.
		let vmTwo = SmartAddViewModel(account: account)
		vmTwo.rawText = """
		https://archiveofourown.org/tags/Fluff/works
		https://archiveofourown.org/tags/Angst/works
		"""
		#expect(vmTwo.triageResult.liveShelves.count == 2)
		#expect(vmTwo.selectedLiveShelfIDs.isEmpty)
	}

	@Test("Over-limit AO3 filtered shelf and ignored link cannot be selected and are skipped on submit")
	func overLimitCandidatesAreNonSelectableAndSkipped() async throws {
		let account = try makeTestAccount()
		let vm = SmartAddViewModel(account: account)

		let longShelf = paddedURL(prefix: "https://archiveofourown.org/works?work_search%5Bquery%5D=", length: 4097)
		let longIgnored = paddedURL(prefix: "https://archiveofourown.org/faq?work_search%5Bquery%5D=", length: 4097)
		vm.rawText = "\(longShelf)\n\(longIgnored)"

		let shelfCandidate = try #require(vm.triageResult.liveShelves.first)
		let ignoredCandidate = try #require(vm.triageResult.ignoredLinks.first)
		#expect(shelfCandidate.exceedsLongURLLimit)
		#expect(ignoredCandidate.exceedsLongURLLimit)
		#expect(vm.selectedLiveShelfIDs.isEmpty)
		#expect(vm.selectedIgnoredIDs.isEmpty)
		#expect(vm.hasAnySelection == false)

		vm.toggleLiveShelf(shelfCandidate)
		vm.toggleIgnored(ignoredCandidate)
		#expect(vm.selectedLiveShelfIDs.isEmpty)
		#expect(vm.selectedIgnoredIDs.isEmpty)
		#expect(vm.hasAnySelection == false)

		await vm.submit()
		#expect(vm.liveShelfResults.isEmpty)
	}

	@Test("Resolution happy path populates work and series metadata and returns to idle")
	func resolutionHappyPath() async throws {
		let account = try makeTestAccount()
		let workMeta = AO3LightweightMetadata.basic(title: "Quiet Rooms", wordCount: 5000)
		let seriesOverview = AO3SeriesListingExtractor.SeriesOverview(title: "Starfleet Tales", firstPageWorkCount: 4, totalPages: 2)

		let vm = SmartAddViewModel(
			account: account,
			workFetcher: { _ in .success(workMeta) },
			seriesFetcher: { _ in .success(seriesOverview) }
		)
		vm.rawText = """
		https://archiveofourown.org/works/111
		https://archiveofourown.org/series/222
		"""
		#expect(vm.resolution == .idle)
		#expect(vm.hasUnresolvedSelectedOneTimeItems == true)

		vm.startResolution()
		await vm.awaitResolutionForTesting()

		#expect(vm.resolution == .idle)
		#expect(vm.resolvedItems["work:111"] == .work(workMeta))
		#expect(vm.resolvedItems["series:222"] == .series(seriesOverview))
		#expect(vm.hasUnresolvedSelectedOneTimeItems == false)
	}

	@Test("Pause stops after in-flight item completes and resume finishes remaining items")
	func resolutionPauseAndResume() async throws {
		let account = try makeTestAccount()
		let gate = ScriptedFetchGate()

		let vm = SmartAddViewModel(
			account: account,
			workFetcher: { workID in
				await gate.waitForRelease(workID)
				return .success(AO3LightweightMetadata.basic(title: "Work \(workID)"))
			}
		)
		vm.rawText = """
		https://archiveofourown.org/works/111
		https://archiveofourown.org/works/222
		"""

		vm.startResolution()
		await gate.waitUntilStarted("111")
		vm.pauseResolution()
		await gate.release("111")
		await vm.awaitResolutionForTesting()

		#expect(vm.resolution == .paused(completed: 1, total: 2))
		#expect(vm.resolvedItems["work:111"] == .work(AO3LightweightMetadata.basic(title: "Work 111")))
		#expect(vm.resolvedItems["work:222"] == nil)
		#expect(await gate.startedIDs == ["111"])

		vm.resumeResolution()
		await gate.waitUntilStarted("222")
		await gate.release("222")
		await vm.awaitResolutionForTesting()

		#expect(vm.resolution == .idle)
		#expect(vm.resolvedItems["work:222"] == .work(AO3LightweightMetadata.basic(title: "Work 222")))
	}

	@Test("Rate limit pauses resolution mid-queue and retryRemainingResolution respects cooldown")
	func resolutionRateLimitAndRetry() async throws {
		clearAO3State()
		defer { clearAO3State() }

		let account = try makeTestAccount()
		let attemptCounter = AttemptCounter()
		let ao3URL = URL(string: "https://archiveofourown.org/works/222")!

		let vm = SmartAddViewModel(
			account: account,
			workFetcher: { workID in
				if workID == "111" {
					return .success(AO3LightweightMetadata.basic(title: "Work 111"))
				}
				let attempt = await attemptCounter.next()
				if attempt == 1 {
					let resume = await MainActor.run { AO3RateLimit.record(url: ao3URL, response: nil) }
					return .failure(.rateLimited(until: resume))
				}
				return .success(AO3LightweightMetadata.basic(title: "Work 222"))
			}
		)
		vm.rawText = """
		https://archiveofourown.org/works/111
		https://archiveofourown.org/works/222
		"""

		vm.startResolution()
		await vm.awaitResolutionForTesting()

		if case .rateLimited(let completed, let total, _) = vm.resolution {
			#expect(completed == 1)
			#expect(total == 2)
		} else {
			Issue.record("Expected .rateLimited, got \(vm.resolution)")
		}
		#expect(vm.resolvedItems["work:111"] != nil)
		#expect(vm.resolvedItems["work:222"] == nil)

		// While cooldown is active, retry toasts and stays rate limited.
		vm.retryRemainingResolution()
		#expect(vm.toast?.message.contains("rate limited") == true)
		if case .rateLimited = vm.resolution {
			// expected
		} else {
			Issue.record("Expected to remain .rateLimited while cooldown active")
		}

		// Clearing cooldown lets retry finish the remaining item.
		for host in AO3Link.recognizedHosts {
			Downloader.shared.clearCooldown(forHost: host)
		}
		vm.retryRemainingResolution()
		await vm.awaitResolutionForTesting()

		#expect(vm.resolution == .idle)
		#expect(vm.resolvedItems["work:222"] == .work(AO3LightweightMetadata.basic(title: "Work 222")))
	}

	@Test("Cancel keeps resolvedItems and text edits drop removed items from pending queue")
	func resolutionCancelAndTextRemoval() async throws {
		let account = try makeTestAccount()
		let gate = ScriptedFetchGate()

		let vm = SmartAddViewModel(
			account: account,
			workFetcher: { workID in
				await gate.waitForRelease(workID)
				return .success(AO3LightweightMetadata.basic(title: "Work \(workID)"))
			}
		)
		vm.rawText = """
		https://archiveofourown.org/works/111
		https://archiveofourown.org/works/222
		https://archiveofourown.org/works/333
		"""

		vm.startResolution()
		await gate.waitUntilStarted("111")
		// Remove work:222 while work:111 is in flight.
		vm.rawText = """
		https://archiveofourown.org/works/111
		https://archiveofourown.org/works/333
		"""
		await gate.release("111")
		await gate.waitUntilStarted("333")

		// Cancel while work:333 is in flight; work:111 stays resolved, work:222 was never fetched.
		vm.cancelResolution()
		await gate.release("333")
		await vm.awaitResolutionForTesting()

		#expect(vm.resolution == .idle)
		#expect(vm.resolvedItems["work:111"] == .work(AO3LightweightMetadata.basic(title: "Work 111")))
		#expect(vm.resolvedItems["work:333"] == nil)
		#expect(await gate.startedIDs == ["111", "333"])
	}

	@Test("Locked work yields requiresSignIn and becomes eligible again after AO3 sign-in")
	func lockedWorkEligibilityAfterSignIn() async throws {
		clearAO3State()
		defer { clearAO3State() }

		let account = try makeTestAccount()
		let vm = SmartAddViewModel(
			account: account,
			workFetcher: { _ in .failure(.registrationRequired) }
		)
		vm.rawText = "https://archiveofourown.org/works/777"

		vm.startResolution()
		await vm.awaitResolutionForTesting()

		#expect(vm.resolvedItems["work:777"] == .requiresSignIn)
		#expect(vm.hasUnresolvedSelectedOneTimeItems == false)

		AO3SessionStore.saveSession(cookieHeaderValue: "_otwarchive_session=test")
		guard AO3SessionStore.isSignedIn else {
			return
		}
		await Task.yield()
		#expect(vm.isAO3SignedIn == true)
		#expect(vm.hasUnresolvedSelectedOneTimeItems == true)
	}

	@Test("submit persists resolved metadata for resolved works and placeholders for unresolved works")
	func submitPersistsResolvedAndUnresolvedWorks() async throws {
		clearAO3State()
		defer { clearAO3State() }

		let account = try makeTestAccount()
		let resolvedMeta = AO3LightweightMetadata.basic(title: "Resolved Title", wordCount: 4200)
		let vm = SmartAddViewModel(
			account: account,
			workFetcher: { workID in
				if workID == "111" {
					return .success(resolvedMeta)
				}
				return .failure(.network("offline"))
			}
		)
		vm.rawText = """
		https://archiveofourown.org/works/111
		https://archiveofourown.org/works/222
		"""
		vm.newShelfName = "Mixed Import"

		vm.startResolution()
		await vm.awaitResolutionForTesting()
		await vm.submit()

		#expect(vm.hasSubmitted == true)
		let feed = try #require(vm.importedFeed)
		let articles = await account.fetchArticlesAsync(.feed(feed))
		let first = try #require(articles.first(where: { $0.bookKey == "ao3-work:111" }))
		let second = try #require(articles.first(where: { $0.bookKey == "ao3-work:222" }))
		#expect(first.title == "Resolved Title")
		#expect(first.wordCount == 4200)
		#expect(second.title == "AO3 Work 222")
	}

	@Test("Series 429 at submit records unprocessedSeriesIDs and retryRemainingImport finishes after cooldown")
	func series429SubmitAndRetry() async throws {
		clearAO3State()
		defer { clearAO3State() }

		let account = try makeTestAccount()
		let vm = SmartAddViewModel(account: account)
		vm.rawText = "https://archiveofourown.org/series/9001"
		vm.newShelfName = "Series Retry Shelf"

		TestingURLProtocol.responses["archiveofourown.org/series/9001"] = TestingURLProtocol.Response(
			statusCode: 429,
			headers: ["Retry-After": "60"]
		)

		await vm.submit()

		#expect(vm.hasSubmitted == true)
		#expect(vm.unprocessedSeriesIDs == ["9001"])
		if case .rateLimited(let count, _) = vm.worksImportStatus {
			#expect(count == 1)
		} else {
			Issue.record("Expected .rateLimited worksImportStatus, got \(vm.worksImportStatus)")
		}

		// Clear cooldown and serve a valid series page for retry.
		for host in AO3Link.recognizedHosts {
			Downloader.shared.clearCooldown(forHost: host)
		}
		let seriesHTML = """
		<html><body>
		<h2 class="heading">Retry Series</h2>
		<ul class="series work index group">
			<li id="work_55501" class="work blurb group work-55501 user-1" role="article">
				<h4 class="heading"><a href="/works/55501">Retried Work</a></h4>
			</li>
		</ul>
		</body></html>
		"""
		TestingURLProtocol.responses["archiveofourown.org/series/9001"] = TestingURLProtocol.Response(
			statusCode: 200,
			data: Data(seriesHTML.utf8)
		)

		await vm.retryRemainingImport()

		#expect(vm.unprocessedSeriesIDs.isEmpty)
		if case .done(let newWorks, _, let seriesProcessed) = vm.worksImportStatus {
			#expect(newWorks == 1)
			#expect(seriesProcessed == 1)
		} else {
			Issue.record("Expected .done after retry, got \(vm.worksImportStatus)")
		}
	}

	@Test("resetToEmpty clears state, re-targets the imported shelf, and is a no-op while in flight")
	func resetToEmptyBehavior() async throws {
		clearAO3State()
		defer { clearAO3State() }

		let account = try makeTestAccount()
		let vm = SmartAddViewModel(account: account)
		vm.rawText = "https://archiveofourown.org/works/111"
		vm.newShelfName = "Target Shelf"

		await vm.submit()
		let importedFeed = try #require(vm.importedFeed)

		// Simulate an in-flight live shelf: resetToEmpty must be a no-op.
		vm.liveShelfResults = [
			SmartAddImportCoordinator.LiveShelfResult(
				id: "pending-1",
				url: URL(string: "https://example.com/feed.xml")!,
				title: "Pending",
				outcome: .pending
			)
		]
		vm.resetToEmpty()
		#expect(vm.hasSubmitted == true)
		#expect(vm.importedFeed === importedFeed)

		// Once finished, resetToEmpty resets and re-targets the same shelf.
		vm.liveShelfResults = []
		vm.resetToEmpty()
		#expect(vm.hasSubmitted == false)
		#expect(vm.rawText.isEmpty)
		#expect(vm.resolvedItems.isEmpty)
		#expect(vm.worksImportStatus == .none)
		#expect(vm.useExistingShelf == true)
		#expect(vm.selectedExistingShelf === importedFeed)
		#expect(vm.importedFeed == nil)
	}

	@Test("appendPastedText sets inline status and leaves rawText untouched for empty or duplicate pastes")
	func appendPastedTextValidationAndToasts() throws {
		let account = try makeTestAccount()
		let vm = SmartAddViewModel(account: account)
		vm.rawText = "https://archiveofourown.org/works/111"

		vm.appendPastedText("no links here at all")
		#expect(vm.rawText == "https://archiveofourown.org/works/111")
		#expect(vm.pasteStatusMessage == "No supported links found")
		#expect(vm.pasteStatusIsWarning == true)

		vm.appendPastedText("https://archiveofourown.org/works/111?view_adult=true")
		#expect(vm.rawText == "https://archiveofourown.org/works/111")
		#expect(vm.pasteStatusMessage == "Link(s) already in list")
		#expect(vm.pasteStatusIsWarning == true)
	}

	@Test("appendPastedText places newest batch first and updates inline counts and scroll nonce")
	func appendPastedTextNewestBatchOrderingAndCounts() throws {
		let account = try makeTestAccount()
		let vm = SmartAddViewModel(account: account)
		vm.rawText = "https://archiveofourown.org/works/111"

		vm.appendPastedText("https://archiveofourown.org/works/222\nhttps://archiveofourown.org/works/333")
		#expect(vm.pasteStatusMessage == "Added 2 links")
		#expect(vm.pasteStatusIsWarning == false)
		#expect(vm.rawTextScrollNonce == 1)
		#expect(vm.selectedTotalCount == 3)
		#expect(vm.displayedOneTimeItems.count == 3)
		#expect(vm.recentlyAddedIDs.count == 2)
		#expect(vm.displayedOneTimeItems.last?.canonicalDisplayString.contains("111") == true)
	}

	// MARK: - SmartAddImportCoordinator Pass 4 Tests

	@Test("SmartAddImportCoordinator returns requiresSignIn for signed-out sign-in-only listing without network and continues non-AO3")
	func coordinatorRequiresSignInSkipsNetworkAndContinuesNonAO3() async throws {
		clearAO3State()
		defer { clearAO3State() }

		let account = try makeTestAccount()
		let markedForLaterURL = URL(string: "https://archiveofourown.org/users/testuser/readings?show=to-read")!
		let rssURL = URL(string: "https://example.invalid/feed.xml")!

		let candidates = [
			LinkTriageParser.LiveShelfCandidate(
				url: markedForLaterURL,
				originalURL: markedForLaterURL,
				suggestedTitle: "Marked for Later",
				requiresAO3SignIn: true,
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
		#expect(results[0].outcome == .requiresSignIn)
		#expect(!TestingURLProtocol.requestedURLs.contains { $0.host?.contains("archiveofourown.org") == true })
		if case .pending = results[1].outcome {
			Issue.record("Non-AO3 candidate should not remain stranded in .pending")
		}
	}

	@Test("Re-importing a placeholder stub with resolved metadata upgrades it and reports existingWorkCount")
	func reimportUpgradesPlaceholderStubAndTracksDuplicates() async throws {
		clearAO3State()
		defer { clearAO3State() }

		let account = try makeTestAccount()
		let firstVM = SmartAddViewModel(account: account)
		firstVM.rawText = "https://archiveofourown.org/works/111"
		firstVM.newShelfName = "Upgrade Shelf"
		await firstVM.submit()
		let shelf = try #require(firstVM.importedFeed)

		let secondVM = SmartAddViewModel(
			account: account,
			workFetcher: { _ in .success(AO3LightweightMetadata.basic(title: "Upgraded Work Title", wordCount: 9100)) }
		)
		secondVM.useExistingShelf = true
		secondVM.selectedExistingShelf = shelf
		secondVM.rawText = "https://archiveofourown.org/works/111"

		secondVM.startResolution()
		await secondVM.awaitResolutionForTesting()
		await secondVM.submit()

		if case .done(let newWorks, let existingWorks, let seriesProcessed) = secondVM.worksImportStatus {
			#expect(newWorks == 0)
			#expect(existingWorks == 1)
			#expect(seriesProcessed == 0)
		} else {
			Issue.record("Expected .done with existingWorks == 1, got \(secondVM.worksImportStatus)")
		}

		let articles = await account.fetchArticlesAsync(.feed(shelf))
		let upgraded = try #require(articles.first(where: { $0.bookKey == "ao3-work:111" }))
		#expect(upgraded.title == "Upgraded Work Title")
		#expect(upgraded.wordCount == 9100)
	}

	@Test("Series 429 on page 2 resumes at page 2 without re-fetching page 1")
	func series429OnPage2ResumesAtPage2() async throws {
		clearAO3State()
		defer { clearAO3State() }

		let account = try makeTestAccount()
		let vm = SmartAddViewModel(account: account)
		vm.rawText = "https://archiveofourown.org/series/9002"
		vm.newShelfName = "Paged Series Shelf"

		let page1HTML = """
		<html><body>
		<h2 class="heading">Two Page Series</h2>
		<ul class="series work index group">
			<li id="work_60001" class="work blurb group work-60001 user-1" role="article">
				<h4 class="heading"><a href="/works/60001">Page 1 Work</a></h4>
			</li>
		</ul>
		<ol class="pagination actions">
			<li class="next"><a rel="next" href="/series/9002?page=2">Next</a></li>
		</ol>
		</body></html>
		"""
		let page2HTML = """
		<html><body>
		<h2 class="heading">Two Page Series</h2>
		<ul class="series work index group">
			<li id="work_60002" class="work blurb group work-60002 user-1" role="article">
				<h4 class="heading"><a href="/works/60002">Page 2 Work</a></h4>
			</li>
		</ul>
		</body></html>
		"""

		TestingURLProtocol.responses["archiveofourown.org/series/9002?page=2"] = TestingURLProtocol.Response(
			statusCode: 429,
			headers: ["Retry-After": "60"]
		)
		TestingURLProtocol.responses["archiveofourown.org/series/9002"] = TestingURLProtocol.Response(
			statusCode: 200,
			data: Data(page1HTML.utf8)
		)

		await vm.submit()

		#expect(vm.unprocessedSeriesIDs == ["9002"])
		#expect(vm.unprocessedSeriesStartPage == 2)

		for host in AO3Link.recognizedHosts {
			Downloader.shared.clearCooldown(forHost: host)
		}
		TestingURLProtocol.requestedURLs = []
		TestingURLProtocol.responses["archiveofourown.org/series/9002?page=2"] = TestingURLProtocol.Response(
			statusCode: 200,
			data: Data(page2HTML.utf8)
		)

		await vm.retryRemainingImport()

		#expect(vm.unprocessedSeriesIDs.isEmpty)
		#expect(vm.unprocessedSeriesStartPage == 1)
		let requestedStrings = TestingURLProtocol.requestedURLs.map(\.absoluteString)
		#expect(requestedStrings.contains { $0.contains("/series/9002") && $0.contains("page=2") })
		#expect(!requestedStrings.contains { $0.contains("/series/9002") && !$0.contains("page=2") })
	}

	@Test("Single-work Smart Add records work authors rather than shelf name")
	func singleWorkSmartAddRecordsWorkAuthorsNotShelfName() async throws {
		clearAO3State()
		defer { clearAO3State() }

		let account = try makeTestAccount()
		let resolvedMeta = AO3LightweightMetadata.basic(
			title: "Author Attribution Story",
			authorNames: ["Beta Writer", "Alpha Writer"],
			wordCount: 3100
		)
		let vm = SmartAddViewModel(
			account: account,
			workFetcher: { _ in .success(resolvedMeta) }
		)
		vm.rawText = "https://archiveofourown.org/works/81234"
		vm.newShelfName = "Custom Reading Shelf"

		vm.startResolution()
		await vm.awaitResolutionForTesting()
		await vm.submit()

		let feed = try #require(vm.importedFeed)
		let articles = await account.fetchArticlesAsync(.feed(feed))
		let imported = try #require(articles.first(where: { $0.bookKey == "ao3-work:81234" }))
		#expect(SmartAddViewModel.recordedAuthorName(for: imported) == "Alpha Writer, Beta Writer")
		#expect(SmartAddViewModel.recordedAuthorName(for: imported) != "Custom Reading Shelf")

		let authorlessStatus = ArticleStatus(articleID: "no-author", read: false, starred: false, dateArrived: Date())
		let authorless = Article(accountID: account.accountID, articleID: "no-author", feedID: feed.feedID, uniqueID: "no-author", title: "No Author", contentHTML: nil, contentText: nil, markdown: nil, url: nil, externalURL: nil, summary: nil, imageURL: nil, datePublished: nil, dateModified: nil, authors: nil, bookKey: nil, status: authorlessStatus)
		#expect(SmartAddViewModel.recordedAuthorName(for: authorless) == nil)
	}
}

private actor ScriptedFetchGate {
	private(set) var startedIDs: [String] = []
	private var startedWaiters: [String: CheckedContinuation<Void, Never>] = [:]
	private var releaseWaiters: [String: CheckedContinuation<Void, Never>] = [:]
	private var preReleased: Set<String> = []

	func waitForRelease(_ id: String) async {
		startedIDs.append(id)
		if let waiter = startedWaiters.removeValue(forKey: id) {
			waiter.resume()
		}
		if preReleased.remove(id) != nil {
			return
		}
		await withCheckedContinuation { continuation in
			releaseWaiters[id] = continuation
		}
	}

	func waitUntilStarted(_ id: String) async {
		if startedIDs.contains(id) {
			return
		}
		await withCheckedContinuation { continuation in
			startedWaiters[id] = continuation
		}
	}

	func release(_ id: String) {
		if let waiter = releaseWaiters.removeValue(forKey: id) {
			waiter.resume()
		} else {
			preReleased.insert(id)
		}
	}
}

private actor AttemptCounter {
	private var count = 0
	func next() -> Int {
		count += 1
		return count
	}
}

extension SmartAddAndInspectorTests {
	@Test("ShelfInspectorViewModel 3-way sort mode, AO3 URL length validation, and fetched page range formatting")
	func shelfInspectorThreeWaySortAndHelpers() throws {
		let account = try makeTestAccount()
		let ao3URL = "https://archiveofourown.org/works?work_search%5Bsort_column%5D=kudos_count&tag_id=Original+Work"
		let settings = account.feedSettings(feedURL: ao3URL, feedID: "test-ao3-sort")
		let feed = Feed(account: account, url: ao3URL, settings: settings)
		let vm = ShelfInspectorViewModel(feed: feed, coordinator: nil)

		#expect(vm.supportsURLInferredSort == true)
		#expect(vm.sortMode == .fromURL)
		#expect(vm.resolvedSortSummary == "Kudos (Most First)")

		vm.sortMode = .global
		vm.applySortSelection()
		#expect(feed.timelineSortMode == .global)
		#expect(feed.timelineSortFieldRawValue == Feed.globalSortSentinel)

		vm.sortMode = .custom
		vm.sortField = .wordCount
		vm.sortDirection = .orderedAscending
		vm.applySortSelection()
		#expect(feed.timelineSortMode == .custom)
		#expect(feed.timelineSortField == .wordCount)
		#expect(feed.timelineSortDirection == .orderedAscending)

		vm.sortMode = .fromURL
		vm.applySortSelection()
		#expect(feed.timelineSortMode == .fromURL)
		#expect(feed.timelineSortFieldRawValue == nil)

		let oversized = "https://archiveofourown.org/works?work_search[query]=" + String(repeating: "a", count: 4100)
		let validation = vm.validateURL(oversized)
		#expect(validation.isValid == false)
		#expect(validation.isAO3Host == true)

		#expect(ShelfInspectorViewModel.formatFetchedPages([], totalPages: nil) == "None")
		#expect(ShelfInspectorViewModel.formatFetchedPages([1, 2, 3, 5], totalPages: 4280) == "Pages 1-3, 5 of 4,280")

		let mixedURL = "https://archiveofourown.org/works?commit=Sort+and+Filter&work_search[sort_column]=kudos_count&tag_id=Hakoda+*a*+Sokka+%28Avatar%29&page=2"
		let mixedValidation = vm.validateURL(mixedURL)
		#expect(mixedValidation.isValid == true)
		#expect(mixedValidation.didStripPageParameter == true)
		#expect(mixedValidation.canonicalURLString?.contains("page=") == false)
		#expect(mixedValidation.canonicalURLString?.contains("%2528") == false)
		#expect(mixedValidation.detectedSortLabel == "Kudos (Most First)")

		let otherURL = "https://archiveofourown.org/tags/Other/works"
		let otherFeed = account.createFeed(with: "Other", url: otherURL, feedID: otherURL, homePageURL: nil)
		account.addFeedToTreeAtTopLevel(otherFeed)
		let duplicateValidation = vm.validateURL(otherURL + "?page=3")
		#expect(duplicateValidation.isValid == false)
		#expect(duplicateValidation.errorMessage == "Another shelf already uses this URL.")
	}

	@Test("SmartAddViewModel.init parses initialText immediately and maps series auth failures to requiresSignIn")
	func smartAddInitParsesInitialTextAndSeriesAuthFailureMapsToRequiresSignIn() async throws {
		let account = try makeTestAccount()
		let vm = SmartAddViewModel(
			account: account,
			initialText: "https://archiveofourown.org/series/99999",
			seriesFetcher: { _ in .failure(.registrationRequired) },
			isConnected: { true }
		)

		#expect(vm.triageResult.oneTimeItems.count == 1)
		#expect(vm.selectedOneTimeIDs.count == 1)

		let seriesItem = try #require(vm.triageResult.oneTimeItems.first)
		vm.startResolution()
		await vm.awaitResolutionForTesting()

		if case .requiresSignIn = vm.resolvedItems[seriesItem.id] {
			// expected
		} else {
			Issue.record("Expected .requiresSignIn for restricted series, got \(String(describing: vm.resolvedItems[seriesItem.id]))")
		}
	}
}
