//
//  LibrarySearchSheetView.swift
//  NetNewsWire
//
//  SwiftUI AO3-style local library search and filter builder presented from
//  the main menu's top-left Search button, timeline Filter button, or Saved
//  Searches context menu. Mirrors Kudos's AO3FilterPanel + TagSelectField UX.
//

import SwiftUI
import Account
import ArticlesDatabase
import AO3Kit

enum LibraryTagSelectionState {
	case clear
	case included
	case excluded

	var next: LibraryTagSelectionState {
		switch self {
		case .clear: return .included
		case .included: return .excluded
		case .excluded: return .clear
		}
	}
}

struct LibrarySearchSheetView: View {

	@StateObject private var viewModel: LibrarySearchSheetViewModel

	private let onSearch: (LibrarySearchState) -> Void
	private let onSave: (SavedSearch) -> Void
	private let onCancel: () -> Void

	init(
		initialState: LibrarySearchState = LibrarySearchState(),
		editingSavedSearch: SavedSearch? = nil,
		onSearch: @escaping (LibrarySearchState) -> Void,
		onSave: @escaping (SavedSearch) -> Void,
		onCancel: @escaping () -> Void
	) {
		_viewModel = StateObject(
			wrappedValue: LibrarySearchSheetViewModel(
				initialState: initialState,
				editingSavedSearch: editingSavedSearch
			)
		)
		self.onSearch = onSearch
		self.onSave = onSave
		self.onCancel = onCancel
	}

	private var displayedSortBinding: Binding<LibrarySearchSort> {
		Binding(
			get: { viewModel.displayedSort },
			set: { viewModel.displayedSort = $0 }
		)
	}

