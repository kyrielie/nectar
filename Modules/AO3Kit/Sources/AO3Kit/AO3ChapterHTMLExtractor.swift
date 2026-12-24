//
//  AO3ChapterHTMLExtractor.swift
//  AO3Kit
//

import Foundation
import RSParser

public enum AO3ChapterHTMLExtractor {

	/// See `AO3ChapterExtractionOutcome` for what each case means. The
	/// failure cases are tested in a fixed order after the success branches:
	/// adult gate, registration required, Cloudflare challenge, AO3 503
	/// page, hidden until revealed, not found, permission denied, then
	/// `.unrecognizedPage`.
	public static func extract(fromWorkPageHTML html: String) -> AO3ChapterExtractionOutcome {
		let root = parseHTMLLiteTree(html)

		if let (workSkinParent, workSkinIndex, workSkinDiv) = firstDescendantWithParent(of: root, where: {
			$0.tag == "div" && $0.attributes["id"] == "workskin"
		}) {
			let chapterDivs = descendants(of: workSkinDiv, where: {
				$0.tag == "div" && $0.attributes["class"] == "chapter" && ($0.attributes["id"]?.hasPrefix("chapter-") ?? false)
			})
			if !chapterDivs.isEmpty {
				let title = stripPhantomTitleHeadingClass(inWorkSkin: workSkinDiv)
				// Must run before serializedContentHTML, which serializes workSkinDiv.
				let isRestricted = captureAndStripRestrictedMarker(inWorkSkin: workSkinDiv)

				let chapters = chapterDivs.compactMap(extractedChapter)
				let chapterFingerprints: [AO3ChapterFingerprint] = chapterDivs.compactMap { chapterDiv in
					guard let id = chapterDiv.attributes["id"] else { return nil }
					return AO3WorkFingerprinting.chapterFingerprint(id: id, element: chapterDiv)
				}
				let contentHash = AO3WorkFingerprinting.workskinContentHash(workSkinDiv: workSkinDiv)
				let assembled = serializedContentHTML(root: root, workSkinParent: workSkinParent, workSkinIndex: workSkinIndex, workSkinDiv: workSkinDiv)

				return .success(AO3ChapterExtractionResult(contentHTML: assembled.contentHTML, chapters: chapters, commentCount: assembled.commentCount, kudosCount: assembled.kudosCount, bookmarkCount: assembled.bookmarkCount, hitCount: assembled.hitCount, wordCount: assembled.wordCount, csrfToken: csrfToken(root: root), seriesEntries: assembled.seriesEntries, title: title, metadata: assembled.metadata, isRestricted: isRestricted, contentHash: contentHash, chapterFingerprints: chapterFingerprints))
			}

			// Single-chapter works carry no per-chapter <div class="chapter">
			// wrapper at all -- confirmed against a real work (87955346,
			// "Chapters: 1/1"): the body sits directly inside
			// <div id="chapters" role="article">, with no h3.title chapter
			// heading either, since there's only ever one implicit chapter.
			// Without this branch, every single-chapter AO3 work was
			// misreported as gated/removed.
			if let chaptersDiv = firstDescendant(of: workSkinDiv, where: {
				$0.tag == "div" && $0.attributes["id"] == "chapters"
			}) {
				// Same as the multi-chapter branch: strip the work's own
				// title heading down to a plain, non-heading <h2
				// class="title"> so it isn't double-counted by tocNodes()
				// (main_ios.js: `h1, h2.heading, h2.toc-heading`).
				//
				// A single-chapter work has no per-chapter heading to take
				// its place, but that's fine -- template.html already
				// wraps every article's own title in a top-level <h1>
				// (`<div class="articleTitle"><h1>...`), independent of
				// anything parsed here, and that's what tocNodes() is
				// meant to find for a single-chapter work.
				// TableOfContentsViewController's flat/non-anthology case
				// falls back to that lone <h1> entry when there are no
				// <h2> chapters (see its own comment).
				//
				// This used to call promoteTitleHeadingToH1 to rewrite
				// this heading to <h1> instead of stripping it, on the
				// theory that tocNodes() would otherwise find nothing.
				// That doubled up with template.html's own <h1>: the
				// document had two <h1>s, bookEntries.count became 2,
				// isAnthology went true, and the ToC rendered two
				// un-collapsible rows for a single-chapter work instead of
				// one. Do not reintroduce that without also accounting
				// for template.html's own heading.
				let singleChapterTitle = stripPhantomTitleHeadingClass(inWorkSkin: workSkinDiv)
				let isRestricted = captureAndStripRestrictedMarker(inWorkSkin: workSkinDiv)
				stripLandmarkHeading(from: chaptersDiv)

				let chapters = [AO3ExtractedChapter(id: "chapter-1", title: "Chapter 1")]
				let chapterFingerprints = [AO3WorkFingerprinting.chapterFingerprint(id: "chapter-1", element: chaptersDiv)]
				let contentHash = AO3WorkFingerprinting.workskinContentHash(workSkinDiv: workSkinDiv)
				let assembled = serializedContentHTML(root: root, workSkinParent: workSkinParent, workSkinIndex: workSkinIndex, workSkinDiv: workSkinDiv)

				return .success(AO3ChapterExtractionResult(contentHTML: assembled.contentHTML, chapters: chapters, commentCount: assembled.commentCount, kudosCount: assembled.kudosCount, bookmarkCount: assembled.bookmarkCount, hitCount: assembled.hitCount, wordCount: assembled.wordCount, csrfToken: csrfToken(root: root), seriesEntries: assembled.seriesEntries, title: singleChapterTitle, metadata: assembled.metadata, isRestricted: isRestricted, contentHash: contentHash, chapterFingerprints: chapterFingerprints))
			}
		}

		if isAdultContentGate(root) {
			return .adultContentGate
		}
		if isRegistrationRequired(root) {
			return .registrationRequired
		}
		if AO3CloudflareChallenge.isChallengePage(html) {
			return .cloudflareChallenge
		}
		let folded = AO3HTMLHelpers.foldedForCopyMatching(html)
		if AO3HTMLHelpers.isServiceUnavailablePage(foldedHTML: folded) {
			return .serviceUnavailable
		}
		if folded.contains(AO3HTMLHelpers.hiddenUntilRevealedCopy) {
			return .hiddenUntilRevealed
		}
		if folded.contains(AO3HTMLHelpers.workNotFoundCopy) {
			return .workNotFound
		}
		if folded.contains(AO3HTMLHelpers.permissionDeniedCopy) {
			return .permissionDenied
		}
		return .unrecognizedPage
	}

