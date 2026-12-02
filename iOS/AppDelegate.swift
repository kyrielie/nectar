//
//  AppDelegate.swift
//  NetNewsWire
//
//  Created by Maurice Parker on 4/8/19.
//  Copyright © 2019 Ranchero Software. All rights reserved.
//

import UIKit
@preconcurrency import BackgroundTasks
import os
import RSCore
import RSWeb
import Account
import AO3Kit
import RSParser
import Articles
import ErrorLog
import Images
import ArticleTheming
import BackupRestore

@MainActor var appDelegate: AppDelegate!

@main
@MainActor final class AppDelegate: UIResponder, UIApplicationDelegate, UNUserNotificationCenterDelegate, UnreadCountProvider {

	private let backgroundTaskDispatchQueue = DispatchQueue.init(label: "BGTaskScheduler")

	private var waitBackgroundUpdateTask = UIBackgroundTaskIdentifier.invalid
	private var syncBackgroundUpdateTask = UIBackgroundTaskIdentifier.invalid

	var shuttingDown = false {
		didSet {
			if shuttingDown {
				ArticleStatusSyncTimer.shared.stop()
			}
		}
	}

	nonisolated private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier!, category: "Application")

	/// How far ahead of the actual background-time expiry to set the pagination
	/// deadline, so there's time left to finish the current page's parse/DB
	/// write and unwind cleanly instead of racing the OS's own cutoff.
	private static let backgroundDeadlineSafetyMargin: TimeInterval = 5

	var unreadCount = 0 {
		didSet {
			if unreadCount != oldValue {
				postUnreadCountDidChangeNotification()
				updateBadge()
			}
		}
	}

	var isSyncArticleStatusRunning = false
	var isWaitingForSyncTasks = false

	/// Set when `LocalAccountDelegate` reports feeds left interrupted by a
	/// background deadline or a mid-refresh `suspend()` cancellation (see
	/// `LocalAccountDelegate.refreshDidCompleteWithInterruptedFeeds`). Consulted
	/// by `prepareAccountsForForeground()` so those feeds get retried as soon as
	/// the app is foregrounded, rather than waiting out the normal 15-minute
	/// staleness window -- an interrupted feed is exactly as stale as before the
	/// attempt, so the normal window is the wrong yardstick for it.
	private var hasInterruptedFeeds = false

	override init() {
		super.init()
		appDelegate = self

		AccountManager.shared.start()

		NotificationCenter.default.addObserver(self, selector: #selector(unreadCountDidChange(_:)), name: .UnreadCountDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(accountRefreshDidFinish(_:)), name: .AccountRefreshDidFinish, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(refreshDidCompleteWithInterruptedFeeds(_:)), name: .refreshDidCompleteWithInterruptedFeeds, object: nil)
	}

	func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
		FaviconGenerator.templateImage = Assets.Images.faviconTemplate

		Task {
			await WebViewConfiguration.compileContentBlockingRules()
		}
		AppDefaults.registerDefaults()
		AO3FeedExtensionPoint.provider = AO3FeedExtension()
		// Guarded the same way LocalAccountDelegate/Downloader/ErrorLogDatabase
		// already guard their own real side effects during tests (see
		// Platform.isRunningUnitTests). Without this, the test host's own
		// launch wires up a real repeating Timer and real
		// UIApplication.willResignActive/didBecomeActive observers on these
		// two singletons -- the same singletons ReadingTimeTrackerTests and
		// ReadingStatsTrackerAccountingTests directly drive and reset via
		// resetForTesting(). ReadingTimeTrackerTests' resetState() does call
		// resetForTesting() (which tears the real timer/observers back down),
		// but only once the first test in that suite runs -- until then, the
		// real timer is live and can fire tick() on the shared singleton
		// concurrently with whatever this process happens to be doing,
		// including another test suite's long-running, synchronous drive
		// loop. Not starting it under tests at all removes that window
		// entirely rather than relying on cleanup order.
		if !Platform.isRunningUnitTests {
			ReadingTimeTracker.shared.start()
			ReadingStatsTracker.shared.start()
		}

		let isFirstRun = AppDefaults.shared.isFirstRun
		if isFirstRun {
			Self.logger.info("Is first run.")
		}

		registerBackgroundTasks()
		CacheCleaner.purgeIfNecessary()
		initializeDownloaders()
		initializeHomeScreenQuickActions()

		UITestDemoData.seedIfNeeded()

		DispatchQueue.main.async {
			self.unreadCount = AccountManager.shared.unreadCount
			// Force the badge to update on launch.
			self.updateBadge()
		}

		// Deliberately not requesting notification authorization here. This is
		// a reading app with no push/remote-notification account backend
		// (AccountType has exactly one live case, .onMyMac), so there's
		// nothing for registerForRemoteNotifications() to register with, and
		// prompting on every launch has no purpose. The correct, lazy request
		// site is FeedInspectorViewController.newArticleNotificationsEnabledChanged(_:),
		// which only asks when a person explicitly turns on per-feed "new
		// article" notifications.
		UNUserNotificationCenter.current().delegate = self
		UserNotificationManager.shared.start()

		// Must happen before start() -- start() asserts nameStorage was
		// injected, since falling back silently to the in-memory default
		// would mean a person's saved theme choice stops loading with no
		// crash to flag it. See ArticleThemesManager.swift.
		ArticleThemesManager.nameStorage = AppDefaults.shared
		BackupManager.settingsStore = AppDefaults.shared
		BackupManager.ignoreListStore = AO3IgnoreListBackupStore()
		// Also before start(): the theme gate and the stale-cache re-measure read it.
		ArticleThemeColorStore.configure(.reader())
		ArticleThemesManager.shared.start()
		NetworkMonitor.shared.start()

		#if DEBUG
		ArticleStatusSyncTimer.shared.update()
		#endif

		return true

	}

    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
		Task { @MainActor in
			self.resumeIfNecessary()
			await AccountManager.shared.receiveRemoteNotification(userInfo: userInfo)
			self.suspendApplication()
			completionHandler(.newData)
		}
    }

	func applicationWillTerminate(_ application: UIApplication) {
		shuttingDown = true
	}

	func applicationDidEnterBackground(_ application: UIApplication) {
		updateBadge()
	}

	func applicationDidReceiveMemoryWarning(_ application: UIApplication) {
		AppNotification.postLowMemory()
	}

	private func updateBadge() {
		assert(unreadCount == AccountManager.shared.unreadCount)
		UNUserNotificationCenter.current().setBadgeCount(unreadCount)
	}

	// MARK: Notifications

	@objc func unreadCountDidChange(_ note: Notification) {
		if note.object is AccountManager {
			unreadCount = AccountManager.shared.unreadCount
		}
	}

	@objc func accountRefreshDidFinish(_ note: Notification) {
		AppDefaults.shared.lastRefresh = Date()
	}

	// MARK: - API

	func manualRefresh(errorHandler: @escaping @Sendable (Error) -> Void) {
		// A plain loop: the compactMap-with-cast closure over `connectedScenes` took 791ms to type-check.
		for scene in UIApplication.shared.connectedScenes {
			(scene.delegate as? SceneDelegate)?.cleanUp(conditional: true)
		}
		AccountManager.shared.refreshAllWithoutWaiting(errorHandler: errorHandler)
	}

	/// Un-suspend network activity if it was suspended on background entry.
	func resumeIfNecessary() {
		if AccountManager.shared.isSuspended {
			AccountManager.shared.resumeAll()
			Self.logger.info("Application processing resumed.")
		}
	}

	@objc func refreshDidCompleteWithInterruptedFeeds(_ note: Notification) {
		hasInterruptedFeeds = true
	}

	func prepareAccountsForBackground() {
		updateBadge()

		ArticleStatusSyncTimer.shared.invalidate()
		scheduleBackgroundFeedRefresh()
		syncArticleStatus()
		waitForSyncTasksToFinish()
	}

	func prepareAccountsForForeground() {
		updateBadge()
		ArticleStatusSyncTimer.shared.update()

		let shouldForceRefresh = hasInterruptedFeeds
		hasInterruptedFeeds = false

		if shouldForceRefresh {
			// A previous refresh (this session or the last background attempt)
			// left one or more feeds interrupted -- they're exactly as stale as
			// they were before that attempt, so the normal 15-minute staleness
			// window doesn't apply here. Retry now instead of waiting it out.
			Self.logger.info("Retrying feeds left interrupted by a previous refresh.")
			AccountManager.shared.refreshAllWithoutWaiting(errorHandler: ErrorHandler.log)
		} else if let lastRefresh = AppDefaults.shared.lastRefresh {
			if Date() > lastRefresh.addingTimeInterval(15 * 60) {
				AccountManager.shared.refreshAllWithoutWaiting(errorHandler: ErrorHandler.log)
			} else {
				AccountManager.shared.syncArticleStatusAllWithoutWaiting()
			}
		} else {
			AccountManager.shared.refreshAllWithoutWaiting(errorHandler: ErrorHandler.log)
		}
	}

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
		completionHandler([.list, .banner, .badge, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {

		// Wrapper to safely transfer non-Sendable values to MainActor
		struct UnsafeSendable<T>: @unchecked Sendable {
			let value: T
		}

		let wrappedResponse = UnsafeSendable(value: response)
		let wrappedCompletionHandler = UnsafeSendable(value: completionHandler)

		Task { @MainActor in
			handleNotificationResponse(wrappedResponse.value, completionHandler: wrappedCompletionHandler.value)
		}
    }

	/// Pulled out of userNotificationCenter(_:didReceive:withCompletionHandler:)'s
	/// Task body -- that closure combined a switch and a targetScene cast in
	/// one inferred expression tree, which pushed it over Xcode's per-expression
	/// type-check budget. Same extraction pattern already used elsewhere in
	/// this codebase (FandomWedge, ToolbarsCustomizerViewController). No
	/// behavior change.
	@MainActor private func handleNotificationResponse(_ response: UNNotificationResponse, completionHandler: @escaping () -> Void) {
		let userInfo = response.notification.request.content.userInfo

		switch response.actionIdentifier {
		case UserNotificationManager.ActionIdentifier.markAsRead:
			handleMarkAsRead(userInfo: userInfo)
		case UserNotificationManager.ActionIdentifier.markAsStarred:
			handleMarkAsStarred(userInfo: userInfo)
		default:
			if let sceneDelegate = response.targetScene?.delegate as? SceneDelegate {
				sceneDelegate.handle(response)
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: {
					sceneDelegate.coordinator.dismissIfLaunchingFromExternalAction()
				})
			}
		}
		completionHandler()
	}
}

