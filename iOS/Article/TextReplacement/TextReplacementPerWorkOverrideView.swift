//
//  TextReplacementPerWorkOverrideView.swift
//  Nectar
//

import SwiftUI
import AnnotationsKit

/// Detail screen for a single work's per-work override (pushed from
/// `TextReplacementWorkOverridesListView`).
struct TextReplacementPerWorkOverrideView: View {
	@StateObject private var model: TextReplacementWorkSheetModel
	@State private var editorState: RuleEditorState?

	private struct RuleEditorState: Identifiable {
		let id = UUID()
		let rule: TextReplacementRule?
	}

	init(bookKey: String, workTitle: String?) {
		_model = StateObject(wrappedValue: TextReplacementWorkSheetModel(bookKey: bookKey, workTitle: workTitle))
	}

	var body: some View {
		Form {
			Section {
				Toggle(
					NSLocalizedString("Enabled", comment: "Text replacement per-work detail: enabled toggle"),
					isOn: Binding(
						get: { model.isWorkEnabled },
						set: { model.setWorkEnabled($0) }
					)
				)
				.disabled(!model.canToggleWork)
			}

			Section(NSLocalizedString("Rules", comment: "Text replacement per-work detail: rules section")) {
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
		}
		.navigationTitle(model.workTitle ?? model.bookKey)
		.navigationBarTitleDisplayMode(.inline)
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
}
