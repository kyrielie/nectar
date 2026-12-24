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
		async let loadedRules = account.fetchTagIgnoreRulesAsync()
		async let loadedAllowlist = account.fetchTagAllowlistRulesAsync()
		async let loadedCount = account.hiddenArticleCountAsync()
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
		await accountProvider().addTagIgnoreRuleAsync(kind: kind, value: value)
		await reload()
	}

	func removeIgnoreRule(_ rule: TagIgnoreRule) async {
		await accountProvider().removeTagIgnoreRuleAsync(ruleID: rule.ruleID)
		await reload()
	}

	func addAllowlistRule(kind: ArticleTagCategory, value: String) async {
		await accountProvider().addTagAllowlistRuleAsync(kind: kind, value: value)
		await reload()
	}

	func removeAllowlistRule(_ rule: TagIgnoreRule) async {
		await accountProvider().removeTagAllowlistRuleAsync(ruleID: rule.ruleID)
		await reload()
	}

	func clearAllRules() async {
		let account = accountProvider()
		await account.clearAllTagIgnoreRulesAsync()
		await account.clearAllTagAllowlistRulesAsync()
		await reload()
	}
}

struct TagBlocklistView: View {

	var onShowHiddenWorks: (() -> Void)?

	@StateObject private var viewModel = TagBlocklistViewModel()
	@State private var showClearConfirmation = false
	@State private var expandedBlocklistCategories = Set<ArticleTagCategory>()
	@State private var expandedAllowlistCategories = Set<ArticleTagCategory>()

	private static let inlinePillCollapseThreshold = 3

	var body: some View {
		List {
			summarySection
			categoriesSection
			allowlistSection
			ignoredWorksLinkSection
		}
		.surfacePaletteListBackground()
		.navigationTitle("Tag & Metadata Blacklist")
		.navigationBarTitleDisplayMode(.inline)
		.task {
			await viewModel.reload()
		}
		.onReceive(NotificationCenter.default.publisher(for: .TagIgnoreRulesDidChange)) { _ in
			Task {
				await viewModel.reload()
			}
		}
		.confirmationDialog(
			"Clear all tag blacklist rules?",
			isPresented: $showClearConfirmation,
			titleVisibility: .visible
		) {
			Button("Clear All Rules", role: .destructive) {
				Haptics.notification(.warning)
				Task {
					await viewModel.clearAllRules()
				}
			}
			Button("Cancel", role: .cancel) {}
		} message: {
			Text("All currently hidden works will reappear in your library.")
		}
	}

	private var summarySection: some View {
		Section {
			Button {
				onShowHiddenWorks?()
			} label: {
				LabeledContent("Hidden Works") {
					HStack(spacing: 6) {
						Text("\(viewModel.hiddenCount)")
							.foregroundStyle(.secondary)
						if onShowHiddenWorks != nil {
							Image(systemName: "chevron.right")
								.font(.footnote.weight(.semibold))
								.foregroundStyle(.tertiary)
						}
					}
				}
			}
			.buttonStyle(.plain)
			.disabled(onShowHiddenWorks == nil)

			Toggle("Keep Works You’ve Interacted with Visible", isOn: $viewModel.keepProtectedWorksVisible)
				.onChange(of: viewModel.keepProtectedWorksVisible) { newValue in
					Task {
						await viewModel.setKeepProtectedWorksVisible(newValue)
					}
				}

			if viewModel.hasAnyRules {
				Button("Clear All Rules", role: .destructive) {
					showClearConfirmation = true
				}
			}
		} footer: {
			Text("Blacklisted tags hide matching works from timelines, counts, search, notifications, and Spotlight without deleting them. Tap Hidden Works to browse them.")
		}
		.surfacePaletteRowBackground()
	}

