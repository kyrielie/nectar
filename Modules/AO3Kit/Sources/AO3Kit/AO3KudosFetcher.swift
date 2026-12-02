//
//  AO3KudosFetcher.swift
//  Account
//
//  Nectar AO3 direct-reading support, Task 6 ("kudos-on-like").
//
//  The actual networking half of the kudos POST -- AO3KudosRequest (RSParser
//  -- no, Account, pure) builds the request and parses the response; this
//  just sends it. Same ephemeral, cache-free, cookie-jar-free URLSession
//  shape as AO3AuthenticatedFetcher, and for the same reason: this needs
//  full manual control over which Cookie header (if any) goes out, and
//  Downloader.shared's cache is keyed on URL alone, which would be wrong
//  for a POST endpoint anyway.
//

import Foundation
import RSCore
import RSWeb
import os

public enum AO3KudosFetcher {

	// Doesn't go through Downloader.shared (see this file's header comment for
	// why), so this is the only place that request gets logged -- kept in the
	// same "Requesting AO3:" format as AO3KudosManager's CSRF fetch and
	// Downloader's own "Downloader: downloading" lines so every actual
	// outbound request to archiveofourown.org shows up under one greppable
	// pattern in the console, regardless of which code path fired it.
	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Nectar", category: "AO3KudosFetcher")

	/// Uses `URLSession(configuration:delegate:delegateQueue:)`, not the
	/// plain `URLSession(configuration:)` this had before, so
	/// `AO3CredentialRedirectGuard` can block a redirect off an AO3
	/// credential host from resending the hand-attached Cookie header
	/// (D6) -- see that type's own header comment.
	private static let session: URLSession = {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
		configuration.httpShouldSetCookies = false
		configuration.httpCookieAcceptPolicy = .never
		configuration.httpCookieStorage = nil
		if let userAgentHeaders = UserAgent.headers() {
			configuration.httpAdditionalHeaders = userAgentHeaders
		}
		if Platform.isRunningUnitTests || Platform.isUITestingWithSeedDemoData {
			configuration.protocolClasses = [TestingURLProtocol.self]
		}
		return URLSession(configuration: configuration, delegate: AO3CredentialRedirectGuard(), delegateQueue: nil)
	}()

	/// Posts a kudos for `workID` using `csrfToken`, attaching
	/// `cookieHeaderValue` (nil for a guest attempt) -- see
	/// AO3KudosRequest.makeRequest. Throws on a pre-response network
	/// failure; a non-2xx/non-recognized HTTP response is represented in
	/// the returned AO3KudosOutcome instead, not as a thrown error.
	public static func leaveKudos(workID: String, csrfToken: String, cookieHeaderValue: String?) async throws -> AO3KudosOutcome {
		let request = AO3KudosRequest.makeRequest(workID: workID, csrfToken: csrfToken, cookieHeaderValue: cookieHeaderValue)

		// Shares Downloader's per-host cooldown: not sent while one is
		// active, and a 429 here starts one for every other AO3 transport.
		if await AO3RateLimit.resumeDate(for: AO3KudosRequest.url) != nil {
			logger.info("Not requesting AO3: kudos endpoint is rate-limited")
			return .rateLimited
		}

		logger.debug("Requesting AO3: POST \(AO3KudosRequest.url.absoluteString, privacy: .public) for workID=\(workID, privacy: .public) authenticated=\(cookieHeaderValue != nil, privacy: .public)")

		let sessionScope: AO3SessionScope = cookieHeaderValue != nil ? .authenticated : .guest
		let (data, response) = try await AO3RequestCoordinator.shared.execute(
			key: AO3RequestKey(url: AO3KudosRequest.url, method: .post, sessionScope: sessionScope),
			policy: .uncoalescedUnpaced
		) {
			try await session.data(for: request)
		}
		guard let httpResponse = response as? HTTPURLResponse else {
			throw URLError(.badServerResponse)
		}
		if httpResponse.statusCode == HTTPResponseCode.tooManyRequests {
			_ = await AO3RateLimit.record(url: AO3KudosRequest.url, response: httpResponse)
		}
		return AO3KudosRequest.outcome(statusCode: httpResponse.statusCode, data: data)
	}
}
