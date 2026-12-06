//
//  LibraryCleanupViewModel.swift
//  Nectar
//

import Foundation
import Account
import ArticlesDatabase

/// Snapshot of a single account's library cleanup report and shelf names,
/// decoupled from `Account` so tests can inject fixtures.
struct AccountCleanupSnapshot: Sendable {
	let accountID: String
	let shelfNamesByFeedID: [String: String]
	let report: LibraryCleanupReport
}

/// View model for the Library Cleanup Settings screen.
///
/// Surfaces the informational cross-shelf work count, and lists anthologies
/// and unfetchable works.
@MainActor
final class LibraryCleanupViewModel: ObservableObject {

	struct WorkEntry: Identifiable, Sendable {
		let id: String
		let title: String
		let shelfName: String
		let bookKey: String?
	}

	@Published private(set) var crossShelfBookKeyCount: Int = 0
	@Published private(set) var anthologyItems: [WorkEntry] = []
	@Published private(set) var unfetchableItems: [WorkEntry] = []
	@Published private(set) var isLoading = false

	var isEmpty: Bool {
		crossShelfBookKeyCount == 0
			&& anthologyItems.isEmpty
			&& unfetchableItems.isEmpty
	}

	private let fetchSnapshots: @Sendable () async -> [AccountCleanupSnapshot]

	init(
		fetchSnapshots: @escaping @Sendable () async -> [AccountCleanupSnapshot] = {
			await LibraryCleanupViewModel.defaultFetchSnapshots()
		}
	) {
		self.fetchSnapshots = fetchSnapshots
	}

	func reload() async {
		isLoading = true
		defer { isLoading = false }

		let snapshots = await fetchSnapshots()

		var crossCount = 0
		var anthologies = [WorkEntry]()
		var unfetchable = [WorkEntry]()
		let unknownShelf = NSLocalizedString("Unknown Shelf", comment: "Fallback shelf name in Library Cleanup")
		let untitledWork = NSLocalizedString("Untitled Work", comment: "Fallback work title in Library Cleanup")

		for snapshot in snapshots {
			let report = snapshot.report
			crossCount += report.crossFeedDuplicateBookKeysCount

			for item in report.anthologyRows {
				anthologies.append(WorkEntry(
					id: item.articleID,
					title: item.title ?? untitledWork,
					shelfName: snapshot.shelfNamesByFeedID[item.feedID] ?? unknownShelf,
					bookKey: item.bookKey
				))
			}

			for item in report.unfetchableRows {
				unfetchable.append(WorkEntry(
					id: item.articleID,
					title: item.title ?? untitledWork,
					shelfName: snapshot.shelfNamesByFeedID[item.feedID] ?? unknownShelf,
					bookKey: item.bookKey
				))
			}
		}

		crossShelfBookKeyCount = crossCount
		anthologyItems = anthologies.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
		unfetchableItems = unfetchable.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
	}

	// MARK: - Default AccountManager Implementations

	@MainActor
	private static func defaultFetchSnapshots() async -> [AccountCleanupSnapshot] {
		let accounts = AccountManager.shared.activeAccounts
		var snapshots = [AccountCleanupSnapshot]()
		for account in accounts {
			let feeds = account.flattenedFeeds()
			var shelfNames = [String: String]()
			for feed in feeds {
				shelfNames[feed.feedID] = feed.nameForDisplay
			}
			let report = await account.fetchLibraryCleanupReport(limit: 200)
			snapshots.append(AccountCleanupSnapshot(
				accountID: account.accountID,
				shelfNamesByFeedID: shelfNames,
				report: report
			))
		}
		return snapshots
	}
}
