//
//  ErrorLogView.swift
//  NetNewsWire-iOS
//

import SwiftUI
import UIKit
import Account
import AO3Kit
import ErrorLog
import RSCore

@MainActor final class ErrorLogViewModel: ObservableObject {

	static let clearedBeforeDateKey = "nectar.errorLog.clearedBeforeDate"
	private static let maxEntries = 200

	@Published private(set) var entries: [ErrorLogEntry] = []
	@Published private(set) var isRefreshing = false
	@Published private(set) var lastRefreshDate: Date?
	@Published private(set) var ao3RateLimitResumeDate: Date?
	@Published var searchText = ""
	@Published var selectedSource: String?
	@Published var expandedEntryIDs: Set<Int> = []

	private let defaults: UserDefaults
	private let observerBag: ObserverBag
	private var loadTask: Task<Void, Never>?

	init(defaults: UserDefaults = .standard, notificationCenter: NotificationCenter = .default) {
		self.defaults = defaults
		self.isRefreshing = AccountManager.shared.refreshInProgress
		self.lastRefreshDate = AccountManager.shared.lastRefreshCompletedDate
		self.ao3RateLimitResumeDate = AO3RateLimit.activeResumeDate()
		self.observerBag = ObserverBag(center: notificationCenter)

		observerBag.observe(name: .appDidEncounterError, object: nil, queue: .main) { [weak self] notification in
			guard let entry = ErrorLogEntry(notification: notification) else {
				return
			}
			MainActor.assumeIsolated {
				self?.appendEntry(entry)
			}
		}
		for name in [Notification.Name.AccountRefreshDidBegin, .AccountRefreshDidFinish, .hostRateLimitDidChange] {
			observerBag.observe(name: name, object: nil, queue: .main) { [weak self] _ in
				MainActor.assumeIsolated {
					self?.refreshSyncStatus()
				}
			}
		}
	}

	deinit {
		loadTask?.cancel()
	}

	var clearedBeforeDate: Date? {
		defaults.object(forKey: Self.clearedBeforeDateKey) as? Date
	}

	var availableSources: [String] {
		var seen = Set<String>()
		var ordered: [String] = []
		for entry in entries {
			if seen.insert(entry.sourceName).inserted {
				ordered.append(entry.sourceName)
			}
		}
		return ordered
	}

	var filteredEntries: [ErrorLogEntry] {
		let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
		return entries.reversed().filter { entry in
			if let selectedSource, entry.sourceName != selectedSource {
				return false
			}
			if !query.isEmpty {
				let haystack = "\(entry.sourceName) \(entry.operation) \(entry.errorMessage) \(entry.fileName)"
				if !haystack.localizedCaseInsensitiveContains(query) {
					return false
				}
			}
			return true
		}
	}

	var plainTextLog: String {
		entries.map { Self.formattedLine(for: $0) }.joined(separator: "\n\n")
	}

	func load() {
		loadTask?.cancel()
		refreshSyncStatus()
		loadTask = Task { [weak self] in
			let allEntries = await AccountManager.shared.errorLogDatabase.allEntries()
			guard let self, !Task.isCancelled else { return }
			let cutoff = self.clearedBeforeDate
			let visible = cutoff.map { date in allEntries.filter { $0.date > date } } ?? allEntries
			self.entries = Array(visible.suffix(Self.maxEntries))
		}
	}

	func refreshSyncStatus() {
		isRefreshing = AccountManager.shared.refreshInProgress
		lastRefreshDate = AccountManager.shared.lastRefreshCompletedDate
		ao3RateLimitResumeDate = AO3RateLimit.activeResumeDate()
	}

	func triggerRefresh() {
		AccountManager.shared.refreshAllWithoutWaiting()
		refreshSyncStatus()
	}

	func clearAO3RateLimit() {
		AO3RateLimit.clearAllCooldowns()
		refreshSyncStatus()
	}

	func clearLog() {
		defaults.set(Date(), forKey: Self.clearedBeforeDateKey)
		entries = []
		expandedEntryIDs.removeAll()
		selectedSource = nil
	}

	func toggleExpanded(_ entry: ErrorLogEntry) {
		if expandedEntryIDs.contains(entry.id) {
			expandedEntryIDs.remove(entry.id)
		} else {
			expandedEntryIDs.insert(entry.id)
		}
	}

	private func appendEntry(_ entry: ErrorLogEntry) {
		entries.append(entry)
		if entries.count > Self.maxEntries {
			entries.removeFirst(entries.count - Self.maxEntries)
		}
	}

	nonisolated static func sourceColor(for sourceID: Int) -> Color {
		if let component = ErrorLogSourceID(rawValue: sourceID) {
			switch component {
			case .ao3: return .red
			case .timeline: return .blue
			case .database: return .orange
			case .backupRestore: return .green
			case .reader: return .purple
			case .importExport: return .indigo
			case .annotations: return .yellow
			case .widgets: return .teal
			case .app: return .gray
			}
		}
		return AccountType(rawValue: sourceID)?.logColor ?? .secondary
	}

	nonisolated static func formattedLine(for entry: ErrorLogEntry) -> String {
		var line = "[\(DateFormatter.logTimestamp.string(from: entry.date))] "
		if entry.operation.isEmpty {
			line += "\(entry.sourceName): "
		} else {
			line += "\(entry.sourceName) - \(entry.operation): "
		}
		line += entry.errorMessage
		if !entry.functionName.isEmpty {
			line += " (\(entry.fileName):\(entry.functionName):\(entry.lineNumber))"
		}
		return line
	}
}