	/// Extracts lightweight preface and work header metadata from an AO3 work page.
	///
	/// Designed specifically for Page 1 / Preface fetches without `view_full_work=true`.
	/// Extracts title, authors, fandoms, relationships, characters, ratings, warnings,
	/// categories, additionalTags, summary, chapterCurrent, chapterTotal, and isComplete.
	///
	/// Chapter bodies (`contentHTML`) are NEVER parsed or stored.
	public static func extractLightweightMetadata(fromWorkPageHTML html: String) -> AO3LightweightMetadata? {
		let root = parseHTMLLiteTree(html)

		if isAdultContentGate(root) || isRegistrationRequired(root) || AO3CloudflareChallenge.isChallengePage(html) {
			return nil
		}

		guard let header = parseWorkHeader(root: root) else {
			return nil
		}

		let preface = firstDescendant(of: root, where: {
			$0.tag == "div" &&
			classTokens(of: $0).contains("preface") &&
			classTokens(of: $0).contains("group") &&
			!classTokens(of: $0).contains("chapter")
		})

		var title: String?
		var isRestricted: Bool?
		if let preface, let titleHeading = firstDescendant(of: preface, where: { $0.tag == "h2" }) {
			isRestricted = !descendants(of: titleHeading, where: AO3HTMLHelpers.isRestrictedMarker).isEmpty
			let text = flattenedText(titleHeading).trimmingCharacters(in: .whitespacesAndNewlines)
			title = text.isEmpty ? nil : text
		}

		let authors = preface.map(bylineAuthors) ?? []
		let summary = preface.flatMap(summaryHTML)

		return AO3LightweightMetadata(
			title: title,
			authors: authors,
			summary: summary,
			datePublished: header.datePublished,
			dateModified: header.dateModified,
			fandoms: header.fandoms,
			relationships: header.relationships,
			characters: header.characters,
			ratings: header.ratings,
			warnings: header.warnings,
			categories: header.categories,
			additionalTags: header.additionalTags,
			language: header.language,
			collections: header.collections,
			chapterCurrent: header.chapterCurrent,
			chapterTotal: header.chapterTotal,
			isComplete: header.isComplete,
			commentCount: header.commentCount,
			kudosCount: header.kudosCount,
			bookmarkCount: header.bookmarkCount,
			hitCount: header.hitCount,
			wordCount: header.wordCount,
			isRestricted: isRestricted,
			seriesEntries: header.seriesEntries
		)
	}
}

