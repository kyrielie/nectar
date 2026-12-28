//
//  TagRulesStore.swift
//  ArticlesDatabase
//
//  Scoped domain store for tag ignore rules, allowlist rules, and hidden-work
//  queries backed by TagIgnoreEvaluator.
//

import Foundation
import Articles
import RSDatabase

@MainActor
public protocol TagRulesStoring: Sendable {
	func fetchTagIgnoreRulesAsync() async -> [TagIgnoreRule]
	@discardableResult
	func addTagIgnoreRuleAsync(kind: ArticleTagCategory, value: String, label: String?) async -> TagIgnoreRule?
	func removeTagIgnoreRuleAsync(ruleID: String) async
	func removeTagIgnoreRuleAsync(kind: ArticleTagCategory, value: String) async
	func clearAllTagIgnoreRulesAsync() async
	func hiddenArticleCountAsync() async -> Int
	func tagIgnoreImpactAsync(kind: ArticleTagCategory, value: String) async -> TagIgnoreImpact
	func hiddenArticleIDsAsync(among articleIDs: Set<String>) async -> Set<String>
	func fetchHiddenArticlesAsync() async -> Set<Article>
	func fetchTagAllowlistRulesAsync() async -> [TagIgnoreRule]
	@discardableResult
	func addTagAllowlistRuleAsync(kind: ArticleTagCategory, value: String, label: String?) async -> TagIgnoreRule?
	func removeTagAllowlistRuleAsync(ruleID: String) async
	func removeTagAllowlistRuleAsync(kind: ArticleTagCategory, value: String) async
	func clearAllTagAllowlistRulesAsync() async
}

public extension TagRulesStoring {

	@discardableResult
	func addTagIgnoreRuleAsync(kind: ArticleTagCategory, value: String, label: String? = nil) async -> TagIgnoreRule? {
		await addTagIgnoreRuleAsync(kind: kind, value: value, label: label)
	}

	@discardableResult
	func addTagAllowlistRuleAsync(kind: ArticleTagCategory, value: String, label: String? = nil) async -> TagIgnoreRule? {
		await addTagAllowlistRuleAsync(kind: kind, value: value, label: label)
	}
}

@MainActor
public final class TagRulesStore: TagRulesStoring {

	private let queue: DatabaseQueue
	private let articlesTable: ArticlesTable

	init(queue: DatabaseQueue, articlesTable: ArticlesTable) {
		self.queue = queue
		self.articlesTable = articlesTable
	}

	public func fetchTagIgnoreRulesAsync() async -> [TagIgnoreRule] {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let rules = TagIgnoreEvaluator.fetchIgnoreRules(in: database)
				DispatchQueue.main.async {
					continuation.resume(returning: rules)
				}
			}
		}
	}

	@discardableResult
	public func addTagIgnoreRuleAsync(kind: ArticleTagCategory, value: String, label: String? = nil) async -> TagIgnoreRule? {
		await withCheckedContinuation { continuation in
			queue.runInTransaction { database in
				let rule = TagIgnoreEvaluator.addIgnoreRule(kind: kind, value: value, label: label, in: database)
				DispatchQueue.main.async {
					continuation.resume(returning: rule)
				}
			}
		}
	}

	public func removeTagIgnoreRuleAsync(ruleID: String) async {
		await withCheckedContinuation { continuation in
			queue.runInTransaction { database in
				TagIgnoreEvaluator.removeIgnoreRule(ruleID: ruleID, in: database)
				DispatchQueue.main.async {
					continuation.resume()
				}
			}
		}
	}

	public func removeTagIgnoreRuleAsync(kind: ArticleTagCategory, value: String) async {
		await withCheckedContinuation { continuation in
			queue.runInTransaction { database in
				TagIgnoreEvaluator.removeIgnoreRule(kind: kind, value: value, in: database)
				DispatchQueue.main.async {
					continuation.resume()
				}
			}
		}
	}

	public func clearAllTagIgnoreRulesAsync() async {
		await withCheckedContinuation { continuation in
			queue.runInTransaction { database in
				TagIgnoreEvaluator.clearAllIgnoreRules(in: database)
				DispatchQueue.main.async {
					continuation.resume()
				}
			}
		}
	}

	public func hiddenArticleCountAsync() async -> Int {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let count = TagIgnoreEvaluator.hiddenArticleCount(in: database)
				DispatchQueue.main.async {
					continuation.resume(returning: count)
				}
			}
		}
	}

	public func tagIgnoreImpactAsync(kind: ArticleTagCategory, value: String) async -> TagIgnoreImpact {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let impact = TagIgnoreEvaluator.impactOfRule(kind: kind, value: value, in: database)
				DispatchQueue.main.async {
					continuation.resume(returning: impact)
				}
			}
		}
	}

	public func hiddenArticleIDsAsync(among articleIDs: Set<String>) async -> Set<String> {
		guard !articleIDs.isEmpty else {
			return Set()
		}
		return await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let hidden = TagIgnoreEvaluator.hiddenArticleIDs(among: articleIDs, in: database)
				DispatchQueue.main.async {
					continuation.resume(returning: hidden)
				}
			}
		}
	}

	public func fetchHiddenArticlesAsync() async -> Set<Article> {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let whereClause = "works.workID IN (SELECT articleID FROM hiddenArticles) AND \(TagIgnoreEvaluator.effectiveUnprotectedPredicateSQL)"
				let articles = self.articlesTable.fetchArticlesWithWhereClause(database, whereClause: whereClause, parameters: [], includeHidden: true)
				DispatchQueue.main.async {
					continuation.resume(returning: articles)
				}
			}
		}
	}

	public func fetchTagAllowlistRulesAsync() async -> [TagIgnoreRule] {
		await withCheckedContinuation { continuation in
			queue.runInDatabase { database in
				let rules = TagIgnoreEvaluator.fetchAllowlistRules(in: database)
				DispatchQueue.main.async {
					continuation.resume(returning: rules)
				}
			}
		}
	}

	@discardableResult
	public func addTagAllowlistRuleAsync(kind: ArticleTagCategory, value: String, label: String? = nil) async -> TagIgnoreRule? {
		await withCheckedContinuation { continuation in
			queue.runInTransaction { database in
				let rule = TagIgnoreEvaluator.addAllowlistRule(kind: kind, value: value, label: label, in: database)
				DispatchQueue.main.async {
					continuation.resume(returning: rule)
				}
			}
		}
	}

	public func removeTagAllowlistRuleAsync(ruleID: String) async {
		await withCheckedContinuation { continuation in
			queue.runInTransaction { database in
				TagIgnoreEvaluator.removeAllowlistRule(ruleID: ruleID, in: database)
				DispatchQueue.main.async {
					continuation.resume()
				}
			}
		}
	}

	public func removeTagAllowlistRuleAsync(kind: ArticleTagCategory, value: String) async {
		await withCheckedContinuation { continuation in
			queue.runInTransaction { database in
				TagIgnoreEvaluator.removeAllowlistRule(kind: kind, value: value, in: database)
				DispatchQueue.main.async {
					continuation.resume()
				}
			}
		}
	}

	public func clearAllTagAllowlistRulesAsync() async {
		await withCheckedContinuation { continuation in
			queue.runInTransaction { database in
				TagIgnoreEvaluator.clearAllAllowlistRules(in: database)
				DispatchQueue.main.async {
					continuation.resume()
				}
			}
		}
	}
}

public extension ArticlesDatabase {
	/// Scoped facade for tag ignore rules, allowlist rules, and hidden-work queries.
	var tagRules: TagRulesStore {
		TagRulesStore(queue: queue, articlesTable: articlesTable)
	}
}
