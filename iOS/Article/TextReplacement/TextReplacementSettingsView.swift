//
//  TextReplacementSettingsView.swift
//  Nectar
//

import SwiftUI
import AnnotationsKit

@MainActor
final class TextReplacementSettingsModel: ObservableObject {
	@Published var mode: TextReplacementMode
	@Published var quoteStyle: TextReplacementQuoteStyle
	@Published var readerInsertRules: [TextReplacementRule]
	@Published var customRules: [TextReplacementRule]
	@Published var overriddenCount: Int

	private let observerBag = ObserverBag()

	init() {
		let defaults = AppDefaults.shared
		self.mode = defaults.textReplacementMode
		self.quoteStyle = defaults.textReplacementQuoteStyle
		self.readerInsertRules = defaults.textReplacementReaderInsertTable.rules
		self.customRules = defaults.textReplacementCustomTable.rules
		self.overriddenCount = defaults.textReplacementOverriddenBookKeys.count

		observerBag.observeOnMain(name: .textReplacementSettingsDidChange) { [weak self] _ in
			self?.reload()
		}
	}

	func reload() {
		let defaults = AppDefaults.shared
		mode = defaults.textReplacementMode
		quoteStyle = defaults.textReplacementQuoteStyle
		readerInsertRules = defaults.textReplacementReaderInsertTable.rules
		customRules = defaults.textReplacementCustomTable.rules
		overriddenCount = defaults.textReplacementOverriddenBookKeys.count
	}

	func setMode(_ newMode: TextReplacementMode) {
		mode = newMode
		AppDefaults.shared.textReplacementMode = newMode
	}

	func setQuoteStyle(_ newStyle: TextReplacementQuoteStyle) {
		quoteStyle = newStyle
		AppDefaults.shared.textReplacementQuoteStyle = newStyle
	}

	func saveReaderInsertRule(existingID: UUID?, input: String, output: String) {
		var updated = readerInsertRules
		if let existingID, let idx = updated.firstIndex(where: { $0.id == existingID }) {
			updated[idx].input = input
			updated[idx].output = output
		} else {
			updated.append(TextReplacementRule(input: input, output: output))
		}
		readerInsertRules = updated
		AppDefaults.shared.textReplacementReaderInsertTable = TextReplacementRuleTable(rules: updated)
	}

	func deleteReaderInsertRules(at offsets: IndexSet) {
		var updated = readerInsertRules
		updated.remove(atOffsets: offsets)
		readerInsertRules = updated
		AppDefaults.shared.textReplacementReaderInsertTable = TextReplacementRuleTable(rules: updated)
	}

	func deleteReaderInsertRule(id: UUID) {
		var updated = readerInsertRules
		updated.removeAll { $0.id == id }
		readerInsertRules = updated
		AppDefaults.shared.textReplacementReaderInsertTable = TextReplacementRuleTable(rules: updated)
	}

	func saveCustomRule(existingID: UUID?, input: String, output: String) {
		var updated = customRules
		if let existingID, let idx = updated.firstIndex(where: { $0.id == existingID }) {
			updated[idx].input = input
			updated[idx].output = output
		} else {
			updated.append(TextReplacementRule(input: input, output: output))
		}
		customRules = updated
		AppDefaults.shared.textReplacementCustomTable = TextReplacementRuleTable(rules: updated)
	}

	func deleteCustomRules(at offsets: IndexSet) {
		var updated = customRules
		updated.remove(atOffsets: offsets)
		customRules = updated
		AppDefaults.shared.textReplacementCustomTable = TextReplacementRuleTable(rules: updated)
	}

	func deleteCustomRule(id: UUID) {
		var updated = customRules
		updated.removeAll { $0.id == id }
		customRules = updated
		AppDefaults.shared.textReplacementCustomTable = TextReplacementRuleTable(rules: updated)
	}
}

/// Global Settings screen for Text Replacement.
struct TextReplacementSettingsView: View {
	@StateObject private var model = TextReplacementSettingsModel()
	@State private var editorState: RuleEditorState?

	private enum RuleListTarget {
		case readerInsert
		case custom
	}