// MARK: App Initialization

private extension AppDelegate {

	private func initializeDownloaders() {
		let tempDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
		let imagesFolderURL = tempDir.appendingPathComponent("Images")
		try! FileManager.default.createDirectory(at: imagesFolderURL, withIntermediateDirectories: true, attributes: nil)
	}

	private func initializeHomeScreenQuickActions() {
		let unreadTitle = NSLocalizedString("First Unread", comment: "First Unread")
		let unreadIcon = UIApplicationShortcutIcon(systemImageName: "chevron.down.circle")
		let unreadItem = UIApplicationShortcutItem(type: "com.ranchero.NetNewsWire.FirstUnread", localizedTitle: unreadTitle, localizedSubtitle: nil, icon: unreadIcon, userInfo: nil)

		let searchTitle = NSLocalizedString("Search", comment: "Search")
		let searchIcon = UIApplicationShortcutIcon(systemImageName: "magnifyingglass")
		let searchItem = UIApplicationShortcutItem(type: "com.ranchero.NetNewsWire.ShowSearch", localizedTitle: searchTitle, localizedSubtitle: nil, icon: searchIcon, userInfo: nil)

		let addTitle = NSLocalizedString("Add AO3 Feed", comment: "Add menu: subscribe to an AO3 search/tag/author listing or feed URL")
		let addIcon = UIApplicationShortcutIcon(systemImageName: "plus")
		let addItem = UIApplicationShortcutItem(type: "com.ranchero.NetNewsWire.ShowAdd", localizedTitle: addTitle, localizedSubtitle: nil, icon: addIcon, userInfo: nil)

		UIApplication.shared.shortcutItems = [addItem, searchItem, unreadItem]
	}

}

