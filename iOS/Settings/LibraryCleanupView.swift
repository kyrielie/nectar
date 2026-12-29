//
//  LibraryCleanupView.swift
//  Nectar
//

import SwiftUI
import ArticlesDatabase

/// Actionable audit for orphaned works, cross-shelf works, anthologies,
/// and unfetchable works in the local library. Never deletes work rows or stubs.
struct LibraryCleanupView: View {

	var onOpenOrphanedWorksShelf: (() -> Void)?

	@StateObject private var viewModel = LibraryCleanupViewModel()
	@State private var isConfirmingClearOrphans = false
	@State private var pendingClearItem: LibraryCleanupViewModel.WorkEntry?

	var body: some View {
		List {
			if let statusMessage = viewModel.statusMessage {
				Section {
					Text(statusMessage)
						.font(.footnote)
						.foregroundStyle(.secondary)
				}
				.surfacePaletteRowBackground()
			}

			if viewModel.isLoading && viewModel.isEmpty {
				Section {
					HStack {
						Spacer()
						ProgressView()
						Spacer()
					}
				}
				.surfacePaletteRowBackground()
			} else if viewModel.isEmpty {
				Section {
					VStack(alignment: .leading, spacing: 6) {
						Text("Library looks clean")
							.font(.headline)
						Text("No unshelved works, cross-shelf works, anthologies, or unfetchable works were found.")
							.font(.subheadline)
							.foregroundStyle(.secondary)
					}
					.padding(.vertical, 6)
				}
				.surfacePaletteRowBackground()
			} else {
				orphanedWorksSection
				libraryHealthSection
				crossShelfSummarySection
				anthologiesSection
				unfetchableWorksSection
			}
		}
		.surfacePaletteListBackground()
		.navigationTitle(Text("Library Cleanup", comment: "Library Cleanup"))
		.navigationBarTitleDisplayMode(.inline)
		.alert("Clear Stored Text for Unshelved Works?", isPresented: $isConfirmingClearOrphans) {
			Button("Clear Stored Text", role: .destructive) {
				Task {
					await viewModel.clearAllOrphanedStoredText()
				}
			}
			Button("Cancel", role: .cancel) {}
		} message: {
			Text("Clears stored HTML text from \(viewModel.orphanedWorkCount) unshelved work(s) (\(Int64(viewModel.orphanedStoredContentBytes).formatted(.byteCount(style: .file)))). Work entries, stubs, metadata, reading progress, stars, loves, and annotations are never deleted.")
		}
		.alert(
			"Clear Stored Text?",
			isPresented: Binding(
				get: { pendingClearItem != nil },
				set: { if !$0 { pendingClearItem = nil } }
			),
			presenting: pendingClearItem
		) { item in
			Button("Clear Stored Text", role: .destructive) {
				pendingClearItem = nil
				Task {
					await viewModel.clearStoredText(for: item)
				}
			}
			Button("Cancel", role: .cancel) {
				pendingClearItem = nil
			}
		} message: { item in
			Text("Clear stored text for \"\(item.title)\"? Metadata and reading state are kept.")
		}
		.task {
			await viewModel.reload()
		}
		.refreshable {
			await viewModel.reload()
		}
	}

	@ViewBuilder
	private var orphanedWorksSection: some View {
		if viewModel.orphanedWorkCount > 0 {
			Section {
				HStack {
					Text("Unshelved works")
					Spacer()
					Text("\(viewModel.orphanedWorkCount)")
						.foregroundStyle(.secondary)
						.monospacedDigit()
				}

				if viewModel.orphanedStoredContentBytes > 0 {
					HStack {
						Text("Stored text size")
						Spacer()
						Text(Int64(viewModel.orphanedStoredContentBytes).formatted(.byteCount(style: .file)))
							.foregroundStyle(.secondary)
							.monospacedDigit()
					}
				}

				if let onOpenOrphanedWorksShelf {
					Button {
						onOpenOrphanedWorksShelf()
					} label: {
						HStack {
							Text("Open Unshelved Works Shelf")
							Spacer()
							Image(systemName: "chevron.right")
								.font(.caption.weight(.semibold))
								.foregroundStyle(.tertiary)
						}
					}
				}

				if viewModel.orphanedStoredContentBytes > 0 {
					Button("Clear Stored Text for Unshelved Works", role: .destructive) {
						isConfirmingClearOrphans = true
					}
				}
			} header: {
				Text("Unshelved Works")
			} footer: {
				Text("Works not currently on any shelf (for example, after deleting a shelf or aging out of a feed). Works and stubs are never deleted; you can browse them in the Unshelved Works shelf or clear their stored text to save space.")
			}
			.surfacePaletteRowBackground()
		}
	}

	private var libraryHealthSection: some View {
		Section("Library Health") {
			NavigationLink {
				StaleWIPsView()
			} label: {
				Text("Stale WIPs")
			}
			NavigationLink {
				SeriesGapsView()
			} label: {
				Text("Series Gaps")
			}
		}
		.surfacePaletteRowBackground()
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
			.surfacePaletteRowBackground()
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
					.swipeActions(edge: .trailing, allowsFullSwipe: false) {
						Button(role: .destructive) {
							pendingClearItem = item
						} label: {
							Label("Clear Text", systemImage: "text.badge.minus")
						}
					}
				}
			} header: {
				Text("Anthologies (\(viewModel.anthologyItems.count))")
			} footer: {
				Text("Series anthologies combine multiple works into one entry and are not updated per work automatically. Swipe left to clear stored text while keeping metadata.")
			}
			.surfacePaletteRowBackground()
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
					.swipeActions(edge: .trailing, allowsFullSwipe: false) {
						Button(role: .destructive) {
							pendingClearItem = item
						} label: {
							Label("Clear Text", systemImage: "text.badge.minus")
						}
					}
				}
			} header: {
				Text("Unfetchable Works (\(viewModel.unfetchableItems.count))")
			} footer: {
				Text("Items without an AO3 work ID cannot be checked on AO3. Works imported from Ambrosia may still have their local EPUB copy intact. Swipe left to clear stored text while keeping metadata.")
			}
			.surfacePaletteRowBackground()
		}
	}
}
