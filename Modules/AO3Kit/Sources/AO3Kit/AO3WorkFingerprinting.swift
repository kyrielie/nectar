//
//  AO3WorkFingerprinting.swift
//  AO3Kit
//
//  Deterministic content hashing, per-chapter fingerprinting, and canonical
//  archival metadata snapshots for Nectar's work versioning pipeline.
//

import Foundation
import CryptoKit
import Articles
import RSParser

/// Per-chapter prose fingerprint stored as lightweight JSON metadata alongside
/// the full-work HTML BLOB so Nectar can distinguish pure chapter appends from
/// edits to earlier chapters without splitting `contentHTML`.
public struct AO3ChapterFingerprint: Codable, Equatable, Sendable {
	public let id: String
	public let hash: String
	public let wordCount: Int

	public init(id: String, hash: String, wordCount: Int) {
		self.id = id
		self.hash = hash
		self.wordCount = wordCount
	}
}

/// Canonical snapshot of a work's archival metadata. Volatile engagement stats
/// (`comments`, `kudos`, `bookmarks`, `hits`) are stored in `statsSnapshot` for
/// point-in-time display context but are excluded from `archivalHash()` so
/// routine stat churn never creates metadata revision rows.
public struct AO3ArchivalMetadataSnapshot: Codable, Equatable, Sendable {

	public struct StatsSnapshot: Codable, Equatable, Sendable {
		public let comments: Int?
		public let kudos: Int?
		public let bookmarks: Int?
		public let hits: Int?

		public init(comments: Int? = nil, kudos: Int? = nil, bookmarks: Int? = nil, hits: Int? = nil) {
			self.comments = comments
			self.kudos = kudos
			self.bookmarks = bookmarks
			self.hits = hits
		}
	}

	public let title: String?
	public let authors: [String]
	public let summary: String?
	public let datePublished: Date?
	public let dateModified: Date?
	public let wordCount: Int?
	public let chapterCurrent: Int?
	public let chapterTotal: Int?
	public let isComplete: Bool?
	public let isRestricted: Bool?
	public let language: String?
	public let ratings: [String]
	public let warnings: [String]
	public let categories: [String]
	public let fandoms: [String]
	public let relationships: [String]
	public let characters: [String]
	public let additionalTags: [String]
	public let series: [String]
	public let collections: [String]
	public let statsSnapshot: StatsSnapshot?

	public init(
		title: String? = nil,
		authors: [String] = [],
		summary: String? = nil,
		datePublished: Date? = nil,
		dateModified: Date? = nil,
		wordCount: Int? = nil,
		chapterCurrent: Int? = nil,
		chapterTotal: Int? = nil,
		isComplete: Bool? = nil,
		isRestricted: Bool? = nil,
		language: String? = nil,
		ratings: [String] = [],
		warnings: [String] = [],
		categories: [String] = [],
		fandoms: [String] = [],
		relationships: [String] = [],
		characters: [String] = [],
		additionalTags: [String] = [],
		series: [String] = [],
		collections: [String] = [],
		statsSnapshot: StatsSnapshot? = nil
	) {
		self.title = title
		self.authors = authors
		self.summary = summary
		self.datePublished = datePublished
		self.dateModified = dateModified
		self.wordCount = wordCount
		self.chapterCurrent = chapterCurrent
		self.chapterTotal = chapterTotal
		self.isComplete = isComplete
		self.isRestricted = isRestricted
		self.language = language
		self.ratings = ratings
		self.warnings = warnings
		self.categories = categories
		self.fandoms = fandoms
		self.relationships = relationships
		self.characters = characters
		self.additionalTags = additionalTags
		self.series = series
		self.collections = collections
		self.statsSnapshot = statsSnapshot
	}

	private struct ArchivalHashPayload: Encodable {
		let title: String?
		let authors: [String]
		let summary: String?
		let datePublished: Double?
		let dateModified: Double?
		let wordCount: Int?
		let chapterCurrent: Int?
		let chapterTotal: Int?
		let isComplete: Bool?
		let isRestricted: Bool?
		let language: String?
		let ratings: [String]
		let warnings: [String]
		let categories: [String]
		let fandoms: [String]
		let relationships: [String]
		let characters: [String]
		let additionalTags: [String]
		let series: [String]
		let collections: [String]
	}

