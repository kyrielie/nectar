//
//  AccountStatsView.swift
//  NetNewsWire-iOS
//
//  Created by Brent Simmons on 6/9/26.
//

import SwiftUI
import UIKit
import RSCore
import Account
import ArticlesDatabase
import AO3Kit

struct AccountStatsView: View {

	var onOpenOrphanedWorksShelf: (() -> Void)?

	@StateObject private var viewModel = AccountStatsScreenViewModel()
	@ObservedObject private var maintenanceCoordinator = DatabaseMaintenanceCoordinator.shared

	var body: some View {
		statsContent
			.alert(
				NSLocalizedString("Remove Full-Text Search Index?", comment: "Disable FTS confirmation title"),
				isPresented: $viewModel.isShowingDisableFTSConfirmation
			) {
				Button(NSLocalizedString("Remove & Compact", comment: "Disable FTS and vacuum button"), role: .destructive) {
					viewModel.disableFTS(vacuum: true)
				}
				Button(NSLocalizedString("Remove Without Compacting", comment: "Disable FTS without vacuum button")) {
					viewModel.disableFTS(vacuum: false)
				}
				Button(NSLocalizedString("Cancel", comment: "Cancel"), role: .cancel) {}
			} message: {
				Text(NSLocalizedString("Titles, summaries, and authors will remain searchable. Removing and compacting reclaims free space inside the library database, and you can re-enable full-text indexing anytime.", comment: "Disable FTS confirmation message"))
			}
			.alert(
				NSLocalizedString("Not Enough Free Space", comment: "Insufficient space for vacuum alert title"),
				isPresented: Binding(
					get: { viewModel.insufficientSpaceInfo != nil },
					set: { if !$0 { viewModel.insufficientSpaceInfo = nil } }
				),
				presenting: viewModel.insufficientSpaceInfo
			) { _ in
				Button(NSLocalizedString("Remove Without Compacting", comment: "Disable FTS without vacuum fallback button")) {
					viewModel.insufficientSpaceInfo = nil
					viewModel.disableFTS(vacuum: false)
				}
				Button(NSLocalizedString("Cancel", comment: "Cancel"), role: .cancel) {
					viewModel.insufficientSpaceInfo = nil
				}
			} message: { info in
				Text("Compacting the library database needs about \(Self.formattedSize(Int(info.requiredBytes))) of free space, with \(Self.formattedSize(Int(info.availableBytes))) available. You can remove the search index without compacting now to stop growth immediately, then vacuum later.")
			}
	}

	private var statsContent: some View {
		statsList
			.surfacePaletteListBackground()
			.navigationTitle(NSLocalizedString("Library Stats & Storage", comment: "Library Stats & Storage screen title"))
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button {
						Task {
							await viewModel.refresh()
						}
					} label: {
						Label(NSLocalizedString("Refresh", comment: "Refresh"), systemImage: "arrow.clockwise")
					}
					.disabled(viewModel.isAnyMaintenanceActive)
				}
			}
			.alert(item: $viewModel.pendingBulkAction) { action in
				Alert(
					title: Text(action.title),
					message: Text(action.message),
					primaryButton: .destructive(Text("Clear Stored Text")) {
						viewModel.runBulkClear(action)
					},
					secondaryButton: .cancel()
				)
			}
			.task {
				await viewModel.refresh()
			}
			.onReceive(NotificationCenter.default.publisher(for: .UserDidAddAccount)) { _ in
				Task { await viewModel.refresh() }
			}
			.onReceive(NotificationCenter.default.publisher(for: .UserDidDeleteAccount)) { _ in
				Task { await viewModel.refresh() }
			}
			.onReceive(NotificationCenter.default.publisher(for: .AccountStateDidChange)) { _ in
				Task { await viewModel.refresh() }
			}
			.onReceive(NotificationCenter.default.publisher(for: .fullTextSearchSettingDidChange)) { _ in
				viewModel.handleFTSSettingDidChange()
			}
	}

	@ViewBuilder
	private var statsList: some View {
		List {
			accountStatsSections
			fullTextSearchSection
			storageSummaryAndBulkSection
			vacuumSection
			largestStoredWorksSection

			Section {
			} footer: {
				helpFooter
			}
		}
	}

	@ViewBuilder
	private var accountStatsSections: some View {
		ForEach(viewModel.rows, id: \.accountID) { row in
			Section {
				ForEach(statItems(databaseSizeBytes: row.databaseSizeBytes, feedCount: row.feedCount, folderCount: row.folderCount, articleCount: row.articleCount, statusesCount: row.statusesCount, unreadCount: row.unreadCount, starredCount: row.starredCount)) { item in
					statsRow(item, isBold: false)
				}
				.foregroundStyle(row.isActive ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
			} header: {
				Text(headerTitle(for: row))
			}
			.surfacePaletteRowBackground()
		}

		if let totals = viewModel.totals, viewModel.rows.count > 1 {
			Section {
				ForEach(statItems(databaseSizeBytes: totals.databaseSizeBytes, feedCount: totals.feedCount, folderCount: totals.folderCount, articleCount: totals.articleCount, statusesCount: totals.statusesCount, unreadCount: totals.unreadCount, starredCount: totals.starredCount)) { item in
					statsRow(item, isBold: true)
				}
			} header: {
				Text(NSLocalizedString("Totals", comment: "Totals section"))
			}
			.surfacePaletteRowBackground()
		}
	}
}