// MARK: - CSRF token (Task 6: kudos-on-like)

extension AO3ChapterHTMLExtractor {

	/// Scrapes the Rails CSRF token AO3 embeds on every page (gated or not,
	/// signed in or not) as `<meta name="csrf-token" content="...">` --
	/// confirmed against `ArmindoFlores/ao3_api`'s (MIT) `Work.authenticity_token`,
	/// which reads the identical tag. Used by `AO3KudosManager` to leave a
	/// kudos off the back of this same fetch rather than a dedicated
	/// request -- see this file's header comment. `nil` if the tag is missing
	/// (shouldn't happen on a real page, but not fatal to the rest of the
	/// extraction).
	static func csrfToken(root: HTMLLiteElement) -> String? {
		firstDescendant(of: root, where: { $0.tag == "meta" && $0.attributes["name"] == "csrf-token" })?.attributes["content"]
	}
}

// MARK: - Gate page detection

extension AO3ChapterHTMLExtractor {

	/// Adult Content Warning interstitial: anchored on the heading text --
	/// the simplest reliable signal, and it doesn't depend on the per-work
	/// "Yes, Continue" link's exact `view_adult=true`-suffixed href.
	static func isAdultContentGate(_ root: HTMLLiteElement) -> Bool {
		firstDescendant(of: root, where: {
			$0.tag == "h2" && $0.attributes["class"] == "landmark heading" && flattenedText($0).trimmingCharacters(in: .whitespacesAndNewlines) == "Adult Content Warning"
		}) != nil
	}

	/// Registration-required login wall -- see `AO3HTMLHelpers.isRegistrationRequired`.
	/// Previously matched on `div#signin`'s bare presence only; reconciled
	/// to the stricter text-matching version also used by
	/// `AO3SearchResultsExtractor`, since a signin div shown for an
	/// unrelated reason (rate limiting, a different notice) shouldn't
	/// read as "registration required" here either.
	static func isRegistrationRequired(_ root: HTMLLiteElement) -> Bool {
		AO3HTMLHelpers.isRegistrationRequired(root)
	}
}

// MARK: - Per-chapter extraction

extension AO3ChapterHTMLExtractor {

	/// Mutates `chapterDiv` in place (title heading rewrite, landmark strip)
	/// and returns the TOC-facing summary of it. `nil` only for a
	/// structurally malformed chapter div (missing title), which shouldn't
	/// happen against real AO3 output but shouldn't crash if it did.
	static func extractedChapter(_ chapterDiv: HTMLLiteElement) -> AO3ExtractedChapter? {
		guard let id = chapterDiv.attributes["id"] else {
			return nil
		}

		guard let prefaceGroup = firstDescendant(of: chapterDiv, where: {
			$0.tag == "div" && $0.attributes["class"] == "chapter preface group"
		}) else {
			return nil
		}
		guard let titleHeading = firstDescendant(of: prefaceGroup, where: {
			$0.tag == "h3" && $0.attributes["class"] == "title"
		}) else {
			return nil
		}

		// Flattened text of the whole heading, not just its <a> child --
		// a chapter with its own title (e.g. "Chapter 2: Livermore,
		// California", confirmed in workskinentire.html) has that title as
		// a text node trailing the anchor, sibling to it inside the same
		// h3. Reading only the anchor's text would silently drop it.
		let title = flattenedText(titleHeading).trimmingCharacters(in: .whitespacesAndNewlines)

		// `iOS/Resources/main_ios.js`'s tocNodes() only collects
		// `h1, h2.heading, h2.toc-heading` -- invisible to h3. Rewrite so
		// this chapter lands on the existing flat TOC branch with no
		// Swift/JS changes on that side.
		titleHeading.tag = "h2"
		titleHeading.attributes["class"] = "heading"

		if let body = firstDescendant(of: chapterDiv, where: {
			$0.tag == "div" && $0.attributes["class"] == "userstuff module" && $0.attributes["role"] == "article"
		}) {
			stripLandmarkHeading(from: body)
		}

		return AO3ExtractedChapter(id: id, title: title)
	}
}

// MARK: - Landmark heading strip

extension AO3ChapterHTMLExtractor {

