//
//  AccountStatsScreenViewModel.swift
//  NetNewsWire-iOS
//
//  Screen-level ViewModel for AccountStatsView, owning stats/storage loading,
//  storage breakdown aggregation, FTS indexing lifecycle, bulk text clearing,
//  and database vacuum coordination.
//

import Foundation
import SwiftUI
import Account
import ArticlesDatabase
import AO3Kit

@MainActor
final class AccountStatsScreenViewModel: ObservableObject {

	struct InsufficientSpaceInfo: Identifiable, Equatable {
		let id = UUID()
		let requiredBytes: Int64
		let availableBytes: Int64
	}

	enum BulkClearAction: Identifiable {
		case largeOver1MB(count: Int, bytes: Int)
		case readUnprotected(count: Int, bytes: Int)
		case orphaned(count: Int, bytes: Int)
		case archivedRevisions(count: Int, bytes: Int)

		var id: String {
			switch self {
			case .largeOver1MB: return "largeOver1MB"
			case .readUnprotected: return "readUnprotected"
			case .orphaned: return "orphaned"
			case .archivedRevisions: return "archivedRevisions"
			}
		}

		var title: String {
			switch self {
			case .largeOver1MB:
				return NSLocalizedString("Clear Stored Text (> 1 MB)", comment: "Bulk clear title")
			case .readUnprotected:
				return NSLocalizedString("Clear Stored Text for Read Works", comment: "Bulk clear title")
			case .orphaned:
				return NSLocalizedString("Clear Stored Text for Unshelved Works", comment: "Bulk clear title")
			case .archivedRevisions:
				return NSLocalizedString("Clear Archived Work Versions", comment: "Bulk clear title")
			}
		}

		var message: String {
			switch self {
			case .largeOver1MB(let count, let bytes):
				return "Clears stored text from \(count) work(s) over 1 MB (\(AccountStatsView.formattedSize(bytes))). Work metadata, reading progress, stars, loves, and annotations are never deleted, and text can be re-fetched later."
			case .readUnprotected(let count, let bytes):
				return "Clears stored text from \(count) read work(s) that are not starred or loved (\(AccountStatsView.formattedSize(bytes))). Work metadata, reading progress, and annotations are never deleted."
			case .orphaned(let count, let bytes):
				return "Clears stored text from \(count) unshelved work(s) not currently on any shelf (\(AccountStatsView.formattedSize(bytes))). Work entries and metadata are never deleted."
			case .archivedRevisions(let count, let bytes):
				return "Deletes \(count) archived work version(s) (\(AccountStatsView.formattedSize(bytes))). Active work text, protected Ambrosia copies, and metadata history are preserved."
			}
		}
	}

	struct AggregatedBreakdown: Equatable {
		let breakdown: StorageBreakdown
		let reclaimableBytes: Int
		let ftsIndexedCount: Int
		let ftsTotalCount: Int
		let approximateFTSBytes: Int
	}

	private let statsModel: AccountStatsViewModel
	private let storageModel: ManageStorageViewModel
	private let accountsProvider: () -> [Account]
	private let maintenanceCoordinator: DatabaseMaintenanceCoordinator

	@Published private(set) var rows = [AccountStatsRowData]()
	@Published private(set) var totals: AccountStatsTotals?
	@Published private(set) var storageRows = [ManageStorageRowData]()
	@Published private(set) var totalStoredTextSize = 0
	@Published private(set) var breakdown = StorageBreakdown.empty
	@Published private(set) var reclaimableBytes = 0
	@Published private(set) var didClearBulkSinceVacuum = false
	@Published private(set) var isVacuuming = false
	@Published private(set) var isClearingBulk = false
	@Published var pendingBulkAction: BulkClearAction?
	@Published var isFTSEnabled = FullTextSearchPreference.isEnabled
	@Published private(set) var ftsIndexedCount = 0
	@Published private(set) var ftsTotalCount = 0
	@Published private(set) var approximateFTSBytes = 0
	@Published var isShowingDisableFTSConfirmation = false
	@Published var insufficientSpaceInfo: InsufficientSpaceInfo?
	@Published private(set) var isBusyWithFTSAction = false

	init(
		statsModel: AccountStatsViewModel = AccountStatsViewModel(),
		storageModel: ManageStorageViewModel = ManageStorageViewModel(),
		maintenanceCoordinator: DatabaseMaintenanceCoordinator = .shared,
		accountsProvider: @escaping () -> [Account] = { AccountManager.shared.sortedAccounts }
	) {
		self.statsModel = statsModel
		self.storageModel = storageModel
		self.maintenanceCoordinator = maintenanceCoordinator
		self.accountsProvider = accountsProvider
	}

