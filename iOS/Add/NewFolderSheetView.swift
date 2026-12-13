//
//  NewFolderSheetView.swift
//  Nectar
//

import SwiftUI
import Account
import ErrorLog

struct NewFolderSheetView: View {

	@Environment(\.dismiss) private var dismiss
	@FocusState private var isNameFocused: Bool

	@State private var name: String = ""
	@State private var selectedAccount: Account
	@State private var parentContainer: Container?
	@State private var customIcon: CustomIcon?
	@State private var isShowingParentPicker = false
	@State private var isShowingIconPicker = false
	@State private var isCreating = false
	@State private var errorMessage: String?

	private let accounts = AccountManager.shared.sortedActiveAccounts

	init(initialAccount: Account) {
		_selectedAccount = State(initialValue: initialAccount)
		_parentContainer = State(initialValue: initialAccount)
	}

	var body: some View {
		NavigationStack {
			Form {
				Section {
					TextField("Folder Name", text: $name)
						.focused($isNameFocused)
				}
				.surfacePaletteRowBackground()

				Section {
					Button {
						isShowingIconPicker = true
					} label: {
						HStack {
							Text("Icon")
								.foregroundStyle(.primary)
							Spacer()
							if let customIcon, let image = CustomIconRenderer.iconImage(for: customIcon)?.image {
								Image(uiImage: image)
									.resizable()
									.scaledToFit()
									.frame(width: 24, height: 24)
							} else {
								Text("Auto")
									.foregroundStyle(.secondary)
							}
						}
					}

					Button {
						isShowingParentPicker = true
					} label: {
						HStack {
							Text("Location")
								.foregroundStyle(.primary)
							Spacer()
							Text((parentContainer as? Folder)?.nameForDisplay ?? selectedAccount.nameForDisplay)
								.foregroundStyle(.secondary)
						}
					}
				}
				.surfacePaletteRowBackground()

				if accounts.count > 1 {
					Section("Account") {
						Picker("Account", selection: $selectedAccount) {
							ForEach(accounts, id: \.accountID) { account in
								Text(account.nameForDisplay).tag(account)
							}
						}
						.onChange(of: selectedAccount) { newValue in
							parentContainer = newValue
						}
					}
					.surfacePaletteRowBackground()
				}
			}
			.surfacePaletteListBackground()
			.surfacePaletteNavigationBar()
			.navigationTitle("New Folder")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel") {
						dismiss()
					}
				}
				ToolbarItem(placement: .confirmationAction) {
					Button("Create") {
						createFolder()
					}
					.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isCreating)
				}
			}
			.onAppear {
				isNameFocused = true
			}
			.sheet(isPresented: $isShowingParentPicker) {
				FolderPickerSheetView(
					account: selectedAccount,
					maxSelectableDepth: 2,
					selectedContainer: $parentContainer
				)
			}
			.sheet(isPresented: $isShowingIconPicker) {
				ShelfIconPickerView(selectedIcon: $customIcon, supportsAO3Mark: false)
			}
			.alert("Could Not Create Folder", isPresented: Binding(
				get: { errorMessage != nil },
				set: { if !$0 { errorMessage = nil } }
			)) {
				Button("OK", role: .cancel) { errorMessage = nil }
			} message: {
				Text(errorMessage ?? "")
			}
		}
	}

	private func createFolder() {
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return }
		isCreating = true
		Task {
			defer { isCreating = false }
			let parent = parentContainer ?? selectedAccount
			do {
				let folder = try await selectedAccount.addFolder(trimmed, in: parent)
				if let customIcon {
					AppDefaults.shared.setCustomIcon(customIcon, for: folder)
				}
				dismiss()
			} catch {
				ErrorLogNotification.post(sourceName: "Library", sourceID: .app, operation: "Creating folder", error: error)
				errorMessage = error.localizedDescription
			}
		}
	}
}
