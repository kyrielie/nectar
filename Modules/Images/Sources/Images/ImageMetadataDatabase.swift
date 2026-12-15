//
//  ImageMetadataDatabase.swift
//  Images
//
//  Created by Brent Simmons on 5/28/26.
//

import Foundation
import os
import RSCore
import RSDatabase
import RSDatabaseObjC

/// Per-URL image metadata: discovered URLs and failure tracking.
@MainActor public final class ImageMetadataDatabase {

	public static let shared = ImageMetadataDatabase()

	public static let failureRetryDays = 5
	private static let failureRetentionDays = 33

	public let databasePath: String

	nonisolated static private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.kyrielie.nectar", category: "ImageMetadataDatabase")

	private let queue: DatabaseQueue

	private var homePageToFaviconURL = [String: String]()
	private var homePagesWithNoFavicon = Set<String>()
	private var feedURLToIconURL = [String: String]()
	private var failureDates = [String: Date]()
	private var cachesLoaded = false

	private static let tableCreationStatements = """
	CREATE TABLE IF NOT EXISTS downloadFailure (url TEXT PRIMARY KEY NOT NULL, statusCode INTEGER, lastChecked REAL NOT NULL);
	CREATE TABLE IF NOT EXISTS homePageFavicon (homePageURL TEXT PRIMARY KEY NOT NULL, faviconURL TEXT, lastChecked REAL NOT NULL);
	CREATE TABLE IF NOT EXISTS feedIconURL (feedURL TEXT PRIMARY KEY NOT NULL, iconURL TEXT NOT NULL, lastChecked REAL NOT NULL);
	"""

	private convenience init() {
		let databasePath = AppConfig.dataFolder
			.appendingPathComponent("ImageMetadata.db").path
		self.init(databasePath: databasePath)
	}

	init(databasePath: String) {
		self.databasePath = databasePath
		let queue = DatabaseQueue(databasePath: databasePath)
		queue.runCreateStatements(Self.tableCreationStatements)
		self.queue = queue

		loadCachesFromDatabase()

		NotificationCenter.default.addObserver(self, selector: #selector(handleMemoryOrBackground(_:)), name: .lowMemory, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(handleMemoryOrBackground(_:)), name: .appDidGoToBackground, object: nil)

		let cutoff = Date().timeIntervalSince1970 - TimeInterval(days: Self.failureRetentionDays)
		queue.runInDatabase { database in
			DownloadFailureTable.removeExpired(olderThan: cutoff, database: database)
			database.vacuumIfNeeded()
		}
	}

	// MARK: - Vacuum

	public func vacuum() async {
		await queue.vacuum()
	}

	// MARK: - HomePageFavicon

	@objc private func handleMemoryOrBackground(_ notification: Notification) {
		clearInMemoryCaches()
	}

	public func clearInMemoryCaches() {
		homePageToFaviconURL.removeAll(keepingCapacity: false)
		homePagesWithNoFavicon.removeAll(keepingCapacity: false)
		feedURLToIconURL.removeAll(keepingCapacity: false)
		failureDates.removeAll(keepingCapacity: false)
		cachesLoaded = false
	}

	private func ensureCachesLoaded() {
		if !cachesLoaded {
			loadCachesFromDatabase()
		}
	}

	public func faviconURL(forHomePageURL homePageURL: String) -> String? {
		ensureCachesLoaded()
		return homePageToFaviconURL[homePageURL]
	}

	public func homePageHasNoFavicon(_ homePageURL: String) -> Bool {
		ensureCachesLoaded()
		return homePagesWithNoFavicon.contains(homePageURL)
	}

	public func saveHomePageFavicon(homePageURL: String, faviconURL: String?) {
		ensureCachesLoaded()
		if let faviconURL {
			homePageToFaviconURL[homePageURL] = faviconURL
			homePagesWithNoFavicon.remove(homePageURL)
		} else {
			homePagesWithNoFavicon.insert(homePageURL)
			homePageToFaviconURL.removeValue(forKey: homePageURL)
		}
		queue.runInDatabase { database in
			HomePageFaviconTable.save(homePageURL: homePageURL, faviconURL: faviconURL, database: database)
		}
	}

	// MARK: - FeedIconURL

	public func iconURL(forFeedURL feedURL: String) -> String? {
		ensureCachesLoaded()
		return feedURLToIconURL[feedURL]
	}

	public func saveFeedIconURL(feedURL: String, iconURL: String) {
		ensureCachesLoaded()
		feedURLToIconURL[feedURL] = iconURL
		queue.runInDatabase { database in
			FeedIconURLTable.save(feedURL: feedURL, iconURL: iconURL, database: database)
		}
	}

	// MARK: - DownloadFailure

	public func recentlyFailed(url: String) -> Bool {
		ensureCachesLoaded()
		guard let lastFailure = failureDates[url] else {
			return false
		}
		return Date().timeIntervalSince(lastFailure) < TimeInterval(days: Self.failureRetryDays)
	}

	public func recordFailure(url: String, statusCode: Int?) {
		ensureCachesLoaded()
		failureDates[url] = Date()
		queue.runInDatabase { database in
			DownloadFailureTable.save(url: url, statusCode: statusCode, database: database)
		}
	}

	public func clearFailure(url: String) {
		ensureCachesLoaded()
		guard failureDates.removeValue(forKey: url) != nil else {
			return
		}
		queue.runInDatabase { database in
			DownloadFailureTable.clear(url: url, database: database)
		}
	}
}

private struct LoadedImageMetadata: Sendable {
	let homePageRecords: [HomePageFaviconRecord]
	let feedIcons: [String: String]
	let failures: [String: Date]
	let homePageDuration: TimeInterval
	let feedIconDuration: TimeInterval
	let failureDuration: TimeInterval
}

private extension ImageMetadataDatabase {

	func loadCachesFromDatabase() {
		let totalStart = Date()
		let loaded: LoadedImageMetadata = queue.runInDatabaseSyncResult { database in
			var stepStart = Date()
			let homePageRecords = HomePageFaviconTable.fetchAll(database: database)
			let homePageDuration = Date().timeIntervalSince(stepStart)

			stepStart = Date()
			let feedIcons = FeedIconURLTable.fetchAll(database: database)
			let feedIconDuration = Date().timeIntervalSince(stepStart)

			stepStart = Date()
			let failures = DownloadFailureTable.fetchAll(database: database)
			let failureDuration = Date().timeIntervalSince(stepStart)

			return LoadedImageMetadata(
				homePageRecords: homePageRecords,
				feedIcons: feedIcons,
				failures: failures,
				homePageDuration: homePageDuration,
				feedIconDuration: feedIconDuration,
				failureDuration: failureDuration
			)
		}
		let totalDuration = Date().timeIntervalSince(totalStart)

		for record in loaded.homePageRecords {
			if let faviconURL = record.faviconURL {
				homePageToFaviconURL[record.homePageURL] = faviconURL
			} else {
				homePagesWithNoFavicon.insert(record.homePageURL)
			}
		}
		feedURLToIconURL = loaded.feedIcons
		failureDates = loaded.failures
		cachesLoaded = true

		Self.logger.info("Initial fetches: homePageFavicon \(loaded.homePageRecords.count) rows in \(loaded.homePageDuration) seconds, feedIconURL \(loaded.feedIcons.count) rows in \(loaded.feedIconDuration) seconds, downloadFailure \(loaded.failures.count) rows in \(loaded.failureDuration) seconds, total \(totalDuration) seconds")
	}
}
