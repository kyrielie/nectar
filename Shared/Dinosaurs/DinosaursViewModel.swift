//
//  DinosaursViewModel.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 6/1/26.
//

import Combine
import Foundation
import os
import Account
import AO3Kit
import ArticlesDatabase
import RSCore

enum DinosaurSortKey: String {

	case feedName
	case feedURL
	case accountName
	case lastArticleDate
	case lastResponseCode
}

struct DinosaurRow: Identifiable {

	let id: String
	let feed: Feed
	let account: Account
	let accountName: String
	let feedName: String
	let feedURL: String
	let lastArticleDate: Date?
	let lastResponseCode: Int?
}

struct StalledWorkRow: Identifiable, Sendable, Equatable {

	let id: String
	let articleID: String
	let accountID: String
	let accountName: String
	let feedID: String
	let shelfName: String
	let bookKey: String
	let title: String
	let lastUpdatedAt: Date
	let chapterCurrent: Int?
	let chapterTotal: Int?
	let ao3Link: String?

	var chapterProgressText: String? {
		guard let current = chapterCurrent else { return nil }
		let totalText = chapterTotal.map(String.init) ?? "?"
		return "\(current) / \(totalText)"
	}
}

@MainActor struct DinosaurDeletion {

	let feed: Feed
	let account: Account
	let containers: [Container]
}

@MainActor final class DinosaursViewModel: ObservableObject {

	enum Mode: String, CaseIterable, Identifiable {
		case shelves
		case works

		var id: String { rawValue }
	}

	static let shelfThresholdOptions = [3, 6, 12, 24]
	static let workThresholdOptions = [12, 24, 36]

