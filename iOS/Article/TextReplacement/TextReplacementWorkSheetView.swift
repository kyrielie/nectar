//
//  TextReplacementWorkSheetView.swift
//  Nectar
//

import SwiftUI
import AnnotationsKit

@MainActor
final class TextReplacementWorkSheetModel: ObservableObject {
	let bookKey: String
	let workTitle: String?

	@Published var mode: TextReplacementMode
	@Published var isWorkEnabled: Bool
	@Published var rules: [TextReplacementRule]

	private let observerBag = ObserverBag()

	init(bookKey: String, workTitle: String?) {
		self.bookKey = bookKey
		self.workTitle = workTitle
		let defaults = AppDefaults.shared
		self.mode = defaults.textReplacementMode
		self.isWorkEnabled = defaults.effectiveTextReplacementEnabled(forBookKey: bookKey)
		self.rules = defaults.textReplacementPerWorkOverride.table(forBookKey: bookKey)?.rules ?? []

		observerBag.observeOnMain(name: .textReplacementSettingsDidChange) { [weak self] _ in
			self?.reload()
		}
	}

	var canToggleWork: Bool {
		mode != .off
	}

	var modeSummaryLabel: String {
		switch mode {
		case .off:
			return NSLocalizedString("Off", comment: "Text replacement mode: off")
		case .perWork:
			return NSLocalizedString("Per Work", comment: "Text replacement mode: per work")
		case .allWorks:
			return NSLocalizedString("All Works", comment: "Text replacement mode: all works")
		}
	}

	func reload() {
		let defaults = AppDefaults.shared
		mode = defaults.textReplacementMode
		isWorkEnabled = defaults.effectiveTextReplacementEnabled(forBookKey: bookKey)
		rules = defaults.textReplacementPerWorkOverride.table(forBookKey: bookKey)?.rules ?? []
	}

	func setWorkEnabled(_ enabled: Bool) {
		guard canToggleWork else { return }
		isWorkEnabled = enabled
		AppDefaults.shared.setTextReplacementEnabledForWork(enabled, bookKey: bookKey)
	}

	func saveRule(existingID: UUID?, input: String, output: String) {
		var updated = rules
		if let existingID, let idx = updated.firstIndex(where: { $0.id == existingID }) {
			updated[idx].input = input
			updated[idx].output = output
		} else {
			updated.append(TextReplacementRule(input: input, output: output))
			if canToggleWork && !isWorkEnabled {
				AppDefaults.shared.setTextReplacementEnabledForWork(true, bookKey: bookKey)
			}
		}
		persistRules(updated)
	}

	func deleteRules(at offsets: IndexSet) {
		var updated = rules
		updated.remove(atOffsets: offsets)
		persistRules(updated)
	}

	func deleteRule(id: UUID) {
		var updated = rules
		updated.removeAll { $0.id == id }
		persistRules(updated)
	}

	private func persistRules(_ updated: [TextReplacementRule]) {
		rules = updated
		var override = AppDefaults.shared.textReplacementPerWorkOverride
		override.setTable(TextReplacementRuleTable(rules: updated), forBookKey: bookKey, title: workTitle)
		AppDefaults.shared.textReplacementPerWorkOverride = override
	}
}

/// Per-work Text Replacement sheet presented from the reader toolbar,
/// overflow menu, or chapter-open summary banner.
struct TextReplacementWorkSheetView: View {
	@StateObject private var model: TextReplacementWorkSheetModel
	let onOpenGlobalSettings: () -> Void

	@Environment(\.dismiss) private var dismiss
	@State private var editorState: RuleEditorState?

	private struct RuleEditorState: Identifiable {
		let id = UUID()
		let rule: TextReplacementRule?
	}

	init(bookKey: String, workTitle: String?, onOpenGlobalSettings: @escaping () -> Void) {
		_model = StateObject(wrappedValue: TextReplacementWorkSheetModel(bookKey: bookKey, workTitle: workTitle))
		self.onOpenGlobalSettings = onOpenGlobalSettings
	}

	var body: some View {
		NavigationStack {
			Form {
				Section {
					Toggle(
						NSLocalizedString("Enabled", comment: "Text replacement per-work sheet: enabled toggle"),
						isOn: Binding(
							get: { model.isWorkEnabled },
							set: { model.setWorkEnabled($0) }
						)
					)
					.disabled(!model.canToggleWork)
				}

				Section(NSLocalizedString("Rules", comment: "Text replacement per-work sheet: rules section")) {
					ForEach(model.rules) { rule in
						TextReplacementRuleRow(rule: rule) {
							editorState = RuleEditorState(rule: rule)
						}
					}
					.onDelete { offsets in
						model.deleteRules(at: offsets)
					}

					Button {
						editorState = RuleEditorState(rule: nil)
					} label: {
						Label(
							NSLocalizedString("Add Rule", comment: "Text replacement: add rule"),
							systemImage: "plus.circle"
						)
					}
				}

				Section {
					Button {
						dismiss()
						onOpenGlobalSettings()
					} label: {
						HStack {
							Text(NSLocalizedString("Global Settings", comment: "Text replacement: open global settings"))
							Spacer()
							Text(model.modeSummaryLabel)
								.foregroundStyle(.secondary)
							Image(systemName: "chevron.right")
								.font(.caption.weight(.semibold))
								.foregroundStyle(.tertiary)
						}
					}
				}
			}
			.navigationTitle(NSLocalizedString("Text Replacement", comment: "Text replacement sheet title"))
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .confirmationAction) {
					Button(NSLocalizedString("Done", comment: "Done")) {
						dismiss()
					}
				}
			}
			.sheet(item: $editorState) { state in
				TextReplacementRuleEditorSheet(
					existingRule: state.rule,
					onSave: { input, output, _ in
						model.saveRule(existingID: state.rule?.id, input: input, output: output)
					},
					onDelete: state.rule.map { rule in
						{ model.deleteRule(id: rule.id) }
					}
				)
			}
		}
		.presentationDetents([.medium, .large])
		.presentationDragIndicator(.visible)
	}
}