	/// Deterministic SHA-256 hex digest over all archival fields, excluding
	/// volatile engagement stats (`statsSnapshot`).
	public func archivalHash() -> String {
		let payload = ArchivalHashPayload(
			title: title.map { AO3WorkFingerprinting.normalizedText($0) },
			authors: Self.canonicalList(authors),
			summary: summary.map { AO3WorkFingerprinting.normalizedText($0) },
			datePublished: datePublished.map { floor($0.timeIntervalSince1970) },
			dateModified: dateModified.map { floor($0.timeIntervalSince1970) },
			wordCount: wordCount,
			chapterCurrent: chapterCurrent,
			chapterTotal: chapterTotal,
			isComplete: isComplete,
			isRestricted: isRestricted,
			language: language.map { AO3WorkFingerprinting.normalizedText($0) },
			ratings: Self.canonicalList(ratings),
			warnings: Self.canonicalList(warnings),
			categories: Self.canonicalList(categories),
			fandoms: Self.canonicalList(fandoms),
			relationships: Self.canonicalList(relationships),
			characters: Self.canonicalList(characters),
			additionalTags: Self.canonicalList(additionalTags),
			series: Self.canonicalList(series),
			collections: Self.canonicalList(collections)
		)
		let encoder = JSONEncoder()
		encoder.outputFormatting = [.sortedKeys]
		guard let data = try? encoder.encode(payload) else {
			return AO3WorkFingerprinting.sha256Hex("\(title ?? "")|\(chapterCurrent ?? 0)|\(wordCount ?? 0)")
		}
		return AO3WorkFingerprinting.sha256Hex(data)
	}

	public func encodedJSON() -> String? {
		let encoder = JSONEncoder()
		encoder.outputFormatting = [.sortedKeys]
		encoder.dateEncodingStrategy = .secondsSince1970
		guard let data = try? encoder.encode(self) else {
			return nil
		}
		return String(data: data, encoding: .utf8)
	}

	public static func decode(from json: String) -> AO3ArchivalMetadataSnapshot? {
		guard let data = json.data(using: .utf8) else {
			return nil
		}
		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .secondsSince1970
		return try? decoder.decode(AO3ArchivalMetadataSnapshot.self, from: data)
	}

	public static func from(article: Article) -> AO3ArchivalMetadataSnapshot {
		let authorNames = (article.authors ?? []).compactMap(\.name).sorted()
		let seriesNames = (article.series ?? []).map { entry in
			entry.index > 0 ? "\(entry.name) (#\(entry.index))" : entry.name
		}
		let collectionNames = (article.collections ?? []).map(\.name)
		let stats = StatsSnapshot(
			comments: article.commentCount,
			kudos: article.kudosCount,
			bookmarks: article.bookmarkCount,
			hits: article.hitCount
		)
		return AO3ArchivalMetadataSnapshot(
			title: article.title,
			authors: authorNames,
			summary: article.summary,
			datePublished: article.datePublished,
			dateModified: article.dateModified,
			wordCount: article.wordCount,
			chapterCurrent: article.chapterCurrent,
			chapterTotal: article.chapterTotal,
			isComplete: article.isComplete,
			isRestricted: article.isRestricted,
			language: article.language,
			ratings: article.ratings ?? [],
			warnings: article.warnings ?? [],
			categories: article.categories ?? [],
			fandoms: article.fandoms ?? [],
			relationships: article.relationships ?? [],
			characters: article.characters ?? [],
			additionalTags: article.additionalTags ?? [],
			series: seriesNames,
			collections: collectionNames,
			statsSnapshot: stats
		)
	}