	@Published var mode: Mode = .shelves
	@Published private(set) var rows = [DinosaurRow]()
	@Published private(set) var stalledWorkRows = [StalledWorkRow]()
	@Published private(set) var showAccountColumn = false
	@Published var monthThreshold = 6
	@Published var workMonthThreshold = 24
	@Published private(set) var checkingWorkIDs: Set<String> = []
	@Published private(set) var workStatusMessages: [String: String] = [:]
	private var sortDescriptor: NSSortDescriptor?

	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier!, category: "DinosaursViewModel")

	private let fetchStalledWorkRows: @Sendable (_ cutoffDate: Date) async -> (rows: [StalledWorkRow], showAccountColumn: Bool)
	private let performWorkUpdateCheck: @MainActor (_ row: StalledWorkRow) -> AO3UpdateCheckStart?
	nonisolated(unsafe) private var updateCheckObserver: NSObjectProtocol?

	init(
		fetchStalledWorkRows: @escaping @Sendable (_ cutoffDate: Date) async -> (rows: [StalledWorkRow], showAccountColumn: Bool) = { cutoffDate in
			await DinosaursViewModel.defaultFetchStalledWorkRows(cutoffDate: cutoffDate)
		},
		performWorkUpdateCheck: @escaping @MainActor (_ row: StalledWorkRow) -> AO3UpdateCheckStart? = { row in
			DinosaursViewModel.defaultPerformWorkUpdateCheck(row: row)
		}
	) {
		self.fetchStalledWorkRows = fetchStalledWorkRows
		self.performWorkUpdateCheck = performWorkUpdateCheck
		observeUpdateChecks()
	}

	deinit {
		if let updateCheckObserver {
			NotificationCenter.default.removeObserver(updateCheckObserver)
		}
	}

	func refresh() async {
		switch mode {
		case .shelves:
			await refreshShelves()
		case .works:
			await refreshStalledWorks()
		}
	}

	private func refreshShelves() async {
		let start = Date()
		defer {
			let elapsed = Date().timeIntervalSince(start)
			Self.logger.info("DinosaursViewModel refresh shelves: \(String(format: "%.3f", elapsed)) seconds, \(self.rows.count) rows")
		}
		let accounts = AccountManager.shared.activeAccounts
		let cutoffDate = Calendar.current.date(byAdding: .month, value: -monthThreshold, to: Date()) ?? .distantPast

		var newRows = [DinosaurRow]()
		for account in accounts {
			let latestDates = await account.fetchLastUpdateDates()
			for feed in account.flattenedFeeds() {
				let latestDate = latestDates[feed.feedID]
				guard let latestDate, latestDate < cutoffDate else {
					continue
				}
				newRows.append(DinosaurRow(
					id: feed.url + account.accountID,
					feed: feed,
					account: account,
					accountName: account.nameForDisplay,
					feedName: feed.nameForDisplay,
					feedURL: feed.url,
					lastArticleDate: latestDate,
					lastResponseCode: feed.lastResponseCode
				))
			}
		}

		rows = newRows
		showAccountColumn = accounts.count > 1
		applySort()
	}

	private func refreshStalledWorks() async {
		let cutoffDate = Calendar.current.date(byAdding: .month, value: -workMonthThreshold, to: Date()) ?? .distantPast
		let result = await fetchStalledWorkRows(cutoffDate)
		stalledWorkRows = result.rows
		showAccountColumn = result.showAccountColumn
	}

	func checkForUpdates(work: StalledWorkRow) {
		guard !checkingWorkIDs.contains(work.articleID) else { return }
		checkingWorkIDs.insert(work.articleID)
		workStatusMessages[work.articleID] = nil

		guard let startResult = performWorkUpdateCheck(work) else {
			checkingWorkIDs.remove(work.articleID)
			workStatusMessages[work.articleID] = "Unable to check this work for updates."
			return
		}
		if startResult != .started {
			checkingWorkIDs.remove(work.articleID)
			workStatusMessages[work.articleID] = Self.message(for: startResult)
		}
	}

	func clear() {
		rows = []
		stalledWorkRows = []
	}

	private func applySort() {
		let ascending = sortDescriptor?.ascending ?? true
		let key: DinosaurSortKey = {
			guard let rawKey = sortDescriptor?.key, let sortKey = DinosaurSortKey(rawValue: rawKey) else {
				return .feedName
			}
			return sortKey
		}()
		switch key {
		case .feedName:
			sortWithURLTiebreaker(ascending: ascending) { $0.feedName.localizedCaseInsensitiveCompare($1.feedName) }
		case .feedURL:
			rows.sort { compareStrings($0.feedURL, $1.feedURL, ascending: ascending) }
		case .accountName:
			sortWithURLTiebreaker(ascending: ascending) { $0.accountName.localizedCaseInsensitiveCompare($1.accountName) }
		case .lastArticleDate:
			sortWithURLTiebreaker(ascending: ascending) { compareOptionals($0.lastArticleDate, $1.lastArticleDate) }
		case .lastResponseCode:
			sortWithURLTiebreaker(ascending: ascending) { compareOptionals($0.lastResponseCode, $1.lastResponseCode) }
		}
	}

	func sortBy(_ key: DinosaurSortKey, ascending: Bool) {
		sortDescriptor = NSSortDescriptor(key: key.rawValue, ascending: ascending)
		applySort()
	}

	func deleteFeeds(at indexes: IndexSet) -> [DinosaurDeletion] {
		let feedsToDelete = indexes.compactMap { rows.indices.contains($0) ? rows[$0] : nil }
		let deletions = feedsToDelete.map { row in
			DinosaurDeletion(feed: row.feed, account: row.account, containers: row.account.existingContainers(withFeed: row.feed))
		}
		performDeletions(deletions)
		return deletions
	}

	func performDeletions(_ deletions: [DinosaurDeletion]) {
		for deletion in deletions {
			for container in deletion.containers {
				deletion.account.removeFeed(deletion.feed, from: container) { _ in }
			}
		}
	}

	func performRestorations(_ deletions: [DinosaurDeletion]) {
		for deletion in deletions {
			for container in deletion.containers {
				deletion.account.restoreFeed(deletion.feed, container: container) { _ in }
			}
		}
	}
}

private extension DinosaursViewModel {

	func sortWithURLTiebreaker(ascending: Bool, primary: (DinosaurRow, DinosaurRow) -> ComparisonResult) {
		rows.sort { lhs, rhs in
			let primaryResult = primary(lhs, rhs)
			let result: ComparisonResult = {
				if primaryResult == .orderedSame {
					return lhs.feedURL.localizedCaseInsensitiveCompare(rhs.feedURL)
				}
				return primaryResult
			}()
			return ascending ? result == .orderedAscending : result == .orderedDescending
		}
	}

