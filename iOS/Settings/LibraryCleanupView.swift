//
//  LibraryCleanupView.swift
//  Nectar
//

import SwiftUI
import ArticlesDatabase

/// Read-only audit for cross-shelf works, anthologies, and unfetchable works
/// in the local library.
struct LibraryCleanupView: View {

	@StateObject private var viewModel = LibraryCleanupViewModel()

	var body: some View {
		List {
			if viewModel.isLoading && viewModel.isEmpty {
				Section {
					HStack {
						Spacer()
						ProgressView()
						Spacer()
					}
				}
			} else if viewModel.isEmpty {
				Section {
					VStack(alignment: .leading, spacing: 6) {
						Text("Library looks clean")
							.font(.headline)
						Text("No cross-shelf works, anthologies or unfetchable works were found.")
							.font(.subheadline)
							.foregroundStyle(.secondary)
					}
					.padding(.vertical, 6)
				}
			} else {
				crossShelfSummarySection
				anthologiesSection
				unfetchableWorksSection
			}
		}
		.navigationTitle(Text("Library Cleanup", comment: "Library Cleanup"))
		.navigationBarTitleDisplayMode(.inline)
		.task {
			await viewModel.reload()
		}
		.refreshable {
			await viewModel.reload()
		}
	}

	@ViewBuilder
	private var crossShelfSummarySection: some View {
		if viewModel.crossShelfBookKeyCount > 0 {
			Section {
				HStack {
					Text("Works on multiple shelves")
					Spacer()
					Text("\(viewModel.crossShelfBookKeyCount)")
						.foregroundStyle(.secondary)
				}
			} header: {
				Text("Cross-Shelf Works")
			} footer: {
				Text("Informational only. Keeping the same work on different shelves is intentional for separate collections.")
			}
		}
	}

	@ViewBuilder
	private var anthologiesSection: some View {
		if !viewModel.anthologyItems.isEmpty {
			Section {
				ForEach(viewModel.anthologyItems) { item in
					VStack(alignment: .leading, spacing: 2) {
						Text(item.title)
							.font(.subheadline)
							.lineLimit(1)
						Text(item.shelfName)
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}
			} header: {
				Text("Anthologies (\(viewModel.anthologyItems.count))")
			} footer: {
				Text("Series anthologies combine multiple works into one entry and are not updated per work automatically.")
			}
		}
	}

	@ViewBuilder
	private var unfetchableWorksSection: some View {
		if !viewModel.unfetchableItems.isEmpty {
			Section {
				ForEach(viewModel.unfetchableItems) { item in
					VStack(alignment: .leading, spacing: 2) {
						Text(item.title)
							.font(.subheadline)
							.lineLimit(1)
						Text(item.shelfName)
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}
			} header: {
				Text("Unfetchable Works (\(viewModel.unfetchableItems.count))")
			} footer: {
				Text("Items without an AO3 work ID cannot be checked on AO3. Works imported from Ambrosia may still have their local EPUB copy intact.")
			}
		}
	}
}
