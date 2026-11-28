//
//  JSONFeedParserTests.swift
//  RSParser
//
//  Created by Brent Simmons on 6/26/17.
//  Copyright © 2017 Ranchero Software, LLC. All rights reserved.
//

import Foundation
import Testing
import RSParser

@Suite struct JSONFeedParserTests {

	@Test func gettingFaviconAndIconURLs() throws {
		let d = parserData("DaringFireball", "json", "http://daringfireball.net/")
		let parsedFeed = try #require(try FeedParser.parse(d))

		#expect(parsedFeed.faviconURL == "https://daringfireball.net/graphics/favicon-64.png")
		#expect(parsedFeed.iconURL == "https://daringfireball.net/graphics/apple-touch-icon.png")
	}

	@Test func allThis() throws {
		let d = parserData("allthis", "json", "http://leancrew.com/allthis/")
		let parsedFeed = try #require(try FeedParser.parse(d))
		#expect(parsedFeed.items.count == 12)
	}

	@Test func curt() throws {
		let d = parserData("curt", "json", "http://curtclifton.net/")
		let parsedFeed = try #require(try FeedParser.parse(d))

		#expect(parsedFeed.items.count == 26)

		var didFindTwitterQuitterArticle = false
		for article in parsedFeed.items {
			if article.title == "Twitter Quitter" {
				didFindTwitterQuitterArticle = true
				#expect(article.contentHTML?.hasPrefix("<p>I&#8217;ve decided to close my Twitter account. William Van Hecke <a href=\"https://tinyletter.com/fet/letters/microcosmographia-xlxi-reasons-to-stay-on-twitter\">makes a convincing case</a>") == true)
			}
		}

		#expect(didFindTwitterQuitterArticle)
	}

	@Test func pixelEnvy() throws {
		let d = parserData("pxlnv", "json", "http://pxlnv.com/")
		let parsedFeed = try #require(try FeedParser.parse(d))
		#expect(parsedFeed.items.count == 20)
	}

	@Test func rose() throws {
		let d = parserData("rose", "json", "http://www.rosemaryorchard.com/")
		let parsedFeed = try #require(try FeedParser.parse(d))
		#expect(parsedFeed.items.count == 84)
	}

	@Test func threeNineSixZero() throws {
		let d = parserData("3960", "json", "http://journal.3960.org/")
		let parsedFeed = try #require(try FeedParser.parse(d))
		#expect(parsedFeed.items.count == 20)
		#expect(parsedFeed.language == "de-DE")

		for item in parsedFeed.items {
			#expect(item.language == "de-DE")
		}
	}

	@Test func authors() throws {
		let d = parserData("authors", "json", "https://example.com/")
		let parsedFeed = try #require(try FeedParser.parse(d))
		#expect(parsedFeed.items.count == 4)

		let rootAuthors = Set([
			ParsedAuthor(name: "Root Author 1", url: nil, avatarURL: nil, emailAddress: nil),
			ParsedAuthor(name: "Root Author 2", url: nil, avatarURL: nil, emailAddress: nil)
		])
		let itemAuthors = Set([
			ParsedAuthor(name: "Item Author 1", url: nil, avatarURL: nil, emailAddress: nil),
			ParsedAuthor(name: "Item Author 2", url: nil, avatarURL: nil, emailAddress: nil)
		])
		let legacyItemAuthors = Set([
			ParsedAuthor(name: "Legacy Item Author", url: nil, avatarURL: nil, emailAddress: nil)
		])

		#expect(parsedFeed.authors?.count == 2)
		#expect(parsedFeed.authors == rootAuthors)

		let noAuthorsItem = try #require(parsedFeed.items.first { $0.uniqueID == "Item without authors" })
		#expect(noAuthorsItem.authors == nil)

		let legacyAuthorItem = try #require(parsedFeed.items.first { $0.uniqueID == "Item with legacy author" })
		#expect(legacyAuthorItem.authors == legacyItemAuthors)

		let modernAuthorsItem = try #require(parsedFeed.items.first { $0.uniqueID == "Item with modern authors" })
		#expect(modernAuthorsItem.authors == itemAuthors)

		let bothAuthorsItem = try #require(parsedFeed.items.first { $0.uniqueID == "Item with both" })
		#expect(bothAuthorsItem.authors == itemAuthors)
	}