// MARK: - Private

private extension AccountStatsView {

	struct StatItem: Identifiable {
		let label: String
		let value: String
		var id: String { label }
	}

	var fullTextSearchSection: some View {
		Section {
			Toggle(
				NSLocalizedString("Index Work Body Text", comment: "Full-text search toggle label"),
				isOn: Binding(
					get: { viewModel.isFTSEnabled },
					set: { newValue in
						if newValue {
							viewModel.enableAndRebuildFTS()
						} else {
							viewModel.isShowingDisableFTSConfirmation = true
						}
					}
				)
			)
			.disabled(viewModel.isAnyMaintenanceActive)

			if maintenanceCoordinator.isRebuildingFTS {
				VStack(alignment: .leading, spacing: 6) {
					ProgressView(
						value: Double(min(viewModel.ftsIndexedCount, max(1, viewModel.ftsTotalCount))),
						total: Double(max(1, viewModel.ftsTotalCount))
					)
					Text("Indexing \(Self.formattedNumber(viewModel.ftsIndexedCount)) of \(Self.formattedNumber(viewModel.ftsTotalCount)) works…")
						.font(.footnote)
						.foregroundStyle(.secondary)
						.monospacedDigit()
				}
				.padding(.vertical, 2)

				Button(NSLocalizedString("Pause", comment: "Pause FTS rebuild button")) {
					viewModel.pauseFTSRebuild()
				}
			} else if viewModel.isFTSEnabled && viewModel.ftsTotalCount > 0 && viewModel.ftsIndexedCount < viewModel.ftsTotalCount {
				Button(NSLocalizedString("Resume Indexing", comment: "Resume FTS indexing button")) {
					viewModel.enableAndRebuildFTS()
				}
				.disabled(viewModel.isAnyMaintenanceActive)
			}
		} header: {
			Text(NSLocalizedString("Full-Text Search Index", comment: "Full-text search index section header"))
		} footer: {
			if maintenanceCoordinator.isRebuildingFTS {
				Text(NSLocalizedString("Search checks titles, summaries, and authors for works not yet indexed.", comment: "FTS rebuilding footer"))
			} else if viewModel.isFTSEnabled {
				Text("Indexed \(Self.formattedNumber(viewModel.ftsIndexedCount)) of \(Self.formattedNumber(viewModel.ftsTotalCount)) works.")
			} else {
				Text(NSLocalizedString("Off. Search checks titles, summaries, and authors only.", comment: "FTS off footer"))
			}
		}
		.surfacePaletteRowBackground()
	}

