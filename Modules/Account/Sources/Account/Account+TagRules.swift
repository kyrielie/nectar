//
//  Account+TagRules.swift
//  Account
//
//  Scoped AccountTagRulesStore facade for tag ignore rules, allowlist rules,
//  and hidden-work queries.
//

import Foundation
import Articles
import ArticlesDatabase

@MainActor
public final class AccountTagRulesStore: TagRulesStoring {

	private let account: Account

	init(account: Account) {
		self.account = account
	}

	public func fetchTagIgnoreRulesAsync() async -> [TagIgnoreRule] {
		await account.database.tagRules.fetchTagIgnoreRulesAsync()
	}

	@discardableResult
	public func addTagIgnoreRuleAsync(kind: ArticleTagCategory, value: String, label: String? = nil) async -> TagIgnoreRule? {
		let rule = await account.database.tagRules.addTagIgnoreRuleAsync(kind: kind, value: value, label: label)
		if rule != nil {
			account.notifyTagIgnoreRulesChanged()
		}
		return rule
	}

	public func removeTagIgnoreRuleAsync(ruleID: String) async {
		await account.database.tagRules.removeTagIgnoreRuleAsync(ruleID: ruleID)
		account.notifyTagIgnoreRulesChanged()
	}

	public func removeTagIgnoreRuleAsync(kind: ArticleTagCategory, value: String) async {
		await account.database.tagRules.removeTagIgnoreRuleAsync(kind: kind, value: value)
		account.notifyTagIgnoreRulesChanged()
	}

	public func clearAllTagIgnoreRulesAsync() async {
		await account.database.tagRules.clearAllTagIgnoreRulesAsync()
		account.notifyTagIgnoreRulesChanged()
	}

	public func hiddenArticleCountAsync() async -> Int {
		await account.database.tagRules.hiddenArticleCountAsync()
	}

	public func tagIgnoreImpactAsync(kind: ArticleTagCategory, value: String) async -> TagIgnoreImpact {
		await account.database.tagRules.tagIgnoreImpactAsync(kind: kind, value: value)
	}

	public func hiddenArticleIDsAsync(among articleIDs: Set<String>) async -> Set<String> {
		await account.database.tagRules.hiddenArticleIDsAsync(among: articleIDs)
	}

	public func fetchHiddenArticlesAsync() async -> Set<Article> {
		await account.database.tagRules.fetchHiddenArticlesAsync()
	}

	public func fetchTagAllowlistRulesAsync() async -> [TagIgnoreRule] {
		await account.database.tagRules.fetchTagAllowlistRulesAsync()
	}

	@discardableResult
	public func addTagAllowlistRuleAsync(kind: ArticleTagCategory, value: String, label: String? = nil) async -> TagIgnoreRule? {
		let rule = await account.database.tagRules.addTagAllowlistRuleAsync(kind: kind, value: value, label: label)
		if rule != nil {
			account.notifyTagIgnoreRulesChanged()
		}
		return rule
	}

	public func removeTagAllowlistRuleAsync(ruleID: String) async {
		await account.database.tagRules.removeTagAllowlistRuleAsync(ruleID: ruleID)
		account.notifyTagIgnoreRulesChanged()
	}

	public func removeTagAllowlistRuleAsync(kind: ArticleTagCategory, value: String) async {
		await account.database.tagRules.removeTagAllowlistRuleAsync(kind: kind, value: value)
		account.notifyTagIgnoreRulesChanged()
	}

	public func clearAllTagAllowlistRulesAsync() async {
		await account.database.tagRules.clearAllTagAllowlistRulesAsync()
		account.notifyTagIgnoreRulesChanged()
	}
}

public extension Account {
	/// Scoped facade for tag ignore rules, allowlist rules, and hidden-work queries.
	var tagRules: AccountTagRulesStore {
		AccountTagRulesStore(account: self)
	}
}
