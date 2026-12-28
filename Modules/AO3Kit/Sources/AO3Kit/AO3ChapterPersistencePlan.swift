//
//  AO3ChapterPersistencePlan.swift
//  AO3Kit
//
//  Pure persistence-decision value type and planner for a successful AO3
//  full-work chapter fetch, separated from Account's AO3ChapterFetcher so
//  every branch (regression hold, unchanged refresh, pure chapter append,
//  pinned edit, unpinned edit with archive, and initial fetch) is unit
//  testable without SQLite, ActivityLog, or notifications.
//

import Foundation

public enum AO3ChapterPersistencePlan: Equatable, Sendable {
	case saveRegressedRevision(reason: String, isAmbrosiaItem: Bool)
	case updateUnchanged(activeContentSource: String)
	case applyChapterAppend(archiveAmbrosiaBaseline: Bool)
	case savePinnedEditRevision(changeSummary: String)
	case archiveAndApplyEdit(outgoingChangeSummary: String, outgoingIsProtected: Bool)
	case applyInitialFetch
}

extension AO3FetchPolicy {

	/// Computes the exact persistence action `AO3ChapterFetcher.finishSuccessfulFetch`
	/// should execute for an incoming extraction given the article's stored state.
	public static func planPersistence(
		existingHasContent: Bool,
		isAmbrosiaItem: Bool,
		activeContentSource: String?,
		isRevisionPinned: Bool,
		storedContentHash: String?,
		storedChapterFingerprints: [AO3ChapterFingerprint],
		storedWordCount: Int?,
		incoming: AO3ChapterExtractionResult
	) -> AO3ChapterPersistencePlan {
		guard existingHasContent && !storedChapterFingerprints.isEmpty else {
			return .applyInitialFetch
		}

		let comparison = compareContent(
			storedContentHash: storedContentHash,
			storedChapterFingerprints: storedChapterFingerprints,
			storedWordCount: storedWordCount,
			incoming: incoming
		)

		switch comparison {
		case .regressed(let reason, _, _):
			return .saveRegressedRevision(reason: reason, isAmbrosiaItem: isAmbrosiaItem)

		case .unchanged:
			let resolvedSource = activeContentSource ?? (isAmbrosiaItem ? "ambrosia" : "ao3")
			return .updateUnchanged(activeContentSource: resolvedSource)

		case .pureChapterAppend:
			let isAmbrosiaBaseline = (activeContentSource == "ambrosia")
				|| (activeContentSource == nil && isAmbrosiaItem)
			return .applyChapterAppend(archiveAmbrosiaBaseline: isAmbrosiaBaseline)

		case .existingChaptersEdited(let changedChapters, let addedCount, let wordDelta):
			if isRevisionPinned {
				let summary = editChangeSummary(
					changedChapterNumbers: changedChapters,
					addedCount: addedCount,
					wordDelta: wordDelta,
					prefix: "Newer AO3 version:"
				)
				return .savePinnedEditRevision(changeSummary: summary)
			} else {
				let summary = editChangeSummary(
					changedChapterNumbers: changedChapters,
					addedCount: addedCount,
					wordDelta: wordDelta
				)
				let outgoingIsAmbrosia = (activeContentSource == "ambrosia")
					|| (activeContentSource == nil && isAmbrosiaItem)
				return .archiveAndApplyEdit(
					outgoingChangeSummary: outgoingIsAmbrosia ? "Original Ambrosia import" : summary,
					outgoingIsProtected: outgoingIsAmbrosia
				)
			}
		}
	}
}
