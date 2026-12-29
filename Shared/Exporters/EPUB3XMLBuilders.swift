//
//  EPUB3XMLBuilders.swift
//  Nectar
//

import Foundation
import Articles
import AnnotationsKit
import AO3Kit
import SwiftSoup

extension EPUB3Generator {

	// MARK: - Partition Builders

	static func ao3TagLink(_ tag: String) -> String {
		let escaped = escapeXML(tag)
		guard let urlString = AO3Link.tagURL(for: tag)?.absoluteString else {
			return escaped
		}
		return "<a href=\"\(escapeXML(urlString))\">\(escaped)</a>"
	}

	static func buildPrefaceHTML(
		article: Article,
		authorStr: String,
		language: String,
		hasWorkskin: Bool,
		extractedPrefaceHTML: String? = nil
	) -> String {
		let workTitle = article.title ?? "Untitled"
		var tagsDL: [String] = []

		if let ratings = article.ratings, !ratings.isEmpty {
			let links = ratings.map(ao3TagLink).joined(separator: ", ")
			tagsDL.append("<dt>Rating:</dt><dd>\(links)</dd>")
		}
		if let warnings = article.warnings, !warnings.isEmpty {
			let links = warnings.map(ao3TagLink).joined(separator: ", ")
			tagsDL.append("<dt>Archive Warning:</dt><dd>\(links)</dd>")
		}
		if let categories = article.categories, !categories.isEmpty {
			let links = categories.map(ao3TagLink).joined(separator: ", ")
			tagsDL.append("<dt>Category:</dt><dd>\(links)</dd>")
		}
		if let fandoms = article.fandoms, !fandoms.isEmpty {
			let links = fandoms.map(ao3TagLink).joined(separator: ", ")
			tagsDL.append("<dt>Fandom:</dt><dd>\(links)</dd>")
		}
		if let relationships = article.relationships, !relationships.isEmpty {
			let links = relationships.map(ao3TagLink).joined(separator: ", ")
			tagsDL.append("<dt>Relationship:</dt><dd>\(links)</dd>")
		}
		if let characters = article.characters, !characters.isEmpty {
			let links = characters.map(ao3TagLink).joined(separator: ", ")
			tagsDL.append("<dt>Characters:</dt><dd>\(links)</dd>")
		}
		if let additionalTags = article.additionalTags, !additionalTags.isEmpty {
			let links = additionalTags.map(ao3TagLink).joined(separator: ", ")
			tagsDL.append("<dt>Additional Tags:</dt><dd>\(links)</dd>")
		}
		if let seriesEntries = article.series, !seriesEntries.isEmpty {
			let sLinks = seriesEntries.map { series -> String in
				let sNameEscaped = escapeXML(series.name)
				let sLink: String
				if let ao3ID = series.ao3ID {
					let strictPathAllowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?&'\"#"))
					let encodedID = ao3ID.addingPercentEncoding(withAllowedCharacters: strictPathAllowed) ?? ao3ID
					sLink = "<a href=\"\(escapeXML("https://\(AO3Link.canonicalHost)/series/\(encodedID)"))\">\(sNameEscaped)</a>"
				} else {
					sLink = sNameEscaped
				}
				return "Part \(series.index) of \(sLink)"
			}.joined(separator: ", ")
			tagsDL.append("<dt>Series:</dt><dd>\(sLinks)</dd>")
		}
		if let langDisplay = article.language, !langDisplay.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			tagsDL.append("<dt>Language:</dt><dd>\(escapeXML(langDisplay))</dd>")
		}
		if let collections = article.collections, !collections.isEmpty {
			let cLinks = collections.map { col -> String in
				let nameEscaped = escapeXML(col.name)
				if let slug = col.slug {
					let strictPathAllowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?&'\"#"))
					let encodedSlug = slug.addingPercentEncoding(withAllowedCharacters: strictPathAllowed) ?? slug
					return "<a href=\"\(escapeXML("https://\(AO3Link.canonicalHost)/collections/\(encodedSlug)"))\">\(nameEscaped)</a>"
				}
				return nameEscaped
			}.joined(separator: ", ")
			tagsDL.append("<dt>Collections:</dt><dd>\(cLinks)</dd>")
		}

