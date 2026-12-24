//
//  OrphanedWorksFeedDelegate.swift
//  Nectar
//

import Foundation
import RSCore
import Articles
import ArticlesDatabase
import Account
import Images

/// Hidden smart shelf for works that are not currently a member of any shelf
/// (`NOT EXISTS (SELECT 1 FROM shelfMemberships ...)`). Not listed in
/// `SmartFeedsController.smartFeeds`; opened from Settings → Library Stats &
/// Storage or Library Cleanup.
@MainActor struct OrphanedWorksFeedDelegate: SmartFeedDelegate {

	var sidebarItemID: SidebarItemIdentifier? {
		SidebarItemIdentifier.smartFeed(String(describing: OrphanedWorksFeedDelegate.self))
	}

	let nameForDisplay = NSLocalizedString("Unshelved Works", comment: "Hidden smart shelf title for works not on any shelf")
	let fetchType: FetchType = .orphaned(nil)

	var smallIcon: IconImage? {
		if let image = RSImage(symbol: "tray") {
			return IconImage(image, isSymbol: true, isBackgroundSuppressed: true, preferredColor: Assets.Colors.secondaryAccent)
		}
		return Assets.Images.unreadFeed
	}

	func fetchUnreadCount(account: Account) async -> Int {
		await account.fetchOrphanedArticlesCountAsync()
	}
}
