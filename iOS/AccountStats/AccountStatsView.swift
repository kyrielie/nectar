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

struct AccountStatsView: View {

	var onOpenOrphanedWorksShelf: (() -> Void)?

	private let statsModel = AccountStatsViewModel()
	private let storageModel = ManageStorageViewModel()

	@State private var rows = [AccountStatsRowData]()
	@State private var totals: AccountStatsTotals?
	@State private var storageRows = [ManageStorageRowData]()
	@State private var totalStoredTextSize = 0
	@State private var breakdown = StorageBreakdown.empty
	@State private var reclaimableBytes = 0
	@State private var didClearBulkSinceVacuum = false
	@State private var isVacuuming = false
	@State private var isClearingBulk = false
	@State private var pendingBulkAction: BulkClearAction?

	private enum BulkClearAction: Identifiable {
		case largeOver1MB(count: Int, bytes: Int)
		case readUnprotected(count: Int, bytes: Int)
		case orphaned(count: Int, bytes: Int)

		var id: String {
			switch self {
			case .largeOver1MB: return "largeOver1MB"
			case .readUnprotected: return "readUnprotected"
			case .orphaned: return "orphaned"
			}
		}

		var title: String {
			switch self {
			case .largeOver1MB:
				return NSLocalizedString("Clear Stored Text (> 1 MB)", comment: "Bulk clear title")
			case .readUnprotected:
				return NSLocalizedString("Clear Stored Text for Read Works", comment: "Bulk clear title")
			case .orphaned:
				return NSLocalizedString("Clear Stored Text for Orphaned Works", comment: "Bulk clear title")
			}
		}

		var message: String {
			switch self {
			case .largeOver1MB(let count, let bytes):
				return "Clears stored text from \(count) work(s) over 1 MB (\(AccountStatsView.formattedSize(bytes))). Work metadata, reading progress, stars, loves, and annotations are never deleted, and text can be re-fetched later."
			case .readUnprotected(let count, let bytes):
				return "Clears stored text from \(count) read work(s) that are not starred or loved (\(AccountStatsView.formattedSize(bytes))). Work metadata, reading progress, and annotations are never deleted."
			case .orphaned(let count, let bytes):
				return "Clears stored text from \(count) orphaned work(s) not currently on any shelf (\(AccountStatsView.formattedSize(bytes))). Work entries and metadata are never deleted."
			}
		}
	}

