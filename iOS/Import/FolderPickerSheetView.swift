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
	@Environment(\.surfacePaletteObserver) private var surfaceObserver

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
				Group {
					SettingsSelectionRow(
						title: account.nameForDisplay,
						isSelected: selectedContainer is Account,
						tint: surfaceObserver?.accentColor ?? .accentColor
					) {
						selectedContainer = account
						dismiss()
					} leading: {
						Image(systemName: "tray")
							.foregroundStyle(.secondary)
					}

					ForEach(flattenedFolderRows(), id: \.folder.folderID) { row in
						SettingsSelectionRow(
							title: row.folder.nameForDisplay,
							isSelected: (selectedContainer as? Folder) === row.folder,
							tint: surfaceObserver?.accentColor ?? .accentColor
						) {
							selectedContainer = row.folder
							dismiss()
						} leading: {
							Group {
								if let iconImage = row.folder.smallIcon?.image {
									Image(uiImage: iconImage)
										.resizable()
										.scaledToFit()
										.frame(width: 20, height: 20)
								} else {
									Image(systemName: "folder")
										.foregroundStyle(.secondary)
								}
							}
							.padding(.leading, CGFloat(max(0, row.depth - 1)) * 20)
						}
					}
				}
				.surfacePaletteRowBackground()
			}
			.surfacePaletteListBackground()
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
		.surfacePaletteModalSheet()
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