	private struct RuleEditorState: Identifiable {
		let id = UUID()
		let target: RuleListTarget
		let rule: TextReplacementRule?
	}

	var body: some View {
		Form {
			Section {
				Picker(
					NSLocalizedString("Mode", comment: "Text replacement global mode picker"),
					selection: Binding(
						get: { model.mode },
						set: { model.setMode($0) }
					)
				) {
					Text(NSLocalizedString("Off", comment: "Text replacement mode: off"))
						.tag(TextReplacementMode.off)
					Text(NSLocalizedString("Per Work", comment: "Text replacement mode: per work"))
						.tag(TextReplacementMode.perWork)
					Text(NSLocalizedString("All Works", comment: "Text replacement mode: all works"))
						.tag(TextReplacementMode.allWorks)
				}
				.pickerStyle(.segmented)
			}

			Section(NSLocalizedString("Reader-Insert Names", comment: "Text replacement section: reader-insert names")) {
				ForEach(model.readerInsertRules) { rule in
					TextReplacementRuleRow(rule: rule) {
						editorState = RuleEditorState(target: .readerInsert, rule: rule)
					}
				}
				.onDelete { offsets in
					model.deleteReaderInsertRules(at: offsets)
				}

				Button {
					editorState = RuleEditorState(target: .readerInsert, rule: nil)
				} label: {
					Label(
						NSLocalizedString("Add Rule", comment: "Text replacement: add rule"),
						systemImage: "plus.circle"
					)
				}
			}

			Section(NSLocalizedString("Quotes", comment: "Text replacement section: quotes")) {
				Picker(
					NSLocalizedString("Quotes", comment: "Text replacement quote style picker"),
					selection: Binding(
						get: { model.quoteStyle },
						set: { model.setQuoteStyle($0) }
					)
				) {
					Text(NSLocalizedString("Original", comment: "Quote style: original"))
						.tag(TextReplacementQuoteStyle.original)
					Text(NSLocalizedString("\u{201C}Double\u{201D}", comment: "Quote style: double"))
						.tag(TextReplacementQuoteStyle.double)
					Text(NSLocalizedString("\u{2018}Single\u{2019}", comment: "Quote style: single"))
						.tag(TextReplacementQuoteStyle.single)
				}
				.pickerStyle(.segmented)
			}

			Section(NSLocalizedString("Custom Rules", comment: "Text replacement section: custom rules")) {
				ForEach(model.customRules) { rule in
					TextReplacementRuleRow(rule: rule) {
						editorState = RuleEditorState(target: .custom, rule: rule)
					}
				}
				.onDelete { offsets in
					model.deleteCustomRules(at: offsets)
				}

				Button {
					editorState = RuleEditorState(target: .custom, rule: nil)
				} label: {
					Label(
						NSLocalizedString("Add Rule", comment: "Text replacement: add rule"),
						systemImage: "plus.circle"
					)
				}
			}

			Section {
				NavigationLink {
					TextReplacementWorkOverridesListView()
				} label: {
					HStack {
						Text(NSLocalizedString("Work Overrides", comment: "Text replacement: work overrides row"))
						Spacer()
						Text("\(model.overriddenCount)")
							.foregroundStyle(.secondary)
					}
				}
			}
		}
		.navigationTitle(NSLocalizedString("Text Replacement", comment: "Text replacement settings title"))
		.navigationBarTitleDisplayMode(.inline)
		.sheet(item: $editorState) { state in
			TextReplacementRuleEditorSheet(
				existingRule: state.rule,
				onSave: { input, output, _ in
					switch state.target {
					case .readerInsert:
						model.saveReaderInsertRule(existingID: state.rule?.id, input: input, output: output)
					case .custom:
						model.saveCustomRule(existingID: state.rule?.id, input: input, output: output)
					}
				},
				onDelete: state.rule.map { rule in
					{
						switch state.target {
						case .readerInsert:
							model.deleteReaderInsertRule(id: rule.id)
						case .custom:
							model.deleteCustomRule(id: rule.id)
						}
					}
				}
			)
		}
	}
}