struct ErrorLogView: View {

	@StateObject private var viewModel = ErrorLogViewModel()
	@State private var showingClearAlert = false

	var body: some View {
		List {
			Group {
				if let resumeDate = viewModel.ao3RateLimitResumeDate {
					Section {
						HStack(spacing: 10) {
							Image(systemName: "exclamationmark.triangle.fill")
								.foregroundStyle(.orange)
							VStack(alignment: .leading, spacing: 2) {
								Text("AO3 Rate Limit")
									.font(.subheadline.weight(.semibold))
								Text("Resumes \(resumeDate.formatted(date: .omitted, time: .shortened))")
									.font(.caption)
									.foregroundStyle(.secondary)
							}
							Spacer()
							Button("Resume") {
								viewModel.clearAO3RateLimit()
							}
							.buttonStyle(.bordered)
							.tint(.orange)
							.controlSize(.small)
						}
					}
				}

				Section("Sync Status") {
					HStack(spacing: 10) {
						if viewModel.isRefreshing {
							ProgressView()
							Text("Refreshing...")
								.font(.subheadline.weight(.medium))
						} else {
							Circle()
								.fill(Color.green)
								.frame(width: 9, height: 9)
							VStack(alignment: .leading, spacing: 2) {
								Text("Up to Date")
									.font(.subheadline.weight(.medium))
								if let lastDate = viewModel.lastRefreshDate {
									Text("Last refresh \(lastDate, style: .relative)")
										.font(.caption)
										.foregroundStyle(.secondary)
								}
							}
							Spacer()
							Button("Refresh") {
								viewModel.triggerRefresh()
							}
							.buttonStyle(.bordered)
							.controlSize(.small)
						}
					}
				}

				if viewModel.availableSources.count > 1 {
					Section {
						ScrollView(.horizontal, showsIndicators: false) {
							HStack(spacing: 8) {
								sourceChip(title: "All", source: nil)
								ForEach(viewModel.availableSources, id: \.self) { source in
									sourceChip(title: source, source: source)
								}
							}
							.padding(.vertical, 4)
						}
					}
					.listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
				}

				Section("Errors") {
					if viewModel.filteredEntries.isEmpty {
						Text("No Errors")
							.foregroundStyle(.secondary)
					} else {
						ForEach(viewModel.filteredEntries, id: \.id) { entry in
							errorRow(for: entry)
						}
					}
				}

				if !viewModel.entries.isEmpty {
					Section {
						Button("Copy Error Log") {
							UIPasteboard.general.string = viewModel.plainTextLog
						}
						Button("Clear Error Log", role: .destructive) {
							showingClearAlert = true
						}
					}
				}
			}
			.surfacePaletteRowBackground()
		}
		.listStyle(.insetGrouped)
		.surfacePaletteListBackground()
		.surfacePaletteNavigationBar()
		.searchable(text: $viewModel.searchText, prompt: Text("Filter errors"))
		.navigationTitle("Error Log")
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			ToolbarItem(placement: .navigationBarTrailing) {
				Button("Copy") {
					UIPasteboard.general.string = viewModel.plainTextLog
				}
				.disabled(viewModel.entries.isEmpty)
			}
		}
		.alert("Clear Error Log?", isPresented: $showingClearAlert) {
			Button("Cancel", role: .cancel) {}
			Button("Clear", role: .destructive) {
				viewModel.clearLog()
			}
		}
		.task {
			viewModel.load()
		}
	}

	private func sourceChip(title: String, source: String?) -> some View {
		let isSelected = viewModel.selectedSource == source
		return Button {
			viewModel.selectedSource = source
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

	private func errorRow(for entry: ErrorLogEntry) -> some View {
		let color = ErrorLogViewModel.sourceColor(for: entry.sourceID)
		let isExpanded = viewModel.expandedEntryIDs.contains(entry.id)
		return Button {
			viewModel.toggleExpanded(entry)
		} label: {
			VStack(alignment: .leading, spacing: 4) {
				HStack(spacing: 6) {
					Text(entry.sourceName)
						.font(.caption2.weight(.semibold))
						.padding(.horizontal, 6)
						.padding(.vertical, 2)
						.background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
						.foregroundStyle(color)
					Text(entry.date, style: .time)
						.font(.caption)
						.foregroundStyle(.secondary)
					Spacer()
					if !entry.fileName.isEmpty {
						Text((entry.fileName as NSString).lastPathComponent)
							.font(.caption2.monospaced())
							.foregroundStyle(.tertiary)
					}
				}
				if !entry.operation.isEmpty {
					Text(entry.operation)
						.font(.subheadline.weight(.semibold))
						.foregroundStyle(.primary)
				}
				Text(entry.errorMessage)
					.font(.footnote)
					.foregroundStyle(.red)
				if isExpanded {
					Text(ErrorLogViewModel.formattedLine(for: entry))
						.font(.caption2.monospaced())
						.foregroundStyle(.secondary)
						.padding(8)
						.frame(maxWidth: .infinity, alignment: .leading)
						.background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
						.textSelection(.enabled)
				}
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
	}
}
