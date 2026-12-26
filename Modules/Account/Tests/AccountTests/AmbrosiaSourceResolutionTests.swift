//
//  AmbrosiaSourceResolutionTests.swift
//  AccountTests
//

import Foundation
import Testing
import Articles
@testable import Account

@Suite("Ambrosia source resolution, HTML extraction, and LAN prefetch circuit breaker")
struct AmbrosiaSourceResolutionTests {

	private func makeArticle(
		articleID: String = "work-1",
		bookKey: String = "ao3-work:12345",
		contentHTML: String? = nil,
		ambrosiaContentURL: String? = "http://mac.local:8765/book/42.html",
		ambrosiaContentHash: String? = "sha256:abc",
		ambrosiaCalibreID: Int? = 42
	) -> Article {
		let status = ArticleStatus(articleID: articleID, read: false, dateArrived: Date())
		return Article(
			accountID: "acct-1",
			articleID: articleID,
			feedID: "http://mac.local:8765/feeds/all.json",
			uniqueID: "ambrosia-book-42",
			title: "Test Work",
			contentHTML: contentHTML,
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
			ambrosiaContentURL: ambrosiaContentURL,
			ambrosiaContentHash: ambrosiaContentHash,
			ambrosiaCalibreID: ambrosiaCalibreID,
			bookKey: bookKey,
			status: status
		)
	}

	@Test("prefers Ambrosia content_url over AO3 workID when both are present")
	func prefersAmbrosiaWhenContentURLPresent() {
		let article = makeArticle()
		let resolved = AmbrosiaContentFetcher.resolveSource(for: article)
		#expect(resolved == .ambrosia(URL(string: "http://mac.local:8765/book/42.html")!))
	}

	@Test("falls back to AO3 when ambrosiaContentURL is absent")
	func fallsBackToAO3WithoutContentURL() {
		let article = makeArticle(ambrosiaContentURL: nil)
		let resolved = AmbrosiaContentFetcher.resolveSource(for: article)
		#expect(resolved == .ao3(workID: "12345"))
	}

	@Test("extracts inner HTML of .ambrosia-book-body preserving nested divs")
	func extractsAmbrosiaBookBodyWithNestedDivs() {
		let document = """
		<!DOCTYPE html>
		<html>
		<head><title>Book</title></head>
		<body>
		<header>Chrome</header>
		<div class="ambrosia-book-body"><div class="chapter"><h1>Chapter 1</h1><p>Hello world.</p></div></div>
		<footer>Ignored</footer>
		</body>
		</html>
		"""
		let extracted = AmbrosiaContentFetcher.extractBookBody(from: document)
		#expect(extracted == "<div class=\"chapter\"><h1>Chapter 1</h1><p>Hello world.</p></div>")
	}

	@Test("LAN prefetch queue trips circuit breaker after 2 consecutive connection failures")
	func circuitBreakerTripsAfterTwoConnectionFailures() async {
		let priorPrefetch = AmbrosiaFeedPreferences.lanAutoPrefetchEnabled
		AmbrosiaFeedPreferences.lanAutoPrefetchEnabled = true
		defer { AmbrosiaFeedPreferences.lanAutoPrefetchEnabled = priorPrefetch }

		let queue = AmbrosiaPrefetchQueue { _ in
			.failure(.connectionFailed("Host unreachable"))
		}

		let articles = (1...5).map { idx in
			makeArticle(
				articleID: "work-\(idx)",
				ambrosiaContentURL: "http://mac.local:8765/book/\(idx).html"
			)
		}

		_ = await queue.enqueue(articles)
		// Wait briefly for the background drain task to process the first batch.
		try? await Task.sleep(nanoseconds: 100_000_000)

		let state = await queue.circuitStateForTesting()
		#expect(state.isOpen == true)
		#expect(state.consecutiveFailures >= AmbrosiaPrefetchQueue.circuitBreakerFailureThreshold)
		#expect(state.pendingCount == 0)

		await queue.resetForNewRefreshCycle()
		let resetState = await queue.circuitStateForTesting()
		#expect(resetState.isOpen == false)
		#expect(resetState.consecutiveFailures == 0)
	}
}
