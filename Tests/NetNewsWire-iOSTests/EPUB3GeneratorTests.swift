//
//  EPUB3GeneratorTests.swift
//  NetNewsWire-iOSTests
//
//  Verifies normalized preface HTML (<dl class="tags tags-dl">, AO3 tag URL
//  escaping, multi-series, WIP chapters, canonical work link, Language/Stats
//  rows) and opt-in annotation export (off by default).
//

import Foundation
import Testing
import Articles
import AO3Kit
@testable import Nectar

@MainActor @Suite struct EPUB3GeneratorTests {

	private static func makeArticle() -> Article {
		let status = ArticleStatus(articleID: "art-1", read: false, starred: false, dateArrived: Date())
		return Article(
			accountID: "acct-1",
			articleID: "art-1",
			feedID: "feed-1",
			uniqueID: "12345",
			title: "Test Work",
			contentHTML: "<div id=\"chapters\"><div class=\"chapter\" id=\"chapter-1\"><h3 class=\"title\">Chapter 1</h3><p>This is a full chapter body with enough story content to pass the non-stub check in EPUB3Generator.</p></div></div>",
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/12345?view_adult=true",
			externalURL: nil,
			summary: "<p>A short summary.</p>",
			imageURL: nil,
			datePublished: Date(timeIntervalSince1970: 1_700_000_000),
			dateModified: Date(timeIntervalSince1970: 1_700_100_000),
			authors: Author(authorID: "auth-1", name: "AuthorOne", url: nil, avatarURL: nil, emailAddress: nil).map { [$0] },
			wordCount: 1234,
			chapterCurrent: 5,
			chapterTotal: nil,
			isComplete: false,
			fandoms: ["Original Work"],
			relationships: ["A/B & C"],
			characters: nil,
			ratings: ["General Audiences"],
			warnings: nil,
			categories: ["M/M"],
			additionalTags: ["Dr. Who"],
			series: [
				ArticleSeriesEntry(name: "Series One", index: 1, ao3ID: "100"),
				ArticleSeriesEntry(name: "Series Two", index: 4, ao3ID: "200")
			],
			kudosCount: 42,
			language: "English",
			bookKey: "ao3-work:12345",
			status: status
		)
	}

	@Test func normalizedPrefaceIncludesLinksMultiSeriesWIPChaptersStatsAndLanguage() {
		let article = Self.makeArticle()
		let preface = EPUB3Generator.buildPrefaceHTML(
			article: article,
			authorStr: "AuthorOne",
			language: "en",
			hasWorkskin: false
		)

		#expect(preface.contains("<dl class=\"tags tags-dl\">"))
		#expect(preface.contains("Posted originally on the Archive of Our Own at <a href=\"https://archiveofourown.org/works/12345\">https://archiveofourown.org/works/12345</a>."))
		#expect(preface.contains("https://archiveofourown.org/tags/A*s*B%20*a*%20C/works"))
		#expect(preface.contains("https://archiveofourown.org/tags/Dr*d*%20Who/works"))
		#expect(preface.contains("Part 1 of <a href=\"https://archiveofourown.org/series/100\">Series One</a>"))
		#expect(preface.contains("Part 4 of <a href=\"https://archiveofourown.org/series/200\">Series Two</a>"))
		#expect(preface.contains("<dt>Language:</dt><dd>English</dd>"))
		#expect(preface.contains("<dt>Stats:</dt><dd>"))
		#expect(preface.contains("Chapters: 5/?"))
	}

	@Test func includeAnnotationsDefaultsToFalse() async throws {
		#expect(!AppDefaults.shared.includeAnnotationsInEPUBExport)
		#expect(AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.includeAnnotationsInEPUBExport))

		let article = Self.makeArticle()
		let epubURL = try await EPUB3Generator.generateEPUB(for: article, account: nil, includeAnnotations: false)
		defer { try? FileManager.default.removeItem(at: epubURL) }

		let zipData = try Data(contentsOf: epubURL)
		#expect(zipData.range(of: Data("EPUB/text/preface.xhtml".utf8)) != nil)
		#expect(zipData.range(of: Data("EPUB/text/reader-notes.xhtml".utf8)) == nil)
		#expect(zipData.range(of: Data("EPUB/css/annotations.css".utf8)) == nil)
	}