	/// Strips the "Chapter Text" / "Work Text:" landmark heading -- matched
	/// by id="work", not by its English text, so a locale variant isn't
	/// silently missed (untested against a non-English work). Shared by
	/// both the multi-chapter body (`div.userstuff.module[role="article"]`)
	/// and the single-chapter body (`div#chapters[role="article"]`
	/// directly) -- the heading's id is the same either way.
	static func stripLandmarkHeading(from body: HTMLLiteElement) {
		body.children.removeAll {
			if case .element(let el) = $0, el.attributes["id"] == "work" {
				return true
			}
			return false
		}
	}
}

// MARK: - Phantom TOC entry from the work title

extension AO3ChapterHTMLExtractor {

	/// The work's own title -- `<h2 class="title heading">`, first h2 inside
	/// the work-level `div.preface.group` (distinct from each chapter's own
	/// `div.chapter.preface.group`), before the byline h3 -- carries the
	/// class `heading` and so matches `tocNodes()`'s `h2.heading` selector
	/// exactly like a rewritten chapter title does. Left alone, every AO3
	/// article's TOC would show this as a phantom entry above "Chapter 1".
	/// Confirmed harmless against the one workskin sample in hand, whose
	/// rules target paragraph-level classes, not `.title`/`.heading` --
	/// flagged as unverified against a workskin that does style that chrome.
	///
	/// Returns the heading's flattened text (trimmed, nil if empty) before
	/// the `class` attribute rewrite -- the rewrite only touches the class
	/// attribute, never the text node, so this is exactly the title AO3
	/// itself rendered. Callers use this to populate
	/// `AO3ChapterExtractionResult.title`, since nothing else on the page
	/// captures the work's own title into a structured field (see that
	/// property's own doc comment).
	@discardableResult
	static func stripPhantomTitleHeadingClass(inWorkSkin workSkinDiv: HTMLLiteElement) -> String? {
		guard let workPreface = firstDescendant(of: workSkinDiv, where: {
			$0.tag == "div" && $0.attributes["class"] == "preface group"
		}) else {
			return nil
		}
		guard let titleHeading = firstDescendant(of: workPreface, where: { $0.tag == "h2" }) else {
			return nil
		}
		let title = flattenedText(titleHeading).trimmingCharacters(in: .whitespacesAndNewlines)
		titleHeading.attributes["class"] = "title"
		return title.isEmpty ? nil : title
	}
}

// MARK: - Archive lock

extension AO3ChapterHTMLExtractor {

	/// Reads AO3's archive-lock icon from the work-level title `h2` and
	/// removes it from the tree, so the stored `contentHTML` never carries
	/// the icon or its relative `/images/lockblue.png` src.
	///
	/// Scoped to the work-level heading only: other "Restricted" text on the
	/// page (the `[Restricted Work]` items in an inspired-by list) describes
	/// a different work. Only direct children of the heading are removed; if
	/// a real capture shows the icon wrapped in another element, extend this.
	///
	/// Returns `true` (icon found), `false` (heading found, no icon), or
	/// `nil` (heading missing, so unknown rather than "not restricted").
	@discardableResult
	static func captureAndStripRestrictedMarker(inWorkSkin workSkinDiv: HTMLLiteElement) -> Bool? {
		guard let preface = workPreface(workSkinDiv),
		      let titleHeading = firstDescendant(of: preface, where: { $0.tag == "h2" }) else {
			return nil
		}
		let found = !descendants(of: titleHeading, where: AO3HTMLHelpers.isRestrictedMarker).isEmpty
		titleHeading.children.removeAll {
			if case .element(let element) = $0 {
				return AO3HTMLHelpers.isRestrictedMarker(element)
			}
			return false
		}
		return found
	}
}

// MARK: - Content assembly

extension AO3ChapterHTMLExtractor {

