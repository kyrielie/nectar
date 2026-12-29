//
//  AppDelegate.swift
//  NetNewsWire
//
//  Created by Maurice Parker on 6/28/19.
//  Copyright © 2019 Ranchero Software. All rights reserved.
//

import UIKit
import UserNotifications
import Account
import ArticleTheming

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {

	var window: UIWindow?
	var coordinator: SceneCoordinator!
	private var readingTimeOverlay: ReadingTimeEnforcementOverlay?
	private var readingTimeBreakView: ReadingTimeBreakView?

	// UIWindowScene delegate

	func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {

		let rootViewController = window!.rootViewController as! RootSplitViewController
		rootViewController.presentsWithGesture = true
		rootViewController.showsSecondaryOnlyButton = true
		rootViewController.preferredDisplayMode = UISplitViewController.DisplayMode(rawValue: AppDefaults.shared.splitViewPreferredDisplayMode) ?? .oneBesideSecondary

		// On first run on iPad, show all three columns so the sidebar is visible
		if AppDefaults.shared.isFirstRun && UIDevice.current.userInterfaceIdiom == .pad {
			rootViewController.preferredDisplayMode = .twoBesideSecondary
		}

		coordinator = SceneCoordinator(rootSplitViewController: rootViewController)
		rootViewController.coordinator = coordinator
		rootViewController.delegate = coordinator

		// Apply overrideUserInterfaceStyle only after coordinator is wired up:
		// changing the style can synchronously collapse UISplitViewController,
		// triggering MainTimelineModernViewController.viewDidLoad() which asserts
		// coordinator != nil.
		updateUserInterfaceStyle()
		window!.tintColor = Assets.Colors.primaryAccent

		// window.tintColor is a set-once property (see handleAccentColorDidChange's
		// doc comment below) -- it only repaints on its own when the color object
		// assigned to it is a genuinely dynamic (light/dark-adapting) UIColor, which
		// is true for Assets.Colors.primaryAccent's `.default` case but not for any
		// custom AccentColor (a fixed hex, deliberately the same in both
		// appearances). Registering for UITraitUserInterfaceStyle here closes that
		// gap explicitly instead of relying on that incidental behavior.
		window!.observeTraits([.userInterfaceStyle]) { (window: UIWindow, previousTraitCollection: UITraitCollection) in
			guard window.traitCollection.userInterfaceStyle != previousTraitCollection.userInterfaceStyle else { return }
			window.tintColor = Assets.Colors.primaryAccent
		}
		NotificationCenter.default.addObserver(self, selector: #selector(readingTimeLimitReached(_:)), name: .readingTimeLimitReached, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(readingTimeEnforcementDidClear(_:)), name: .readingTimeEnforcementDidClear, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(readingTimeBreakReached(_:)), name: .readingTimeBreakReached, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(readingTimeBreakDidClear(_:)), name: .readingTimeBreakDidClear, object: nil)

		if !ReadingTimeTracker.shared.activeReasons.isEmpty {
			presentReadingTimeOverlayIfNeeded()
		}

		let incomingURL = connectionOptions.urlContexts.first?.url
		let hasExternalWidgetRoute = incomingURL.map { WidgetDeepLinkRouter.parse($0) != nil } ?? false
		coordinator.restoreWindowState(suppressColumnPresentation: hasExternalWidgetRoute)
		presentUnsupportedLegacySchemaAlertIfNeeded(on: rootViewController)

		NotificationCenter.default.addObserver(self, selector: #selector(handleUserInterfaceColorPaletteDidUpdate(_:)), name: .userInterfaceColorPaletteDidUpdate, object: AppDefaults.self)
		NotificationCenter.default.addObserver(self, selector: #selector(handleAccentColorDidChange(_:)), name: .accentColorDidChange, object: nil)

		if connectionOptions.urlContexts.first?.url != nil {
			self.scene(scene, openURLContexts: connectionOptions.urlContexts)
			return
		}

		if let shortcutItem = connectionOptions.shortcutItem {
			handleShortcutItem(shortcutItem)
			return
		}

		if let notificationResponse = connectionOptions.notificationResponse {
			coordinator.handle(notificationResponse)
			return
		}

		// Handle activities from external sources (Handoff, Spotlight, Siri Shortcuts).
		// Skip handling session.stateRestorationActivity since UserDefaults now handles state restoration.
		if let userActivity = connectionOptions.userActivities.first {
			coordinator.handle(userActivity)
		}
	}

	@objc private func readingTimeLimitReached(_ note: Notification) {
		presentReadingTimeOverlayIfNeeded()
	}

	private func presentReadingTimeOverlayIfNeeded() {
		guard let window else { return }
		readingTimeBreakView?.hide()
		if readingTimeOverlay == nil { readingTimeOverlay = ReadingTimeEnforcementOverlay() }
		readingTimeOverlay?.show(in: window, reasons: ReadingTimeTracker.shared.activeReasons, bedtimeEndMinutesFromMidnight: AppDefaults.shared.readingTimeBedtimeEndMinutesFromMidnight)
	}

	@objc private func readingTimeEnforcementDidClear(_ note: Notification) {
		readingTimeOverlay?.hide()
	}

	@objc private func readingTimeBreakReached(_ note: Notification) {
		guard let window else { return }
		if readingTimeBreakView == nil { readingTimeBreakView = ReadingTimeBreakView() }
		readingTimeBreakView?.show(in: window)
	}

	@objc private func readingTimeBreakDidClear(_ note: Notification) {
		readingTimeBreakView?.hide()
	}

	func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
		appDelegate.resumeIfNecessary()
		handleShortcutItem(shortcutItem)
		completionHandler(true)
	}

	func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
		appDelegate.resumeIfNecessary()
		coordinator.handle(userActivity)
	}

	deinit {
		NotificationCenter.default.removeObserver(self)
	}

	func sceneDidEnterBackground(_ scene: UIScene) {
		coordinator.didEnterBackground()
		appDelegate.prepareAccountsForBackground()
		Task {
			await AO3ImportMetadataQueue.shared.pauseForBackground()
		}
	}

	func sceneWillEnterForeground(_ scene: UIScene) {
		WidgetSnapshotWriter.shared.startObservingIfNeeded()
		Task { @MainActor in
			await WidgetSnapshotWriter.shared.drainPendingActionsAndRefreshIfNeeded()
		}
		AutomaticBackupManager.shared.runForegroundCatchUpIfNeeded()
		appDelegate.resumeIfNecessary()
		appDelegate.prepareAccountsForForeground()
		coordinator.webViewProvider.replenishQueueIfNeeded()
		coordinator.resetFocus()
		Task {
			await AO3ImportMetadataQueue.shared.resumeFromBackground()
		}
	}

	func stateRestorationActivity(for scene: UIScene) -> NSUserActivity? {
		return coordinator.stateRestorationActivity
	}

	// API

	func handle(_ response: UNNotificationResponse) {
		appDelegate.resumeIfNecessary()
		coordinator.handle(response)
	}

	func suspend() {
		coordinator.suspend()
	}

	func cleanUp(conditional: Bool) {
		coordinator.cleanUp(conditional: conditional)
	}

	private func presentUnsupportedLegacySchemaAlertIfNeeded(on rootViewController: RootSplitViewController) {
		guard let legacyVersion = AccountManager.shared.unsupportedLegacySchemaVersion else {
			return
		}
		DispatchQueue.main.async {
			let presenter = rootViewController.topmostPresentedViewController
			let alert = UIAlertController(
				title: NSLocalizedString("Incompatible Library Database", comment: "Legacy database alert title"),
				message: String.localizedStringWithFormat(
					NSLocalizedString(
						"The on-disk library uses schema v%u, which cannot be opened directly in this release. Restore from a v2 backup or reinstall the app to start with a fresh database.",
						comment: "Legacy database alert message"
					),
					legacyVersion
				),
				preferredStyle: .alert
			)
			alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "OK"), style: .default))
			presenter.present(alert, animated: true)
		}
	}

	// Handle Opening of URLs

	private nonisolated static func isInDocumentsInbox(_ url: URL) -> Bool {
		guard let documentsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
			return false
		}
		let inboxPath = documentsURL.appendingPathComponent("Inbox", isDirectory: true).standardizedFileURL.path
		let candidatePath = url.standardizedFileURL.path
		return candidatePath.hasPrefix(inboxPath + "/")
	}

	@concurrent
	private static func copyOpenInFileToTemp(from sourceURL: URL) async throws -> URL {
		let didAccess = sourceURL.startAccessingSecurityScopedResource()
		defer {
			if didAccess {
				sourceURL.stopAccessingSecurityScopedResource()
			}
		}
		let tempCopy = FileManager.default.temporaryDirectory
			.appendingPathComponent("OpenIn-\(UUID().uuidString)-\(sourceURL.lastPathComponent)")
		try FileManager.default.copyItem(at: sourceURL, to: tempCopy)
		if isInDocumentsInbox(sourceURL) {
			try? FileManager.default.removeItem(at: sourceURL)
		}
		return tempCopy
	}

	func scene(_ scene: UIScene, openURLContexts urlContexts: Set<UIOpenURLContext>) {
		guard let context = urlContexts.first else { return }
		appDelegate.resumeIfNecessary()

		DispatchQueue.main.async {

			let urlString = context.url.absoluteString

			// Handle the feed: and feeds: schemes
			let scheme = context.url.scheme?.lowercased()
			if scheme == "feed" || scheme == "feeds" {
				let normalizedURLString = urlString.normalizedURL
				Task { @MainActor [weak self] in
					guard let self else { return }
					await self.coordinator.prepareForExternalRoute()
					if normalizedURLString.mayBeURL {
						self.coordinator.showAddFeed(initialFeed: normalizedURLString, initialFeedName: nil)
					}
				}
				return
			}

			let sourceURL = context.url
			if sourceURL.standardizedFileURL.path.hasSuffix(ArticleTheme.nnwThemeSuffix) {
				if Self.isInDocumentsInbox(sourceURL) {
					Task { @MainActor [weak self] in
						guard let self else { return }
						do {
							let tempCopy = try await Self.copyOpenInFileToTemp(from: sourceURL)
							self.coordinator.importTheme(url: tempCopy)
						} catch {
							self.coordinator.rootSplitViewController.topmostPresentedViewController.presentError(error)
						}
					}
				} else {
					self.coordinator.importTheme(url: sourceURL)
				}
				return
			}

			if sourceURL.isFileURL {
				let ext = sourceURL.pathExtension.lowercased()
				if ext == "zip" || ext == "opml" {
					Task { @MainActor [weak self] in
						guard let self else { return }
						do {
							let tempCopy = try await Self.copyOpenInFileToTemp(from: sourceURL)
							let presenter = self.coordinator.rootSplitViewController.topmostPresentedViewController
							if ext == "zip" {
								BackupRestoreCoordinator.begin(presentingController: presenter, zipURL: tempCopy)
							} else {
								OPMLImportCoordinator.begin(presentingController: presenter, fileURL: tempCopy)
							}
						} catch {
							self.coordinator.rootSplitViewController.topmostPresentedViewController.presentError(error)
						}
					}
					return
				}
			}

			// Handle Share Extension / deep-link Smart Add URLs: nectar://smart-add?text={payload}
			if let payloadText = ShareExtensionHandoff.extractPayloadText(from: context.url) {
				Task { @MainActor [weak self] in
					guard let self else { return }
					await self.coordinator.prepareForExternalRoute()
					self.coordinator.presentSmartAddFromExternalURL(initialText: payloadText)
				}
				return
			}

			// Handle widget deep links: nectar://article/{id}, nectar://stats, nectar://search, nectar://random-tbr
			if WidgetDeepLinkRouter.handle(context.url, coordinator: self.coordinator) {
				return
			}

			// Handle theme URLs: nectar://theme/add?url={url}
			guard let comps = URLComponents(url: context.url, resolvingAgainstBaseURL: false),
				  "theme" == comps.host,
				 let queryItems = comps.queryItems else {
				return
			}

			if let providedThemeURL = queryItems.first(where: { $0.name == "url" })?.value {
				guard let themeURL = URL(string: providedThemeURL) else {
					return
				}

				do {
					try ArticleThemeDownloader.validateDownloadURL(themeURL)
				} catch {
					NotificationCenter.default.post(name: .didFailToImportThemeWithError, object: nil, userInfo: ["error": error])
					return
				}

				let request = URLRequest(url: themeURL)

				DispatchQueue.main.async {
					NotificationCenter.default.post(name: .didBeginDownloadingTheme, object: nil)
				}
				let task = URLSession.shared.downloadTask(with: request) { location, response, error in
					// Every failure is reported; nothing is dropped silently.
					func fail(_ error: Error) {
						Task { @MainActor in
							NotificationCenter.default.post(name: .didFailToImportThemeWithError, object: nil, userInfo: ["error": error])
						}
					}

					if let error {
						fail(error)
						return
					}

					// URLSessionDownloadTask deletes the temp file at `location` as soon
					// as this completion handler returns -- moving it off to the app's
					// own Downloads directory must happen synchronously, here, rather
					// than inside an async Task hop (which runs on a later runloop turn,
					// by which point the temp file is very likely already gone: "...tmp
					// couldn't be moved to Downloads because either the former doesn't
					// exist..."). The unzip/notification work that follows doesn't touch
					// the vanishing temp file, so only the move itself needs to be
					// synchronous; that can safely continue on the main actor.
					do {
						try ArticleThemeDownloader.validateDownloadResponse(response)
						guard let location else {
							throw ArticleThemeDownloader.ArticleThemeDownloaderError.noThemeFile
						}
						let movedFileLocation = try ArticleThemeDownloader.shared.moveDownloadedTheme(from: location)
						Task.detached(priority: .userInitiated) {
							do {
								try ArticleThemeDownloader.shared.finishImportingTheme(at: movedFileLocation)
							} catch {
								await MainActor.run {
									NotificationCenter.default.post(name: .didFailToImportThemeWithError, object: nil, userInfo: ["error": error])
								}
							}
						}
					} catch {
						fail(error)
					}
				}
				task.resume()
			} else {
				return
			}
		}
	}
}

