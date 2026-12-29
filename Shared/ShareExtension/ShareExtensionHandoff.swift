//
//  ShareExtensionHandoff.swift
//  Nectar
//
//  Shared URL handoff codec and link extractor. Compiled into the main app
//  (`Nectar-iOS`) for `nectar://smart-add?text=...` deep links (e.g. Apple
//  Shortcuts); `NectarShareExtension` is intentionally not bundled in
//  `project.yml` to avoid consuming an extra App ID for sideloaded builds.
//

import Foundation

enum ShareExtensionHandoff {

	static let scheme = "nectar"
	static let host = "smart-add"
	static let textQueryItemName = "text"
	static let maxPayloadUTF8Bytes = 16_384

	/// Normalizes shared URLs and text snippets into a single newline-delimited
	/// payload string suitable for `SmartAddSheetView`.
	///
	/// Extracts and deduplicates `http`/`https` URLs from `urls` and any URLs
	/// embedded inside `texts` while preserving order. If no `http`/`https`
	/// URLs are found, falls back to trimmed non-empty text snippets.
	nonisolated static func normalizeSharedStrings(urls: [URL], texts: [String]) -> String? {
		var seen = Set<String>()
		var extractedURLs: [String] = []

		func appendHTTPURL(_ url: URL) {
			guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
				return
			}
			let absolute = url.absoluteString.trimmingCharacters(in: .whitespacesAndNewlines)
			guard !absolute.isEmpty, seen.insert(absolute).inserted else {
				return
			}
			extractedURLs.append(absolute)
		}

		for url in urls {
			appendHTTPURL(url)
		}

		let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
		for text in texts {
			let nsText = text as NSString
			let range = NSRange(location: 0, length: nsText.length)
			detector?.enumerateMatches(in: text, options: [], range: range) { match, _, _ in
				if let matchURL = match?.url {
					appendHTTPURL(matchURL)
				}
			}
		}

		if !extractedURLs.isEmpty {
			return truncateToUTF8ByteLimit(extractedURLs.joined(separator: "\n"), limit: maxPayloadUTF8Bytes)
		}

		let trimmedTexts = texts
			.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
			.filter { !$0.isEmpty }
		guard !trimmedTexts.isEmpty else {
			return nil
		}
		return truncateToUTF8ByteLimit(trimmedTexts.joined(separator: "\n"), limit: maxPayloadUTF8Bytes)
	}

	/// Builds a `nectar://smart-add?text=...` handoff URL for `payloadText`.
	nonisolated static func makeHandoffURL(for payloadText: String) -> URL? {
		let trimmed = payloadText.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			return nil
		}
		let bounded = truncateToUTF8ByteLimit(trimmed, limit: maxPayloadUTF8Bytes)
		var components = URLComponents()
		components.scheme = scheme
		components.host = host
		components.queryItems = [URLQueryItem(name: textQueryItemName, value: bounded)]
		return components.url
	}

	/// Extracts the shared payload text from a `nectar://smart-add?text=...` URL,
	/// returning `nil` for unrelated URLs or empty payloads.
	nonisolated static func extractPayloadText(from url: URL) -> String? {
		guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
			  components.scheme?.lowercased() == scheme,
			  components.host?.lowercased() == host,
			  let rawText = components.queryItems?.first(where: { $0.name == textQueryItemName })?.value else {
			return nil
		}
		let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
		return trimmed.isEmpty ? nil : trimmed
	}

	private nonisolated static func truncateToUTF8ByteLimit(_ string: String, limit: Int) -> String {
		guard string.utf8.count > limit else {
			return string
		}
		var result = ""
		var byteCount = 0
		for character in string {
			let charBytes = character.utf8.count
			if byteCount + charBytes > limit {
				break
			}
			result.append(character)
			byteCount += charBytes
		}
		return result.trimmingCharacters(in: .whitespacesAndNewlines)
	}
}