	public static func from(extraction: AO3ChapterExtractionResult, fallbackArticle: Article) -> AO3ArchivalMetadataSnapshot {
		let meta = extraction.metadata
		let authors: [String]
		if !meta.authors.isEmpty {
			authors = meta.authors.compactMap(\.name).sorted()
		} else {
			authors = (fallbackArticle.authors ?? []).compactMap(\.name).sorted()
		}

		let series: [String]
		if !extraction.seriesEntries.isEmpty {
			series = extraction.seriesEntries.map { span in
				span.entry.index > 0 ? "\(span.entry.name) (#\(span.entry.index))" : span.entry.name
			}
		} else {
			series = (fallbackArticle.series ?? []).map { entry in
				entry.index > 0 ? "\(entry.name) (#\(entry.index))" : entry.name
			}
		}

		let collections: [String]
		if let liveCollections = meta.collections {
			collections = liveCollections.map(\.name)
		} else {
			collections = (fallbackArticle.collections ?? []).map(\.name)
		}

		let chapterCurrent = extraction.chapters.isEmpty ? fallbackArticle.chapterCurrent : extraction.chapters.count
		let chapterTotal = fallbackArticle.chapterTotal
		let isComplete: Bool?
		if let current = chapterCurrent, let total = chapterTotal, current == total, total > 0 {
			isComplete = true
		} else {
			isComplete = fallbackArticle.isComplete
		}

		return AO3ArchivalMetadataSnapshot(
			title: extraction.title ?? fallbackArticle.title,
			authors: authors,
			summary: meta.summary ?? fallbackArticle.summary,
			datePublished: meta.datePublished ?? fallbackArticle.datePublished,
			dateModified: meta.dateModified ?? fallbackArticle.dateModified,
			wordCount: extraction.wordCount ?? fallbackArticle.wordCount,
			chapterCurrent: chapterCurrent,
			chapterTotal: chapterTotal,
			isComplete: isComplete,
			isRestricted: extraction.isRestricted ?? fallbackArticle.isRestricted,
			language: meta.language ?? fallbackArticle.language,
			ratings: meta.ratings.isEmpty ? (fallbackArticle.ratings ?? []) : meta.ratings,
			warnings: meta.warnings.isEmpty ? (fallbackArticle.warnings ?? []) : meta.warnings,
			categories: meta.categories.isEmpty ? (fallbackArticle.categories ?? []) : meta.categories,
			fandoms: meta.fandoms.isEmpty ? (fallbackArticle.fandoms ?? []) : meta.fandoms,
			relationships: meta.relationships.isEmpty ? (fallbackArticle.relationships ?? []) : meta.relationships,
			characters: meta.characters.isEmpty ? (fallbackArticle.characters ?? []) : meta.characters,
			additionalTags: meta.additionalTags.isEmpty ? (fallbackArticle.additionalTags ?? []) : meta.additionalTags,
			series: series,
			collections: collections,
			statsSnapshot: StatsSnapshot(
				comments: extraction.commentCount ?? fallbackArticle.commentCount,
				kudos: extraction.kudosCount ?? fallbackArticle.kudosCount,
				bookmarks: extraction.bookmarkCount ?? fallbackArticle.bookmarkCount,
				hits: extraction.hitCount ?? fallbackArticle.hitCount
			)
		)
	}

