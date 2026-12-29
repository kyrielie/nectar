//
//  AccountManager.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 7/18/15.
//  Copyright © 2015 Ranchero Software, LLC. All rights reserved.
//

import Foundation
import os
import RSCore
import RSWeb
import Articles
import ArticlesDatabase
import ErrorLog
import ActivityLog

@MainActor public final class AccountManager: UnreadCountProvider {

	public static var shared = AccountManager()

	public static let netNewsWireNewsURL = "https://netnewswire.blog/feed.xml"
    private static let jsonNetNewsWireNewsURL = "https://netnewswire.blog/feed.json"

	public let defaultAccount: Account
	public let errorLogDatabase: ErrorLogDatabase

	private let accountsFolder: String
    private var accountsDictionary = [String: Account]()

	private let defaultAccountFolderName = "OnMyMac"
	private let defaultAccountIdentifier = "OnMyMac"

	private var lastStatusRepairDate: Date?
	private static let statusRepairInterval: TimeInterval = 1 * 60 * 60

	public var isSuspended = false

	/// Set by the platform layer (e.g. `iOS/AppDelegate`, from
	/// `UIApplication.shared.backgroundTimeRemaining`) whenever the app is
	/// running on borrowed background time -- including partway through a
	/// refresh that began while still in the foreground. `LocalAccountRefresher`
	/// reads this live before fetching each `next_url` pagination page and stops
	/// cooperatively once it's passed, instead of being cut off mid-fetch by
	/// `suspendNetworkAll()` when the background task's expiration handler fires.
	/// `nil` means "no deadline" (plenty of foreground time available).
	public var backgroundRefreshDeadline: Date?

	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.kyrielie.nectar", category: "AccountManager")

	public var areUnreadCountsInitialized: Bool {
		for account in activeAccounts {
			if !account.areUnreadCountsInitialized {
				return false
			}
		}
		return true
	}

	public var unreadCount = 0 {
		didSet {
			if unreadCount != oldValue {
				postUnreadCountDidChangeNotification()
			}
		}
	}

	public var accounts: [Account] {
		Array(accountsDictionary.values)
	}

	public var sortedAccounts: [Account] {
		sortByName(accounts)
	}

	/// Non-nil when any account has an unsupported legacy database schema (< 6).
	public var unsupportedLegacySchemaVersion: UInt32? {
		accounts.compactMap(\.unsupportedLegacySchemaVersion).first
	}

	public var activeAccounts: [Account] {
		assert(Thread.isMainThread)
		return Array(accountsDictionary.values.filter { $0.isActive })
	}

	/// Repair article statuses in all active accounts, at most once per interval.
	public func repairStatusesIfNeeded() {
		if let lastStatusRepairDate, Date().timeIntervalSince(lastStatusRepairDate) < Self.statusRepairInterval {
			return
		}
		lastStatusRepairDate = Date()
		for account in activeAccounts {
			account.repairStatuses()
		}
	}

	public var sortedActiveAccounts: [Account] {
		sortByName(activeAccounts)
	}

	public var lastRefreshCompletedDate: Date? {
		var lastRefreshCompletedDate: Date?
		for account in activeAccounts {
			if let accountLastArticleFetchEndTime = account.lastRefreshCompletedDate {
				if lastRefreshCompletedDate == nil || lastRefreshCompletedDate! < accountLastArticleFetchEndTime {
					lastRefreshCompletedDate = accountLastArticleFetchEndTime
				}
			}
		}
		return lastRefreshCompletedDate
	}

	public func existingActiveAccount(forDisplayName displayName: String) -> Account? {
		AccountManager.shared.activeAccounts.first(where: { $0.nameForDisplay == displayName })
	}

	public var refreshInProgress: Bool {
		for account in activeAccounts {
			if account.refreshInProgress {
				return true
			}
		}
		return false
	}

	private var isActive = false

	public init() {
		self.accountsFolder = AppConfig.dataSubfolder(named: "Accounts").path

		// The local "On My Mac" account must always exist, even if it's empty.
		let localAccountFolder = (accountsFolder as NSString).appendingPathComponent("OnMyMac")
		do {
			try FileManager.default.createDirectory(atPath: localAccountFolder, withIntermediateDirectories: true, attributes: nil)
		} catch {
			assertionFailure("Could not create folder for OnMyMac account.")
			abort()
		}

		let errorLogDatabasePath = AppConfig.dataFolder.appendingPathComponent("Errors.db").path
		self.errorLogDatabase = ErrorLogDatabase(databasePath: errorLogDatabasePath)

		defaultAccount = Account(dataFolder: localAccountFolder, type: .onMyMac, accountID: defaultAccountIdentifier)
        accountsDictionary[defaultAccount.accountID] = defaultAccount

		readAccountsFromDisk()
	}

