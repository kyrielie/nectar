//
//  AO3HTMLTransport.swift
//  AO3Kit
//
//  Shared AO3 HTML fetch transport centralizing coordinated guest/clearance
//  downloads, interstitial cache-veto, 429 cooldown inspection, and
//  authenticated-first attempts.
//

import Foundation
import RSCore
import RSWeb

public enum AO3HTMLTransport {

	/// Builds an ephemeral, cache-free, cookie-jar-free `URLSession` protected by
	/// `AO3CredentialRedirectGuard` so hand-attached AO3 `Cookie` headers are never
	/// forwarded across non-credential redirects. Routes through `TestingURLProtocol`
	/// under unit tests and seeded UI-test mode.
	public static func makeEphemeralSession(maximumConnectionsPerHost: Int? = nil) -> URLSession {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
		configuration.httpShouldSetCookies = false
		configuration.httpCookieAcceptPolicy = .never
		configuration.httpCookieStorage = nil
		if let maximumConnectionsPerHost {
			configuration.httpMaximumConnectionsPerHost = maximumConnectionsPerHost
		}
		if let userAgentHeaders = UserAgent.headers() {
			configuration.httpAdditionalHeaders = userAgentHeaders
		}
		if Platform.isRunningUnitTests || Platform.isUITestingWithSeedDemoData {
			configuration.protocolClasses = [TestingURLProtocol.self]
		}
		return URLSession(configuration: configuration, delegate: AO3CredentialRedirectGuard(), delegateQueue: nil)
	}

	public enum AuthenticatedAttempt: Sendable {
		case notSignedIn
		case rateLimited(until: Date?)
		case response(data: Data, statusCode: Int)
		case cancelled(String)
		case failed(String)
	}

	public enum GuestResponse: Sendable {
		case response(data: Data?, statusCode: Int?)
		case rateLimited(until: Date?)
		case networkError(String)
	}

	/// Attempts an authenticated fetch when an AO3 session is stored, returning
	/// `.notSignedIn` if signed out or if the session disappeared before send.
	/// Never falls back anonymously on `.rateLimited`.
	public static func fetchAuthenticatedIfSignedIn(url: URL) async -> AuthenticatedAttempt {
		guard AO3SessionStore.isSignedIn else {
			return .notSignedIn
		}
		do {
			switch try await AO3AuthenticatedFetcher.fetch(url) {
			case .noSession:
				return .notSignedIn
			case .rateLimited(let until):
				return .rateLimited(until: until)
			case .response(let data, let response):
				return .response(data: data, statusCode: response.statusCode)
			}
		} catch {
			if isCancellation(error) {
				return .cancelled(error.localizedDescription)
			}
			return .failed(error.localizedDescription)
		}
	}

	/// Executes a coordinated `Downloader.shared.download` through
	/// `AO3RequestCoordinator`, propagating thrown errors (such as `URLError.timedOut`)
	/// for callers with custom retry policies.
	public static func executeCoordinatedDownload(
		url: URL,
		clearanceCookieHeaderValue: String? = nil,
		policy: AO3ExecutionPolicy = .defaultPaced,
		shouldCacheHTML: @escaping @Sendable (String) -> Bool = { !AO3WorkPageClassifier.isInterstitial($0) }
	) async throws -> DownloadResponse {
		var request = URLRequest(url: url)
		if let clearanceCookieHeaderValue {
			request.setValue(clearanceCookieHeaderValue, forHTTPHeaderField: "Cookie")
		}
		let urlRequest = request
		let sessionScope: AO3SessionScope = clearanceCookieHeaderValue != nil ? .clearanceCookie : .guest
		return try await AO3RequestCoordinator.shared.execute(
			key: AO3RequestKey(url: url, method: .get, sessionScope: sessionScope),
			policy: policy
		) {
			try await Downloader.shared.download(urlRequest, shouldCache: { data, _ in
				guard let data, let html = String(data: data, encoding: .utf8) else {
					return true
				}
				return shouldCacheHTML(html)
			})
		}
	}

	/// Coordinated guest download that normalizes HTTP 429 (reading the existing
	/// `Downloader`-recorded cooldown without overwriting it) and network errors.
	public static func fetchGuest(
		url: URL,
		policy: AO3ExecutionPolicy = .defaultPaced,
		shouldCacheHTML: @escaping @Sendable (String) -> Bool = { !AO3WorkPageClassifier.isInterstitial($0) }
	) async -> GuestResponse {
		do {
			let downloadResponse = try await executeCoordinatedDownload(
				url: url,
				policy: policy,
				shouldCacheHTML: shouldCacheHTML
			)
			let statusCode = downloadResponse.response?.forcedStatusCode
			if statusCode == HTTPResponseCode.tooManyRequests {
				let resumeDate = await AO3RateLimit.resumeDate(for: url)
				return .rateLimited(until: resumeDate)
			}
			return .response(data: downloadResponse.data, statusCode: statusCode)
		} catch {
			return .networkError(error.localizedDescription)
		}
	}

	private static func isCancellation(_ error: Error) -> Bool {
		if error is CancellationError {
			return true
		}
		if let urlError = error as? URLError, urlError.code == .cancelled {
			return true
		}
		return false
	}
}
