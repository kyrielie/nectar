//
//  AO3SeriesListingFetcher.swift
//  AO3Kit
//
//  Pure network + HTML extraction layer for AO3 series listing pages
//  (authenticated-first with anonymous fallback, AO3RequestCoordinator pacing,
//  and Cloudflare interstitial detection).
//

import Foundation
import os

private let ao3SeriesListingFetcherLogger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Nectar", category: "AO3SeriesListingFetcher")

public enum AO3SeriesListingPageOutcome: Sendable {
	case success(entries: [AO3SeriesListingExtractor.WorkListingEntry], hasNextPage: Bool, totalPages: Int?)
	case rateLimited(until: Date?)
	case challenge
	case failure(String)
}

public enum AO3SeriesListingFetcher {

	/// Fetches `/series/<ao3SeriesID>` (or `?page=<page>`) using authenticated-first
	/// with anonymous fallback through `AO3HTMLTransport`.
	public static func fetchListingPage(ao3SeriesID: String, page: Int) async -> AO3ListingPageResult {
		guard let url = AO3Link.seriesURL(id: ao3SeriesID, page: page) else {
			return .failure(.unrecognizedPage)
		}

		switch await AO3HTMLTransport.fetchAuthenticatedIfSignedIn(url: url) {
		case .notSignedIn:
			break
		case .rateLimited(let until):
			return .failure(.rateLimited(until: until))
		case .cancelled(let message):
			return .failure(.network(message))
		case .failed(let message):
			ao3SeriesListingFetcherLogger.info("AO3SeriesListingFetcher: authenticated attempt failed (\(message, privacy: .public)) for \(url.absoluteString, privacy: .public) -- retrying anonymously")
		case .response(let data, let statusCode):
			if statusCode == 403, !data.isEmpty, let html = String(data: data, encoding: .utf8), AO3CloudflareChallenge.isChallengePage(html) {
				ao3SeriesListingFetcherLogger.info("AO3SeriesListingFetcher: authenticated attempt hit an HTTP 403 Cloudflare challenge for \(url.absoluteString, privacy: .public)")
				return .failure(.challenge)
			}
			if (200...299).contains(statusCode), !data.isEmpty, let html = String(data: data, encoding: .utf8) {
				if AO3CloudflareChallenge.isChallengePage(html) {
					ao3SeriesListingFetcherLogger.info("AO3SeriesListingFetcher: authenticated attempt hit a Cloudflare challenge for \(url.absoluteString, privacy: .public)")
					return .failure(.challenge)
				} else {
					return .html(html)
				}
			} else {
				ao3SeriesListingFetcherLogger.info("AO3SeriesListingFetcher: authenticated attempt got HTTP \(statusCode) for \(url.absoluteString, privacy: .public) -- retrying anonymously")
			}
		}

		switch await AO3HTMLTransport.fetchGuest(url: url) {
		case .rateLimited(let until):
			return .failure(.rateLimited(until: until))
		case .networkError(let message):
			return .failure(.network(message))
		case .response(let data, let statusCode):
			if statusCode == 403, let data, !data.isEmpty, let html = String(data: data, encoding: .utf8), AO3CloudflareChallenge.isChallengePage(html) {
				ao3SeriesListingFetcherLogger.info("AO3SeriesListingFetcher: anonymous attempt hit an HTTP 403 Cloudflare challenge for \(url.absoluteString, privacy: .public)")
				return .failure(.challenge)
			}
			guard let data, !data.isEmpty,
			      let statusCode, (200...299).contains(statusCode),
			      let html = String(data: data, encoding: .utf8) else {
				return .failure(.http(statusCode ?? -1))
			}
			guard !AO3CloudflareChallenge.isChallengePage(html) else {
				ao3SeriesListingFetcherLogger.info("AO3SeriesListingFetcher: anonymous attempt hit a Cloudflare challenge for \(url.absoluteString, privacy: .public)")
				return .failure(.challenge)
			}
			return .html(html)
		}
	}

	/// On-demand series-listing fetch for ephemeral series timelines and sequel checks.
	public static func fetchSeriesListingPage(ao3SeriesID: String, page: Int) async -> AO3SeriesListingPageOutcome {
		switch await fetchListingPage(ao3SeriesID: ao3SeriesID, page: page) {
		case .html(let html):
			let parsed = await extractWorkPermalinks(from: html)
			return .success(entries: parsed.permalinks, hasNextPage: parsed.hasNextPage, totalPages: parsed.totalPages)
		case .failure(let failure):
			switch failure {
			case .rateLimited(let until):
				return .rateLimited(until: until)
			case .challenge:
				return .challenge
			default:
				return .failure(failure.localizedMessage)
			}
		}
	}

	/// Fetches page 1 of `/series/<ao3SeriesID>` and parses a lightweight
	/// overview off the main actor.
	public static func fetchSeriesOverview(ao3SeriesID: String) async -> Result<AO3SeriesListingExtractor.SeriesOverview, AO3FetchFailure> {
		switch await fetchListingPage(ao3SeriesID: ao3SeriesID, page: 1) {
		case .failure(let failure):
			return .failure(failure)
		case .html(let html):
			let overview = await extractOverview(from: html)
			guard let overview else {
				return .failure(.unrecognizedPage)
			}
			return .success(overview)
		}
	}

	@concurrent
	private static func extractWorkPermalinks(from html: String) async -> (permalinks: [AO3SeriesListingExtractor.WorkListingEntry], hasNextPage: Bool, totalPages: Int?) {
		AO3SeriesListingExtractor.workPermalinks(fromSeriesListingHTML: html)
	}

	@concurrent
	private static func extractOverview(from html: String) async -> AO3SeriesListingExtractor.SeriesOverview? {
		AO3SeriesListingExtractor.overview(fromSeriesListingHTML: html)
	}
}
