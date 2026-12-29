//
//  EPUB3Generator.swift
//  Nectar
//
//  Generates Standard Ebooks & AO3 compliant EPUB 3.3 archives from Nectar articles,
//  preserving complete metadata, author workskins, personal annotations, and typography.
//

import Foundation
import RSCore
import Articles
import Account
import ActivityLog
import AnnotationsKit
import ArticlesDatabase
import AO3Kit
import SwiftSoup
import ZIPFoundation

public enum EPUBExportError: LocalizedError {
	case noContent(String)
	case compressionFailed(String)
	case packagingFailed(String)

	public var errorDescription: String? {
		switch self {
		case .noContent(let message):
			return message
		case .compressionFailed(let message):
			return "Decompression failed: \(message)"
		case .packagingFailed(let message):
			return "EPUB packaging failed: \(message)"
		}
	}
}

public final class EPUB3Generator {

	public struct Chapter {
		public let title: String
		public let bodyHTML: String
		public let chapterID: String
		public let commentURL: String?

		public init(title: String, bodyHTML: String, chapterID: String, commentURL: String? = nil) {
			self.title = title
			self.bodyHTML = bodyHTML
			self.chapterID = chapterID
			self.commentURL = commentURL
		}
	}

	// MARK: - Public Export API

	@concurrent
	public static func generateEPUB(
		for inputArticle: Article,
		account: Account?,
		includeAnnotations: Bool? = nil,
		includeChapterCommentLinks: Bool? = nil
	) async throws -> URL {
		let initialTitle = inputArticle.title ?? "Untitled"
		let activityID = await MainActor.run {
			let id = ActivityLog.shared.createActivity(owner: .app, kind: .exportEPUB(title: initialTitle), detail: initialTitle)
			ActivityLog.shared.didStart(id: id)
			return id
		}
		do {
			let url = try await generateEPUBArchive(
				for: inputArticle,
				account: account,
				includeAnnotations: includeAnnotations,
				includeChapterCommentLinks: includeChapterCommentLinks
			)
			await MainActor.run {
				ActivityLog.shared.didComplete(id: activityID, message: url.lastPathComponent)
				Haptics.notification(.success)
			}
			return url
		} catch {
			await MainActor.run {
				ActivityLog.shared.didFail(id: activityID, error: error)
				Haptics.notification(.error)
			}
			throw error
		}
	}

