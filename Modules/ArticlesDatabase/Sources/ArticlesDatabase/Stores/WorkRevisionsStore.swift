//
//  WorkRevisionsStore.swift
//  ArticlesDatabase
//
//  Scoped domain store for work freshness, content revisions, and metadata
//  revisions in ArticlesDatabase.
//

import Foundation
import Articles

@MainActor
public protocol WorkRevisionsStoring: Sendable {
	func fetchWorkFreshnessAsync(workID: String) async -> WorkFreshnessInfo?
	func fetchWorkHistorySummaryAsync(workID: String) async -> WorkHistorySummary
	func fetchWorkRevisionsAsync(workID: String) async -> [WorkRevisionRecord]
	func fetchWorkMetadataRevisionsAsync(workID: String) async -> [WorkMetadataRevisionRecord]
	func fetchLatestWorkMetadataRevisionAsync(workID: String) async -> WorkMetadataRevisionRecord?

	func recordWorkCheckTimestamps(
		workID: String,
		metadataCheckedAt: Date?,
		contentCheckedAt: Date?,
		contentFetchedAt: Date?,
		contentChangedAt: Date?,
		activeContentHash: String?,
		activeContentSource: String?,
		chapterHashesJSON: String?
	) async

	func saveWorkRevision(
		workID: String,
		source: String,
		status: String,
		contentHash: String,
		firstSeenAt: Date,
		lastSeenAt: Date,
		wordCount: Int?,
		chapterCount: Int?,
		isProtected: Bool,
		changeSummary: String?,
		chapterHashesJSON: String?,
		contentHTML: String
	) async

	func archiveCurrentContentAsRevision(
		workID: String,
		outgoingStatus: String,
		outgoingChangeSummary: String?,
		outgoingIsProtected: Bool,
		outgoingWordCount: Int?,
		outgoingChapterCount: Int?,
		incomingContentHTML: String,
		incomingContentHash: String,
		incomingSource: String,
		incomingChapterHashesJSON: String?,
		incomingWordCount: Int?,
		incomingChapterCount: Int?,
		now: Date
	) async

	func recordMetadataRevision(
		workID: String,
		source: String,
		metadataHash: String,
		changeSummary: String?,
		metadataJSON: String,
		observedAt: Date
	) async -> Bool

	func switchActiveRevision(
		workID: String,
		revisionID: String,
		markAsUserSelected: Bool,
		outgoingChangeSummary: String?,
		outgoingStatus: String,
		now: Date
	) async -> Bool

	func deleteWorkRevision(workID: String, revisionID: String) async -> Bool
	func pruneUnprotectedWorkRevisionsAsync() async -> (deletedCount: Int, freedBytes: Int64)
	func fetchRegressedWorkIDsAsync() async -> Set<String>
}

public extension WorkRevisionsStoring {

	func recordWorkCheckTimestamps(
		workID: String,
		metadataCheckedAt: Date? = nil,
		contentCheckedAt: Date? = nil,
		contentFetchedAt: Date? = nil,
		contentChangedAt: Date? = nil,
		activeContentHash: String? = nil,
		activeContentSource: String? = nil,
		chapterHashesJSON: String? = nil
	) async {
		await recordWorkCheckTimestamps(
			workID: workID,
			metadataCheckedAt: metadataCheckedAt,
			contentCheckedAt: contentCheckedAt,
			contentFetchedAt: contentFetchedAt,
			contentChangedAt: contentChangedAt,
			activeContentHash: activeContentHash,
			activeContentSource: activeContentSource,
			chapterHashesJSON: chapterHashesJSON
		)
	}

	func archiveCurrentContentAsRevision(
		workID: String,
		outgoingStatus: String = "archived",
		outgoingChangeSummary: String?,
		outgoingIsProtected: Bool,
		outgoingWordCount: Int?,
		outgoingChapterCount: Int?,
		incomingContentHTML: String,
		incomingContentHash: String,
		incomingSource: String,
		incomingChapterHashesJSON: String?,
		incomingWordCount: Int?,
		incomingChapterCount: Int?,
		now: Date = Date()
	) async {
		await archiveCurrentContentAsRevision(
			workID: workID,
			outgoingStatus: outgoingStatus,
			outgoingChangeSummary: outgoingChangeSummary,
			outgoingIsProtected: outgoingIsProtected,
			outgoingWordCount: outgoingWordCount,
			outgoingChapterCount: outgoingChapterCount,
			incomingContentHTML: incomingContentHTML,
			incomingContentHash: incomingContentHash,
			incomingSource: incomingSource,
			incomingChapterHashesJSON: incomingChapterHashesJSON,
			incomingWordCount: incomingWordCount,
			incomingChapterCount: incomingChapterCount,
			now: now
		)
	}

	func recordMetadataRevision(
		workID: String,
		source: String,
		metadataHash: String,
		changeSummary: String?,
		metadataJSON: String,
		observedAt: Date = Date()
	) async -> Bool {
		await recordMetadataRevision(
			workID: workID,
			source: source,
			metadataHash: metadataHash,
			changeSummary: changeSummary,
			metadataJSON: metadataJSON,
			observedAt: observedAt
		)
	}

	func switchActiveRevision(
		workID: String,
		revisionID: String,
		markAsUserSelected: Bool,
		outgoingChangeSummary: String? = nil,
		outgoingStatus: String = "archived",
		now: Date = Date()
	) async -> Bool {
		await switchActiveRevision(
			workID: workID,
			revisionID: revisionID,
			markAsUserSelected: markAsUserSelected,
			outgoingChangeSummary: outgoingChangeSummary,
			outgoingStatus: outgoingStatus,
			now: now
		)
	}
}