	public func start() {
		guard !isActive else {
			assertionFailure("start called when isActive is already true")
			return
		}
		isActive = true

		NotificationCenter.default.addObserver(self, selector: #selector(unreadCountDidInitialize(_:)), name: .UnreadCountDidInitialize, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(unreadCountDidChange(_:)), name: .UnreadCountDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(accountStateDidChange(_:)), name: .AccountStateDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(handleAppDidGoToBackground(_:)), name: .appDidGoToBackground, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(handleLowMemory(_:)), name: .lowMemory, object: nil)
		DispatchQueue.main.async {
			self.updateUnreadCount()
		}
	}

	// MARK: - API

	/// Registers an `Account` that was constructed directly (bypassing
	/// `createAccount` above) into this manager's lookup table, so
	/// `existingAccount(accountID:)` can find it. Only for
	/// `TestAccountManager` -- production code creates accounts via
	/// `createAccount(type:)`, which registers as part of construction.
	/// Without this, an `Account` built standalone (as `TestAccountManager`
	/// does, to avoid needing a full `AccountManager.shared` reset per
	/// test) is invisible to anything that round-trips through an
	/// accountID instead of holding the `Account` directly -- e.g.
	/// `AO3ChapterFetcher.download`, which looks the account up this way
	/// and fails with "Account no longer exists" otherwise.
	public func testOnly_registerAccount(_ account: Account) {
		accountsDictionary[account.accountID] = account
	}

	public func createAccount(type: AccountType) -> Account {
		let accountID = UUID().uuidString
		let accountFolder = (accountsFolder as NSString).appendingPathComponent("\(type.rawValue)_\(accountID)")

		do {
			try FileManager.default.createDirectory(atPath: accountFolder, withIntermediateDirectories: true, attributes: nil)
		} catch {
			assertionFailure("Could not create folder for \(accountID) account.")
			abort()
		}

		let account = Account(dataFolder: accountFolder, type: type, accountID: accountID)
		accountsDictionary[accountID] = account

		var userInfo = [String: Any]()
		userInfo[Account.UserInfoKey.account] = account
		NotificationCenter.default.post(name: .UserDidAddAccount, object: self, userInfo: userInfo)

		return account
	}

	public func deleteAccount(_ account: Account) {
		guard !account.refreshInProgress else {
			return
		}

		account.prepareForDeletion()
		account.deleteSettings()

		accountsDictionary.removeValue(forKey: account.accountID)
		account.isDeleted = true

		do {
			try FileManager.default.removeItem(atPath: account.dataFolder)
		} catch let error as CocoaError where error.code == .fileNoSuchFile {
			// Already doesn’t exist.
		} catch {
			// TODO: add logging and/or reporting to user. No need to crash here.
		}

		updateUnreadCount()

		var userInfo = [String: Any]()
		userInfo[Account.UserInfoKey.account] = account
		NotificationCenter.default.post(name: .UserDidDeleteAccount, object: self, userInfo: userInfo)
	}

	public func duplicateServiceAccount(type: AccountType, username: String?) -> Bool {
		guard type != .onMyMac else {
			return false
		}
		for account in accounts {
			if account.type == type && username == account.username {
				return true
			}
		}
		return false
	}

	public func existingAccount(accountID: String) -> Account? {
		return accountsDictionary[accountID]
	}

	public func existingContainer(with containerID: ContainerIdentifier) -> Container? {
		switch containerID {
		case .account(let accountID):
			return existingAccount(accountID: accountID)
		case .folder(let accountID, let path):
			return existingAccount(accountID: accountID)?.existingFolder(withPath: path)
		default:
			break
		}
		return nil
	}

	public func existingFeed(with sidebarItemID: SidebarItemIdentifier) -> SidebarItem? {
		switch sidebarItemID {
		case .folder(let accountID, let path):
			if let account = existingAccount(accountID: accountID) {
				return account.existingFolder(withPath: path)
			}
		case .feed(let accountID, let feedID):
			if let account = existingAccount(accountID: accountID) {
				return account.existingFeed(withFeedID: feedID)
			}
		default:
			break
		}
		return nil
	}

	public func suspendNetworkAll() {
		isSuspended = true
		for account in accounts {
			account.suspendNetwork()
		}
	}

	public func reconcileFullTextSearchSettingAsync() async {
		for account in accounts {
			await account.reconcileFullTextSearchSettingAsync()
		}
	}

	public func resumeAll() {
		isSuspended = false
		for account in accounts {
			account.resumeDelegate()
		}
		for account in accounts {
			account.resume()
		}
	}

	public typealias ErrorHandlerCallback = @Sendable (Error) -> Void

	public func refreshAllWithoutWaiting(errorHandler: ErrorHandlerCallback? = nil, userInitiated: Bool = false) {
		Task {
			await refreshAll(errorHandler: errorHandler, userInitiated: userInitiated)
		}
	}

	public func refreshAll(errorHandler: ErrorHandlerCallback? = nil, userInitiated: Bool = false) async {
		guard NetworkMonitor.shared.isConnected else {
			Self.logger.info("AccountManager: skipping refreshAll -- not connected to internet.")
			if userInitiated {
				errorHandler?(URLError(.notConnectedToInternet))
			}
			return
		}

		CombinedRefreshProgress.shared.start()
		defer {
			CombinedRefreshProgress.shared.stop()
			backgroundRefreshDeadline = nil
		}

		await withTaskGroup(of: Void.self, isolation: MainActor.shared) { group in
			for account in activeAccounts {
				group.addTask {
					do {
						try await account.refreshAll()
					} catch {
						errorHandler?(error)
					}
				}
			}
		}
	}

	public func saveAll() {
		for account in accounts {
			account.save()
		}
	}

	public func anyAccountHasAtLeastOneFeed() -> Bool {
		for account in activeAccounts {
			if account.hasAtLeastOneFeed() {
				return true
			}
		}

		return false
	}

	public func anyAccountHasFeedWithURL(_ urlString: String) -> Bool {
		for account in activeAccounts {
			if account.existingFeed(withURL: urlString) != nil {
				return true
			}
		}
		return false
	}

	// MARK: - Fetching Articles

	// These fetch articles from active accounts and return a merged Set<Article>.

	public func fetchArticles(_ fetchType: FetchType) -> Set<Article> {
		precondition(Thread.isMainThread)

		var articles = Set<Article>()
		for account in activeAccounts {
			articles.formUnion(account.fetchArticles(fetchType))
		}
		return articles
	}

	public func fetchArticlesAsync(_ fetchType: FetchType) async -> Set<Article> {
		precondition(Thread.isMainThread)

		guard activeAccounts.count > 0 else {
			return Set<Article>()
		}

		var allFetchedArticles = Set<Article>()
		for account in activeAccounts {
			let articles = await account.fetchArticlesAsync(fetchType)
			allFetchedArticles.formUnion(articles)
		}

		return allFetchedArticles
	}

	public func fetchUnreadArticlesAsync(_ fetchType: FetchType) async -> Set<Article> {
		precondition(Thread.isMainThread)

		guard activeAccounts.count > 0 else {
			return Set<Article>()
		}

		var allFetchedArticles = Set<Article>()
		for account in activeAccounts {
			let articles = await account.fetchUnreadArticlesAsync(fetchType)
			allFetchedArticles.formUnion(articles)
		}

		return allFetchedArticles
	}

	public func fetchShelfMembershipsByWorkID(workIDs: Set<String>) -> [String: Set<String>] {
		precondition(Thread.isMainThread)
		var result = [String: Set<String>]()
		for account in activeAccounts {
			let perAccount = account.database.fetchShelfMembershipsByWorkID(workIDs: workIDs)
			for (workID, feedIDs) in perAccount {
				result[workID, default: []].formUnion(feedIDs)
			}
		}
		return result
	}

	public func fetchShelfMembershipsByWorkIDAsync(workIDs: Set<String>) async -> [String: Set<String>] {
		precondition(Thread.isMainThread)
		var result = [String: Set<String>]()
		for account in activeAccounts {
			let perAccount = await account.database.fetchShelfMembershipsByWorkIDAsync(workIDs: workIDs)
			for (workID, feedIDs) in perAccount {
				result[workID, default: []].formUnion(feedIDs)
			}
		}
		return result
	}

	public func fetchArticlesOrderedAsync(_ fetchType: FetchType) async -> [Article]? {
		precondition(Thread.isMainThread)

		switch fetchType {
		case .search, .searchWithArticleIDs:
			break
		default:
			return nil
		}

		guard activeAccounts.count > 0 else {
			return []
		}

		var orderedArticles = [Article]()
		for account in activeAccounts {
			if let articles = await account.fetchArticlesOrderedAsync(fetchType) {
				orderedArticles.append(contentsOf: articles)
			}
		}

		return orderedArticles
	}

	public func fetchArticleSearchMatchesOrderedAsync(_ fetchType: FetchType) async -> [ArticleSearchMatch]? {
		precondition(Thread.isMainThread)

		switch fetchType {
		case .search, .searchWithArticleIDs:
			break
		default:
			return nil
		}

		guard activeAccounts.count > 0 else {
			return []
		}

		var orderedMatches = [ArticleSearchMatch]()
		for account in activeAccounts {
			if let matches = await account.fetchArticleSearchMatchesOrderedAsync(fetchType) {
				orderedMatches.append(contentsOf: matches)
			}
		}

		return orderedMatches
	}

	public func fetchArticleSearchMatchesAsync(for state: LibrarySearchState) async -> [ArticleSearchMatch] {
		precondition(Thread.isMainThread)
		guard activeAccounts.count > 0 else {
			return []
		}
		var allMatches = [ArticleSearchMatch]()
		for account in activeAccounts {
			let matches = await account.fetchArticleSearchMatchesAsync(for: state)
			allMatches.append(contentsOf: matches)
		}
		return allMatches
	}

	public func fetchTagSuggestionsAsync(
		category: ArticleTagCategory?,
		prefix: String,
		limit: Int = 25,
		scopedFandoms: Set<String> = [],
		includeHidden: Bool = false,
		sortOrder: TagSuggestionSortOrder = .mostCommon
	) async -> [TagSuggestion] {
		precondition(Thread.isMainThread)
		guard activeAccounts.count > 0 else {
			return []
		}
		var countsByKey = [String: (name: String, category: ArticleTagCategory, count: Int)]()
		for account in activeAccounts {
			let suggestions = await account.fetchTagSuggestionsAsync(
				category: category,
				prefix: prefix,
				limit: limit,
				scopedFandoms: scopedFandoms,
				includeHidden: includeHidden,
				sortOrder: sortOrder
			)
			for suggestion in suggestions {
				let key = "\(suggestion.category.rawValue)\u{0000}\(suggestion.name)"
				if let existing = countsByKey[key] {
					countsByKey[key] = (existing.name, existing.category, existing.count + suggestion.articleCount)
				} else {
					countsByKey[key] = (suggestion.name, suggestion.category, suggestion.articleCount)
				}
			}
		}
		return countsByKey.values
			.map { TagSuggestion(name: $0.name, category: $0.category, articleCount: $0.count) }
			.sorted { sortOrder.sortsBefore($0, $1) }
			.prefix(limit)
			.map { $0 }
	}

	public func fetchAvailableLanguagesAsync(includeOrphanedWorks: Bool = false) async -> [String] {
		precondition(Thread.isMainThread)
		var languages = Set<String>()
		for account in activeAccounts {
			for language in await account.fetchAvailableLanguagesAsync(includeOrphanedWorks: includeOrphanedWorks) {
				languages.insert(language)
			}
		}
		return languages.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
	}

	/// Fetch a single article (synchronously) by accountID and articleID.
	public func fetchArticle(accountID: String, articleID: String) -> Article? {
		precondition(Thread.isMainThread)

		guard let account = existingAccount(accountID: accountID) else {
			return nil
		}

		let articles = account.fetchArticles(.articleIDs(Set([articleID])))
		return articles.first
	}

	// MARK: - Fetching Article Counts

	public func fetchCountForStarredArticles() -> Int {
		precondition(Thread.isMainThread)
		var count = 0
		for account in activeAccounts {
			count += account.fetchCountForStarredArticles()
		}
		return count
	}

	public func fetchCountForStarredArticlesAsync() async -> Int {
		precondition(Thread.isMainThread)
		var count = 0
		for account in activeAccounts {
			count += await account.fetchCountForStarredArticlesAsync()
		}
		return count
	}

	public func fetchCountForTodayArticlesAsync() async -> Int {
		precondition(Thread.isMainThread)
		var count = 0
		for account in activeAccounts {
			count += await account.fetchCountForTodayArticlesAsync()
		}
		return count
	}

	public func fetchUnreadCountForTodayAsync() async -> Int {
		precondition(Thread.isMainThread)
		var count = 0
		for account in activeAccounts {
			count += await account.fetchUnreadCountForTodayAsync()
		}
		return count
	}

	// MARK: - Vacuum

	public func vacuumAccountDatabases() async {
		for account in accounts {
			await account.vacuumDatabases()
		}
	}

	// MARK: - Caches

	/// Empty caches that can reasonably be emptied — when the app moves to the background, for instance.
	/// `clearStatusesCache` defaults to true (genuine memory pressure -- see `handleLowMemory`
	/// below). `handleAppDidGoToBackground` below passes false: clearing the ArticleStatus cache
	/// on every ordinary backgrounding orphaned whatever Article objects the timeline was still
	/// displaying, silently dropping in-place reading-progress mutations until an unrelated full
	/// refetch happened to occur -- see ArticlesTable.emptyCaches(clearStatusesCache:)'s doc
	/// comment for the full investigation.
	public func emptyCaches(clearStatusesCache: Bool = true) {
		for account in accounts {
			account.emptyCaches(clearStatusesCache: clearStatusesCache)
		}
	}

	// MARK: - Notifications

	@objc func unreadCountDidInitialize(_ notification: Notification) {
		guard notification.object is Account else {
			return
		}
		if areUnreadCountsInitialized {
			postUnreadCountDidInitializeNotification()
		}
	}

	@objc func unreadCountDidChange(_ notification: Notification) {
		guard notification.object is Account else {
			return
		}
		updateUnreadCount()
	}

	@objc func accountStateDidChange(_ notification: Notification) {
		updateUnreadCount()
	}

	@objc func handleLowMemory(_ notification: Notification) {
		emptyCaches()
	}

	@objc func handleAppDidGoToBackground(_ notification: Notification) {
		emptyCaches(clearStatusesCache: false)
	}
}

// MARK: - Private

private extension AccountManager {

