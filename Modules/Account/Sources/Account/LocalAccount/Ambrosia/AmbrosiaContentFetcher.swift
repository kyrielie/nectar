//
//  AmbrosiaContentFetcher.swift
//  Account
//
//  On-demand and LAN-prefetch book HTML fetcher for Ambrosia v3 feeds
//  (`GET /book/<calibre_id>.html`). Supports ETag / If-None-Match conditional
//  requests, gzip transport, `.ambrosia-book-body` extraction, and anti-ping-pong
//  source guards against AO3 live fetches.
//

import CryptoKit
import Foundation
import os
import Articles
import ArticlesDatabase
import AO3Kit
import RSParser

nonisolated public final class AmbrosiaContentFetcher: Sendable {

	public static let shared = AmbrosiaContentFetcher()

	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Nectar", category: "AmbrosiaContentFetcher")

	public enum ContentSourceResolution: Equatable, Sendable {
		case ambrosia(URL)
		case ao3(workID: String)
		case none
	}

	public enum FetchOutcome: Equatable, Sendable {
		case updated(contentHash: String?)
		case notModified
		case skipped
	}

	public enum FetchError: Error, Equatable, Sendable {
		case invalidURL
		case missingAccount
		case httpStatus(Int)
		case connectionFailed(String)
		case emptyBody

		public var isConnectionFailure: Bool {
			if case .connectionFailed = self {
				return true
			}
			return false
		}
	}

	private let session: URLSession
	private let inFlightArticleIDs = OSAllocatedUnfairLock(initialState: Set<String>())

	private init() {
		let config = URLSessionConfiguration.ephemeral
		config.timeoutIntervalForRequest = 5
		config.timeoutIntervalForResource = 25
		config.waitsForConnectivity = false
		config.httpAdditionalHeaders = ["Accept-Encoding": "gzip"]
		self.session = URLSession(configuration: config)
	}

	/// Resolves the primary content source for `article`. Ambrosia LAN takes
	/// priority when the work carries an `ambrosiaContentURL`; otherwise falls
	/// back to AO3 when an `ao3WorkID` is present.
	public static func resolveSource(for article: Article) -> ContentSourceResolution {
		if let raw = article.ambrosiaContentURL?.trimmingCharacters(in: .whitespacesAndNewlines),
		   !raw.isEmpty,
		   let url = URL(string: raw),
		   let scheme = url.scheme?.lowercased(),
		   scheme == "http" || scheme == "https" {
			return .ambrosia(url)
		}
		if let workID = AO3FetchPolicy.workID(fromBookKey: article.bookKey) {
			return .ao3(workID: workID)
		}
		return .none
	}

	/// Anti-ping-pong guard deciding whether an automatic or explicit fetch from
	/// Ambrosia should run for `article` given its currently active content state.
	public static func shouldFetchFromAmbrosia(
		article: Article,
		activeContentHash: String?,
		activeContentSource: String?,
		forceUpdateCheck: Bool = false
	) -> Bool {
		guard case .ambrosia = resolveSource(for: article) else {
			return false
		}
		if !article.hasContent {
			return true
		}
		if forceUpdateCheck {
			return true
		}
		// Never automatically overwrite an AO3-fetched body with a static
		// Ambrosia EPUB body.
		if activeContentSource == "ao3" {
			return false
		}
		if let expectedHash = article.ambrosiaContentHash, !expectedHash.isEmpty {
			if let activeContentHash, !activeContentHash.isEmpty {
				return expectedHash != activeContentHash
			}
			return true
		}
		return false
	}

	/// Extracts the inner HTML of `<div class="ambrosia-book-body">...</div>`
	/// when present, falling back to `<body>...</body>` or the raw HTML document.
	public static func extractBookBody(from html: String) -> String {
		let marker = "class=\"ambrosia-book-body\""
		if let markerRange = html.range(of: marker, options: .caseInsensitive),
		   let openTagEnd = html.range(of: ">", range: markerRange.upperBound..<html.endIndex) {
			let bodyStart = openTagEnd.upperBound
			// Find the matching closing </div> by tracking nested div tags.
			var depth = 1
			var cursor = bodyStart
			while cursor < html.endIndex {
				let nextOpen = html.range(of: "<div", options: .caseInsensitive, range: cursor..<html.endIndex)
				let nextClose = html.range(of: "</div>", options: .caseInsensitive, range: cursor..<html.endIndex)
				guard let closeRange = nextClose else {
					break
				}
				if let openRange = nextOpen, openRange.lowerBound < closeRange.lowerBound {
					depth += 1
					cursor = openRange.upperBound
				} else {
					depth -= 1
					if depth == 0 {
						return String(html[bodyStart..<closeRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
					}
					cursor = closeRange.upperBound
				}
			}
		}

		if let bodyOpen = html.range(of: "<body[^>]*>", options: [.regularExpression, .caseInsensitive]),
		   let bodyClose = html.range(of: "</body>", options: [.caseInsensitive, .backwards], range: bodyOpen.upperBound..<html.endIndex) {
			return String(html[bodyOpen.upperBound..<bodyClose.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
		}

		return html.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	public func isFetching(articleID: String) -> Bool {
		inFlightArticleIDs.withLock { $0.contains(articleID) }
	}

	public func fetch(for article: Article, forceUpdateCheck: Bool = false) async -> Result<FetchOutcome, FetchError> {
		guard case .ambrosia(let url) = Self.resolveSource(for: article) else {
			return .failure(.invalidURL)
		}
		guard let account = await MainActor.run(body: { AccountManager.shared.existingAccount(accountID: article.accountID) }) else {
			return .failure(.missingAccount)
		}

		let freshness = await account.workRevisions.fetchWorkFreshnessAsync(forArticleID: article.articleID)
		guard Self.shouldFetchFromAmbrosia(
			article: article,
			activeContentHash: freshness?.activeContentHash,
			activeContentSource: freshness?.activeContentSource,
			forceUpdateCheck: forceUpdateCheck
		) else {
			return .success(.skipped)
		}

		let inserted = inFlightArticleIDs.withLock { $0.insert(article.articleID).inserted }
		guard inserted else {
			return .success(.skipped)
		}
		var didPostTerminalNotification = false
		let articleID = article.articleID
		defer {
			inFlightArticleIDs.withLock { _ = $0.remove(articleID) }
			if !didPostTerminalNotification {
				Task { @MainActor in
					NotificationCenter.default.post(
						name: .ao3ChapterFetchDidFail,
						object: nil,
						userInfo: [AO3ChapterFetchUserInfoKey.articleID: articleID]
					)
				}
			}
		}

		await MainActor.run {
			NotificationCenter.default.post(
				name: .ao3ChapterFetchDidStart,
				object: nil,
				userInfo: [AO3ChapterFetchUserInfoKey.articleID: articleID]
			)
		}

		var request = URLRequest(url: url)
		request.httpMethod = "GET"
		request.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
		if freshness?.activeContentSource == "ambrosia",
		   let etag = freshness?.activeContentHash, !etag.isEmpty {
			let quotedETag = etag.hasPrefix("\"") ? etag : "\"\(etag)\""
			request.setValue(quotedETag, forHTTPHeaderField: "If-None-Match")
		}

		let data: Data
		let response: URLResponse
		do {
			(data, response) = try await session.data(for: request)
		} catch let error as NSError {
			Self.logger.notice("AmbrosiaContentFetcher: network error for \(articleID, privacy: .public): \(error.localizedDescription, privacy: .public)")
			didPostTerminalNotification = true
			await postFetchFailure(articleID: articleID, message: error.localizedDescription)
			return .failure(.connectionFailed(error.localizedDescription))
		}

		guard let httpResponse = response as? HTTPURLResponse else {
			didPostTerminalNotification = true
			await postFetchFailure(articleID: articleID, message: "Non-HTTP response")
			return .failure(.connectionFailed("Non-HTTP response"))
		}

		let now = Date()
		if httpResponse.statusCode == 304 {
			await account.workRevisions.recordWorkCheckTimestamps(
				forArticleID: articleID,
				contentCheckedAt: now
			)
			didPostTerminalNotification = true
			await MainActor.run {
				NotificationCenter.default.post(
					name: .ao3ChapterFetchDidComplete,
					object: nil,
					userInfo: [AO3ChapterFetchUserInfoKey.articleID: articleID]
				)
			}
			return .success(.notModified)
		}

		guard httpResponse.statusCode == 200 else {
			Self.logger.notice("AmbrosiaContentFetcher: HTTP \(httpResponse.statusCode, privacy: .public) for \(articleID, privacy: .public)")
			didPostTerminalNotification = true
			await postFetchFailure(articleID: articleID, message: "HTTP \(httpResponse.statusCode)")
			return .failure(.httpStatus(httpResponse.statusCode))
		}

		guard let rawHTML = String(data: data, encoding: .utf8), !rawHTML.isEmpty else {
			didPostTerminalNotification = true
			await postFetchFailure(articleID: articleID, message: "Empty response body")
			return .failure(.emptyBody)
		}

		let extractedBody = Self.extractBookBody(from: rawHTML)
		guard !extractedBody.isEmpty else {
			didPostTerminalNotification = true
			await postFetchFailure(articleID: articleID, message: "Empty book body")
			return .failure(.emptyBody)
		}

		let resolvedHash: String
		if let headerHash = httpResponse.value(forHTTPHeaderField: "X-Ambrosia-Content-Hash")?.trimmingCharacters(in: .whitespacesAndNewlines), !headerHash.isEmpty {
			resolvedHash = headerHash
		} else if let etag = httpResponse.value(forHTTPHeaderField: "ETag")?.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")), !etag.isEmpty {
			resolvedHash = etag
		} else if let existingHash = article.ambrosiaContentHash, !existingHash.isEmpty {
			resolvedHash = existingHash
		} else {
			let digest = SHA256.hash(data: Data(extractedBody.utf8))
			resolvedHash = digest.map { String(format: "%02x", $0) }.joined()
		}

		let contentDidChange = (freshness?.activeContentHash != resolvedHash) || !article.hasContent

		let parsedItem = Self.rebuildParsedItem(from: article, contentHTML: extractedBody, contentHash: resolvedHash)
		_ = await account.updateAsync(feedID: article.feedID, parsedItems: [parsedItem], deleteOlder: false)

		await account.workRevisions.recordWorkCheckTimestamps(
			forArticleID: articleID,
			contentCheckedAt: now,
			contentFetchedAt: now,
			contentChangedAt: contentDidChange ? now : nil,
			activeContentHash: resolvedHash,
			activeContentSource: "ambrosia"
		)

		didPostTerminalNotification = true
		await MainActor.run {
			NotificationCenter.default.post(
				name: .ao3ChapterFetchDidComplete,
				object: nil,
				userInfo: [AO3ChapterFetchUserInfoKey.articleID: articleID]
			)
		}

		return .success(.updated(contentHash: resolvedHash))
	}

	private func postFetchFailure(articleID: String, message: String) async {
		await MainActor.run {
			NotificationCenter.default.post(
				name: .ao3ChapterFetchDidFail,
				object: nil,
				userInfo: [
					AO3ChapterFetchUserInfoKey.articleID: articleID,
					AO3ChapterFetchUserInfoKey.message: message
				]
			)
		}
	}

	private static func rebuildParsedItem(from article: Article, contentHTML: String, contentHash: String?) -> ParsedItem {
		let parsedAuthors: Set<ParsedAuthor>? = article.authors.map { authors in
			Set(authors.map { ParsedAuthor(name: $0.name, url: $0.url, avatarURL: $0.avatarURL, emailAddress: $0.emailAddress) })
		}
		let parsedSeries: [ParsedSeriesEntry]? = article.series?.map {
			ParsedSeriesEntry(name: $0.name, index: $0.index, ao3ID: $0.ao3ID, previousWorkURL: $0.previousWorkURL, nextWorkURL: $0.nextWorkURL)
		}
		let parsedCollections: [ParsedCollectionEntry]? = article.collections?.map {
			ParsedCollectionEntry(name: $0.name, slug: $0.slug)
		}
		let ao3WorkID = AO3FetchPolicy.workID(fromBookKey: article.bookKey)

		return ParsedItem(
			syncServiceID: nil,
			uniqueID: article.uniqueID,
			feedURL: article.feedID,
			url: article.rawLink,
			externalURL: article.rawExternalLink,
			title: article.title,
			language: nil,
			contentHTML: contentHTML,
			contentText: article.contentText,
			markdown: article.markdown,
			summary: article.summary,
			imageURL: article.rawImageLink,
			bannerImageURL: nil,
			datePublished: article.datePublished,
			dateModified: article.dateModified,
			authors: parsedAuthors,
			tags: nil,
			attachments: nil,
			isAmbrosiaItem: article.isAmbrosiaItem,
			wordCount: article.wordCount,
			chapterCurrent: article.chapterCurrent,
			chapterTotal: article.chapterTotal,
			isComplete: article.isComplete,
			fandoms: article.fandoms,
			relationships: article.relationships,
			characters: article.characters,
			ratings: article.ratings,
			warnings: article.warnings,
			categories: article.categories,
			additionalTags: article.additionalTags,
			series: parsedSeries,
			commentCount: article.commentCount,
			kudosCount: article.kudosCount,
			bookmarkCount: article.bookmarkCount,
			hitCount: article.hitCount,
			isRestricted: article.isRestricted,
			ao3Language: article.language,
			collections: parsedCollections,
			dateBookmarked: article.dateBookmarked,
			lastPrefaceFetchDate: article.lastPrefaceFetchDate,
			ao3WorkID: ao3WorkID,
			ambrosiaCalibreID: article.ambrosiaCalibreID,
			ambrosiaContentURL: article.ambrosiaContentURL,
			ambrosiaContentHash: contentHash ?? article.ambrosiaContentHash
		)
	}
}
