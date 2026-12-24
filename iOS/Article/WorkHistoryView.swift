//
//  WorkHistoryView.swift
//  Nectar
//
//  iOS 18 insetGrouped SwiftUI screen for viewing and switching stored text
//  versions and inspecting dated archival metadata snapshots.
//

import SwiftUI
import Articles
import ArticlesDatabase
import AO3Kit
import AppChrome

struct WorkHistoryView: View {

	@StateObject private var model: WorkHistoryViewModel
	@State private var selectedRevision: WorkRevisionRecord?
	@State private var expandedMetadataID: String?

	init(article: Article) {
		_model = StateObject(wrappedValue: WorkHistoryViewModel(article: article))
	}

	var body: some View {
		List {
			Group {
				Section {
					Picker("History Type", selection: $model.selectedTab) {
						Text("Text Versions (\(model.totalTextVersionCount))").tag(0)
						Text("Metadata (\(model.metadataRevisions.count))").tag(1)
					}
					.pickerStyle(.segmented)
					.listRowBackground(Color.clear)
					.listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
				}

				if let rateLimitUntil = model.rateLimitUntil {
					Section {
						HStack(alignment: .top, spacing: 10) {
							Image(systemName: "exclamationmark.triangle.fill")
								.foregroundStyle(.orange)
							VStack(alignment: .leading, spacing: 2) {
								Text("AO3 rate limit active")
									.font(.subheadline.weight(.semibold))
									.foregroundStyle(.orange)
								Text("Paused until \(rateLimitUntil, format: .dateTime.hour().minute()). Local version switching works offline.")
									.font(.caption)
									.foregroundStyle(.secondary)
							}
						}
					}
				}

				if model.selectedTab == 0 {
					textVersionsSections
				} else {
					metadataHistorySections
				}
			}
			.surfacePaletteRowBackground()
		}
		.listStyle(.insetGrouped)
		.surfacePaletteListBackground()
		.surfacePaletteNavigationBar()
		.navigationTitle("Work History")
		.navigationBarTitleDisplayMode(.inline)
		.task {
			await model.load()
		}
		.confirmationDialog(
			selectedRevisionTitle,
			isPresented: Binding(
				get: { selectedRevision != nil },
				set: { if !$0 { selectedRevision = nil } }
			),
			titleVisibility: .visible
		) {
			if let revision = selectedRevision {
				Button("Use This Version") {
					Task {
						await model.switchToRevision(revision)
						selectedRevision = nil
					}
				}
				Button("Delete Version", role: .destructive) {
					Task {
						await model.deleteRevision(revision)
						selectedRevision = nil
					}
				}
				Button("Cancel", role: .cancel) {
					selectedRevision = nil
				}
			}
		} message: {
			if let summary = selectedRevision?.changeSummary {
				Text(summary)
			}
		}
	}

	private var selectedRevisionTitle: String {
		guard let rev = selectedRevision else { return "" }
		let source = rev.source == "ambrosia" ? "Ambrosia Import" : "AO3 Copy"
		var parts = [source]
		if let ch = rev.chapterCount {
			parts.append("\(ch) ch")
		}
		if let words = rev.wordCount {
			parts.append("\(words.formatted()) words")
		}
		return parts.joined(separator: " · ")
	}

	@ViewBuilder
	private var textVersionsSections: some View {
		Section {
			freshnessGrid(
				leftLabel: "Last Checked",
				leftDate: model.freshness?.contentCheckedAt ?? model.article.lastPrefaceFetchDate,
				rightLabel: "Text Last Changed",
				rightDate: model.freshness?.contentChangedAt
			)
		}

		Section("Current Version") {
			VStack(alignment: .leading, spacing: 6) {
				HStack {
					HStack(spacing: 4) {
						Image(systemName: "checkmark")
							.font(.caption2.weight(.bold))
						Text("Current")
							.font(.caption.weight(.semibold))
					}
					.padding(.horizontal, 8)
					.padding(.vertical, 3)
					.background(Color.green.opacity(0.14), in: Capsule())
					.foregroundStyle(.green)

					Spacer()

					if let bytesLabel = model.currentBytesLabel {
						Text(bytesLabel)
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}

				Text(currentStatsLine)
					.font(.subheadline.weight(.semibold))
					.foregroundStyle(.primary)

				Text(currentSubtitleLine)
					.font(.caption)
					.foregroundStyle(.secondary)
			}
			.padding(.vertical, 2)
		}

		Section("Saved Versions") {
			if model.savedRevisions.isEmpty {
				Text("No alternate versions saved yet. Older copies are archived automatically if existing chapters change.")
					.font(.footnote)
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.center)
					.frame(maxWidth: .infinity)
					.padding(.vertical, 12)
			} else {
				ForEach(model.savedRevisions) { revision in
					Button {
						selectedRevision = revision
					} label: {
						HStack(alignment: .top, spacing: 10) {
							VStack(alignment: .leading, spacing: 3) {
								HStack(alignment: .firstTextBaseline) {
									Text(revisionStatsLine(revision))
										.font(.subheadline.weight(.semibold))
										.foregroundStyle(.primary)
									Spacer()
									Text(WorkHistoryViewModel.formattedBytes(revision.contentBytes))
										.font(.caption)
										.foregroundStyle(.secondary)
								}

								if let summary = revision.changeSummary, !summary.isEmpty {
									Text(summary)
										.font(.caption)
										.foregroundStyle(revision.isRegressed ? Color.orange : Color.secondary)
								}

								Text("\(WorkHistoryViewModel.sourceLabel(revision.source)) · \(revision.firstSeenAt.formatted(date: .abbreviated, time: .omitted))")
									.font(.caption)
									.foregroundStyle(.secondary)
							}
							Image(systemName: "chevron.right")
								.font(.caption.weight(.semibold))
								.foregroundStyle(.tertiary)
								.padding(.top, 4)
						}
						.contentShape(Rectangle())
					}
					.buttonStyle(.plain)
				}
			}
		}
	}