	var body: some View {
		List {
			ForEach(rows, id: \.accountID) { row in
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

			if let totals, rows.count > 1 {
				Section {
					ForEach(statItems(databaseSizeBytes: totals.databaseSizeBytes, feedCount: totals.feedCount, folderCount: totals.folderCount, articleCount: totals.articleCount, statusesCount: totals.statusesCount, unreadCount: totals.unreadCount, starredCount: totals.starredCount)) { item in
						statsRow(item, isBold: true)
					}
				} header: {
					Text(NSLocalizedString("Totals", comment: "Totals section"))
				}
				.surfacePaletteRowBackground()
			}

			storageSummaryAndBulkSection
			vacuumSection
			largestStoredWorksSection

			Section {
			} footer: {
				helpFooter
			}
		}
		.surfacePaletteListBackground()
		.navigationTitle(NSLocalizedString("Library Stats & Storage", comment: "Library Stats & Storage screen title"))
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				Button {
					Task {
						await refresh()
					}
				} label: {
					Label(NSLocalizedString("Refresh", comment: "Refresh"), systemImage: "arrow.clockwise")
				}
				.disabled(isVacuuming || isClearingBulk)
			}
		}
		.alert(item: $pendingBulkAction) { action in
			Alert(
				title: Text(action.title),
				message: Text(action.message),
				primaryButton: .destructive(Text("Clear Stored Text")) {
					runBulkClear(action)
				},
				secondaryButton: .cancel()
			)
		}
		.task {
			await refresh()
		}
		.onReceive(NotificationCenter.default.publisher(for: .UserDidAddAccount)) { _ in
			Task { await refresh() }
		}
		.onReceive(NotificationCenter.default.publisher(for: .UserDidDeleteAccount)) { _ in
			Task { await refresh() }
		}
		.onReceive(NotificationCenter.default.publisher(for: .AccountStateDidChange)) { _ in
			Task { await refresh() }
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

	var totalDatabaseBytes: Int {
		rows.reduce(0) { $0 + $1.databaseSizeBytes }
	}

	var indexAndMetadataBytes: Int {
		max(0, totalDatabaseBytes - breakdown.totalStoredTextBytes - reclaimableBytes)
	}

	var storageSummaryAndBulkSection: some View {
		Section {
			HStack {
				Text(NSLocalizedString("Stored Work Text", comment: "Stored work text total label"))
				Spacer()
				Text(Self.formattedSize(breakdown.storedWorkTextBytes))
					.monospacedDigit()
					.fontWeight(.semibold)
			}

			if breakdown.pendingUpdateBytes > 0 {
				HStack {
					Text(NSLocalizedString("Pending Updates", comment: "Pending updates storage label"))
					Spacer()
					Text(Self.formattedSize(breakdown.pendingUpdateBytes))
						.foregroundStyle(.secondary)
						.monospacedDigit()
				}
			}

			if totalDatabaseBytes > 0 {
				HStack {
					Text(NSLocalizedString("Search Index, Metadata & Other DBs", comment: "Non-text database overhead label"))
					Spacer()
					Text(Self.formattedSize(indexAndMetadataBytes))
						.foregroundStyle(.secondary)
						.monospacedDigit()
				}
			}

			if reclaimableBytes > 0 {
				HStack {
					Text(NSLocalizedString("Reclaimable Free Space", comment: "Reclaimable SQLite freelist space row label"))
					Spacer()
					Text(Self.formattedSize(reclaimableBytes))
						.foregroundStyle(.secondary)
						.monospacedDigit()
				}
			}

			if breakdown.largeWorksOver1MBCount > 0 {
				Button {
					pendingBulkAction = .largeOver1MB(count: breakdown.largeWorksOver1MBCount, bytes: breakdown.largeWorksOver1MBBytes)
				} label: {
					HStack {
						Text("Clear Text for Works > 1 MB (\(breakdown.largeWorksOver1MBCount))")
						Spacer()
						Text(Self.formattedSize(breakdown.largeWorksOver1MBBytes))
							.foregroundStyle(.secondary)
							.monospacedDigit()
					}
				}
				.disabled(isClearingBulk || isVacuuming)
			}

			if breakdown.readUnprotectedWorksWithTextCount > 0 {
				Button {
					pendingBulkAction = .readUnprotected(count: breakdown.readUnprotectedWorksWithTextCount, bytes: breakdown.readUnprotectedWorksWithTextBytes)
				} label: {
					HStack {
						Text("Clear Text for Read Works (\(breakdown.readUnprotectedWorksWithTextCount))")
						Spacer()
						Text(Self.formattedSize(breakdown.readUnprotectedWorksWithTextBytes))
							.foregroundStyle(.secondary)
							.monospacedDigit()
					}
				}
				.disabled(isClearingBulk || isVacuuming)
			}

			if breakdown.orphanedWorksWithTextBytes > 0 {
				Button {
					pendingBulkAction = .orphaned(count: breakdown.orphanedWorksWithTextCount, bytes: breakdown.orphanedWorksWithTextBytes)
				} label: {
					HStack {
						Text("Clear Text for Orphaned Works (\(breakdown.orphanedWorksWithTextCount))")
						Spacer()
						Text(Self.formattedSize(breakdown.orphanedWorksWithTextBytes))
							.foregroundStyle(.secondary)
							.monospacedDigit()
					}
				}
				.disabled(isClearingBulk || isVacuuming)
			}

			if breakdown.orphanedWorksCount > 0, let onOpenOrphanedWorksShelf {
				Button {
					onOpenOrphanedWorksShelf()
				} label: {
					HStack {
						Text("Open Orphaned Works Shelf (\(breakdown.orphanedWorksCount))")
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
			if reclaimableBytes >= 1_000_000 || (didClearBulkSinceVacuum && reclaimableBytes > 0) {
				HStack {
					Text(NSLocalizedString("Reclaimable Space", comment: "Reclaimable SQLite freelist space row label"))
					Spacer()
					Text(Self.formattedSize(reclaimableBytes))
						.foregroundStyle(.secondary)
						.monospacedDigit()
				}
			}
			Button(NSLocalizedString("Vacuum Databases", comment: "Vacuum databases button")) {
				vacuum()
			}
			.frame(maxWidth: .infinity)
			.disabled(isVacuuming || isClearingBulk)
		} footer: {
			VStack(spacing: 8) {
				Text(NSLocalizedString("Reclaims free space inside SQLite after clearing stored text and may make databases faster.", comment: "Vacuum explanation"))
					.frame(maxWidth: .infinity, alignment: .center)
					.multilineTextAlignment(.center)
				ProgressView()
					.controlSize(.small)
					.opacity(isVacuuming ? 1 : 0)
			}
		}
		.surfacePaletteRowBackground()
	}

	@ViewBuilder
	var largestStoredWorksSection: some View {
		if !storageRows.isEmpty {
			Section {
				ForEach(storageRows, id: \.articleID) { row in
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
								await storageModel.clearContent(row)
								storageRows = storageModel.rows
								totalStoredTextSize = storageModel.totalStoredContentHTMLSize
								await refreshBreakdown()
							}
						} label: {
							Label("Clear Text", systemImage: "text.badge.minus")
						}
					}
				}
			} header: {
				Text("Largest Stored Works (Top \(storageRows.count))")
			} footer: {
				Text("Swipe left on a work to clear its stored text. Stubs and metadata are never deleted.")
			}
			.surfacePaletteRowBackground()
		}
	}

	var helpFooter: some View {
		Text("Databases adds up the sizes of each account's work, shelf-settings, and sync-queue databases. Some counts can look out of step with the main window (for example, orphaned works that are no longer on any shelf), which is expected.", comment: "Account Stats explainer")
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

	func refresh() async {
		async let statsRefresh: Void = statsModel.refresh()
		async let storageRefresh: Void = storageModel.refresh()
		_ = await (statsRefresh, storageRefresh)
		rows = statsModel.sortedAccountStats
		totals = statsModel.totals
		storageRows = storageModel.rows
		totalStoredTextSize = storageModel.totalStoredContentHTMLSize
		await refreshBreakdown()
	}

	func refreshBreakdown() async {
		var totalText = 0
		var pendingBytes = 0
		var largeCount = 0
		var largeBytes = 0
		var readCount = 0
		var readBytes = 0
		var orphanCount = 0
		var orphanWithTextCount = 0
		var orphanBytes = 0
		var totalReclaimableBytes = 0

		for account in AccountManager.shared.sortedAccounts {
			let b = await account.fetchStorageBreakdownAsync()
			let freelist = await account.fetchDatabaseFreelistInfoAsync()
			totalReclaimableBytes += freelist.reclaimableBytes
			totalText += b.totalStoredTextBytes
			pendingBytes += b.pendingUpdateBytes
			largeCount += b.largeWorksOver1MBCount
			largeBytes += b.largeWorksOver1MBBytes
			readCount += b.readUnprotectedWorksWithTextCount
			readBytes += b.readUnprotectedWorksWithTextBytes
			orphanCount += b.orphanedWorksCount
			orphanWithTextCount += b.orphanedWorksWithTextCount
			orphanBytes += b.orphanedWorksWithTextBytes
		}

		breakdown = StorageBreakdown(
			totalStoredTextBytes: totalText,
			pendingUpdateBytes: pendingBytes,
			largeWorksOver1MBCount: largeCount,
			largeWorksOver1MBBytes: largeBytes,
			readUnprotectedWorksWithTextCount: readCount,
			readUnprotectedWorksWithTextBytes: readBytes,
			orphanedWorksCount: orphanCount,
			orphanedWorksWithTextCount: orphanWithTextCount,
			orphanedWorksWithTextBytes: orphanBytes
		)
		reclaimableBytes = totalReclaimableBytes
	}

	private func runBulkClear(_ action: BulkClearAction) {
		guard !isClearingBulk else { return }
		isClearingBulk = true
		Task {
			for account in AccountManager.shared.sortedAccounts {
				switch action {
				case .largeOver1MB:
					_ = await account.clearContentForWorksAboveSize(1_000_000)
				case .readUnprotected:
					_ = await account.clearContentForReadUnprotectedWorks()
				case .orphaned:
					_ = await account.clearContentForOrphanedWorks()
				}
			}
			isClearingBulk = false
			didClearBulkSinceVacuum = true
			await refresh()
		}
	}

	func vacuum() {
		guard !isVacuuming else {
			return
		}
		isVacuuming = true
		Task {
			await (UIApplication.shared.delegate as? AppDelegate)?.vacuumAllDatabases()
			didClearBulkSinceVacuum = false
			isVacuuming = false
			await refresh()
		}
	}

	static func formattedNumber(_ value: Int) -> String {
		value.formatted(.number)
	}

	nonisolated static func formattedSize(_ bytes: Int) -> String {
		Int64(bytes).formatted(.byteCount(style: .file))
	}
}