	private var categoriesSection: some View {
		Section("Categories") {
			ForEach(ArticleTagCategory.allCases.filter { $0 != .work }, id: \.self) { category in
				let categoryRules = viewModel.rules(for: category)
				VStack(alignment: .leading, spacing: 8) {
					NavigationLink {
						TagBlocklistPickerView(
							category: category,
							rules: categoryRules,
							onAdd: { value in
								await viewModel.addIgnoreRule(kind: category, value: value)
							},
							onRemove: { rule in
								await viewModel.removeIgnoreRule(rule)
							}
						)
					} label: {
						LabeledContent(category.filterDisplayTitle) {
							Text(categoryRules.isEmpty ? "None" : "\(categoryRules.count)")
								.foregroundStyle(.secondary)
						}
					}

					if !categoryRules.isEmpty {
						let isCollapsible = categoryRules.count > Self.inlinePillCollapseThreshold
						let isExpanded = !isCollapsible || expandedBlocklistCategories.contains(category)
						if isCollapsible {
							Button {
								Haptics.selection()
								withAnimation(.easeInOut(duration: 0.18)) {
									if expandedBlocklistCategories.contains(category) {
										expandedBlocklistCategories.remove(category)
									} else {
										expandedBlocklistCategories.insert(category)
									}
								}
							} label: {
								HStack(spacing: 4) {
									Text(isExpanded ? "Hide \(categoryRules.count) tags" : "Show \(categoryRules.count) tags")
									Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
										.font(.caption2.weight(.semibold))
								}
								.font(.caption.weight(.semibold))
								.padding(.horizontal, 10)
								.padding(.vertical, 4)
								.background(Color.red.opacity(0.12), in: Capsule())
								.foregroundStyle(.red)
							}
							.buttonStyle(.plain)
						}
						if isExpanded {
							TagChipFlowLayout(spacing: 6, rowSpacing: 6) {
								ForEach(categoryRules) { rule in
									LibraryFilterTagChip(name: rule.label ?? rule.value, selectionState: .excluded) {
										Haptics.impact(.light)
										Task {
											await viewModel.removeIgnoreRule(rule)
										}
									}
								}
							}
							.padding(.top, 2)
						}
					}
				}
				.padding(.vertical, 2)
			}
		}
		.surfacePaletteRowBackground()
	}

	private var allowlistSection: some View {
		Section {
			ForEach([ArticleTagCategory.fandom, .relationship, .character, .freeform, .author], id: \.self) { category in
				let categoryRules = viewModel.allowlistRules(for: category)
				VStack(alignment: .leading, spacing: 8) {
					NavigationLink {
						TagBlocklistPickerView(
							category: category,
							rules: categoryRules,
							isAllowlist: true,
							onAdd: { value in
								await viewModel.addAllowlistRule(kind: category, value: value)
							},
							onRemove: { rule in
								await viewModel.removeAllowlistRule(rule)
							}
						)
					} label: {
						LabeledContent(category.filterDisplayTitle) {
							Text(categoryRules.isEmpty ? "None" : "\(categoryRules.count)")
								.foregroundStyle(.secondary)
						}
					}

					if !categoryRules.isEmpty {
						let isCollapsible = categoryRules.count > Self.inlinePillCollapseThreshold
						let isExpanded = !isCollapsible || expandedAllowlistCategories.contains(category)
						if isCollapsible {
							Button {
								Haptics.selection()
								withAnimation(.easeInOut(duration: 0.18)) {
									if expandedAllowlistCategories.contains(category) {
										expandedAllowlistCategories.remove(category)
									} else {
										expandedAllowlistCategories.insert(category)
									}
								}
							} label: {
								HStack(spacing: 4) {
									Text(isExpanded ? "Hide \(categoryRules.count) tags" : "Show \(categoryRules.count) tags")
									Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
										.font(.caption2.weight(.semibold))
								}
								.font(.caption.weight(.semibold))
								.padding(.horizontal, 10)
								.padding(.vertical, 4)
								.background(Color.green.opacity(0.14), in: Capsule())
								.foregroundStyle(.green)
							}
							.buttonStyle(.plain)
						}
						if isExpanded {
							TagChipFlowLayout(spacing: 6, rowSpacing: 6) {
								ForEach(categoryRules) { rule in
									LibraryFilterTagChip(name: rule.label ?? rule.value, selectionState: .included) {
										Haptics.impact(.light)
										Task {
											await viewModel.removeAllowlistRule(rule)
										}
									}
								}
							}
							.padding(.top, 2)
						}
					}
				}
				.padding(.vertical, 2)
			}
		} header: {
			Text("Crossover Allowlist")
		} footer: {
			Text("Allowlisted fandoms and tags stay visible even if a crossover also matches a blacklisted tag.")
		}
		.surfacePaletteRowBackground()
	}

	private var ignoredWorksLinkSection: some View {
		Section("Ignored Works") {
			NavigationLink {
				IgnoredWorksListView(
					rules: viewModel.workRules,
					onRemove: { rule in
						await viewModel.removeIgnoreRule(rule)
					}
				)
			} label: {
				LabeledContent("Ignored / Skipped Works") {
					Text(viewModel.workRules.isEmpty ? "None" : "\(viewModel.workRules.count)")
						.foregroundStyle(.secondary)
				}
			}
		}
		.surfacePaletteRowBackground()
	}
}

private struct IgnoredWorksListView: View {

	let rules: [TagIgnoreRule]
	let onRemove: (TagIgnoreRule) async -> Void

