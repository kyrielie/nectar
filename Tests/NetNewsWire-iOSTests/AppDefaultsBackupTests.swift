//
//  AppDefaultsBackupTests.swift
//  NetNewsWire-iOSTests
//
//  Backup/restore plan, "Suggested build order" step 2 and Correction 4:
//  AppDefaults.backupEligibleKeys is a manually maintained allowlist, not
//  a subtraction from AppDefaults.Key (which is a plain struct of
//  static-let strings, not a CaseIterable enum -- there's no allCases to
//  subtract from, per Correction 3). A named test per excluded key means
//  a future person adding a new migration/state flag to AppDefaults.Key
//  who forgets to also exclude it here gets a signal here, in review --
//  not something a single generic "count matches" test could catch,
//  since a wrongly-included new key would just make the count larger,
//  not wrong-looking on its own.
//

import Foundation
@testable import Account
import AO3Kit
import ArticlesDatabase
import BackupRestore
import Testing
@testable import Nectar

@Suite(.serialized) struct AppDefaultsBackupTests {

	// MARK: - Migration / one-time-onboarding gates
	// Replaying `true` onto a fresh install would skip onboarding or a
	// migration step that install actually needs to run.

	@Test func firstRunDateIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.firstRunDate))
	}

	@Test func didMigrateOKLCHAppearanceIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.didMigrateOKLCHAppearance))
	}

	// MARK: - Bookkeeping, not a preference

	@Test func lastImageCacheFlushDateIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.lastImageCacheFlushDate))
	}

	@Test func lastRefreshIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.lastRefresh))
	}

	// MARK: - State restoration, not a preference

	@Test func selectedArticleIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.selectedArticle))
	}

	@Test func selectedSidebarItemIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.selectedSidebarItem))
	}

	@Test func hideReadFeedsIsExcluded() {
		// Backs StateRestorationInfo (sidebar/timeline UI state), not a
		// Settings-screen row -- see settings-screen.md.
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.hideReadFeeds))
	}

	@Test func expandedContainersIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.expandedContainers))
	}

	@Test func cleanSuiteMigrationPreservesDefaultToolbarConfiguration() {
		let suiteName = "AppDefaultsToolbarMigrationTest-\(UUID().uuidString)"
		let suite = UserDefaults(suiteName: suiteName)!
		defer { suite.removePersistentDomain(forName: suiteName) }

		AppDefaults.shared.migrateLegacyToolbarConfigurationIfNeeded(in: suite, suiteName: suiteName, isFirstRun: true)

		#expect(suite.bool(forKey: AppDefaults.Key.toolbarConfigurationMigratedV1))
		#expect(suite.data(forKey: AppDefaults.Key.toolbarTopConfiguration) == nil)
		#expect(suite.data(forKey: AppDefaults.Key.toolbarBottomConfiguration) == nil)
	}

	@Test func smartFeedsHidingReadArticlesIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.smartFeedsHidingReadArticles))
	}

	@Test func feedsHidingReadArticlesIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.feedsHidingReadArticles))
	}

	@Test func foldersShowingReadArticlesIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.foldersShowingReadArticles))
	}

	@Test func splitViewPreferredDisplayModeIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.splitViewPreferredDisplayMode))
	}

	// MARK: - Fullscreen reading switch

	@Test func articleFullscreenAvailableIsIncluded() {
		// Despite the name, this is the person-set "Show full screen articles"
		// switch (FullScreenReadingViewController). The device check (phone idiom)
		// is separate, in WebViewController.isFullScreenAvailable. Excluding it
		// made a restore leave full screen reading off.
		#expect(AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.articleFullscreenAvailable))
	}

	// MARK: - Ephemeral "Add Feed" sheet state

	@Test func addFeedAccountIDIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.addFeedAccountID))
	}

	@Test func addFeedFolderPathIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.addFeedFolderPath))
	}

	@Test func addFolderAccountIDIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.addFolderAccountID))
	}

	// MARK: - Smart Add state and legacy toolbar migration inputs
	// The toolbar keys are read only by migrateLegacyToolbarConfigurationIfNeeded();
	// their content lives in toolbarTop/BottomConfiguration, which are included.

	@Test func lastImportManualShelfFeedIDIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.lastImportManualShelfFeedID))
	}

	@Test func toolbarConfigurationMigratedV1IsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.toolbarConfigurationMigratedV1))
	}

	@Test func toolbarTopUseOverflowMenuIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.toolbarTopUseOverflowMenu))
	}

	@Test func toolbarBottomUseOverflowMenuIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.toolbarBottomUseOverflowMenu))
	}

	@Test func toolbarTopFunctionOrderIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.toolbarTopFunctionOrder))
	}

	@Test func toolbarBottomFunctionOrderIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.toolbarBottomFunctionOrder))
	}

	// MARK: - Live Take a Break runtime state, not a preference
	// Replaying these onto another device could start or end a lockout
	// there. The Take a Break settings themselves are included.

	@Test func readingTimeRecurringBreakEndDateIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.readingTimeRecurringBreakEndDate))
	}

	@Test func readingTimeSecondsSinceLastBreakIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.readingTimeSecondsSinceLastBreak))
	}

	@Test func readingTimeLastResignDateIsExcluded() {
		#expect(!AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.readingTimeLastResignDate))
	}

	@Test func articleFullscreenEnabledIsIncluded() {
		#expect(AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.articleFullscreenEnabled))
	}

	// MARK: - Completeness: every key in AppDefaults.Key is accounted for
	// by exactly one of backupEligibleKeys or the excluded set asserted
	// above -- catches a new Key added without an explicit decision either
	// way, which none of the individual tests above can catch on their own.

	@Test func everyExcludedKeyAboveIsExhaustive() {
		let excludedByThisFile: Set<String> = [
			AppDefaults.Key.firstRunDate,
			AppDefaults.Key.didMigrateOKLCHAppearance,
			AppDefaults.Key.lastImageCacheFlushDate,
			AppDefaults.Key.lastRefresh,
			AppDefaults.Key.selectedArticle,
			AppDefaults.Key.selectedSidebarItem,
			AppDefaults.Key.lastOpenedSmartShelf,
			AppDefaults.Key.lastOpenedArticleIDsByShelf,
			AppDefaults.Key.hideReadFeeds,
			AppDefaults.Key.expandedContainers,
			AppDefaults.Key.smartFeedsHidingReadArticles,
			AppDefaults.Key.feedsHidingReadArticles,
			AppDefaults.Key.foldersShowingReadArticles,
			AppDefaults.Key.splitViewPreferredDisplayMode,
			AppDefaults.Key.addFeedAccountID,
			AppDefaults.Key.addFeedFolderPath,
			AppDefaults.Key.addFolderAccountID,
			AppDefaults.Key.readingTimeRecurringBreakEndDate,
			AppDefaults.Key.readingTimeSecondsSinceLastBreak,
			AppDefaults.Key.readingTimeLastResignDate,
			AppDefaults.Key.lastImportManualShelfFeedID,
			AppDefaults.Key.toolbarConfigurationMigratedV1,
			AppDefaults.Key.toolbarTopUseOverflowMenu,
			AppDefaults.Key.toolbarBottomUseOverflowMenu,
			AppDefaults.Key.toolbarTopFunctionOrder,
			AppDefaults.Key.toolbarBottomFunctionOrder
		]

		// No overlap: nothing named as excluded above should also appear
		// in backupEligibleKeys.
		let overlap = excludedByThisFile.intersection(AppDefaults.backupEligibleKeys)
		#expect(overlap.isEmpty, "Keys both excluded by this test file and present in backupEligibleKeys: \(overlap)")

		// No duplicates within backupEligibleKeys itself.
		#expect(AppDefaults.backupEligibleKeys.count == Set(AppDefaults.backupEligibleKeys).count)
	}

	@Test func everyDeclaredKeyIsAccountedFor() throws {
		let testsDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
		let repositoryRoot = testsDirectory.deletingLastPathComponent().deletingLastPathComponent()
		let sourceFiles = [
			repositoryRoot.appendingPathComponent("iOS/AppDefaults.swift"),
			repositoryRoot.appendingPathComponent("iOS/ReadingStats/AppDefaults+ReadingStats.swift"),
			repositoryRoot.appendingPathComponent("iOS/ReadingTime/AppDefaults+ReadingTime.swift")
		]
		// Regex literal (not `Regex(String)`) so the output is statically typed and
		// `match.1` works. `\w+` excludes non-key constants such as `folderPathSeparator`.
		let pattern = #/static let \w+ = "(\w+)"/#
		var declaredKeys = Set<String>()
		for file in sourceFiles {
			let source = try String(contentsOf: file, encoding: .utf8)
			for match in source.matches(of: pattern) {
				declaredKeys.insert(String(match.1))
			}
		}

		let excluded: Set<String> = [
			AppDefaults.Key.firstRunDate, AppDefaults.Key.didMigrateOKLCHAppearance,
			AppDefaults.Key.lastImageCacheFlushDate,
			AppDefaults.Key.lastRefresh, AppDefaults.Key.selectedArticle,
			AppDefaults.Key.selectedSidebarItem, AppDefaults.Key.lastOpenedSmartShelf,
			AppDefaults.Key.lastOpenedArticleIDsByShelf, AppDefaults.Key.hideReadFeeds,
			AppDefaults.Key.expandedContainers, AppDefaults.Key.smartFeedsHidingReadArticles,
			AppDefaults.Key.feedsHidingReadArticles, AppDefaults.Key.foldersShowingReadArticles,
			AppDefaults.Key.splitViewPreferredDisplayMode,
			AppDefaults.Key.addFeedAccountID, AppDefaults.Key.addFeedFolderPath,
			AppDefaults.Key.addFolderAccountID,
			AppDefaults.Key.readingTimeRecurringBreakEndDate, AppDefaults.Key.readingTimeSecondsSinceLastBreak,
			AppDefaults.Key.readingTimeLastResignDate,
			AppDefaults.Key.lastImportManualShelfFeedID,
			AppDefaults.Key.toolbarConfigurationMigratedV1,
			AppDefaults.Key.toolbarTopUseOverflowMenu, AppDefaults.Key.toolbarBottomUseOverflowMenu,
			AppDefaults.Key.toolbarTopFunctionOrder, AppDefaults.Key.toolbarBottomFunctionOrder
		]
		let accountedFor = excluded.union(AppDefaults.backupEligibleKeys)
		let activeDeclaredKeys = declaredKeys.filter { !$0.hasPrefix("toolbarFn") }
		#expect(activeDeclaredKeys == accountedFor, "Every AppDefaults.Key must be explicitly included or excluded. Missing: \(activeDeclaredKeys.subtracting(accountedFor)); unexpected: \(accountedFor.subtracting(activeDeclaredKeys))")
	}

	// MARK: - App-group preferences

	/// Each app-group key must be the one its preference type really reads and writes, or the
	/// setting silently drops out of backups.
	@Test func appGroupBackupKeysMatchTheirPreferenceTypes() {
		let defaults = NectarAppGroupUserDefaults.store
		let originals = AppDefaults.appGroupBackupEligibleKeys.map { ($0, defaults.object(forKey: $0)) }
		defer {
			for (key, value) in originals {
				if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
			}
		}
		let store = AppDefaults.shared

		AO3KudosOnLikePreference.isEnabled = true
		#expect(store.object(forKey: "ao3KudosOnLikeEnabled") as? Bool == true)
		AO3PrefetchNewWorksPreference.isEnabled = true
		#expect(store.object(forKey: "ao3PrefetchNewWorksEnabled") as? Bool == true)
		AmbrosiaAO3NetworkPreference.updatesEnabled = true
		#expect(store.object(forKey: "ambrosiaAO3StatsUpdatesEnabled") as? Bool == true)
		AO3PrefaceRefetchPreference.current = .daily
		#expect(store.object(forKey: "ao3PrefaceRefetchInterval") as? String == AO3PrefaceRefetchInterval.daily.rawValue)
		AmbrosiaFeedPreferences.feedMode = .full
		#expect(store.object(forKey: "ambrosiaFeedMode") as? String == AmbrosiaFeedMode.full.rawValue)
		AmbrosiaFeedPreferences.lanAutoPrefetchEnabled = false
		#expect(store.object(forKey: "ambrosiaLANAutoPrefetchEnabled") as? Bool == false)
		FullTextSearchPreference.isEnabled = false
		#expect(store.object(forKey: "fullTextSearchEnabled") as? Bool == false)
	}

	@Test func appGroupKeysAreNeverAlsoAppDefaultsKeys() {
		#expect(Set(AppDefaults.appGroupBackupEligibleKeys).isDisjoint(with: AppDefaults.backupEligibleKeys))
	}

	@Test func readingGoalKeysAreIncluded() {
		#expect(AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.readingGoalTargetWorks))
		#expect(AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.readingGoalTargetWords))
	}

	@Test func widgetBackupKeysMatchTheirPreferenceTypes() {
		let defaults = WidgetPreferences.userDefaults
		let originals = AppDefaults.widgetBackupEligibleKeys.map { ($0, defaults.object(forKey: $0)) }
		defer {
			for (key, value) in originals {
				if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
			}
		}
		let store = AppDefaults.shared

		WidgetDefaultStylePreference.set(.ao3)
		#expect(store.object(forKey: WidgetAppGroup.defaultStyleKey) as? String == WidgetStyle.ao3.rawValue)
		WidgetRatingCeilingPreference.set(.teenAndUp)
		#expect(store.object(forKey: WidgetAppGroup.ratingCeilingKey) as? String == WidgetRatingCeiling.teenAndUp.rawValue)
		WidgetPreferences.bookPool = .loved
		#expect(store.object(forKey: "widget.bookPool") as? String == WidgetBookPool.loved.rawValue)
		WidgetPreferences.onThisDayOnly = true
		#expect(store.object(forKey: "widget.onThisDayOnly") as? Bool == true)
		WidgetPreferences.quoteField = .summaries
		#expect(store.object(forKey: "widget.quoteField") as? String == WidgetQuoteField.summaries.rawValue)
		WidgetPreferences.tagMode = .customMaxWorks
		#expect(store.object(forKey: "widget.tagMode") as? String == WidgetTagMode.customMaxWorks.rawValue)
		WidgetPreferences.tagMaxWorkCount = 12
		#expect(store.object(forKey: "widget.tagMaxWorkCount") as? Int == 12)
		WidgetPreferences.rotationCadence = .every4Hours
		#expect(store.object(forKey: "widget.rotationCadence") as? String == WidgetRotationCadence.every4Hours.rawValue)
		WidgetPreferences.sentencePaperStyle = .sepia
		#expect(store.object(forKey: "widget.sentencePaperStyle") as? String == WidgetSentencePaperStyle.sepia.rawValue)
		WidgetPreferences.sentenceFontStyle = .serif
		#expect(store.object(forKey: "widget.sentenceFontStyle") as? String == WidgetSentenceFontStyle.serif.rawValue)
		WidgetPreferences.sentenceAlignment = .center
		#expect(store.object(forKey: "widget.sentenceAlignment") as? String == WidgetSentenceAlignment.center.rawValue)
		WidgetPreferences.sentenceTextSize = .large
		#expect(store.object(forKey: "widget.sentenceTextSize") as? String == WidgetSentenceTextSize.large.rawValue)
		WidgetPreferences.tagPillStyle = .ambrosiaTinted
		#expect(store.object(forKey: "widget.tagPillStyle") as? String == WidgetTagPillStyle.ambrosiaTinted.rawValue)
	}

	@Test func widgetBackupKeysAreNeverAlsoAppDefaultsKeys() {
		#expect(Set(AppDefaults.widgetBackupEligibleKeys).isDisjoint(with: AppDefaults.backupEligibleKeys))
		#expect(Set(AppDefaults.widgetBackupEligibleKeys).isDisjoint(with: AppDefaults.appGroupBackupEligibleKeys))
	}

	// MARK: - Notification contracts

	@MainActor
	@Test func postBackupRestoreNotificationsMatchesProductionObserverFilters() {
		final class CountsBox: @unchecked Sendable {
			var counts: [Notification.Name: Int] = [:]
		}
		let center = NotificationCenter.default
		let box = CountsBox()

		let expectedFilters: [(Notification.Name, AnyObject?)] = [
			(.userInterfaceColorPaletteDidUpdate, AppDefaults.self),
			(.folderCustomIconsDidChange, nil),
			(.TagIgnoreRulesDidChange, nil),
			(.toolbarConfigurationDidChange, nil),
			(.CurrentArticleThemeDidChangeNotification, nil),
			(.readingStatsDidChange, nil),
			(.readingTimeUsageDidChange, nil),
			(.fullTextSearchSettingDidChange, nil)
		]

		let tokens = expectedFilters.map { name, object in
			center.addObserver(forName: name, object: object, queue: nil) { _ in
				box.counts[name, default: 0] += 1
			}
		}
		defer {
			for token in tokens {
				center.removeObserver(token)
			}
		}

		AppDefaults.shared.postBackupRestoreNotifications()

		for (name, _) in expectedFilters {
			#expect(box.counts[name] == 1, "Expected observer for \(name.rawValue) to fire once")
		}
	}

	@MainActor
	@Test func twoAccountBackupRestoreRoundTrip() async throws {
		let sharedFolderName = "onmymac_roundtrip_\(UUID().uuidString)"
		let sourceRoot = FileManager.default.temporaryDirectory.appendingPathComponent("BackupRoundTrip-Src-\(UUID().uuidString)", isDirectory: true)
		let destRoot = FileManager.default.temporaryDirectory.appendingPathComponent("BackupRoundTrip-Dst-\(UUID().uuidString)", isDirectory: true)
		let sourceFolder = sourceRoot.appendingPathComponent(sharedFolderName, isDirectory: true)
		let destFolder = destRoot.appendingPathComponent(sharedFolderName, isDirectory: true)
		try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
		try FileManager.default.createDirectory(at: destFolder, withIntermediateDirectories: true)
		defer {
			try? FileManager.default.removeItem(at: sourceRoot)
			try? FileManager.default.removeItem(at: destRoot)
		}

		let sourceAccount = Account(dataFolder: sourceFolder.path, type: .onMyMac, accountID: "src-\(UUID().uuidString)")
		AccountManager.shared.testOnly_registerAccount(sourceAccount)

		let importResult = await sourceAccount.importAO3Links(
			"https://archiveofourown.org/works/777888",
			destination: .newShelf(name: "Weekend TBR", container: sourceAccount, customIcon: .emoji("📖"))
		)
		let sourceFeed = try #require(importResult.feed)
		sourceFeed.editedName = "Custom Restored Shelf"
		sourceFeed.customIcon = .emoji("📖")
		_ = await sourceAccount.addTagIgnoreRuleAsync(kind: .fandom, value: "Excluded Fandom")
		#expect(sourceAccount.unreadCount == 1)

		let zipURL = try await BackupManager.exportBackup(includeSettings: true)
		defer { try? FileManager.default.removeItem(at: zipURL) }

		AccountManager.shared.deleteAccount(sourceAccount)

		let destAccount = Account(dataFolder: destFolder.path, type: .onMyMac, accountID: "dst-\(UUID().uuidString)")
		AccountManager.shared.testOnly_registerAccount(destAccount)
		defer { AccountManager.shared.deleteAccount(destAccount) }

		final class Counter: @unchecked Sendable {
			var count = 0
		}
		let statusesDidChange = Counter()
		let membershipsDidChange = Counter()
		let tagIgnoreDidChange = Counter()
		let center = NotificationCenter.default
		let tokens = [
			center.addObserver(forName: .StatusesDidChange, object: destAccount, queue: .main) { _ in
				statusesDidChange.count += 1
			},
			center.addObserver(forName: .ShelfMembershipsDidChange, object: destAccount, queue: .main) { _ in
				membershipsDidChange.count += 1
			},
			center.addObserver(forName: .TagIgnoreRulesDidChange, object: destAccount, queue: .main) { _ in
				tagIgnoreDidChange.count += 1
			}
		]
		defer {
			for token in tokens {
				center.removeObserver(token)
			}
		}

		let backupResult = try await BackupManager.importBackup(from: zipURL, includeSettings: true)
		#expect(backupResult.matchedAccountFolderNames.contains(sharedFolderName))

		// Assert without recreating destAccount: FeedSettings, unread counts, tag ignore rules, and notifications.
		let restoredFeed = try #require(destAccount.flattenedFeeds().first(where: { $0.url == sourceFeed.url }))
		#expect(restoredFeed.editedName == "Custom Restored Shelf")
		#expect(restoredFeed.customIcon == .emoji("📖"))
		#expect(destAccount.unreadCount == 1)
		let restoredRules = await destAccount.fetchTagIgnoreRulesAsync()
		#expect(restoredRules.contains(where: { $0.value == "Excluded Fandom" }))
		#expect(statusesDidChange.count == 1)
		#expect(membershipsDidChange.count == 1)
		#expect(tagIgnoreDidChange.count == 1)
	}

	@MainActor
	@Test func importBackupWithIncludeSettingsFalseLeavesLocalAppDefaultsUntouched() async throws {
		let sharedFolderName = "onmymac_nosettings_\(UUID().uuidString)"
		let sourceRoot = FileManager.default.temporaryDirectory.appendingPathComponent("BackupNoSettings-Src-\(UUID().uuidString)", isDirectory: true)
		let destRoot = FileManager.default.temporaryDirectory.appendingPathComponent("BackupNoSettings-Dst-\(UUID().uuidString)", isDirectory: true)
		let sourceFolder = sourceRoot.appendingPathComponent(sharedFolderName, isDirectory: true)
		let destFolder = destRoot.appendingPathComponent(sharedFolderName, isDirectory: true)
		try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
		try FileManager.default.createDirectory(at: destFolder, withIntermediateDirectories: true)
		defer {
			try? FileManager.default.removeItem(at: sourceRoot)
			try? FileManager.default.removeItem(at: destRoot)
		}

		let originalSort = AppDefaults.shared.timelineSortDirection
		defer { AppDefaults.shared.timelineSortDirection = originalSort }

		let sourceAccount = Account(dataFolder: sourceFolder.path, type: .onMyMac, accountID: "src-\(UUID().uuidString)")
		AccountManager.shared.testOnly_registerAccount(sourceAccount)
		AppDefaults.shared.timelineSortDirection = .orderedAscending
		let zipURL = try await BackupManager.exportBackup(includeSettings: true)
		defer { try? FileManager.default.removeItem(at: zipURL) }
		AccountManager.shared.deleteAccount(sourceAccount)

		let destAccount = Account(dataFolder: destFolder.path, type: .onMyMac, accountID: "dst-\(UUID().uuidString)")
		AccountManager.shared.testOnly_registerAccount(destAccount)
		defer { AccountManager.shared.deleteAccount(destAccount) }

		AppDefaults.shared.timelineSortDirection = .orderedDescending
		var hookCalled = false
		_ = try await BackupManager.importBackup(from: zipURL, includeSettings: false, onSettingsRestored: {
			hookCalled = true
		})
		#expect(!hookCalled)
		#expect(AppDefaults.shared.timelineSortDirection == .orderedDescending)
	}

	@MainActor
	@Test func importBackupReconcilesFullTextSearchInBothDirections() async throws {
		let sharedFolderName = "onmymac_fts_reconcile_\(UUID().uuidString)"
		let sourceRoot = FileManager.default.temporaryDirectory.appendingPathComponent("BackupFTS-Src-\(UUID().uuidString)", isDirectory: true)
		let destRoot = FileManager.default.temporaryDirectory.appendingPathComponent("BackupFTS-Dst-\(UUID().uuidString)", isDirectory: true)
		let sourceFolder = sourceRoot.appendingPathComponent(sharedFolderName, isDirectory: true)
		let destFolder = destRoot.appendingPathComponent(sharedFolderName, isDirectory: true)
		try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
		try FileManager.default.createDirectory(at: destFolder, withIntermediateDirectories: true)
		defer {
			try? FileManager.default.removeItem(at: sourceRoot)
			try? FileManager.default.removeItem(at: destRoot)
		}

		let originalFTS = FullTextSearchPreference.isEnabled
		defer { FullTextSearchPreference.isEnabled = originalFTS }

		// Export backup with FTS OFF.
		FullTextSearchPreference.isEnabled = false
		let srcAccountOff = Account(dataFolder: sourceFolder.path, type: .onMyMac, accountID: "src-off-\(UUID().uuidString)")
		AccountManager.shared.testOnly_registerAccount(srcAccountOff)
		let zipWithFTSOff = try await BackupManager.exportBackup(includeSettings: true)
		defer { try? FileManager.default.removeItem(at: zipWithFTSOff) }
		AccountManager.shared.deleteAccount(srcAccountOff)

		// Export backup with FTS ON.
		FullTextSearchPreference.isEnabled = true
		try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
		let srcAccountOn = Account(dataFolder: sourceFolder.path, type: .onMyMac, accountID: "src-on-\(UUID().uuidString)")
		AccountManager.shared.testOnly_registerAccount(srcAccountOn)
		let zipWithFTSOn = try await BackupManager.exportBackup(includeSettings: true)
		defer { try? FileManager.default.removeItem(at: zipWithFTSOn) }
		AccountManager.shared.deleteAccount(srcAccountOn)

		// Start destination account with FTS ON.
		FullTextSearchPreference.isEnabled = true
		let destAccount = Account(dataFolder: destFolder.path, type: .onMyMac, accountID: "dst-fts-\(UUID().uuidString)")
		AccountManager.shared.testOnly_registerAccount(destAccount)
		defer { AccountManager.shared.deleteAccount(destAccount) }
		#expect(await destAccount.fetchFTSIndexStatusAsync().isTablePresent)

		// ON -> OFF restore drops search table and updates in-memory flag.
		_ = try await BackupManager.importBackup(from: zipWithFTSOff, includeSettings: true) {
			await AccountManager.shared.reconcileFullTextSearchSettingAsync()
		}
		#expect(!FullTextSearchPreference.isEnabled)
		#expect(!destAccount.isFTSEnabled)
		#expect(!(await destAccount.fetchFTSIndexStatusAsync().isTablePresent))

		// OFF -> ON restore recreates search table and updates in-memory flag.
		_ = try await BackupManager.importBackup(from: zipWithFTSOn, includeSettings: true) {
			await AccountManager.shared.reconcileFullTextSearchSettingAsync()
		}
		#expect(FullTextSearchPreference.isEnabled)
		#expect(destAccount.isFTSEnabled)
		#expect(await destAccount.fetchFTSIndexStatusAsync().isTablePresent)
	}

	@Test("hapticsEnabled defaults to true, persists toggling, and is backed up")
	func hapticsEnabledDefaultsTrueAndIsBackedUp() {
		let previous = AppDefaults.shared.hapticsEnabled
		defer { AppDefaults.shared.hapticsEnabled = previous }

		#expect(AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.hapticsEnabled))
		AppDefaults.store.removeObject(forKey: AppDefaults.Key.hapticsEnabled)
		#expect(AppDefaults.shared.hapticsEnabled)

		AppDefaults.shared.hapticsEnabled = false
		#expect(!AppDefaults.shared.hapticsEnabled)
		AppDefaults.shared.hapticsEnabled = true
		#expect(AppDefaults.shared.hapticsEnabled)
	}
}