	func observeUpdateChecks() {
		updateCheckObserver = NotificationCenter.default.addObserver(
			forName: .ao3UpdateCheckDidFinish,
			object: nil,
			queue: .main
		) { [weak self] note in
			guard let articleID = note.userInfo?[AO3ChapterFetchUserInfoKey.articleID] as? String,
			      let outcome = note.userInfo?[AO3ChapterFetchUserInfoKey.outcome] as? AO3UpdateCheckOutcome else {
				return
			}
			Task { @MainActor [weak self] in
				guard let self, self.checkingWorkIDs.contains(articleID) else { return }
				self.checkingWorkIDs.remove(articleID)
				self.workStatusMessages[articleID] = Self.message(for: outcome)
				if case .newChapters = outcome {
					await self.refreshStalledWorks()
				} else if case .refreshed = outcome {
					await self.refreshStalledWorks()
				}
			}
		}
	}

	@MainActor
	static func defaultFetchStalledWorkRows(cutoffDate: Date) async -> (rows: [StalledWorkRow], showAccountColumn: Bool) {
		let accounts = AccountManager.shared.activeAccounts
		var result = [StalledWorkRow]()
		for account in accounts {
			let shelfNamesByFeedID = Dictionary(
				uniqueKeysWithValues: account.flattenedFeeds().map { ($0.feedID, $0.nameForDisplay) }
			)
			let works = await account.fetchStalledWorks(olderThan: cutoffDate, limit: 200)
			for work in works {
				let ao3Link = work.url ?? work.externalURL ?? ao3URLString(fromBookKey: work.bookKey)
				result.append(StalledWorkRow(
					id: work.articleID,
					articleID: work.articleID,
					accountID: account.accountID,
					accountName: account.nameForDisplay,
					feedID: work.feedID,
					shelfName: shelfNamesByFeedID[work.feedID] ?? "Unknown Shelf",
					bookKey: work.bookKey,
					title: work.title ?? "Untitled Work",
					lastUpdatedAt: work.lastUpdatedAt,
					chapterCurrent: work.chapterCurrent,
					chapterTotal: work.chapterTotal,
					ao3Link: ao3Link
				))
			}
		}
		result.sort { $0.lastUpdatedAt < $1.lastUpdatedAt }
		return (result, accounts.count > 1)
	}

	@MainActor
	static func defaultPerformWorkUpdateCheck(row: StalledWorkRow) -> AO3UpdateCheckStart? {
		guard let account = AccountManager.shared.existingAccount(accountID: row.accountID),
		      let article = account.fetchArticles(.articleIDs([row.articleID])).first else {
			return nil
		}
		return AO3ChapterFetcher.shared.checkForUpdatesWithResult(for: article)
	}

	private static func ao3URLString(fromBookKey bookKey: String) -> String? {
		guard bookKey.hasPrefix("ao3-work:") else { return nil }
		let workID = String(bookKey.dropFirst("ao3-work:".count))
		return workID.isEmpty ? nil : "https://archiveofourown.org/works/\(workID)"
	}

	private static func message(for start: AO3UpdateCheckStart) -> String {
		switch start {
		case .started: return ""
		case .inFlight: return "Already checking for updates."
		case .throttled: return "Please wait before checking again."
		case .anthologyUnsupported: return "Anthologies can’t be checked individually."
		case .noWorkID: return "This work has no AO3 link to check."
		case .pendingUpdate: return "An update is already waiting for your review."
		case .updatesDisabled: return "AO3 update checks are turned off in Settings."
		}
	}

	private static func message(for outcome: AO3UpdateCheckOutcome) -> String {
		switch outcome {
		case .newChapters(let added):
			return added == 1 ? "1 new chapter downloaded." : "\(added) new chapters downloaded."
		case .upToDate: return "No new updates."
		case .refreshed: return "Work metadata updated."
		case .heldForReview: return "An update is waiting for your review."
		case .failed(let message, let workMissing):
			return workMissing ? "Not found on AO3." : "Couldn’t check: \(message)"
		}
	}
}
