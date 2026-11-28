//
//  AmbrosiaSQLiteTransferFetcherTests.swift
//  AccountTests
//

import XCTest
@testable import Account

final class AmbrosiaSQLiteTransferFetcherTests: XCTestCase {

	func testPage1AppendsWireVersionAndOmitsPageParam() throws {
		let baseURL = try XCTUnwrap(URL(string: "http://localhost:8080/feed/sqlite"))
		let result = AmbrosiaSQLiteTransferFetcher.url(for: baseURL, page: 1)
		let components = try XCTUnwrap(URLComponents(url: result, resolvingAgainstBaseURL: false))
		let queryItems = components.queryItems ?? []

		XCTAssertEqual(queryItems.first(where: { $0.name == "wire_version" })?.value, "2")
		XCTAssertNil(queryItems.first(where: { $0.name == "page" }))
	}

	func testPageGreaterThan1IncludesPageAndReplacesExistingQueryParams() throws {
		let baseURL = try XCTUnwrap(URL(string: "http://localhost:8080/feed/sqlite?token=abc&wire_version=1&page=99"))
		let result = AmbrosiaSQLiteTransferFetcher.url(for: baseURL, page: 3)
		let components = try XCTUnwrap(URLComponents(url: result, resolvingAgainstBaseURL: false))
		let queryItems = components.queryItems ?? []

		XCTAssertEqual(queryItems.first(where: { $0.name == "token" })?.value, "abc")
		XCTAssertEqual(queryItems.filter { $0.name == "wire_version" }.map(\.value), ["2"])
		XCTAssertEqual(queryItems.filter { $0.name == "page" }.map(\.value), ["3"])
	}
}
