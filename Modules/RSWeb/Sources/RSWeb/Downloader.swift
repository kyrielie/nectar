//
//  Downloader.swift
//  RSWeb
//
//  Created by Brent Simmons on 8/27/16.
//  Copyright © 2016 Ranchero Software, LLC. All rights reserved.
//

import Foundation
import os
import RSCore

public typealias DownloadCallback = @MainActor (DownloadResponse, Error?) -> Swift.Void

/// Simple downloader, for a one-shot download like an image
/// or a web page. For a download-feeds session, see DownloadSession.
/// Caches response for a short time for GET requests. May return cached response.
@MainActor public final class Downloader {
	fileprivate struct RequestCoalesceKey: Hashable {
		let url: URL
		let method: String
		let headers: [String: String]

		init(_ request: URLRequest, url: URL) {
			self.url = url
			self.method = request.httpMethod ?? HTTPMethod.get
			self.headers = request.allHTTPHeaderFields ?? [:]
		}
	}

	private struct CallbackEntry {
		let id: UUID
		let callback: DownloadCallback
		let fromCache: Bool
	}

	private final class AsyncDownloadGate: Sendable {
		private struct State: @unchecked Sendable {
			var continuation: CheckedContinuation<DownloadResponse, Error>?
		}

		private let lock = OSAllocatedUnfairLock(initialState: State())

		func set(_ continuation: CheckedContinuation<DownloadResponse, Error>) {
			lock.withLock { $0.continuation = continuation }
		}

		func take() -> CheckedContinuation<DownloadResponse, Error>? {
			lock.withLock {
				let cont = $0.continuation
				$0.continuation = nil
				return cont
			}
		}
	}

	public static let shared = Downloader()
	private let urlSession: URLSession
	private var callbacks = [RequestCoalesceKey: [CallbackEntry]]()
	private var activeTasks = [RequestCoalesceKey: URLSessionDataTask]()
	private let cache = DownloadCache.shared

	// 429 Too Many Requests responses, per host. Mirrors DownloadSession's
	// retryAfterMessages -- that handling previously existed only in
	// DownloadSession (used for feed-refresh sessions), not here, so a
	// one-shot caller like AO3ChapterFetcher had no awareness of a 429 or
	// Cloudflare-style rate limit at all: every non-2xx response, 429
	// included, just failed the caller's own statusIsOK check with no
	// distinct handling, and nothing paused further requests to that host.
	private var retryAfterMessages = [String: HTTPResponse429]()

	// Default for hosts that don't send a Retry-After value. Matches
	// DownloadSession.defaultRetryAfter. Marked nonisolated (rather than
	// implicitly @MainActor via the enclosing class) because it's read
	// from createHTTPResponse429 below, which itself is nonisolated --
	// called from the URLSession dataTask completion handler, off the
	// main actor. Safe: an immutable TimeInterval needs no isolation.
	nonisolated private static let defaultRetryAfter: TimeInterval = 10 * 60
	nonisolated private static let minimumRetryAfter: TimeInterval = 1
	nonisolated private static let maximumRetryAfter: TimeInterval = 60 * 60

	nonisolated private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.kyrielie.nectar", category: "Downloader")

	private init() {
		let sessionConfiguration = URLSessionConfiguration.ephemeral
		sessionConfiguration.requestCachePolicy = .reloadIgnoringLocalCacheData
		sessionConfiguration.httpShouldSetCookies = false
		sessionConfiguration.httpCookieAcceptPolicy = .never
		sessionConfiguration.httpMaximumConnectionsPerHost = 1
		sessionConfiguration.httpCookieStorage = nil

		if let userAgentHeaders = UserAgent.headers() {
			sessionConfiguration.httpAdditionalHeaders = userAgentHeaders
		}

		// Mirrors URLSession.webservice's own unit-test seam (RSWeb's
		// URLSession+Webservice.swift) -- without this, Downloader.shared
		// (used by AO3SeriesNavigator.openSeriesWork and
		// AO3ChapterFetcher, among others) has no way to be exercised in
		// tests except against the real archiveofourown.org, since it
		// builds its own URLSession here rather than using .webservice.
		if Platform.isRunningUnitTests || Platform.isUITestingWithSeedDemoData {
			sessionConfiguration.protocolClasses = [TestingURLProtocol.self]
		}

		urlSession = URLSession(configuration: sessionConfiguration)
	}

