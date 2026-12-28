//
//  ReadingStateStore.swift
//  ArticlesDatabase
//
//  Scoped domain store for per-article and per-book local reading state
//  (scroll position, reading progress, last opened, kudos attempts, pending
//  content updates, and AO3 missing/regression flags).
//

import Foundation
import Articles

@MainActor
public protocol ReadingStateStoring: Sendable {
	func saveScrollPositionAsync(_ scrollPosition: Double, articleID: String) async
	func fetchScrollPositionSync(articleID: String) -> Double
	func fetchScrollPositionAsync(articleID: String) async -> Double
	func saveReadingProgressAsync(_ readingProgress: Double, articleID: String) async -> Set<String>
	func saveScrollStateAsync(scrollPosition: Double, readingProgress: Double?, articleID: String) async -> Set<String>
	func recordBookOpenedAsync(articleID: String) async
	func kudosAttempt(bookKey: String) async -> (attemptedAt: Date, authenticated: Bool)?
	func setKudosAttempted(bookKey: String, authenticated: Bool) async
	func setPendingContentUpdateAsync(_ contentHTML: String, detectedAt: Date, articleID: String) async
	func resolvePendingContentUpdateAsync(articleID: String, accept: Bool) async
	func setAO3ConfirmedMissingAsync(articleID: String) async
	func clearAO3ConfirmedMissingAsync(articleID: String) async
	func clearWordCountRegressionFlagAsync(articleID: String) async
}

@MainActor
public final class ReadingStateStore: ReadingStateStoring {

	private let database: ArticlesDatabase

	public init(database: ArticlesDatabase) {
		self.database = database
	}

	public func saveScrollPositionAsync(_ scrollPosition: Double, articleID: String) async {
		await database.saveScrollPositionAsync(scrollPosition, articleID: articleID)
	}

	public func fetchScrollPositionSync(articleID: String) -> Double {
		database.fetchScrollPositionSync(articleID: articleID)
	}

	public func fetchScrollPositionAsync(articleID: String) async -> Double {
		await database.fetchScrollPositionAsync(articleID: articleID)
	}

	public func saveReadingProgressAsync(_ readingProgress: Double, articleID: String) async -> Set<String> {
		await database.saveReadingProgressAsync(readingProgress, articleID: articleID)
	}

	public func saveScrollStateAsync(scrollPosition: Double, readingProgress: Double?, articleID: String) async -> Set<String> {
		await database.saveScrollStateAsync(scrollPosition: scrollPosition, readingProgress: readingProgress, articleID: articleID)
	}

	public func recordBookOpenedAsync(articleID: String) async {
		await database.recordBookOpenedAsync(articleID: articleID)
	}

	public func kudosAttempt(bookKey: String) async -> (attemptedAt: Date, authenticated: Bool)? {
		await database.kudosAttempt(bookKey: bookKey)
	}

	public func setKudosAttempted(bookKey: String, authenticated: Bool) async {
		await database.setKudosAttempted(bookKey: bookKey, authenticated: authenticated)
	}

	public func setPendingContentUpdateAsync(_ contentHTML: String, detectedAt: Date, articleID: String) async {
		await database.setPendingContentUpdateAsync(contentHTML, detectedAt: detectedAt, articleID: articleID)
	}

	public func resolvePendingContentUpdateAsync(articleID: String, accept: Bool) async {
		await database.resolvePendingContentUpdateAsync(articleID: articleID, accept: accept)
	}

	public func setAO3ConfirmedMissingAsync(articleID: String) async {
		await database.setAO3ConfirmedMissingAsync(articleID: articleID)
	}

	public func clearAO3ConfirmedMissingAsync(articleID: String) async {
		await database.clearAO3ConfirmedMissingAsync(articleID: articleID)
	}

	public func clearWordCountRegressionFlagAsync(articleID: String) async {
		await database.clearWordCountRegressionFlagAsync(articleID: articleID)
	}
}

public extension ArticlesDatabase {

	var readingState: ReadingStateStore {
		ReadingStateStore(database: self)
	}
}