	@Test func ambrosiaExtension() throws {
		let d = parserData("ambrosia", "json", "http://ambrosia.local:8420/feed/search.xml")
		let parsedFeed = try #require(try FeedParser.parse(d))
		#expect(parsedFeed.items.count == 2)

		let withExtension = try #require(parsedFeed.items.first { $0.uniqueID == "ambrosia-book-42" })
		#expect(withExtension.wordCount == 84213)
		#expect(withExtension.chapterCurrent == 12)
		#expect(withExtension.chapterTotal == 15)
		#expect(withExtension.isComplete == false)
		#expect(withExtension.fandoms == ["Example Fandom"])
		#expect(withExtension.relationships == ["Character A/Character B"])
		#expect(withExtension.characters == ["Character A", "Character B"])
		#expect(withExtension.ratings == ["Teen And Up Audiences"])
		#expect(withExtension.warnings == ["No Archive Warnings Apply"])
		#expect(withExtension.categories == ["M/M"])
		#expect(withExtension.series?.count == 1)
		#expect(withExtension.series?.first?.name == "The Long Way Home Series")
		#expect(withExtension.series?.first?.index == 2)
		#expect(withExtension.series?.first?.ao3ID == "987654")
		// _ambrosia.date_modified fills the standard dateModified field since
		// Ambrosia's JSONFeedItem has no top-level date_modified of its own.
		#expect(withExtension.dateModified != nil)
		// _ambrosia.comment_count / kudos_count / bookmark_count / hit_count --
		// the same ParsedItem fields AO3ChapterHTMLExtractor populates from a
		// live chapter fetch, here wired to the feed read path instead so a
		// friend's own hosted Ambrosia server can publish these stats.
		#expect(withExtension.commentCount == 57)
		#expect(withExtension.kudosCount == 1203)
		#expect(withExtension.bookmarkCount == 88)
		#expect(withExtension.hitCount == 15420)

		let withoutExtension = try #require(parsedFeed.items.first { $0.uniqueID == "ambrosia-book-43" })
		#expect(withoutExtension.wordCount == nil)
		#expect(withoutExtension.chapterCurrent == nil)
		#expect(withoutExtension.isComplete == nil)
		#expect(withoutExtension.fandoms == nil)
		#expect(withoutExtension.series == nil)
		#expect(withoutExtension.dateModified == nil)
		#expect(withoutExtension.commentCount == nil)
		#expect(withoutExtension.kudosCount == nil)
		#expect(withoutExtension.bookmarkCount == nil)
		#expect(withoutExtension.hitCount == nil)
	}

	@Test func ambrosiaV2MetadataFields() throws {
		let json = """
		{
		  "version": "https://jsonfeed.org/version/1.1",
		  "title": "Ambrosia Feed",
		  "items": [
		    {
		      "id": "ambrosia-book-101",
		      "title": "Test Work",
		      "content_html": "<p>Hello</p>",
		      "_ambrosia": {
		        "ao3_language": "English",
		        "collections": ["Summer Bang 2025", "Fandom Classics"],
		        "kudos": 9001,
		        "additional_tags": ["Slow Burn", "Hurt/Comfort"],
		        "is_restricted": true
		      }
		    },
		    {
		      "id": "ambrosia-book-102",
		      "title": "Legacy Kudos Key",
		      "content_html": "<p>World</p>",
		      "_ambrosia": {
		        "kudos_count": 77,
		        "collections": [{"name": "Named Collection", "slug": "named_collection"}],
		        "is_restricted": false
		      }
		    }
		  ]
		}
		"""
		let data = ParserData(url: "http://ambrosia.local:8420/feed/library.json", data: Data(json.utf8))
		let parsedFeed = try #require(try FeedParser.parse(data))

		let first = try #require(parsedFeed.items.first { $0.uniqueID == "ambrosia-book-101" })
		#expect(first.ao3Language == "English")
		#expect(first.kudosCount == 9001)
		#expect(first.additionalTags == ["Slow Burn", "Hurt/Comfort"])
		#expect(first.isRestricted == true)
		#expect(first.collections == [
			ParsedCollectionEntry(name: "Summer Bang 2025", slug: nil),
			ParsedCollectionEntry(name: "Fandom Classics", slug: nil)
		])

		let second = try #require(parsedFeed.items.first { $0.uniqueID == "ambrosia-book-102" })
		#expect(second.kudosCount == 77)
		#expect(second.isRestricted == false)
		#expect(second.collections == [ParsedCollectionEntry(name: "Named Collection", slug: "named_collection")])
	}
}
