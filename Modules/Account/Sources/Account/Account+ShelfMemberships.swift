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
		let feed = existingFeed(withFeedID: feedID)
		let affectedFeeds = Set([feed].compactMap { $0 })
		recordShelfActivity(feedID: feedID, shelfName: feed?.nameForDisplay, workID: workID, action: "added")
		postShelfMembershipsDidChange(workID: workID, affectedFeeds: affectedFeeds)
	}

	func removeMembership(workID: String, fromFeedID feedID: String) async {
		await database.removeMembership(workID: workID, fromFeedID: feedID)
		let feed = existingFeed(withFeedID: feedID)
		let affectedFeeds = Set([feed].compactMap { $0 })
		recordShelfActivity(feedID: feedID, shelfName: feed?.nameForDisplay, workID: workID, action: "removed")
		postShelfMembershipsDidChange(workID: workID, affectedFeeds: affectedFeeds)
	}

	func moveMembership(workID: String, fromFeedID: String, toFeedID: String) async {
		guard fromFeedID != toFeedID else { return }
		await database.moveMembership(workID: workID, fromFeedID: fromFeedID, toFeedID: toFeedID)
		let fromFeed = existingFeed(withFeedID: fromFeedID)
		let toFeed = existingFeed(withFeedID: toFeedID)
		let affectedFeeds = Set([fromFeed, toFeed].compactMap { $0 })
		recordShelfActivity(feedID: toFeedID, shelfName: toFeed?.nameForDisplay, workID: workID, action: "moved")
		postShelfMembershipsDidChange(workID: workID, affectedFeeds: affectedFeeds)
	}

	private func recordShelfActivity(feedID: String, shelfName: String?, workID: String, action: String) {
		guard ActivityEventsTable.isRecordingEnabled else { return }
		let event = ActivityEvent(
			kind: .shelfChange,
			workID: workID,
			payload: .shelfChange(feedID: feedID, shelfName: shelfName, action: action, title: nil)
		)
		database.activityHistory.insertActivityEvent(event)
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
