//
//  SeriesGapAnalyzer.swift
//  AO3Kit
//

import Foundation
import Articles

/// Item in a series gap report representing a present, hidden, or missing part.
public struct SeriesGapItem: Identifiable, Sendable, Equatable {

	public var id: Int { partIndex }
	public let partIndex: Int
	public let isPresent: Bool
	public let isHidden: Bool
	public let title: String
	public let wordCount: Int?
	public let workID: String?
	public let url: URL?
	public let articleID: String?

	public init(
		partIndex: Int,
		isPresent: Bool,
		isHidden: Bool = false,
		title: String,
		wordCount: Int?,
		workID: String?,
		url: URL?,
		articleID: String? = nil
	) {
		self.partIndex = partIndex
		self.isPresent = isPresent
		self.isHidden = isHidden
		self.title = title
		self.wordCount = wordCount
		self.workID = workID
		self.url = url
		self.articleID = articleID
	}
}

/// Report on present, hidden, and missing sequential works in an AO3 series.
public struct SeriesGapReport: Sendable, Equatable {

	public let seriesKey: String
	public let seriesName: String
	public let ao3SeriesID: String?
	public let authors: [String]
	public let presentIndices: [Int]
	public let missingIndices: [Int]
	public let hiddenIndices: [Int]
	public let totalKnownParts: Int
	public let items: [SeriesGapItem]

	public init(
		seriesKey: String,
		seriesName: String,
		ao3SeriesID: String?,
		authors: [String],
		presentIndices: [Int],
		missingIndices: [Int],
		hiddenIndices: [Int] = [],
		totalKnownParts: Int,
		items: [SeriesGapItem]
	) {
		self.seriesKey = seriesKey
		self.seriesName = seriesName
		self.ao3SeriesID = ao3SeriesID
		self.authors = authors
		self.presentIndices = presentIndices
		self.missingIndices = missingIndices
		self.hiddenIndices = hiddenIndices
		self.totalKnownParts = totalKnownParts
		self.items = items
	}

	/// Direct URLs for missing works or the canonical AO3 series page when only the series ID is known.
	public var targetDownloadURLs: [URL] {
		var urls: [URL] = []
		var seen: Set<URL> = []
		for item in items where !item.isPresent && !item.isHidden {
			if let url = item.url, seen.insert(url).inserted {
				urls.append(url)
			}
		}
		if urls.isEmpty, let ao3SeriesID, let seriesURL = AO3Link.seriesURL(id: ao3SeriesID) {
			urls.append(seriesURL)
		}
		return urls
	}

	/// Progress fraction of local library coverage (`0.0` to `1.0`).
	public var coverageFraction: Double {
		guard totalKnownParts > 0 else { return 0.0 }
		return Double(presentIndices.count) / Double(totalKnownParts)
	}

	/// Percentage string of library coverage (e.g. `"40%"`).
	public var coveragePercentageString: String {
		"\(Int(coverageFraction * 100))%"
	}
}

/// Analyzes AO3 series memberships on Nectar `Article` records to detect
/// missing prefix and infix parts.
public enum SeriesGapAnalyzer {

	/// Generates a `SeriesGapReport` for `seriesName` from the provided `articles`.
	///
	/// Articles may belong to multiple series; only `ArticleSeriesEntry` values
	/// whose `name` matches `seriesName` (case-insensitively) are counted.
	public static func analyze(
		seriesName: String,
		articles: [Article],
		hiddenIndices: Set<Int> = []
	) -> SeriesGapReport {
		var articlesByPart: [Int: Article] = [:]
		var ao3SeriesID: String?
		var authorSet: Set<String> = []

		for article in articles {
			guard let entries = article.series else { continue }
			for entry in entries where entry.name.caseInsensitiveCompare(seriesName) == .orderedSame {
				if entry.index > 0, articlesByPart[entry.index] == nil {
					articlesByPart[entry.index] = article
				}
				if ao3SeriesID == nil, let id = entry.ao3ID, !id.isEmpty {
					ao3SeriesID = id
				}
				if let authors = article.authors {
					for author in authors {
						if let name = author.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
							authorSet.insert(name)
						}
					}
				}
			}
		}

		let presentSet = Set(articlesByPart.keys.filter { $0 > 0 })
		let validHiddenSet = Set(hiddenIndices.filter { $0 > 0 && !presentSet.contains($0) })
		let presentIndices = presentSet.sorted()
		let sortedHiddenIndices = validHiddenSet.sorted()
		let maxPresentOrHidden = max(presentIndices.last ?? 0, sortedHiddenIndices.last ?? 0)
		let rawMax = max(maxPresentOrHidden, 1)
		let maxIndex = min(rawMax, presentSet.count + validHiddenSet.count + 500)

		var missingIndices: [Int] = []
		if !presentSet.isEmpty || !validHiddenSet.isEmpty {
			for idx in 1...maxIndex where !presentSet.contains(idx) && !validHiddenSet.contains(idx) {
				missingIndices.append(idx)
			}
		}

		let totalParts = (presentSet.isEmpty && validHiddenSet.isEmpty) ? 0 : max(maxIndex, missingIndices.last ?? 0)
		var items: [SeriesGapItem] = []

		if totalParts > 0 {
			for part in 1...totalParts {
				if let article = articlesByPart[part] {
					let permalink = article.rawLink ?? article.rawExternalLink
					let workID = AO3Link.workID(fromPermalink: permalink)
					let workURL = workID.flatMap { AO3Link.workURL(id: $0) }
						?? permalink.flatMap { URL(string: $0) }
					let title = (article.title?.isEmpty == false) ? (article.title ?? "Part \(part)") : "Part \(part)"
					items.append(SeriesGapItem(
						partIndex: part,
						isPresent: true,
						title: title,
						wordCount: article.wordCount,
						workID: workID,
						url: workURL,
						articleID: article.articleID
					))
				} else if validHiddenSet.contains(part) {
					items.append(SeriesGapItem(
						partIndex: part,
						isPresent: false,
						isHidden: true,
						title: "Part \(part) (Hidden)",
						wordCount: nil,
						workID: nil,
						url: nil
					))
				} else {
					let seriesURL = ao3SeriesID.flatMap { AO3Link.seriesURL(id: $0) }
					items.append(SeriesGapItem(
						partIndex: part,
						isPresent: false,
						title: "Part \(part) (Missing)",
						wordCount: nil,
						workID: nil,
						url: seriesURL
					))
				}
			}
		}

		return SeriesGapReport(
			seriesKey: seriesName.lowercased(),
			seriesName: seriesName,
			ao3SeriesID: ao3SeriesID,
			authors: authorSet.sorted(),
			presentIndices: presentIndices,
			missingIndices: missingIndices,
			hiddenIndices: sortedHiddenIndices,
			totalKnownParts: totalParts,
			items: items
		)
	}
}
