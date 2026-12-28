//
//  HistoryPrivacySettingsView.swift
//  NetNewsWire-iOS
//

import SwiftUI
import ArticlesDatabase
import Account

struct HistoryPrivacySettingsView: View {
	var onDidClear: (() -> Void)?

	@AppStorage(ActivityEventsTable.recordActivityKey) private var recordActivity = true
	@AppStorage(ActivityEventsTable.recordSearchKey) private var recordSearch = true
	@State private var showingClearSearchesAlert = false
	@State private var showingClearOlderAlert = false
	@State private var showingClearAllAlert = false

	var body: some View {
		Form {
			Group {
				Section("Recording") {
					Toggle("Record Activity History", isOn: $recordActivity)
					Toggle("Record Search History", isOn: $recordSearch)
						.disabled(!recordActivity)
				}

				Section("Clear History") {
					Button("Clear Search History") {
						showingClearSearchesAlert = true
					}
					Button("Clear History Older Than 90 Days") {
						showingClearOlderAlert = true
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
		.alert("Clear Search History?", isPresented: $showingClearSearchesAlert) {
			Button("Cancel", role: .cancel) {}
			Button("Clear", role: .destructive) {
				AccountManager.shared.defaultAccount.activityHistory.clearSearchHistory()
				onDidClear?()
			}
		}
		.alert("Clear History Older Than 90 Days?", isPresented: $showingClearOlderAlert) {
			Button("Cancel", role: .cancel) {}
			Button("Clear", role: .destructive) {
				let cutoff = Calendar.current.date(byAdding: .day, value: -90, to: Date()) ?? Date()
				AccountManager.shared.defaultAccount.activityHistory.clearActivityEventsOlderThan(cutoff)
				onDidClear?()
			}
		}
		.alert("Clear All Activity History?", isPresented: $showingClearAllAlert) {
			Button("Cancel", role: .cancel) {}
			Button("Clear All", role: .destructive) {
				AccountManager.shared.defaultAccount.activityHistory.clearAllActivityEvents()
				onDidClear?()
			}
		} message: {
			Text("This will permanently remove all recorded reading sessions, status changes, annotations, shelf changes, searches, and imports.")
		}
	}
}
