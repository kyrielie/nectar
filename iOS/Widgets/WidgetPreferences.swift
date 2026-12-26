//
//  WidgetPreferences.swift
//  Nectar
//

import Foundation
import RSCore

enum WidgetBookPool: String, Codable, CaseIterable, Identifiable, Sendable {
	case readLater
	case loved
	case unread
	case completeOnly
	case entireLibrary

	var id: String { rawValue }

	var displayName: String {
		switch self {
		case .readLater: return "Starred / Read Later"
		case .loved: return "Loved"
		case .unread: return "Unread"
		case .completeOnly: return "Complete Only"
		case .entireLibrary: return "Entire Library"
		}
	}
}

enum WidgetRatingCeilingPreference {
	private static let defaultsKey = WidgetAppGroup.ratingCeilingKey

	static var userDefaults: UserDefaults {
		Platform.isRunningUnitTests
			? (UserDefaults(suiteName: "com.kyrielie.nectar.test-widget-preferences") ?? .standard)
			: .standard
	}

	static func current() -> WidgetRatingCeiling {
		if let raw = userDefaults.string(forKey: defaultsKey),
		   let value = WidgetRatingCeiling(rawValue: raw) {
			return value
		}
		return .explicit
	}

	static func set(_ ceiling: WidgetRatingCeiling) {
		userDefaults.set(ceiling.rawValue, forKey: defaultsKey)
	}
}

enum WidgetDefaultStylePreference {
	private static let defaultsKey = WidgetAppGroup.defaultStyleKey

	static var userDefaults: UserDefaults {
		Platform.isRunningUnitTests
			? (UserDefaults(suiteName: "com.kyrielie.nectar.test-widget-preferences") ?? .standard)
			: .standard
	}

	static func current() -> WidgetStyle {
		if let raw = userDefaults.string(forKey: defaultsKey),
		   let value = WidgetStyle(rawValue: raw) {
			return value
		}
		return .modern
	}

	static func set(_ style: WidgetStyle) {
		userDefaults.set(style.rawValue, forKey: defaultsKey)
	}
}

enum WidgetPreferences {

	static var userDefaults: UserDefaults {
		Platform.isRunningUnitTests
			? (UserDefaults(suiteName: "com.kyrielie.nectar.test-widget-preferences") ?? .standard)
			: .standard
	}

	private static let bookPoolKey = "widget.bookPool"
	private static let onThisDayOnlyKey = "widget.onThisDayOnly"
	private static let quoteFieldKey = "widget.quoteField"
	private static let tagModeKey = "widget.tagMode"
	private static let tagMaxWorkCountKey = "widget.tagMaxWorkCount"
	private static let rotationCadenceKey = "widget.rotationCadence"
	private static let sentencePaperStyleKey = "widget.sentencePaperStyle"
	private static let sentenceFontStyleKey = "widget.sentenceFontStyle"
	private static let sentenceAlignmentKey = "widget.sentenceAlignment"
	private static let sentenceTextSizeKey = "widget.sentenceTextSize"
	private static let tagPillStyleKey = "widget.tagPillStyle"
	private static let manualRefreshNonceKey = "widget.manualRefreshNonce"

	static var bookPool: WidgetBookPool {
		get {
			if let raw = userDefaults.string(forKey: bookPoolKey),
			   let pool = WidgetBookPool(rawValue: raw) {
				return pool
			}
			return .readLater
		}
		set { userDefaults.set(newValue.rawValue, forKey: bookPoolKey) }
	}

	static var onThisDayOnly: Bool {
		get { userDefaults.bool(forKey: onThisDayOnlyKey) }
		set { userDefaults.set(newValue, forKey: onThisDayOnlyKey) }
	}

	static var quoteField: WidgetQuoteField {
		get {
			if let raw = userDefaults.string(forKey: quoteFieldKey),
			   let field = WidgetQuoteField(rawValue: raw) {
				return field
			}
			return .summaries
		}
		set { userDefaults.set(newValue.rawValue, forKey: quoteFieldKey) }
	}

	static var tagMode: WidgetTagMode {
		get {
			if let raw = userDefaults.string(forKey: tagModeKey),
			   let mode = WidgetTagMode(rawValue: raw) {
				return mode
			}
			return .any
		}
		set { userDefaults.set(newValue.rawValue, forKey: tagModeKey) }
	}

	static var tagMaxWorkCount: Int {
		get {
			let stored = userDefaults.integer(forKey: tagMaxWorkCountKey)
			return stored >= 2 ? min(9_999, stored) : 5
		}
		set {
			userDefaults.set(max(2, min(9_999, newValue)), forKey: tagMaxWorkCountKey)
		}
	}

	static var rotationCadence: WidgetRotationCadence {
		get {
			if let raw = userDefaults.string(forKey: rotationCadenceKey),
			   let cadence = WidgetRotationCadence(rawValue: raw) {
				return cadence
			}
			return .daily
		}
		set { userDefaults.set(newValue.rawValue, forKey: rotationCadenceKey) }
	}

	static var sentencePaperStyle: WidgetSentencePaperStyle {
		get {
			if let raw = userDefaults.string(forKey: sentencePaperStyleKey),
			   let style = WidgetSentencePaperStyle(rawValue: raw) {
				return style
			}
			return .matchReader
		}
		set { userDefaults.set(newValue.rawValue, forKey: sentencePaperStyleKey) }
	}

	static var sentenceFontStyle: WidgetSentenceFontStyle {
		get {
			if let raw = userDefaults.string(forKey: sentenceFontStyleKey),
			   let style = WidgetSentenceFontStyle(rawValue: raw) {
				return style
			}
			return .matchReader
		}
		set { userDefaults.set(newValue.rawValue, forKey: sentenceFontStyleKey) }
	}

	static var sentenceAlignment: WidgetSentenceAlignment {
		get {
			if let raw = userDefaults.string(forKey: sentenceAlignmentKey),
			   let alignment = WidgetSentenceAlignment(rawValue: raw) {
				return alignment
			}
			return .matchReader
		}
		set { userDefaults.set(newValue.rawValue, forKey: sentenceAlignmentKey) }
	}

	static var sentenceTextSize: WidgetSentenceTextSize {
		get {
			if let raw = userDefaults.string(forKey: sentenceTextSizeKey),
			   let size = WidgetSentenceTextSize(rawValue: raw) {
				return size
			}
			return .standard
		}
		set { userDefaults.set(newValue.rawValue, forKey: sentenceTextSizeKey) }
	}

	static var tagPillStyle: WidgetTagPillStyle {
		get {
			if let raw = userDefaults.string(forKey: tagPillStyleKey),
			   let style = WidgetTagPillStyle(rawValue: raw) {
				return style
			}
			return .nectarSolid
		}
		set { userDefaults.set(newValue.rawValue, forKey: tagPillStyleKey) }
	}

	static var manualRefreshNonce: Int {
		get { max(0, userDefaults.integer(forKey: manualRefreshNonceKey)) }
		set { userDefaults.set(max(0, newValue), forKey: manualRefreshNonceKey) }
	}

	@discardableResult
	static func bumpManualRefreshNonce() -> Int {
		let next = manualRefreshNonce &+ 1
		manualRefreshNonce = next > 0 ? next : 1
		return manualRefreshNonce
	}
}
