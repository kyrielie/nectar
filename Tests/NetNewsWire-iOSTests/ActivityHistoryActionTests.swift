//
//  ActivityHistoryActionTests.swift
//  Nectar-iOSTests
//

import XCTest
import ArticlesDatabase
@testable import Nectar

@MainActor
final class ActivityHistoryActionTests: XCTestCase {

	func testResolvesAnnotationRowToAnnotationAction() {
		let event = ActivityEvent(
			kind: .annotation,
			workID: "work-1",
			payload: .annotation(
				annotationID: "ann-42",
				action: "created",
				excerpt: "A memorable line",
				hasNote: false,
				title: "Sample Work"
			)
		)
		XCTAssertEqual(
			ActivityHistoryRowAction.resolve(for: event),
			.openAnnotation(workID: "work-1", annotationID: "ann-42")
		)
	}

	func testAnnotationRowWithEmptyAnnotationIDFallsBackToOpenWork() {
		let event = ActivityEvent(
			kind: .annotation,
			workID: "work-1",
			payload: .annotation(
				annotationID: "",
				action: "created",
				excerpt: nil,
				hasNote: false,
				title: "Sample Work"
			)
		)
		XCTAssertEqual(ActivityHistoryRowAction.resolve(for: event), .openWork(workID: "work-1"))
	}

	func testResolvesSearchRowAndIgnoresBlankQueries() {
		let searchEvent = ActivityEvent(
			kind: .search,
			payload: .search(query: "  Slow Burn  ", filterSummary: "All Works", resultCount: 12)
		)
		XCTAssertEqual(
			ActivityHistoryRowAction.resolve(for: searchEvent),
			.runSearch(query: "Slow Burn", filterSummary: "All Works")
		)

		let blankSearch = ActivityEvent(
			kind: .search,
			payload: .search(query: "   ", filterSummary: "All Works", resultCount: 0)
		)
		XCTAssertNil(ActivityHistoryRowAction.resolve(for: blankSearch))
	}

	func testResolvesImportRowsOnlyWhenWorkIDPresent() {
		let singleWorkImport = ActivityEvent(
			kind: .import,
			workID: "work-99",
			bookKey: "ao3-work:99",
			payload: .import(source: "ao3_link", title: "Imported Work", author: "Reading List")
		)
		XCTAssertEqual(ActivityHistoryRowAction.resolve(for: singleWorkImport), .openWork(workID: "work-99"))

		let batchImport = ActivityEvent(
			kind: .import,
			workID: nil,
			payload: .import(source: "Smart Add", title: "Reading List", author: nil)
		)
		XCTAssertNil(ActivityHistoryRowAction.resolve(for: batchImport))
	}

	func testMapsFilterSummaryToSearchScope() {
		XCTAssertEqual(ActivityHistoryRowAction.searchScope(for: "Current Shelf"), .timeline)
		XCTAssertEqual(ActivityHistoryRowAction.searchScope(for: "All Works"), .global)
		XCTAssertEqual(ActivityHistoryRowAction.searchScope(for: nil), .global)
	}
}
