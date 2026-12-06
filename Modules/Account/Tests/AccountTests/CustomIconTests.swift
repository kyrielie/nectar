//
//  CustomIconTests.swift
//  AccountTests
//

import Foundation
import Testing
@testable import Account

@Suite("CustomIcon")
struct CustomIconTests {

	@Test("CustomIcon round-trips through JSON")
	func jsonRoundTrip() {
		let icons: [CustomIcon] = [
			.symbol(name: "book", colorHex: "#2D6CDF"),
			.emoji("📚"),
			.ao3Mark
		]
		for icon in icons {
			let encoded = icon.encodedJSONString()
			#expect(encoded != nil)
			let decoded = CustomIcon.decode(fromJSONString: encoded)
			#expect(decoded == icon)
		}
	}
}