	@Test func extractorMultiChapterOutputProducesRealTOCTitlesWithoutDuplicateHeadings() async throws {
		let workPageHTML = """
		<html><body>
		<div id="workskin">
			<div class="preface group"><h2 class="title heading">Extracted Work</h2></div>
			<div id="chapters" role="article">
				<div class="chapter" id="chapter-1">
					<div class="chapter preface group">
						<h3 class="title"><a href="/works/12345/chapters/1">Chapter 1</a>: The Beginning</h3>
					</div>
					<div class="userstuff module"><p>First chapter prose that is definitely long enough for EPUB3Generator.</p></div>
				</div>
				<div class="chapter" id="chapter-2">
					<div class="chapter preface group">
						<h3 class="title"><a href="/works/12345/chapters/2">Chapter 2</a>: The Twist</h3>
					</div>
					<div class="userstuff module"><p>Second chapter prose that is also long enough for EPUB3Generator.</p></div>
				</div>
			</div>
		</div>
		</body></html>
		"""

		let outcome = AO3ChapterHTMLExtractor.extract(fromWorkPageHTML: workPageHTML)
		guard case .success(let extracted) = outcome else {
			Issue.record("Expected AO3ChapterHTMLExtractor.extract to succeed, got \(outcome)")
			return
		}

		let status = ArticleStatus(articleID: "art-extracted", read: false, starred: false, dateArrived: Date())
		let article = Article(
			accountID: "acct-1",
			articleID: "art-extracted",
			feedID: "feed-1",
			uniqueID: "12345",
			title: "Extracted Work",
			contentHTML: extracted.contentHTML,
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/12345?view_adult=true",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: nil,
			bookKey: "ao3-work:12345",
			status: status
		)

		let epubURL = try await EPUB3Generator.generateEPUB(for: article, account: nil, includeAnnotations: false)
		defer { try? FileManager.default.removeItem(at: epubURL) }

		func readEntry(_ path: String) throws -> String {
			try #require(try EPUB3Generator.readEPUBEntryForTesting(path, from: epubURL), "Missing EPUB entry \(path)")
		}

		let tocXHTML = try readEntry("EPUB/toc.xhtml")
		#expect(tocXHTML.contains("Chapter 1: The Beginning"))
		#expect(tocXHTML.contains("Chapter 2: The Twist"))

		let ch1XHTML = try readEntry("EPUB/text/chapter-1.xhtml")
		let ch1Body = try #require(ch1XHTML.components(separatedBy: "<body epub:type=\"bodymatter\">").last)
		#expect(ch1Body.components(separatedBy: "Chapter 1: The Beginning").count - 1 == 1)
		#expect(!ch1Body.contains("<h2 class=\"heading\">"))

		let ch2XHTML = try readEntry("EPUB/text/chapter-2.xhtml")
		let ch2Body = try #require(ch2XHTML.components(separatedBy: "<body epub:type=\"bodymatter\">").last)
		#expect(ch2Body.components(separatedBy: "Chapter 2: The Twist").count - 1 == 1)
		#expect(!ch2Body.contains("<h2 class=\"heading\">"))
	}

	@Test("canonicalID containing XML special characters is escaped in NCX and OPF")
	func canonicalIDIsXMLEscapedInNCXAndOPF() async throws {
		let status = ArticleStatus(articleID: "art-xml-1", read: false, starred: false, dateArrived: Date())
		let article = Article(
			accountID: "acct-1",
			articleID: "art-xml-1",
			feedID: "feed-1",
			uniqueID: "u-xml-1",
			title: "XML Escape Test",
			contentHTML: "<p>Body</p>",
			contentText: nil,
			markdown: nil,
			url: "https://example.com/work&id=\"quoted\"",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: nil,
			bookKey: "u-xml-1",
			status: status
		)

		let epubURL = try await EPUB3Generator.generateEPUB(for: article, account: nil, includeAnnotations: false)
		defer { try? FileManager.default.removeItem(at: epubURL) }

		let ncx = try #require(try EPUB3Generator.readEPUBEntryForTesting("EPUB/toc.ncx", from: epubURL))
		let opf = try #require(try EPUB3Generator.readEPUBEntryForTesting("EPUB/content.opf", from: epubURL))
		// URL(string:) percent-encodes `"` to `%22`, while `&` is XML-escaped to `&amp;`.
		let expectedEscaped = "https://example.com/work&amp;id=%22quoted%22"
		#expect(ncx.contains("content=\"\(expectedEscaped)\""))
		#expect(opf.contains("<dc:identifier id=\"pub-id\">\(expectedEscaped)</dc:identifier>"))
		#expect(EPUB3Generator.escapeXML("a&b\"c") == "a&amp;b&quot;c")
	}
}
