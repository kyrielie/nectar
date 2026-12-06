//
//  ManualShelfPickerSheet.swift
//  Nectar
//

import SwiftUI
import Articles
import Account

struct ManualShelfPickerSheet: View {

	enum Mode {
		case copy
		case move(from: Feed)
	}

	let article: Article
	let account: Account
	let mode: Mode
	@Environment(\.dismiss) private var dismiss

	@State private var isShowingNewShelfPrompt = false
	@State private var newShelfName = ""

	var body: some View {
		NavigationStack {
			List {
				ForEach(availableShelves, id: \.feedID) { shelf in
					shelfRow(for: shelf)
				}
			}
			.navigationTitle(titleText)
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel") {
						dismiss()
					}
				}
				ToolbarItem(placement: .primaryAction) {
					Button {
						newShelfName = ""
						isShowingNewShelfPrompt = true
					} label: {
						Label("New Shelf", systemImage: "plus")
					}
				}
			}
			.alert("New Manual Shelf", isPresented: $isShowingNewShelfPrompt) {
				TextField("Shelf Name", text: $newShelfName)
				Button("Cancel", role: .cancel) {}
				Button("Create") {
					createNewShelfAndPerformAction()
				}
			}
		}
	}

	private func shelfRow(for shelf: Feed) -> some View {
		Button {
			Task {
				await performAction(on: shelf)
				dismiss()
			}
		} label: {
			HStack {
				if let icon = CustomIconRenderer.defaultAutoIcon(for: shelf)?.image {
					Image(uiImage: icon)
						.resizable()
						.scaledToFit()
						.frame(width: 20, height: 20)
				}
				Text(shelf.nameForDisplay)
			}
		}
		.foregroundStyle(.primary)
	}

	private func createNewShelfAndPerformAction() {
		let trimmed = newShelfName.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return }
		account.createFeed(
			url: Account.makeManualImportShelfURL(),
			name: trimmed,
			container: account,
			validateFeed: false
		) { result in
			guard case .success(let shelf) = result else { return }
			Task { @MainActor in
				shelf.timelineSortField = .dateAdded
				shelf.timelineSortDirection = .orderedDescending
				await performAction(on: shelf)
				dismiss()
			}
		}
	}

	private var titleText: String {
		switch mode {
		case .copy:
			return "Add to Manual Shelf"
		case .move:
			return "Move to Shelf"
		}
	}

	private var availableShelves: [Feed] {
		switch mode {
		case .copy:
			return account.manualImportShelves
		case .move(let source):
			return account.manualImportShelves.filter { $0.feedID != source.feedID }
		}
	}

	private func performAction(on targetShelf: Feed) async {
		switch mode {
		case .copy:
			await account.addMembership(workID: article.articleID, toFeedID: targetShelf.feedID)
		case .move(let source):
			await account.moveMembership(workID: article.articleID, fromFeedID: source.feedID, toFeedID: targetShelf.feedID)
		}
	}
}
