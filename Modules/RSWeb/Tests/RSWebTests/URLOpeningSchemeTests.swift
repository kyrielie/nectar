//
//  URLOpeningSchemeTests.swift
//  RSWebTests
//

import Foundation
import Testing
@testable import RSWeb

@Suite("URL.preparedForOpeningInBrowser")
struct URLOpeningSchemeTests {

	@Test func allowsSafeWebAndAppSchemes() {
		let allowed = [
			"http://example.com/path",
			"https://example.com/a?x=1&amp;y=2",
			"HTTPS://EXAMPLE.COM/UPPER",
			"mailto:reader@example.com",
			"netnewswire://subscribe",
			"nectar://open",
			"feed://example.com/rss.xml",
			"feeds://example.com/atom.xml"
		]

		for raw in allowed {
			let url = URL(string: raw)
			#expect(url?.preparedForOpeningInBrowser() != nil, "Expected \(raw) to be allowed")
		}
	}

	@Test func rejectsDisallowedSchemes() {
		let disallowed = [
			"javascript:alert(1)",
			"file:///etc/passwd",
			"data:text/html,<h1>hi</h1>",
			"tel:5551234",
			"itms-services://?action=download-manifest",
			"sms:+15551234567"
		]

		for raw in disallowed {
			let url = URL(string: raw)
			#expect(url?.preparedForOpeningInBrowser() == nil, "Expected \(raw) to be rejected")
		}
	}
}
