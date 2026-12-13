//
//  WidgetDeepLinkRouterTests.swift
//  Nectar-iOSTests
//

import XCTest
@testable import Nectar

@MainActor
final class WidgetDeepLinkRouterTests: XCTestCase {

	func testParsesArticleRouteWithOptionalAnnotation() throws {
		let simple = try XCTUnwrap(URL(string: "nectar://article/abc123"))
		XCTAssertEqual(WidgetDeepLinkRouter.parse(simple), .article(articleID: "abc123", annotationID: nil))

		let annotated = try XCTUnwrap(URL(string: "nectar://article/abc123?annotation=ann-42"))
		XCTAssertEqual(WidgetDeepLinkRouter.parse(annotated), .article(articleID: "abc123", annotationID: "ann-42"))
	}

	func testParsesStatsSearchAndRandomTBRRoutes() throws {
		let stats = try XCTUnwrap(URL(string: "nectar://stats"))
		XCTAssertEqual(WidgetDeepLinkRouter.parse(stats), .stats)

		let search = try XCTUnwrap(URL(string: "nectar://search?tag=Slow%20Burn"))
		XCTAssertEqual(WidgetDeepLinkRouter.parse(search), .search(tag: "Slow Burn"))

		let randomTBR = try XCTUnwrap(URL(string: "nectar://random-tbr"))
		XCTAssertEqual(WidgetDeepLinkRouter.parse(randomTBR), .randomTBR)
	}

	func testRejectsUnrelatedSchemesAndUnknownHosts() throws {
		let https = try XCTUnwrap(URL(string: "https://archiveofourown.org/works/123"))
		XCTAssertNil(WidgetDeepLinkRouter.parse(https))

		let unknown = try XCTUnwrap(URL(string: "nectar://unknown/path"))
		XCTAssertNil(WidgetDeepLinkRouter.parse(unknown))

		let emptyArticle = try XCTUnwrap(URL(string: "nectar://article"))
		XCTAssertNil(WidgetDeepLinkRouter.parse(emptyArticle))
	}

	func testNormalizesBlankQueryParametersToNil() throws {
		let blankTag = try XCTUnwrap(URL(string: "nectar://search?tag=%20%20"))
		XCTAssertEqual(WidgetDeepLinkRouter.parse(blankTag), .search(tag: nil))

		let bareSearch = try XCTUnwrap(URL(string: "nectar://search"))
		XCTAssertEqual(WidgetDeepLinkRouter.parse(bareSearch), .search(tag: nil))

		let blankAnnotation = try XCTUnwrap(URL(string: "nectar://article/abc123?annotation=%20"))
		XCTAssertEqual(WidgetDeepLinkRouter.parse(blankAnnotation), .article(articleID: "abc123", annotationID: nil))

		let paddedTag = try XCTUnwrap(URL(string: "nectar://search?tag=%20Found%20Family%20"))
		XCTAssertEqual(WidgetDeepLinkRouter.parse(paddedTag), .search(tag: "Found Family"))
	}
}
