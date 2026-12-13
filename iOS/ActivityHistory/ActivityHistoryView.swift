//
//  ActivityHistoryView.swift
//  NetNewsWire-iOS
//

import SwiftUI
import ArticlesDatabase
import Account

struct ActivityHistoryView: View {
	var onOpenWork: ((String) -> Void)?

	@State private var events: [ActivityEvent] = []
	@State private var selectedKind: ActivityEventKind?
	@State private var hasMore = true
	@State private var isLoading = false

	private let pageSize = 50

	var body: some View {
		List {
			Group {
				Section {
					ScrollView(.horizontal, showsIndicators: false) {
						HStack(spacing: 8) {
							filterChip(title: "All", kind: nil)
							ForEach(ActivityEventKind.allCases, id: \.self) { kind in
								filterChip(title: displayName(for: kind), kind: kind)
							}
						}
						.padding(.vertical, 4)
					}
				}
				.listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))

				Section {
					if events.isEmpty && !isLoading {
						Text("No activity recorded yet.")
							.foregroundStyle(.secondary)
					} else {
						ForEach(events) { event in
							rowView(for: event)
								.onAppear {
									if event.id == events.last?.id, hasMore, !isLoading {
										loadMore()
									}
								}
						}
					}
				}
			}
			.surfacePaletteRowBackground()
		}
		.surfacePaletteListBackground()
		.surfacePaletteNavigationBar()
		.navigationTitle("Activity History")
		.navigationBarTitleDisplayMode(.inline)
		.task {
			reload()
		}
	}

	@ViewBuilder
	private func rowView(for event: ActivityEvent) -> some View {
		if let workID = event.workID, let onOpenWork {
			Button {
				onOpenWork(workID)
			} label: {
				ActivityEventRow(event: event)
					.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
		} else {
			ActivityEventRow(event: event)
		}
	}

	private func filterChip(title: String, kind: ActivityEventKind?) -> some View {
		let isSelected = selectedKind == kind
		return Button {
			selectedKind = kind
			reload()
		} label: {
			Text(title)
				.font(.subheadline.weight(isSelected ? .semibold : .regular))
				.padding(.horizontal, 12)
				.padding(.vertical, 6)
				.background(isSelected ? Color.accentColor : Color.secondary.opacity(0.15))
				.foregroundStyle(isSelected ? Color.white : Color.primary)
				.clipShape(Capsule())
		}
		.buttonStyle(.plain)
	}

	private func reload() {
		events = []
		hasMore = true
		loadMore()
	}

	private func loadMore() {
		guard !isLoading, hasMore else { return }
		let account = AccountManager.shared.defaultAccount
		isLoading = true
		let beforeDate = events.last?.occurredAt
		let kind = selectedKind
		let limit = pageSize
		Task {
			let fetched = await account.fetchActivityEventsAsync(kind: kind, beforeDate: beforeDate, limit: limit)
			events.append(contentsOf: fetched)
			hasMore = fetched.count == limit
			isLoading = false
		}
	}

	private func displayName(for kind: ActivityEventKind) -> String {
		switch kind {
		case .session: return "Reading"
		case .statusChange: return "Status"
		case .annotation: return "Annotations"
		case .shelfChange: return "Shelves"
		case .search: return "Searches"
		case .import: return "Imports"
		}
	}
}

struct ActivityEventRow: View {
	let event: ActivityEvent

	var body: some View {
		VStack(alignment: .leading, spacing: 4) {
			Text(summaryTitle)
				.font(.body)
				.foregroundStyle(.primary)
				.lineLimit(2)
			HStack {
				if let subtitle = summarySubtitle {
					Text(subtitle)
						.font(.caption)
						.foregroundStyle(.secondary)
						.lineLimit(1)
				}
				Spacer()
				Text(event.occurredAt, style: .relative)
					.font(.caption2)
					.foregroundStyle(.tertiary)
			}
		}
		.padding(.vertical, 2)
	}

	private var summaryTitle: String {
		switch event.payload {
		case .session(_, _, let wordsRead, let activeSeconds, let title, _):
			let mins = max(1, activeSeconds / 60)
			return "Read \(title ?? "Work") (\(wordsRead) words, \(mins)m)"
		case .statusChange(let key, let value, let title, _):
			let verb = value ? "Marked" : "Unmarked"
			return "\(verb) \(key): \(title ?? event.workID ?? "Work")"
		case .annotation(_, let action, _, _, let title):
			return "Annotation \(action) on \(title ?? "Work")"
		case .shelfChange(_, let shelfName, let action, let title):
			return "\(action.capitalized) \(title ?? "Work") (\(shelfName ?? "Shelf"))"
		case .search(let query, _, let resultCount):
			return "Searched \"\(query)\" (\(resultCount) results)"
		case .import(let source, let title, _):
			return "Imported \(title ?? "Work") via \(source)"
		case nil:
			return event.kind.rawValue.capitalized
		}
	}

	private var summarySubtitle: String? {
		switch event.payload {
		case .session(_, _, _, _, _, let author): return author
		case .statusChange(_, _, _, let author): return author
		case .annotation(_, _, let excerpt, _, _): return excerpt
		case .import(_, _, let author): return author
		case .search(_, let filterSummary, _): return filterSummary
		default: return nil
		}
	}
}
