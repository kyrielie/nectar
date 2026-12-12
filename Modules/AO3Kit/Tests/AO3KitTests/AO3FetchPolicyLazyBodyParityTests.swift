//
//  AO3FetchPolicyLazyBodyParityTests.swift
//  AO3KitTests
//
//  Verifies AO3FetchPolicy uses hasContent / hasPendingUpdate rather than raw
//  contentHTML / pendingUpdateContentHTML nil checks, so metadata-only timeline
//  Articles never trigger spurious AO3 refetches or bypass pending-update locks.
//

import Foundation
import Testing
import Articles
@testable import AO3Kit

@Suite("AO3FetchPolicy lazy-body presence parity")
struct AO3FetchPolicyLazyBodyParityTests {

	private static let now = Date(timeIntervalSince1970: 1_800_000_000)
	private static let monthly = AO3PrefaceRefetchInterval.monthly.timeInterval

	private func makeLazyArticle(
		hasContent: Bool,
		hasPendingUpdate: Bool = false,
		lastPrefaceFetchDate: Date? = nil
	) -> Article {
		let status = ArticleStatus(articleID: "ao3-work:12345", read: false, starred: false, dateArrived: Self.now)
		return Article(
			accountID: "acct",
			articleID: "ao3-work:12345",
			feedID: "feed",
			uniqueID: "12345",
			title: "Lazy Work",
			contentHTML: nil,
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/12345",
			externalURL: nil,
			summary: "Summary",
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: nil,
			lastPrefaceFetchDate: lastPrefaceFetchDate,
			pendingUpdateContentHTML: nil,
			bookKey: "ao3-work:12345",
			hasContent: hasContent,
			hasPendingUpdate: hasPendingUpdate,
			isBodyLoaded: false,
			status: status
		)
	}

	@Test("metadata-only downloaded work with recent preface fetch is not stale")
	func metadataOnlyDownloadedWorkIsNotStale() {
		let recentFetch = Self.now.addingTimeInterval(-3600)
		let article = makeLazyArticle(hasContent: true, lastPrefaceFetchDate: recentFetch)
		#expect(AO3FetchPolicy.isStale(article, now: Self.now, interval: Self.monthly) == false)
	}

	@Test("metadata-only stub without content is stale")
	func metadataOnlyStubIsStale() {
		let recentFetch = Self.now.addingTimeInterval(-3600)
		let article = makeLazyArticle(hasContent: false, lastPrefaceFetchDate: recentFetch)
		#expect(AO3FetchPolicy.isStale(article, now: Self.now, interval: Self.monthly) == true)
	}

	@Test("metadata-only article with hasPendingUpdate blocks isStale and canCheckForUpdates")
	func metadataOnlyPendingUpdateBlocksRefetchAndManualCheck() {
		let article = makeLazyArticle(hasContent: true, hasPendingUpdate: true, lastPrefaceFetchDate: nil)
		#expect(AO3FetchPolicy.isStale(article, now: Self.now, interval: Self.monthly) == false)
		#expect(AO3FetchPolicy.canCheckForUpdates(for: article) == false)
	}
}
