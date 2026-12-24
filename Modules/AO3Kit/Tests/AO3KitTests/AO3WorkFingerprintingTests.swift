//
//  AO3WorkFingerprintingTests.swift
//  AO3KitTests
//

import Foundation
import Testing
import Articles
import RSParser
@testable import AO3Kit

struct AO3WorkFingerprintingTests {

	// MARK: - Fixtures

	private static func makeWorkPageHTML(
		title: String = "The Logic of Quiet Rooms",
		workNotes: String = "",
		chapters: [(id: String, title: String, body: String)],
		words: Int = 1000,
		kudos: Int = 100,
		hits: Int = 1000,
		comments: Int = 10,
		bookmarks: Int = 25
	) -> String {
		let chapterMarkup: String
		if chapters.count == 1 && chapters[0].id == "single" {
			chapterMarkup = """
			<div id="chapters" role="article">
				<h3 class="landmark heading" id="work">Work Text:</h3>
				<div class="userstuff"><p>\(chapters[0].body)</p></div>
			</div>
			"""
		} else {
			chapterMarkup = """
			<div id="chapters">
			\(chapters.map { ch in
				"""
				<div class="chapter" id="\(ch.id)">
					<div class="chapter preface group">
						<h3 class="title"><a href="/works/1/chapters/1">\(ch.title)</a></h3>
					</div>
					<div class="userstuff module" role="article">
						<h3 class="landmark heading" id="work">Chapter Text</h3>
						<p>\(ch.body)</p>
					</div>
				</div>
				"""
			}.joined(separator: "\n"))
			</div>
			"""
		}

		let notesBlock = workNotes.isEmpty ? "" : "<div class=\"notes module\"><blockquote class=\"userstuff\"><p>\(workNotes)</p></blockquote></div>"

		return """
		<html><body>
		<dl class="work meta group">
			<dt class="stats">Stats:</dt>
			<dd class="stats">
				<dl class="stats">
					<dt class="published">Published:</dt><dd class="published">2026-01-01</dd>
					<dt class="words">Words:</dt><dd class="words">\(words)</dd>
					<dt class="chapters">Chapters:</dt><dd class="chapters">\(chapters.count)/\(chapters.count)</dd>
					<dt class="comments">Comments:</dt><dd class="comments">\(comments)</dd>
					<dt class="kudos">Kudos:</dt><dd class="kudos">\(kudos)</dd>
					<dt class="bookmarks">Bookmarks:</dt><dd class="bookmarks">\(bookmarks)</dd>
					<dt class="hits">Hits:</dt><dd class="hits">\(hits)</dd>
				</dl>
			</dd>
		</dl>
		<div id="workskin">
			<div class="preface group">
				<h2 class="title heading">\(title)</h2>
				<h3 class="byline heading"><a rel="author" href="/users/silverquill">silverquill</a></h3>
				\(notesBlock)
			</div>
			\(chapterMarkup)
		</div>
		</body></html>
		"""
	}

	private static func extractSuccess(_ html: String) throws -> AO3ChapterExtractionResult {
		guard case .success(let result) = AO3ChapterHTMLExtractor.extract(fromWorkPageHTML: html) else {
			struct ExtractionFailed: Error {}
			throw ExtractionFailed()
		}
		return result
	}

	// MARK: - Content Hashing & Fingerprints

	@Test func statsOnlyChurnProducesIdenticalHashAndUnchangedComparison() throws {
		let htmlA = Self.makeWorkPageHTML(
			chapters: [
				(id: "chapter-1", title: "Chapter 1", body: "Alpha beta gamma."),
				(id: "chapter-2", title: "Chapter 2", body: "Delta epsilon zeta.")
			],
			words: 1200,
			kudos: 100,
			hits: 1000,
			comments: 10,
			bookmarks: 25
		)
		let htmlB = Self.makeWorkPageHTML(
			chapters: [
				(id: "chapter-1", title: "Chapter 1", body: "Alpha   beta\n\tgamma."),
				(id: "chapter-2", title: "Chapter 2", body: "Delta epsilon zeta.")
			],
			words: 1200,
			kudos: 999,
			hits: 85000,
			comments: 420,
			bookmarks: 512
		)

		let a = try Self.extractSuccess(htmlA)
		let b = try Self.extractSuccess(htmlB)

		#expect(a.contentHash != nil)
		#expect(a.contentHash == b.contentHash)
		#expect(a.chapterFingerprints == b.chapterFingerprints)
		#expect(a.chapterFingerprints.count == 2)

		let comparison = AO3FetchPolicy.compareContent(
			storedContentHash: a.contentHash,
			storedChapterFingerprints: a.chapterFingerprints,
			storedWordCount: a.wordCount,
			incoming: b
		)
		#expect(comparison == .unchanged)
	}