private extension SceneDelegate {

	func handleShortcutItem(_ shortcutItem: UIApplicationShortcutItem) {
		switch shortcutItem.type {
		case "com.ranchero.NetNewsWire.FirstUnread":
			coordinator.selectFirstUnreadInAllUnread()
		case "com.ranchero.NetNewsWire.ShowSearch":
			coordinator.showSearch()
		case "com.ranchero.NetNewsWire.ShowAdd":
			coordinator.showAddFeed()
		default:
			break
		}
	}

	@objc func handleUserInterfaceColorPaletteDidUpdate(_ notification: Notification) {
		assert(Thread.isMainThread)
		Task {
			updateUserInterfaceStyle()
		}
	}

	/// `window.tintColor` is set once from `Assets.Colors.primaryAccent` at
	/// scene connection (line 22) and not read again on its own -- unlike
	/// most `Assets.Colors.primaryAccent`/`.secondaryAccent` call sites,
	/// which are tintColor assignments re-evaluated on every draw/appearance
	/// change, `window.tintColor` only changes when explicitly reassigned.
	/// This mirrors `handleUserInterfaceColorPaletteDidUpdate` for the same
	/// reason: a property set once needs an explicit update path when its
	/// source value changes after the fact.
	@objc func handleAccentColorDidChange(_ notification: Notification) {
		assert(Thread.isMainThread)
		window?.tintColor = Assets.Colors.primaryAccent
	}

	@MainActor func updateUserInterfaceStyle() {
		switch AppDefaults.userInterfaceColorPalette {
		case .automatic:
			self.window?.overrideUserInterfaceStyle = .unspecified
		case .light:
			self.window?.overrideUserInterfaceStyle = .light
		case .dark:
			self.window?.overrideUserInterfaceStyle = .dark
		}
	}
}