	func updateUnreadCount() {
		unreadCount = calculateUnreadCount(activeAccounts)
	}

	func loadAccount(_ accountSpecifier: AccountSpecifier) -> Account? {
		Account(dataFolder: accountSpecifier.folderPath, type: accountSpecifier.type, accountID: accountSpecifier.identifier)
	}

	func loadAccount(_ filename: String) -> Account? {
		let folderPath = (accountsFolder as NSString).appendingPathComponent(filename)
		if let accountSpecifier = AccountSpecifier(folderPath: folderPath) {
			return loadAccount(accountSpecifier)
		}
		return nil
	}

	func readAccountsFromDisk() {
		var filenames: [String]?

		do {
			filenames = try FileManager.default.contentsOfDirectory(atPath: accountsFolder)
		} catch {
			ErrorLogNotification.post(sourceName: "App", sourceID: .app, operation: "Reading Accounts folder", error: error)
			return
		}

		guard let filenames = filenames?.sorted() else {
			return
		}

		for oneFilename in filenames {
			guard oneFilename != defaultAccountFolderName else {
				continue
			}
			if let oneAccount = loadAccount(oneFilename) {
				if !duplicateServiceAccount(oneAccount) {
					accountsDictionary[oneAccount.accountID] = oneAccount
				}
			}
		}
	}

