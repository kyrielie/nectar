//
//  AO3WorkInfoViewModel.swift
//  Nectar
//
//  View model backing AO3WorkInfoSheet: loads annotations, work history,
//  tag blocklist/allowlist rules, explicit AO3 update checks, and EPUB export.
//

import Foundation
import Articles
import ArticlesDatabase
import Account
import AO3Kit
import ErrorLog
import RSParser

@MainActor
final class AO3WorkInfoViewModel: ObservableObject {

	@Published private(set) var article: Article
	@Published private(set) var annotationCount: Int?
	@Published private(set) var historySummary = WorkHistorySummary()
	@Published private(set) var blocklistedKeys = Set<String>()
	@Published private(set) var allowlistedKeys = Set<String>()
	@Published var isCheckingUpdates = false
	@Published var isExportingEPUB = false
	@Published var statusMessage: String?

	private let observerBag = ObserverBag()

	init(article: Article) {
		self.article = article
		observeChapterFetches()
	}

	func loadSupplementaryState() async {
		guard let account = article.account else { return }
		async let annotations = account.annotations.fetchAnnotations(forBookKey: article.bookKey)
		async let summary = account.workRevisions.fetchWorkHistorySummaryAsync(forArticleID: article.articleID)
		async let ignoreRules = account.tagRules.fetchTagIgnoreRulesAsync()
		async let allowRules = account.tagRules.fetchTagAllowlistRulesAsync()
		annotationCount = (await annotations).count
		historySummary = await summary
		blocklistedKeys = Set((await ignoreRules).map { Self.ruleKey(category: $0.kind, value: $0.value) })
		allowlistedKeys = Set((await allowRules).map { Self.ruleKey(category: $0.kind, value: $0.value) })
	}

	func reloadTagRules() async {
		let account = article.account ?? AccountManager.shared.defaultAccount
		async let ignoreRules = account.tagRules.fetchTagIgnoreRulesAsync()
		async let allowRules = account.tagRules.fetchTagAllowlistRulesAsync()
		blocklistedKeys = Set((await ignoreRules).map { Self.ruleKey(category: $0.kind, value: $0.value) })
		allowlistedKeys = Set((await allowRules).map { Self.ruleKey(category: $0.kind, value: $0.value) })
	}

	static func ruleKey(category: ArticleTagCategory, value: String) -> String {
		"\(category.rawValue)|\(TagNormalizer.normalize(value))"
	}

	static func supportsAllowlist(for category: ArticleTagCategory) -> Bool {
		switch category {
		case .fandom, .relationship, .character, .freeform, .author:
			return true
		default:
			return false
		}
	}

	func isBlocklisted(category: ArticleTagCategory, value: String) -> Bool {
		blocklistedKeys.contains(Self.ruleKey(category: category, value: value))
	}

	func isAllowlisted(category: ArticleTagCategory, value: String) -> Bool {
		allowlistedKeys.contains(Self.ruleKey(category: category, value: value))
	}

	func toggleBlocklist(category: ArticleTagCategory, value: String) async {
		let account = article.account ?? AccountManager.shared.defaultAccount
		let key = Self.ruleKey(category: category, value: value)
		if blocklistedKeys.contains(key) {
			await account.tagRules.removeTagIgnoreRuleAsync(kind: category, value: value)
			blocklistedKeys.remove(key)
			Haptics.impact(.light)
			statusMessage = "Removed \"\(value)\" from blacklist."
		} else {
			if allowlistedKeys.contains(key) {
				await account.tagRules.removeTagAllowlistRuleAsync(kind: category, value: value)
				allowlistedKeys.remove(key)
			}
			_ = await account.tagRules.addTagIgnoreRuleAsync(kind: category, value: value, label: value)
			blocklistedKeys.insert(key)
			Haptics.notification(.success)
			statusMessage = "Blacklisted \"\(value)\"."
		}
	}

	func toggleAllowlist(category: ArticleTagCategory, value: String) async {
		guard Self.supportsAllowlist(for: category) else { return }
		let account = article.account ?? AccountManager.shared.defaultAccount
		let key = Self.ruleKey(category: category, value: value)
		if allowlistedKeys.contains(key) {
			await account.tagRules.removeTagAllowlistRuleAsync(kind: category, value: value)
			allowlistedKeys.remove(key)
			Haptics.impact(.light)
			statusMessage = "Removed \"\(value)\" from allowlist."
		} else {
			if blocklistedKeys.contains(key) {
				await account.tagRules.removeTagIgnoreRuleAsync(kind: category, value: value)
				blocklistedKeys.remove(key)
			}
			_ = await account.tagRules.addTagAllowlistRuleAsync(kind: category, value: value, label: value)
			allowlistedKeys.insert(key)
			Haptics.notification(.success)
			statusMessage = "Allowlisted \"\(value)\" for crossovers."
		}
	}