	var storageSummaryAndBulkSection: some View {
		Section {
			HStack {
				Text(NSLocalizedString("Stored Work Text", comment: "Stored work text total label"))
				Spacer()
				Text(Self.formattedSize(viewModel.breakdown.storedWorkTextBytes))
					.monospacedDigit()
					.fontWeight(.semibold)
			}

			if viewModel.breakdown.archivedRevisionsBytes > 0 {
				HStack {
					Text(NSLocalizedString("Archived Work Versions", comment: "Archived work versions storage label"))
					Spacer()
					Text(Self.formattedSize(viewModel.breakdown.archivedRevisionsBytes))
						.foregroundStyle(.secondary)
						.monospacedDigit()
				}
			}

			if viewModel.breakdown.pendingUpdateBytes > 0 {
				HStack {
					Text(NSLocalizedString("Pending Updates", comment: "Pending updates storage label"))
					Spacer()
					Text(Self.formattedSize(viewModel.breakdown.pendingUpdateBytes))
						.foregroundStyle(.secondary)
						.monospacedDigit()
				}
			}

			if viewModel.isFTSEnabled && viewModel.approximateFTSBytes > 0 {
				HStack {
					Text(NSLocalizedString("Full-Text Search Index", comment: "Approximate FTS index size label"))
					Spacer()
					Text("about \(Self.formattedSize(viewModel.approximateFTSBytes))")
						.foregroundStyle(.secondary)
						.monospacedDigit()
				}
			}

			if viewModel.totalDatabaseBytes > 0 {
				HStack {
					Text(NSLocalizedString("Metadata & Other DBs", comment: "Non-text database overhead label"))
					Spacer()
					Text(Self.formattedSize(viewModel.metadataAndOtherDBsBytes))
						.foregroundStyle(.secondary)
						.monospacedDigit()
				}
			}

			if viewModel.reclaimableBytes > 0 {
				HStack {
					Text(NSLocalizedString("Reclaimable Free Space", comment: "Reclaimable SQLite freelist space row label"))
					Spacer()
					Text(Self.formattedSize(viewModel.reclaimableBytes))
						.foregroundStyle(.secondary)
						.monospacedDigit()
				}
			}

			if viewModel.breakdown.largeWorksOver1MBCount > 0 {
				Button {
					viewModel.pendingBulkAction = .largeOver1MB(count: viewModel.breakdown.largeWorksOver1MBCount, bytes: viewModel.breakdown.largeWorksOver1MBBytes)
				} label: {
					HStack {
						Text("Clear Text for Works > 1 MB (\(viewModel.breakdown.largeWorksOver1MBCount))")
						Spacer()
						Text(Self.formattedSize(viewModel.breakdown.largeWorksOver1MBBytes))
							.foregroundStyle(.secondary)
							.monospacedDigit()
					}
				}
				.disabled(viewModel.isAnyMaintenanceActive)
			}

			if viewModel.breakdown.readUnprotectedWorksWithTextCount > 0 {
				Button {
					viewModel.pendingBulkAction = .readUnprotected(count: viewModel.breakdown.readUnprotectedWorksWithTextCount, bytes: viewModel.breakdown.readUnprotectedWorksWithTextBytes)
				} label: {
					HStack {
						Text("Clear Text for Read Works (\(viewModel.breakdown.readUnprotectedWorksWithTextCount))")
						Spacer()
						Text(Self.formattedSize(viewModel.breakdown.readUnprotectedWorksWithTextBytes))
							.foregroundStyle(.secondary)
							.monospacedDigit()
					}
				}
				.disabled(viewModel.isAnyMaintenanceActive)
			}

			if viewModel.breakdown.orphanedWorksWithTextBytes > 0 {
				Button {
					viewModel.pendingBulkAction = .orphaned(count: viewModel.breakdown.orphanedWorksWithTextCount, bytes: viewModel.breakdown.orphanedWorksWithTextBytes)
				} label: {
					HStack {
						Text("Clear Text for Unshelved Works (\(viewModel.breakdown.orphanedWorksWithTextCount))")
						Spacer()
						Text(Self.formattedSize(viewModel.breakdown.orphanedWorksWithTextBytes))
							.foregroundStyle(.secondary)
							.monospacedDigit()
					}
				}
				.disabled(viewModel.isAnyMaintenanceActive)
			}

			if viewModel.breakdown.unprotectedRevisionsCount > 0 {
				Button {
					viewModel.pendingBulkAction = .archivedRevisions(count: viewModel.breakdown.unprotectedRevisionsCount, bytes: viewModel.breakdown.unprotectedRevisionsBytes)
				} label: {
					HStack {
						Text("Clear Archived Work Versions (\(viewModel.breakdown.unprotectedRevisionsCount))")
						Spacer()
						Text(Self.formattedSize(viewModel.breakdown.unprotectedRevisionsBytes))
							.foregroundStyle(.secondary)
							.monospacedDigit()
					}
				}
				.disabled(viewModel.isAnyMaintenanceActive)
			}

			if viewModel.breakdown.orphanedWorksCount > 0, let onOpenOrphanedWorksShelf {
				Button {
					onOpenOrphanedWorksShelf()
				} label: {
					HStack {
						Text("Open Unshelved Works Shelf (\(viewModel.breakdown.orphanedWorksCount))")
						Spacer()
						Image(systemName: "chevron.right")
							.font(.caption.weight(.semibold))
							.foregroundStyle(.tertiary)
					}
				}
			}
		} header: {
			Text(NSLocalizedString("Storage Breakdown", comment: "Storage breakdown section header"))
		} footer: {
			Text("Databases includes compressed work text, pending updates, full-text search indexes, metadata, and free space. Backups are smaller because they omit rebuildable search and tag indexes, compact free space, and ZIP-compress the archive. Clearing stored text keeps all metadata, reading progress, stars, loves, and annotations intact.")
		}
		.surfacePaletteRowBackground()
	}