	/// The metadata block (rating/warning/category/fandom/relationships/
	/// characters/additional tags/language/series/collections/stats),
	/// rendered ahead of the style+workskin unit. Found by a plain
	/// descendant search on `<dl class="work meta group">` -- confirmed
	/// unique per page across every fixture in hand, and unlike the
	/// `<style>` block, not positionally coupled to `#workskin` at all (it
	/// lives entirely outside `#work-skin`, as a sibling under `#main`), so
	/// no sibling-adjacency logic is needed to find it.
	///
	/// Absent on the two known gate pages (confirmed: 0 occurrences in
	/// ao3-work-adult-content-gate.html) and, more importantly, on any
	/// future page shape this hasn't been sampled against either -- so this
	/// is optional. A work extracting successfully without its metadata
	/// block is a smaller loss than the whole extraction failing over it.
	///
	/// Previously (patch 0006) this block was captured whole rather than
	/// parsed field-by-field, specifically to get AO3's own real,
	/// correctly-encoded tag links (e.g. "M/M" -> "M*s*M") and to pick up
	/// any row not yet sampled (Series, at the time) for free. Parsing into
	/// `AO3PrefaceData` via `parseWorkHeader` below keeps both of those --
	/// real hrefs are read directly off each `<a>`, and Series is now
	/// confirmed and handled (see `seriesEntries(fromDD:)`) -- while also
	/// re-rendering through `AO3PrefaceRenderer`, the same renderer
	/// `ArticleRenderer` uses for the pre-fetch synthetic preface. That's
	/// what makes both prefaces look alike (Ambrosia-style comma-joined
	/// tags, inline stats) instead of this one carrying AO3's own
	/// `<ul class="commas"><li>` markup, and it's what turns
	/// Comments/Kudos/Bookmarks/Hits into structured data this function can
	/// hand back to callers instead of leaving them buried in an opaque
	/// HTML blob.
	struct SerializedContent {
		let contentHTML: String
		let commentCount: Int?
		let kudosCount: Int?
		let bookmarkCount: Int?
		let hitCount: Int?
		let wordCount: Int?
		let seriesEntries: [AO3SeriesSpanResult]
		let metadata: AO3WorkPageMetadata
	}

	static func serializedContentHTML(root: HTMLLiteElement, workSkinParent: HTMLLiteElement, workSkinIndex: Int, workSkinDiv: HTMLLiteElement) -> SerializedContent {
		var contentHTML = ""
		var counts = (commentCount: Int?.none, kudosCount: Int?.none, bookmarkCount: Int?.none, hitCount: Int?.none, wordCount: Int?.none)
		var seriesEntries: [AO3SeriesSpanResult] = []
		var metadata = AO3WorkPageMetadata()

		if let workHeader = parseWorkHeader(root: root) {
			if let prefaceHTML = AO3PrefaceRenderer.html(id: "ao3Preface", data: workHeader.data) {
				contentHTML += prefaceHTML
			}
			counts = (workHeader.commentCount, workHeader.kudosCount, workHeader.bookmarkCount, workHeader.hitCount, workHeader.wordCount)
			seriesEntries = workHeader.seriesEntries

			// Byline/summary live in the work-level `div.preface.group`
			// (inside `#workskin`), not the `dl.work.meta.group` metadata
			// block `parseWorkHeader` just parsed -- a separate, narrower
			// search scoped to workSkinDiv, same distinction
			// `stripPhantomTitleHeadingClass`'s doc comment already draws
			// between the two.
			let preface = workPreface(workSkinDiv)
			let authors = preface.map(bylineAuthors) ?? []
			let summary = preface.flatMap(summaryHTML)

			metadata = AO3WorkPageMetadata(
				authors: authors,
				summary: summary,
				datePublished: workHeader.datePublished,
				dateModified: workHeader.dateModified,
				fandoms: workHeader.fandoms,
				relationships: workHeader.relationships,
				characters: workHeader.characters,
				ratings: workHeader.ratings,
				warnings: workHeader.warnings,
				categories: workHeader.categories,
				additionalTags: workHeader.additionalTags,
				language: workHeader.language,
				collections: workHeader.collections
			)
		}
		if let styleElement = precedingStyleElement(parent: workSkinParent, beforeIndex: workSkinIndex) {
			contentHTML += serializeHTMLLiteNodes([.element(styleElement)])
		}
		contentHTML += serializeHTMLLiteNodes([.element(workSkinDiv)])
		// Inline series navigation footer: appended immediately after
		// workSkinDiv's own content, from the same per-span data just
		// parsed above, so the top preface links and this bottom "This
		// work is part of" block always agree (same source data, two
		// render calls) instead of drifting. Absent entirely (no
		// #ao3SeriesFooter div at all) when the work has no series
		// membership -- matches the no-fandom/no-warnings "don't render an
		// empty row" precedent elsewhere in this preface pipeline.
		if let footerHTML = AO3PrefaceRenderer.seriesFooterHTML(entries: seriesEntries.map(\.entry)) {
			contentHTML += footerHTML
		}
		return SerializedContent(
			contentHTML: contentHTML,
			commentCount: counts.commentCount,
			kudosCount: counts.kudosCount,
			bookmarkCount: counts.bookmarkCount,
			hitCount: counts.hitCount,
			wordCount: counts.wordCount,
			seriesEntries: seriesEntries,
			metadata: metadata
		)
	}
}