	deinit {
		urlSession.invalidateAndCancel()
	}

	/// The date at which requests to `host` may resume, or nil when no
	/// cooldown is active. An expired cooldown is purged here (and
	/// announced with `.hostRateLimitDidChange`) so callers never see a
	/// date in the past. `host` is lowercased before lookup.
	public func cooldownResumeDate(forHost host: String) -> Date? {
		let key = host.lowercased(with: localeForLowercasing)
		guard let message = retryAfterMessages[key] else {
			return nil
		}
		if Date() >= message.resumeDate {
			retryAfterMessages[key] = nil
			postRateLimitDidChange(host: key, resumeDate: nil)
			return nil
		}
		return message.resumeDate
	}

	/// Ends any cooldown for `host` immediately and announces the change.
	/// Exists so a test that provokes a 429 can restore the shared
	/// Downloader to its starting state; nothing in the app calls it.
	public func clearCooldown(forHost host: String) {
		let key = host.lowercased(with: localeForLowercasing)
		guard retryAfterMessages[key] != nil else {
			return
		}
		retryAfterMessages[key] = nil
		postRateLimitDidChange(host: key, resumeDate: nil)
	}

	/// Records a rate limit for `url`'s host from a response that did not
	/// come through `download`, such as a 429 seen by an AO3 transport
	/// with its own URLSession. Parses Retry-After the same way
	/// `download` does (seconds or an HTTP date, clamped, 10 minutes when
	/// absent). The caller is asserting that the response was a 429;
	/// this does not check the status code.
	public func recordRateLimit(url: URL, response: HTTPURLResponse?) {
		let headerValue = response?.value(forHTTPHeaderField: HTTPResponseHeader.retryAfter)
		guard let response429 = HTTPResponse429(url: url, retryAfter: Self.clampedRetryAfter(headerValue: headerValue)) else {
			return
		}
		store(response429)
	}

	private func store(_ response429: HTTPResponse429) {
		if let existing = retryAfterMessages[response429.host], existing.resumeDate >= response429.resumeDate {
			Self.logger.info("Downloader: keeping longer 429 cooldown for \(response429.host) until \(existing.resumeDate) (ignoring \(response429.resumeDate))")
			return
		}
		Self.logger.info("Downloader: recording 429 for \(response429.host), retrying no earlier than \(response429.resumeDate)")
		retryAfterMessages[response429.host] = response429
		postRateLimitDidChange(host: response429.host, resumeDate: response429.resumeDate)
	}

	private func postRateLimitDidChange(host: String, resumeDate: Date?) {
		var userInfo: [AnyHashable: Any] = [HostRateLimitUserInfoKey.host: host]
		if let resumeDate {
			userInfo[HostRateLimitUserInfoKey.resumeDate] = resumeDate
		}
		NotificationCenter.default.post(name: .hostRateLimitDidChange, object: self, userInfo: userInfo)
	}

	public func download(_ url: URL, shouldCache: (@Sendable (Data?, URLResponse?) -> Bool)? = nil) async throws -> DownloadResponse {
		try await download(URLRequest(url: url), shouldCache: shouldCache)
	}

