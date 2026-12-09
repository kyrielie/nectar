//
//  LinkTriageParser.swift
//  AO3Kit
//

import Foundation

public struct LinkTriageParser: Sendable {

	public enum OneTimeItemKind: Hashable, Sendable {
		case work(String)
		case series(String)
	}

	public struct OneTimeItem: Identifiable, Hashable, Sendable {
		public let id: String
		public let url: URL
		public let kind: OneTimeItemKind

		public init(url: URL, kind: OneTimeItemKind) {
			self.url = url
			self.kind = kind
			switch kind {
			case .work(let workID):
				self.id = "work:\(workID)"
			case .series(let seriesID):
				self.id = "series:\(seriesID)"
			}
		}

		public var canonicalDisplayString: String {
			switch kind {
			case .work(let workID):
				return "archiveofourown.org/works/\(workID)"
			case .series(let seriesID):
				return "archiveofourown.org/series/\(seriesID)"
			}
		}
	}

	public struct LiveShelfCandidate: Identifiable, Hashable, Sendable {
		public let id: String
		public let url: URL
		public let originalURL: URL
		public let suggestedTitle: String
		public let requiresAO3SignIn: Bool
		public let exceedsLongURLLimit: Bool
		public let wasNormalizedFromBareProfileOrCollection: Bool
		public let isAutodiscoveryCandidate: Bool

		public init(
			url: URL,
			originalURL: URL,
			suggestedTitle: String,
			requiresAO3SignIn: Bool,
			exceedsLongURLLimit: Bool,
			wasNormalizedFromBareProfileOrCollection: Bool,
			isAutodiscoveryCandidate: Bool
		) {
			self.id = url.absoluteString
			self.url = url
			self.originalURL = originalURL
			self.suggestedTitle = suggestedTitle
			self.requiresAO3SignIn = requiresAO3SignIn
			self.exceedsLongURLLimit = exceedsLongURLLimit
			self.wasNormalizedFromBareProfileOrCollection = wasNormalizedFromBareProfileOrCollection
			self.isAutodiscoveryCandidate = isAutodiscoveryCandidate
		}
	}

	public struct IgnoredLink: Identifiable, Hashable, Sendable {
		public let id: String
		public let url: URL
		public let exceedsLongURLLimit: Bool

		public init(url: URL) {
			self.id = url.absoluteString
			self.url = url
			self.exceedsLongURLLimit = AO3FilterURLLength.exceedsLimit(url)
		}
	}

	public struct Result: Hashable, Sendable {
		public let oneTimeItems: [OneTimeItem]
		public let liveShelves: [LiveShelfCandidate]
		public let ignoredLinks: [IgnoredLink]

		public var isEmpty: Bool {
			oneTimeItems.isEmpty && liveShelves.isEmpty && ignoredLinks.isEmpty
		}
	}

