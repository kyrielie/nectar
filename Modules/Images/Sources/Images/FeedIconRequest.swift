//
//  FeedIconRequest.swift
//  Images
//

import Foundation

/// Minimal value representation of a feed for icon and favicon downloading,
/// decoupling `Images` from `Account.Feed`.
public struct FeedIconRequest: Hashable, Sendable {
	public let feedID: String
	public let url: String
	public let homePageURL: String?
	public let iconURL: String?
	public let faviconURL: String?
	public let nameForDisplay: String

	public init(
		feedID: String,
		url: String,
		homePageURL: String? = nil,
		iconURL: String? = nil,
		faviconURL: String? = nil,
		nameForDisplay: String = ""
	) {
		self.feedID = feedID
		self.url = url
		self.homePageURL = homePageURL
		self.iconURL = iconURL
		self.faviconURL = faviconURL
		self.nameForDisplay = nameForDisplay
	}
}