	public func download(_ urlRequest: URLRequest, shouldCache: (@Sendable (Data?, URLResponse?) -> Bool)? = nil) async throws -> DownloadResponse {
		try Task.checkCancellation()
		let key = urlRequest.url.map { RequestCoalesceKey(urlRequest, url: $0) }
		let callbackID = UUID()
		let gate = AsyncDownloadGate()

		return try await withTaskCancellationHandler {
			try await withCheckedThrowingContinuation { continuation in
				gate.set(continuation)
				if Task.isCancelled {
					if let cont = gate.take() {
						cont.resume(throwing: CancellationError())
					}
					return
				}
				download(urlRequest, shouldCache: shouldCache, callbackID: callbackID) { downloadResponse, error in
					guard let cont = gate.take() else { return }
					if let error {
						cont.resume(throwing: error)
					} else {
						cont.resume(returning: downloadResponse)
					}
				}
			}
		} onCancel: {
			if let cont = gate.take() {
				cont.resume(throwing: CancellationError())
			}
			guard let key else { return }
			Task { @MainActor [weak self] in
				self?.cancelCallback(forKey: key, callbackID: callbackID)
			}
		}
	}

	public func download(_ url: URL, shouldCache: (@Sendable (Data?, URLResponse?) -> Bool)? = nil, _ callback: @escaping DownloadCallback) {
		assert(Thread.isMainThread)
		download(URLRequest(url: url), shouldCache: shouldCache, callback)
	}

	public func download(_ urlRequest: URLRequest, shouldCache: (@Sendable (Data?, URLResponse?) -> Bool)? = nil, _ callback: @escaping DownloadCallback) {
		download(urlRequest, shouldCache: shouldCache, callbackID: UUID(), callback)
	}

	private func download(_ urlRequest: URLRequest, shouldCache: (@Sendable (Data?, URLResponse?) -> Bool)? = nil, callbackID: UUID, _ callback: @escaping DownloadCallback) {
		assert(Thread.isMainThread)

		guard let url = urlRequest.url else {
			Self.logger.fault("Downloader: skipping download for URLRequest without a URL")
			callback(DownloadResponse(data: nil, response: nil, returnedFromCache: false), URLError(.badURL))
			return
		}

		guard url.isHTTPOrHTTPSURL() else {
			Self.logger.debug("Downloader: skipping download for non-http/https URL: \(url)")
			callback(DownloadResponse(data: nil, response: nil, returnedFromCache: false), nil)
			return
		}

		if let host = url.host()?.lowercased(with: localeForLowercasing), let resumeDate = cooldownResumeDate(forHost: host) {
			Self.logger.info("Downloader: skipping \(url) — rate-limited by \(host) until \(resumeDate)")
			let syntheticResponse = HTTPURLResponse(url: url, statusCode: HTTPResponseCode.tooManyRequests, httpVersion: nil, headerFields: nil)
			callback(DownloadResponse(data: nil, response: syntheticResponse, returnedFromCache: false), nil)
			return
		}

		let isCacheableRequest = Self.isCacheableRequest(urlRequest)

		// Return cached record if available.
		if isCacheableRequest {
			if let cachedRecord = cache[url.absoluteString] {
				Self.logger.debug("Downloader: returning cached record for \(url)")
				callback(DownloadResponse(data: cachedRecord.data, response: cachedRecord.response, returnedFromCache: true), nil)
				return
			}
		}

		let key = RequestCoalesceKey(urlRequest, url: url)

		// Add callback. If there is already a download in progress for this key, return early.
		if callbacks[key] == nil {
			Self.logger.debug("Downloader: downloading \(url)")
			callbacks[key] = [CallbackEntry(id: callbackID, callback: callback, fromCache: false)]
		} else {
			Self.logger.debug("Downloader: download in progress for \(url) -- adding callback")
			callbacks[key]?.append(CallbackEntry(id: callbackID, callback: callback, fromCache: true))
			return
		}

		var urlRequestToUse = urlRequest
		urlRequestToUse.addSpecialCaseUserAgentIfNeeded()

		let task = urlSession.dataTask(with: urlRequestToUse) { (data, response, error) in
			if isCacheableRequest, error == nil, response?.statusIsOK == true, shouldCache?(data, response) ?? true {
				Self.logger.debug("Downloader: caching response for \(url)")
				self.cache.add(url.absoluteString, data: data, response: response)
			}

			let response429 = Self.createHTTPResponse429(url: response?.url ?? url, response: response)

			Task { @MainActor in
				if let response429 {
					self.store(response429)
				}
				self.activeTasks[key] = nil
				self.callAndReleaseCallbacks(key, data, response, error)
			}
		}
		activeTasks[key] = task
		task.resume()
	}
}