	@Test func singleChapterWorkProducesSingleFingerprintAndHash() throws {
		let html = Self.makeWorkPageHTML(
			chapters: [(id: "single", title: "Chapter 1", body: "One shot prose here.")],
			words: 450
		)
		let result = try Self.extractSuccess(html)

		#expect(result.contentHash != nil)
		#expect(result.chapterFingerprints.count == 1)
		#expect(result.chapterFingerprints[0].id == "chapter-1")
		#expect(result.chapterFingerprints[0].wordCount == 4)
	}

	@Test func pureChapterAppendIsClassifiedWithoutFalseEdit() throws {
		let oldResult = try Self.extractSuccess(Self.makeWorkPageHTML(
			chapters: [
				(id: "chapter-1", title: "Chapter 1", body: "First chapter text."),
				(id: "chapter-2", title: "Chapter 2", body: "Second chapter text.")
			],
			words: 2000
		))
		let newResult = try Self.extractSuccess(Self.makeWorkPageHTML(
			chapters: [
				(id: "chapter-1", title: "Chapter 1", body: "First chapter text."),
				(id: "chapter-2", title: "Chapter 2", body: "Second chapter text."),
				(id: "chapter-3", title: "Chapter 3", body: "Brand new third chapter.")
			],
			words: 3100
		))

		let comparison = AO3FetchPolicy.compareContent(
			storedContentHash: oldResult.contentHash,
			storedChapterFingerprints: oldResult.chapterFingerprints,
			storedWordCount: oldResult.wordCount,
			incoming: newResult
		)
		#expect(comparison == .pureChapterAppend(addedCount: 1))
	}

	@Test func editToEarlierChapterReportsChangedIndices() throws {
		let oldResult = try Self.extractSuccess(Self.makeWorkPageHTML(
			chapters: [
				(id: "chapter-1", title: "Chapter 1", body: "First chapter original."),
				(id: "chapter-2", title: "Chapter 2", body: "Second chapter original.")
			],
			words: 2000
		))
		let newResult = try Self.extractSuccess(Self.makeWorkPageHTML(
			chapters: [
				(id: "chapter-1", title: "Chapter 1", body: "First chapter original."),
				(id: "chapter-2", title: "Chapter 2", body: "Second chapter revised with extra lines."),
				(id: "chapter-3", title: "Chapter 3", body: "Third chapter added.")
			],
			words: 2800
		))

		let comparison = AO3FetchPolicy.compareContent(
			storedContentHash: oldResult.contentHash,
			storedChapterFingerprints: oldResult.chapterFingerprints,
			storedWordCount: oldResult.wordCount,
			incoming: newResult
		)
		#expect(comparison == .existingChaptersEdited(changedChapterNumbers: [2], addedCount: 1, wordDelta: 800))
		#expect(AO3FetchPolicy.editChangeSummary(changedChapterNumbers: [2], addedCount: 1, wordDelta: 800) == "Before Ch. 2 edit (+1 ch, +800 words)")
	}

	@Test func workNotesEditWithoutChapterChangesIsClassifiedAsEdit() throws {
		let oldResult = try Self.extractSuccess(Self.makeWorkPageHTML(
			workNotes: "Original author note.",
			chapters: [(id: "chapter-1", title: "Chapter 1", body: "Unchanged prose.")],
			words: 1000
		))
		let newResult = try Self.extractSuccess(Self.makeWorkPageHTML(
			workNotes: "Updated author note with beta credit.",
			chapters: [(id: "chapter-1", title: "Chapter 1", body: "Unchanged prose.")],
			words: 1000
		))

		let comparison = AO3FetchPolicy.compareContent(
			storedContentHash: oldResult.contentHash,
			storedChapterFingerprints: oldResult.chapterFingerprints,
			storedWordCount: oldResult.wordCount,
			incoming: newResult
		)
		#expect(comparison == .existingChaptersEdited(changedChapterNumbers: [], addedCount: 0, wordDelta: 0))
		#expect(AO3FetchPolicy.editChangeSummary(changedChapterNumbers: [], addedCount: 0, wordDelta: 0) == "Work notes edited")
	}

	@Test func chapterRemovalAndWordDropAreClassifiedAsRegression() throws {
		let oldResult = try Self.extractSuccess(Self.makeWorkPageHTML(
			chapters: [
				(id: "chapter-1", title: "Chapter 1", body: "First."),
				(id: "chapter-2", title: "Chapter 2", body: "Second."),
				(id: "chapter-3", title: "Chapter 3", body: "Third.")
			],
			words: 10000
		))

		let fewerChapters = try Self.extractSuccess(Self.makeWorkPageHTML(
			chapters: [
				(id: "chapter-1", title: "Chapter 1", body: "First."),
				(id: "chapter-2", title: "Chapter 2", body: "Second.")
			],
			words: 6500
		))
		let chapterRegression = AO3FetchPolicy.compareContent(
			storedContentHash: oldResult.contentHash,
			storedChapterFingerprints: oldResult.chapterFingerprints,
			storedWordCount: oldResult.wordCount,
			incoming: fewerChapters
		)
		#expect(chapterRegression == .regressed(reason: "Shorter by 3,500 words · 1 chapter removed", wordDelta: -3500, chapterDelta: -1))

		let guttedSameChapters = try Self.extractSuccess(Self.makeWorkPageHTML(
			chapters: [
				(id: "chapter-1", title: "Chapter 1", body: "First."),
				(id: "chapter-2", title: "Chapter 2", body: "Second."),
				(id: "chapter-3", title: "Chapter 3", body: "Deleted.")
			],
			words: 8500
		))
		let wordRegression = AO3FetchPolicy.compareContent(
			storedContentHash: oldResult.contentHash,
			storedChapterFingerprints: oldResult.chapterFingerprints,
			storedWordCount: oldResult.wordCount,
			incoming: guttedSameChapters
		)
		#expect(wordRegression == .regressed(reason: "Shorter by 1,500 words", wordDelta: -1500, chapterDelta: 0))
	}

