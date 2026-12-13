//
//  HistoryPrivacySettingsView.swift
//  NetNewsWire-iOS
//

import SwiftUI
import ArticlesDatabase
import Account

struct HistoryPrivacySettingsView: View {
	var onOpenWork: ((String) -> Void)?
	var onOpenAnnotation: ((String, String) -> Void)?
	var onRunSearch: ((String, String?) -> Void)?

	@AppStorage(ActivityEventsTable.recordActivityKey) private var recordActivity = true
	@AppStorage(ActivityEventsTable.recordSearchKey) private var recordSearch = true
	@State private var showingClearAllAlert = false

	var body: some View {
		Form {
			Group {
				Section {
					NavigationLink("View Activity History") {
						ActivityHistoryView(
							onOpenWork: onOpenWork,
							onOpenAnnotation: onOpenAnnotation,
							onRunSearch: onRunSearch
						)
					}
				}

				Section("Recording") {
					Toggle("Record Activity History", isOn: $recordActivity)
					Toggle("Record Search History", isOn: $recordSearch)
						.disabled(!recordActivity)
				}

				Section("Clear History") {
					Button("Clear Search History") {
						AccountManager.shared.defaultAccount.clearSearchHistory()
					}
					Button("Clear History Older Than 90 Days") {
						let cutoff = Calendar.current.date(byAdding: .day, value: -90, to: Date()) ?? Date()
						AccountManager.shared.defaultAccount.clearActivityEventsOlderThan(cutoff)
					}
					Button("Clear All Activity History", role: .destructive) {
						showingClearAllAlert = true
					}
				}
			}
			.surfacePaletteRowBackground()
		}
		.surfacePaletteListBackground()
		.surfacePaletteNavigationBar()
		.navigationTitle("History & Privacy")
		.navigationBarTitleDisplayMode(.inline)
		.alert("Clear All Activity History?", isPresented: $showingClearAllAlert) {
			Button("Cancel", role: .cancel) {}
			Button("Clear All", role: .destructive) {
				AccountManager.shared.defaultAccount.clearAllActivityEvents()
			}
		} message: {
			Text("This will permanently remove all recorded reading sessions, status changes, annotations, shelf changes, searches, and imports.")
		}
	}
}