	var vacuumSection: some View {
		Section {
			if viewModel.reclaimableBytes >= 1_000_000 || (viewModel.didClearBulkSinceVacuum && viewModel.reclaimableBytes > 0) {
				HStack {
					Text(NSLocalizedString("Reclaimable Space", comment: "Reclaimable SQLite freelist space row label"))
					Spacer()
					Text(Self.formattedSize(viewModel.reclaimableBytes))
						.foregroundStyle(.secondary)
						.monospacedDigit()
				}
			}
			Button(NSLocalizedString("Vacuum Databases", comment: "Vacuum databases button")) {
				viewModel.vacuum()
			}
			.frame(maxWidth: .infinity)
			.disabled(viewModel.isAnyMaintenanceActive)
		} footer: {
			VStack(spacing: 8) {
				Text(NSLocalizedString("Reclaims free space inside SQLite after clearing stored text and may make databases faster.", comment: "Vacuum explanation"))
					.frame(maxWidth: .infinity, alignment: .center)
					.multilineTextAlignment(.center)
				ProgressView()
					.controlSize(.small)
					.opacity(viewModel.isVacuuming ? 1 : 0)
			}
		}
		.surfacePaletteRowBackground()
	}

	@ViewBuilder
	var largestStoredWorksSection: some View {
		if !viewModel.storageRows.isEmpty {
			Section {
				ForEach(viewModel.storageRows, id: \.articleID) { row in
					HStack {
						VStack(alignment: .leading, spacing: 2) {
							Text(row.title)
								.lineLimit(1)
							if row.pendingUpdateBytes > 0 {
								Text("Includes \(Self.formattedSize(row.pendingUpdateBytes)) pending update")
									.font(.caption)
									.foregroundStyle(.secondary)
							}
						}
						Spacer()
						Text(Self.formattedSize(row.storedContentHTMLSize))
							.foregroundStyle(.secondary)
							.monospacedDigit()
					}
					.swipeActions(edge: .trailing) {
						Button(role: .destructive) {
							Task {
								await viewModel.clearStorageRow(row)
							}
						} label: {
							Label("Clear Text", systemImage: "text.badge.minus")
						}
					}
				}
			} header: {
				Text("Largest Stored Works (Top \(viewModel.storageRows.count))")
			} footer: {
				Text("Swipe left on a work to clear its stored text. Stubs and metadata are never deleted.")
			}
			.surfacePaletteRowBackground()
		}
	}

	var helpFooter: some View {
		Text("Databases adds up the sizes of each account's work, shelf-settings, and sync-queue databases. Some counts can look out of step with the main window (for example, unshelved works that are no longer on any shelf), which is expected.", comment: "Account Stats explainer")
			.font(.footnote)
			.foregroundStyle(.secondary)
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(.top, 8)
	}

	func statsRow(_ item: StatItem, isBold: Bool) -> some View {
		HStack {
			Text(item.label)
			Spacer()
			Text(item.value)
				.monospacedDigit()
		}
		.fontWeight(isBold ? .semibold : .regular)
	}

	func statItems(databaseSizeBytes: Int, feedCount: Int, folderCount: Int, articleCount: Int, statusesCount: Int, unreadCount: Int, starredCount: Int) -> [StatItem] {
		[
			StatItem(label: NSLocalizedString("Databases", comment: "Database size row label"), value: Self.formattedSize(databaseSizeBytes)),
			StatItem(label: NSLocalizedString("Shelves", comment: "Feeds"), value: Self.formattedNumber(feedCount)),
			StatItem(label: NSLocalizedString("Folders", comment: "Folders"), value: Self.formattedNumber(folderCount)),
			StatItem(label: NSLocalizedString("Works", comment: "Articles"), value: Self.formattedNumber(articleCount)),
			StatItem(label: NSLocalizedString("Statuses", comment: "Statuses"), value: Self.formattedNumber(statusesCount)),
			StatItem(label: NSLocalizedString("Unread", comment: "Unread"), value: Self.formattedNumber(unreadCount)),
			StatItem(label: NSLocalizedString("Read Later", comment: "Read Later"), value: Self.formattedNumber(starredCount))
		]
	}

	func headerTitle(for row: AccountStatsRowData) -> String {
		if row.name == row.typeName {
			return row.name
		}
		return "\(row.name) (\(row.typeName))"
	}

	static func formattedNumber(_ value: Int) -> String {
		value.formatted(.number)
	}
}

extension AccountStatsView {
	nonisolated static func formattedSize(_ bytes: Int) -> String {
		Int64(bytes).formatted(.byteCount(style: .file))
	}
}