	@State private var searchText = ""

	private var filteredRules: [TagIgnoreRule] {
		let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			return rules
		}
		return rules.filter {
			($0.label ?? $0.value).localizedCaseInsensitiveContains(trimmed)
			|| $0.value.localizedCaseInsensitiveContains(trimmed)
		}
	}

	var body: some View {
		List {
			if filteredRules.isEmpty {
				Text(rules.isEmpty ? "No ignored works" : "No matching ignored works")
					.foregroundStyle(.secondary)
					.surfacePaletteRowBackground()
			} else {
				ForEach(filteredRules) { rule in
					HStack {
						VStack(alignment: .leading, spacing: 2) {
							Text(rule.label ?? rule.value)
							Text("Work ID: \(rule.value)")
								.font(.caption)
								.foregroundStyle(.secondary)
						}
						Spacer()
					}
				}
				.onDelete { indexSet in
					let toDelete = indexSet.map { filteredRules[$0] }
					Task {
						for rule in toDelete {
							await onRemove(rule)
						}
					}
				}
				.surfacePaletteRowBackground()
			}
		}
		.surfacePaletteListBackground()
		.navigationTitle("Ignored Works")
		.navigationBarTitleDisplayMode(.inline)
		.safeAreaInset(edge: .top, spacing: 0) {
			InlineFilterBar(text: $searchText, prompt: "Search ignored works")
		}
	}
}

private struct TagBlocklistPickerView: View {
	@Environment(\.dismiss) private var dismiss

	let category: ArticleTagCategory
	let rules: [TagIgnoreRule]
	var isAllowlist = false
	let onAdd: (String) async -> Void
	let onRemove: (TagIgnoreRule) async -> Void

	@State private var filterText = ""
	@State private var suggestions = [TagSuggestion]()
	@State private var suggestionLimit = 40
	@State private var sortOrder: TagSuggestionSortOrder = .mostCommon
	@State private var pendingAddValue: String?
	@State private var pendingImpact: TagIgnoreImpact?
	@State private var isRulesDrawerExpanded = false
	@State private var hasInitializedDrawerState = false

	private var normalizedRuleMap: [String: TagIgnoreRule] {
		Dictionary(uniqueKeysWithValues: rules.map { ($0.normalizedValue, $0) })
	}