	public static func from(lightweight: AO3LightweightMetadata, fallbackArticle: Article) -> AO3ArchivalMetadataSnapshot {
		let authors: [String]
		if !lightweight.authors.isEmpty {
			authors = lightweight.authors.compactMap(\.name).sorted()
		} else {
			authors = (fallbackArticle.authors ?? []).compactMap(\.name).sorted()
		}

		let series: [String]
		if !lightweight.seriesEntries.isEmpty {
			series = lightweight.seriesEntries.map { span in
				span.entry.index > 0 ? "\(span.entry.name) (#\(span.entry.index))" : span.entry.name
			}
		} else {
			series = (fallbackArticle.series ?? []).map { entry in
				entry.index > 0 ? "\(entry.name) (#\(entry.index))" : entry.name
			}
		}

		let collections: [String]
		if let liveCollections = lightweight.collections {
			collections = liveCollections.map(\.name)
		} else {
			collections = (fallbackArticle.collections ?? []).map(\.name)
		}

		return AO3ArchivalMetadataSnapshot(
			title: lightweight.title ?? fallbackArticle.title,
			authors: authors,
			summary: lightweight.summary ?? fallbackArticle.summary,
			datePublished: lightweight.datePublished ?? fallbackArticle.datePublished,
			dateModified: lightweight.dateModified ?? fallbackArticle.dateModified,
			wordCount: lightweight.wordCount ?? fallbackArticle.wordCount,
			chapterCurrent: lightweight.chapterCurrent ?? fallbackArticle.chapterCurrent,
			chapterTotal: lightweight.chapterTotal ?? fallbackArticle.chapterTotal,
			isComplete: lightweight.isComplete ?? fallbackArticle.isComplete,
			isRestricted: lightweight.isRestricted ?? fallbackArticle.isRestricted,
			language: lightweight.language ?? fallbackArticle.language,
			ratings: lightweight.ratings.isEmpty ? (fallbackArticle.ratings ?? []) : lightweight.ratings,
			warnings: lightweight.warnings.isEmpty ? (fallbackArticle.warnings ?? []) : lightweight.warnings,
			categories: lightweight.categories.isEmpty ? (fallbackArticle.categories ?? []) : lightweight.categories,
			fandoms: lightweight.fandoms.isEmpty ? (fallbackArticle.fandoms ?? []) : lightweight.fandoms,
			relationships: lightweight.relationships.isEmpty ? (fallbackArticle.relationships ?? []) : lightweight.relationships,
			characters: lightweight.characters.isEmpty ? (fallbackArticle.characters ?? []) : lightweight.characters,
			additionalTags: lightweight.additionalTags.isEmpty ? (fallbackArticle.additionalTags ?? []) : lightweight.additionalTags,
			series: series,
			collections: collections,
			statsSnapshot: StatsSnapshot(
				comments: lightweight.commentCount ?? fallbackArticle.commentCount,
				kudos: lightweight.kudosCount ?? fallbackArticle.kudosCount,
				bookmarks: lightweight.bookmarkCount ?? fallbackArticle.bookmarkCount,
				hits: lightweight.hitCount ?? fallbackArticle.hitCount
			)
		)
	}

	/// Concise human-readable description of what changed between two metadata snapshots.
	public static func changeSummary(from previous: AO3ArchivalMetadataSnapshot?, to current: AO3ArchivalMetadataSnapshot) -> String {
		guard let previous else {
			if let ch = current.chapterCurrent {
				let totalStr = current.chapterTotal.map(String.init) ?? "?"
				return "Initial snapshot (\(ch)/\(totalStr))"
			}
			return "Initial snapshot"
		}

		var parts: [String] = []

		if previous.isComplete != true && current.isComplete == true {
			let ch = current.chapterCurrent.map(String.init) ?? "?"
			let total = current.chapterTotal.map(String.init) ?? ch
			parts.append("Marked Complete (\(ch)/\(total))")
		} else if let oldCh = previous.chapterCurrent, let newCh = current.chapterCurrent, oldCh != newCh {
			if newCh > oldCh {
				let totalStr = current.chapterTotal.map(String.init) ?? "?"
				parts.append("Chapter \(newCh) posted (\(newCh)/\(totalStr))")
			} else {
				parts.append("Chapter count \(oldCh) -> \(newCh)")
			}
		}

		if AO3WorkFingerprinting.normalizedText(previous.title ?? "") != AO3WorkFingerprinting.normalizedText(current.title ?? "") {
			parts.append("Title changed")
		}

		if Self.canonicalList(previous.authors) != Self.canonicalList(current.authors) {
			if current.authors.contains(where: { $0.lowercased().contains("orphan_account") }) {
				parts.append("Orphaned")
			} else {
				parts.append("Author changed")
			}
		}

		if AO3WorkFingerprinting.normalizedText(previous.summary ?? "") != AO3WorkFingerprinting.normalizedText(current.summary ?? "") {
			parts.append("Summary edited")
		}

		let oldTags = Set(Self.canonicalList(previous.additionalTags + previous.fandoms + previous.relationships + previous.characters + previous.warnings + previous.ratings + previous.categories))
		let newTags = Set(Self.canonicalList(current.additionalTags + current.fandoms + current.relationships + current.characters + current.warnings + current.ratings + current.categories))
		let addedCount = newTags.subtracting(oldTags).count
		let removedCount = oldTags.subtracting(newTags).count
		if addedCount > 0 && removedCount > 0 {
			parts.append("+\(addedCount) / -\(removedCount) tags")
		} else if addedCount > 0 {
			parts.append("+\(addedCount) \(addedCount == 1 ? "tag" : "tags")")
		} else if removedCount > 0 {
			parts.append("-\(removedCount) \(removedCount == 1 ? "tag" : "tags")")
		}

		if parts.isEmpty {
			return "Metadata updated"
		}
		return parts.joined(separator: " · ")
	}

