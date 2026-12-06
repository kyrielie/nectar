//
//  AmbrosiaSQLiteTransferFetcherTests.swift
//  AccountTests
//

import XCTest
import ArticlesDatabase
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

	@MainActor
	func testFetchAndImportWalkPropagatesCancellationWithoutRetrying() async throws {
		let dir = FileManager.default.temporaryDirectory.appendingPathComponent("AmbrosiaCancelTest-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: dir) }
		let db = ArticlesDatabase(databaseFilePath: dir.appendingPathComponent("DB.sqlite").path, accountID: "acct-1", retentionStyle: .feedBased)
		let url = try XCTUnwrap(URL(string: "http://127.0.0.1:9/feed/sqlite"))

		let task = Task {
			try await AmbrosiaSQLiteTransferFetcher.fetchAndImportWalk(baseURL: url, feedID: "feed-1", into: db)
		}
		task.cancel()
		do {
			_ = try await task.value
			XCTFail("Expected cancellation error")
		} catch is CancellationError {
			// Expected
		} catch let error as URLError where error.code == .cancelled {
			// Expected
		}
	}
}
