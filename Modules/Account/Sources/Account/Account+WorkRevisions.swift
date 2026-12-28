//
//  Account+WorkRevisions.swift
//  Account
//
//  Scoped AccountWorkRevisionsStore facade for work freshness, content
//  revisions, and metadata revisions.
//

import Foundation
import Articles
import ArticlesDatabase
import AO3Kit

@MainActor
public final class AccountWorkRevisionsStore {

	private let database: ArticlesDatabase

	init(database: ArticlesDatabase) {
		self.database = database
	}

	public func fetchWorkFreshnessAsync(forArticleID articleID: String) async -> WorkFreshnessInfo? {
		await database.workRevisions.fetchWorkFreshnessAsync(workID: articleID)
	}

	public func fetchWorkHistorySummaryAsync(forArticleID articleID: String) async -> WorkHistorySummary {
		await database.workRevisions.fetchWorkHistorySummaryAsync(workID: articleID)
	}

	public func fetchWorkRevisionsAsync(forArticleID articleID: String) async -> [WorkRevisionRecord] {
		await database.workRevisions.fetchWorkRevisionsAsync(workID: articleID)
	}

	public func fetchWorkMetadataRevisionsAsync(forArticleID articleID: String) async -> [WorkMetadataRevisionRecord] {
		await database.workRevisions.fetchWorkMetadataRevisionsAsync(workID: articleID)
	}

	public func fetchLatestWorkMetadataRevisionAsync(forArticleID articleID: String) async -> WorkMetadataRevisionRecord? {
		await database.workRevisions.fetchLatestWorkMetadataRevisionAsync(workID: articleID)
	}

	public func recordWorkCheckTimestamps(
		forArticleID articleID: String,
		metadataCheckedAt: Date? = nil,
		contentCheckedAt: Date? = nil,
		contentFetchedAt: Date? = nil,
		contentChangedAt: Date? = nil,
		activeContentHash: String? = nil,
		activeContentSource: String? = nil,
		chapterHashesJSON: String? = nil
	) async {
		await database.workRevisions.recordWorkCheckTimestamps(
			workID: articleID,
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
		forArticleID articleID: String,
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
		await database.workRevisions.saveWorkRevision(
			workID: articleID,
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
		forArticleID articleID: String,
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
		await database.workRevisions.archiveCurrentContentAsRevision(
			workID: articleID,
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
		forArticleID articleID: String,
		source: String,
		metadataHash: String,
		changeSummary: String?,
		metadataJSON: String,
		observedAt: Date = Date()
	) async -> Bool {
		await database.workRevisions.recordMetadataRevision(
			workID: articleID,
			source: source,
			metadataHash: metadataHash,
			changeSummary: changeSummary,
			metadataJSON: metadataJSON,
			observedAt: observedAt
		)
	}

	public func switchActiveRevision(
		forArticleID articleID: String,
		revisionID: String,
		markAsUserSelected: Bool,
		outgoingChangeSummary: String? = nil,
		outgoingStatus: String = "archived",
		now: Date = Date()
	) async -> Bool {
		let switched = await database.workRevisions.switchActiveRevision(
			workID: articleID,
			revisionID: revisionID,
			markAsUserSelected: markAsUserSelected,
			outgoingChangeSummary: outgoingChangeSummary,
			outgoingStatus: outgoingStatus,
			now: now
		)
		if switched {
			NotificationCenter.default.postOnMainThread(
				name: .ao3ChapterFetchDidComplete,
				object: nil,
				userInfo: [AO3ChapterFetchUserInfoKey.articleID: articleID]
			)
		}
		return switched
	}

	public func deleteWorkRevision(forArticleID articleID: String, revisionID: String) async -> Bool {
		await database.workRevisions.deleteWorkRevision(workID: articleID, revisionID: revisionID)
	}

	public func pruneUnprotectedWorkRevisionsAsync() async -> (deletedCount: Int, freedBytes: Int64) {
		await database.workRevisions.pruneUnprotectedWorkRevisionsAsync()
	}

	public func fetchRegressedWorkIDsAsync() async -> Set<String> {
		await database.workRevisions.fetchRegressedWorkIDsAsync()
	}
}

public extension Account {
	/// Scoped facade for work freshness, content revisions, and metadata revisions.
	var workRevisions: AccountWorkRevisionsStore {
		AccountWorkRevisionsStore(database: database)
	}
}