	var body: some View {
		NavigationStack {
			Form {
				Group {
				Section {
					TextField(
						viewModel.isFTSEnabled ? "Title, text, or keywords (3+ chars)" : "Title, summary, or author (3+ chars)",
						text: $viewModel.state.query
					)
						.textInputAutocapitalization(.never)
						.autocorrectionDisabled()
						.submitLabel(.search)
						.onSubmit {
							runSearchIfReady()
						}
				} header: {
					Text("Search Text")
				} footer: {
					if !viewModel.isFTSEnabled {
						Text("Full-text body search is off. You can re-enable it in Settings -> Library Stats & Storage.")
					}
				}

				Section {
					tagNavigationRow(title: "Fandoms", category: .fandom)
					tagNavigationRow(title: "Relationships", category: .relationship)
					tagNavigationRow(title: "Characters", category: .character)
					tagNavigationRow(title: "Additional Tags", category: .freeform)
					tagNavigationRow(title: "Authors", category: .author)
				} header: {
					Text("Tags & Authors")
				} footer: {
					Text("Tap a tag chip to cycle include, exclude, and clear.")
				}

				facetSection(title: "Ratings", category: .rating, suggestions: viewModel.availableRatings)
				facetSection(title: "Warnings", category: .warning, suggestions: viewModel.availableWarnings)
				facetSection(title: "Categories", category: .category, suggestions: LibrarySearchSheetViewModel.canonicalCategories)

				Section("Work Details") {
					Picker("Completion", selection: $viewModel.state.completion) {
						Text("Any").tag(LibrarySearchCompletionFilter.any)
						Text("Complete Only").tag(LibrarySearchCompletionFilter.completeOnly)
						Text("WIP Only").tag(LibrarySearchCompletionFilter.wipOnly)
					}

					Picker("Crossovers", selection: $viewModel.state.crossover) {
						Text("Any").tag(LibrarySearchCrossoverFilter.any)
						Text("Crossovers Only").tag(LibrarySearchCrossoverFilter.crossoverOnly)
						Text("Single Fandom").tag(LibrarySearchCrossoverFilter.singleFandomOnly)
					}

					Picker("Relationship Count", selection: $viewModel.state.relationshipCount) {
						Text("Any").tag(LibrarySearchRelationshipCountFilter.any)
						Text("1 (Solo Ship)").tag(LibrarySearchRelationshipCountFilter.solo)
						Text("2 or Fewer").tag(LibrarySearchRelationshipCountFilter.twoOrFewer)
						Text("3 or More").tag(LibrarySearchRelationshipCountFilter.threeOrMore)
					}

					if !viewModel.availableLanguages.isEmpty {
						Picker("Language", selection: Binding(
							get: { viewModel.state.language ?? "" },
							set: { viewModel.state.language = $0.isEmpty ? nil : $0 }
						)) {
							Text("Any").tag("")
							ForEach(viewModel.availableLanguages, id: \.self) { language in
								Text(language).tag(language)
							}
						}
					}

					HStack {
						Text("Word Count")
						Spacer()
						TextField("Any", text: $viewModel.wordsFromText)
							.keyboardType(.numberPad)
							.multilineTextAlignment(.trailing)
							.frame(width: 80)
							.onChange(of: viewModel.wordsFromText) { newValue in
								viewModel.syncWordsFrom(newValue)
							}
						Text("-")
							.foregroundStyle(.secondary)
						TextField("Any", text: $viewModel.wordsToText)
							.keyboardType(.numberPad)
							.multilineTextAlignment(.trailing)
							.frame(width: 80)
							.onChange(of: viewModel.wordsToText) { newValue in
								viewModel.syncWordsTo(newValue)
							}
					}
				}

				Section {
					Picker("Sort By", selection: displayedSortBinding) {
						if viewModel.isFTSEnabled {
							Text("Best Match").tag(LibrarySearchSort.relevance)
						}
						Text("Date Updated").tag(LibrarySearchSort.dateModified)
						Text("Date Published").tag(LibrarySearchSort.datePublished)
						Text("Date Added").tag(LibrarySearchSort.dateAdded)
						Text("Word Count").tag(LibrarySearchSort.wordCount)
						Text("Title").tag(LibrarySearchSort.title)
						Text("Author").tag(LibrarySearchSort.author)
						Text("Kudos").tag(LibrarySearchSort.kudosCount)
						Text("Comments").tag(LibrarySearchSort.commentCount)
						Text("Bookmarks").tag(LibrarySearchSort.bookmarkCount)
						Text("Hits").tag(LibrarySearchSort.hitCount)
						Text("Date Bookmarked").tag(LibrarySearchSort.dateBookmarked)
					}

					Toggle("Include Unshelved Works", isOn: $viewModel.state.includeOrphanedWorks)
						.onChange(of: viewModel.state.includeOrphanedWorks) { newValue in
							viewModel.persistIncludeOrphanedWorks(newValue)
						}
				}

				Section {
					Button {
						viewModel.prepareSavePrompt()
					} label: {
						HStack {
							Spacer()
							Label(viewModel.editingSavedSearch == nil ? "Save Search…" : "Update Saved Search…", systemImage: "bookmark")
							Spacer()
						}
					}
					.disabled(!viewModel.state.hasExecutableCriteria)

					if viewModel.state.hasActiveFilters {
						Button("Reset Filters", role: .destructive) {
							viewModel.resetFilters()
						}
					}
				}
				}
				.surfacePaletteRowBackground()
			}
			.surfacePaletteListBackground()
			.onReceive(NotificationCenter.default.publisher(for: .fullTextSearchSettingDidChange)) { _ in
				viewModel.isFTSEnabled = FullTextSearchPreference.isEnabled
			}
			.navigationTitle(viewModel.editingSavedSearch == nil ? "Search Library" : "Edit Saved Search")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel", action: onCancel)
				}
				ToolbarItem(placement: .primaryAction) {
					Button {
						viewModel.prepareSavePrompt()
					} label: {
						Label(viewModel.editingSavedSearch == nil ? "Save Search" : "Update Saved Search", systemImage: "bookmark")
					}
					.disabled(!viewModel.state.hasExecutableCriteria)
				}
				ToolbarItem(placement: .confirmationAction) {
					Button("Search") {
						runSearchIfReady()
					}
					.disabled(!viewModel.state.hasExecutableCriteria)
				}
			}
			.alert(viewModel.editingSavedSearch == nil ? "Save Search" : "Update Saved Search", isPresented: $viewModel.showingSavePrompt) {
				TextField("Name", text: $viewModel.saveName)
				Button("Save") {
					onSave(viewModel.buildSavedSearch())
				}
				Button("Cancel", role: .cancel) {}
			} message: {
				Text("Saved searches appear in the Saved Searches shelf on the main menu.")
			}
			.task {
				await viewModel.loadInitialFacets()
			}
			.task(id: viewModel.state.includeOrphanedWorks) {
				await viewModel.loadAvailableLanguages()
			}
		}
		.surfacePaletteModalSheet()
	}

	private func tagNavigationRow(title: String, category: ArticleTagCategory) -> some View {
		let included = (viewModel.state.includedTags[category] ?? []).sorted()
		let excluded = (viewModel.state.excludedTags[category] ?? []).sorted()
		let pickerFandomScope = category == .fandom ? Set<String>() : viewModel.scopedFandoms

		return VStack(alignment: .leading, spacing: 8) {
			NavigationLink {
				LibraryTagPickerView(
					title: title,
					category: category,
					scopedFandoms: pickerFandomScope,
					state: $viewModel.state
				)
			} label: {
				LabeledContent(title) {
					if included.isEmpty && excluded.isEmpty {
						Text("Any")
							.foregroundStyle(.secondary)
					} else {
						Text(LibrarySearchSheetViewModel.summaryText(includeCount: included.count, excludeCount: excluded.count))
							.foregroundStyle(.secondary)
					}
				}
			}

			let allChips: [(name: String, state: LibraryTagSelectionState)] =
				included.map { ($0, .included) } + excluded.map { ($0, .excluded) }
			if !allChips.isEmpty {
				let isExpanded = viewModel.expandedCategories.contains(category)
				let hasOverflow = allChips.count > 5
				let visibleChips = (hasOverflow && !isExpanded) ? Array(allChips.prefix(5)) : allChips
				TagChipFlowLayout(spacing: 6, rowSpacing: 6) {
					ForEach(visibleChips, id: \.name) { item in
						LibraryFilterTagChip(
							name: item.name,
							selectionState: item.state,
							isPrimary: item.state == .included && viewModel.state.isPrimaryTag(item.name, category: category)
						) {
							viewModel.cycleTag(item.name, category: category)
						}
						.contextMenu {
							if category == .relationship || category == .character {
								let isPrimary = viewModel.state.isPrimaryTag(item.name, category: category)
								Button {
									viewModel.state.setPrimaryTag(isPrimary ? nil : item.name, category: category)
								} label: {
									Label(isPrimary ? "Any Position" : "1st Listed Only", systemImage: isPrimary ? "plus.circle" : "1.circle.fill")
								}
							}
							Button {
								viewModel.state.excludeTag(item.name, category: category)
							} label: {
								Label("Exclude", systemImage: "minus.circle")
							}
							Button(role: .destructive) {
								viewModel.state.removeTag(item.name, category: category)
							} label: {
								Label("Remove", systemImage: "trash")
							}
						}
					}
				}
				.padding(.top, 2)
				if hasOverflow {
					HStack {
						Spacer()
						Button(isExpanded ? "Collapse" : "Show All") {
							viewModel.toggleExpanded(category: category)
						}
						.font(.footnote.weight(.medium))
						.buttonStyle(.borderless)
					}
				}
			}
		}
	}

	@ViewBuilder
	private func facetSection(title: String, category: ArticleTagCategory, suggestions: [TagSuggestion]) -> some View {
		if !suggestions.isEmpty {
			Section(title) {
				ForEach(suggestions) { suggestion in
					let currentState = viewModel.tagState(for: suggestion.name, category: category)
					Button {
						viewModel.cycleTag(suggestion.name, category: category)
					} label: {
						HStack {
							Text(suggestion.name)
								.foregroundStyle(.primary)
							Spacer()
							selectionBadge(for: currentState)
						}
						.contentShape(Rectangle())
					}
					.buttonStyle(.plain)
				}
			}
		}
	}

	@ViewBuilder
	private func selectionBadge(for selectionState: LibraryTagSelectionState) -> some View {
		switch selectionState {
		case .clear:
			EmptyView()
		case .included:
			Label("Include", systemImage: "plus.circle.fill")
				.font(.caption.weight(.semibold))
				.foregroundStyle(Color.accentColor)
		case .excluded:
			Label("Exclude", systemImage: "minus.circle.fill")
				.font(.caption.weight(.semibold))
				.foregroundStyle(.red)
		}
	}

	private func runSearchIfReady() {
		guard viewModel.state.hasExecutableCriteria else { return }
		onSearch(viewModel.state)
	}
}

