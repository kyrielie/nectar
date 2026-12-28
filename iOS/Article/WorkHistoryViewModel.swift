//
//  WorkHistoryViewModel.swift
//  Nectar
//
//  ViewModel for WorkHistoryView: loads text revisions, dated archival metadata
//  snapshots, and freshness timestamps, and coordinates atomic version switching.
//

import Foundation
import Articles
import ArticlesDatabase
import Account
import AO3Kit

@MainActor
final class WorkHistoryViewModel: ObservableObject {

	@Published private(set) var article: Article
	@Published private(set) var freshness: WorkFreshnessInfo?
	@Published private(set) var savedRevisions: [WorkRevisionRecord] = []
	@Published private(set) var metadataRevisions: [WorkMetadataRevisionRecord] = []
	private var decodedMetadataByRevisionID: [String: AO3ArchivalMetadataSnapshot] = [:]
	@Published private(set) var isLoading = false
	@Published var selectedTab = 0

	private let observerBag = ObserverBag()

	init(article: Article) {
		self.article = article
		observeUpdates()
	}

	var totalTextVersionCount: Int {
		let activeCount = (freshness?.activeContentBytes ?? 0) > 0 || article.hasContent ? 1 : 0
		return activeCount + savedRevisions.count
	}

	var currentSourceLabel: String {
		Self.sourceLabel(freshness?.activeContentSource ?? (article.isAmbrosiaItem ? "ambrosia" : "ao3"))
	}

	var currentCaptureDate: Date? {
		freshness?.contentChangedAt ?? freshness?.contentFetchedAt ?? article.lastPrefaceFetchDate ?? article.dateModified
	}

	var currentBytesLabel: String? {
		guard let bytes = freshness?.activeContentBytes, bytes > 0 else { return nil }
		return Self.formattedBytes(bytes)
	}

	var rateLimitUntil: Date? {
		let now = Date()
		if let until = AO3RateLimit.activeResumeDate(), until > now {
			return until
		}
		return nil
	}

	func load() async {
		guard let account = article.account else { return }
		isLoading = true
		defer { isLoading = false }

		async let refreshedArticles = account.fetchArticlesAsync(articleIDs: [article.articleID], includeContent: false)
		async let loadedFreshness = account.workRevisions.fetchWorkFreshnessAsync(forArticleID: article.articleID)
		async let loadedRevisions = account.workRevisions.fetchWorkRevisionsAsync(forArticleID: article.articleID)
		async let loadedMeta = account.workRevisions.fetchWorkMetadataRevisionsAsync(forArticleID: article.articleID)

		if let refreshed = await refreshedArticles.first {
			article = refreshed
		}
		freshness = await loadedFreshness
		savedRevisions = await loadedRevisions
		let loadedMetadata = await loadedMeta
		var decodedByID = [String: AO3ArchivalMetadataSnapshot]()
		decodedByID.reserveCapacity(loadedMetadata.count)
		for record in loadedMetadata {
			if let snapshot = AO3ArchivalMetadataSnapshot.decode(from: record.metadataJSON) {
				decodedByID[record.id] = snapshot
			}
		}
		decodedMetadataByRevisionID = decodedByID
		metadataRevisions = loadedMetadata
	}

	func switchToRevision(_ revision: WorkRevisionRecord) async {
		guard let account = article.account else { return }

		let currentChapters = article.chapterCurrent ?? 0
		let currentWords = article.wordCount ?? 0
		let targetChapters = revision.chapterCount ?? 0
		let targetWords = revision.wordCount ?? 0

		// Mark as user-selected (internal auto-update guard) whenever the user
		// intentionally switches to an older, Ambrosia, or shorter copy.
		let isMostComplete = (targetChapters >= currentChapters && targetWords >= currentWords)
			&& !revision.isRegressed
			&& revision.source != "ambrosia"
		let outgoingStatus = "archived"
		let outgoingSummary: String = {
			if freshness?.activeContentSource == "ambrosia" {
				return "Original Ambrosia import"
			}
			if currentChapters > targetChapters || currentWords > targetWords {
				return "Most complete AO3 copy"
			}
			return "Previous active copy"
		}()

		let switched = await account.workRevisions.switchActiveRevision(
			forArticleID: article.articleID,
			revisionID: revision.revisionID,
			markAsUserSelected: !isMostComplete,
			outgoingChangeSummary: outgoingSummary,
			outgoingStatus: outgoingStatus
		)
		if switched {
			Haptics.notification(.success)
			await load()
		} else {
			Haptics.notification(.error)
		}
	}

	func deleteRevision(_ revision: WorkRevisionRecord) async {
		guard let account = article.account else { return }
		let deleted = await account.workRevisions.deleteWorkRevision(forArticleID: article.articleID, revisionID: revision.revisionID)
		if deleted {
			Haptics.notification(.success)
			await load()
		}
	}

	func decodedMetadata(for record: WorkMetadataRevisionRecord) -> AO3ArchivalMetadataSnapshot? {
		decodedMetadataByRevisionID[record.id]
	}

	static func sourceLabel(_ source: String) -> String {
		source == "ambrosia" ? "Ambrosia" : "AO3"
	}

	static func formattedBytes(_ bytes: Int) -> String {
		ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
	}

	private func observeUpdates() {
		let token = NotificationCenter.default.addObserver(
			forName: .ao3ChapterFetchDidComplete,
			object: nil,
			queue: .main
		) { [weak self] note in
			guard let articleID = note.userInfo?[AO3ChapterFetchUserInfoKey.articleID] as? String else { return }
			Task { @MainActor [weak self] in
				guard let self, self.article.articleID == articleID else { return }
				await self.load()
			}
		}
		observerBag.add(token)
	}
}