@MainActor
public final class WorkRevisionsStore: WorkRevisionsStoring {

	private let database: ArticlesDatabase

	init(database: ArticlesDatabase) {
		self.database = database
	}

	public func fetchWorkFreshnessAsync(workID: String) async -> WorkFreshnessInfo? {
		await database.fetchWorkFreshnessAsync(workID: workID)
	}

	public func fetchWorkHistorySummaryAsync(workID: String) async -> WorkHistorySummary {
		await database.fetchWorkHistorySummaryAsync(workID: workID)
	}

	public func fetchWorkRevisionsAsync(workID: String) async -> [WorkRevisionRecord] {
		await database.fetchWorkRevisionsAsync(workID: workID)
	}

	public func fetchWorkMetadataRevisionsAsync(workID: String) async -> [WorkMetadataRevisionRecord] {
		await database.fetchWorkMetadataRevisionsAsync(workID: workID)
	}

	public func fetchLatestWorkMetadataRevisionAsync(workID: String) async -> WorkMetadataRevisionRecord? {
		await database.fetchLatestWorkMetadataRevisionAsync(workID: workID)
	}

	public func recordWorkCheckTimestamps(
		workID: String,
		metadataCheckedAt: Date? = nil,
		contentCheckedAt: Date? = nil,
		contentFetchedAt: Date? = nil,
		contentChangedAt: Date? = nil,
		activeContentHash: String? = nil,
		activeContentSource: String? = nil,
		chapterHashesJSON: String? = nil
	) async {
		await database.recordWorkCheckTimestamps(
			workID: workID,
			metadataCheckedAt: metadataCheckedAt,
			contentCheckedAt: contentCheckedAt,
			contentFetchedAt: contentFetchedAt,
			contentChangedAt: contentChangedAt,
			activeContentHash: activeContentHash,
			activeContentSource: activeContentSource,
			chapterHashesJSON: chapterHashesJSON
		)
	}

	public func saveWorkRevision(
		workID: String,
		source: String,
		status: String,
		contentHash: String,
		firstSeenAt: Date,
		lastSeenAt: Date,
		wordCount: Int?,
		chapterCount: Int?,
		isProtected: Bool,
		changeSummary: String?,
		chapterHashesJSON: String?,
		contentHTML: String
	) async {
		await database.saveWorkRevision(
			workID: workID,
			source: source,
			status: status,
			contentHash: contentHash,
			firstSeenAt: firstSeenAt,
			lastSeenAt: lastSeenAt,
			wordCount: wordCount,
			chapterCount: chapterCount,
			isProtected: isProtected,
			changeSummary: changeSummary,
			chapterHashesJSON: chapterHashesJSON,
			contentHTML: contentHTML
		)
	}

	public func archiveCurrentContentAsRevision(
		workID: String,
		outgoingStatus: String = "archived",
		outgoingChangeSummary: String?,
		outgoingIsProtected: Bool,
		outgoingWordCount: Int?,
		outgoingChapterCount: Int?,
		incomingContentHTML: String,
		incomingContentHash: String,
		incomingSource: String,
		incomingChapterHashesJSON: String?,
		incomingWordCount: Int?,
		incomingChapterCount: Int?,
		now: Date = Date()
	) async {
		await database.archiveCurrentContentAsRevision(
			workID: workID,
			outgoingStatus: outgoingStatus,
			outgoingChangeSummary: outgoingChangeSummary,
			outgoingIsProtected: outgoingIsProtected,
			outgoingWordCount: outgoingWordCount,
			outgoingChapterCount: outgoingChapterCount,
			incomingContentHTML: incomingContentHTML,
			incomingContentHash: incomingContentHash,
			incomingSource: incomingSource,
			incomingChapterHashesJSON: incomingChapterHashesJSON,
			incomingWordCount: incomingWordCount,
			incomingChapterCount: incomingChapterCount,
			now: now
		)
	}

	public func recordMetadataRevision(
		workID: String,
		source: String,
		metadataHash: String,
		changeSummary: String?,
		metadataJSON: String,
		observedAt: Date = Date()
	) async -> Bool {
		await database.recordMetadataRevision(
			workID: workID,
			source: source,
			metadataHash: metadataHash,
			changeSummary: changeSummary,
			metadataJSON: metadataJSON,
			observedAt: observedAt
		)
	}

	public func switchActiveRevision(
		workID: String,
		revisionID: String,
		markAsUserSelected: Bool,
		outgoingChangeSummary: String? = nil,
		outgoingStatus: String = "archived",
		now: Date = Date()
	) async -> Bool {
		await database.switchActiveRevision(
			workID: workID,
			revisionID: revisionID,
			markAsUserSelected: markAsUserSelected,
			outgoingChangeSummary: outgoingChangeSummary,
			outgoingStatus: outgoingStatus,
			now: now
		)
	}

	public func deleteWorkRevision(workID: String, revisionID: String) async -> Bool {
		await database.deleteWorkRevision(workID: workID, revisionID: revisionID)
	}

	public func pruneUnprotectedWorkRevisionsAsync() async -> (deletedCount: Int, freedBytes: Int64) {
		await database.pruneUnprotectedWorkRevisionsAsync()
	}

	public func fetchRegressedWorkIDsAsync() async -> Set<String> {
		await database.fetchRegressedWorkIDsAsync()
	}
}

public extension ArticlesDatabase {
	/// Scoped facade for work freshness, content revisions, and metadata revisions.
	var workRevisions: WorkRevisionsStore {
		WorkRevisionsStore(database: self)
	}
}