	@Test func subThresholdWordTrimIsEditNotRegression() throws {
		let oldResult = try Self.extractSuccess(Self.makeWorkPageHTML(
			chapters: [(id: "chapter-1", title: "Chapter 1", body: "Original chapter text.")],
			words: 5000
		))
		let trimmedResult = try Self.extractSuccess(Self.makeWorkPageHTML(
			chapters: [(id: "chapter-1", title: "Chapter 1", body: "Tightened chapter text.")],
			words: 4920
		))

		let comparison = AO3FetchPolicy.compareContent(
			storedContentHash: oldResult.contentHash,
			storedChapterFingerprints: oldResult.chapterFingerprints,
			storedWordCount: oldResult.wordCount,
			incoming: trimmedResult
		)
		#expect(comparison == .existingChaptersEdited(changedChapterNumbers: [1], addedCount: 0, wordDelta: -80))
	}

	@Test func chapterFingerprintsJSONRoundTrip() throws {
		let input = [
			AO3ChapterFingerprint(id: "chapter-1", hash: "abc123", wordCount: 3200),
			AO3ChapterFingerprint(id: "chapter-2", hash: "def456", wordCount: 4100)
		]
		let json = AO3WorkFingerprinting.encodeChapterFingerprints(input)
		#expect(json != nil)
		#expect(AO3WorkFingerprinting.decodeChapterFingerprints(json) == input)
	}

	// MARK: - Archival Metadata Snapshots

	@Test func archivalMetadataHashIgnoresVolatileStats() {
		let snapA = AO3ArchivalMetadataSnapshot(
			title: "The Logic of Quiet Rooms",
			authors: ["silverquill"],
			summary: "Original summary.",
			wordCount: 48240,
			chapterCurrent: 14,
			chapterTotal: 14,
			isComplete: true,
			fandoms: ["Star Trek: Deep Space Nine"],
			additionalTags: ["Slow Burn", "Fix-It"],
			statsSnapshot: .init(comments: 10, kudos: 100, bookmarks: 20, hits: 1000)
		)
		let snapB = AO3ArchivalMetadataSnapshot(
			title: "The Logic of Quiet Rooms",
			authors: ["silverquill"],
			summary: "Original summary.",
			wordCount: 48240,
			chapterCurrent: 14,
			chapterTotal: 14,
			isComplete: true,
			fandoms: ["Star Trek: Deep Space Nine"],
			additionalTags: ["Fix-It", "Slow Burn"],
			statsSnapshot: .init(comments: 214, kudos: 1842, bookmarks: 609, hits: 28410)
		)

		#expect(snapA.archivalHash() == snapB.archivalHash())

		let edited = AO3ArchivalMetadataSnapshot(
			title: "The Logic of Quiet Rooms",
			authors: ["silverquill"],
			summary: "Being rewritten.",
			wordCount: 36810,
			chapterCurrent: 11,
			chapterTotal: 11,
			isComplete: false,
			fandoms: ["Star Trek: Deep Space Nine"],
			additionalTags: ["Fix-It", "Slow Burn", "Under Revision"],
			statsSnapshot: snapB.statsSnapshot
		)
		#expect(snapA.archivalHash() != edited.archivalHash())
		#expect(AO3ArchivalMetadataSnapshot.changeSummary(from: snapA, to: edited) == "Chapter count 14 -> 11 · Summary edited · +1 tag")
	}

	@Test func archivalMetadataSnapshotJSONRoundTrip() {
		let snapshot = AO3ArchivalMetadataSnapshot(
			title: "Shore Leave on Risa",
			authors: ["bajoran_sunrise"],
			summary: "Five days off-station.",
			datePublished: Date(timeIntervalSince1970: 1_700_000_000),
			dateModified: Date(timeIntervalSince1970: 1_700_100_000),
			wordCount: 22100,
			chapterCurrent: 8,
			chapterTotal: 12,
			isComplete: false,
			additionalTags: ["Fluff and Humor"],
			statsSnapshot: .init(comments: 58, kudos: 412, bookmarks: 119, hits: 6320)
		)
		let json = snapshot.encodedJSON()
		#expect(json != nil)
		#expect(json.flatMap(AO3ArchivalMetadataSnapshot.decode(from:)) == snapshot)
	}
}
