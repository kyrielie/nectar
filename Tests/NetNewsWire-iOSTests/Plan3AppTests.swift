//
//  Plan3AppTests.swift
//  NetNewsWire-iOSTests
//

import XCTest
@testable import Account
import Articles
@testable import Nectar

@MainActor
final class Plan3AppTests: XCTestCase {

	func testDateAddedSortAndPerShelfOverride() {
		let account = Account(dataFolder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path, type: .onMyMac, accountID: UUID().uuidString)
		let url = Account.makeManualImportShelfURL()
		let settings = account.feedSettings(feedURL: url, feedID: url)
		let feed = Feed(account: account, url: url, settings: settings)

		feed.timelineSortField = .dateAdded
		feed.timelineSortDirection = .orderedDescending
		XCTAssertEqual(feed.timelineSortField, .dateAdded)
		XCTAssertEqual(feed.timelineSortDirection, .orderedDescending)
		XCTAssertTrue(feed.hasCustomSortOrder)

		feed.resetSortOrderToDefault()
		XCTAssertNil(feed.timelineSortField)
		XCTAssertNil(feed.timelineSortDirection)
		XCTAssertFalse(feed.hasCustomSortOrder)
	}

	func testCustomIconResolutionOrderAndInvalidation() {
		let account = Account(dataFolder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path, type: .onMyMac, accountID: UUID().uuidString)
		let url = Account.makeManualImportShelfURL()
		let settings = account.feedSettings(feedURL: url, feedID: url)
		let feed = Feed(account: account, url: url, settings: settings)

		let autoData = IconImageCache.shared.imageForFeed(feed)?.image.pngData()
		XCTAssertNotNil(autoData)

		feed.customIcon = .symbol(name: "star.fill", colorHex: "#D97706")
		if let sidebarID = feed.sidebarItemID {
			IconImageCache.shared.invalidate(sidebarItemID: sidebarID)
		}
		let customData = IconImageCache.shared.imageForFeed(feed)?.image.pngData()
		XCTAssertNotNil(customData)
		XCTAssertNotEqual(customData, autoData)
	}

	func testFolderCustomIconsMigrationOnRenameAndDelete() {
		let original = AppDefaults.shared.folderCustomIcons
		defer { AppDefaults.shared.folderCustomIcons = original }

		AppDefaults.shared.folderCustomIcons = [:]
		let parentKey = AppDefaults.folderIconKey(for: ["Fandoms"])
		let childKey = AppDefaults.folderIconKey(for: ["Fandoms", "Favorites"])
		AppDefaults.shared.folderCustomIcons = [
			parentKey: .emoji("✨"),
			childKey: .symbol(name: "heart.fill", colorHex: nil)
		]

		AppDefaults.shared.migrateFolderIconPaths(from: ["Fandoms"], to: ["Archive"])
		XCTAssertNil(AppDefaults.shared.folderCustomIcons[parentKey])
		XCTAssertNil(AppDefaults.shared.folderCustomIcons[childKey])
		XCTAssertEqual(AppDefaults.shared.folderCustomIcons[AppDefaults.folderIconKey(for: ["Archive"])], .emoji("✨"))
		XCTAssertEqual(AppDefaults.shared.folderCustomIcons[AppDefaults.folderIconKey(for: ["Archive", "Favorites"])], .symbol(name: "heart.fill", colorHex: nil))

		AppDefaults.shared.migrateFolderIconPaths(from: ["Archive"], to: nil)
		XCTAssertTrue(AppDefaults.shared.folderCustomIcons.isEmpty)
	}
}
