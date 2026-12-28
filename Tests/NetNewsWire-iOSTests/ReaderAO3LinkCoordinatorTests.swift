//
//  ReaderAO3LinkCoordinatorTests.swift
//  NetNewsWire-iOSTests
//
//  Unit tests for ReaderAO3LinkCoordinator covering nectar-series URL parsing,
//  per-(series, direction) navigation state transitions, reset-on-article-change,
//  and openInBrowser fallback routing.
//

import Foundation
import UIKit
import Testing
import Account
import Articles
@testable import Nectar

@Suite("ReaderAO3LinkCoordinator")
@MainActor
struct ReaderAO3LinkCoordinatorTests {

	@MainActor
	private final class MockDelegate: ReaderAO3LinkPresentationDelegate {
		var currentTimelineFeed: Feed?
		var openedExternalURLs: [URL] = []
		var shownBanners: [(String, NotificationBannerStyle)] = []

		func openExternalLink(_ url: URL) {
			openedExternalURLs.append(url)
		}

		func selectArticleDirectly(_ articleID: String, account: Account) async {}
		func openAO3SeriesTimeline(for entry: ArticleSeriesEntry, article: Article) async {}
		func presentSmartAdd(initialText: String, preferredManualShelf: Feed?) {}
		func presentViewController(_ viewController: UIViewController, animated: Bool) {}
		func presentShareSheet(for url: URL) {}
		func showBanner(message: String, style: NotificationBannerStyle, systemImage: String?) {
			shownBanners.append((message, style))
		}
	}

	@Test("parseNectarSeriesURL parses valid first, previous, and next links and rejects invalid ones")
	func parseNectarSeriesURL() throws {
		let firstURL = try #require(URL(string: "nectar-series:first?ao3id=12345"))
		let parsedFirst = ReaderAO3LinkCoordinator.parseNectarSeriesURL(firstURL)
		#expect(parsedFirst?.ao3SeriesID == "12345")
		#expect(parsedFirst?.direction == .first)
		#expect(parsedFirst?.workURL == nil)

		let nextURL = try #require(URL(string: "nectar-series:next?ao3id=12345&workurl=https://archiveofourown.org/works/999"))
		let parsedNext = ReaderAO3LinkCoordinator.parseNectarSeriesURL(nextURL)
		#expect(parsedNext?.ao3SeriesID == "12345")
		#expect(parsedNext?.direction == .next)
		#expect(parsedNext?.workURL == "https://archiveofourown.org/works/999")

		let missingWorkURL = try #require(URL(string: "nectar-series:next?ao3id=12345"))
		#expect(ReaderAO3LinkCoordinator.parseNectarSeriesURL(missingWorkURL) == nil)

		let wrongScheme = try #require(URL(string: "https://archiveofourown.org/series/12345"))
		#expect(ReaderAO3LinkCoordinator.parseNectarSeriesURL(wrongScheme) == nil)
	}

	@Test("seriesNavState tracks independent per-(series, direction) keys and resets cleanly")
	func seriesNavStateTransitions() {
		let bridge = ReaderJSBridge(webView: { nil }, currentArticleID: { nil }, currentGeneration: { 0 })
		let coordinator = ReaderAO3LinkCoordinator(jsBridge: bridge, currentArticle: { nil })

		let prevKey = ReaderAO3LinkCoordinator.SeriesNavKey(ao3SeriesID: "100", direction: .previous)
		let nextKey = ReaderAO3LinkCoordinator.SeriesNavKey(ao3SeriesID: "100", direction: .next)

		#expect(coordinator.beginSeriesNav(for: prevKey) == true)
		#expect(coordinator.beginSeriesNav(for: prevKey) == false)
		#expect(coordinator.beginSeriesNav(for: nextKey) == true)

		coordinator.completeSeriesNav(for: prevKey)
		#expect(coordinator.seriesNavState[prevKey] == nil)
		#expect(coordinator.seriesNavState[nextKey] == .inFlight)

		coordinator.completeSeriesNav(for: nextKey, errorMessage: "Network offline")
		#expect(coordinator.seriesNavState[nextKey] == .failed("Network offline"))

		coordinator.resetSeriesNavState()
		#expect(coordinator.seriesNavState.isEmpty)
	}

	@Test("handleArticleHTTPLinkTap opens externally when tap behavior is openInBrowser")
	func httpLinkTapOpenInBrowser() throws {
		let delegate = MockDelegate()
		let bridge = ReaderJSBridge(webView: { nil }, currentArticleID: { nil }, currentGeneration: { 0 })
		let coordinator = ReaderAO3LinkCoordinator(
			jsBridge: bridge,
			currentArticle: { nil },
			tapBehaviorProvider: { .openInBrowser }
		)
		coordinator.presentationDelegate = delegate

		let url = try #require(URL(string: "https://archiveofourown.org/works/42"))
		coordinator.handleArticleHTTPLinkTap(url)
		#expect(delegate.openedExternalURLs == [url])
	}
}