	public static func parse(_ text: String) -> Result {
		let urls = extractHTTPURLs(from: text)
		var oneTimeItems: [OneTimeItem] = []
		var seenOneTimeIDs: Set<String> = []
		var liveShelves: [LiveShelfCandidate] = []
		var seenShelfURLs: Set<String> = []
		var ignoredLinks: [IgnoredLink] = []
		var seenIgnoredURLs: Set<String> = []

		for url in urls {
			if let workID = AO3Link.workID(from: url) {
				let item = OneTimeItem(url: url, kind: .work(workID))
				if seenOneTimeIDs.insert(item.id).inserted {
					oneTimeItems.append(item)
				}
				continue
			}

			if let seriesID = AO3Link.seriesID(from: url) {
				let item = OneTimeItem(url: url, kind: .series(seriesID))
				if seenOneTimeIDs.insert(item.id).inserted {
					oneTimeItems.append(item)
				}
				continue
			}

			if let normalized = AO3Link.normalizedListingSuggestion(for: url) {
				let cleanNormalized = strippingFragment(normalized)
				if seenShelfURLs.insert(cleanNormalized.absoluteString).inserted {
					liveShelves.append(makeShelfCandidate(
						url: cleanNormalized,
						originalURL: url,
						wasNormalized: true,
						isAutodiscoveryCandidate: false
					))
				}
				continue
			}

			if AO3Link.isListingFeed(url) || AO3Link.isNativeRSSOrAtomFeed(url) || isAmbrosiaFeedURL(url) || isExplicitFeedURL(url) {
				let cleanURL = strippingFragment(url)
				if seenShelfURLs.insert(cleanURL.absoluteString).inserted {
					liveShelves.append(makeShelfCandidate(
						url: cleanURL,
						originalURL: url,
						wasNormalized: false,
						isAutodiscoveryCandidate: false
					))
				}
				continue
			}

			let cleanURL = strippingFragment(url)
			if seenIgnoredURLs.insert(cleanURL.absoluteString).inserted {
				ignoredLinks.append(IgnoredLink(url: cleanURL))
			}
		}

		// Single-URL shortcut (skip non-listing AO3 utility pages such as /faq or /users/login)
		if oneTimeItems.isEmpty && liveShelves.isEmpty && ignoredLinks.count == 1,
		   let single = ignoredLinks.first,
		   !AO3Link.isAO3Host(single.url) {
			liveShelves.append(LiveShelfCandidate(
				url: single.url,
				originalURL: single.url,
				suggestedTitle: single.url.host() ?? single.url.absoluteString,
				requiresAO3SignIn: false,
				exceedsLongURLLimit: AO3FilterURLLength.exceedsLimit(single.url),
				wasNormalizedFromBareProfileOrCollection: false,
				isAutodiscoveryCandidate: true
			))
			ignoredLinks.removeAll()
		}

		return Result(oneTimeItems: oneTimeItems, liveShelves: liveShelves, ignoredLinks: ignoredLinks)
	}

	private static func extractHTTPURLs(from text: String) -> [URL] {
		guard !text.isEmpty, let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
			return []
		}
		let nsText = text as NSString
		let range = NSRange(location: 0, length: nsText.length)
		let matches = detector.matches(in: text, options: [], range: range)
		return matches.compactMap { match in
			var candidateURL = match.url
			let matchEnd = match.range.location + match.range.length
			if matchEnd < nsText.length,
			   let swiftRange = Range(NSRange(location: match.range.location, length: nsText.length - match.range.location), in: text) {
				let token = text[swiftRange].prefix(while: { !$0.isWhitespace && $0 != "<" && $0 != ">" && $0 != "\"" && $0 != "'" })
				if token.count > match.range.length, let fullURL = URL(string: String(token)) {
					candidateURL = fullURL
				}
			}
			guard let url = candidateURL, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
				return nil
			}
			return url
		}
	}

	private static func makeShelfCandidate(
		url: URL,
		originalURL: URL,
		wasNormalized: Bool,
		isAutodiscoveryCandidate: Bool
	) -> LiveShelfCandidate {
		let title = AO3Link.suggestedDisplayTitle(for: url)
			?? url.host()
			?? url.absoluteString
		return LiveShelfCandidate(
			url: url,
			originalURL: originalURL,
			suggestedTitle: title,
			requiresAO3SignIn: AO3Link.isAlwaysAuthenticatedListing(url),
			exceedsLongURLLimit: AO3FilterURLLength.exceedsLimit(url),
			wasNormalizedFromBareProfileOrCollection: wasNormalized,
			isAutodiscoveryCandidate: isAutodiscoveryCandidate
		)
	}

	private static func isAmbrosiaFeedURL(_ url: URL) -> Bool {
		let path = url.path.lowercased()
		return path.hasPrefix("/feed/collection/")
			|| path.hasPrefix("/feed/search")
			|| path.hasPrefix("/feed/random-daily")
	}

	private static func strippingFragment(_ url: URL) -> URL {
		guard url.fragment != nil, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
			return url
		}
		components.fragment = nil
		return components.url ?? url
	}

	private static func isExplicitFeedURL(_ url: URL) -> Bool {
		let path = url.path.lowercased()
		let extensions = [".xml", ".rss", ".atom"]
		if extensions.contains(where: { path.hasSuffix($0) }) {
			return true
		}
		let jsonFeedSuffixes = ["/feed.json", "/index.json"]
		if jsonFeedSuffixes.contains(where: { path.hasSuffix($0) }) {
			return true
		}
		let suffixes = ["/feed", "/rss", "/atom"]
		return suffixes.contains(where: { path.hasSuffix($0) || path.hasSuffix($0 + "/") })
	}
}
