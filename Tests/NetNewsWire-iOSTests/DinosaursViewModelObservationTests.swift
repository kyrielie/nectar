//
//  DinosaursViewModelObservationTests.swift
//  NetNewsWire-iOSTests
//
//  `DinosaursView` owns its model with `@StateObject`, so a change to the
//  published `monthThreshold` (bound to the picker) must announce itself
//  through `objectWillChange`. This pins the invalidation contract that
//  `@Observable` used to provide.
//

import Combine
import Foundation
import Testing
@testable import Nectar

@MainActor @Suite struct DinosaursViewModelObservationTests {

	@Test func monthThresholdChangeSendsObjectWillChange() {
		let model = DinosaursViewModel()
		var changeCount = 0
		let subscription = model.objectWillChange.sink { changeCount += 1 }
		defer { subscription.cancel() }

		model.monthThreshold = 12

		#expect(changeCount == 1)
		#expect(model.monthThreshold == 12)
	}

	@Test func stalledWorksModeLoadsInjectedWorksWithoutTouchingAO3() async {
		let work = StalledWorkRow(
			id: "art-1",
			articleID: "art-1",
			accountID: "acct-1",
			accountName: "Local",
			feedID: "feed-1",
			shelfName: "Bookmarks",
			bookKey: "ao3-work:12345",
			title: "Long Unfinished Fic",
			lastUpdatedAt: Date(timeIntervalSince1970: 1_600_000_000),
			chapterCurrent: 4,
			chapterTotal: 12,
			ao3Link: "https://archiveofourown.org/works/12345"
		)

		var checkedCalled = false
		let model = DinosaursViewModel(
			fetchStalledWorkRows: { _ in ([work], false) },
			performWorkUpdateCheck: { _ in
				checkedCalled = true
				return .started
			}
		)

		model.mode = .works
		await model.refresh()

		#expect(model.stalledWorkRows == [work])
		#expect(work.chapterProgressText == "4 / 12")
		#expect(!checkedCalled)

		await model.checkForUpdates(work: work)
		#expect(checkedCalled)
		#expect(model.checkingWorkIDs.contains("art-1"))
	}
}
