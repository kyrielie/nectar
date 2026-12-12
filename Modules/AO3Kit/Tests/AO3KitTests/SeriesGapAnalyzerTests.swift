//
//  SeriesGapAnalyzerTests.swift
//  AO3KitTests
//

import XCTest
import Articles
@testable import AO3Kit

final class SeriesGapAnalyzerTests: XCTestCase {

	private func makeArticle(
		id: String,
		title: String,
		workID: String,
		wordCount: Int = 5_000,
		series: [ArticleSeriesEntry]
	) -> Article {
		let status = ArticleStatus(articleID: id, read: false, starred: false, dateArrived: Date(timeIntervalSince1970: 0))
		return Article(
			accountID: "acc",
			articleID: id,
			feedID: "feed",
			uniqueID: id,
			title: title,
			contentHTML: nil,
			contentText: nil,
			markdown: nil,
			url: "https://archiveofourown.org/works/\(workID)",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: nil,
			dateModified: nil,
			authors: nil,
			wordCount: wordCount,
			series: series,
			status: status
		)
	}

	func testDetectsPrefixAndInfixGapsAndExcludesHiddenParts() {
		let part2 = makeArticle(
			id: "a2",
			title: "Second Part",
			workID: "2002",
			series: [ArticleSeriesEntry(name: "Starlight Saga", index: 2, ao3ID: "9876")]
		)
		let part5 = makeArticle(
			id: "a5",
			title: "Fifth Part",
			workID: "2005",
			series: [
				ArticleSeriesEntry(name: "Unrelated Series", index: 1, ao3ID: "1111"),
				ArticleSeriesEntry(name: "starlight saga", index: 5, ao3ID: "9876")
			]
		)

		let report = SeriesGapAnalyzer.analyze(
			seriesName: "Starlight Saga",
			articles: [part2, part5],
			hiddenIndices: [3]
		)

		XCTAssertEqual(report.ao3SeriesID, "9876")
		XCTAssertEqual(report.presentIndices, [2, 5])
		XCTAssertEqual(report.hiddenIndices, [3])
		XCTAssertEqual(report.missingIndices, [1, 4])
		XCTAssertEqual(report.totalKnownParts, 5)
		XCTAssertEqual(report.coverageFraction, 0.4, accuracy: 0.0001)
		XCTAssertEqual(report.coveragePercentageString, "40%")
		XCTAssertEqual(report.items.count, 5)
		XCTAssertEqual(report.items[1].workID, "2002")
		XCTAssertTrue(report.items[2].isHidden)
		XCTAssertEqual(report.targetDownloadURLs, [URL(string: "https://archiveofourown.org/series/9876")].compactMap { $0 })
	}

	func testEmptySeriesProducesEmptyReport() {
		let report = SeriesGapAnalyzer.analyze(seriesName: "Missing Series", articles: [])
		XCTAssertEqual(report.totalKnownParts, 0)
		XCTAssertTrue(report.presentIndices.isEmpty)
		XCTAssertTrue(report.missingIndices.isEmpty)
		XCTAssertTrue(report.items.isEmpty)
		XCTAssertEqual(report.coverageFraction, 0.0)
	}
}