// MARK: Go To Background

private extension AppDelegate {

	func waitForSyncTasksToFinish() {
		guard !isWaitingForSyncTasks && UIApplication.shared.applicationState == .background else { return }

		isWaitingForSyncTasks = true

		// Give any in-flight (or about-to-be-scheduled) `next_url` pagination a
		// deadline to cooperatively stop by, well ahead of the background task's
		// own expiration handler forcibly cancelling every in-flight request via
		// `suspendNetworkAll()`. That forcible cancellation is what previously
		// dropped feeds mid-pagination with zero new items and no log entry.
		let remaining = UIApplication.shared.backgroundTimeRemaining
		if remaining.isFinite {
			AccountManager.shared.backgroundRefreshDeadline = Date().addingTimeInterval(max(0, remaining - Self.backgroundDeadlineSafetyMargin))
		}

		self.waitBackgroundUpdateTask = UIApplication.shared.beginBackgroundTask { [weak self] in
			guard let self = self else { return }
			Task { @MainActor in
				self.completeProcessing(true)
				Self.logger.info("Accounts wait for progress terminated for running too long.")
			}
		}

		DispatchQueue.main.async { [weak self] in
			self?.waitToComplete { [weak self] suspend in
				self?.completeProcessing(suspend)
			}
		}
	}

