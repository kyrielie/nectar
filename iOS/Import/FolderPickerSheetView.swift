//
//  FolderPickerSheetView.swift
//  Nectar
//

import SwiftUI
import Account

struct FolderPickerSheetView: View {

	let account: Account
	let maxSelectableDepth: Int
	@Binding var selectedContainer: Container?
	@Environment(\.dismiss) private var dismiss

	@State private var isShowingNewFolderPrompt = false
	@State private var newFolderName = ""

	init(account: Account, maxSelectableDepth: Int = 3, selectedContainer: Binding<Container?>) {
		self.account = account
		self.maxSelectableDepth = maxSelectableDepth
		self._selectedContainer = selectedContainer
	}

	var body: some View {
		NavigationStack {
			List {
				Button {
					selectedContainer = account
					dismiss()
				} label: {
					HStack {
						Label(account.nameForDisplay, systemImage: "tray")
						Spacer()
						if selectedContainer is Account {
							Image(systemName: "checkmark")
								.foregroundStyle(.tint)
						}
					}
				}
				.foregroundStyle(.primary)

				ForEach(flattenedFolderRows(), id: \.folder.folderID) { row in
					Button {
						selectedContainer = row.folder
						dismiss()
					} label: {
						HStack {
							HStack(spacing: 8) {
								if let iconImage = row.folder.smallIcon?.image {
									Image(uiImage: iconImage)
										.resizable()
										.scaledToFit()
										.frame(width: 20, height: 20)
								} else {
									Image(systemName: "folder")
								}
								Text(row.folder.nameForDisplay)
							}
							.padding(.leading, CGFloat(max(0, row.depth - 1)) * 20)

							Spacer()

							if let selectedFolder = selectedContainer as? Folder, selectedFolder === row.folder {
								Image(systemName: "checkmark")
									.foregroundStyle(.tint)
							}
						}
					}
					.foregroundStyle(.primary)
				}
			}
			.navigationTitle("Choose Folder")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel") {
						dismiss()
					}
				}
				ToolbarItem(placement: .primaryAction) {
					Button {
						newFolderName = ""
						isShowingNewFolderPrompt = true
					} label: {
						Label("New Folder", systemImage: "folder.badge.plus")
					}
				}
			}
			.alert("New Folder", isPresented: $isShowingNewFolderPrompt) {
				TextField("Folder Name", text: $newFolderName)
				Button("Cancel", role: .cancel) {}
				Button("Create") {
					let trimmed = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
					guard !trimmed.isEmpty else { return }
					Task {
						if let created = try? await account.addFolder(trimmed, in: account) {
							selectedContainer = created
							dismiss()
						}
					}
				}
			}
		}
	}

	private struct FolderRow {
		let folder: Folder
		let depth: Int
	}

	private func flattenedFolderRows() -> [FolderRow] {
		var rows: [FolderRow] = []
		func walk(folders: [Folder], depth: Int) {
			guard depth <= maxSelectableDepth else { return }
			let sorted = folders.sorted {
				$0.nameForDisplay.localizedStandardCompare($1.nameForDisplay) == .orderedAscending
			}
			for folder in sorted {
				rows.append(FolderRow(folder: folder, depth: depth))
				if let children = folder.folders {
					walk(folders: Array(children), depth: depth + 1)
				}
			}
		}
		if let rootFolders = account.folders {
			walk(folders: Array(rootFolders), depth: 1)
		}
		return rows
	}
}