		var statsSpans: [String] = []
		let formatter = DateFormatter()
		formatter.dateFormat = "yyyy-MM-dd"
		formatter.timeZone = TimeZone(secondsFromGMT: 0)
		if let pubDate = article.datePublished {
			statsSpans.append("Published: \(formatter.string(from: pubDate))")
		}
		if let modDate = article.dateModified, modDate != article.datePublished {
			let label = (article.isComplete == true) ? "Completed" : "Updated"
			statsSpans.append("\(label): \(formatter.string(from: modDate))")
		}
		if let wc = article.wordCount {
			statsSpans.append("Words: \(NumberFormatter.localizedString(from: NSNumber(value: wc), number: .decimal))")
		}
		if let chCurr = article.chapterCurrent {
			let chTotStr = article.chapterTotal.map(String.init) ?? "?"
			statsSpans.append("Chapters: \(chCurr)/\(chTotStr)")
		}
		if let kudos = article.kudosCount {
			statsSpans.append("Kudos: \(NumberFormatter.localizedString(from: NSNumber(value: kudos), number: .decimal))")
		}
		if let bookmarks = article.bookmarkCount {
			statsSpans.append("Bookmarks: \(NumberFormatter.localizedString(from: NSNumber(value: bookmarks), number: .decimal))")
		}
		if let hits = article.hitCount {
			statsSpans.append("Hits: \(NumberFormatter.localizedString(from: NSNumber(value: hits), number: .decimal))")
		}
		if article.isRestricted == true {
			statsSpans.append("🔒 Restricted")
		}

		let statsText = statsSpans.joined(separator: " &#160;•&#160; ")
		if !statsSpans.isEmpty {
			tagsDL.append("<dt>Stats:</dt><dd>\(statsText)</dd>")
		}
		let tagsHTML: String = {
			if let extractedPrefaceHTML,
			   let doc = try? SwiftSoup.parseBodyFragment(extractedPrefaceHTML),
			   let dlElement = try? doc.select("dl.tags").first() {
				sanitizeEPUBDOM(dlElement)
				_ = try? dlElement.addClass("tags-dl")
				if let dlHTML = try? dlElement.outerHtml() {
					return ensureXHTML(dlHTML)
				}
			}
			return tagsDL.isEmpty ? "" : "<dl class=\"tags tags-dl\">\n\(tagsDL.joined(separator: "\n"))\n</dl>"
		}()
		let tagsAlreadyHaveStats =
			tagsHTML.contains("Stats:")
			|| tagsHTML.contains("Published:")
			|| tagsHTML.contains("Words:")
			|| tagsHTML.contains("class=\"stats\"")
		let statsHTML = (statsSpans.isEmpty || tagsAlreadyHaveStats) ? "" : "<div class=\"stats-block\">\(statsText)</div>"

		let canonicalWorkMessageHTML: String = {
			let workURL = canonicalAO3WorkURL(for: article)
			guard let urlString = workURL?.absoluteString else { return "" }
			let escapedURL = escapeXML(urlString)
			return "<p class=\"message\">Posted originally on the Archive of Our Own at <a href=\"\(escapedURL)\">\(escapedURL)</a>.</p>"
		}()

		let authorBylineHTML: String = {
			if let authors = article.authors, !authors.isEmpty {
				let authorLinks = authors.compactMap { author -> String? in
					guard let name = author.name, !name.isEmpty else { return nil }
					let escaped = escapeXML(name)
					if let authorURL = author.url, !authorURL.isEmpty {
						let trimmed = authorURL.trimmingCharacters(in: .whitespacesAndNewlines)
						if let scheme = extractedURLScheme(from: trimmed),
						   scheme == "http" || scheme == "https" {
							return "<a rel=\"author\" href=\"\(escapeXML(trimmed))\">\(escaped)</a>"
						}
						return escaped
					} else {
						let strictPathAllowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?&'\"#"))
						let encoded = name.addingPercentEncoding(withAllowedCharacters: strictPathAllowed) ?? name
						let href = escapeXML("https://\(AO3Link.canonicalHost)/users/\(encoded)/pseuds/\(encoded)")
						return "<a rel=\"author\" href=\"\(href)\">\(escaped)</a>"
					}
				}
				if !authorLinks.isEmpty {
					return authorLinks.joined(separator: ", ")
				}
			}
			return escapeXML(authorStr)
		}()

