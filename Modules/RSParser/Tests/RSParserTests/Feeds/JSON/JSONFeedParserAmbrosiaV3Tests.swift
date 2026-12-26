//
//  JSONFeedParserAmbrosiaV3Tests.swift
//  RSParserTests
//

import Foundation
import Testing
import RSParser

@Suite("JSONFeedParser Ambrosia v3")
struct JSONFeedParserAmbrosiaV3Tests {

	@Test("parses _ambrosia_version, calibre_id, content_url, and content_hash in summary mode without content_html")
	func parsesSummaryModeAmbrosiaV3Item() throws {
		let json = """
		{
			"version": "https://jsonfeed.org/version/1.1",
			"title": "Ambrosia Library",
			"feed_url": "http://mac.local:8765/feeds/all.json?mode=summary",
			"items": [
				{
					"id": "ambrosia-book-42",
					"url": "https://archiveofourown.org/works/123456",
					"external_url": "https://archiveofourown.org/works/123456",
					"title": "Summary Mode Work",
					"summary": "A short summary without inline body HTML.",
					"date_published": "2026-12-01T12:00:00Z",
					"_ambrosia": {
						"_ambrosia_version": 3,
						"calibre_id": 42,
						"content_url": "http://mac.local:8765/book/42.html",
						"content_hash": "sha256:abcdef0123456789",
						"word_count": 15000,
						"chapter_current": 3,
						"chapter_total": 3,
						"is_complete": true,
						"ao3_work_id": "123456"
					}
				}
			]
		}
		"""

		let data = Data(json.utf8)
		let parserData = ParserData(url: "http://mac.local:8765/feeds/all.json?mode=summary", data: data)
		let feed = try #require(try JSONFeedParser.parse(parserData))
		#expect(feed.items.count == 1)

		let item = try #require(feed.items.first)
		#expect(item.uniqueID == "ambrosia-book-42")
		#expect(item.contentHTML == nil)
		#expect(item.contentText == nil)
		#expect(item.summary == "A short summary without inline body HTML.")
		#expect(item.isAmbrosiaItem == true)
		#expect(item.ambrosiaVersion == 3)
		#expect(item.ambrosiaCalibreID == 42)
		#expect(item.ambrosiaContentURL == "http://mac.local:8765/book/42.html")
		#expect(item.ambrosiaContentHash == "sha256:abcdef0123456789")
		#expect(item.ao3WorkID == "123456")
	}

	@Test("still drops non-Ambrosia items with no content_html, content_text, summary, or content_url")
	func dropsEmptyNonAmbrosiaItem() throws {
		let json = """
		{
			"version": "https://jsonfeed.org/version/1.1",
			"title": "Empty Item Feed",
			"items": [
				{
					"id": "empty-1",
					"title": "No Body"
				}
			]
		}
		"""

		let data = Data(json.utf8)
		let parserData = ParserData(url: "https://example.com/feed.json", data: data)
		let feed = try #require(try JSONFeedParser.parse(parserData))
		#expect(feed.items.isEmpty)
	}
}
