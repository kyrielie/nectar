//
//  SeriesOmnibusEPUBGenerator.swift
//  NetNewsWire-iOS
//

import Foundation
import RSCore
import Articles
import ArticlesDatabase
import Account
import ActivityLog
import ZIPFoundation

/// Packages selected local works in an AO3 series into a single EPUB 3.3 omnibus archive.
/// Runs off `@MainActor` and omits unselected or missing parts without inserting placeholders.
public enum SeriesOmnibusEPUBGenerator {

	public struct PartInput: Sendable {
		public let partIndex: Int
		public let article: Article

		public init(partIndex: Int, article: Article) {
			self.partIndex = partIndex
			self.article = article
		}
	}

	@concurrent
	public static func generateOmnibusEPUB(
		seriesName: String,
		parts: [PartInput],
		account: Account?,
		onProgress: (@Sendable (Double) -> Void)? = nil
	) async throws -> URL {
		let orderedParts = parts.sorted { $0.partIndex < $1.partIndex }
		guard !orderedParts.isEmpty else {
			throw EPUBExportError.noContent("Select at least one downloaded part to export.")
		}

		let activityID = await MainActor.run {
			let id = ActivityLog.shared.createActivity(owner: .app, kind: .exportEPUB(title: seriesName), detail: seriesName)
			ActivityLog.shared.didStart(id: id)
			return id
		}

		do {
			let url = try await buildOmnibusArchive(
				seriesName: seriesName,
				orderedParts: orderedParts,
				account: account,
				onProgress: onProgress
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
	private static func buildOmnibusArchive(
		seriesName: String,
		orderedParts: [PartInput],
		account: Account?,
		onProgress: (@Sendable (Double) -> Void)?
	) async throws -> URL {
		let fileManager = FileManager.default
		let tempDir = fileManager.temporaryDirectory.appendingPathComponent("nectar-omnibus-\(UUID().uuidString)", isDirectory: true)
		try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)
		defer { try? fileManager.removeItem(at: tempDir) }

		let safeSeriesName = sanitizeFilename(seriesName)
		let outputDir = fileManager.temporaryDirectory
			.appendingPathComponent("NectarOmnibusExports", isDirectory: true)
			.appendingPathComponent(UUID().uuidString, isDirectory: true)
		try fileManager.createDirectory(at: outputDir, withIntermediateDirectories: true)
		var didSucceed = false
		defer {
			if !didSucceed {
				try? fileManager.removeItem(at: outputDir)
			}
		}
		let outputURL = outputDir.appendingPathComponent("\(safeSeriesName).epub")

		let archive: Archive
		do {
			archive = try Archive(url: outputURL, accessMode: .create)
		} catch {
			throw EPUBExportError.packagingFailed("Could not create omnibus EPUB archive.")
		}

		// 1. Uncompressed mimetype first (EPUB 3.3 requirement)
		try addStringEntry(archive: archive, path: "mimetype", content: "application/epub+zip", compressed: false)

		// 2. META-INF/container.xml
		let containerXML = """
		<?xml version="1.0" encoding="UTF-8"?>
		<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
		  <rootfiles>
		    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
		  </rootfiles>
		</container>
		"""
		try addStringEntry(archive: archive, path: "META-INF/container.xml", content: containerXML, compressed: true)

		// 3. Base stylesheet
		let stylesheet = """
		body { font-family: Georgia, serif; line-height: 1.6; margin: 1.2em; }
		.preface { margin-bottom: 2em; border-bottom: 1px solid #ccc; padding-bottom: 1em; }
		.part-heading { font-size: 1.5em; margin-bottom: 0.25em; }
		.byline { font-style: italic; color: #555; margin-top: 0; }
		"""
		try addStringEntry(archive: archive, path: "OEBPS/css/omnibus.css", content: stylesheet, compressed: true)

		var manifestItems: [String] = [
			#"<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>"#,
			#"<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>"#,
			#"<item id="css" href="css/omnibus.css" media-type="text/css"/>"#
		]
		var spineItems: [String] = []
		var navEntries: [String] = []
		var ncxPoints: [String] = []
		var allAuthors = Set<String>()
		let omnibusLanguage: String = {
			for part in orderedParts {
				if let rawLang = part.article.language?.trimmingCharacters(in: .whitespacesAndNewlines),
				   !rawLang.isEmpty {
					return EPUB3Generator.normalizeLanguage(rawLang)
				}
			}
			return "en"
		}()

		var renderedPartCount = 0

		for (idx, part) in orderedParts.enumerated() {
			let article: Article
			if !part.article.isBodyLoaded, let account {
				let hydrated = await account.fetchArticlesAsync(.articleIDs([part.article.articleID]))
				article = hydrated.first ?? part.article
			} else {
				article = part.article
			}

			guard let rawBodyHTML = article.contentHTML, !rawBodyHTML.isEmpty else {
				continue
			}
			let bodyHTML = ContentHTMLCompression.decompress(rawBodyHTML) ?? rawBodyHTML

			renderedPartCount += 1
			let workTitle = article.title ?? "Part \(part.partIndex)"
			let authors = article.authors?.compactMap(\.name).filter { !$0.isEmpty } ?? []
			allAuthors.formUnion(authors)
			let byline = authors.isEmpty ? "Anonymous" : authors.sorted().joined(separator: ", ")

			let itemID = String(format: "part_%03d", renderedPartCount)
			let filename = String(format: "text/part_%03d.xhtml", renderedPartCount)
			let partLanguage: String = {
				if let rawLang = article.language?.trimmingCharacters(in: .whitespacesAndNewlines), !rawLang.isEmpty {
					return EPUB3Generator.normalizeLanguage(rawLang)
				}
				return omnibusLanguage
			}()

			let partXHTML = """
			<?xml version="1.0" encoding="UTF-8"?>
			<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="\(partLanguage)" xml:lang="\(partLanguage)">
			  <head>
			    <title>\(escapeXML(workTitle))</title>
			    <link rel="stylesheet" type="text/css" href="../css/omnibus.css"/>
			  </head>
			  <body>
			    <section class="preface" epub:type="preface">
			      <h1 class="part-heading">Part \(part.partIndex): \(escapeXML(workTitle))</h1>
			      <p class="byline">by \(escapeXML(byline))</p>
			    </section>
			    <section class="work-body" epub:type="bodymatter">
			      \(EPUB3Generator.sanitizedBodyXHTML(from: bodyHTML))
			    </section>
			  </body>
			</html>
			"""

			try addStringEntry(archive: archive, path: "OEBPS/\(filename)", content: partXHTML, compressed: true)
			manifestItems.append(#"<item id="\#(itemID)" href="\#(filename)" media-type="application/xhtml+xml"/>"#)
			spineItems.append(#"<itemref idref="\#(itemID)"/>"#)
			navEntries.append(#"<li><a href="\#(filename)">Part \#(part.partIndex): \#(escapeXML(workTitle))</a></li>"#)
			ncxPoints.append("""
			    <navPoint id="navPoint-\(renderedPartCount)" playOrder="\(renderedPartCount)">
			      <navLabel><text>Part \(part.partIndex): \(escapeXML(workTitle))</text></navLabel>
			      <content src="\(filename)"/>
			    </navPoint>
			""")

			onProgress?(Double(idx + 1) / Double(orderedParts.count + 1))
		}

		guard renderedPartCount > 0 else {
			throw EPUBExportError.noContent("None of the selected parts have downloaded story text yet.")
		}

		let navXHTML = """
		<?xml version="1.0" encoding="UTF-8"?>
		<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="\(omnibusLanguage)" xml:lang="\(omnibusLanguage)">
		  <head>
		    <title>\(escapeXML(seriesName)) - Table of Contents</title>
		    <link rel="stylesheet" type="text/css" href="css/omnibus.css"/>
		  </head>
		  <body>
		    <nav epub:type="toc" id="toc">
		      <h1>\(escapeXML(seriesName))</h1>
		      <ol>
		        \(navEntries.joined(separator: "\n        "))
		      </ol>
		    </nav>
		  </body>
		</html>
		"""
		try addStringEntry(archive: archive, path: "OEBPS/nav.xhtml", content: navXHTML, compressed: true)

		let uuid = UUID().uuidString
		let tocNCX = """
		<?xml version="1.0" encoding="UTF-8"?>
		<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
		  <head>
		    <meta name="dtb:uid" content="urn:uuid:\(uuid)"/>
		  </head>
		  <docTitle><text>\(escapeXML(seriesName))</text></docTitle>
		  <navMap>
		\(ncxPoints.joined(separator: "\n"))
		  </navMap>
		</ncx>
		"""
		try addStringEntry(archive: archive, path: "OEBPS/toc.ncx", content: tocNCX, compressed: true)

		let creatorXML: String
		if allAuthors.isEmpty {
			creatorXML = "<dc:creator>Anonymous</dc:creator>"
		} else {
			creatorXML = allAuthors.sorted().map { "<dc:creator>\(escapeXML($0))</dc:creator>" }.joined(separator: "\n    ")
		}
		let isoDate = ISO8601DateFormatter().string(from: Date())
		let contentOPF = """
		<?xml version="1.0" encoding="UTF-8"?>
		<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="pub-id">
		  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
		    <dc:identifier id="pub-id">urn:uuid:\(uuid)</dc:identifier>
		    <dc:title>\(escapeXML(seriesName))</dc:title>
		    \(creatorXML)
		    <dc:language>\(omnibusLanguage)</dc:language>
		    <meta property="dcterms:modified">\(isoDate)</meta>
		  </metadata>
		  <manifest>
		    \(manifestItems.joined(separator: "\n    "))
		  </manifest>
		  <spine toc="ncx">
		    \(spineItems.joined(separator: "\n    "))
		  </spine>
		</package>
		"""
		try addStringEntry(archive: archive, path: "OEBPS/content.opf", content: contentOPF, compressed: true)

		onProgress?(1.0)
		didSucceed = true
		return outputURL
	}

	private static func addStringEntry(archive: Archive, path: String, content: String, compressed: Bool) throws {
		guard let data = content.data(using: .utf8) else {
			throw EPUBExportError.packagingFailed("UTF-8 encoding failed for \(path)")
		}
		try archive.addEntry(
			with: path,
			type: .file,
			uncompressedSize: Int64(data.count),
			compressionMethod: compressed ? .deflate : .none
		) { position, size in
			let start = Int(position)
			let end = min(start + size, data.count)
			return data.subdata(in: start..<end)
		}
	}

	static func sanitizeFilename(_ name: String, maxLen: Int = 80) -> String {
		ExportFilenameSanitizer.sanitizeReadable(name, fallback: "Series-Omnibus", maxLen: maxLen)
	}

	static func escapeXML(_ text: String) -> String {
		text.replacingOccurrences(of: "&", with: "&amp;")
			.replacingOccurrences(of: "<", with: "&lt;")
			.replacingOccurrences(of: ">", with: "&gt;")
			.replacingOccurrences(of: "\"", with: "&quot;")
			.replacingOccurrences(of: "'", with: "&apos;")
	}

}
