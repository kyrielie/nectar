//
//  TextReplacementWorkOverridesListView.swift
//  Nectar
//

import SwiftUI
import AnnotationsKit

@MainActor
final class TextReplacementWorkOverridesListModel: ObservableObject {
	struct RowItem: Identifiable {
		let bookKey: String
		let title: String
		let badge: String
		var id: String { bookKey }
	}

	@Published var rows: [RowItem] = []

	private let observerBag = ObserverBag()

	init() {
		reload()
		observerBag.observeOnMain(name: .textReplacementSettingsDidChange) { [weak self] _ in
			self?.reload()
		}
	}

	func reload() {
		let defaults = AppDefaults.shared
		let mode = defaults.textReplacementMode
		let override = defaults.textReplacementPerWorkOverride
		let disabledKeys = defaults.textReplacementDisabledBookKeys
		let enabledKeys = defaults.textReplacementEnabledBookKeys

		rows = defaults.textReplacementOverriddenBookKeys.map { bookKey in
			let title = override.title(forBookKey: bookKey) ?? bookKey
			let ruleCount = override.table(forBookKey: bookKey)?.rules.count ?? 0
			var parts: [String] = []
			if mode == .allWorks && disabledKeys.contains(bookKey) {
				parts.append(NSLocalizedString("Off", comment: "Work override badge: off"))
			} else if mode == .perWork && enabledKeys.contains(bookKey) {
				parts.append(NSLocalizedString("On", comment: "Work override badge: on"))
			}
			if ruleCount > 0 {
				let ruleLabel = ruleCount == 1
					? NSLocalizedString("1 rule", comment: "Work override badge: 1 rule")
					: String(format: NSLocalizedString("%d rules", comment: "Work override badge: N rules"), ruleCount)
				parts.append(ruleLabel)
			}
			return RowItem(bookKey: bookKey, title: title, badge: parts.joined(separator: " · "))
		}
	}

	func reset(at offsets: IndexSet) {
		for index in offsets {
			let bookKey = rows[index].bookKey
			AppDefaults.shared.resetTextReplacementOverride(forBookKey: bookKey)
		}
	}
}

/// Lists all works with active-mode overrides or custom per-work rules.
struct TextReplacementWorkOverridesListView: View {
	@StateObject private var model = TextReplacementWorkOverridesListModel()

	var body: some View {
		List {
			if model.rows.isEmpty {
				Text(NSLocalizedString("No work overrides", comment: "Work overrides list: empty state"))
					.foregroundStyle(.secondary)
			} else {
				ForEach(model.rows) { row in
					NavigationLink {
						TextReplacementPerWorkOverrideView(bookKey: row.bookKey, workTitle: row.title)
					} label: {
						HStack {
							Text(row.title)
								.lineLimit(1)
								.truncationMode(.tail)
							Spacer(minLength: 8)
							if !row.badge.isEmpty {
								Text(row.badge)
									.font(.footnote)
									.foregroundStyle(.secondary)
							}
						}
					}
				}
				.onDelete { offsets in
					model.reset(at: offsets)
				}
			}
		}
		.navigationTitle(NSLocalizedString("Work Overrides", comment: "Work overrides list title"))
		.navigationBarTitleDisplayMode(.inline)
	}
}
