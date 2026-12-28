//
//  Account+ReadingState.swift
//  Account
//
//  Scoped AccountReadingStateStore facade for scroll position, reading progress,
//  last-opened tracking, kudos attempts, pending content updates, and AO3
//  missing/regression flags.
//

import Foundation
import Articles
import ArticlesDatabase

@MainActor
public final class AccountReadingStateStore {

	private let account: Account

	init(account: Account) {
		self.account = account
	}

	public func kudosAttempt(bookKey: String) async -> (attemptedAt: Date, authenticated: Bool)? {
		await account.database.readingState.kudosAttempt(bookKey: bookKey)
	}

	public func setKudosAttempted(bookKey: String, authenticated: Bool) async {
		await account.database.readingState.setKudosAttempted(bookKey: bookKey, authenticated: authenticated)
	}

	public func saveScrollPosition(_ scrollPosition: Double, forArticleID articleID: String) async {
		await account.database.readingState.saveScrollPositionAsync(scrollPosition, articleID: articleID)
	}

	public func fetchScrollPositionSync(forArticleID articleID: String) -> Double {
		account.database.readingState.fetchScrollPositionSync(articleID: articleID)
	}

	public func fetchScrollPosition(forArticleID articleID: String) async -> Double {
		await account.database.readingState.fetchScrollPositionAsync(articleID: articleID)
	}

	public func setPendingContentUpdateAsync(_ contentHTML: String, forArticleID articleID: String) async {
		await account.database.readingState.setPendingContentUpdateAsync(contentHTML, detectedAt: Date(), articleID: articleID)
	}

	public func resolvePendingContentUpdateAsync(forArticleID articleID: String, accept: Bool) async {
		await account.database.readingState.resolvePendingContentUpdateAsync(articleID: articleID, accept: accept)
	}

	public func setAO3ConfirmedMissingAsync(forArticleID articleID: String) async {
		await account.database.readingState.setAO3ConfirmedMissingAsync(articleID: articleID)
	}

	public func clearAO3ConfirmedMissingAsync(forArticleID articleID: String) async {
		await account.database.readingState.clearAO3ConfirmedMissingAsync(articleID: articleID)
	}

	public func clearWordCountRegressionFlagAsync(forArticleID articleID: String) async {
		await account.database.readingState.clearWordCountRegressionFlagAsync(articleID: articleID)
	}

	public func recordBookOpened(articleID: String) async {
		await account.database.readingState.recordBookOpenedAsync(articleID: articleID)
		NotificationCenter.default.post(name: .BookOpenedDidChange, object: account, userInfo: [Account.UserInfoKey.articleIDs: Set([articleID])])
	}

	public func saveReadingProgress(_ readingProgress: Double, forArticleID articleID: String) async {
		let changedArticleIDs = await account.database.readingState.saveReadingProgressAsync(readingProgress, articleID: articleID)
		NotificationCenter.default.post(name: .ReadingProgressDidChange, object: account, userInfo: [Account.UserInfoKey.articleIDs: changedArticleIDs])
	}

	public func saveScrollState(_ scrollPosition: Double, readingProgress: Double?, forArticleID articleID: String) async {
		let changedArticleIDs = await account.database.readingState.saveScrollStateAsync(scrollPosition: scrollPosition, readingProgress: readingProgress, articleID: articleID)
		if readingProgress != nil, !changedArticleIDs.isEmpty {
			NotificationCenter.default.post(name: .ReadingProgressDidChange, object: account, userInfo: [Account.UserInfoKey.articleIDs: changedArticleIDs])
		}
	}
}

public extension Account {

	var readingState: AccountReadingStateStore {
		AccountReadingStateStore(account: self)
	}

	func kudosAttempt(bookKey: String) async -> (attemptedAt: Date, authenticated: Bool)? {
		await readingState.kudosAttempt(bookKey: bookKey)
	}

	func setKudosAttempted(bookKey: String, authenticated: Bool) async {
		await readingState.setKudosAttempted(bookKey: bookKey, authenticated: authenticated)
	}

	func saveScrollPosition(_ scrollPosition: Double, forArticleID articleID: String) async {
		await readingState.saveScrollPosition(scrollPosition, forArticleID: articleID)
	}

	func fetchScrollPositionSync(forArticleID articleID: String) -> Double {
		readingState.fetchScrollPositionSync(forArticleID: articleID)
	}

	func fetchScrollPosition(forArticleID articleID: String) async -> Double {
		await readingState.fetchScrollPosition(forArticleID: articleID)
	}

	func setPendingContentUpdateAsync(_ contentHTML: String, forArticleID articleID: String) async {
		await readingState.setPendingContentUpdateAsync(contentHTML, forArticleID: articleID)
	}

	func resolvePendingContentUpdateAsync(forArticleID articleID: String, accept: Bool) async {
		await readingState.resolvePendingContentUpdateAsync(forArticleID: articleID, accept: accept)
	}

	func setAO3ConfirmedMissingAsync(forArticleID articleID: String) async {
		await readingState.setAO3ConfirmedMissingAsync(forArticleID: articleID)
	}

	func clearAO3ConfirmedMissingAsync(forArticleID articleID: String) async {
		await readingState.clearAO3ConfirmedMissingAsync(forArticleID: articleID)
	}

	func clearWordCountRegressionFlagAsync(forArticleID articleID: String) async {
		await readingState.clearWordCountRegressionFlagAsync(forArticleID: articleID)
	}

	func recordBookOpened(articleID: String) async {
		await readingState.recordBookOpened(articleID: articleID)
	}

	func saveReadingProgress(_ readingProgress: Double, forArticleID articleID: String) async {
		await readingState.saveReadingProgress(readingProgress, forArticleID: articleID)
	}

	func saveScrollState(_ scrollPosition: Double, readingProgress: Double?, forArticleID articleID: String) async {
		await readingState.saveScrollState(scrollPosition, readingProgress: readingProgress, forArticleID: articleID)
	}
}
