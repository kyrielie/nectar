//
//  Account+WorkRevisions.swift
//  Account
//
//  Public forwarding seam exposing Schema v7 work revision history,
//  dated metadata snapshots, freshness timestamps, and atomic version
//  switching to the iOS app target.
//

import Foundation
import Articles
import ArticlesDatabase
import AO3Kit

public extension Account {

	func fetchWorkFreshnessAsync(forArticleID articleID: String) async -> WorkFreshnessInfo? {
		await database.fetchWorkFreshnessAsync(workID: articleID)
	}

	func fetchWorkHistorySummaryAsync(forArticleID articleID: String) async -> WorkHistorySummary {
		await database.fetchWorkHistorySummaryAsync(workID: articleID)
	}

	func fetchWorkRevisionsAsync(forArticleID articleID: String) async -> [WorkRevisionRecord] {
		await database.fetchWorkRevisionsAsync(workID: articleID)
	}

	func fetchWorkMetadataRevisionsAsync(forArticleID articleID: String) async -> [WorkMetadataRevisionRecord] {
		await database.fetchWorkMetadataRevisionsAsync(workID: articleID)
	}

	func fetchLatestWorkMetadataRevisionAsync(forArticleID articleID: String) async -> WorkMetadataRevisionRecord? {
		await database.fetchLatestWorkMetadataRevisionAsync(workID: articleID)
	}

	func recordWorkCheckTimestamps(
		forArticleID articleID: String,
		metadataCheckedAt: Date? = nil,
		contentCheckedAt: Date? = nil,
		contentFetchedAt: Date? = nil,
		contentChangedAt: Date? = nil,
		activeContentHash: String? = nil,
		activeContentSource: String? = nil,
		chapterHashesJSON: String? = nil
	) async {
		await database.recordWorkCheckTimestamps(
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

	func saveWorkRevision(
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
		await database.saveWorkRevision(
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

	func archiveCurrentContentAsRevision(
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
		await database.archiveCurrentContentAsRevision(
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

	@discardableResult
	func recordMetadataRevision(
		forArticleID articleID: String,
		source: String,
		metadataHash: String,
		changeSummary: String?,
		metadataJSON: String,
		observedAt: Date = Date()
	) async -> Bool {
		await database.recordMetadataRevision(
			workID: articleID,
			source: source,
			metadataHash: metadataHash,
			changeSummary: changeSummary,
			metadataJSON: metadataJSON,
			observedAt: observedAt
		)
	}

	@discardableResult
	func switchActiveRevision(
		forArticleID articleID: String,
		revisionID: String,
		markAsUserSelected: Bool,
		outgoingChangeSummary: String? = nil,
		outgoingStatus: String = "archived"
	) async -> Bool {
		let switched = await database.switchActiveRevision(
			workID: articleID,
			revisionID: revisionID,
			markAsUserSelected: markAsUserSelected,
			outgoingChangeSummary: outgoingChangeSummary,
			outgoingStatus: outgoingStatus
		)
		if switched {
			NotificationCenter.default.postOnMainThread(
				name: .ao3ChapterFetchDidComplete,
				object: self,
				userInfo: [AO3ChapterFetchUserInfoKey.articleID: articleID]
			)
		}
		return switched
	}

	@discardableResult
	func deleteWorkRevision(forArticleID articleID: String, revisionID: String) async -> Bool {
		await database.deleteWorkRevision(workID: articleID, revisionID: revisionID)
	}

	func pruneUnprotectedWorkRevisionsAsync() async -> (deletedCount: Int, freedBytes: Int64) {
		await database.pruneUnprotectedWorkRevisionsAsync()
	}

	func fetchRegressedWorkIDsAsync() async -> Set<String> {
		await database.fetchRegressedWorkIDsAsync()
	}
}