	var totalDatabaseBytes: Int {
		rows.reduce(0) { $0 + $1.databaseSizeBytes }
	}

	var isAnyMaintenanceActive: Bool {
		isVacuuming || isClearingBulk || isBusyWithFTSAction || maintenanceCoordinator.isMaintenanceInProgress
	}

	var metadataAndOtherDBsBytes: Int {
		Self.computeMetadataAndOtherDBsBytes(
			totalDatabaseBytes: totalDatabaseBytes,
			breakdown: breakdown,
			reclaimableBytes: reclaimableBytes,
			isFTSEnabled: isFTSEnabled,
			approximateFTSBytes: approximateFTSBytes
		)
	}

	nonisolated static func computeMetadataAndOtherDBsBytes(
		totalDatabaseBytes: Int,
		breakdown: StorageBreakdown,
		reclaimableBytes: Int,
		isFTSEnabled: Bool,
		approximateFTSBytes: Int
	) -> Int {
		let ftsDeduction = isFTSEnabled ? approximateFTSBytes : 0
		return max(0, totalDatabaseBytes - breakdown.totalStoredTextBytes - breakdown.archivedRevisionsBytes - reclaimableBytes - ftsDeduction)
	}

	nonisolated static func aggregateBreakdown(
		_ samples: [(breakdown: StorageBreakdown, reclaimableBytes: Int, ftsStatus: FTSIndexStatus)]
	) -> AggregatedBreakdown {
		var totalText = 0
		var pendingBytes = 0
		var largeCount = 0
		var largeBytes = 0
		var readCount = 0
		var readBytes = 0
		var orphanCount = 0
		var orphanWithTextCount = 0
		var orphanBytes = 0
		var archivedRevBytes = 0
		var unprotectedRevCount = 0
		var unprotectedRevBytes = 0
		var totalReclaimableBytes = 0
		var totalFTSIndexed = 0
		var totalFTSWorks = 0
		var totalApproximateFTSBytes = 0

		for sample in samples {
			let b = sample.breakdown
			totalReclaimableBytes += sample.reclaimableBytes
			totalFTSIndexed += sample.ftsStatus.indexedWorkCount
			totalFTSWorks += sample.ftsStatus.totalWorkCount
			totalApproximateFTSBytes += sample.ftsStatus.approximateIndexSizeBytes
			totalText += b.totalStoredTextBytes
			pendingBytes += b.pendingUpdateBytes
			largeCount += b.largeWorksOver1MBCount
			largeBytes += b.largeWorksOver1MBBytes
			readCount += b.readUnprotectedWorksWithTextCount
			readBytes += b.readUnprotectedWorksWithTextBytes
			orphanCount += b.orphanedWorksCount
			orphanWithTextCount += b.orphanedWorksWithTextCount
			orphanBytes += b.orphanedWorksWithTextBytes
			archivedRevBytes += b.archivedRevisionsBytes
			unprotectedRevCount += b.unprotectedRevisionsCount
			unprotectedRevBytes += b.unprotectedRevisionsBytes
		}

		return AggregatedBreakdown(
			breakdown: StorageBreakdown(
				totalStoredTextBytes: totalText,
				pendingUpdateBytes: pendingBytes,
				largeWorksOver1MBCount: largeCount,
				largeWorksOver1MBBytes: largeBytes,
				readUnprotectedWorksWithTextCount: readCount,
				readUnprotectedWorksWithTextBytes: readBytes,
				orphanedWorksCount: orphanCount,
				orphanedWorksWithTextCount: orphanWithTextCount,
				orphanedWorksWithTextBytes: orphanBytes,
				archivedRevisionsBytes: archivedRevBytes,
				unprotectedRevisionsCount: unprotectedRevCount,
				unprotectedRevisionsBytes: unprotectedRevBytes
			),
			reclaimableBytes: totalReclaimableBytes,
			ftsIndexedCount: totalFTSIndexed,
			ftsTotalCount: totalFTSWorks,
			approximateFTSBytes: totalApproximateFTSBytes
		)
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
		var samples: [(breakdown: StorageBreakdown, reclaimableBytes: Int, ftsStatus: FTSIndexStatus)] = []
		for account in accountsProvider() {
			let b = await account.fetchStorageBreakdownAsync()
			let freelist = await account.fetchDatabaseFreelistInfoAsync()
			let ftsStatus = await account.fetchFTSIndexStatusAsync()
			samples.append((b, freelist.reclaimableBytes, ftsStatus))
		}

		let aggregated = Self.aggregateBreakdown(samples)
		breakdown = aggregated.breakdown
		reclaimableBytes = aggregated.reclaimableBytes
		ftsIndexedCount = aggregated.ftsIndexedCount
		ftsTotalCount = aggregated.ftsTotalCount
		approximateFTSBytes = aggregated.approximateFTSBytes
		isFTSEnabled = FullTextSearchPreference.isEnabled
	}

