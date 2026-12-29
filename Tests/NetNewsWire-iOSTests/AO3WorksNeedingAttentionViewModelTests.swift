//
//  AO3WorksNeedingAttentionViewModelTests.swift
//  NetNewsWire-iOSTests
//
//  Row state precedence, merge/sort/trim in refresh(), and the retry and
//  clear-content flows. Data and actions are injected closures, so no
//  database, account or network is involved.
//

import Combine
import Testing
import Foundation
import AO3Kit
import ArticlesDatabase
@testable import Nectar

@MainActor @Suite(.serialized) struct AO3WorksNeedingAttentionViewModelTests {

	private static let base = Date(timeIntervalSince1970: 1_700_000_000)

	private static func info(
		_ articleID: String,
		title: String? = "Title",
		pendingAt: Date? = nil,
		regressionAt: Date? = nil,
		missingAt: Date? = nil,
		hasPending: Bool = false
	) -> ArticleAttentionInfo {
		ArticleAttentionInfo(articleID: articleID, title: title, bookKey: nil, pendingUpdateDetectedAt: pendingAt, wordCountRegressionFlaggedAt: regressionAt, ao3ConfirmedMissingAt: missingAt, hasPendingUpdate: hasPending)
	}

	private final class Recorder {
		var data = [AO3WorksNeedingAttentionViewModel.AccountInfo]()
		var retried = [String]()
		var cleared = [String]()
		var retryOutcome = AO3AttentionRetryOutcome.started
		var onRetry: (() -> Void)?
	}

	private func makeModel(_ recorder: Recorder) -> AO3WorksNeedingAttentionViewModel {
		AO3WorksNeedingAttentionViewModel(
			fetchAttention: { recorder.data },
			retryWork: { row in
				recorder.retried.append(row.articleID)
				recorder.onRetry?()
				return recorder.retryOutcome
			},
			clearWorkContent: { row in
				recorder.cleared.append(row.articleID)
			}
		)
	}

	// MARK: - Row state

	@Test func pendingUpdateWinsOverEveryOtherFlag() throws {
		let row = try #require(AO3AttentionRowData.make(accountID: "a", info: Self.info("1", pendingAt: Self.base, regressionAt: Self.base.addingTimeInterval(10), missingAt: Self.base.addingTimeInterval(20), hasPending: true)))

		#expect(row.state == .pendingUpdate)
		#expect(row.date == Self.base)
	}

	@Test func notFoundWinsOverRegression() throws {
		let missingAt = Self.base.addingTimeInterval(5)
		let row = try #require(AO3AttentionRowData.make(accountID: "a", info: Self.info("1", regressionAt: Self.base, missingAt: missingAt)))

		#expect(row.state == .notFound)
		#expect(row.date == missingAt)
	}

	@Test func regressionAlone() throws {
		let row = try #require(AO3AttentionRowData.make(accountID: "a", info: Self.info("1", regressionAt: Self.base)))

		#expect(row.state == .regressionFlagged)
		#expect(row.date == Self.base)
	}

	@Test func noFlagMakesNoRow() {
		#expect(AO3AttentionRowData.make(accountID: "a", info: Self.info("1")) == nil)
	}

	@Test func missingTitleFallsBackToUntitled() throws {
		for title in [nil, ""] as [String?] {
			let row = try #require(AO3AttentionRowData.make(accountID: "a", info: Self.info("1", title: title, missingAt: Self.base)))
			#expect(row.title == NSLocalizedString("Untitled", comment: "Article title"))
		}
	}

	@Test func rowIDIncludesTheAccount() throws {
		let first = try #require(AO3AttentionRowData.make(accountID: "a", info: Self.info("1", missingAt: Self.base)))
		let second = try #require(AO3AttentionRowData.make(accountID: "b", info: Self.info("1", missingAt: Self.base)))

		#expect(first.id != second.id)
	}

	// MARK: - refresh

	@Test func hasLoadedFlipsAfterTheFirstRefresh() async {
		let recorder = Recorder()
		let model = makeModel(recorder)
		#expect(!model.hasLoaded)

		await model.refresh()

		#expect(model.hasLoaded)
		#expect(model.rows.isEmpty)
	}

	@Test func refreshMergesAccountsNewestFirst() async {
		let recorder = Recorder()
		recorder.data = [
			("a", [Self.info("old", missingAt: Self.base), Self.info("newest", missingAt: Self.base.addingTimeInterval(300))]),
			("b", [Self.info("middle", regressionAt: Self.base.addingTimeInterval(100))])
		]
		let model = makeModel(recorder)

		await model.refresh()

		#expect(model.rows.map(\.articleID) == ["newest", "middle", "old"])
		#expect(model.rows.map(\.accountID) == ["a", "b", "a"])
	}

