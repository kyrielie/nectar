//
//  AO3WorksNeedingAttentionViewModel.swift
//  NetNewsWire-iOS
//
//  Backs the AO3 Works Needing Attention screen: works with a pending
//  content update, a feed-derived word-count regression flag, or a
//  confirmed-missing flag. Modeled on ManageStorageViewModel: `refresh()`
//  gathers a bounded list per account, merges it newest first, and trims it.
//
//  Every source of data and every action is an injected closure, so tests
//  need no database, accounts or network.
//
//  See docs/ao3-works-needing-attention.md.
//

import Foundation
import Combine
import Account
import AO3Kit
import ArticlesDatabase
import RSWeb

enum AO3AttentionState: Sendable, Equatable {
	/// An unresolved pending content update waiting for the person to
	/// review it. Wins over the other states, since reviewing it is the
	/// next step and refetching is blocked until then.
	case pendingUpdate
	/// AO3 confirmed the work missing (HTTP 404/410 or its explicit
	/// not-found copy).
	case notFound
	/// A feed report claimed far fewer words than the stored text, so
	/// auto-fetch is paused for this work.
	case regressionFlagged
}

struct AO3AttentionRowData: Identifiable, Equatable, Sendable {
	let accountID: String
	let articleID: String
	let title: String
	let state: AO3AttentionState
	/// When the state's flag was set, used for sorting and display.
	let date: Date
	let isAmbrosiaItem: Bool

	init(accountID: String, articleID: String, title: String, state: AO3AttentionState, date: Date, isAmbrosiaItem: Bool = false) {
		self.accountID = accountID
		self.articleID = articleID
		self.title = title
		self.state = state
		self.date = date
		self.isAmbrosiaItem = isAmbrosiaItem
	}

	var id: String { "\(accountID)|\(articleID)" }

	/// nil when `info` carries no flag at all, which the query never
	/// returns but a caller could construct.
	static func make(accountID: String, info: ArticleAttentionInfo) -> AO3AttentionRowData? {
		let state: AO3AttentionState
		let date: Date?
		if info.hasPendingUpdate {
			state = .pendingUpdate
			date = info.pendingUpdateDetectedAt ?? info.ao3ConfirmedMissingAt ?? info.wordCountRegressionFlaggedAt
		} else if let missingAt = info.ao3ConfirmedMissingAt {
			state = .notFound
			date = missingAt
		} else if let flaggedAt = info.wordCountRegressionFlaggedAt {
			state = .regressionFlagged
			date = flaggedAt
		} else {
			return nil
		}
		let title = info.title?.isEmpty == false ? info.title! : NSLocalizedString("Untitled", comment: "Article title")
		return AO3AttentionRowData(accountID: accountID, articleID: info.articleID, title: title, state: state, date: date ?? .distantPast, isAmbrosiaItem: info.isAmbrosiaItem)
	}
}

/// What happened when the person asked to retry a work.
enum AO3AttentionRetryOutcome: Sendable, Equatable {
	/// A fetch started.
	case started
	/// Nothing started: the 60 second floor swallowed it, the work is not
	/// allowed to fetch from AO3 (an Ambrosia work with updates off), or it
	/// has no single AO3 page to fetch.
	case notStarted
	/// The account or article no longer exists.
	case unavailable
}

@MainActor final class AO3WorksNeedingAttentionViewModel: ObservableObject {

	typealias AccountInfo = (accountID: String, info: [ArticleAttentionInfo])

	@Published private(set) var rows = [AO3AttentionRowData]()
	@Published private(set) var hasLoaded = false
	/// A message for the person after Retry Now, or nil.
	@Published var notice: String?

	let displayLimit = 100
	private static let perAccountFetchLimit = 200

	private let fetchAttention: @MainActor () async -> [AccountInfo]
	private let retryWork: @MainActor (AO3AttentionRowData) async -> AO3AttentionRetryOutcome
	private let clearWorkContent: @MainActor (AO3AttentionRowData) async -> Void
	private let exportWorkEPUB: @MainActor (AO3AttentionRowData) async -> URL?
	private let isConnected: @MainActor () -> Bool
	private let observerBag = ObserverBag()
	private var activeRetryArticleIDs = Set<String>()
	private var refreshGeneration: UInt64 = 0

