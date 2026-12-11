//
//  ShelfIconPickerTests.swift
//  NetNewsWire-iOSTests
//

import Foundation
import Testing
@testable import Nectar

@Suite("ShelfIconPickerView Emoji Extraction")
struct ShelfIconPickerTests {

	@Test("Extracts standard, variation-selector, keycap, ZWJ, and skin-tone emojis")
	func extractsAllEmojiCategories() {
		#expect(ShelfIconPickerView.extractLastEmoji(from: "📚") == "📚")
		#expect(ShelfIconPickerView.extractLastEmoji(from: "❤️") == "❤️")
		#expect(ShelfIconPickerView.extractLastEmoji(from: "⭐️") == "⭐️")
		#expect(ShelfIconPickerView.extractLastEmoji(from: "🗡️") == "🗡️")
		#expect(ShelfIconPickerView.extractLastEmoji(from: "☕️") == "☕️")
		#expect(ShelfIconPickerView.extractLastEmoji(from: "#️⃣") == "#️⃣")
		#expect(ShelfIconPickerView.extractLastEmoji(from: "1️⃣") == "1️⃣")
		#expect(ShelfIconPickerView.extractLastEmoji(from: "👍🏽") == "👍🏽")
		#expect(ShelfIconPickerView.extractLastEmoji(from: "👨‍👩‍👧") == "👨‍👩‍👧")
	}

	@Test("Returns the latest emoji when multiple emojis or mixed text are entered")
	func returnsLastEmojiInMixedInput() {
		#expect(ShelfIconPickerView.extractLastEmoji(from: "📚✨") == "✨")
		#expect(ShelfIconPickerView.extractLastEmoji(from: "abc 🐉") == "🐉")
		#expect(ShelfIconPickerView.extractLastEmoji(from: "❤️1️⃣") == "1️⃣")
	}

	@Test("Ignores plain ASCII letters, digits, and punctuation")
	func ignoresPlainASCII() {
		#expect(ShelfIconPickerView.extractLastEmoji(from: "") == nil)
		#expect(ShelfIconPickerView.extractLastEmoji(from: "hello 123 #*") == nil)
		#expect(ShelfIconPickerView.extractLastEmoji(from: "0123456789") == nil)
	}

	@Test("Extracts regional-indicator flag emojis and ignores non-ASCII non-emoji text")
	func handlesFlagsAndNonASCIIText() {
		#expect(ShelfIconPickerView.extractLastEmoji(from: "🇺🇸") == "🇺🇸")
		#expect(ShelfIconPickerView.extractLastEmoji(from: "Trip 🇯🇵") == "🇯🇵")
		#expect(ShelfIconPickerView.extractLastEmoji(from: "Café") == nil)
		#expect(ShelfIconPickerView.extractLastEmoji(from: "日本語テキスト") == nil)
	}
}