	private static func canonicalList(_ values: [String]) -> [String] {
		Array(Set(values.map { AO3WorkFingerprinting.normalizedText($0) }.filter { !$0.isEmpty })).sorted()
	}
}

public enum AO3WorkFingerprinting {

	/// Collapses all consecutive Unicode whitespace runs to a single ASCII space
	/// and trims leading and trailing whitespace.
	public static func normalizedText(_ raw: String) -> String {
		var result = ""
		result.reserveCapacity(raw.count)
		var inWhitespace = true
		for scalar in raw.unicodeScalars {
			if CharacterSet.whitespacesAndNewlines.contains(scalar) {
				if !inWhitespace {
					result.append(" ")
					inWhitespace = true
				}
			} else {
				result.unicodeScalars.append(scalar)
				inWhitespace = false
			}
		}
		if result.last == " " {
			result.removeLast()
		}
		return result
	}

	public static func wordCount(ofNormalizedText text: String) -> Int {
		guard !text.isEmpty else { return 0 }
		return text.split(separator: " ").count
	}

	public static func sha256Hex(_ string: String) -> String {
		sha256Hex(Data(string.utf8))
	}

	public static func sha256Hex(_ data: Data) -> String {
		let digest = SHA256.hash(data: data)
		return digest.map { String(format: "%02x", $0) }.joined()
	}

	/// Computes a deterministic fingerprint for a single chapter container inside `#workskin`.
	static func chapterFingerprint(id: String, element: HTMLLiteElement) -> AO3ChapterFingerprint {
		let normalized = normalizedText(flattenedText(element))
		return AO3ChapterFingerprint(
			id: id,
			hash: sha256Hex(normalized),
			wordCount: wordCount(ofNormalizedText: normalized)
		)
	}

	/// Computes the full-work prose hash strictly over `#workskin` (excluding
	/// `#ao3Preface`, `dl.work.meta.group`, and `#ao3SeriesFooter` so engagement
	/// stat updates never change the content hash).
	static func workskinContentHash(workSkinDiv: HTMLLiteElement) -> String {
		let normalized = normalizedText(flattenedText(workSkinDiv))
		return sha256Hex(normalized)
	}

	public static func encodeChapterFingerprints(_ fingerprints: [AO3ChapterFingerprint]) -> String? {
		let encoder = JSONEncoder()
		encoder.outputFormatting = [.sortedKeys]
		guard let data = try? encoder.encode(fingerprints) else {
			return nil
		}
		return String(data: data, encoding: .utf8)
	}

	public static func decodeChapterFingerprints(_ json: String?) -> [AO3ChapterFingerprint]? {
		guard let json, let data = json.data(using: .utf8) else {
			return nil
		}
		return try? JSONDecoder().decode([AO3ChapterFingerprint].self, from: data)
	}

	/// Lazily computes fingerprints for previously stored `contentHTML` rows
	/// whose `chapterHashesJSON` has not yet been populated.
	public static func fingerprint(storedContentHTML: String) -> (contentHash: String, chapterFingerprints: [AO3ChapterFingerprint], wordCount: Int?)? {
		guard !storedContentHTML.isEmpty,
			  case .success(let extracted) = AO3ChapterHTMLExtractor.extract(fromWorkPageHTML: storedContentHTML),
			  let contentHash = extracted.contentHash else {
			return nil
		}
		return (contentHash, extracted.chapterFingerprints, extracted.wordCount)
	}
}
