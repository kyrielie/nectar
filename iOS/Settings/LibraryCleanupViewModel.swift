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
/// Surfaces orphaned works (not currently on any shelf), cross-shelf work count,
/// anthologies, and unfetchable works, and allows clearing stored work text
/// without ever deleting work rows or metadata.
@MainActor
final class LibraryCleanupViewModel: ObservableObject {

	struct WorkEntry: Identifiable, Sendable {
		let id: String
		let accountID: String
		let title: String
		let shelfName: String
		let bookKey: String?
	}

	@Published private(set) var orphanedWorkCount: Int = 0
	@Published private(set) var orphanedStoredContentBytes: Int = 0
	@Published private(set) var crossShelfBookKeyCount: Int = 0
	@Published private(set) var anthologyItems: [WorkEntry] = []
	@Published private(set) var unfetchableItems: [WorkEntry] = []
	@Published private(set) var isLoading = false
	@Published private(set) var statusMessage: String?

	var isEmpty: Bool {
		orphanedWorkCount == 0
			&& crossShelfBookKeyCount == 0
			&& anthologyItems.isEmpty
			&& unfetchableItems.isEmpty
	}

	private let fetchSnapshots: @Sendable () async -> [AccountCleanupSnapshot]
	private var reloadGeneration: UInt64 = 0

	init(
		fetchSnapshots: @escaping @Sendable () async -> [AccountCleanupSnapshot] = {
			await LibraryCleanupViewModel.defaultFetchSnapshots()
		}
	) {
		self.fetchSnapshots = fetchSnapshots
	}

	func reload() async {
		reloadGeneration &+= 1
		let generation = reloadGeneration
		isLoading = true
		defer {
			if generation == reloadGeneration {
				isLoading = false
			}
		}

		let snapshots = await fetchSnapshots()
		guard generation == reloadGeneration, !Task.isCancelled else { return }

		var orphanCount = 0
		var orphanBytes = 0
		var crossCount = 0
		var anthologies = [WorkEntry]()
		var unfetchable = [WorkEntry]()
		let unknownShelf = NSLocalizedString("Not on Any Shelf", comment: "Fallback shelf name in Library Cleanup for orphaned works")
		let untitledWork = NSLocalizedString("Untitled Work", comment: "Fallback work title in Library Cleanup")

		for snapshot in snapshots {
			let report = snapshot.report
			orphanCount += report.orphanedWorkCount
			orphanBytes += report.orphanedStoredContentBytes
			crossCount += report.crossFeedDuplicateBookKeysCount

			for item in report.anthologyRows {
				anthologies.append(WorkEntry(
					id: item.articleID,
					accountID: snapshot.accountID,
					title: item.title ?? untitledWork,
					shelfName: snapshot.shelfNamesByFeedID[item.feedID] ?? unknownShelf,
					bookKey: item.bookKey
				))
			}

			for item in report.unfetchableRows {
				unfetchable.append(WorkEntry(
					id: item.articleID,
					accountID: snapshot.accountID,
					title: item.title ?? untitledWork,
					shelfName: snapshot.shelfNamesByFeedID[item.feedID] ?? unknownShelf,
					bookKey: item.bookKey
				))
			}
		}

		orphanedWorkCount = orphanCount
		orphanedStoredContentBytes = orphanBytes
		crossShelfBookKeyCount = crossCount
		anthologyItems = anthologies.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
		unfetchableItems = unfetchable.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
	}

	func clearStoredText(for entry: WorkEntry) async {
		guard let account = AccountManager.shared.existingAccount(accountID: entry.accountID) else { return }
		await account.clearContent(articleIDs: [entry.id])
		statusMessage = String(format: NSLocalizedString("Cleared stored text for \"%@\". Work metadata and state are preserved.", comment: "Cleared stored text confirmation"), entry.title)
		await reload()
	}

	func clearAllOrphanedStoredText() async {
		var clearedTotal = 0
		for account in AccountManager.shared.activeAccounts {
			clearedTotal += await account.clearContentForOrphanedWorks()
		}
		statusMessage = String(format: NSLocalizedString("Cleared stored text from %d unshelved work(s). All work entries and metadata remain preserved.", comment: "Cleared orphaned text confirmation"), clearedTotal)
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
}