	func ignoreThisWork() async {
		guard let workID = AO3FetchPolicy.workID(fromBookKey: article.bookKey) else { return }
		let account = article.account ?? AccountManager.shared.defaultAccount
		_ = await account.tagRules.addTagIgnoreRuleAsync(kind: .work, value: workID, label: article.title)
		Haptics.notification(.success)
		statusMessage = "This work is now hidden in your library."
	}

	var canCheckForUpdates: Bool {
		AO3FetchPolicy.canCheckForUpdates(for: article)
			&& AO3FetchPolicy.isNetworkRequestAllowed(for: article)
	}

	func checkForUpdates() {
		guard canCheckForUpdates, !isCheckingUpdates else { return }
		isCheckingUpdates = true
		statusMessage = nil
		let startResult = AO3ChapterFetcher.shared.checkForUpdatesWithResult(for: article)
		if startResult != .started {
			isCheckingUpdates = false
			statusMessage = AO3UpdateCheckMessaging.message(for: startResult)
		}
	}

	func exportEPUB() async -> URL? {
		guard !isExportingEPUB else { return nil }
		isExportingEPUB = true
		statusMessage = nil
		defer { isExportingEPUB = false }

		do {
			return try await EPUB3Generator.generateEPUB(for: article, account: article.account)
		} catch {
			ErrorLogNotification.post(sourceName: "Export", sourceID: .importExport, operation: "Exporting EPUB", error: error)
			statusMessage = error.localizedDescription
			return nil
		}
	}

	private func observeChapterFetches() {
		let updateCheckToken = NotificationCenter.default.addObserver(
			forName: .ao3UpdateCheckDidFinish,
			object: nil,
			queue: .main
		) { [weak self] note in
			guard let articleID = note.userInfo?[AO3ChapterFetchUserInfoKey.articleID] as? String,
			      let outcome = note.userInfo?[AO3ChapterFetchUserInfoKey.outcome] as? AO3UpdateCheckOutcome else { return }
			Task { @MainActor [weak self] in
				guard let self, self.article.articleID == articleID else { return }
				self.isCheckingUpdates = false
				if let account = self.article.account,
				   let refreshed = await account.fetchArticlesAsync(articleIDs: [articleID], includeContent: false).first {
					self.article = refreshed
					self.historySummary = await account.workRevisions.fetchWorkHistorySummaryAsync(forArticleID: articleID)
				}
				self.statusMessage = AO3UpdateCheckMessaging.message(for: outcome)
			}
		}

		let completeToken = NotificationCenter.default.addObserver(
			forName: .ao3ChapterFetchDidComplete,
			object: nil,
			queue: .main
		) { [weak self] note in
			guard let articleID = note.userInfo?[AO3ChapterFetchUserInfoKey.articleID] as? String else { return }
			Task { @MainActor [weak self] in
				guard let self, self.article.articleID == articleID else { return }
				if let account = self.article.account,
				   let refreshed = await account.fetchArticlesAsync(articleIDs: [articleID], includeContent: false).first {
					self.article = refreshed
				}
			}
		}

		let failToken = NotificationCenter.default.addObserver(
			forName: .ao3ChapterFetchDidFail,
			object: nil,
			queue: .main
		) { [weak self] note in
			guard let articleID = note.userInfo?[AO3ChapterFetchUserInfoKey.articleID] as? String else { return }
			let message = note.userInfo?[AO3ChapterFetchUserInfoKey.message] as? String
			Task { @MainActor [weak self] in
				guard let self, self.article.articleID == articleID, self.isCheckingUpdates else { return }
				self.isCheckingUpdates = false
				self.statusMessage = message ?? NSLocalizedString("Update check failed.", comment: "Work info update failed")
			}
		}

		let ignoreRulesToken = NotificationCenter.default.addObserver(
			forName: .TagIgnoreRulesDidChange,
			object: nil,
			queue: .main
		) { [weak self] _ in
			Task { @MainActor [weak self] in
				await self?.reloadTagRules()
			}
		}

		observerBag.add(updateCheckToken)
		observerBag.add(completeToken)
		observerBag.add(failToken)
		observerBag.add(ignoreRulesToken)
	}
}
