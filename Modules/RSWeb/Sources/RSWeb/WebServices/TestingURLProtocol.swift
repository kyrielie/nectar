//
//  TestingURLProtocol.swift
//  RSWeb
//
//  Created by Brent Simmons on 6/16/26.
//

import Foundation
import os

public final class TestingURLProtocol: URLProtocol {

	/// A canned response for a request whose URL contains a given substring.
	public struct Response: Sendable {
		public var statusCode: Int
		public var data: Data?
		public var headers: [String: String]

		public init(statusCode: Int = 200, data: Data? = nil, headers: [String: String] = [:]) {
			self.statusCode = statusCode
			self.data = data
			self.headers = headers
		}
	}

	private struct State: Sendable {
		var responses = [String: Response]()
		var requestHandler: (@Sendable (URLRequest) -> Response?)?
		var requestedURLs = [URL]()
	}

	private static let state = OSAllocatedUnfairLock(initialState: State())

	/// Maps a URL substring to the response to return for matching requests.
	/// Populated by tests; consulted per request, so it may change between requests.
	public static var responses: [String: Response] {
		get { state.withLock { $0.responses } }
		set { state.withLock { $0.responses = newValue } }
	}

	/// Optional per-request handler consulted before `responses`.
	public static var requestHandler: (@Sendable (URLRequest) -> Response?)? {
		get { state.withLock { $0.requestHandler } }
		set { state.withLock { $0.requestHandler = newValue } }
	}

	/// URLs actually requested through this protocol. Useful for tests that
	/// need to distinguish "no network request" from a cached response.
	public static var requestedURLs: [URL] {
		get { state.withLock { $0.requestedURLs } }
		set { state.withLock { $0.requestedURLs = newValue } }
	}

	/// Clears all registered responses. Call between tests.
	public static func reset() {
		state.withLock {
			$0.responses = [:]
			$0.requestHandler = nil
			$0.requestedURLs = []
		}
	}

	public override static func canInit(with request: URLRequest) -> Bool {
		true
	}

	public override static func canonicalRequest(for request: URLRequest) -> URLRequest {
		request
	}

	public override func startLoading() {

		guard let url = request.url else {
			client?.urlProtocol(self, didFailWithError: URLError(.badURL))
			return
		}
		let urlString = url.absoluteString
		let (handler, responsesSnapshot) = Self.state.withLock { state -> ((@Sendable (URLRequest) -> Response?)?, [String: Response]) in
			state.requestedURLs.append(url)
			return (state.requestHandler, state.responses)
		}
		let match = handler?(request) ?? responsesSnapshot
			.filter { urlString.contains($0.key) }
			.max { $0.key.count < $1.key.count }?
			.value

		let httpResponse = HTTPURLResponse(url: url, statusCode: match?.statusCode ?? 200, httpVersion: "HTTP/1.1", headerFields: match?.headers)!
		client?.urlProtocol(self, didReceive: httpResponse, cacheStoragePolicy: .notAllowed)

		if let data = match?.data {
			client?.urlProtocol(self, didLoad: data)
		}

		client?.urlProtocolDidFinishLoading(self)
	}

	public override func stopLoading() {
	}
}
