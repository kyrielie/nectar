//
//  WidgetQuoteBuilder.swift
//  Nectar
//
//  Builds Plain Sentence widget items from highlights, summaries, or full-text
//  excerpts and provides the pure HTML-stripping and sentence-clipping helpers.
//

import Account
import Articles
import Foundation

enum WidgetQuoteBuilder {

	@MainActor
	static func buildSentences(
		quoteField: WidgetQuoteField = WidgetPreferences.quoteField,
		annotations: [Annotation],
		articles: [Article],
		ceiling: WidgetRatingCeiling,
		account: Account,
		poolSeed: Int
	) async -> [WidgetSentenceItem] {
		let articleByID = Dictionary(articles.map { ($0.articleID, $0) }, uniquingKeysWith: { first, _ in first })

		switch quoteField {
		case .highlights:
			let eligible = annotations
				.filter { $0.hasHighlight && $0.orphanedAt == nil && !$0.quoteExact.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
				.compactMap { annotation -> WidgetSentenceItem? in
					guard let article = articleByID[annotation.articleID],
					      WidgetSnapshotWriter.allows(article: article, ceiling: ceiling) else {
						return nil
					}
					let quote = clipSentence(annotation.quoteExact, maxChars: 240)
					return WidgetSentenceItem(
						id: annotation.annotationID,
						articleID: annotation.articleID,
						title: article.title ?? "Untitled",
						author: article.authors?.compactMap(\.name).sorted().joined(separator: ", ") ?? "",
						sentence: quote,
						highlightStartUTF16: 0,
						highlightLengthUTF16: quote.utf16.count,
						colorKey: annotation.color.rawValue,
						annotationID: annotation.annotationID,
						offsetUTF16: annotation.startOffset,
						sourceLabel: "Highlight"
					)
				}
			let sampled = WidgetSelectionMath.deterministicSample(items: eligible, limit: 160, seed: poolSeed) { $0.id }
			return WidgetSnapshotWriter.diversifyByAuthor(sampled, limit: 40, maxPerAuthor: 2) { $0.author }

		case .summaries:
			let allowedArticles = articles.filter { WidgetSnapshotWriter.allows(article: $0, ceiling: ceiling) }
			let sampledArticles = WidgetSelectionMath.deterministicSample(items: allowedArticles, limit: 160, seed: poolSeed) { $0.articleID }
			let candidates = sampledArticles.compactMap { article -> WidgetSentenceItem? in
				guard let rawSummary = article.summary,
				      let cleaned = extractSummaryQuote(from: rawSummary, maxChars: 240, minChars: 20) else {
					return nil
				}
				return WidgetSentenceItem(
					id: "summary-\(article.articleID)",
					articleID: article.articleID,
					title: article.title ?? "Untitled",
					author: article.authors?.compactMap(\.name).sorted().joined(separator: ", ") ?? "",
					sentence: cleaned,
					highlightStartUTF16: nil,
					highlightLengthUTF16: nil,
					colorKey: "yellow",
					annotationID: nil,
					offsetUTF16: 0,
					sourceLabel: "Summary"
				)
			}
			return WidgetSnapshotWriter.diversifyByAuthor(candidates, limit: 40, maxPerAuthor: 2) { $0.author }

		case .fulltext:
			let allowedArticles = articles.filter { WidgetSnapshotWriter.allows(article: $0, ceiling: ceiling) }
			let sampledArticles = WidgetSelectionMath.deterministicSample(items: allowedArticles, limit: 30, seed: poolSeed) { $0.articleID }
			let candidateIDs = Set(sampledArticles.map(\.articleID))
			guard !candidateIDs.isEmpty else { return [] }
			let loadedWithContent = await account.fetchArticlesAsync(articleIDs: candidateIDs, includeContent: true)
			let loadedByID = Dictionary(loadedWithContent.map { ($0.articleID, $0) }, uniquingKeysWith: { first, _ in first })
			let candidates = sampledArticles.compactMap { sampled -> WidgetSentenceItem? in
				guard let article = loadedByID[sampled.articleID],
				      WidgetSnapshotWriter.allows(article: article, ceiling: ceiling),
				      let excerpt = extractFulltextExcerpt(from: article.contentHTML ?? article.contentText, maxChars: 240) else {
					return nil
				}
				return WidgetSentenceItem(
					id: "fulltext-\(article.articleID)",
					articleID: article.articleID,
					title: article.title ?? "Untitled",
					author: article.authors?.compactMap(\.name).sorted().joined(separator: ", ") ?? "",
					sentence: excerpt,
					highlightStartUTF16: nil,
					highlightLengthUTF16: nil,
					colorKey: "yellow",
					annotationID: nil,
					offsetUTF16: 0,
					sourceLabel: "Excerpt"
				)
			}
			return WidgetSnapshotWriter.diversifyByAuthor(candidates, limit: 15, maxPerAuthor: 2) { $0.author }
		}
	}

	/// Extracts a clean prose passage from stored `contentHTML`, stripping
	/// `<style>` / `<script>` blocks, HTML tags, and AO3 boilerplate prefixes before clipping.
	static func extractFulltextExcerpt(from rawHTML: String?, maxChars: Int = 240) -> String? {
		guard let rawHTML, !rawHTML.isEmpty else { return nil }
		let withoutStyles = rawHTML
			.replacingOccurrences(of: "<style[^>]*>[\\s\\S]*?</style>", with: " ", options: [.regularExpression, .caseInsensitive])
			.replacingOccurrences(of: "<script[^>]*>[\\s\\S]*?</script>", with: " ", options: [.regularExpression, .caseInsensitive])
		let cleaned = stripHTMLForQuote(withoutStyles)
		guard cleaned.count >= 40 else { return nil }
		let lowered = cleaned.lowercased()
		let boilerplatePrefixes = ["chapter ", "archive of our own", "notes:", "rating:", "table of contents"]
		if boilerplatePrefixes.contains(where: { lowered.hasPrefix($0) }) {
			return nil
		}
		return clipSentence(cleaned, maxChars: maxChars)
	}

	static func extractSummaryQuote(from rawHTML: String?, maxChars: Int = 240, minChars: Int = 0) -> String? {
		guard let rawHTML, !rawHTML.isEmpty else { return nil }
		var stripped = stripHTMLForQuote(rawHTML)
		if stripped.lowercased().hasPrefix("summary:") {
			stripped = String(stripped.dropFirst("summary:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
		}
		guard !stripped.isEmpty, stripped.count >= minChars else { return nil }
		return clipSentence(stripped, maxChars: maxChars)
	}

	private static func stripHTMLForQuote(_ rawHTML: String) -> String {
		rawHTML
			.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
			.replacingOccurrences(of: "&nbsp;", with: " ")
			.replacingOccurrences(of: "&amp;", with: "&")
			.replacingOccurrences(of: "&quot;", with: "\"")
			.replacingOccurrences(of: "&#39;", with: "'")
			.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
			.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	static func clipSentence(_ text: String, maxChars: Int) -> String {
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard trimmed.count > maxChars else { return trimmed }
		let prefix = String(trimmed.prefix(maxChars))
		if let lastPunct = prefix.lastIndex(where: { $0 == "." || $0 == "!" || $0 == "?" }),
		   prefix.distance(from: prefix.startIndex, to: lastPunct) >= 40 {
			return String(prefix[...lastPunct]).trimmingCharacters(in: .whitespacesAndNewlines)
		}
		if let lastSpace = prefix.lastIndex(of: " ") {
			return String(prefix[..<lastSpace]).trimmingCharacters(in: .whitespacesAndNewlines) + "..."
		}
		return prefix + "..."
	}
}
