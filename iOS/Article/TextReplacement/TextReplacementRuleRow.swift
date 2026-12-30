//
//  TextReplacementRuleRow.swift
//  Nectar
//

import SwiftUI
import AnnotationsKit

/// Read-only list row displaying a clear `Find -> Replace` mapping.
struct TextReplacementRuleRow: View {
	let rule: TextReplacementRule
	let onTap: () -> Void

	var body: some View {
		Button(action: onTap) {
			HStack(spacing: 8) {
				Text(rule.input.isEmpty ? NSLocalizedString("Empty", comment: "Text replacement rule: empty input") : rule.input)
					.foregroundStyle(.primary)
					.lineLimit(1)
					.truncationMode(.tail)

				Image(systemName: "arrow.right")
					.font(.caption)
					.foregroundStyle(.tertiary)

				Text(rule.output.isEmpty ? NSLocalizedString("Not set", comment: "Text replacement rule: empty replacement") : rule.output)
					.foregroundStyle(rule.output.isEmpty ? Color.secondary : Color.accentColor)
					.lineLimit(1)
					.truncationMode(.tail)

				Spacer(minLength: 4)

				Image(systemName: "chevron.right")
					.font(.caption.weight(.semibold))
					.foregroundStyle(.tertiary)
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
	}
}

/// Target scope when creating a new rule from selected reader text.
enum TextReplacementRuleScope: String, CaseIterable, Hashable {
	case thisWork
	case globalCustom

	var title: String {
		switch self {
		case .thisWork:
			return NSLocalizedString("This Work", comment: "Text replacement scope: current work")
		case .globalCustom:
			return NSLocalizedString("Global Custom", comment: "Text replacement scope: global custom rules")
		}
	}
}

/// Modal editor sheet with explicit Cancel and Save actions for adding or
/// editing a find/replace rule.
struct TextReplacementRuleEditorSheet: View {
	let existingRule: TextReplacementRule?
	let showScopePicker: Bool
	let onSave: (_ input: String, _ output: String, _ scope: TextReplacementRuleScope) -> Void
	let onDelete: (() -> Void)?

	@Environment(\.dismiss) private var dismiss
	@State private var inputText: String
	@State private var outputText: String
	@State private var scope: TextReplacementRuleScope

	init(
		existingRule: TextReplacementRule? = nil,
		initialInput: String = "",
		initialOutput: String = "",
		showScopePicker: Bool = false,
		initialScope: TextReplacementRuleScope = .thisWork,
		onSave: @escaping (_ input: String, _ output: String, _ scope: TextReplacementRuleScope) -> Void,
		onDelete: (() -> Void)? = nil
	) {
		self.existingRule = existingRule
		self.showScopePicker = showScopePicker
		self.onSave = onSave
		self.onDelete = onDelete
		_inputText = State(initialValue: existingRule?.input ?? initialInput)
		_outputText = State(initialValue: existingRule?.output ?? initialOutput)
		_scope = State(initialValue: initialScope)
	}

	private var canSave: Bool {
		!inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
	}

	var body: some View {
		NavigationStack {
			Form {
				Section(NSLocalizedString("Find", comment: "Text replacement editor: find section header")) {
					TextField(
						NSLocalizedString("e.g. (Y/N), Y/N", comment: "Text replacement editor: find placeholder"),
						text: $inputText
					)
					.autocorrectionDisabled()
					.textInputAutocapitalization(.never)
				}

				Section(NSLocalizedString("Replace With", comment: "Text replacement editor: replace section header")) {
					TextField(
						NSLocalizedString("Replacement text", comment: "Text replacement editor: replace placeholder"),
						text: $outputText
					)
					.autocorrectionDisabled()
				}

				if showScopePicker {
					Section(NSLocalizedString("Scope", comment: "Text replacement editor: scope section header")) {
						Picker(NSLocalizedString("Scope", comment: "Text replacement editor: scope picker"), selection: $scope) {
							ForEach(TextReplacementRuleScope.allCases, id: \.self) { option in
								Text(option.title).tag(option)
							}
						}
						.pickerStyle(.segmented)
					}
				}

				if existingRule != nil, let onDelete {
					Section {
						Button(role: .destructive) {
							onDelete()
							dismiss()
						} label: {
							HStack {
								Spacer()
								Text(NSLocalizedString("Delete Rule", comment: "Text replacement editor: delete button"))
								Spacer()
							}
						}
					}
				}
			}
			.navigationTitle(
				existingRule == nil
					? NSLocalizedString("Add Rule", comment: "Text replacement editor: add title")
					: NSLocalizedString("Edit Rule", comment: "Text replacement editor: edit title")
			)
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(NSLocalizedString("Cancel", comment: "Cancel")) {
						dismiss()
					}
				}
				ToolbarItem(placement: .confirmationAction) {
					Button(NSLocalizedString("Save", comment: "Save")) {
						onSave(inputText.trimmingCharacters(in: .whitespacesAndNewlines), outputText, scope)
						dismiss()
					}
					.disabled(!canSave)
				}
			}
		}
		.presentationDetents([.medium, .large])
		.presentationDragIndicator(.visible)
	}
}
