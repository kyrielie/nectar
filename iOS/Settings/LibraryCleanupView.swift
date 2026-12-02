//
//  LibraryCleanupView.swift
//  Nectar
//

import SwiftUI
import ArticlesDatabase

/// Read-only audit + safe one-tap deduplication for duplicate works, anthologies
/// and unfetchable works in the local library.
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
						Text("No same-shelf duplicates, cross-shelf duplicates, anthologies or unfetchable works were found.")
							.font(.subheadline)
							.foregroundStyle(.secondary)
					}
					.padding(.vertical, 6)
				}
			} else {
				sameShelfDuplicatesSection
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
	private var sameShelfDuplicatesSection: some View {
		Section {
			if viewModel.sameShelfGroups.isEmpty {
				Text("No same-shelf duplicate works.")
					.foregroundStyle(.secondary)
			} else {
				ForEach(viewModel.sameShelfGroups) { shelfGroup in
					VStack(alignment: .leading, spacing: 8) {
						HStack {
							VStack(alignment: .leading, spacing: 2) {
								Text(shelfGroup.shelfName)
									.font(.headline)
								Text("\(shelfGroup.groups.count) work(s), \(shelfGroup.extraCopiesCount) extra copy(ies)")
									.font(.caption)
									.foregroundStyle(.secondary)
							}
							Spacer()
							Button {
								Task {
									await viewModel.removeExtraCopies(for: shelfGroup)
								}
							} label: {
								if viewModel.removingShelfIDs.contains(shelfGroup.id) {
									ProgressView()
								} else {
									Text("Remove Extra Copies")
								}
							}
							.buttonStyle(.bordered)
							.disabled(viewModel.removingShelfIDs.contains(shelfGroup.id))
						}

						ForEach(shelfGroup.groups, id: \.bookKey) { group in
							VStack(alignment: .leading, spacing: 2) {
								Text(group.title ?? group.bookKey)
									.font(.subheadline)
									.lineLimit(1)
								Text("\(group.rows.count) copies • \(rowStatusSummary(group.rows))")
									.font(.caption2)
									.foregroundStyle(.secondary)
							}
							.padding(.leading, 8)
						}
					}
					.padding(.vertical, 4)
				}
			}
		} header: {
			Text("Same-Shelf Duplicates")
		} footer: {
			Text("Keeps the copy with your reading progress, annotations and stars, and removes extra copies on the same shelf.")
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

	private func rowStatusSummary(_ rows: [LibraryCleanupDuplicateRow]) -> String {
		let starred = rows.filter(\.starred).count
		let loved = rows.filter(\.loved).count
		let annotations = rows.reduce(0) { $0 + $1.annotationCount }
		var parts = [String]()
		if starred > 0 { parts.append("\(starred) starred") }
		if loved > 0 { parts.append("\(loved) kudos/loved") }
		if annotations > 0 { parts.append("\(annotations) notes") }
		return parts.isEmpty ? "no saved state" : parts.joined(separator: ", ")
	}
}
