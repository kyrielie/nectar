//
//  DownloaderCacheSecurityTests.swift
//  RSWebTests
//

import XCTest
@testable import RSWeb

@MainActor final class DownloaderCacheSecurityTests: XCTestCase {

	func testPlainGetRequestIsCacheable() {
		let request = URLRequest(url: URL(string: "https://example.test/page")!)
		XCTAssertTrue(Downloader.isCacheableRequest(request))
	}

	func testPostRequestIsNotCacheable() {
		var request = URLRequest(url: URL(string: "https://example.test/page")!)
		request.httpMethod = HTTPMethod.post
		XCTAssertFalse(Downloader.isCacheableRequest(request))
	}

	func testCookieHeaderDisablesCachingCaseInsensitively() {
		for headerName in ["Cookie", "cookie", "COOKIE"] {
			var request = URLRequest(url: URL(string: "https://example.test/search")!)
			request.setValue("cf_clearance=abc123", forHTTPHeaderField: headerName)
			XCTAssertFalse(Downloader.isCacheableRequest(request), "Expected \(headerName) to bypass cache")
		}
	}

	func testAuthorizationHeaderDisablesCachingCaseInsensitively() {
		for headerName in ["Authorization", "authorization", "AUTHORIZATION"] {
			var request = URLRequest(url: URL(string: "https://example.test/feed")!)
			request.setValue("Bearer secret", forHTTPHeaderField: headerName)
			XCTAssertFalse(Downloader.isCacheableRequest(request), "Expected \(headerName) to bypass cache")
		}
	}
}