	func waitToComplete(completion: @escaping (Bool) -> Void) {
		guard UIApplication.shared.applicationState == .background else {
			Self.logger.info("App came back to foreground, no longer waiting.")
			completion(false)
			return
		}

		if AccountManager.shared.refreshInProgress || isSyncArticleStatusRunning {
			Self.logger.info("Waiting for sync to finish…")
			DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
				self?.waitToComplete(completion: completion)
			}
		} else {
			Self.logger.info("Refresh progress complete.")
			completion(true)
		}
	}

	func completeProcessing(_ suspend: Bool) {
		if suspend {
			suspendApplication()
		}
		UIApplication.shared.endBackgroundTask(self.waitBackgroundUpdateTask)
		self.waitBackgroundUpdateTask = UIBackgroundTaskIdentifier.invalid
		isWaitingForSyncTasks = false
		// AccountManager.refreshAll() clears this itself when a refresh pass
		// completes, but if no refresh was in flight when we set it, nothing
		// else will -- don't leave a stale deadline for the next foreground
		// refresh.
		AccountManager.shared.backgroundRefreshDeadline = nil
	}

	func syncArticleStatus() {
		guard !isSyncArticleStatusRunning else { return }

		isSyncArticleStatusRunning = true

		let completeProcessing = { [weak self] in
			guard let self else {
				return
			}
			self.isSyncArticleStatusRunning = false
			UIApplication.shared.endBackgroundTask(self.syncBackgroundUpdateTask)
			self.syncBackgroundUpdateTask = UIBackgroundTaskIdentifier.invalid
		}

		self.syncBackgroundUpdateTask = UIApplication.shared.beginBackgroundTask { [weak self] in
			Task { @MainActor in
				guard let self = self else { return }
				self.isSyncArticleStatusRunning = false
				UIApplication.shared.endBackgroundTask(self.syncBackgroundUpdateTask)
				self.syncBackgroundUpdateTask = UIBackgroundTaskIdentifier.invalid
				Self.logger.info("Accounts sync processing terminated for running too long.")
			}
		}

		Task { @MainActor in
			await AccountManager.shared.syncArticleStatusAll()
			completeProcessing()
		}
	}

	func suspendApplication() {
		guard UIApplication.shared.applicationState == .background else {
			return
		}
		guard !AccountManager.shared.isSuspended else {
			return
		}

		AccountManager.shared.suspendNetworkAll()
		AccountManager.shared.saveAll()
		ArticleThemeDownloader.shared.cleanUp()

		AppNotification.postAppDidGoToBackground()

		CoalescingQueue.standard.performCallsImmediately()
		for scene in UIApplication.shared.connectedScenes {
			if let sceneDelegate = scene.delegate as? SceneDelegate {
				sceneDelegate.suspend()
			}
		}

		Self.logger.info("Application processing suspended.")
	}

}