	func duplicateServiceAccount(_ account: Account) -> Bool {
		duplicateServiceAccount(type: account.type, username: account.username)
	}

	func sortByName(_ accounts: [Account]) -> [Account] {
		// LocalAccount is first.

		return accounts.sorted { (account1, account2) -> Bool in
			if account1 === defaultAccount {
				return true
			}
			if account2 === defaultAccount {
				return false
			}
			return (account1.nameForDisplay as NSString).localizedStandardCompare(account2.nameForDisplay) == .orderedAscending
		}
	}
}

private struct AccountSpecifier {

	let type: AccountType
	let identifier: String
	let folderPath: String
	let folderName: String
	let dataFilePath: String

	init?(folderPath: String) {
		if !FileManager.default.isFolder(atPath: folderPath) {
			return nil
		}

		let name = NSString(string: folderPath).lastPathComponent
		if name.hasPrefix(".") {
			return nil
		}

		let nameComponents = name.components(separatedBy: "_")

		guard nameComponents.count == 2, let rawType = Int(nameComponents[0]), let accountType = AccountType(rawValue: rawType) else {
			return nil
		}

		self.folderPath = folderPath
		self.folderName = name
		self.type = accountType
		self.identifier = nameComponents[1]

		self.dataFilePath = AccountSpecifier.accountFilePathWithFolder(self.folderPath)
	}

	private static let accountDataFileName = "AccountData.plist"

	private static func accountFilePathWithFolder(_ folderPath: String) -> String {
		return NSString(string: folderPath).appendingPathComponent(accountDataFileName)
	}
}