	init(
		fetchAttention: (@MainActor () async -> [AccountInfo])? = nil,
		retryWork: (@MainActor (AO3AttentionRowData) async -> AO3AttentionRetryOutcome)? = nil,
		clearWorkContent: (@MainActor (AO3AttentionRowData) async -> Void)? = nil,
		exportWorkEPUB: (@MainActor (AO3AttentionRowData) async -> URL?)? = nil,
		isConnected: (@MainActor () -> Bool)? = nil
	) {
		let limit = Self.perAccountFetchLimit
		self.fetchAttention = fetchAttention ?? {
			var result = [AccountInfo]()
			for account in AccountManager.shared.sortedAccounts {
				result.append((account.accountID, await account.fetchAO3AttentionInfo(limit: limit)))
			}
			return result
		}
		self.retryWork = retryWork ?? Self.defaultRetry
		self.clearWorkContent = clearWorkContent ?? Self.defaultClearContent
		self.exportWorkEPUB = exportWorkEPUB ?? Self.defaultExportEPUB
		self.isConnected = isConnected ?? { NetworkMonitor.shared.isConnected }

		observerBag.observeOnMain(name: .ao3ChapterFetchDidFail) { [weak self] note in
			guard let self,
			      let articleID = note.userInfo?[AO3ChapterFetchUserInfoKey.articleID] as? String,
			      self.activeRetryArticleIDs.remove(articleID) != nil else { return }
			let message = note.userInfo?[AO3ChapterFetchUserInfoKey.message] as? String
			self.notice = message ?? NSLocalizedString("Couldn't reach AO3 for this work.", comment: "Works Needing Attention: retry failed")
		}

		observerBag.observeOnMain(name: .ao3UpdateCheckDidFinish) { [weak self] note in
			guard let self,
			      let articleID = note.userInfo?[AO3ChapterFetchUserInfoKey.articleID] as? String,
			      self.activeRetryArticleIDs.remove(articleID) != nil else { return }
			Task { @MainActor [weak self] in
				await self?.refresh()
			}
		}
	}

	/// Reloads every account's list, merged newest first and trimmed to
	/// `displayLimit`. `Self.perAccountFetchLimit` applies per account before the
	/// merge, so one large account cannot starve a smaller one.
	func refresh() async {
		refreshGeneration &+= 1
		let generation = refreshGeneration
		var all = [AO3AttentionRowData]()
		for entry in await fetchAttention() {
			all.append(contentsOf: entry.info.compactMap { AO3AttentionRowData.make(accountID: entry.accountID, info: $0) })
		}
		guard generation == refreshGeneration, !Task.isCancelled else { return }
		all.sort { $0.date > $1.date }
		if all.count > displayLimit {
			all.removeLast(all.count - displayLimit)
		}
		rows = all
		hasLoaded = true
	}

	/// Clears the work's flags and asks the fetcher to check it now, then
	/// reloads the list and sets `notice` to say what happened. Not offered
	/// for a pending update, which `AO3ChapterFetcher.checkForUpdates`
	/// refuses until it is reviewed.
	func retryNow(_ row: AO3AttentionRowData) async {
		guard isConnected() else {
			activeRetryArticleIDs.remove(row.articleID)
			notice = NSLocalizedString("You're offline. Connect to the internet to check AO3 for this work.", comment: "Works Needing Attention: offline retry notice")
			return
		}
		activeRetryArticleIDs.insert(row.articleID)
		let outcome = await retryWork(row)
		switch outcome {
		case .started:
			notice = NSLocalizedString("Nectar is checking AO3 for this work now.", comment: "Works Needing Attention: retry started")
		case .notStarted:
			activeRetryArticleIDs.remove(row.articleID)
			notice = NSLocalizedString("Nothing was started. A check may already be in progress, or this work isn't set to fetch updates from AO3.", comment: "Works Needing Attention: retry did not start")
		case .unavailable:
			activeRetryArticleIDs.remove(row.articleID)
			notice = NSLocalizedString("This work is no longer available.", comment: "Works Needing Attention: account or article is gone")
		}
		await refresh()
	}

	/// Clears the work's stored content, same Account call Manage Storage
	/// uses, and drops the row without a full reload.
	func clearContent(_ row: AO3AttentionRowData) async {
		await clearWorkContent(row)
		rows.removeAll { $0.id == row.id }
	}

	/// Exports the work's locally stored content as an EPUB3 file.
	func exportEPUB(_ row: AO3AttentionRowData) async -> URL? {
		guard let url = await exportWorkEPUB(row) else {
			notice = NSLocalizedString("This work has no local text to export.", comment: "Works Needing Attention: EPUB export unavailable")
			return nil
		}
		return url
	}

	// MARK: - Defaults

	private static func defaultRetry(_ row: AO3AttentionRowData) async -> AO3AttentionRetryOutcome {
		guard row.state != .pendingUpdate,
		      let account = AccountManager.shared.existingAccount(accountID: row.accountID) else {
			return .unavailable
		}
		// Do not clear ao3ConfirmedMissingAt or wordCountRegressionFlaggedAt
		// before the network check: AO3ChapterFetcher clears both flags once a
		// fetch actually succeeds, while preserving them if the retry fails or
		// is rate-limited.
		guard let article = await account.fetchArticlesAsync(articleIDs: [row.articleID], includeContent: false).first else {
			return .unavailable
		}
		return AO3ChapterFetcher.shared.checkForUpdates(for: article) ? .started : .notStarted
	}

	private static func defaultClearContent(_ row: AO3AttentionRowData) async {
		guard let account = AccountManager.shared.existingAccount(accountID: row.accountID) else {
			return
		}
		await account.clearContent(articleIDs: [row.articleID])
	}

	private static func defaultExportEPUB(_ row: AO3AttentionRowData) async -> URL? {
		guard let account = AccountManager.shared.existingAccount(accountID: row.accountID),
		      let article = await account.fetchArticlesAsync(.articleIDs([row.articleID])).first else {
			return nil
		}
		return try? await EPUB3Generator.generateEPUB(for: article, account: account)
	}
}