extension Downloader {

	/// Only cache plain GET requests without credential-bearing headers.
	/// Requests carrying `Cookie` or `Authorization` (case-insensitive) bypass
	/// the bare-URL cache so authenticated/clearance responses cannot leak to
	/// guest callers or return stale guest entries.
	nonisolated public static func isCacheableRequest(_ urlRequest: URLRequest) -> Bool {
		guard urlRequest.httpMethod == HTTPMethod.get else {
			return false
		}
		if let headers = urlRequest.allHTTPHeaderFields {
			for key in headers.keys {
				if key.caseInsensitiveCompare("Cookie") == .orderedSame
					|| key.caseInsensitiveCompare("Authorization") == .orderedSame {
					return false
				}
			}
		}
		return true
	}

	// Not actor-isolated -- called from the dataTask completion handler,
	// which doesn't run on the main actor. Reads only its arguments, so
	// this is safe to compute off-actor before hopping back to update
	// retryAfterMessages.
	nonisolated static func createHTTPResponse429(url: URL, response: URLResponse?) -> HTTPResponse429? {
		guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == HTTPResponseCode.tooManyRequests else {
			return nil
		}

		let retryAfterValue = httpResponse.value(forHTTPHeaderField: HTTPResponseHeader.retryAfter)
		return HTTPResponse429(url: url, retryAfter: clampedRetryAfter(headerValue: retryAfterValue))
	}

	/// Retry-After as seconds or an HTTP date, clamped to 1...3600 so a
	/// bogus header cannot lock a host out for hours or days. Falls back
	/// to `defaultRetryAfter` when the header is absent or unparseable.
	nonisolated static func clampedRetryAfter(headerValue: String?) -> TimeInterval {
		guard let headerValue, let parsed = HTTPRetryAfter.seconds(from: headerValue) else {
			return defaultRetryAfter
		}
		return min(max(parsed, minimumRetryAfter), maximumRetryAfter)
	}
}

private extension Downloader {

	func cancelCallback(forKey key: RequestCoalesceKey, callbackID: UUID) {
		assert(Thread.isMainThread)
		guard var entries = callbacks[key] else { return }
		entries.removeAll { $0.id == callbackID }
		if entries.isEmpty {
			callbacks[key] = nil
			let task = activeTasks.removeValue(forKey: key)
			task?.cancel()
		} else {
			callbacks[key] = entries
		}
	}

	func callAndReleaseCallbacks(_ key: RequestCoalesceKey, _ data: Data? = nil, _ response: URLResponse? = nil, _ error: Error? = nil) {
		assert(Thread.isMainThread)

		let callbacksForKey = callbacks.removeValue(forKey: key)
		activeTasks.removeValue(forKey: key)

		guard let callbacksForKey else {
			Self.logger.debug("Downloader: downloaded URL \(key.url) after all callbacks were cancelled")
			return
		}

		let count = callbacksForKey.count
		if count == 1 {
			Self.logger.debug("Downloader: calling 1 callback for URL \(key.url)")
		} else {
			Self.logger.debug("Downloader: calling \(count) callbacks for URL \(key.url)")
		}

		for entry in callbacksForKey {
			let downloadResponse = DownloadResponse(data: data, response: response, returnedFromCache: entry.fromCache)
			entry.callback(downloadResponse, error)
		}
	}
}

public extension Notification.Name {

	/// Posted on the main actor when a host's rate-limit cooldown starts or
	/// is purged after expiring. userInfo carries `HostRateLimitUserInfoKey.host`
	/// (lowercased String) and, while a cooldown is active,
	/// `HostRateLimitUserInfoKey.resumeDate` (Date). The resume date key is
	/// absent when the cooldown was cleared.
	static let hostRateLimitDidChange = Notification.Name("HostRateLimitDidChange")
}

public enum HostRateLimitUserInfoKey {
	public static let host = "host"
	public static let resumeDate = "resumeDate"
}
