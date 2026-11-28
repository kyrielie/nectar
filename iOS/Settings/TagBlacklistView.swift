//
//  TagBlacklistView.swift
//  NetNewsWire-iOS
//

import SwiftUI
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
		case .work: return "Works"
		}
	}
}

struct TagBlocklistView: View {

	@State private var rules = [TagIgnoreRule]()
	@State private var hiddenCount = 0
	@State private var showClearConfirmation = false

	private var account: Account {
		AccountManager.shared.defaultAccount
	}

	var body: some View {
		List {
			summarySection
			categoriesSection
			if !rules.isEmpty {
				activeRulesSection
			}
		}
		.navigationTitle("Tag & Metadata Blacklist")
		.navigationBarTitleDisplayMode(.inline)
		.task {
			await reload()
		}
		.onReceive(NotificationCenter.default.publisher(for: .TagIgnoreRulesDidChange)) { _ in
			Task {
				await reload()
			}
		}
		.confirmationDialog(
			"Clear all tag blacklist rules?",
			isPresented: $showClearConfirmation,
			titleVisibility: .visible
		) {
			Button("Clear All Rules", role: .destructive) {
				Task {
					await account.clearAllTagIgnoreRulesAsync()
					await reload()
				}
			}
			Button("Cancel", role: .cancel) {}
		} message: {
			Text("All currently hidden works will reappear in your library.")
		}
	}

	private var summarySection: some View {
		Section {
			LabeledContent("Hidden Works") {
				Text("\(hiddenCount)")
					.foregroundStyle(.secondary)
			}
			if !rules.isEmpty {
				Button("Clear All Rules", role: .destructive) {
					showClearConfirmation = true
				}
			}
		} footer: {
			Text("Blacklisted tags hide matching works from timelines, counts, search, notifications, and Spotlight without deleting them. Starred, loved, started, or annotated works remain visible.")
		}
	}

	private var categoriesSection: some View {
		Section("Categories") {
			ForEach(ArticleTagCategory.allCases.filter { $0 != .work || rules.contains { $0.kind == .work } }, id: \.self) { category in
				let categoryRules = rules.filter { $0.kind == category }
				VStack(alignment: .leading, spacing: 8) {
					if category == .work {
						LabeledContent(category.filterDisplayTitle) {
							Text("\(categoryRules.count)")
								.foregroundStyle(.secondary)
						}
					} else {
						NavigationLink {
							TagBlocklistPickerView(
								category: category,
								rules: categoryRules,
								onAdd: { value in
									await account.addTagIgnoreRuleAsync(kind: category, value: value)
									await reload()
								},
								onRemove: { rule in
									await account.removeTagIgnoreRuleAsync(ruleID: rule.ruleID)
									await reload()
								}
							)
						} label: {
							LabeledContent(category.filterDisplayTitle) {
								Text(categoryRules.isEmpty ? "None" : "\(categoryRules.count)")
									.foregroundStyle(.secondary)
							}
						}
					}

					if !categoryRules.isEmpty {
						TagChipFlowLayout(spacing: 6, rowSpacing: 6) {
							ForEach(categoryRules) { rule in
								LibraryFilterTagChip(name: rule.label ?? rule.value, selectionState: .excluded) {
									Task {
										await account.removeTagIgnoreRuleAsync(ruleID: rule.ruleID)
										await reload()
									}
								}
							}
						}
						.padding(.top, 2)
					}
				}
				.padding(.vertical, 2)
			}
		}
	}

	private var activeRulesSection: some View {
		Section("Active Rules") {
			ForEach(rules) { rule in
				HStack {
					VStack(alignment: .leading, spacing: 2) {
						Text(rule.label ?? rule.value)
						Text(rule.kind.filterDisplayTitle)
							.font(.caption)
							.foregroundStyle(.secondary)
					}
					Spacer()
				}
			}
			.onDelete { indexSet in
				let toDelete = indexSet.map { rules[$0] }
				Task {
					for rule in toDelete {
						await account.removeTagIgnoreRuleAsync(ruleID: rule.ruleID)
					}
					await reload()
				}
			}
		}
	}

	private func reload() async {
		async let loadedRules = account.fetchTagIgnoreRulesAsync()
		async let loadedCount = account.hiddenArticleCountAsync()
		rules = await loadedRules
		hiddenCount = await loadedCount
	}
}

