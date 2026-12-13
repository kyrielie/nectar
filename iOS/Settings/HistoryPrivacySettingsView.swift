//
//  HistoryPrivacySettingsView.swift
//  NetNewsWire-iOS
//

import SwiftUI
import ArticlesDatabase
import Account

struct HistoryPrivacySettingsView: View {
	@AppStorage(ActivityEventsTable.recordActivityKey) private var recordActivity = true
	@AppStorage(ActivityEventsTable.recordSearchKey) private var recordSearch = true
	@State private var showingClearAllAlert = false

	var body: some View {
		Form {
			Section {
				NavigationLink("View Activity History") {
					ActivityHistoryView()
				}
			}

			Section("Recording") {
				Toggle("Record Activity History", isOn: $recordActivity)
				Toggle("Record Search History", isOn: $recordSearch)
					.disabled(!recordActivity)
			}

			Section("Clear History") {
				Button("Clear Search History") {
					runClear { db in
						ActivityEventsTable.clearSearchHistory(in: db)
					}
				}
				Button("Clear History Older Than 90 Days") {
					let cutoff = Calendar.current.date(byAdding: .day, value: -90, to: Date()) ?? Date()
					runClear { db in
						ActivityEventsTable.clearEventsOlderThan(cutoff, in: db)
					}
				}
				Button("Clear All Activity History", role: .destructive) {
					showingClearAllAlert = true
				}
			}
		}
		.navigationTitle("History & Privacy")
		.alert("Clear All Activity History?", isPresented: $showingClearAllAlert) {
			Button("Cancel", role: .cancel) {}
			Button("Clear All", role: .destructive) {
				runClear { db in
					ActivityEventsTable.clearAllEvents(in: db)
				}
			}
		} message: {
			Text("This will permanently remove all recorded reading sessions, status changes, annotations, shelf changes, searches, and imports.")
		}
	}

	private func runClear(_ work: @escaping @Sendable (FMDatabase) -> Void) {
		guard let account = AccountManager.shared.defaultAccount else { return }
		Task.detached(priority: .utility) {
			account.database.runInTransaction { result in
				if case .success(let db) = result {
					work(db)
				}
			}
		}
	}
}
