//
//  ReaderContextMenuAndToolbarTests.swift
//  NetNewsWire-iOSTests
//
//  Behavioral regression tests for reader press-and-hold context menu actions,
//  AO3 work/author ignore actions shared between context menu and toolbar,
//  and ReaderProgressCoordinator scroll-to-top/bottom/back jump history.
//

import Foundation
import Testing
import UIKit
import Account
import Articles
@testable import Nectar

@MainActor
@Suite("ReaderContextMenuAndToolbar", .serialized)
struct ReaderContextMenuAndToolbarTests {

	private static func makeArticle(
		accountID: String = AccountManager.shared.defaultAccount.accountID,
		bookKey: String? = nil,
		authors: [String] = [],
		read: Bool = false,
		starred: Bool = false,
		loved: Bool = false
	) -> Article {
		let authorSet = Set(authors.enumerated().compactMap { index, name in
			Author(authorID: "author-\(index)", name: name, url: nil, avatarURL: nil, emailAddress: nil)
		})
		return Article(
			accountID: accountID,
			articleID: "article-\(UUID().uuidString)",
			feedID: "feed-1",
			uniqueID: "unique-\(UUID().uuidString)",
			title: "Sample Work",
			contentHTML: "<p>Body</p>",
			contentText: "Body",
			markdown: nil,
			url: "https://archiveofourown.org/works/12345",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: Date(timeIntervalSince1970: 1_700_000_000),
			dateModified: nil,
			authors: authorSet.isEmpty ? nil : authorSet,
			bookKey: bookKey,
			status: ArticleStatus(articleID: "article-1", read: read, starred: starred, dateArrived: .now, loved: loved)
		)
	}

	@Test("WebViewController context menu read, starred, loved, and share actions reflect article state")
	func contextMenuActionsReflectArticleStatus() throws {
		let controller = WebViewController()
		#expect(controller.toggleReadAction() == nil)
		#expect(controller.shareAction().title == "Share")

		controller.setArticle(Self.makeArticle(read: false, starred: false, loved: false), updateView: false)
		let markRead = try #require(controller.toggleReadAction())
		#expect(markRead.title == "Mark as Read")
		#expect(controller.toggleStarredAction().title == "Add to Read Later")
		#expect(controller.toggleLovedAction().title == "Add to Loved")

		controller.setArticle(Self.makeArticle(read: false, starred: true, loved: true), updateView: false)
		#expect(controller.toggleStarredAction().title == "Remove from Read Later")
		#expect(controller.toggleLovedAction().title == "Remove from Loved")
	}

	@Test("ArticleIgnoreActions returns empty for nil or non-AO3 articles")
	func ignoreActionsEmptyForNonAO3Works() {
		let presenter = UIViewController()
		#expect(ArticleIgnoreActions.actions(for: nil, presenter: presenter).isEmpty)

		let rssArticle = Self.makeArticle(bookKey: nil, authors: ["Jane"])
		#expect(ArticleIgnoreActions.actions(for: rssArticle, presenter: presenter).isEmpty)

		let seriesArticle = Self.makeArticle(bookKey: "ao3-series:777", authors: ["Jane"])
		#expect(ArticleIgnoreActions.actions(for: seriesArticle, presenter: presenter).isEmpty)
	}

	@Test("ArticleIgnoreActions builds work and sorted author actions for single AO3 works")
	func ignoreActionsForSingleAndMultiAuthorAO3Works() {
		let presenter = UIViewController()

		let singleAuthorWork = Self.makeArticle(bookKey: "ao3-work:12345", authors: ["Author One"])
		let singleTitles = ArticleIgnoreActions.actions(for: singleAuthorWork, presenter: presenter).map(\.title)
		#expect(singleTitles == ["Ignore This Work", "Ignore Author"])

		let multiAuthorWork = Self.makeArticle(bookKey: "ao3-work:67890", authors: ["Zoe", "Alice"])
		let multiTitles = ArticleIgnoreActions.actions(for: multiAuthorWork, presenter: presenter).map(\.title)
		#expect(multiTitles == ["Ignore This Work", "Ignore Author: Alice", "Ignore Author: Zoe"])
	}

	@Test("ReaderProgressCoordinator scrollToTop and scrollToBottom do not pollute scroll-back stack")
	func scrollToBoundsPreservesScrollBackStack() {
		var currentY = 640
		let bridge = ReaderJSBridge(
			webView: { nil },
			currentArticleID: { "article-1" },
			currentGeneration: { 1 }
		)
		let coordinator = ReaderProgressCoordinator(
			jsBridge: bridge,
			currentArticle: { nil },
			stateSnapshot: {
				ReaderProgressStateSnapshot(
					isRestoringScrollPosition: false,
					isContentProvisional: false,
					hasActiveInitialScrollFetch: false,
					hasCommittedCurrentArticleLoad: true,
					lastRenderedArticleID: "article-1",
					maxObservedScrollHeight: 4000,
					windowScrollY: currentY
				)
			},
			updateObservedScroll: { _, _ in },
			updatePageCounterText: { _ in },
			markArticleReadFromScroll: {},
			recordStatsProgress: { _ in },
			openExternalLink: { _ in }
		)

		#expect(coordinator.isScrollBackAvailable == false)
		coordinator.scrollToBottom()
		coordinator.scrollToTop()
		#expect(coordinator.isScrollBackAvailable == false)

		currentY = 1200
		coordinator.scrollToHeading(tocIndex: 3)
		#expect(coordinator.isScrollBackAvailable == true)

		coordinator.scrollBack()
		#expect(coordinator.isScrollBackAvailable == false)
	}
}