	@ViewBuilder
	private var metadataHistorySections: some View {
		Section {
			freshnessGrid(
				leftLabel: "Metadata Checked",
				leftDate: model.freshness?.metadataCheckedAt ?? model.article.lastPrefaceFetchDate,
				rightLabel: "Metadata Changed",
				rightDate: model.freshness?.metadataChangedAt
			)
		}

		Section("Dated Metadata Snapshots") {
			if model.metadataRevisions.isEmpty {
				Text("No metadata snapshots saved yet.")
					.font(.footnote)
					.foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, alignment: .center)
					.padding(.vertical, 12)
			} else {
				ForEach(model.metadataRevisions) { record in
					DisclosureGroup(
						isExpanded: Binding(
							get: { expandedMetadataID == record.id },
							set: { expandedMetadataID = $0 ? record.id : nil }
						)
					) {
						metadataDetailView(for: record)
							.padding(.top, 4)
					} label: {
						VStack(alignment: .leading, spacing: 3) {
							Text("\(WorkHistoryViewModel.sourceLabel(record.source)) · \(record.firstSeenAt.formatted(date: .abbreviated, time: .omitted))")
								.font(.caption)
								.foregroundStyle(.secondary)
							Text(record.changeSummary ?? "Metadata snapshot")
								.font(.subheadline.weight(.semibold))
								.foregroundStyle(.primary)
						}
					}
				}
			}
		}
	}

	@ViewBuilder
	private func metadataDetailView(for record: WorkMetadataRevisionRecord) -> some View {
		if let snapshot = model.decodedMetadata(for: record) {
			VStack(alignment: .leading, spacing: 6) {
				if let title = snapshot.title, !title.isEmpty {
					Text("Title: \(title)")
						.font(.caption.weight(.medium))
				}
				if !snapshot.authors.isEmpty {
					Text("Authors: \(snapshot.authors.joined(separator: ", "))")
						.font(.caption)
						.foregroundStyle(.secondary)
				}
				if let summary = snapshot.summary, !summary.isEmpty {
					Text(summary)
						.font(.caption)
						.foregroundStyle(.secondary)
						.lineLimit(6)
				}
				if !snapshot.additionalTags.isEmpty {
					Text("Tags: \(snapshot.additionalTags.joined(separator: ", "))")
						.font(.caption)
						.foregroundStyle(.secondary)
				}
			}
		} else {
			Text("Snapshot details unavailable.")
				.font(.caption)
				.foregroundStyle(.secondary)
		}
	}

	private func freshnessGrid(leftLabel: String, leftDate: Date?, rightLabel: String, rightDate: Date?) -> some View {
		HStack(alignment: .top, spacing: 14) {
			VStack(alignment: .leading, spacing: 2) {
				Text(leftLabel)
					.font(.caption)
					.foregroundStyle(.secondary)
				if let leftDate {
					Text(leftDate, format: .relative(presentation: .named))
						.font(.subheadline.weight(.medium))
				} else {
					Text("Never")
						.font(.subheadline.weight(.medium))
						.foregroundStyle(.secondary)
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)

			VStack(alignment: .leading, spacing: 2) {
				Text(rightLabel)
					.font(.caption)
					.foregroundStyle(.secondary)
				if let rightDate {
					Text(rightDate, format: .relative(presentation: .named))
						.font(.subheadline.weight(.medium))
				} else {
					Text("Unknown")
						.font(.subheadline.weight(.medium))
						.foregroundStyle(.secondary)
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.padding(.vertical, 2)
	}

	private var currentStatsLine: String {
		var parts: [String] = []
		if let ch = model.article.chapterCurrent {
			parts.append("\(ch) \(ch == 1 ? "chapter" : "chapters")")
		}
		if let words = model.article.wordCount {
			parts.append("\(words.formatted()) words")
		}
		return parts.isEmpty ? "Stored copy" : parts.joined(separator: " · ")
	}

	private var currentSubtitleLine: String {
		if let date = model.currentCaptureDate {
			return "\(model.currentSourceLabel) · \(date.formatted(date: .abbreviated, time: .omitted))"
		}
		return model.currentSourceLabel
	}

	private func revisionStatsLine(_ revision: WorkRevisionRecord) -> String {
		var parts: [String] = []
		if let ch = revision.chapterCount {
			parts.append("\(ch) ch")
		}
		if let words = revision.wordCount {
			parts.append("\(words.formatted()) words")
		}
		return parts.isEmpty ? "Saved copy" : parts.joined(separator: " · ")
	}
}