private struct TagBlocklistPickerView: View {

	let category: ArticleTagCategory
	let rules: [TagIgnoreRule]
	let onAdd: (String) async -> Void
	let onRemove: (TagIgnoreRule) async -> Void

	@State private var filterText = ""
	@State private var suggestions = [TagSuggestion]()
	@State private var pendingAddValue: String?
	@State private var pendingImpact: TagIgnoreImpact?

	private var normalizedRuleMap: [String: TagIgnoreRule] {
		Dictionary(uniqueKeysWithValues: rules.map { ($0.normalizedValue, $0) })
	}

	private var trimmedFilter: String {
		filterText.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	private var showAddExactRow: Bool {
		let normalized = TagNormalizer.normalize(trimmedFilter)
		guard !normalized.isEmpty else { return false }
		return !suggestions.contains { TagNormalizer.normalize($0.name) == normalized }
	}

	var body: some View {
		List {
			if !rules.isEmpty {
				Section("Blacklisted") {
					TagChipFlowLayout(spacing: 6, rowSpacing: 6) {
						ForEach(rules) { rule in
							LibraryFilterTagChip(name: rule.value, selectionState: .excluded) {
								Task {
									await onRemove(rule)
								}
							}
						}
					}
					.padding(.vertical, 2)
				}
			}

			if showAddExactRow {
				Section {
					Button {
						requestAdd(trimmedFilter)
					} label: {
						Label("Blacklist exact \"\(trimmedFilter)\"", systemImage: "plus.circle")
					}
				}
			}

			Section {
				if suggestions.isEmpty {
					Text("No matching \(category.filterDisplayTitle.lowercased())")
						.foregroundStyle(.secondary)
				} else {
					ForEach(suggestions) { suggestion in
						let normalized = TagNormalizer.normalize(suggestion.name)
						let existingRule = normalizedRuleMap[normalized]
						Button {
							if let existingRule {
								Task {
									await onRemove(existingRule)
								}
							} else {
								requestAdd(suggestion.name)
							}
						} label: {
							HStack {
								Text(suggestion.name)
									.foregroundStyle(.primary)
								Spacer()
								if existingRule != nil {
									Label("Blacklisted", systemImage: "minus.circle.fill")
										.font(.caption.weight(.semibold))
										.foregroundStyle(.red)
								}
								Text("\(suggestion.articleCount)")
									.foregroundStyle(.secondary)
									.font(.footnote)
							}
							.contentShape(Rectangle())
						}
						.buttonStyle(.plain)
					}
				}
			} header: {
				Text("Library Tags")
			} footer: {
				Text("Tap a tag to blacklist or un-blacklist it.")
			}
		}
		.navigationTitle(category.filterDisplayTitle)
		.navigationBarTitleDisplayMode(.inline)
		.searchable(text: $filterText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Filter \(category.filterDisplayTitle.lowercased())")
		.task(id: filterText) {
			suggestions = await AccountManager.shared.fetchTagSuggestionsAsync(
				category: category,
				prefix: filterText,
				limit: 40,
				includeHidden: true
			)
		}
		.confirmationDialog(
			"Blacklist \"\(pendingAddValue ?? "")\"?",
			isPresented: Binding(
				get: { pendingAddValue != nil },
				set: { if !$0 { pendingAddValue = nil; pendingImpact = nil } }
			),
			titleVisibility: .visible
		) {
			Button("Hide Matching Works", role: .destructive) {
				guard let value = pendingAddValue else { return }
				pendingAddValue = nil
				pendingImpact = nil
				Task {
					await onAdd(value)
				}
			}
			Button("Cancel", role: .cancel) {
				pendingAddValue = nil
				pendingImpact = nil
			}
		} message: {
			if let impact = pendingImpact {
				Text("This will hide \(impact.totalCount) work\(impact.totalCount == 1 ? "" : "s") (\(impact.unreadCount) unread). Protected works remain visible.")
			} else {
				Text("Matching works will be hidden from your library.")
			}
		}
	}

	private func requestAdd(_ value: String) {
		Task {
			let impact = await AccountManager.shared.defaultAccount.tagIgnoreImpactAsync(kind: category, value: value)
			pendingImpact = impact
			pendingAddValue = value
		}
	}
}
