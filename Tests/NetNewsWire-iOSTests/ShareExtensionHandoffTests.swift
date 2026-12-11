//
//  ShareExtensionHandoffTests.swift
//  NetNewsWire-iOSTests
//

import Foundation
import Testing
@testable import Nectar

@Suite("ShareExtensionHandoff")
struct ShareExtensionHandoffTests {

	@Test("Extracts and deduplicates HTTP/HTTPS URLs from shared URLs and text while preserving order")
	func extractsAndDeduplicatesURLs() {
		let urls = [
			URL(string: "https://archiveofourown.org/works/12345")!,
			URL(string: "file:///tmp/local.txt")!,
			URL(string: "https://archiveofourown.org/works/12345")!
		]
		let texts = [
			"Check out https://archiveofourown.org/series/999 and https://archiveofourown.org/works/12345!"
		]

		let normalized = ShareExtensionHandoff.normalizeSharedStrings(urls: urls, texts: texts)
		#expect(normalized == "https://archiveofourown.org/works/12345\nhttps://archiveofourown.org/series/999")
	}

	@Test("Falls back to trimmed plain text when no HTTP/HTTPS URLs are detected")
	func fallsBackToTrimmedText() {
		let normalized = ShareExtensionHandoff.normalizeSharedStrings(
			urls: [],
			texts: ["  \n  ", "  read this work later  "]
		)
		#expect(normalized == "read this work later")
	}

	@Test("Extracts scheme-less domain links detected by NSDataDetector")
	func extractsSchemelessDomainLink() {
		let normalized = ShareExtensionHandoff.normalizeSharedStrings(
			urls: [],
			texts: ["  archiveofourown.org/works/54321  "]
		)
		#expect(normalized == "http://archiveofourown.org/works/54321")
	}

	@Test("Returns nil when shared inputs contain no URLs or non-whitespace text")
	func returnsNilForEmptyInput() {
		#expect(ShareExtensionHandoff.normalizeSharedStrings(urls: [], texts: ["   ", "\n"]) == nil)
		#expect(ShareExtensionHandoff.makeHandoffURL(for: "   ") == nil)
	}

	@Test("Round-trips multi-line AO3 link payload through nectar://smart-add handoff URL")
	func roundTripsHandoffURL() throws {
		let payload = "https://archiveofourown.org/works/111?view_full_work=true\nhttps://archiveofourown.org/series/222"
		let handoffURL = try #require(ShareExtensionHandoff.makeHandoffURL(for: payload))

		#expect(handoffURL.scheme == "nectar")
		#expect(handoffURL.host == "smart-add")
		#expect(ShareExtensionHandoff.extractPayloadText(from: handoffURL) == payload)
	}

	@Test("Rejects unrelated schemes, hosts, or empty text query items")
	func rejectsUnrelatedURLs() {
		let unrelated = [
			URL(string: "nectar://theme/add?url=https://example.com/t.nnwtheme")!,
			URL(string: "https://archiveofourown.org/works/123")!,
			URL(string: "nectar://smart-add")!,
			URL(string: "nectar://smart-add?text=%20%20")!
		]
		for url in unrelated {
			#expect(ShareExtensionHandoff.extractPayloadText(from: url) == nil)
		}
	}

	@Test("Caps oversized payloads to maxPayloadUTF8Bytes")
	func capsOversizedPayload() throws {
		let longText = String(repeating: "a", count: ShareExtensionHandoff.maxPayloadUTF8Bytes + 500)
		let handoffURL = try #require(ShareExtensionHandoff.makeHandoffURL(for: longText))
		let extracted = try #require(ShareExtensionHandoff.extractPayloadText(from: handoffURL))
		#expect(extracted.utf8.count <= ShareExtensionHandoff.maxPayloadUTF8Bytes)
	}
}