		var summaryHTML = ""
		if let summary = article.summary, !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			let sanitizedSummary: String
			if let doc = try? SwiftSoup.parseBodyFragment(summary), let body = doc.body() {
				sanitizeEPUBDOM(body)
				sanitizedSummary = (try? body.html()) ?? escapeXML(summary)
			} else {
				sanitizedSummary = escapeXML(summary)
			}
			let cleanSummary = ensureXHTML(sanitizedSummary)
			summaryHTML = """
			<div class="meta-section" epub:type="abstract">
			  <h3>Summary</h3>
			  <blockquote>\(cleanSummary)</blockquote>
			</div>
			"""
		}

		let workskinLink = hasWorkskin ? "<link rel=\"stylesheet\" type=\"text/css\" href=\"../css/workskin.css\"/>" : ""

		return """
		<?xml version="1.0" encoding="UTF-8"?>
		<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="\(language)" xml:lang="\(language)">
		  <head>
		    <title>\(escapeXML(workTitle)) - Preface</title>
		    <link rel="stylesheet" type="text/css" href="../css/core.css"/>
		    <link rel="stylesheet" type="text/css" href="../css/se.css"/>
		    <link rel="stylesheet" type="text/css" href="../css/page_styles.css"/>
		    \(workskinLink)
		  </head>
		  <body epub:type="frontmatter">
		    <section class="preface" epub:type="preface">
		      <header class="title-header">
		        \(canonicalWorkMessageHTML)
		        <h1 class="fulltitle" epub:type="fulltitle">\(escapeXML(workTitle))</h1>
		        <p class="byline">by \(authorBylineHTML)</p>
		      </header>
		      \(statsHTML)
		      \(tagsHTML)
		      \(summaryHTML)
		    </section>
		  </body>
		</html>
		"""
	}

	/// Filters out edit-only rows that have neither a highlight nor a reader note
	/// (e.g. automatic typo/text-replacement fixes) and orders remaining items
	/// chronologically by createdAt for deterministic EPUB output.
	static func exportableAnnotations(from annotations: [Annotation]) -> [Annotation] {
		annotations
			.filter { annotation in
				if annotation.hasHighlight {
					return true
				}
				if let note = annotation.note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
					return true
				}
				return false
			}
			.sorted { lhs, rhs in
				if lhs.createdAt != rhs.createdAt {
					return lhs.createdAt < rhs.createdAt
				}
				return lhs.annotationID < rhs.annotationID
			}
	}

	static func buildAnnotationsHTML(annotations: [Annotation], workTitle: String, language: String) -> String {
		var cards: [String] = []
		let formatter = DateFormatter()
		formatter.dateStyle = .medium
		formatter.timeStyle = .short

		for anno in annotations {
			let quote = escapeXML(anno.quoteExact)
			let note = escapeXML(anno.note ?? "")
			let colorHex: String
			switch anno.color {
			case .yellow: colorHex = "#f59e0b"
			case .red: colorHex = "#ef4444"
			case .green: colorHex = "#22c55e"
			case .blue: colorHex = "#3b82f6"
			case .purple: colorHex = "#a855f7"
			}
			let dateStr = formatter.string(from: anno.createdAt)
			let chapterMeta: String
			if let chapter = anno.chapterTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !chapter.isEmpty {
				chapterMeta = "\(escapeXML(chapter)) · "
			} else {
				chapterMeta = ""
			}

			let quoteBlock = quote.isEmpty ? "" : "<blockquote class=\"annotation-quote\">\(quote)</blockquote>"
			let noteBlock = note.isEmpty ? "" : "<p class=\"annotation-note\"><strong>Note:</strong> \(note)</p>"

			let card = """
			<div class="annotation-card" style="border-left-color: \(colorHex);">
			  \(quoteBlock)
			  \(noteBlock)
			  <span class="annotation-date">\(chapterMeta)Saved on \(dateStr)</span>
			</div>
			"""
			cards.append(card)
		}

		return """
		<?xml version="1.0" encoding="UTF-8"?>
		<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="\(language)" xml:lang="\(language)">
		  <head>
		    <title>Reader Highlights &amp; Notes - \(escapeXML(workTitle))</title>
		    <link rel="stylesheet" type="text/css" href="../css/core.css"/>
		    <link rel="stylesheet" type="text/css" href="../css/se.css"/>
		    <link rel="stylesheet" type="text/css" href="../css/annotations.css"/>
		    <link rel="stylesheet" type="text/css" href="../css/page_styles.css"/>
		  </head>
		  <body epub:type="backmatter">
		    <section id="reader-notes" epub:type="annotation" role="doc-endnotes">
		      <header class="annotations-header">
		        <h2 class="chapter-title">Reader Highlights &amp; Notes</h2>
		        <p class="annotation-summary">Preserved personal reader annotations from Nectar.</p>
		      </header>
		      \(cards.joined(separator: "\n"))
		    </section>
		  </body>
		</html>
		"""
	}

	static func buildNavigationDocument(splitFiles: [(relPath: String, title: String, props: String?)], language: String) -> String {
		var navItems: [String] = []
		for item in splitFiles {
			navItems.append("        <li><a href=\"\(item.relPath)\">\(escapeXML(item.title))</a></li>")
		}

		return """
		<?xml version="1.0" encoding="UTF-8"?>
		<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="\(language)" xml:lang="\(language)">
		  <head>
		    <title>Table of Contents</title>
		    <link rel="stylesheet" type="text/css" href="css/core.css"/>
		    <link rel="stylesheet" type="text/css" href="css/se.css"/>
		  </head>
		  <body epub:type="frontmatter">
		    <nav id="toc" epub:type="toc" role="doc-toc">
		      <h2>Table of Contents</h2>
		      <ol>
		\(navItems.joined(separator: "\n"))
		      </ol>
		    </nav>
		    <nav id="landmarks" epub:type="landmarks">
		      <h2>Landmarks</h2>
		      <ol>
		        <li><a href="text/preface.xhtml" epub:type="preface">Preface</a></li>
		        <li><a href="text/chapter-1.xhtml" epub:type="bodymatter">Start of Content</a></li>
		      </ol>
		    </nav>
		  </body>
		</html>
		"""
	}

	static func buildNCXDocument(splitFiles: [(relPath: String, title: String, props: String?)], workTitle: String, canonicalID: String, language: String) -> String {
		var navPoints: [String] = []
		for (index, item) in splitFiles.enumerated() {
			let order = index + 1
			navPoints.append("""
			    <navPoint id="np_\(order)" playOrder="\(order)">
			      <navLabel><text>\(escapeXML(item.title))</text></navLabel>
			      <content src="\(item.relPath)"/>
			    </navPoint>
			""")
		}

		return """
		<?xml version="1.0" encoding="UTF-8"?>
		<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1" xml:lang="\(language)">
		  <head>
		    <meta name="dtb:uid" content="\(escapeXML(canonicalID))"/>
		    <meta name="dtb:depth" content="2"/>
		    <meta name="dtb:generator" content="Nectar"/>
		    <meta name="dtb:totalPageCount" content="0"/>
		    <meta name="dtb:maxPageNumber" content="0"/>
		  </head>
		  <docTitle>
		    <text>\(escapeXML(workTitle))</text>
		  </docTitle>
		  <navMap>
		\(navPoints.joined(separator: "\n"))
		  </navMap>
		</ncx>
		"""
	}

	static func buildContentOPF(
		article: Article,
		authorStr: String,
		splitFiles: [(relPath: String, title: String, props: String?)],
		canonicalID: String,
		language: String,
		hasWorkskin: Bool,
		hasAnnotations: Bool
	) -> String {
		let workTitle = article.title ?? "Untitled"

		var manifestItems = [
			"    <item id=\"toc\" href=\"toc.xhtml\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>",
			"    <item id=\"ncx\" href=\"toc.ncx\" media-type=\"application/x-dtbncx+xml\"/>",
			"    <item id=\"css-core\" href=\"css/core.css\" media-type=\"text/css\"/>",
			"    <item id=\"css-se\" href=\"css/se.css\" media-type=\"text/css\"/>",
			"    <item id=\"css-page\" href=\"css/page_styles.css\" media-type=\"text/css\"/>"
		]
		if hasWorkskin {
			manifestItems.append("    <item id=\"css-workskin\" href=\"css/workskin.css\" media-type=\"text/css\"/>")
		}
		if hasAnnotations {
			manifestItems.append("    <item id=\"css-annotations\" href=\"css/annotations.css\" media-type=\"text/css\"/>")
		}

		var spineItems: [String] = []
		for item in splitFiles {
			let itemID = item.relPath.replacingOccurrences(of: "text/", with: "").replacingOccurrences(of: ".xhtml", with: "")
			let propAttr = item.props.map { " properties=\"\($0)\"" } ?? ""
			manifestItems.append("    <item id=\"\(itemID)\" href=\"\(item.relPath)\" media-type=\"application/xhtml+xml\"\(propAttr)/>")
			spineItems.append("    <itemref idref=\"\(itemID)\"/>")
		}

		var subjectTags: [String] = ["    <dc:subject>Fanworks</dc:subject>"]
		for f in article.fandoms ?? [] {
			subjectTags.append("    <dc:subject>\(escapeXML(f))</dc:subject>")
		}
		for r in article.ratings ?? [] {
			subjectTags.append("    <dc:subject>\(escapeXML(r))</dc:subject>")
		}
		for w in article.warnings ?? [] {
			subjectTags.append("    <dc:subject>\(escapeXML(w))</dc:subject>")
		}
		for c in article.categories ?? [] {
			subjectTags.append("    <dc:subject>\(escapeXML(c))</dc:subject>")
		}
		for rel in article.relationships ?? [] {
			subjectTags.append("    <dc:subject>\(escapeXML(rel))</dc:subject>")
		}
		for ch in article.characters ?? [] {
			subjectTags.append("    <dc:subject>\(escapeXML(ch))</dc:subject>")
		}
		for tag in article.additionalTags ?? [] {
			subjectTags.append("    <dc:subject>\(escapeXML(tag))</dc:subject>")
		}
		for coll in article.collections ?? [] {
			subjectTags.append("    <dc:subject>\(escapeXML(coll.name))</dc:subject>")
		}

		var seriesMeta = ""
		if let s = article.series?.first {
			seriesMeta += "    <meta name=\"calibre:series\" content=\"\(escapeXML(s.name))\"/>\n"
			seriesMeta += "    <meta name=\"calibre:series_index\" content=\"\(s.index)\"/>\n"
		}

		var statsMeta = ""
		if let kudos = article.kudosCount {
			statsMeta += "    <meta property=\"nectar:kudos\">\(kudos)</meta>\n"
		}
		if let bookmarks = article.bookmarkCount {
			statsMeta += "    <meta property=\"nectar:bookmarks\">\(bookmarks)</meta>\n"
		}
		if let comments = article.commentCount {
			statsMeta += "    <meta property=\"nectar:comments\">\(comments)</meta>\n"
		}
		if let hits = article.hitCount {
			statsMeta += "    <meta property=\"nectar:hits\">\(hits)</meta>\n"
		}

		let dateFormatter = DateFormatter()
		dateFormatter.dateFormat = "yyyy-MM-dd"
		dateFormatter.timeZone = TimeZone(secondsFromGMT: 0)
		let datePub = dateFormatter.string(from: article.datePublished ?? article.dateModified ?? Date())

		let isoFormatter = ISO8601DateFormatter()
		let modTimestamp = isoFormatter.string(from: article.dateModified ?? Date())

		let summaryText = escapeXML(article.summary?.strippingHTML().trimmingCharacters(in: .whitespacesAndNewlines) ?? "")

		return """
		<?xml version="1.0" encoding="UTF-8"?>
		<package xmlns="http://www.idpf.org/2007/opf" version="3.0" xml:lang="\(language)" unique-identifier="pub-id" prefix="nectar: https://nectar.reader/ns/1.0">
		  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
		    <dc:identifier id="pub-id">\(escapeXML(canonicalID))</dc:identifier>
		    <dc:title id="title">\(escapeXML(workTitle))</dc:title>
		    <dc:creator id="author_1">\(escapeXML(authorStr))</dc:creator>
		    <meta refines="#author_1" property="role" scheme="marc:relators">aut</meta>
		    <meta refines="#author_1" property="file-as">\(escapeXML(authorStr))</meta>
		    <dc:publisher id="publisher">Archive of Our Own</dc:publisher>
		    <link refines="#publisher" rel="record" href="https://\(AO3Link.canonicalHost)/"/>
		    <dc:language>\(language)</dc:language>
		    <dc:date>\(datePub)</dc:date>
		    <meta property="dcterms:modified">\(modTimestamp)</meta>
		    <dc:description>\(summaryText)</dc:description>
		\(subjectTags.joined(separator: "\n"))
		\(seriesMeta)\(statsMeta)  </metadata>
		  <manifest>
		\(manifestItems.joined(separator: "\n"))
		  </manifest>
		  <spine toc="ncx">
		\(spineItems.joined(separator: "\n"))
		  </spine>
		</package>
		"""
	}

}