	private var trimmedFilter: String {
		filterText.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	private static let commonTitleFilterPresets = ["podfic", "[art]", "(art)", "[podfic]"]

	private var showAddExactRow: Bool {
		let normalized = TagNormalizer.normalize(trimmedFilter)
		guard !normalized.isEmpty else { return false }
		if category == .title {
			return normalizedRuleMap[normalized] == nil
		}
		return !suggestions.contains { TagNormalizer.normalize($0.name) == normalized }
	}

	var body: some View {
		List {
			if !rules.isEmpty {
				Section {
					Button {
						Haptics.selection()
						withAnimation(.easeInOut(duration: 0.18)) {
							isRulesDrawerExpanded.toggle()
						}
					} label: {
						HStack {
							Label(
								"\(isAllowlist ? "Allowlisted" : "Blacklisted") · \(rules.count)",
								systemImage: isAllowlist ? "checkmark.shield" : "eye.slash"
							)
							.font(.subheadline.weight(.semibold))
							.foregroundStyle(isAllowlist ? Color.green : Color.red)
							Spacer()
							HStack(spacing: 4) {
								Text(isRulesDrawerExpanded ? "Hide" : "Show")
								Image(systemName: isRulesDrawerExpanded ? "chevron.up" : "chevron.down")
									.font(.caption.weight(.semibold))
							}
							.font(.subheadline.weight(.medium))
							.foregroundStyle(Color.accentColor)
						}
						.contentShape(Rectangle())
					}
					.buttonStyle(.plain)

					if isRulesDrawerExpanded {
						TagChipFlowLayout(spacing: 6, rowSpacing: 6) {
							ForEach(rules) { rule in
								LibraryFilterTagChip(name: rule.value, selectionState: isAllowlist ? .included : .excluded) {
									Haptics.impact(.light)
									Task {
										await onRemove(rule)
									}
								}
							}
						}
						.padding(.vertical, 2)
					}
				}
				.surfacePaletteRowBackground()
			}

			if showAddExactRow {
				Section {
					Button {
						requestAdd(trimmedFilter)
					} label: {
						Label(
							category == .title
								? "Blacklist title containing \"\(trimmedFilter)\""
								: "\(isAllowlist ? "Allowlist" : "Blacklist") exact \"\(trimmedFilter)\"",
							systemImage: "plus.circle"
						)
					}
				}
				.surfacePaletteRowBackground()
			}

			if category == .title {
				Section {
					ForEach(Self.commonTitleFilterPresets, id: \.self) { preset in
						let normalized = TagNormalizer.normalize(preset)
						let existingRule = normalizedRuleMap[normalized]
						Button {
							if let existingRule {
								Task {
									await onRemove(existingRule)
								}
							} else {
								requestAdd(preset)
							}
						} label: {
							HStack {
								Text(preset)
									.foregroundStyle(.primary)
								Spacer()
								if existingRule != nil {
									Label("Blacklisted", systemImage: "minus.circle.fill")
										.font(.caption.weight(.semibold))
										.foregroundStyle(.red)
								}
							}
							.contentShape(Rectangle())
						}
						.buttonStyle(.plain)
					}
				} header: {
					Text("Common Title Filters")
				} footer: {
					Text("Matches any work whose title contains the text (case-insensitive). Use brackets like [art] to avoid broad matches.")
				}
				.surfacePaletteRowBackground()
			} else {
			Section {
				if suggestions.isEmpty {
					Text("No matching \(category.filterDisplayTitle.lowercased())")
						.foregroundStyle(.secondary)
				} else {
					ForEach(suggestions) { suggestion in
						let normalized = TagNormalizer.normalize(suggestion.name)
						let existingRule = normalizedRuleMap[normalized]
						Button {
							Haptics.impact(.light)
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
									Label(isAllowlist ? "Allowlisted" : "Blacklisted", systemImage: isAllowlist ? "plus.circle.fill" : "minus.circle.fill")
										.font(.caption.weight(.semibold))
										.foregroundStyle(isAllowlist ? .green : .red)
								}
								Text("\(suggestion.articleCount)")
									.foregroundStyle(.secondary)
									.font(.footnote)
							}
							.contentShape(Rectangle())
						}
						.buttonStyle(.plain)
					}

					if suggestions.count >= suggestionLimit {
						Button("Load More \(category.filterDisplayTitle)") {
							suggestionLimit += 60
						}
					}
				}
			} header: {
				Text("Library Tags")
			} footer: {
				Text(isAllowlist ? "Tap a tag to allowlist or un-allowlist it." : "Tap a tag to blacklist or un-blacklist it.")
			}
			.surfacePaletteRowBackground()
			}
		}
		.surfacePaletteListBackground()
		.navigationTitle(category.filterDisplayTitle)
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			if category != .title {
				ToolbarItem(placement: .primaryAction) {
					Menu {
						Picker("Sort Suggestions", selection: $sortOrder) {
							ForEach(TagSuggestionSortOrder.allCases, id: \.self) { order in
								Text(order.displayTitle).tag(order)
							}
						}
					} label: {
						Label("Sort", systemImage: "arrow.up.arrow.down")
					}
				}
			}
			ToolbarItem(placement: .confirmationAction) {
				Button("Done") {
					dismiss()
				}
			}
		}
		.safeAreaInset(edge: .top, spacing: 0) {
			InlineFilterBar(text: $filterText, prompt: "Filter \(category.filterDisplayTitle.lowercased())")
		}
		.onAppear {
			if !hasInitializedDrawerState {
				hasInitializedDrawerState = true
				isRulesDrawerExpanded = rules.count <= 4
			}
		}
		.onChange(of: filterText) { newValue in
			suggestionLimit = 40
			if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && isRulesDrawerExpanded {
				withAnimation(.easeInOut(duration: 0.16)) {
					isRulesDrawerExpanded = false
				}
			}
		}
		.onChange(of: sortOrder) { _ in
			suggestionLimit = 40
		}
		.task(id: "\(filterText)|\(suggestionLimit)|\(sortOrder.rawValue)") {
			guard category != .title else {
				suggestions = []
				return
			}
			suggestions = await AccountManager.shared.fetchTagSuggestionsAsync(
				category: category,
				prefix: filterText,
				limit: suggestionLimit,
				includeHidden: true,
				sortOrder: sortOrder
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
				Text("This will hide \(impact.totalCount) work\(impact.totalCount == 1 ? "" : "s") (\(impact.unreadCount) unread).")
			} else {
				Text("Matching works will be hidden from your library.")
			}
		}
	}

	private func requestAdd(_ value: String) {
		if isAllowlist {
			Task {
				await onAdd(value)
			}
			return
		}
		Task {
			let impact = await AccountManager.shared.defaultAccount.tagIgnoreImpactAsync(kind: category, value: value)
			pendingImpact = impact
			pendingAddValue = value
		}
	}
}
