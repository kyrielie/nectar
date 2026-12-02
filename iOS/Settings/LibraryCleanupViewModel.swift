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
/// Groups same-shelf duplicate works by shelf so the user can collapse extra
/// copies via `deduplicateArticlesAsync(feedID:)`, surfaces the informational
/// cross-shelf duplicate count, and lists anthologies and unfetchable works.
@MainActor
final class LibraryCleanupViewModel: ObservableObject {

	struct ShelfDuplicateGroup: Identifiable, Sendable {
		var id: String { "\(accountID)|\(feedID)" }
		let accountID: String
		let feedID: String
		let shelfName: String
		let groups: [LibraryCleanupDuplicateGroup]

		var extraCopiesCount: Int {
			groups.reduce(0) { $0 + max(0, $1.rows.count - 1) }
		}
	}

	struct WorkEntry: Identifiable, Sendable {
		let id: String
		let title: String
		let shelfName: String
		let bookKey: String?
	}

	@Published private(set) var sameShelfGroups: [ShelfDuplicateGroup] = []
	@Published private(set) var crossShelfBookKeyCount: Int = 0
	@Published private(set) var anthologyItems: [WorkEntry] = []
	@Published private(set) var unfetchableItems: [WorkEntry] = []
	@Published private(set) var isLoading = false
	@Published private(set) var removingShelfIDs: Set<String> = []

	var isEmpty: Bool {
		sameShelfGroups.isEmpty
			&& crossShelfBookKeyCount == 0
			&& anthologyItems.isEmpty
			&& unfetchableItems.isEmpty
	}

	private let fetchSnapshots: @Sendable () async -> [AccountCleanupSnapshot]
	private let deduplicateShelf: @Sendable (_ accountID: String, _ feedID: String) async -> Void

	init(
		fetchSnapshots: @escaping @Sendable () async -> [AccountCleanupSnapshot] = {
			await LibraryCleanupViewModel.defaultFetchSnapshots()
		},
		deduplicateShelf: @escaping @Sendable (_ accountID: String, _ feedID: String) async -> Void = { accountID, feedID in
			await LibraryCleanupViewModel.defaultDeduplicateShelf(accountID: accountID, feedID: feedID)
		}
	) {
		self.fetchSnapshots = fetchSnapshots
		self.deduplicateShelf = deduplicateShelf
	}

	func reload() async {
		isLoading = true
		defer { isLoading = false }

		let snapshots = await fetchSnapshots()

		var shelfGroups = [ShelfDuplicateGroup]()
		var crossCount = 0
		var anthologies = [WorkEntry]()
		var unfetchable = [WorkEntry]()

		for snapshot in snapshots {
			let report = snapshot.report
			crossCount += report.crossFeedDuplicateBookKeysCount

			let groupedByFeed = Dictionary(grouping: report.sameFeedDuplicates, by: \.feedID)
			for (feedID, groups) in groupedByFeed {
				let shelfName = snapshot.shelfNamesByFeedID[feedID] ?? "Unknown Shelf"
				shelfGroups.append(ShelfDuplicateGroup(
					accountID: snapshot.accountID,
					feedID: feedID,
					shelfName: shelfName,
					groups: groups.sorted { ($0.title ?? "") < ($1.title ?? "") }
				))
			}

			for item in report.anthologyRows {
				anthologies.append(WorkEntry(
					id: item.articleID,
					title: item.title ?? "Untitled Work",
					shelfName: snapshot.shelfNamesByFeedID[item.feedID] ?? "Unknown Shelf",
					bookKey: item.bookKey
				))
			}

			for item in report.unfetchableRows {
				unfetchable.append(WorkEntry(
					id: item.articleID,
					title: item.title ?? "Untitled Work",
					shelfName: snapshot.shelfNamesByFeedID[item.feedID] ?? "Unknown Shelf",
					bookKey: item.bookKey
				))
			}
		}

		sameShelfGroups = shelfGroups.sorted { $0.shelfName.localizedCaseInsensitiveCompare($1.shelfName) == .orderedAscending }
		crossShelfBookKeyCount = crossCount
		anthologyItems = anthologies.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
		unfetchableItems = unfetchable.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
	}

	func removeExtraCopies(for shelfGroup: ShelfDuplicateGroup) async {
		let key = shelfGroup.id
		guard !removingShelfIDs.contains(key) else { return }
		removingShelfIDs.insert(key)
		defer { removingShelfIDs.remove(key) }

		await deduplicateShelf(shelfGroup.accountID, shelfGroup.feedID)
		await reload()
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

	@MainActor
	private static func defaultDeduplicateShelf(accountID: String, feedID: String) async {
		guard let account = AccountManager.shared.existingAccount(accountID: accountID) else {
			return
		}
		await account.deduplicateArticlesAsync(feedID: feedID)
	}
}