	func clearStorageRow(_ row: ManageStorageRowData) async {
		await storageModel.clearContent(row)
		storageRows = storageModel.rows
		totalStoredTextSize = storageModel.totalStoredContentHTMLSize
		await refreshBreakdown()
	}

	func handleFTSSettingDidChange() {
		isFTSEnabled = FullTextSearchPreference.isEnabled
		Task { await refreshBreakdown() }
	}

	func disableFTS(vacuum: Bool) {
		guard !isAnyMaintenanceActive else { return }
		isBusyWithFTSAction = true
		Task {
			defer { isBusyWithFTSAction = false }
			do {
				try await maintenanceCoordinator.withMaintenance(
					kind: .compactAndVacuum,
					detail: vacuum ? "Removing & compacting search index" : "Removing search index"
				) {
					for account in accountsProvider() {
						try await account.disableFullTextSearchAsync(vacuum: vacuum) {
							Task { @MainActor in
								FullTextSearchPreference.isEnabled = false
								self.isFTSEnabled = false
							}
						}
					}
				}
				FullTextSearchPreference.isEnabled = false
				isFTSEnabled = false
				await refresh()
			} catch let error as FTSDisableError {
				switch error {
				case .insufficientDiskSpaceForVacuum(let requiredBytes, let availableBytes):
					insufficientSpaceInfo = InsufficientSpaceInfo(requiredBytes: requiredBytes, availableBytes: availableBytes)
				}
			} catch {
				// Leave preference unchanged on unexpected failure.
			}
		}
	}

	func enableAndRebuildFTS() {
		guard !isAnyMaintenanceActive else { return }
		FullTextSearchPreference.isEnabled = true
		isFTSEnabled = true
		Task {
			let accounts = accountsProvider()
			await maintenanceCoordinator.withMaintenance(
				kind: .ftsRebuild,
				detail: "Rebuilding full-text search index",
				onCancel: {
					Task { @MainActor in
						for account in self.accountsProvider() {
							account.pauseFullTextSearchRebuild()
						}
					}
				},
				work: {
					var completedBeforeCurrent = 0
					var grandTotal = 0
					for account in accounts {
						let status = await account.fetchFTSIndexStatusAsync()
						grandTotal += status.totalWorkCount
					}
					self.ftsTotalCount = grandTotal
					for account in accounts {
						let baseOffset = completedBeforeCurrent
						let totalSnapshot = grandTotal
						await account.enableAndRebuildFullTextSearchAsync(runRebuild: true) { indexed, _ in
							Task { @MainActor in
								self.ftsIndexedCount = baseOffset + indexed
								self.ftsTotalCount = max(totalSnapshot, baseOffset + indexed)
							}
						}
						let afterStatus = await account.fetchFTSIndexStatusAsync()
						completedBeforeCurrent += afterStatus.indexedWorkCount
					}
				}
			)
			await refresh()
		}
	}

	func pauseFTSRebuild() {
		for account in accountsProvider() {
			account.pauseFullTextSearchRebuild()
		}
	}

	func runBulkClear(_ action: BulkClearAction) {
		guard !isClearingBulk else { return }
		isClearingBulk = true
		Task {
			for account in accountsProvider() {
				switch action {
				case .largeOver1MB:
					_ = await account.clearContentForWorksAboveSize(1_000_000)
				case .readUnprotected:
					_ = await account.clearContentForReadUnprotectedWorks()
				case .orphaned:
					_ = await account.clearContentForOrphanedWorks()
				case .archivedRevisions:
					_ = await account.workRevisions.pruneUnprotectedWorkRevisionsAsync()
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
			await maintenanceCoordinator.withMaintenance(kind: .compactAndVacuum, detail: "Manual Vacuum") {
				await AccountManager.shared.vacuumAccountDatabases()
			}
			didClearBulkSinceVacuum = false
			isVacuuming = false
			await refresh()
		}
	}
}
