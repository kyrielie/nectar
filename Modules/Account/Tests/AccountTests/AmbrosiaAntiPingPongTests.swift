//
//  AmbrosiaAntiPingPongTests.swift
//  AccountTests
//

import Foundation
import Testing
import Articles
@testable import Account

@Suite("Ambrosia anti-ping-pong content fetch guards")
struct AmbrosiaAntiPingPongTests {

	private func makeArticle(
		hasContent: Bool,
		ambrosiaContentHash: String? = "sha256:v2"
	) -> Article {
		let status = ArticleStatus(articleID: "work-1", read: false, dateArrived: Date())
		return Article(
			accountID: "acct-1",
			articleID: "work-1",
			feedID: "http://mac.local:8765/feeds/all.json",
			uniqueID: "ambrosia-book-42",
			title: "Anti Ping-Pong Work",
			contentHTML: hasContent ? "<p>Existing body</p>" : nil,
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/12345",
			externalURL: "https://archiveofourown.org/works/12345",
			summary: "Summary",
			imageURL: nil,
			datePublished: Date(),
			dateModified: nil,
			authors: nil,
			isAmbrosiaItem: true,
			ambrosiaContentURL: "http://mac.local:8765/book/42.html",
			ambrosiaContentHash: ambrosiaContentHash,
			ambrosiaCalibreID: 42,
			bookKey: "ao3-work:12345",
			hasContent: hasContent,
			status: status
		)
	}

	@Test("fetches when body is missing regardless of active source")
	func fetchesWhenBodyIsMissing() {
		let article = makeArticle(hasContent: false)
		#expect(AmbrosiaContentFetcher.shouldFetchFromAmbrosia(
			article: article,
			activeContentHash: nil,
			activeContentSource: nil,
			forceUpdateCheck: false
		) == true)
	}

	@Test("does not overwrite AO3-sourced body automatically")
	func doesNotOverwriteAO3BodyAutomatically() {
		let article = makeArticle(hasContent: true, ambrosiaContentHash: "sha256:v2")
		#expect(AmbrosiaContentFetcher.shouldFetchFromAmbrosia(
			article: article,
			activeContentHash: "sha256:ao3-live",
			activeContentSource: "ao3",
			forceUpdateCheck: false
		) == false)
	}

	@Test("skips Ambrosia refetch when active Ambrosia content hash matches")
	func skipsWhenAmbrosiaHashMatches() {
		let article = makeArticle(hasContent: true, ambrosiaContentHash: "sha256:v2")
		#expect(AmbrosiaContentFetcher.shouldFetchFromAmbrosia(
			article: article,
			activeContentHash: "sha256:v2",
			activeContentSource: "ambrosia",
			forceUpdateCheck: false
		) == false)
	}

	@Test("refetches from Ambrosia when EPUB content hash changes")
	func refetchesWhenAmbrosiaHashChanges() {
		let article = makeArticle(hasContent: true, ambrosiaContentHash: "sha256:v2")
		#expect(AmbrosiaContentFetcher.shouldFetchFromAmbrosia(
			article: article,
			activeContentHash: "sha256:v1",
			activeContentSource: "ambrosia",
			forceUpdateCheck: false
		) == true)
	}

	@Test("explicit manual update check overrides anti-ping-pong skip")
	func explicitUpdateCheckOverridesGuard() {
		let article = makeArticle(hasContent: true, ambrosiaContentHash: "sha256:v2")
		#expect(AmbrosiaContentFetcher.shouldFetchFromAmbrosia(
			article: article,
			activeContentHash: "sha256:ao3-live",
			activeContentSource: "ao3",
			forceUpdateCheck: true
		) == true)
	}
}
