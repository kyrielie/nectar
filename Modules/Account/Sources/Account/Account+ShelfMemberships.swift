//
//  Account+ShelfMemberships.swift
//  Account
//
//  1-query shelf membership mutation APIs on Account.
//

import Foundation
import Articles
import ArticlesDatabase

public extension Notification.Name {
	static let ShelfMembershipsDidChange = Notification.Name("ShelfMembershipsDidChange")
}

@MainActor
public extension Account {

	func addMembership(workID: String, toFeedID feedID: String) async {
		await database.addMembership(workID: workID, toFeedID: feedID)
		let affectedFeeds = Set([existingFeed(withFeedID: feedID)].compactMap { $0 })
		postShelfMembershipsDidChange(workID: workID, affectedFeeds: affectedFeeds)
	}

	func removeMembership(workID: String, fromFeedID feedID: String) async {
		await database.removeMembership(workID: workID, fromFeedID: feedID)
		let affectedFeeds = Set([existingFeed(withFeedID: feedID)].compactMap { $0 })
		postShelfMembershipsDidChange(workID: workID, affectedFeeds: affectedFeeds)
	}

	func moveMembership(workID: String, fromFeedID: String, toFeedID: String) async {
		guard fromFeedID != toFeedID else { return }
		await database.moveMembership(workID: workID, fromFeedID: fromFeedID, toFeedID: toFeedID)
		let affectedFeeds = Set([existingFeed(withFeedID: fromFeedID), existingFeed(withFeedID: toFeedID)].compactMap { $0 })
		postShelfMembershipsDidChange(workID: workID, affectedFeeds: affectedFeeds)
	}

	private func postShelfMembershipsDidChange(workID: String, affectedFeeds: Set<Feed>) {
		if !affectedFeeds.isEmpty {
			updateUnreadCounts(feeds: affectedFeeds)
		}
		var userInfo: [AnyHashable: Any] = [
			UserInfoKey.articleIDs: [workID]
		]
		if !affectedFeeds.isEmpty {
			userInfo[UserInfoKey.feeds] = affectedFeeds
		}
		NotificationCenter.default.post(name: .ShelfMembershipsDidChange, object: self, userInfo: userInfo)
	}
}
