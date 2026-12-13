//
//  AutomaticBackupSettingsView.swift
//  NetNewsWire-iOS
//

import SwiftUI
import UniformTypeIdentifiers
import BackupRestore

struct AutomaticBackupSettingsView: View {
	@State private var isEnabled = AutomaticBackupManager.shared.isEnabled
	@State private var folderName = AutomaticBackupManager.shared.folderDisplayName
	@State private var schedule = AutomaticBackupManager.shared.schedule
	@State private var retention = AutomaticBackupManager.shared.retentionMode
	@State private var includeSettings = AutomaticBackupManager.shared.includeSettings
	@State private var lastBackupDate = AutomaticBackupManager.shared.lastBackupDate
	@State private var lastBackupSize = AutomaticBackupManager.shared.lastBackupSize
	@State private var lastFailureReason = AutomaticBackupManager.shared.lastFailureReason
	@State private var showingFolderPicker = false
	@State private var isRunningNow = false

	var body: some View {
		Form {
			Group {
			Section {
				Toggle("Enable Automatic Backups", isOn: $isEnabled)
					.onChange(of: isEnabled) { newValue in
						AutomaticBackupManager.shared.isEnabled = newValue
						if newValue {
							AutomaticBackupManager.shared.scheduleBackgroundTaskIfNeeded()
						}
					}

				Button {
					showingFolderPicker = true
				} label: {
					HStack {
						Text("Destination Folder")
						Spacer()
						Text(folderName ?? "Choose Folder…")
							.foregroundStyle(.secondary)
					}
				}

				if folderName != nil {
					Button("Disconnect Folder", role: .destructive) {
						AutomaticBackupManager.shared.clearFolderURL()
						folderName = nil
						isEnabled = false
						lastFailureReason = nil
					}
				}
			}

			Section("Schedule & Retention") {
				Picker("Schedule", selection: $schedule) {
					ForEach(AutomaticBackupSchedule.allCases, id: \.self) { item in
						Text(item.displayName).tag(item)
					}
				}
				.onChange(of: schedule) { newValue in
					AutomaticBackupManager.shared.schedule = newValue
					AutomaticBackupManager.shared.scheduleBackgroundTaskIfNeeded()
				}

				Picker("Retention", selection: $retention) {
					ForEach(AutomaticBackupRetentionMode.allCases, id: \.self) { item in
						Text(item.displayName).tag(item)
					}
				}
				.onChange(of: retention) { newValue in
					AutomaticBackupManager.shared.retentionMode = newValue
				}

				Toggle("Include App Settings", isOn: $includeSettings)
					.onChange(of: includeSettings) { newValue in
						AutomaticBackupManager.shared.includeSettings = newValue
					}
			}

			Section {
				Button {
					isRunningNow = true
					Task {
						await AutomaticBackupManager.shared.performBackup()
						lastBackupDate = AutomaticBackupManager.shared.lastBackupDate
						lastBackupSize = AutomaticBackupManager.shared.lastBackupSize
						lastFailureReason = AutomaticBackupManager.shared.lastFailureReason
						isRunningNow = false
					}
				} label: {
					HStack {
						Text("Back Up Now")
						if isRunningNow {
							Spacer()
							ProgressView()
						}
					}
				}
				.disabled(folderName == nil || isRunningNow)
			} footer: {
				VStack(alignment: .leading, spacing: 4) {
					if let lastBackupDate {
						let sizeText = ByteCountFormatter.string(fromByteCount: lastBackupSize, countStyle: .file)
						Text("Last backup: \(lastBackupDate.formatted(date: .abbreviated, time: .shortened)) (\(sizeText))")
					} else {
						Text("No automatic backup has completed yet.")
					}
					if let lastFailureReason {
						Text("Last error: \(lastFailureReason)")
							.foregroundStyle(.red)
					}
				}
			}
			}
			.surfacePaletteRowBackground()
		}
		.surfacePaletteListBackground()
		.surfacePaletteNavigationBar()
		.navigationTitle("Automatic Backups")
		.navigationBarTitleDisplayMode(.inline)
		.sheet(isPresented: $showingFolderPicker) {
			FolderPickerView { url in
				do {
					try AutomaticBackupManager.shared.saveFolderURL(url)
					folderName = AutomaticBackupManager.shared.folderDisplayName
					lastFailureReason = nil
				} catch {
					AutomaticBackupManager.shared.lastFailureReason = error.localizedDescription
					lastFailureReason = error.localizedDescription
				}
			}
		}
	}
}

private struct FolderPickerView: UIViewControllerRepresentable {
	let onPick: (URL) -> Void

	func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
		let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
		picker.allowsMultipleSelection = false
		picker.delegate = context.coordinator
		return picker
	}

	func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

	func makeCoordinator() -> Coordinator {
		Coordinator(onPick: onPick)
	}

	final class Coordinator: NSObject, UIDocumentPickerDelegate {
		let onPick: (URL) -> Void

		init(onPick: @escaping (URL) -> Void) {
			self.onPick = onPick
		}

		func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
			if let url = urls.first {
				onPick(url)
			}
		}
	}
}