private struct LibraryTagPickerView: View {
	@Environment(\.dismiss) private var dismiss

	let title: String
	let category: ArticleTagCategory
	let scopedFandoms: Set<String>
	@Binding var state: LibrarySearchState

	@State private var filterText = ""
	@State private var suggestions = [TagSuggestion]()
	@State private var sortOrder: TagSuggestionSortOrder = .mostCommon
	@State private var isSelectedExpanded = false

	private var suggestionsHeaderTitle: String {
		let trimmed = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed.isEmpty, category != .fandom, let primaryFandom = scopedFandoms.sorted().first {
			return "Popular in \(primaryFandom)"
		}
		return "Suggestions"
	}

	var body: some View {
		List {
			Group {
			let included = (state.includedTags[category] ?? []).sorted()
			let excluded = (state.excludedTags[category] ?? []).sorted()

			if !included.isEmpty || !excluded.isEmpty {
				Section {
					Button {
						isSelectedExpanded.toggle()
					} label: {
						HStack {
							Text("Selected (\(included.count + excluded.count))")
								.foregroundStyle(.primary)
							Spacer()
							Text(isSelectedExpanded ? "Collapse" : "Show All")
								.font(.footnote.weight(.medium))
								.foregroundStyle(Color.accentColor)
						}
					}
					.buttonStyle(.plain)

					if isSelectedExpanded {
						TagChipFlowLayout(spacing: 6, rowSpacing: 6) {
							ForEach(included, id: \.self) { name in
								LibraryFilterTagChip(
									name: name,
									selectionState: .included,
									isPrimary: state.isPrimaryTag(name, category: category)
								) {
									cycle(name)
								}
								.contextMenu {
									if category == .relationship || category == .character {
										let isPrimary = state.isPrimaryTag(name, category: category)
										Button {
											state.setPrimaryTag(isPrimary ? nil : name, category: category)
										} label: {
											Label(isPrimary ? "Any Position" : "1st Listed Only", systemImage: isPrimary ? "plus.circle" : "1.circle.fill")
										}
									}
								}
							}
							ForEach(excluded, id: \.self) { name in
								LibraryFilterTagChip(name: name, selectionState: .excluded) {
									cycle(name)
								}
							}
						}
						.padding(.vertical, 2)
					}
				}
			}

			Section {
				if suggestions.isEmpty {
					Text("No matching \(title.lowercased())")
						.foregroundStyle(.secondary)
				} else {
					ForEach(suggestions) { suggestion in
						let currentState = tagState(for: suggestion.name)
						Button {
							cycle(suggestion.name)
						} label: {
							HStack {
								Text(suggestion.name)
									.foregroundStyle(.primary)
								Spacer()
								if currentState == .included {
									Label("Include", systemImage: "plus.circle.fill")
										.font(.caption.weight(.semibold))
										.foregroundStyle(Color.accentColor)
								} else if currentState == .excluded {
									Label("Exclude", systemImage: "minus.circle.fill")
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
				Text(suggestionsHeaderTitle)
			} footer: {
				Text("Tap a tag once to include it, twice to exclude it, and a third time to clear it.")
			}
			}
			.surfacePaletteRowBackground()
		}
		.surfacePaletteListBackground()
		.surfacePaletteNavigationBar()
		.navigationTitle(title)
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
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
			ToolbarItem(placement: .confirmationAction) {
				Button("Done") {
					dismiss()
				}
			}
		}
		.safeAreaInset(edge: .top, spacing: 0) {
			InlineFilterBar(text: $filterText, prompt: "Filter \(title.lowercased())")
		}
		.task(id: "\(filterText)|\(sortOrder.rawValue)|\(scopedFandoms.sorted().joined(separator: "\u{0000}"))") {
			suggestions = await AccountManager.shared.fetchTagSuggestionsAsync(
				category: category,
				prefix: filterText,
				limit: 40,
				scopedFandoms: scopedFandoms,
				sortOrder: sortOrder
			)
		}
	}

	private func tagState(for name: String) -> LibraryTagSelectionState {
		if state.includedTags[category]?.contains(name) == true { return .included }
		if state.excludedTags[category]?.contains(name) == true { return .excluded }
		return .clear
	}

	private func cycle(_ name: String) {
		switch tagState(for: name).next {
		case .included:
			state.includeTag(name, category: category)
		case .excluded:
			state.excludeTag(name, category: category)
		case .clear:
			state.removeTag(name, category: category)
		}
	}
}

struct LibraryFilterTagChip: View {
	let name: String
	let selectionState: LibraryTagSelectionState
	var isPrimary: Bool = false
	let onTap: () -> Void

	private var iconName: String {
		if selectionState == .excluded { return "minus.circle.fill" }
		return isPrimary ? "1.circle.fill" : "plus.circle.fill"
	}

	var body: some View {
		Button(action: onTap) {
			HStack(spacing: 4) {
				Image(systemName: iconName)
					.font(.caption2.weight(.semibold))
				Text(name)
					.font(.caption.weight(.medium))
					.lineLimit(1)
			}
			.padding(.horizontal, 8)
			.padding(.vertical, 4)
			.foregroundStyle(selectionState == .included ? Color.accentColor : Color.red)
			.background(
				Capsule()
					.fill((selectionState == .included ? Color.accentColor : Color.red).opacity(0.14))
			)
			.overlay(
				Capsule()
					.strokeBorder(isPrimary && selectionState == .included ? Color.accentColor : .clear, lineWidth: 1)
			)
		}
		.buttonStyle(.plain)
	}
}

struct TagChipFlowLayout: Layout {
	var spacing: CGFloat = 6
	var rowSpacing: CGFloat = 6

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		let maxWidth = proposal.width ?? .greatestFiniteMagnitude
		let rows = computeRows(maxWidth: maxWidth, subviews: subviews)
		let totalHeight = rows.reduce(CGFloat(0)) { $0 + $1.height }
			+ CGFloat(max(0, rows.count - 1)) * rowSpacing
		let maxRowWidth = rows.map(\.width).max() ?? 0
		return CGSize(width: proposal.width ?? maxRowWidth, height: totalHeight)
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		let rows = computeRows(maxWidth: bounds.width, subviews: subviews)
		var y = bounds.minY
		for row in rows {
			var x = bounds.minX
			for item in row.items {
				let size = item.size
				item.subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
				x += size.width + spacing
			}
			y += row.height + rowSpacing
		}
	}

	private struct RowItem {
		let subview: LayoutSubview
		let size: CGSize
	}

	private struct Row {
		var items = [RowItem]()
		var width: CGFloat = 0
		var height: CGFloat = 0
	}

	private func computeRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
		var rows = [Row]()
		var currentRow = Row()
		for subview in subviews {
			let size = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
			let neededWidth = currentRow.items.isEmpty ? size.width : currentRow.width + spacing + size.width
			if !currentRow.items.isEmpty && neededWidth > maxWidth {
				rows.append(currentRow)
				currentRow = Row()
			}
			currentRow.items.append(RowItem(subview: subview, size: size))
			currentRow.width = currentRow.items.count == 1 ? size.width : currentRow.width + spacing + size.width
			currentRow.height = max(currentRow.height, size.height)
		}
		if !currentRow.items.isEmpty {
			rows.append(currentRow)
		}
		return rows
	}
}

struct InlineFilterBar: View {
	@Binding var text: String
	let prompt: String
	@FocusState private var isFocused: Bool

	var body: some View {
		HStack(spacing: 8) {
			HStack(spacing: 6) {
				Image(systemName: "magnifyingglass")
					.foregroundStyle(.secondary)
				TextField(prompt, text: $text)
					.focused($isFocused)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
					.submitLabel(.done)
					.onSubmit {
						isFocused = false
					}
				if !text.isEmpty {
					Button {
						text = ""
					} label: {
						Image(systemName: "xmark.circle.fill")
							.foregroundStyle(.secondary)
					}
					.buttonStyle(.plain)
					.accessibilityLabel(NSLocalizedString("Clear filter", comment: "Clear filter text"))
				}
			}
			.padding(.horizontal, 10)
			.padding(.vertical, 8)
			.background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

			if isFocused {
				Button(NSLocalizedString("Done", comment: "Dismiss filter keyboard")) {
					isFocused = false
				}
				.font(.body.weight(.medium))
				.transition(.move(edge: .trailing).combined(with: .opacity))
			}
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 8)
		.background(.bar)
		.overlay(alignment: .bottom) {
			Divider()
		}
		.animation(.spring(response: 0.2, dampingFraction: 0.85), value: isFocused)
	}
}
