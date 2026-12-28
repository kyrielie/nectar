//
//  TagBlocklistViewModel.swift
//  NetNewsWire-iOS
//
//  ViewModel for TagBlocklistView (TagBlacklistView.swift), separated from
//  SwiftUI layout so rule loading and mutations can be tested independently.
//

import Foundation
import Account
import ArticlesDatabase

extension ArticleTagCategory {
	var filterDisplayTitle: String {
		switch self {
		case .fandom: return "Fandoms"
		case .relationship: return "Relationships"
		case .character: return "Characters"
		case .freeform: return "Additional Tags"
		case .rating: return "Ratings"
		case .warning: return "Archive Warnings"
		case .category: return "Categories"
		case .author: return "Authors"
		case .title: return "Title Keywords"
		case .work: return "Works"
		}
	}
}

@MainActor
final class TagBlocklistViewModel: ObservableObject {

	@Published private(set) var rules = [TagIgnoreRule]()
	@Published private(set) var allowlistRules = [TagIgnoreRule]()
	@Published private(set) var hiddenCount = 0
	@Published var keepProtectedWorksVisible = Account.keepProtectedWorksVisible

	private let accountProvider: () -> Account

	init(accountProvider: @escaping () -> Account = { AccountManager.shared.defaultAccount }) {
		self.accountProvider = accountProvider
	}

	var workRules: [TagIgnoreRule] {
		rules.filter { $0.kind == .work }
	}

	var hasAnyRules: Bool {
		!rules.isEmpty || !allowlistRules.isEmpty
	}

	func rules(for category: ArticleTagCategory) -> [TagIgnoreRule] {
		rules.filter { $0.kind == category }
	}

	func allowlistRules(for category: ArticleTagCategory) -> [TagIgnoreRule] {
		allowlistRules.filter { $0.kind == category }
	}

	func reload() async {
		let account = accountProvider()
		async let loadedRules = account.tagRules.fetchTagIgnoreRulesAsync()
		async let loadedAllowlist = account.tagRules.fetchTagAllowlistRulesAsync()
		async let loadedCount = account.tagRules.hiddenArticleCountAsync()
		rules = await loadedRules
		allowlistRules = await loadedAllowlist
		hiddenCount = await loadedCount
		keepProtectedWorksVisible = Account.keepProtectedWorksVisible
	}

	func setKeepProtectedWorksVisible(_ newValue: Bool) async {
		Account.keepProtectedWorksVisible = newValue
		await reload()
	}

	func addIgnoreRule(kind: ArticleTagCategory, value: String) async {
		await accountProvider().tagRules.addTagIgnoreRuleAsync(kind: kind, value: value)
		await reload()
	}

	func removeIgnoreRule(_ rule: TagIgnoreRule) async {
		await accountProvider().tagRules.removeTagIgnoreRuleAsync(ruleID: rule.ruleID)
		await reload()
	}

	func addAllowlistRule(kind: ArticleTagCategory, value: String) async {
		await accountProvider().tagRules.addTagAllowlistRuleAsync(kind: kind, value: value)
		await reload()
	}

	func removeAllowlistRule(_ rule: TagIgnoreRule) async {
		await accountProvider().tagRules.removeTagAllowlistRuleAsync(ruleID: rule.ruleID)
		await reload()
	}

	func clearAllRules() async {
		let account = accountProvider()
		await account.tagRules.clearAllTagIgnoreRulesAsync()
		await account.tagRules.clearAllTagAllowlistRulesAsync()
		await reload()
	}
}