// MARK: - Background Tasks

private extension AppDelegate {
	/// Register all background tasks.
	nonisolated func registerBackgroundTasks() {
		// Register background feed refresh.
		BGTaskScheduler.shared.register(forTaskWithIdentifier: "com.kyrielie.Nectar.FeedRefresh", using: nil) { task in
			self.performBackgroundFeedRefresh(with: task as! BGAppRefreshTask)
		}
	}

	/// Ask the system for the next background app refresh.
	/// The actual timing is up to the system.
	nonisolated func scheduleBackgroundFeedRefresh() {
		// We send this to a dedicated serial queue because as of 11/05/19 on iOS 13.2 the call to the
		// task scheduler can hang indefinitely.
		backgroundTaskDispatchQueue.async {
			do {
				let earliestBeginInterval: TimeInterval = 15 * 60
				let request = BGAppRefreshTaskRequest(identifier: "com.kyrielie.Nectar.FeedRefresh")
				request.earliestBeginDate = Date(timeIntervalSinceNow: earliestBeginInterval)
				try BGTaskScheduler.shared.submit(request)
			} catch {
				Self.logger.error("Could not schedule app refresh: \(error.localizedDescription)")
			}
		}
	}

	nonisolated func performBackgroundFeedRefresh(with task: BGAppRefreshTask) {

		scheduleBackgroundFeedRefresh() // schedule next refresh

		Self.logger.info("Performing background refresh.")

		Task { @MainActor in
			if AccountManager.shared.isSuspended {
				AccountManager.shared.resumeAll()
			}
			let remaining = UIApplication.shared.backgroundTimeRemaining
			if remaining.isFinite {
				AccountManager.shared.backgroundRefreshDeadline = Date().addingTimeInterval(max(0, remaining - Self.backgroundDeadlineSafetyMargin))
			}
			await AccountManager.shared.refreshAll(errorHandler: ErrorHandler.log)
			if !AccountManager.shared.isSuspended {
				self.suspendApplication()
				Self.logger.info("Background refresh completed.")
				task.setTaskCompleted(success: true)
			}
		}

		// set expiration handler
		task.expirationHandler = { [weak task] in
			Self.logger.info("Background refresh terminated for running too long.")
			nonisolated(unsafe) let expiredTask = task
			Task { @MainActor in
				self.suspendApplication()
				expiredTask?.setTaskCompleted(success: false)
			}
		}
	}
}

// MARK: - Handle Notification Actions

private extension AppDelegate {
	func handleMarkAsRead(userInfo: [AnyHashable: Any]) {
		handleStatusNotification(userInfo: userInfo, statusKey: .read)
	}

	func handleMarkAsStarred(userInfo: [AnyHashable: Any]) {
		handleStatusNotification(userInfo: userInfo, statusKey: .starred)
	}

	private func handleStatusNotification(userInfo: [AnyHashable: Any], statusKey: ArticleStatus.Key) {
		guard let articlePathUserInfo = userInfo[UserInfoKey.articlePath] as? [AnyHashable: Any],
			let accountID = articlePathUserInfo[ArticlePathKey.accountID] as? String,
			let articleID = articlePathUserInfo[ArticlePathKey.articleID] as? String else {
				return
		}

		resumeIfNecessary()

		guard let account = AccountManager.shared.existingAccount(accountID: accountID) else {
			assertionFailure("Expected account with \(accountID)")
			Self.logger.error("No account with accountID \(accountID) found from status notification")
			return
		}

		Task { @MainActor in
			try? await account.markArticles(articleIDs: [articleID], statusKey: statusKey, flag: true)
			_ = try? await account.syncArticleStatus()
			prepareAccountsForBackground()
			suspendApplication()
		}
	}
}