	@concurrent
	private static func generateEPUBArchive(
		for inputArticle: Article,
		account: Account?,
		includeAnnotations: Bool?,
		includeChapterCommentLinks: Bool?
	) async throws -> URL {
		// 1. Hydrate Story Content On Demand (Schema v7 lazy bodies)
		let article: Article
		if !inputArticle.isBodyLoaded, let account {
			let hydrated = await account.fetchArticlesAsync(.articleIDs([inputArticle.articleID]))
			article = hydrated.first ?? inputArticle
		} else {
			article = inputArticle
		}

		guard let storedHTML = article.contentHTML, !storedHTML.isEmpty else {
			throw EPUBExportError.noContent(
				NSLocalizedString("This work's story text has not been downloaded yet. Open the work in the reader first to load chapters.", comment: "Error message")
			)
		}

		let decompressedHTML = ContentHTMLCompression.decompress(storedHTML) ?? storedHTML
		guard hasStoryContent(decompressedHTML) else {
			throw EPUBExportError.noContent(
				NSLocalizedString("The cached content does not contain body text. Open the work to refresh chapters.", comment: "Error message")
			)
		}

		// 2. Fetch User Annotations (opt-in only; off by default for privacy)
		let shouldIncludeAnnotations: Bool
		if let includeAnnotations {
			shouldIncludeAnnotations = includeAnnotations
		} else {
			shouldIncludeAnnotations = await MainActor.run { AppDefaults.shared.includeAnnotationsInEPUBExport }
		}
		let shouldIncludeChapterCommentLinks: Bool
		if let includeChapterCommentLinks {
			shouldIncludeChapterCommentLinks = includeChapterCommentLinks
		} else {
			shouldIncludeChapterCommentLinks = await MainActor.run { AppDefaults.shared.includeChapterCommentLinksInEPUB }
		}
		var annotations: [Annotation] = []
		if shouldIncludeAnnotations, let account {
			let fetched = await account.annotations.fetchAnnotations(forBookKey: article.bookKey)
			annotations = Self.exportableAnnotations(from: fetched)
		}

		// 3. Prepare Work Directory
		let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("EPUBExport-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let epubPayloadDir = tempDir.appendingPathComponent("payload")
		let metaInfDir = epubPayloadDir.appendingPathComponent("META-INF")
		let epubDir = epubPayloadDir.appendingPathComponent("EPUB")
		let cssDir = epubDir.appendingPathComponent("css")
		let textDir = epubDir.appendingPathComponent("text")

		try FileManager.default.createDirectory(at: metaInfDir, withIntermediateDirectories: true)
		try FileManager.default.createDirectory(at: cssDir, withIntermediateDirectories: true)
		try FileManager.default.createDirectory(at: textDir, withIntermediateDirectories: true)

		// 4. Extract Workskin & Chapters
		let workTitle = article.title ?? "Untitled"
		let (chapters, workskinCSS, afterwordHTML, extractedPrefaceHTML) = extractWorkskinAndChapters(from: decompressedHTML, workTitle: workTitle)
		guard !chapters.isEmpty else {
			throw EPUBExportError.noContent(NSLocalizedString("Could not extract any chapters from story text.", comment: "Error message"))
		}

		let hasWorkskin = !workskinCSS.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
		let hasAnnotations = !annotations.isEmpty

		// 5. Write mimetype (uncompressed application/epub+zip)
		let mimetypeURL = epubPayloadDir.appendingPathComponent("mimetype")
		try "application/epub+zip".write(to: mimetypeURL, atomically: true, encoding: .utf8)

		// 6. Write META-INF/container.xml
		let containerURL = metaInfDir.appendingPathComponent("container.xml")
		let containerXML = """
		<?xml version="1.0" encoding="UTF-8"?>
		<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">
		  <rootfiles>
		    <rootfile full-path="EPUB/content.opf" media-type="application/oebps-package+xml"/>
		  </rootfiles>
		</container>
		"""
		try containerXML.write(to: containerURL, atomically: true, encoding: .utf8)

		// 7. Write Stylesheets
		try coreCSS.write(to: cssDir.appendingPathComponent("core.css"), atomically: true, encoding: .utf8)
		try seCSS.write(to: cssDir.appendingPathComponent("se.css"), atomically: true, encoding: .utf8)
		try pageStylesCSS.write(to: cssDir.appendingPathComponent("page_styles.css"), atomically: true, encoding: .utf8)

		if hasWorkskin {
			let sanitizedWorkskin = Self.stripCSSImportRules(from: workskinCSS)
			try sanitizedWorkskin.write(to: cssDir.appendingPathComponent("workskin.css"), atomically: true, encoding: .utf8)
		}
		if hasAnnotations {
			try annotationsCSS.write(to: cssDir.appendingPathComponent("annotations.css"), atomically: true, encoding: .utf8)
		}

		// 8. Write Text Partitions
		let authorStr = article.authors?.compactMap(\.name).joined(separator: ", ") ?? "Anonymous"
		let language = normalizeLanguage(article.language)
		var splitFiles: [(relPath: String, title: String, props: String?)] = []

		// 8.1 Preface
		let prefaceHTML = buildPrefaceHTML(
			article: article,
			authorStr: authorStr,
			language: language,
			hasWorkskin: hasWorkskin,
			extractedPrefaceHTML: extractedPrefaceHTML
		)
		try prefaceHTML.write(to: textDir.appendingPathComponent("preface.xhtml"), atomically: true, encoding: .utf8)
		splitFiles.append(("text/preface.xhtml", "Preface", nil))

		// 8.2 Chapters with Workskin Wrapper Preserved
		for (index, ch) in chapters.enumerated() {
			let filename = "chapter-\(index + 1).xhtml"
			let formattedBody = ensureXHTML(ch.bodyHTML)
			let workskinLink = hasWorkskin ? "<link rel=\"stylesheet\" type=\"text/css\" href=\"../css/workskin.css\"/>" : ""
			let chapterNumber = ch.chapterID.hasPrefix("chapter-")
				? String(ch.chapterID.dropFirst("chapter-".count))
				: "\(index + 1)"
			let chapterCommentBoxHTML: String
			if shouldIncludeChapterCommentLinks, let commentURL = ch.commentURL, !commentURL.isEmpty {
				chapterCommentBoxHTML = """
			      <aside class="chapter-comment-box" epub:type="footnote">
			        <a href="\(escapeXML(commentURL))">Leave a comment on Chapter \(escapeXML(chapterNumber))</a>
			      </aside>
			"""
			} else {
				chapterCommentBoxHTML = ""
			}

			let chapterXHTML = """
			<?xml version="1.0" encoding="UTF-8"?>
			<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="\(language)" xml:lang="\(language)">
			  <head>
			    <title>\(escapeXML(ch.title)) - \(escapeXML(workTitle))</title>
			    <link rel="stylesheet" type="text/css" href="../css/core.css"/>
			    <link rel="stylesheet" type="text/css" href="../css/se.css"/>
			    <link rel="stylesheet" type="text/css" href="../css/page_styles.css"/>
			    \(workskinLink)
			  </head>
			  <body epub:type="bodymatter">
			    <section id="\(escapeXML(ch.chapterID))" epub:type="chapter" role="doc-chapter">
			      <header class="chapter-header">
			        <h2 class="chapter-title">\(escapeXML(ch.title))</h2>
			      </header>
			      <div id="workskin" class="userstuff">
			        \(formattedBody)
			      </div>
			\(chapterCommentBoxHTML)
			    </section>
			  </body>
			</html>
			"""
			try chapterXHTML.write(to: textDir.appendingPathComponent(filename), atomically: true, encoding: .utf8)
			splitFiles.append(("text/\(filename)", ch.title, nil))
		}

		// 8.3 Afterword (preserves endnotes / inspired-by works + EPUB-only AO3 comment link)
		let archiveCommentHTML: String = {
			guard let workURL = canonicalAO3WorkURL(for: article) else { return "" }
			let base = workURL.absoluteString.components(separatedBy: "#").first ?? workURL.absoluteString
			let commentsURL = "\(base)#comments"
			return "<p class=\"archive-comment-prompt\">Please drop by the Archive and <a href=\"\(escapeXML(commentsURL))\">comment</a> to let the creator know if you enjoyed their work!</p>"
		}()
		let hasExtractedAfterword = afterwordHTML.map(hasStoryContent) ?? false
		if hasExtractedAfterword || !archiveCommentHTML.isEmpty {
			let formattedAfterword = hasExtractedAfterword ? ensureXHTML(afterwordHTML ?? "") : ""
			let workskinLink = hasWorkskin ? "<link rel=\"stylesheet\" type=\"text/css\" href=\"../css/workskin.css\"/>" : ""
			let afterwordXHTML = """
			<?xml version="1.0" encoding="UTF-8"?>
			<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="\(language)" xml:lang="\(language)">
			  <head>
			    <title>Afterword - \(escapeXML(workTitle))</title>
			    <link rel="stylesheet" type="text/css" href="../css/core.css"/>
			    <link rel="stylesheet" type="text/css" href="../css/se.css"/>
			    <link rel="stylesheet" type="text/css" href="../css/page_styles.css"/>
			    \(workskinLink)
			  </head>
			  <body epub:type="backmatter">
			    <section id="afterword" epub:type="afterword" role="doc-afterword" class="endnotes-section">
			      <header class="chapter-header">
			        <h2 class="chapter-title">Afterword</h2>
			      </header>
			      <div id="workskin" class="userstuff">
			        \(formattedAfterword)
			        \(archiveCommentHTML)
			      </div>
			    </section>
			  </body>
			</html>
			"""
			try afterwordXHTML.write(to: textDir.appendingPathComponent("afterword.xhtml"), atomically: true, encoding: .utf8)
			splitFiles.append(("text/afterword.xhtml", "Afterword", nil))
		}

		// 8.4 Reader Annotations Chapter
		if hasAnnotations {
			let annotationsHTML = buildAnnotationsHTML(annotations: annotations, workTitle: workTitle, language: language)
			try annotationsHTML.write(to: textDir.appendingPathComponent("reader-notes.xhtml"), atomically: true, encoding: .utf8)
			splitFiles.append(("text/reader-notes.xhtml", "Reader Highlights & Notes", nil))
		}

		// 9. Write Navigation Document (toc.xhtml) & NCX (toc.ncx)
		let tocXHTML = buildNavigationDocument(splitFiles: splitFiles, language: language)
		try tocXHTML.write(to: epubDir.appendingPathComponent("toc.xhtml"), atomically: true, encoding: .utf8)

		let canonicalID = article.preferredURL?.absoluteString.components(separatedBy: "?").first ?? "urn:uuid:\(UUID().uuidString)"
		let tocNCX = buildNCXDocument(splitFiles: splitFiles, workTitle: workTitle, canonicalID: canonicalID, language: language)
		try tocNCX.write(to: epubDir.appendingPathComponent("toc.ncx"), atomically: true, encoding: .utf8)

		// 10. Write Package Document (content.opf)
		let contentOPF = buildContentOPF(
			article: article,
			authorStr: authorStr,
			splitFiles: splitFiles,
			canonicalID: canonicalID,
			language: language,
			hasWorkskin: hasWorkskin,
			hasAnnotations: hasAnnotations
		)
		try contentOPF.write(to: epubDir.appendingPathComponent("content.opf"), atomically: true, encoding: .utf8)

		// 11. Bundle EPUB Container
		let safeAuthor = sanitizeFilename(authorStr)
		let safeTitle = sanitizeFilename(workTitle)
		let finalFileName = "\(safeAuthor) — \(safeTitle).epub"

		let exportsDir = FileManager.default.temporaryDirectory
			.appendingPathComponent("NectarExports", isDirectory: true)
			.appendingPathComponent(UUID().uuidString, isDirectory: true)
		try FileManager.default.createDirectory(at: exportsDir, withIntermediateDirectories: true)
		let finalEPUBURL = exportsDir.appendingPathComponent(finalFileName)

		try packageEPUB(from: epubPayloadDir, to: finalEPUBURL)
		return finalEPUBURL
	}

	/// Packages an EPUB 3.3 payload directory into an archive where `mimetype`
	/// is the first entry and stored uncompressed (`.none`), followed by
	/// `META-INF/` and `EPUB/` entries compressed with `.deflate`.
	private static func packageEPUB(from payloadDir: URL, to destinationURL: URL) throws {
		let archive = try Archive(url: destinationURL, accessMode: .create)
		try archive.addEntry(with: "mimetype", relativeTo: payloadDir, compressionMethod: .none)

		let fileManager = FileManager.default
		for subdir in ["META-INF", "EPUB"] {
			let subdirURL = payloadDir.appendingPathComponent(subdir, isDirectory: true)
			guard let enumerator = fileManager.enumerator(
				at: subdirURL,
				includingPropertiesForKeys: [.isDirectoryKey],
				options: [.skipsHiddenFiles]
			) else {
				continue
			}

			var filePaths: [String] = []
			for case let fileURL as URL in enumerator {
				let values = try fileURL.resourceValues(forKeys: [.isDirectoryKey])
				if values.isDirectory == true { continue }
				let relPath = fileURL.path.replacingOccurrences(of: payloadDir.path + "/", with: "")
				filePaths.append(relPath)
			}

			for relPath in filePaths.sorted() {
				try archive.addEntry(with: relPath, relativeTo: payloadDir, compressionMethod: .deflate)
			}
		}
	}

	/// Extracts a UTF-8 text entry from a generated `.epub` archive for unit tests.
	static func readEPUBEntryForTesting(_ path: String, from epubURL: URL) throws -> String? {
		let archive = try Archive(url: epubURL, accessMode: .read)
		guard let entry = archive[path] else { return nil }
		var data = Data()
		_ = try archive.extract(entry) { chunk in
			data.append(chunk)
		}
		return String(data: data, encoding: .utf8)
	}

	// MARK: - Workskin & Chapter Parsing

	static func canonicalAO3WorkURL(for article: Article) -> URL? {
		if let workID = AO3Link.workID(fromBookKey: article.bookKey) {
			return AO3Link.workURL(id: workID)
		}
		if let preferred = article.preferredURL, AO3Link.isAO3Host(preferred) {
			return preferred
		}
		return nil
	}

	/// Resolves a chapter heading anchor (`/works/<id>/chapters/<chapterID>` or full AO3 URL)
	/// into a canonical `#comments` URL for EPUB chapter comment boxes.
	static func chapterCommentURL(fromHref rawHref: String?) -> String? {
		guard let rawHref else { return nil }
		let trimmed = rawHref.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, trimmed.contains("/chapters/") else { return nil }

		let resolved: String
		if trimmed.hasPrefix("/") && !trimmed.hasPrefix("//") {
			resolved = "https://\(AO3Link.canonicalHost)\(trimmed)"
		} else if trimmed.hasPrefix("//") {
			resolved = "https:\(trimmed)"
		} else {
			resolved = trimmed
		}

		guard var components = URLComponents(string: resolved),
		      let host = components.host?.lowercased(),
		      host == AO3Link.canonicalHost || host.hasSuffix(".\(AO3Link.canonicalHost)") else {
			return nil
		}
		components.scheme = "https"
		components.host = AO3Link.canonicalHost
		components.query = nil
		components.fragment = "comments"
		return components.url?.absoluteString
	}

	/// Sanitizes an extracted DOM tree for EPUB 3.3 compliance:
	/// - Strips Nectar-only interactive navigation (`nectar-series:`, `#ao3SeriesFooter`, `.ao3SeriesPrefaceLinks`, `#nectarState`, `.ao3StubNotice`)
	/// - Strips active/form elements (`script`, `iframe`, `object`, `embed`, `form`, `input`, `button`) and inline `on*` event attributes
	/// - Removes deprecated HTML4 `align` attributes
	/// - Resolves root-relative AO3 links (`/tags/...`, `/series/...`, `/works/...`, etc.) to `https://archiveofourown.org/...`
	/// - Removes empty `.chapter.preface.group` wrappers left after stripping chapter headings
	static func stripCSSImportRules(from css: String) -> String {
		let withoutComments = css.replacingOccurrences(
			of: #"/\*[\s\S]*?\*/"#,
			with: "",
			options: .regularExpression
		)
		return withoutComments.replacingOccurrences(
			of: #"(?im)@import\s+(?:url\([^)]*\)|"[^"]*"|'[^']*')[^;]*;?"#,
			with: "",
			options: .regularExpression
		)
	}

	static func sanitizeEPUBDOM(_ root: Element) {
		_ = try? root.select(".ao3SeriesPrefaceLinks, #ao3SeriesFooter, a[href^=nectar-series:], #nectarState, .ao3StubNotice, .ao3ChapterCommentBox").remove()
		_ = try? root.select("script, iframe, object, embed, form, input, button, base, meta, style, link, svg, math, textarea, select").remove()

		if let allElements = try? root.getAllElements() {
			for el in allElements.array() {
				if el.hasAttr("align") {
					_ = try? el.removeAttr("align")
				}
				if let attrs = el.getAttributes() {
					for attr in attrs.asList() {
						let key = attr.getKey()
						let lowerKey = key.lowercased()
						if lowerKey.hasPrefix("on") {
							_ = try? el.removeAttr(key)
						} else if lowerKey == "xlink:href" || lowerKey == "formaction" {
							let val = attr.getValue().trimmingCharacters(in: .whitespacesAndNewlines)
							if let scheme = extractedURLScheme(from: val),
							   !["http", "https", "mailto"].contains(scheme) {
								_ = try? el.removeAttr(key)
							}
						}
					}
				}
			}
		}

		if let links = try? root.select("a[href]") {
			for link in links.array() {
				guard let href = try? link.attr("href") else { continue }
				let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
				if trimmed.hasPrefix("/") && !trimmed.hasPrefix("//") {
					_ = try? link.attr("href", "https://\(AO3Link.canonicalHost)\(trimmed)")
				} else if let scheme = extractedURLScheme(from: trimmed),
				          !["http", "https", "mailto"].contains(scheme) {
					_ = try? link.removeAttr("href")
				}
			}
		}

		if let images = try? root.select("img[src]") {
			for img in images.array() {
				guard let src = try? img.attr("src") else { continue }
				let trimmed = src.trimmingCharacters(in: .whitespacesAndNewlines)
				if let scheme = extractedURLScheme(from: trimmed) {
					if scheme == "http" || scheme == "https" {
						continue
					}
					if scheme == "data", Self.isAllowedRasterDataImageURI(trimmed) {
						continue
					}
					_ = try? img.removeAttr("src")
				}
			}
		}

		if let emptyPrefaces = try? root.select("div.chapter.preface.group") {
			for wrapper in emptyPrefaces.array() {
				let text = ((try? wrapper.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
				let hasMediaOrStructure = ((try? wrapper.select("img, hr, dl, blockquote, ul, ol").isEmpty()) == false)
				if text.isEmpty && !hasMediaOrStructure {
					try? wrapper.remove()
				}
			}
		}
	}

	private static func isAllowedRasterDataImageURI(_ value: String) -> Bool {
		let lower = value.lowercased()
		return lower.hasPrefix("data:image/png;base64,")
			|| lower.hasPrefix("data:image/jpeg;base64,")
			|| lower.hasPrefix("data:image/jpg;base64,")
			|| lower.hasPrefix("data:image/gif;base64,")
			|| lower.hasPrefix("data:image/webp;base64,")
	}

	static func extractedURLScheme(from value: String) -> String? {
		let cleaned = value.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && !CharacterSet.whitespacesAndNewlines.contains($0) }
		let normalized = String(String.UnicodeScalarView(cleaned))
		guard let colonIndex = normalized.firstIndex(of: ":") else { return nil }
		let prefix = normalized[..<colonIndex]
		if prefix.contains("/") || prefix.contains("?") || prefix.contains("#") {
			return nil
		}
		return prefix.lowercased()
	}

	private static func extractWorkskinAndChapters(from html: String, workTitle: String) -> ([Chapter], String, String?, String?) {
		guard let doc = try? SwiftSoup.parse(html) else {
			return ([Chapter(title: workTitle, bodyHTML: html.trimmingCharacters(in: .whitespacesAndNewlines), chapterID: "chapter-1")], "", nil, nil)
		}

		// 0. Extract and remove AO3 Preface block so it cannot duplicate into single-chapter fallback
		var extractedPrefaceHTML: String?
		if let prefaceElements = try? doc.select("#ao3Preface, #ao3SyntheticPreface") {
			if let firstPreface = prefaceElements.first() {
				sanitizeEPUBDOM(firstPreface)
				extractedPrefaceHTML = try? firstPreface.outerHtml()
			}
			_ = try? prefaceElements.remove()
		}

		// 1. Extract <style> blocks and remove them from the DOM
		var workskinRules: [String] = []
		if let styleElements = try? doc.select("style") {
			for styleEl in styleElements.array() {
				let rule = styleEl.data().trimmingCharacters(in: .whitespacesAndNewlines)
				if !rule.isEmpty {
					workskinRules.append(rule)
				}
				try? styleEl.remove()
			}
		}

		var workskinCSS = ""
		if !workskinRules.isEmpty {
			let rawWorkskin = workskinRules.joined(separator: "\n\n")
			workskinCSS = """
			/* Author Workskin Stylesheet Preserved from AO3 */
			\(rawWorkskin)

			/* Workskin Dark-Mode & Viewport Contrast Guard */
			@media (prefers-color-scheme: dark) {
			  #workskin {
			    color: #e4e4e7;
			    background-color: transparent;
			  }
			  #workskin [style*="color: #000"],
			  #workskin [style*="color: black"],
			  #workskin [style*="color:#000000"] {
			    color: #f4f4f5 !important;
			  }
			}
			#workskin {
			  max-width: 100%;
			  box-sizing: border-box;
			  overflow-wrap: break-word;
			}
			"""
		}

		// 2. Sanitize remaining DOM before extracting afterword and chapters
		if let body = doc.body() {
			sanitizeEPUBDOM(body)
		}

		// 3. Extract Afterword (handles both #afterword and AO3's div.afterword.preface.group)
		var afterwordHTML: String?
		if let afterwordElements = try? doc.select("#afterword, div.afterword") {
			if let firstAfterword = afterwordElements.first() {
				// Strip duplicate series navigation blocks inside AO3's div.afterword;
				// keep #work_endnotes and #children (Works inspired by this one).
				_ = try? firstAfterword.select("#series, .series.module, #ao3SeriesFooter, a[href^=nectar-series:]").remove()
				let inner = ((try? firstAfterword.html()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
				if !inner.isEmpty {
					afterwordHTML = inner
				}
			}
			_ = try? afterwordElements.remove()
		}

		// 4. Extract Chapters (capturing per-chapter comment URLs before removing chapter headings)
		var chapters: [Chapter] = []
		if let chapterElements = try? doc.select("div.chapter[id^=chapter-]") {
			for (index, chapterEl) in chapterElements.array().enumerated() {
				let chapterID = chapterEl.id().isEmpty ? "chapter-\(index + 1)" : chapterEl.id()
				let chNum = chapterID.hasPrefix("chapter-") ? String(chapterID.dropFirst("chapter-".count)) : "\(index + 1)"

				var chTitle = "Chapter \(chNum)"
				var chCommentURL: String?
				if let titleEl = try? chapterEl.select("h3.title, h2.heading").first() {
					if let chapterHref = try? titleEl.select("a[href*=/chapters/]").first()?.attr("href") {
						chCommentURL = chapterCommentURL(fromHref: chapterHref)
					}
					let rawTitle = ((try? titleEl.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
					if !rawTitle.isEmpty {
						chTitle = rawTitle
					}
					try? titleEl.remove()
				}

				// Re-run empty-preface cleanup now that the chapter title heading was removed
				sanitizeEPUBDOM(chapterEl)

				let chBody = ((try? chapterEl.html()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
				chapters.append(Chapter(title: chTitle, bodyHTML: chBody, chapterID: chapterID, commentURL: chCommentURL))
			}
		}

		if !chapters.isEmpty {
			return (chapters, workskinCSS, afterwordHTML, extractedPrefaceHTML)
		}

		// Fallback single chapter
		let container = (try? doc.select("#chapters").first()) ?? doc.body()
		let singleBody = ((try? container?.html()) ?? html).trimmingCharacters(in: .whitespacesAndNewlines)

		return ([Chapter(title: workTitle, bodyHTML: singleBody, chapterID: "chapter-1")], workskinCSS, afterwordHTML, extractedPrefaceHTML)
	}

	// MARK: - HTML & XML Helpers

	public static func escapeXML(_ s: String) -> String {
		s.escapingSpecialXMLCharacters
	}

	public static func sanitizedBodyXHTML(from rawHTML: String) -> String {
		guard !rawHTML.isEmpty else { return rawHTML }
		guard let doc = try? SwiftSoup.parseBodyFragment(rawHTML), let body = doc.body() else {
			return ensureXHTML(rawHTML)
		}
		sanitizeEPUBDOM(body)
		doc.outputSettings()
			.syntax(syntax: .xml)
			.escapeMode(.xhtml)
			.prettyPrint(pretty: false)
		return (try? body.html()) ?? ensureXHTML(rawHTML)
	}

	public static func ensureXHTML(_ html: String) -> String {
		guard !html.isEmpty else { return html }
		guard let doc = try? SwiftSoup.parseBodyFragment(html) else {
			return html
		}
		doc.outputSettings()
			.syntax(syntax: .xml)
			.escapeMode(.xhtml)
			.prettyPrint(pretty: false)
		return (try? doc.body()?.html()) ?? html
	}

	private static func hasStoryContent(_ html: String) -> Bool {
		let textOnly = html.strippingHTML().trimmingCharacters(in: .whitespacesAndNewlines)
		return !textOnly.isEmpty
	}

	static func sanitizeFilename(_ name: String, maxLen: Int = 80) -> String {
		let invalidChars = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
		var cleaned = name.components(separatedBy: invalidChars).joined(separator: "-")
		cleaned = cleaned.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
			.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
		if cleaned.isEmpty || cleaned == "." || cleaned == ".." { return "Unknown" }
		if cleaned.count > maxLen {
			cleaned = String(cleaned.prefix(maxLen)).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
		}
		return cleaned.isEmpty || cleaned == "." || cleaned == ".." ? "Unknown" : cleaned
	}

	static func normalizeLanguage(_ lang: String?) -> String {
		guard let lang, !lang.isEmpty else { return "en" }
		let lower = lang.lowercased().trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "_", with: "-")
		guard !lower.isEmpty else { return "en" }

		// AO3 short-code overrides where AO3's legacy code differs from BCP 47
		// (matches Ambrosia's AO3LanguageMap).
		switch lower {
		case "div": return "dv"
		case "sla": return "cu"
		case "sun": return "su"
		case "tir": return "ti"
		case "qnv": return "art-x-navi"
		default: break
		}

		// Map AO3 display names (otwarchive Language.name) to BCP 47 tags.
		let displayNamePrefixes: [(prefix: String, tag: String)] = [
			("english", "en"),
			("spanish", "es"), ("español", "es"),
			("french", "fr"), ("français", "fr"),
			("german", "de"), ("deutsch", "de"),
			("italian", "it"), ("italiano", "it"),
			("portuguese", "pt"), ("português", "pt"),
			("russian", "ru"), ("русский", "ru"),
			("japanese", "ja"), ("日本語", "ja"),
			("chinese", "zh"), ("中文", "zh"),
			("korean", "ko"), ("한국어", "ko"),
			("arabic", "ar"), ("العربية", "ar"),
			("czech", "cs"), ("čeština", "cs"),
			("dutch", "nl"), ("nederlands", "nl"),
			("polish", "pl"), ("polski", "pl"),
			("finnish", "fi"), ("suomi", "fi"),
			("swedish", "sv"), ("svenska", "sv"),
			("danish", "da"), ("dansk", "da"),
			("norwegian", "nb"), ("norsk", "nb"),
			("turkish", "tr"), ("türkçe", "tr"),
			("vietnamese", "vi"), ("tiếng việt", "vi"),
			("indonesian", "id"), ("bahasa indonesia", "id"),
			("malay", "ms"), ("bahasa melayu", "ms"),
			("ukrainian", "uk"), ("українська", "uk"),
			("hebrew", "he"), ("עברית", "he"),
			("greek", "el"), ("ελληνικά", "el"),
			("hungarian", "hu"), ("magyar", "hu"),
			("romanian", "ro"), ("română", "ro"),
			("catalan", "ca"), ("català", "ca"),
			("thai", "th"), ("ไทย", "th"),
			("hindi", "hi"), ("हिन्दी", "hi")
		]
		for entry in displayNamePrefixes where lower.hasPrefix(entry.prefix) {
			return entry.tag
		}

		// Accept already-normalized 2-3 letter ISO 639 codes or strict ASCII BCP 47 subtags (e.g. "en", "en-us").
		if lower.range(of: #"^[a-z]{2,3}(-[a-z0-9]{2,4})?$"#, options: .regularExpression) != nil {
			return lower
		}
		return "en"
	}

}