// MARK: - Byline / summary (work-level preface, inside #workskin)

extension AO3ChapterHTMLExtractor {

	/// The work-level `div.preface.group` -- first one found under
	/// `workSkinDiv`, distinct from each chapter's own
	/// `div.chapter.preface.group` (confirmed: the work-level one has no
	/// `chapter` class token, matching `stripPhantomTitleHeadingClass`'s
	/// existing selector for the same container).
	static func workPreface(_ workSkinDiv: HTMLLiteElement) -> HTMLLiteElement? {
		firstDescendant(of: workSkinDiv, where: {
			$0.tag == "div" && $0.attributes["class"] == "preface group"
		})
	}

	/// `h3.byline.heading`'s `a[rel=author]` anchors -- same selector
	/// `AO3SearchResultsExtractor` uses for a listing row's heading,
	/// scoped here to the work-level byline instead.
	static func bylineAuthors(_ workPreface: HTMLLiteElement) -> Set<ParsedAuthor> {
		guard let bylineH3 = firstDescendant(of: workPreface, where: {
			$0.tag == "h3" && classTokens(of: $0).contains("byline")
		}) else {
			return []
		}
		let authorAnchors = descendants(of: bylineH3, where: { $0.tag == "a" && $0.attributes["rel"] == "author" })
		let linkedAuthors = Set(authorAnchors.compactMap { anchor -> ParsedAuthor? in
			let name = flattenedText(anchor).trimmingCharacters(in: .whitespacesAndNewlines)
			guard !name.isEmpty else { return nil }
			return ParsedAuthor(name: name, url: AO3Link.absoluteURL(anchor.attributes["href"]), avatarURL: nil, emailAddress: nil)
		})
		if !linkedAuthors.isEmpty {
			return linkedAuthors
		}
		// AO3 renders Anonymous works as plain text inside <h3 class="byline heading">Anonymous</h3>
		// with no <a rel="author"> anchor.
		let plainByline = flattenedText(bylineH3)
			.split(whereSeparator: \.isWhitespace)
			.joined(separator: " ")
		guard !plainByline.isEmpty else {
			return []
		}
		return [ParsedAuthor(name: plainByline, url: nil, avatarURL: nil, emailAddress: nil)]
	}

	/// `div.summary.module`'s `blockquote.userstuff`, serialized as HTML
	/// the same way `AO3SearchResultsExtractor.summaryHTML` serializes a
	/// listing row's `blockquote.summary` -- same downstream shape
	/// (`ArticleStringFormatter`), different source container/class.
	static func summaryHTML(_ workPreface: HTMLLiteElement) -> String? {
		guard let summaryModule = firstDescendant(of: workPreface, where: {
			$0.tag == "div" && classTokens(of: $0).contains("summary") && classTokens(of: $0).contains("module")
		}) else {
			return nil
		}
		guard let blockquote = firstDescendant(of: summaryModule, where: {
			$0.tag == "blockquote"
		}) else {
			return nil
		}
		let serialized = serializeHTMLLiteNodes(blockquote.children)
		return serialized.isEmpty ? nil : serialized
	}

	static func classTokens(of element: HTMLLiteElement) -> [String] {
		AO3HTMLHelpers.classTokens(of: element)
	}
}

// MARK: - Preceding <style> block

extension AO3ChapterHTMLExtractor {

	/// The workskin `<style>` block, when present, sits immediately before
	/// `#workskin` in document order (separated only by whitespace text --
	/// the comments AO3 emits in between are silently consumed by
	/// `HTMLScanner`, never reaching this tree as nodes). Anything else
	/// found while walking backward past whitespace means there's no skin,
	/// same as `entire.html`'s no-skin sample.
	static func precedingStyleElement(parent: HTMLLiteElement, beforeIndex index: Int) -> HTMLLiteElement? {
		var i = index - 1
		while i >= 0 {
			switch parent.children[i] {
			case .text(let text):
				guard text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
					return nil
				}
				i -= 1
			case .element(let element):
				return element.tag == "style" ? element : nil
			}
		}
		return nil
	}
}
