//
//  ArticleRendererStubNoticeTests.swift
//  NetNewsWire-iOSTests
//

import Testing
import Foundation
import Articles
import AO3Kit
@testable import Nectar

@MainActor @Suite struct ArticleRendererStubNoticeTests {

	private static func makeArticle(
		contentHTML: String? = nil,
		bookKey: String = "ao3-work:999",
		isAmbrosiaItem: Bool = false,
		ao3ConfirmedMissingAt: Date? = nil
	) -> Article {
		let articleID = "test-article-\(UUID().uuidString)"
		return Article(
			accountID: "test-account",
			articleID: articleID,
			feedID: "test-feed",
			uniqueID: "test-unique",
			title: "Test Work",
			contentHTML: contentHTML,
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/999",
			externalURL: nil,
			summary: "<p>Summary</p>",
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: nil,
			ao3ConfirmedMissingAt: ao3ConfirmedMissingAt,
			isAmbrosiaItem: isAmbrosiaItem,
			bookKey: bookKey,
			status: ArticleStatus(articleID: articleID, read: false, starred: false, dateArrived: Date())
		)
	}

	@Test("non-AO3 article with nil contentHTML produces no stub notice")
	func nonAO3ArticleReturnsNil() {
		let article = Self.makeArticle(contentHTML: nil, bookKey: "non-ao3-unique-id")
		#expect(ArticleRenderer.ao3StubNoticeHTML(for: article, isFetching: false) == nil)
	}

	@Test("populated AO3 article produces no stub notice")
	func populatedAO3ArticleReturnsNil() {
		let article = Self.makeArticle(contentHTML: "<p>Chapter 1</p>")
		#expect(ArticleRenderer.ao3StubNoticeHTML(for: article, isFetching: false) == nil)
	}

	@Test("in-flight stub shows fetching message without retry button")
	func inFlightStubNotice() {
		let article = Self.makeArticle()
		let html = ArticleRenderer.ao3StubNoticeHTML(for: article, isFetching: true)
		#expect(html?.contains("Fetching full work from AO3") == true)
		#expect(html?.contains("nectar-ao3-fetch://") == false)
	}

	@Test("failed stub shows error reason and retry button")
	func failedStubNotice() {
		let article = Self.makeArticle()
		let html = ArticleRenderer.ao3StubNoticeHTML(for: article, isFetching: false, lastFailureMessage: "HTTP 503")
		#expect(html?.contains("Full text unavailable: HTTP 503") == true)
		#expect(html?.contains("href='nectar-ao3-fetch://retry'") == true)
	}

	@Test("confirmed-missing stub shows missing message and retry button")
	func confirmedMissingStubNotice() {
		let article = Self.makeArticle(ao3ConfirmedMissingAt: Date())
		let html = ArticleRenderer.ao3StubNoticeHTML(for: article, isFetching: false)
		#expect(html?.contains("missing or inaccessible") == true)
		#expect(html?.contains("href='nectar-ao3-fetch://retry'") == true)
	}

	@Test("idle stub shows summary notice and Fetch Full Work button")
	func idleStubNotice() {
		let article = Self.makeArticle()
		let html = ArticleRenderer.ao3StubNoticeHTML(for: article, isFetching: false)
		#expect(html?.contains("Showing feed summary stub") == true)
		#expect(html?.contains("href='nectar-ao3-fetch://fetch'") == true)
	}
}

@MainActor @Suite struct ArticleRendererStubPrefaceTests {

	private static func makeStubArticle(bookKey: String) -> Article {
		let articleID = "test-preface-\(UUID().uuidString)"
		return Article(
			accountID: "test-account",
			articleID: articleID,
			feedID: "test-feed",
			uniqueID: "test-unique",
			title: "Stub Work",
			contentHTML: nil,
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/999",
			externalURL: nil,
			summary: "<p>Summary</p>",
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: nil,
			wordCount: 4200,
			chapterCurrent: 2,
			chapterTotal: 5,
			fandoms: ["Fandom A"],
			relationships: ["Alice/Bob"],
			characters: ["Alice"],
			ratings: ["Teen And Up Audiences"],
			warnings: ["No Archive Warnings Apply"],
			categories: ["F/M"],
			additionalTags: ["What If?", "Issue #1"],
			series: [ArticleSeriesEntry(name: "My Series", index: 1, ao3ID: "777")],
			commentCount: 12,
			kudosCount: 88,
			bookmarkCount: 19,
			hitCount: 540,
			language: "English",
			collections: [ArticleCollectionEntry(name: "Summer Fest", slug: "summer_fest")],
			bookKey: bookKey,
			status: ArticleStatus(articleID: articleID, read: false, starred: false, dateArrived: Date())
		)
	}

	@Test("AO3 stub preface synthesizes tag, series, and collection URLs and renders extended fields")
	func ao3StubPrefaceLinksAndFields() {
		let previousStatsVisible = AppDefaults.shared.statsVisible
		AppDefaults.shared.statsVisible = true
		defer { AppDefaults.shared.statsVisible = previousStatsVisible }

		let article = Self.makeStubArticle(bookKey: "ao3-work:999")
		let html = ArticleRenderer.ao3SyntheticPrefaceHTML(for: article)

		#expect(html != nil)
		#expect(html?.contains("href='https://archiveofourown.org/tags/Alice*s*Bob/works'") == true)
		#expect(html?.contains("href='https://archiveofourown.org/tags/What%20If*q*/works'") == true)
		#expect(html?.contains("href='https://archiveofourown.org/tags/Issue%20*h*1/works'") == true)
		#expect(html?.contains("href='https://archiveofourown.org/series/777'") == true)
		#expect(html?.contains("href='https://archiveofourown.org/collections/summer_fest'") == true)
		#expect(html?.contains("Additional Tags:") == true)
		#expect(html?.contains("Language:") == true)
		#expect(html?.contains("English") == true)
		#expect(html?.contains("Collections:") == true)
		#expect(html?.contains("Comments:") == true)
		#expect(html?.contains("Kudos:") == true)
		#expect(html?.contains("Bookmarks:") == true)
		#expect(html?.contains("Hits:") == true)
	}

	@Test("non-AO3 stub preface omits AO3 URLs while still rendering metadata text")
	func nonAO3StubPrefaceOmitsAO3Links() {
		let previousStatsVisible = AppDefaults.shared.statsVisible
		AppDefaults.shared.statsVisible = true
		defer { AppDefaults.shared.statsVisible = previousStatsVisible }

		let article = Self.makeStubArticle(bookKey: "non-ao3-work-123")
		let html = ArticleRenderer.ao3SyntheticPrefaceHTML(for: article)

		#expect(html != nil)
		#expect(html?.contains("https://archiveofourown.org/") == false)
		#expect(html?.contains("Alice/Bob") == true)
		#expect(html?.contains("Summer Fest") == true)
		#expect(html?.contains("English") == true)
	}

	@Test("ao3SyntheticPrefaceHTML honors injected statsVisible without reading AppDefaults")
	func syntheticPrefaceHonorsInjectedStatsVisible() {
		let article = Self.makeStubArticle(bookKey: "ao3:999999")
		#expect(ArticleRenderer.ao3SyntheticPrefaceHTML(for: article, statsVisible: false) == nil)
		let rendered = ArticleRenderer.ao3SyntheticPrefaceHTML(for: article, statsVisible: true)
		#expect(rendered?.contains("Alice/Bob") == true)
	}
}