	@Test func refreshTrimsToTheDisplayLimitKeepingTheNewest() async {
		let recorder = Recorder()
		let infos = (0..<130).map { Self.info("w\($0)", missingAt: Self.base.addingTimeInterval(Double($0))) }
		recorder.data = [("a", infos)]
		let model = makeModel(recorder)

		await model.refresh()

		#expect(model.rows.count == model.displayLimit)
		#expect(model.rows.first?.articleID == "w129")
		#expect(model.rows.last?.articleID == "w30")
	}

	// MARK: - retry

	@Test func retryStartedSetsNoticeAndReloads() async throws {
		let recorder = Recorder()
		recorder.data = [("a", [Self.info("1", missingAt: Self.base)])]
		recorder.onRetry = { recorder.data = [("a", [])] }
		let model = makeModel(recorder)
		await model.refresh()
		let row = try #require(model.rows.first)

		await model.retryNow(row)

		#expect(recorder.retried == ["1"])
		#expect(model.notice != nil)
		#expect(model.rows.isEmpty)
	}

	@Test func retryNoticesDifferByOutcome() async throws {
		let recorder = Recorder()
		recorder.data = [("a", [Self.info("1", missingAt: Self.base)])]
		let model = makeModel(recorder)
		await model.refresh()
		let row = try #require(model.rows.first)

		var notices = [String]()
		for outcome in [AO3AttentionRetryOutcome.started, .notStarted, .unavailable] {
			recorder.retryOutcome = outcome
			model.notice = nil
			await model.retryNow(row)
			notices.append(try #require(model.notice))
		}

		#expect(Set(notices).count == 3)
	}

	// MARK: - clear content

	@Test func clearContentRemovesOnlyThatRow() async throws {
		let recorder = Recorder()
		recorder.data = [("a", [Self.info("1", missingAt: Self.base), Self.info("2", missingAt: Self.base.addingTimeInterval(1))])]
		let model = makeModel(recorder)
		await model.refresh()
		let row = try #require(model.rows.first { $0.articleID == "1" })

		await model.clearContent(row)

		#expect(recorder.cleared == ["1"])
		#expect(model.rows.map(\.articleID) == ["2"])
	}

	// MARK: - Invalidation contract

	/// The screen is driven by `@StateObject`, so published changes must
	/// announce themselves through `objectWillChange` (what `@Observable` did per property).
	@Test func publishedChangesSendObjectWillChange() async {
		let recorder = Recorder()
		recorder.data = [("a", [Self.info("1", pendingAt: Self.base, hasPending: true)])]
		let model = makeModel(recorder)
		var changeCount = 0
		let subscription = model.objectWillChange.sink { changeCount += 1 }
		defer { subscription.cancel() }

		model.notice = "Changed"
		#expect(changeCount == 1)

		await model.refresh()
		#expect(changeCount > 1)
		#expect(!model.rows.isEmpty)
	}

	@Test func isAmbrosiaItemPropagatesAndExportEPUBReturnsURL() async throws {
		let recorder = Recorder()
		let ambrosiaInfo = ArticleAttentionInfo(
			articleID: "amb-1",
			title: "Ambrosia Work",
			bookKey: "ao3-work:999",
			pendingUpdateDetectedAt: nil,
			wordCountRegressionFlaggedAt: nil,
			ao3ConfirmedMissingAt: Self.base,
			hasPendingUpdate: false,
			isAmbrosiaItem: true
		)
		recorder.data = [("a", [ambrosiaInfo])]
		let expectedURL = URL(fileURLWithPath: "/tmp/test.epub")
		let model = AO3WorksNeedingAttentionViewModel(
			fetchAttention: { recorder.data },
			retryWork: { _ in .started },
			clearWorkContent: { _ in },
			exportWorkEPUB: { row in row.articleID == "amb-1" ? expectedURL : nil }
		)

		await model.refresh()
		let row = try #require(model.rows.first)
		#expect(row.isAmbrosiaItem)

		let url = await model.exportEPUB(row)
		#expect(url == expectedURL)
	}

	@Test func retryNowWhenOfflineSetsOfflineNoticeWithoutCallingRetryWork() async throws {
		let recorder = Recorder()
		let row = try #require(AO3AttentionRowData.make(accountID: "a", info: Self.info("1", missingAt: Self.base)))
		let model = AO3WorksNeedingAttentionViewModel(
			fetchAttention: { recorder.data },
			retryWork: { r in
				recorder.retried.append(r.articleID)
				return .started
			},
			clearWorkContent: { _ in },
			isConnected: { false }
		)

		await model.retryNow(row)

		#expect(recorder.retried.isEmpty)
		#expect(model.notice?.contains("offline") == true)
	}

	@Test func retryNowUpdatesNoticeWhenChapterFetchFailureNotificationPosts() async throws {
		let recorder = Recorder()
		let row = try #require(AO3AttentionRowData.make(accountID: "a", info: Self.info("42", missingAt: Self.base)))
		let model = AO3WorksNeedingAttentionViewModel(
			fetchAttention: { recorder.data },
			retryWork: { _ in .started },
			clearWorkContent: { _ in },
			isConnected: { true }
		)

		await model.retryNow(row)
		NotificationCenter.default.post(
			name: .ao3ChapterFetchDidFail,
			object: nil,
			userInfo: [
				AO3ChapterFetchUserInfoKey.articleID: "42",
				AO3ChapterFetchUserInfoKey.message: "Offline test failure"
			]
		)
		try await Task.sleep(nanoseconds: 50_000_000)

		#expect(model.notice == "Offline test failure")
	}

	@Test func backToBackRetriesTrackBothArticleIDsForFailureNotifications() async throws {
		let recorder = Recorder()
		let first = try #require(AO3AttentionRowData.make(accountID: "a", info: Self.info("first-id", missingAt: Self.base)))
		let second = try #require(AO3AttentionRowData.make(accountID: "a", info: Self.info("second-id", missingAt: Self.base)))
		let model = AO3WorksNeedingAttentionViewModel(
			fetchAttention: { recorder.data },
			retryWork: { _ in .started },
			clearWorkContent: { _ in },
			isConnected: { true }
		)

		await model.retryNow(first)
		await model.retryNow(second)

		NotificationCenter.default.post(
			name: .ao3ChapterFetchDidFail,
			object: nil,
			userInfo: [
				AO3ChapterFetchUserInfoKey.articleID: "first-id",
				AO3ChapterFetchUserInfoKey.message: "First work failed"
			]
		)
		try await Task.sleep(nanoseconds: 50_000_000)

		#expect(model.notice == "First work failed")
	}

	@Test func overlappingRefreshDropsStaleResult() async {
		var callIndex = 0
		var firstContinuation: CheckedContinuation<[AO3WorksNeedingAttentionViewModel.AccountInfo], Never>?

		let model = AO3WorksNeedingAttentionViewModel(
			fetchAttention: {
				callIndex += 1
				if callIndex == 1 {
					return await withCheckedContinuation { continuation in
						firstContinuation = continuation
					}
				}
				return [("a", [Self.info("fresh", missingAt: Self.base)])]
			},
			retryWork: { _ in .started },
			clearWorkContent: { _ in },
			isConnected: { true }
		)

		let firstTask = Task { await model.refresh() }
		await Task.yield()
		let secondTask = Task { await model.refresh() }
		await secondTask.value
		#expect(model.rows.map(\.articleID) == ["fresh"])

		firstContinuation?.resume(returning: [("a", [Self.info("stale", missingAt: Self.base)])])
		await firstTask.value
		#expect(model.rows.map(\.articleID) == ["fresh"])
	}

	@Test func libraryCleanupOverlappingReloadDropsStaleResult() async {
		final class Gate: @unchecked Sendable {
			var callCount = 0
			var firstContinuation: CheckedContinuation<[AccountCleanupSnapshot], Never>?
		}
		let gate = Gate()

		let model = LibraryCleanupViewModel(fetchSnapshots: {
			let call = await MainActor.run { () -> Int in
				gate.callCount += 1
				return gate.callCount
			}
			if call == 1 {
				return await withCheckedContinuation { continuation in
					Task { @MainActor in
						gate.firstContinuation = continuation
					}
				}
			}
			return [AccountCleanupSnapshot(
				accountID: "a",
				shelfNamesByFeedID: [:],
				report: LibraryCleanupReport(
					sameFeedDuplicates: [],
					crossFeedDuplicateBookKeysCount: 1,
					anthologyRows: [],
					unfetchableRows: [],
					orphanedWorkCount: 2,
					orphanedStoredContentBytes: 2048
				)
			)]
		})

		let firstTask = Task { await model.reload() }
		try? await Task.sleep(nanoseconds: 20_000_000)
		let secondTask = Task { await model.reload() }
		await secondTask.value
		#expect(model.orphanedWorkCount == 2)
		#expect(!model.isLoading)

		gate.firstContinuation?.resume(returning: [AccountCleanupSnapshot(
			accountID: "a",
			shelfNamesByFeedID: [:],
			report: LibraryCleanupReport(
				sameFeedDuplicates: [],
				crossFeedDuplicateBookKeysCount: 99,
				anthologyRows: [],
				unfetchableRows: [],
				orphanedWorkCount: 99,
				orphanedStoredContentBytes: 99999
			)
		)])
		await firstTask.value
		#expect(model.orphanedWorkCount == 2)
		#expect(model.crossShelfBookKeyCount == 1)
	}
}
