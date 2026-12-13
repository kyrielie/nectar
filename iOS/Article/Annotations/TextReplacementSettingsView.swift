//
//  TextReplacementSettingsView.swift
//  NetNewsWire-iOS
//
//  Pushed from SettingsViewController's Articles section ("Text
//  Replacement" row), following the same UIHostingController-push
//  pattern as AnnotationsSettingsView/ArticleThemeListView elsewhere in
//  this app. See the feature's own implementation plan, "Settings
//  screen" for the five sections below and their ordering.
//
//  Automatic dynamic text replacement runs ephemerally at chapter
//  render time without creating Annotation database rows, so this
//  screen is decoupled from AnnotationsListView and Edit History
//  (manual passage text edits remain under Annotations).
//
//  The Reader-insert names section's "per-work override" entry point
//  is a NavigationLink to TextReplacementPerWorkOverrideView, shown
//  whenever currentWork is non-nil -- see that view's own header
//  comment for the contextual-surfacing decision (any resolvable
//  current work, not the plan's unspecified fandom/tag-matching
//  heuristic).
//

import SwiftUI
import AnnotationsKit

@MainActor private final class TextReplacementSettingsModel: ObservableObject {
	@Published var readerInsertTable: TextReplacementRuleTable {
		didSet {
			AppDefaults.shared.textReplacementReaderInsertTable = readerInsertTable
		}
	}
	@Published var customTable: TextReplacementRuleTable {
		didSet {
			AppDefaults.shared.textReplacementCustomTable = customTable
		}
	}

	init() {
		self.readerInsertTable = AppDefaults.shared.textReplacementReaderInsertTable
		self.customTable = AppDefaults.shared.textReplacementCustomTable
	}
}

struct TextReplacementSettingsView: View {

	var currentWork: (bookKey: String, title: String)?

	@AppStorage(AppDefaults.Key.textReplacementApplyAutomatically) private var applyAutomatically = true
	@AppStorage(AppDefaults.Key.textReplacementTypoFixesEnabled) private var typoFixesEnabled = true
	@AppStorage(AppDefaults.Key.textReplacementQuoteConversionEnabled) private var quoteConversionEnabled = false

	@StateObject private var model = TextReplacementSettingsModel()

	var body: some View {
		Form {
			Group {
			Section {
				Toggle(isOn: $applyAutomatically) {
					Text("Apply Automatically on Open", comment: "Text replacement settings: master toggle label")
				}
			} footer: {
				Text("Applied dynamically when you open a chapter. Original text is never modified, and automatic rules do not create annotations.", comment: "Text replacement settings: non-destructive guarantee footer")
			}

			Section {
				ruleRows($model.readerInsertTable)
				if let currentWork {
					NavigationLink {
						TextReplacementPerWorkOverrideView(bookKey: currentWork.bookKey, workTitle: currentWork.title)
					} label: {
						Text("Override for \(currentWork.title)", comment: "Text replacement settings: per-work override row label")
					}
				}
			} header: {
				Text("Reader-Insert Names", comment: "Text replacement settings: reader-insert section header")
			} footer: {
				Text("Replaces placeholder tokens like (Y/N) with a name you choose. Leave Replace With empty to leave a placeholder untouched.", comment: "Text replacement settings: reader-insert section footer")
			}

			Section {
				Toggle(isOn: $typoFixesEnabled) {
					Text("Common Typo Fixes", comment: "Text replacement settings: typo fixes toggle label")
				}
				Toggle(isOn: $quoteConversionEnabled) {
					Text("British-to-American Quotes", comment: "Text replacement settings: quote conversion toggle label")
				}
			} header: {
				Text("Style Corrections", comment: "Text replacement settings: style corrections section header")
			} footer: {
				Text("British-to-American Quotes converts dialogue marks, not every apostrophe -- contractions and possessives are left alone.", comment: "Text replacement settings: quote conversion clarifying footer")
			}

			Section {
				ruleRows($model.customTable)
				addRuleRow($model.customTable)
			} header: {
				Text("Custom Rules", comment: "Text replacement settings: custom rules section header")
			} footer: {
				Text("Your own find-and-replace pairs, for anything the typo table above doesn't cover.", comment: "Text replacement settings: custom rules section footer")
			}

			}
			.surfacePaletteRowBackground()
		}
		.surfacePaletteListBackground()
		.navigationTitle(Text("Text Replacement", comment: "Text replacement settings navigation title"))
		.navigationBarTitleDisplayMode(.inline)
	}

	/// One row per rule: two text fields ("Find" / "Replace With"),
	/// deletable via swipe -- same swipeActions-to-delete shape
	/// DinosaursView already establishes for a person-editable list in
	/// this app.
	@ViewBuilder
	private func ruleRows(_ table: Binding<TextReplacementRuleTable>) -> some View {
		ForEach(table.rules) { $rule in
			VStack(alignment: .leading, spacing: 4) {
				TextField(NSLocalizedString("Find", comment: "Text replacement rule: input field placeholder"), text: $rule.input)
				TextField(NSLocalizedString("Replace With", comment: "Text replacement rule: output field placeholder"), text: $rule.output)
					.foregroundStyle(.secondary)
			}
			.swipeActions(edge: .trailing, allowsFullSwipe: false) {
				Button(role: .destructive) {
					table.wrappedValue.rules.removeAll { $0.id == rule.id }
				} label: {
					Image(systemName: "trash")
				}
			}
		}
	}

	private func addRuleRow(_ table: Binding<TextReplacementRuleTable>) -> some View {
		Button {
			table.wrappedValue.rules.append(TextReplacementRule(input: "", output: ""))
		} label: {
			Label {
				Text("Add Rule", comment: "Text replacement settings: add rule button label")
			} icon: {
				Image(systemName: "plus.circle")
			}
		}
	}
}
