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
@testable import Account
import Articles
import AO3Kit
import SwiftSoup
@testable import Nectar

@MainActor @Suite(.serialized) struct EPUB3GeneratorTests {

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

	@Test("generateEPUB hydrates metadata-only Article (isBodyLoaded == false) from account workContent")
	func generateEPUBHydratesLazyBodyArticle() async throws {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent("EPUBLazyHydration-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: folder) }

		let account = Account(dataFolder: folder.path, type: .onMyMac, accountID: "epub-lazy-\(UUID().uuidString)")
		let shelfURL = Account.makeManualImportShelfURL()
		let shelf = account.createFeed(with: "Lazy EPUB Shelf", url: shelfURL, feedID: shelfURL, homePageURL: nil)
		account.addFeedToTreeAtTopLevel(shelf)

		let link = AO3ImportedLink(permalink: "https://archiveofourown.org/works/999001", ao3WorkID: "999001")
		_ = await account.importAO3Items(
			workLinks: [link],
			seriesIDs: [],
			destination: .existingShelf(shelf),
			fetchMetadataInBackground: false
		)

		let fetched = await account.fetchArticlesAsync(.feed(shelf))
		let stored = try #require(fetched.first)

		let chapterHTML = "<div id=\"chapters\"><div class=\"chapter\" id=\"chapter-1\"><h3 class=\"title\">Chapter 1</h3><p>Hydrated story body fetched from workContent for EPUB export.</p></div></div>"
		await account.setPendingContentUpdateAsync(chapterHTML, forArticleID: stored.articleID)
		await account.resolvePendingContentUpdateAsync(forArticleID: stored.articleID, accept: true)
		// Construct a metadata-only Article mirroring a cold-cache timeline fetch.
		let unhydrated = Article(
			accountID: stored.accountID,
			articleID: stored.articleID,
			feedID: stored.feedID,
			uniqueID: stored.uniqueID,
			title: stored.title,
			contentHTML: nil,
			contentText: nil,
			markdown: nil,
			url: stored.rawLink,
			externalURL: stored.rawExternalLink,
			summary: stored.summary,
			imageURL: stored.rawImageLink,
			datePublished: stored.datePublished,
			dateModified: stored.dateModified,
			authors: stored.authors,
			bookKey: stored.bookKey,
			hasContent: true,
			hasPendingUpdate: false,
			isBodyLoaded: false,
			status: stored.status
		)

		let epubURL = try await EPUB3Generator.generateEPUB(for: unhydrated, account: account, includeAnnotations: false)
		defer { try? FileManager.default.removeItem(at: epubURL) }

		let rawChapterXHTML = try EPUB3Generator.readEPUBEntryForTesting("EPUB/text/chapter-1.xhtml", from: epubURL)
		let chapterXHTML = try #require(rawChapterXHTML)
		#expect(chapterXHTML.contains("Hydrated story body fetched from workContent"))
	}

	@Test("Extracted preface deduplicates stats, strips nectar-series links, and resolves root-relative AO3 URLs")
	func extractedPrefaceSanitizesLinksAndDeduplicatesStats() {
		let article = Self.makeArticle()
		let extractedPreface = """
		<div id="ao3Preface">
			<dl class="tags">
				<dt>Fandom:</dt><dd><a href="/tags/Original%20Work/works">Original Work</a></dd>
				<dt>Series:</dt><dd>Part 2 of <a href="/series/1731298">Test Series</a>
					<span class="ao3SeriesPrefaceLinks"><a href="nectar-series:first?ao3id=1731298">First</a> · Previous · Next</span>
				</dd>
				<dt>Published:</dt><dd>2023-11-14</dd>
				<dt>Words:</dt><dd>1,234</dd>
			</dl>
		</div>
		"""

		let preface = EPUB3Generator.buildPrefaceHTML(
			article: article,
			authorStr: "AuthorOne",
			language: "en",
			hasWorkskin: false,
			extractedPrefaceHTML: extractedPreface
		)

		#expect(!preface.contains("class=\"stats-block\""))
		#expect(!preface.contains("ao3SeriesPrefaceLinks"))
		#expect(!preface.contains("nectar-series:"))
		#expect(preface.contains("href=\"https://archiveofourown.org/tags/Original%20Work/works\""))
		#expect(preface.contains("href=\"https://archiveofourown.org/series/1731298\""))
	}

	@Test("DOM sanitization strips active elements, HTML4 align, series footer, and empty chapter prefaces while preserving afterword and Archive comment link")
	func domSanitizationAndAfterwordArchivePrompt() async throws {
		let dirtyHTML = """
		<div id="ao3Preface"><dl class="tags"><dt>Published:</dt><dd>2020-03-26</dd></dl></div>
		<div id="chapters">
			<div class="chapter" id="chapter-1">
				<div class="chapter preface group">
					<h2 class="heading"><a href="/works/12345/chapters/55876168">Chapter 1</a>: Opening</h2>
				</div>
				<p align="justify" onclick="alert(1)">Story paragraph with enough content.</p>
				<script>console.log("strip me")</script>
			</div>
		</div>
		<div class="afterword preface group">
			<div id="work_endnotes" class="end notes module"><p>Thank you for reading!</p></div>
			<div id="series" class="series module"><p>Series nav to strip</p></div>
			<div id="children" class="children module"><h3>Works inspired by this one:</h3><ul><li><a href="/works/99999">Spin-off</a></li></ul></div>
		</div>
		<div id="ao3SeriesFooter"><a href="nectar-series:next?ao3id=100">Next</a></div>
		"""
		let status = ArticleStatus(articleID: "art-sanitize", read: false, starred: false, dateArrived: Date())
		let article = Article(
			accountID: "acct-1",
			articleID: "art-sanitize",
			feedID: "feed-1",
			uniqueID: "12345",
			title: "Sanitize Work",
			contentHTML: dirtyHTML,
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/12345",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: nil,
			bookKey: "ao3-work:12345",
			status: status
		)

		let epubURL = try await EPUB3Generator.generateEPUB(
			for: article,
			account: nil,
			includeAnnotations: false,
			includeChapterCommentLinks: true
		)
		defer { try? FileManager.default.removeItem(at: epubURL) }

		let ch1 = try #require(try EPUB3Generator.readEPUBEntryForTesting("EPUB/text/chapter-1.xhtml", from: epubURL))
		#expect(!ch1.contains("align=\"justify\""))
		#expect(!ch1.contains("onclick="))
		#expect(!ch1.contains("<script"))
		#expect(!ch1.contains("ao3SeriesFooter"))
		#expect(!ch1.contains("nectar-series:"))
		#expect(!ch1.contains("class=\"chapter preface group\""))
		#expect(ch1.contains("class=\"chapter-comment-box\""))
		#expect(ch1.contains("href=\"https://archiveofourown.org/works/12345/chapters/55876168#comments\""))
		#expect(ch1.contains("Leave a comment on Chapter 1"))

		let afterword = try #require(try EPUB3Generator.readEPUBEntryForTesting("EPUB/text/afterword.xhtml", from: epubURL))
		#expect(afterword.contains("Thank you for reading!"))
		#expect(afterword.contains("Works inspired by this one:"))
		#expect(afterword.contains("href=\"https://archiveofourown.org/works/99999\""))
		#expect(!afterword.contains("Series nav to strip"))
		#expect(afterword.contains("Please drop by the Archive and <a href=\"https://archiveofourown.org/works/12345#comments\">comment</a> to let the creator know if you enjoyed their work!"))
	}

	@Test("Per-chapter comment links default to false and are backed up")
	func chapterCommentLinksDefaultFalseAndBackedUp() async throws {
		#expect(!AppDefaults.shared.includeChapterCommentLinksInEPUB)
		#expect(!AppDefaults.shared.showChapterCommentLinksInReader)
		#expect(AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.includeChapterCommentLinksInEPUB))
		#expect(AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.showChapterCommentLinksInReader))

		let article = Self.makeArticle()
		let epubURL = try await EPUB3Generator.generateEPUB(
			for: article,
			account: nil,
			includeAnnotations: false,
			includeChapterCommentLinks: false
		)
		defer { try? FileManager.default.removeItem(at: epubURL) }

		let ch1 = try #require(try EPUB3Generator.readEPUBEntryForTesting("EPUB/text/chapter-1.xhtml", from: epubURL))
		#expect(!ch1.contains("chapter-comment-box"))

		let afterword = try #require(try EPUB3Generator.readEPUBEntryForTesting("EPUB/text/afterword.xhtml", from: epubURL))
		#expect(afterword.contains("https://archiveofourown.org/works/12345#comments"))
	}

	@Test("SeriesOmnibusEPUBGenerator orders parts, skips empty bodies, and aggregates authors")
	func seriesOmnibusGeneratesValidArchiveWithOrderedPartsAndAuthors() async throws {
		let part2Status = ArticleStatus(articleID: "omni-2", read: false, starred: false, dateArrived: Date())
		let part2 = Article(
			accountID: "acct-1",
			articleID: "omni-2",
			feedID: "feed-1",
			uniqueID: "2002",
			title: "Second Part",
			contentHTML: "<p>Body of the second part in the series.</p>",
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/2002",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: Author(authorID: "a-b", name: "BetaAuthor", url: nil, avatarURL: nil, emailAddress: nil).map { [$0] },
			bookKey: "ao3-work:2002",
			status: part2Status
		)
		let part1Status = ArticleStatus(articleID: "omni-1", read: false, starred: false, dateArrived: Date())
		let part1 = Article(
			accountID: "acct-1",
			articleID: "omni-1",
			feedID: "feed-1",
			uniqueID: "2001",
			title: "First Part",
			contentHTML: "<p>Body of the first part in the series.</p>",
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/2001",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: Author(authorID: "a-a", name: "AlphaAuthor", url: nil, avatarURL: nil, emailAddress: nil).map { [$0] },
			bookKey: "ao3-work:2001",
			status: part1Status
		)
		let emptyStatus = ArticleStatus(articleID: "omni-3", read: false, starred: false, dateArrived: Date())
		let emptyPart = Article(
			accountID: "acct-1",
			articleID: "omni-3",
			feedID: "feed-1",
			uniqueID: "2003",
			title: "Empty Part",
			contentHTML: nil,
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/2003",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: nil,
			bookKey: "ao3-work:2003",
			status: emptyStatus
		)

		let epubURL = try await SeriesOmnibusEPUBGenerator.generateOmnibusEPUB(
			seriesName: "Test Series",
			parts: [
				SeriesOmnibusEPUBGenerator.PartInput(partIndex: 2, article: part2),
				SeriesOmnibusEPUBGenerator.PartInput(partIndex: 3, article: emptyPart),
				SeriesOmnibusEPUBGenerator.PartInput(partIndex: 1, article: part1)
			],
			account: nil
		)
		defer { try? FileManager.default.removeItem(at: epubURL) }

		let mimetype = try #require(try EPUB3Generator.readEPUBEntryForTesting("mimetype", from: epubURL))
		#expect(mimetype == "application/epub+zip")

		let opf = try #require(try EPUB3Generator.readEPUBEntryForTesting("OEBPS/content.opf", from: epubURL))
		let part1Range = try #require(opf.range(of: "idref=\"part_001\""))
		let part2Range = try #require(opf.range(of: "idref=\"part_002\""))
		#expect(part1Range.lowerBound < part2Range.lowerBound)
		#expect(!opf.contains("part_003"))
		#expect(opf.contains("AlphaAuthor"))
		#expect(opf.contains("BetaAuthor"))

		let nav = try #require(try EPUB3Generator.readEPUBEntryForTesting("OEBPS/nav.xhtml", from: epubURL))
		#expect(nav.contains("Part 1: First Part"))
		#expect(nav.contains("Part 2: Second Part"))
		#expect(!nav.contains("Empty Part"))
	}

	@Test("SeriesOmnibusEPUBGenerator sanitizes internal Nectar markup, active tags, and relative AO3 links")
	func seriesOmnibusSanitizesInternalMarkupAndRelativeLinks() async throws {
		let dirtyHTML = """
		<span id="nectarState" data-starred="true"></span>
		<div class="ao3StubNotice">Stub notice</div>
		<p align="justify" onclick="alert(1)">Story text <a href="/works/777">linked work</a></p>
		<script>evil()</script>
		<a href="nectar-series:open">Series link</a>
		"""
		let status = ArticleStatus(articleID: "omni-dirty", read: false, starred: false, dateArrived: Date())
		let article = Article(
			accountID: "acct-1",
			articleID: "omni-dirty",
			feedID: "feed-1",
			uniqueID: "7770",
			title: "Dirty Part",
			contentHTML: dirtyHTML,
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/7770",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: nil,
			bookKey: "ao3-work:7770",
			status: status
		)

		let epubURL = try await SeriesOmnibusEPUBGenerator.generateOmnibusEPUB(
			seriesName: "Sanitized Series",
			parts: [SeriesOmnibusEPUBGenerator.PartInput(partIndex: 1, article: article)],
			account: nil
		)
		defer { try? FileManager.default.removeItem(at: epubURL) }

		let part1 = try #require(try EPUB3Generator.readEPUBEntryForTesting("OEBPS/text/part_001.xhtml", from: epubURL))
		#expect(!part1.contains("nectarState"))
		#expect(!part1.contains("ao3StubNotice"))
		#expect(!part1.contains("<script"))
		#expect(!part1.contains("onclick="))
		#expect(!part1.contains("align=\"justify\""))
		#expect(!part1.contains("nectar-series:"))
		#expect(part1.contains("href=\"https://archiveofourown.org/works/777\""))
		#expect(part1.contains("Story text"))
	}

	@Test("EPUB3 preface sanitizes summary HTML and escapes series, collection, and fallback author URLs")
	func prefaceSanitizesSummaryAndEscapesHrefs() throws {
		let status = ArticleStatus(articleID: "art-sec", read: false, starred: false, dateArrived: Date())
		let author = Author(authorID: "auth-1", name: "Jane & \"Doe\"", url: nil, avatarURL: nil, emailAddress: nil)
		let article = Article(
			accountID: "acct",
			articleID: "art-sec",
			feedID: "feed",
			uniqueID: "uid-sec",
			title: "Security Test",
			contentHTML: "<p>Body</p>",
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/999",
			externalURL: nil,
			summary: "<p onclick=\"alert(1)\">Summary text</p><script>alert(2)</script><iframe src=\"https://evil.test\"></iframe>",
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: author.map { [$0] },
			series: [ArticleSeriesEntry(name: "S1", index: 1, ao3ID: "12&\"3")],
			collections: [ArticleCollectionEntry(name: "C1", slug: "col&\"1")],
			status: status
		)

		let html = EPUB3Generator.buildPrefaceHTML(
			article: article,
			authorStr: "Jane",
			language: "en",
			hasWorkskin: false,
			extractedPrefaceHTML: nil
		)
		#expect(!html.contains("<script"))
		#expect(!html.contains("<iframe"))
		#expect(!html.contains("onclick="))
		#expect(html.contains("Summary text"))
		#expect(!html.contains("12&\"3"))
		#expect(!html.contains("col&\"1"))

		let parser = XMLParser(data: Data(html.utf8))
		#expect(parser.parse())
	}

	@Test("sanitizeEPUBDOM strips unsafe URL schemes, base, and meta http-equiv")
	func sanitizeEPUBDOMStripsUnsafeSchemesAndMeta() throws {
		let raw = """
		<base href="https://evil.test/">
		<meta http-equiv="refresh" content="0;url=https://evil.test">
		<a href="javascript:alert(1)">BadJS</a>
		<a href="vbscript:msgbox(1)">BadVBS</a>
		<a href="#ch1">Fragment</a>
		<a href="https://example.com">SafeHTTPS</a>
		<img src="javascript:alert(1)" alt="bad"/>
		<img src="../images/ok.png" alt="ok"/>
		"""
		let doc = try SwiftSoup.parseBodyFragment(raw)
		let body = try #require(doc.body())
		EPUB3Generator.sanitizeEPUBDOM(body)
		let output = try body.html()
		#expect(!output.contains("<base"))
		#expect(!output.contains("http-equiv"))
		#expect(!output.contains("javascript:"))
		#expect(!output.contains("vbscript:"))
		#expect(output.contains("href=\"#ch1\""))
		#expect(output.contains("href=\"https://example.com\""))
		#expect(output.contains("src=\"../images/ok.png\""))
	}

	@Test func sanitizeFilenameRejectsDotSegmentsControlCharsAndExcessLength() {
		#expect(EPUB3Generator.sanitizeFilename(".") == "Unknown")
		#expect(EPUB3Generator.sanitizeFilename("..") == "Unknown")
		#expect(SeriesOmnibusEPUBGenerator.sanitizeFilename(".") == "Series-Omnibus")
		#expect(SeriesOmnibusEPUBGenerator.sanitizeFilename("..") == "Series-Omnibus")

		let withControls = EPUB3Generator.sanitizeFilename("Title\r\nInjected\u{0000}Name")
		#expect(!withControls.contains("\r"))
		#expect(!withControls.contains("\n"))
		#expect(!withControls.contains("\u{0000}"))

		let longInput = String(repeating: "a", count: 300)
		#expect(EPUB3Generator.sanitizeFilename(longInput).count <= 80)
		#expect(SeriesOmnibusEPUBGenerator.sanitizeFilename(longInput).count <= 80)
	}

	@Test func normalizeLanguageRejectsXMLInjectionAndNonBCP47() {
		#expect(EPUB3Generator.normalizeLanguage("en-US") == "en-us")
		#expect(EPUB3Generator.normalizeLanguage("zh_Hant") == "zh-hant")
		#expect(EPUB3Generator.normalizeLanguage("en\"><script>alert(1)</script>") == "en")
		#expect(EPUB3Generator.normalizeLanguage("en&amp;fr") == "en")
		#expect(EPUB3Generator.normalizeLanguage("") == "en")
	}

	@Test func sanitizeEPUBDOMStripsStyleSvgMathDangerousURIsAndWorkskinImports() throws {
		let raw = """
		<style>@import url("https://evil.example/a.css");</style>
		<svg><script>alert(1)</script></svg>
		<math><mi>x</mi></math>
		<a xlink:href="javascript:alert(1)" formaction="javascript:alert(2)">Link</a>
		<img src="data:image/svg+xml,<svg/>" alt="svg"/>
		<img src="data:image/png;base64,AAAA" alt="png"/>
		"""
		let doc = try SwiftSoup.parseBodyFragment(raw)
		let body = try #require(doc.body())
		EPUB3Generator.sanitizeEPUBDOM(body)
		let output = try body.html()
		#expect(!output.contains("<style"))
		#expect(!output.contains("<svg"))
		#expect(!output.contains("<math"))
		#expect(!output.contains("xlink:href"))
		#expect(!output.contains("formaction"))
		#expect(!output.contains("data:image/svg+xml"))
		#expect(output.contains("data:image/png;base64,AAAA"))

		let css = "@import url('https://evil.example/track.css');\nbody { color: black; }"
		let strippedCSS = EPUB3Generator.stripCSSImportRules(from: css)
		#expect(!strippedCSS.lowercased().contains("@import"))
		#expect(strippedCSS.contains("body { color: black; }"))

		let obfuscatedCSS = "@/*bypass*/import /*x*/ url('https://evil.example/track.css');\np { margin: 0; }"
		let strippedObfuscated = EPUB3Generator.stripCSSImportRules(from: obfuscatedCSS)
		#expect(!strippedObfuscated.lowercased().contains("@import"))
		#expect(!strippedObfuscated.contains("evil.example"))
		#expect(strippedObfuscated.contains("p { margin: 0; }"))
	}

	@Test func removeEmptyChapterPrefacesPrunesOnlyEmptyWrappers() throws {
		let raw = """
		<div class="chapter" id="chapter-1">
			<div class="chapter preface group">   </div>
			<div class="chapter preface group"><p>Author note</p></div>
			<div class="userstuff"><p>Body</p></div>
		</div>
		"""
		let doc = try SwiftSoup.parseBodyFragment(raw)
		let body = try #require(doc.body())
		EPUB3Generator.removeEmptyChapterPrefaces(body)
		let remaining = try body.select("div.chapter.preface.group")
		#expect(remaining.size() == 1)
		#expect(try remaining.first()?.text() == "Author note")
	}

	@Test func omnibusGeneratorRemovesOutputDirectoryOnNoContentFailure() async throws {
		let omnibusRoot = FileManager.default.temporaryDirectory
			.appendingPathComponent("NectarOmnibusExports", isDirectory: true)
		let before = Set((try? FileManager.default.contentsOfDirectory(atPath: omnibusRoot.path)) ?? [])

		let status = ArticleStatus(articleID: "empty-art", read: false, starred: false, dateArrived: Date())
		let emptyArticle = Article(
			accountID: "acct-1",
			articleID: "empty-art",
			feedID: "feed-1",
			uniqueID: "99999",
			title: "Undownloaded Part",
			contentHTML: nil,
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/99999",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: nil,
			status: status
		)
		let part = SeriesOmnibusEPUBGenerator.PartInput(partIndex: 1, article: emptyArticle)

		var didThrow = false
		do {
			_ = try await SeriesOmnibusEPUBGenerator.generateOmnibusEPUB(
				seriesName: "Empty Series",
				parts: [part],
				account: nil,
				onProgress: nil
			)
		} catch {
			didThrow = true
		}

		#expect(didThrow)
		let after = Set((try? FileManager.default.contentsOfDirectory(atPath: omnibusRoot.path)) ?? [])
		#expect(after.subtracting(before).isEmpty)
	}
}
