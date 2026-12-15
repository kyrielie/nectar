//
//  WidgetSnapshot.swift
//  Nectar
//

import AppIntents
import Foundation
import os

// MARK: - App Group Constants & Dynamic Resolution

public enum WidgetAppGroup {

	public static let defaultIdentifier = "group.com.kyrielie.nectar"
	public static let snapshotFilename = "widget_snapshot.json"
	public static let pendingActionsFilename = "widget_pending_actions.json"
	public static let errorLogFilename = "widget_errors.json"

	public static let sentenceCursorKey = "widget.sentenceCursor"
	public static let readLaterCursorKey = "widget.readLaterCursor"
	public static let randomBookCursorKey = "widget.randomBookCursor"
	public static let tagCursorKey = "widget.tagCursor"

	public static let defaultStyleKey = "widget.defaultStyle"
	public static let ratingCeilingKey = "widget.ratingCeiling"
	public static let heatmapWeekCount = 16
	public static let heatmapDayCount = heatmapWeekCount * 7

	private static let cachedGroupIdentifier: String = resolveActiveGroupIdentifier()

	/// Resolves the active App Group identifier from `ALTAppGroups` in `Info.plist`
	/// (which AltStore and SideStore rewrite during re-signing), falling back to
	/// `com.apple.security.application-groups` in `embedded.mobileprovision` if a
	/// signer granted a group without updating `ALTAppGroups`, and finally to
	/// `group.com.kyrielie.nectar` for Xcode-signed builds.
	public static var resolvedGroupIdentifier: String {
		cachedGroupIdentifier
	}

	private static func resolveActiveGroupIdentifier() -> String {
		let altGroups = (Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? [])
			.filter { !$0.isEmpty }
		for group in altGroups {
			if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil {
				return group
			}
		}

		let executableCandidates = executableApplicationGroups()
		for group in executableCandidates {
			if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil {
				return group
			}
		}

		let profileCandidates = provisioningProfileApplicationGroups()
		for group in profileCandidates {
			if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil {
				return group
			}
		}

		return altGroups.first ?? defaultIdentifier
	}

	private static func executableApplicationGroups() -> [String] {
		guard let executableURL = Bundle.main.executableURL,
			  let data = try? Data(contentsOf: executableURL) else {
			return []
		}
		return parseApplicationGroups(fromExecutableData: data)
	}

	static func parseApplicationGroups(fromExecutableData data: Data) -> [String] {
		let magic = Data([0xfa, 0xde, 0x71, 0x71])
		var searchStart = data.startIndex
		while let magicRange = data.range(of: magic, in: searchStart..<data.endIndex) {
			let headerStart = magicRange.lowerBound
			let lengthStart = data.index(headerStart, offsetBy: 4)
			guard lengthStart <= data.endIndex,
				  data.distance(from: headerStart, to: data.endIndex) >= 8 else {
				break
			}
			let payloadStart = data.index(headerStart, offsetBy: 8)
			let length = data[lengthStart..<payloadStart].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
			let totalLength = Int(length)
			if totalLength > 8,
			   totalLength < 1_048_576,
			   data.distance(from: headerStart, to: data.endIndex) >= totalLength {
				let payloadEnd = data.index(headerStart, offsetBy: totalLength)
				let plistData = data[payloadStart..<payloadEnd]
				if let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
				   let groups = plist["com.apple.security.application-groups"] as? [String] {
					let filtered = groups.filter { !$0.isEmpty }.sorted()
					if !filtered.isEmpty {
						return filtered
					}
				}
			}
			searchStart = lengthStart
		}
		return []
	}

	private static func provisioningProfileApplicationGroups() -> [String] {
		var urls: [URL] = []
		if let ownProfile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") {
			urls.append(ownProfile)
		}
		// App extensions live at <App>.app/PlugIns/<Ext>.appex; fall back to the host app's profile.
		let hostProfile = Bundle.main.bundleURL
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.appendingPathComponent("embedded.mobileprovision")
		if !urls.contains(hostProfile) {
			urls.append(hostProfile)
		}

		for url in urls {
			if let data = try? Data(contentsOf: url) {
				let groups = parseApplicationGroups(fromProvisioningProfileData: data)
				if !groups.isEmpty {
					return groups
				}
			}
		}
		return []
	}

	static func parseApplicationGroups(fromProvisioningProfileData data: Data) -> [String] {
		let startMarker = Data("<plist".utf8)
		let endMarker = Data("</plist>".utf8)
		guard let startRange = data.range(of: startMarker),
			  let endRange = data.range(of: endMarker, in: startRange.lowerBound..<data.endIndex) else {
			return []
		}
		let plistData = data[startRange.lowerBound..<endRange.upperBound]
		guard let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
			  let entitlements = plist["Entitlements"] as? [String: Any],
			  let groups = entitlements["com.apple.security.application-groups"] as? [String] else {
			return []
		}
		return groups.filter { !$0.isEmpty }.sorted()
	}

	public static var containerURL: URL? {
		FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: resolvedGroupIdentifier)
	}

	public static var snapshotURL: URL? {
		containerURL?.appendingPathComponent(snapshotFilename)
	}

	public static var pendingActionsURL: URL? {
		containerURL?.appendingPathComponent(pendingActionsFilename)
	}

	public static var errorLogURL: URL? {
		containerURL?.appendingPathComponent(errorLogFilename)
	}

	public static func sentenceCursorKey(family: String, slot: Int = 1) -> String {
		let clampedSlot = max(1, min(4, slot))
		return "widget.sentenceCursor.\(family).slot\(clampedSlot)"
	}

	public static func randomBookCursorKey(family: String, slot: Int = 1) -> String {
		let clampedSlot = max(1, min(4, slot))
		if clampedSlot == 1 {
			return "widget.randomBookCursor.\(family)"
		}
		return "widget.randomBookCursor.\(family).slot\(clampedSlot)"
	}

	public static func tagCursorKey(family: String, slot: Int = 1) -> String {
		let clampedSlot = max(1, min(4, slot))
		if clampedSlot == 1 {
			return "widget.tagCursor.\(family)"
		}
		return "widget.tagCursor.\(family).slot\(clampedSlot)"
	}
}

// MARK: - Widget Style & Configuration Enums

public enum WidgetStyle: String, Codable, CaseIterable, Identifiable, Sendable {
	case modern
	case ao3
	case glassy
	case vibrant

	public var id: String { rawValue }

	public var displayName: String {
		switch self {
		case .modern: return "Modern"
		case .ao3: return "AO3 Classic"
		case .glassy: return "Glassy"
		case .vibrant: return "Colorful Vibrant"
		}
	}
}

public enum WidgetRotationCadence: String, Codable, CaseIterable, Identifiable, Sendable {
	case hourly
	case every4Hours
	case every12Hours
	case daily
	case manualOnly

	public var id: String { rawValue }

	public var displayName: String {
		switch self {
		case .hourly: return "Every Hour"
		case .every4Hours: return "Every 4 Hours"
		case .every12Hours: return "Every 12 Hours"
		case .daily: return "Daily"
		case .manualOnly: return "Manual Only"
		}
	}

	/// Bucket duration in hours, or `nil` when rotation is manual-only.
	public var intervalHours: Int? {
		switch self {
		case .hourly: return 1
		case .every4Hours: return 4
		case .every12Hours: return 12
		case .daily: return 24
		case .manualOnly: return nil
		}
	}
}

public enum WidgetSentencePaperStyle: String, Codable, CaseIterable, Identifiable, Sendable {
	case matchReader
	case paper
	case sepia
	case charcoal
	case widgetStyle

	public var id: String { rawValue }

	public var displayName: String {
		switch self {
		case .matchReader: return "Match Reader"
		case .paper: return "Warm Paper"
		case .sepia: return "Sepia"
		case .charcoal: return "Charcoal"
		case .widgetStyle: return "Follow Widget Style"
		}
	}
}

public enum WidgetSentenceFontStyle: String, Codable, CaseIterable, Identifiable, Sendable {
	case matchReader
	case serif
	case sansSerif
	case georgia
	case palatino
	case monospaced

	public var id: String { rawValue }

	public var displayName: String {
		switch self {
		case .matchReader: return "Match Reader"
		case .serif: return "Serif"
		case .sansSerif: return "Sans-Serif"
		case .georgia: return "Georgia"
		case .palatino: return "Palatino"
		case .monospaced: return "Monospaced"
		}
	}
}

public enum WidgetSentenceAlignment: String, Codable, CaseIterable, Identifiable, Sendable {
	case matchReader
	case leading
	case center
	case trailing

	public var id: String { rawValue }

	public var displayName: String {
		switch self {
		case .matchReader: return "Match Reader"
		case .leading: return "Left"
		case .center: return "Center"
		case .trailing: return "Right"
		}
	}
}

public enum WidgetSentenceTextSize: String, Codable, CaseIterable, Identifiable, Sendable {
	case compact
	case standard
	case large

	public var id: String { rawValue }

	public var displayName: String {
		switch self {
		case .compact: return "Compact"
		case .standard: return "Standard"
		case .large: return "Large"
		}
	}

	public var scaleFactor: Double {
		switch self {
		case .compact: return 0.90
		case .standard: return 1.00
		case .large: return 1.14
		}
	}
}

public enum WidgetStyleOption: String, AppEnum, Sendable {
	case appDefault
	case modern
	case ao3
	case glassy
	case vibrant

	public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Widget Style"
	public static let caseDisplayRepresentations: [WidgetStyleOption: DisplayRepresentation] = [
		.appDefault: "App Default",
		.modern: "Modern",
		.ao3: "AO3 Classic",
		.glassy: "Glassy",
		.vibrant: "Colorful Vibrant"
	]

	public func resolved(defaultStyle: WidgetStyle) -> WidgetStyle {
		switch self {
		case .appDefault: return defaultStyle
		case .modern: return .modern
		case .ao3: return .ao3
		case .glassy: return .glassy
		case .vibrant: return .vibrant
		}
	}
}

public enum ReadLaterLengthBucket: String, Codable, CaseIterable, AppEnum, Sendable {
	case any
	case quick
	case evening
	case longfic

	public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Work Length"
	public static let caseDisplayRepresentations: [ReadLaterLengthBucket: DisplayRepresentation] = [
		.any: "Any Length",
		.quick: "Quick (< 10k)",
		.evening: "Evening (10k-40k)",
		.longfic: "Longfic (40k+)"
	]

	public func matches(wordCount: Int) -> Bool {
		switch self {
		case .any: return true
		case .quick: return wordCount > 0 && wordCount < 10_000
		case .evening: return wordCount >= 10_000 && wordCount <= 40_000
		case .longfic: return wordCount > 40_000
		}
	}
}

public enum ReadingInsightStyle: String, Codable, CaseIterable, AppEnum, Sendable {
	case goalAndHeatmap
	case topFandoms
	case topShips
	case monthlyVolume
	case fullDashboard

	public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Insight View"
	public static let caseDisplayRepresentations: [ReadingInsightStyle: DisplayRepresentation] = [
		.goalAndHeatmap: "Goal & Heatmap",
		.topFandoms: "Top Fandoms",
		.topShips: "Top Pairings",
		.monthlyVolume: "Monthly Volume",
		.fullDashboard: "Full Dashboard"
	]
}

public enum WidgetSentenceSlot: Int, Codable, CaseIterable, AppEnum, Sendable {
	case slot1 = 1
	case slot2 = 2
	case slot3 = 3
	case slot4 = 4

	public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Quote Slot"
	public static let caseDisplayRepresentations: [WidgetSentenceSlot: DisplayRepresentation] = [
		.slot1: "Slot 1",
		.slot2: "Slot 2",
		.slot3: "Slot 3",
		.slot4: "Slot 4"
	]
}

public enum WidgetTagRole: String, Codable, Equatable, Sendable {
	case fandom
	case relationship
	case character
	case freeform
}

public struct WidgetStyledTag: Codable, Equatable, Identifiable, Sendable {
	public var id: String { "\(role.rawValue)-\(label.lowercased())" }
	public let label: String
	public let role: WidgetTagRole

	public init(label: String, role: WidgetTagRole) {
		self.label = label
		self.role = role
	}
}

public enum WidgetQuoteField: String, Codable, CaseIterable, Identifiable, Sendable {
	case highlights
	case summaries
	case fulltext

	public var id: String { rawValue }

	public var displayName: String {
		switch self {
		case .highlights: return "My Highlights"
		case .summaries: return "Work Summaries"
		case .fulltext: return "Fulltext Passages"
		}
	}
}

public enum WidgetTagMode: String, Codable, CaseIterable, Identifiable, Sendable {
	case any
	case popular
	case deepCuts
	case customMaxWorks

	public var id: String { rawValue }

	public var displayName: String {
		switch self {
		case .any: return "Any Freeform Tag"
		case .popular: return "Popular (3+ Works)"
		case .deepCuts: return "Deep Cuts (1-2 Works)"
		case .customMaxWorks: return "Custom (Fewer Than N Works)"
		}
	}
}

// MARK: - Rating Ceiling

public enum WidgetRatingCeiling: String, Codable, CaseIterable, Identifiable, Sendable {
	case general = "General Audiences"
	case teenAndUp = "Teen And Up Audiences"
	case mature = "Mature"
	case explicit = "Explicit"

	public var id: String { rawValue }

	public var displayName: String { rawValue }

	public func allows(ratingRawValue: String?) -> Bool {
		guard let raw = ratingRawValue, !raw.isEmpty else { return true }
		let ratingLevel: Int
		switch raw {
		case "General Audiences", "G": ratingLevel = 1
		case "Teen And Up Audiences", "T": ratingLevel = 2
		case "Mature", "M": ratingLevel = 3
		case "Explicit", "E": ratingLevel = 4
		default: return true
		}
		return ratingLevel <= level
	}

	public var level: Int {
		switch self {
		case .general: return 1
		case .teenAndUp: return 2
		case .mature: return 3
		case .explicit: return 4
		}
	}
}

// MARK: - Snapshot Models

public struct WidgetSnapshot: Codable, Equatable, Sendable {
	public let schemaVersion: Int
	public let generatedAt: Date
	public let libraryName: String

	public let theme: WidgetThemeSnapshot
	public let today: WidgetTodayStats
	public let currentlyReading: [WidgetWorkItem]
	public let insights: WidgetInsightsSnapshot
	public let sentences: [WidgetSentenceItem]
	public let readLaterPool: [WidgetWorkItem]
	public let freeformTags: [WidgetTagItem]
	public let anniversaryWorksByMonthDay: [String: [WidgetWorkItem]]

	public init(
		schemaVersion: Int = 1,
		generatedAt: Date = Date(),
		libraryName: String = "Nectar",
		theme: WidgetThemeSnapshot,
		today: WidgetTodayStats,
		currentlyReading: [WidgetWorkItem],
		insights: WidgetInsightsSnapshot,
		sentences: [WidgetSentenceItem],
		readLaterPool: [WidgetWorkItem],
		freeformTags: [WidgetTagItem] = [],
		anniversaryWorksByMonthDay: [String: [WidgetWorkItem]] = [:]
	) {
		self.schemaVersion = schemaVersion
		self.generatedAt = generatedAt
		self.libraryName = libraryName
		self.theme = theme
		self.today = today
		self.currentlyReading = currentlyReading
		self.insights = insights
		self.sentences = sentences
		self.readLaterPool = readLaterPool
		self.freeformTags = freeformTags
		self.anniversaryWorksByMonthDay = anniversaryWorksByMonthDay
	}

	enum CodingKeys: String, CodingKey {
		case schemaVersion, generatedAt, libraryName
		case theme, today, currentlyReading, insights
		case sentences, readLaterPool, freeformTags, anniversaryWorksByMonthDay
	}

	public init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
		generatedAt = try container.decode(Date.self, forKey: .generatedAt)
		libraryName = try container.decodeIfPresent(String.self, forKey: .libraryName) ?? "Nectar"
		theme = try container.decode(WidgetThemeSnapshot.self, forKey: .theme)
		today = try container.decode(WidgetTodayStats.self, forKey: .today)
		currentlyReading = try container.decode([WidgetWorkItem].self, forKey: .currentlyReading)
		insights = try container.decode(WidgetInsightsSnapshot.self, forKey: .insights)
		sentences = try container.decode([WidgetSentenceItem].self, forKey: .sentences)
		readLaterPool = try container.decode([WidgetWorkItem].self, forKey: .readLaterPool)
		freeformTags = try container.decodeIfPresent([WidgetTagItem].self, forKey: .freeformTags) ?? []
		anniversaryWorksByMonthDay = try container.decodeIfPresent([String: [WidgetWorkItem]].self, forKey: .anniversaryWorksByMonthDay) ?? [:]
	}

	public func withTheme(_ newTheme: WidgetThemeSnapshot, generatedAt: Date = Date()) -> WidgetSnapshot {
		WidgetSnapshot(
			schemaVersion: schemaVersion,
			generatedAt: generatedAt,
			libraryName: libraryName,
			theme: newTheme,
			today: today,
			currentlyReading: currentlyReading,
			insights: insights,
			sentences: sentences,
			readLaterPool: readLaterPool,
			freeformTags: freeformTags,
			anniversaryWorksByMonthDay: anniversaryWorksByMonthDay
		)
	}

	public func withTodayStats(
		_ newToday: WidgetTodayStats,
		insights newInsights: WidgetInsightsSnapshot,
		generatedAt: Date = Date()
	) -> WidgetSnapshot {
		WidgetSnapshot(
			schemaVersion: schemaVersion,
			generatedAt: generatedAt,
			libraryName: libraryName,
			theme: theme,
			today: newToday,
			currentlyReading: currentlyReading,
			insights: newInsights,
			sentences: sentences,
			readLaterPool: readLaterPool,
			freeformTags: freeformTags,
			anniversaryWorksByMonthDay: anniversaryWorksByMonthDay
		)
	}

	public static let placeholder = WidgetSnapshot(
		schemaVersion: 1,
		generatedAt: Date(timeIntervalSince1970: 0),
		libraryName: "Nectar",
		theme: .defaultTheme,
		today: WidgetTodayStats(
			activeMinutes: 42,
			wordsRead: 12_400,
			currentStreakDays: 7,
			goalKind: .works,
			goalCompleted: 14,
			goalTarget: 24,
			goalProgress: 14.0 / 24.0
		),
		currentlyReading: [
			WidgetWorkItem(
				articleID: "sample-1",
				title: "The Stars Between Chapters",
				author: "A. Author",
				primaryFandom: "Original Work",
				wordCount: 38_500,
				readPercent: 64,
				lastOpenedDate: Date(timeIntervalSince1970: 1_700_000_000),
				rating: "T",
				category: "Gen",
				hasArchiveWarning: false,
				isComplete: true,
				tags: ["Slow Burn", "Found Family"]
			)
		],
		insights: WidgetInsightsSnapshot(
			wordsPerHour: 15_000,
			heatmapDays: [],
			topFandoms: [WidgetFandomStat(name: "Original Work", words: 42_000, works: 4)],
			topRelationships: [WidgetRelationshipStat(name: "A / B", words: 28_000, works: 3, isRomantic: true)],
			monthlyWords: []
		),
		sentences: [
			WidgetSentenceItem(
				id: "placeholder-1",
				articleID: "sample-1",
				title: "The Stars Between Chapters",
				author: "A. Author",
				sentence: "She turned the page and realized the margin note had been written in her own hand.",
				highlightStartUTF16: 35,
				highlightLengthUTF16: 39,
				colorKey: "yellow",
				annotationID: nil,
				offsetUTF16: 0
			)
		],
		readLaterPool: [
			WidgetWorkItem(
				articleID: "sample-2",
				title: "Lanterns on the Pier",
				author: "B. Writer",
				primaryFandom: "Original Work",
				wordCount: 8_400,
				readPercent: 0,
				lastOpenedDate: nil,
				rating: "G",
				category: "F/F",
				hasArchiveWarning: false,
				isComplete: true,
				tags: ["Cozy", "Short Fic"]
			)
		]
	)
}

public enum WidgetTagPillStyle: String, Codable, CaseIterable, Identifiable, Sendable {
	case nectarSolid
	case ambrosiaTinted

	public var id: String { rawValue }

	public var displayName: String {
		switch self {
		case .nectarSolid: return "Nectar Solid"
		case .ambrosiaTinted: return "Ambrosia Tinted"
		}
	}
}

public struct WidgetThemeSnapshot: Codable, Equatable, Sendable {
	public let surfaceLightHex: String
	public let surfaceDarkHex: String
	public let accentPrimaryHex: String
	public let accentSecondaryHex: String
	public let romanticBarHex: String
	public let platonicBarHex: String

	public let readerBgLightHex: String
	public let readerBgDarkHex: String
	public let readerFgLightHex: String
	public let readerFgDarkHex: String
	public let readerFontFamily: String
	public let readerTextAlignment: String

	public let highlightColors: [String: String]
	public let highlightColorsDark: [String: String]
	public let defaultWidgetStyle: WidgetStyle
	public let vibrantPaletteKey: String
	public let badgeRoleHexes: [String: String]
	public let badgeStyleIsTinted: Bool
	public let tagPillStyle: WidgetTagPillStyle
	public let rotationCadence: WidgetRotationCadence
	public let sentencePaperStyle: WidgetSentencePaperStyle
	public let sentenceFontStyle: WidgetSentenceFontStyle
	public let sentenceAlignment: WidgetSentenceAlignment
	public let sentenceTextSize: WidgetSentenceTextSize

	public static let defaultBadgeRoleHexes: [String: String] = [
		"fandom": "#AF52DE",
		"relationship": "#FF2D55",
		"character": "#30B0C7",
		"freeform": "#8E8E93"
	]

	public init(
		surfaceLightHex: String,
		surfaceDarkHex: String,
		accentPrimaryHex: String,
		accentSecondaryHex: String,
		romanticBarHex: String,
		platonicBarHex: String,
		readerBgLightHex: String,
		readerBgDarkHex: String,
		readerFgLightHex: String,
		readerFgDarkHex: String,
		readerFontFamily: String,
		readerTextAlignment: String,
		highlightColors: [String: String],
		highlightColorsDark: [String: String]? = nil,
		defaultWidgetStyle: WidgetStyle = .modern,
		vibrantPaletteKey: String = "default",
		badgeRoleHexes: [String: String] = WidgetThemeSnapshot.defaultBadgeRoleHexes,
		badgeStyleIsTinted: Bool = false,
		tagPillStyle: WidgetTagPillStyle = .nectarSolid,
		rotationCadence: WidgetRotationCadence = .daily,
		sentencePaperStyle: WidgetSentencePaperStyle = .matchReader,
		sentenceFontStyle: WidgetSentenceFontStyle = .matchReader,
		sentenceAlignment: WidgetSentenceAlignment = .matchReader,
		sentenceTextSize: WidgetSentenceTextSize = .standard
	) {
		self.surfaceLightHex = surfaceLightHex
		self.surfaceDarkHex = surfaceDarkHex
		self.accentPrimaryHex = accentPrimaryHex
		self.accentSecondaryHex = accentSecondaryHex
		self.romanticBarHex = romanticBarHex
		self.platonicBarHex = platonicBarHex
		self.readerBgLightHex = readerBgLightHex
		self.readerBgDarkHex = readerBgDarkHex
		self.readerFgLightHex = readerFgLightHex
		self.readerFgDarkHex = readerFgDarkHex
		self.readerFontFamily = readerFontFamily
		self.readerTextAlignment = readerTextAlignment
		self.highlightColors = highlightColors
		self.highlightColorsDark = highlightColorsDark ?? highlightColors
		self.defaultWidgetStyle = defaultWidgetStyle
		self.vibrantPaletteKey = vibrantPaletteKey
		self.badgeRoleHexes = badgeRoleHexes
		self.badgeStyleIsTinted = badgeStyleIsTinted
		self.tagPillStyle = tagPillStyle
		self.rotationCadence = rotationCadence
		self.sentencePaperStyle = sentencePaperStyle
		self.sentenceFontStyle = sentenceFontStyle
		self.sentenceAlignment = sentenceAlignment
		self.sentenceTextSize = sentenceTextSize
	}

	enum CodingKeys: String, CodingKey {
		case surfaceLightHex, surfaceDarkHex, accentPrimaryHex, accentSecondaryHex
		case romanticBarHex, platonicBarHex
		case readerBgLightHex, readerBgDarkHex, readerFgLightHex, readerFgDarkHex
		case readerFontFamily, readerTextAlignment, highlightColors, highlightColorsDark
		case defaultWidgetStyle, vibrantPaletteKey, badgeRoleHexes, badgeStyleIsTinted, tagPillStyle
		case rotationCadence, sentencePaperStyle, sentenceFontStyle, sentenceAlignment, sentenceTextSize
	}

	public init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		surfaceLightHex = try container.decode(String.self, forKey: .surfaceLightHex)
		surfaceDarkHex = try container.decode(String.self, forKey: .surfaceDarkHex)
		accentPrimaryHex = try container.decode(String.self, forKey: .accentPrimaryHex)
		accentSecondaryHex = try container.decode(String.self, forKey: .accentSecondaryHex)
		romanticBarHex = try container.decode(String.self, forKey: .romanticBarHex)
		platonicBarHex = try container.decode(String.self, forKey: .platonicBarHex)
		readerBgLightHex = try container.decode(String.self, forKey: .readerBgLightHex)
		readerBgDarkHex = try container.decode(String.self, forKey: .readerBgDarkHex)
		readerFgLightHex = try container.decode(String.self, forKey: .readerFgLightHex)
		readerFgDarkHex = try container.decode(String.self, forKey: .readerFgDarkHex)
		readerFontFamily = try container.decode(String.self, forKey: .readerFontFamily)
		readerTextAlignment = try container.decode(String.self, forKey: .readerTextAlignment)
		highlightColors = try container.decode([String: String].self, forKey: .highlightColors)
		highlightColorsDark = try container.decodeIfPresent([String: String].self, forKey: .highlightColorsDark) ?? highlightColors
		defaultWidgetStyle = try container.decodeIfPresent(WidgetStyle.self, forKey: .defaultWidgetStyle) ?? .modern
		vibrantPaletteKey = try container.decodeIfPresent(String.self, forKey: .vibrantPaletteKey) ?? "default"
		badgeRoleHexes = try container.decodeIfPresent([String: String].self, forKey: .badgeRoleHexes) ?? Self.defaultBadgeRoleHexes
		badgeStyleIsTinted = try container.decodeIfPresent(Bool.self, forKey: .badgeStyleIsTinted) ?? false
		tagPillStyle = try container.decodeIfPresent(WidgetTagPillStyle.self, forKey: .tagPillStyle) ?? .nectarSolid
		rotationCadence = try container.decodeIfPresent(WidgetRotationCadence.self, forKey: .rotationCadence) ?? .daily
		sentencePaperStyle = try container.decodeIfPresent(WidgetSentencePaperStyle.self, forKey: .sentencePaperStyle) ?? .matchReader
		sentenceFontStyle = try container.decodeIfPresent(WidgetSentenceFontStyle.self, forKey: .sentenceFontStyle) ?? .matchReader
		sentenceAlignment = try container.decodeIfPresent(WidgetSentenceAlignment.self, forKey: .sentenceAlignment) ?? .matchReader
		sentenceTextSize = try container.decodeIfPresent(WidgetSentenceTextSize.self, forKey: .sentenceTextSize) ?? .standard
	}

	public static let defaultTheme = WidgetThemeSnapshot(
		surfaceLightHex: "#FFFFFF",
		surfaceDarkHex: "#242426",
		accentPrimaryHex: "#2F6690",
		accentSecondaryHex: "#7EC8E3",
		romanticBarHex: "#EC4899",
		platonicBarHex: "#3B82F6",
		readerBgLightHex: "#FFFDF6",
		readerBgDarkHex: "#242426",
		readerFgLightHex: "#1A1A1A",
		readerFgDarkHex: "#E8E0D4",
		readerFontFamily: "Iowan Old Style",
		readerTextAlignment: "left",
		highlightColors: [
			"yellow": "#FFCC00",
			"red": "#FF3B30",
			"green": "#34C759",
			"blue": "#007AFF",
			"purple": "#AF52DE"
		],
		defaultWidgetStyle: .modern,
		vibrantPaletteKey: "ocean"
	)
}

public enum WidgetReadingGoalKind: String, Codable, Equatable, Sendable {
	case none
	case works
	case words
}

public enum WidgetReadingTimeLockoutReason: String, Codable, Equatable, Sendable {
	case none
	case dailyLimit
	case bedtime
	case limitAndBedtime
	case recurringBreak
}

public struct WidgetTodayStats: Codable, Equatable, Sendable {
	public let activeMinutes: Int
	public let wordsRead: Int
	public let currentStreakDays: Int
	public let goalKind: WidgetReadingGoalKind
	public let goalCompleted: Int
	public let goalTarget: Int
	/// Pre-computed via `ReadingGoalMath.progress(completed:target:)` in `WidgetSnapshotWriter`.
	public let goalProgress: Double
	public let readingTimeEnabled: Bool
	public let readingTimeUsedMinutes: Int
	public let readingTimeDailyLimitMinutes: Int?
	public let readingTimeRemainingMinutes: Int?
	public let readingTimeLockout: WidgetReadingTimeLockoutReason
	public let bedtimeEndMinutesFromMidnight: Int?

	public init(
		activeMinutes: Int,
		wordsRead: Int,
		currentStreakDays: Int,
		goalKind: WidgetReadingGoalKind? = nil,
		goalCompleted: Int,
		goalTarget: Int,
		goalProgress: Double? = nil,
		readingTimeEnabled: Bool = false,
		readingTimeUsedMinutes: Int = 0,
		readingTimeDailyLimitMinutes: Int? = nil,
		readingTimeRemainingMinutes: Int? = nil,
		readingTimeLockout: WidgetReadingTimeLockoutReason = .none,
		bedtimeEndMinutesFromMidnight: Int? = nil
	) {
		let resolvedKind = goalKind ?? Self.inferredGoalKind(forTarget: goalTarget)
		self.activeMinutes = activeMinutes
		self.wordsRead = wordsRead
		self.currentStreakDays = currentStreakDays
		self.goalKind = resolvedKind
		self.goalCompleted = resolvedKind == .none ? 0 : max(0, goalCompleted)
		self.goalTarget = resolvedKind == .none ? 0 : max(0, goalTarget)
		if let goalProgress {
			self.goalProgress = resolvedKind == .none ? 0.0 : min(1.0, max(0.0, goalProgress))
		} else if resolvedKind != .none, goalTarget > 0 {
			self.goalProgress = min(1.0, Double(max(0, goalCompleted)) / Double(goalTarget))
		} else {
			self.goalProgress = 0.0
		}
		self.readingTimeEnabled = readingTimeEnabled
		self.readingTimeUsedMinutes = max(0, readingTimeUsedMinutes)
		self.readingTimeDailyLimitMinutes = readingTimeDailyLimitMinutes
		self.readingTimeRemainingMinutes = readingTimeRemainingMinutes
		self.readingTimeLockout = readingTimeLockout
		self.bedtimeEndMinutesFromMidnight = bedtimeEndMinutesFromMidnight
	}

	enum CodingKeys: String, CodingKey {
		case activeMinutes, wordsRead, currentStreakDays
		case goalKind, goalCompleted, goalTarget, goalProgress
		case readingTimeEnabled, readingTimeUsedMinutes
		case readingTimeDailyLimitMinutes, readingTimeRemainingMinutes
		case readingTimeLockout, bedtimeEndMinutesFromMidnight
	}

	public init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		let activeMinutes = try container.decode(Int.self, forKey: .activeMinutes)
		let wordsRead = try container.decode(Int.self, forKey: .wordsRead)
		let currentStreakDays = try container.decode(Int.self, forKey: .currentStreakDays)
		let goalCompleted = try container.decode(Int.self, forKey: .goalCompleted)
		let goalTarget = try container.decode(Int.self, forKey: .goalTarget)
		let decodedKind = try container.decodeIfPresent(WidgetReadingGoalKind.self, forKey: .goalKind)
		let decodedProgress = try container.decodeIfPresent(Double.self, forKey: .goalProgress)
		let readingTimeEnabled = try container.decodeIfPresent(Bool.self, forKey: .readingTimeEnabled) ?? false
		let readingTimeUsedMinutes = try container.decodeIfPresent(Int.self, forKey: .readingTimeUsedMinutes) ?? 0
		let readingTimeDailyLimitMinutes = try container.decodeIfPresent(Int.self, forKey: .readingTimeDailyLimitMinutes)
		let readingTimeRemainingMinutes = try container.decodeIfPresent(Int.self, forKey: .readingTimeRemainingMinutes)
		let readingTimeLockout = try container.decodeIfPresent(WidgetReadingTimeLockoutReason.self, forKey: .readingTimeLockout) ?? .none
		let bedtimeEndMinutesFromMidnight = try container.decodeIfPresent(Int.self, forKey: .bedtimeEndMinutesFromMidnight)

		self.init(
			activeMinutes: activeMinutes,
			wordsRead: wordsRead,
			currentStreakDays: currentStreakDays,
			goalKind: decodedKind,
			goalCompleted: goalCompleted,
			goalTarget: goalTarget,
			goalProgress: decodedProgress,
			readingTimeEnabled: readingTimeEnabled,
			readingTimeUsedMinutes: readingTimeUsedMinutes,
			readingTimeDailyLimitMinutes: readingTimeDailyLimitMinutes,
			readingTimeRemainingMinutes: readingTimeRemainingMinutes,
			readingTimeLockout: readingTimeLockout,
			bedtimeEndMinutesFromMidnight: bedtimeEndMinutesFromMidnight
		)
	}

	private static func inferredGoalKind(forTarget target: Int) -> WidgetReadingGoalKind {
		guard target > 0 else { return .none }
		return target <= 1_000 ? .works : .words
	}
}

public struct WidgetWorkItem: Codable, Equatable, Identifiable, Sendable {
	public var id: String { articleID }
	public let articleID: String
	public let title: String
	public let author: String
	public let primaryFandom: String
	public let wordCount: Int
	/// Integer percentage `[0, 100]` to avoid micro-scroll reload churn.
	public let readPercent: Int
	public let lastOpenedDate: Date?

	// AO3 2x2 Blurb Icon Grid fields
	public let rating: String
	public let category: String
	public let hasArchiveWarning: Bool
	public let isComplete: Bool
	public let tags: [String]
	public let styledTags: [WidgetStyledTag]
	public let yearsAgo: Int?
	public let anniversaryKind: String?
	public let summary: String?
	public let chapterText: String?
	public let updatedDateText: String?
	public let isLiked: Bool
	public let isInReadLater: Bool

	public var deepLinkURL: URL? {
		var comps = URLComponents()
		comps.scheme = "nectar"
		comps.host = "article"
		comps.path = "/\(articleID)"
		return comps.url
	}

	public init(
		articleID: String,
		title: String,
		author: String,
		primaryFandom: String,
		wordCount: Int,
		readPercent: Int,
		lastOpenedDate: Date?,
		rating: String = "NR",
		category: String = "Gen",
		hasArchiveWarning: Bool = false,
		isComplete: Bool = true,
		tags: [String] = [],
		styledTags: [WidgetStyledTag] = [],
		yearsAgo: Int? = nil,
		anniversaryKind: String? = nil,
		summary: String? = nil,
		chapterText: String? = nil,
		updatedDateText: String? = nil,
		isLiked: Bool = false,
		isInReadLater: Bool = false
	) {
		self.articleID = articleID
		self.title = title
		self.author = author
		self.primaryFandom = primaryFandom
		self.wordCount = wordCount
		self.readPercent = readPercent
		self.lastOpenedDate = lastOpenedDate
		self.rating = rating
		self.category = category
		self.hasArchiveWarning = hasArchiveWarning
		self.isComplete = isComplete
		self.tags = tags
		self.styledTags = styledTags
		self.yearsAgo = yearsAgo
		self.anniversaryKind = anniversaryKind
		self.summary = summary
		self.chapterText = chapterText
		self.updatedDateText = updatedDateText
		self.isLiked = isLiked
		self.isInReadLater = isInReadLater
	}

	public func toggling(isLiked: Bool? = nil, isInReadLater: Bool? = nil) -> WidgetWorkItem {
		WidgetWorkItem(
			articleID: articleID,
			title: title,
			author: author,
			primaryFandom: primaryFandom,
			wordCount: wordCount,
			readPercent: readPercent,
			lastOpenedDate: lastOpenedDate,
			rating: rating,
			category: category,
			hasArchiveWarning: hasArchiveWarning,
			isComplete: isComplete,
			tags: tags,
			styledTags: styledTags,
			yearsAgo: yearsAgo,
			anniversaryKind: anniversaryKind,
			summary: summary,
			chapterText: chapterText,
			updatedDateText: updatedDateText,
			isLiked: isLiked ?? self.isLiked,
			isInReadLater: isInReadLater ?? self.isInReadLater
		)
	}
}

public struct WidgetHeatmapDay: Codable, Equatable, Identifiable, Sendable {
	public var id: String { dateISO }
	public let dateISO: String
	public let words: Int
	public let level: Int // 0...4

	public init(dateISO: String, words: Int, level: Int) {
		self.dateISO = dateISO
		self.words = words
		self.level = level
	}
}

public struct WidgetFandomStat: Codable, Equatable, Identifiable, Sendable {
	public var id: String { name }
	public let name: String
	public let words: Int
	public let works: Int

	public init(name: String, words: Int, works: Int) {
		self.name = name
		self.words = words
		self.works = works
	}
}

public struct WidgetRelationshipStat: Codable, Equatable, Identifiable, Sendable {
	public var id: String { name }
	public let name: String
	public let words: Int
	public let works: Int
	public let isRomantic: Bool

	public init(name: String, words: Int, works: Int, isRomantic: Bool) {
		self.name = name
		self.words = words
		self.works = works
		self.isRomantic = isRomantic
	}
}

public struct WidgetMonthlyStat: Codable, Equatable, Identifiable, Sendable {
	public var id: Int { monthIndex }
	public let monthIndex: Int // 1...12
	public let label: String
	public let words: Int

	public init(monthIndex: Int, label: String, words: Int) {
		self.monthIndex = monthIndex
		self.label = label
		self.words = words
	}
}

public struct WidgetInsightsSnapshot: Codable, Equatable, Sendable {
	public let wordsPerHour: Double
	public let activeSeconds: Double
	public let heatmapDays: [WidgetHeatmapDay]
	public let topFandoms: [WidgetFandomStat]
	public let topRelationships: [WidgetRelationshipStat]
	public let monthlyWords: [WidgetMonthlyStat]

	public init(
		wordsPerHour: Double,
		activeSeconds: Double = 0,
		heatmapDays: [WidgetHeatmapDay],
		topFandoms: [WidgetFandomStat],
		topRelationships: [WidgetRelationshipStat],
		monthlyWords: [WidgetMonthlyStat]
	) {
		self.wordsPerHour = wordsPerHour
		self.activeSeconds = activeSeconds
		self.heatmapDays = heatmapDays
		self.topFandoms = topFandoms
		self.topRelationships = topRelationships
		self.monthlyWords = monthlyWords
	}
}

public struct WidgetSentenceItem: Codable, Equatable, Identifiable, Sendable {
	public let id: String
	public let articleID: String
	public let title: String
	public let author: String
	public let sentence: String
	public let highlightStartUTF16: Int?
	public let highlightLengthUTF16: Int?
	public let colorKey: String
	public let annotationID: String?
	public let offsetUTF16: Int
	public let sourceLabel: String?

	public var deepLinkURL: URL? {
		var comps = URLComponents()
		comps.scheme = "nectar"
		comps.host = "article"
		comps.path = "/\(articleID)"
		if let annotationID, !annotationID.isEmpty {
			comps.queryItems = [URLQueryItem(name: "annotation", value: annotationID)]
		}
		return comps.url
	}

	public init(
		id: String,
		articleID: String,
		title: String,
		author: String,
		sentence: String,
		highlightStartUTF16: Int?,
		highlightLengthUTF16: Int?,
		colorKey: String,
		annotationID: String?,
		offsetUTF16: Int,
		sourceLabel: String? = nil
	) {
		self.id = id
		self.articleID = articleID
		self.title = title
		self.author = author
		self.sentence = sentence
		self.highlightStartUTF16 = highlightStartUTF16
		self.highlightLengthUTF16 = highlightLengthUTF16
		self.colorKey = colorKey
		self.annotationID = annotationID
		self.offsetUTF16 = offsetUTF16
		self.sourceLabel = sourceLabel
	}
}

public struct WidgetTagItem: Codable, Equatable, Identifiable, Sendable {
	public var id: String { tag.lowercased() }
	public let tag: String
	public let workCount: Int
	public let sampleTitles: [String]

	public var deepLinkURL: URL? {
		var comps = URLComponents()
		comps.scheme = "nectar"
		comps.host = "search"
		comps.queryItems = [URLQueryItem(name: "tag", value: tag)]
		return comps.url
	}

	public init(tag: String, workCount: Int, sampleTitles: [String] = []) {
		self.tag = tag
		self.workCount = workCount
		self.sampleTitles = sampleTitles
	}
}

// MARK: - Pending Widget Actions (App Group Queue)

public enum WidgetActionKind: String, Codable, Sendable {
	case toggleLike
	case toggleReadLater
}

public struct WidgetPendingAction: Codable, Equatable, Identifiable, Sendable {
	public let id: UUID
	public let action: WidgetActionKind
	public let articleID: String
	public let createdAt: Date

	public init(id: UUID = UUID(), action: WidgetActionKind, articleID: String, createdAt: Date = Date()) {
		self.id = id
		self.action = action
		self.articleID = articleID
		self.createdAt = createdAt
	}
}

// MARK: - Selection, Schedule & Heatmap Math

public struct WidgetTimelineSchedule: Equatable, Sendable {
	public let entryDates: [Date]
	public let reloadAfter: Date

	public init(entryDates: [Date], reloadAfter: Date) {
		self.entryDates = entryDates
		self.reloadAfter = reloadAfter
	}
}

public enum WidgetSelectionMath {

	public static func dailySeed(for date: Date = Date(), calendar: Calendar = .current) -> Int {
		let year = calendar.component(.year, from: date)
		let day = calendar.ordinality(of: .day, in: .year, for: date) ?? 1
		return max(0, (year * 366) + day)
	}

	public static func bucketedSeed(
		for date: Date = Date(),
		cadence: WidgetRotationCadence,
		calendar: Calendar = .current
	) -> Int {
		switch cadence {
		case .manualOnly:
			return 0
		case .daily:
			return dailySeed(for: date, calendar: calendar)
		case .hourly, .every4Hours, .every12Hours:
			let interval = cadence.intervalHours ?? 24
			let bucketsPerDay = max(1, 24 / interval)
			let hour = calendar.component(.hour, from: date)
			let bucket = hour / interval
			let daySeed = dailySeed(for: date, calendar: calendar)
			return max(0, (daySeed * bucketsPerDay) + bucket)
		}
	}

	public static func timelineSchedule(
		from now: Date = Date(),
		cadence: WidgetRotationCadence,
		calendar: Calendar = .current
	) -> WidgetTimelineSchedule {
		let startOfToday = calendar.startOfDay(for: now)
		let nextMidnight = calendar.date(byAdding: .day, value: 1, to: startOfToday)
			?? now.addingTimeInterval(86_400)

		switch cadence {
		case .manualOnly, .daily:
			return WidgetTimelineSchedule(entryDates: [now], reloadAfter: nextMidnight)
		case .hourly, .every4Hours, .every12Hours:
			let step = cadence.intervalHours ?? 24
			let boundaryCount = max(1, 24 / step)
			let currentHour = calendar.component(.hour, from: now)
			let nextAlignedHour = ((currentHour / step) + 1) * step
			var cursor = calendar.date(byAdding: .hour, value: nextAlignedHour, to: startOfToday)
				?? now.addingTimeInterval(Double(step) * 3_600)
			while cursor <= now {
				cursor = calendar.date(byAdding: .hour, value: step, to: cursor)
					?? cursor.addingTimeInterval(Double(step) * 3_600)
			}

			var dates: [Date] = [now]
			dates.reserveCapacity(boundaryCount + 1)
			for _ in 0..<boundaryCount {
				dates.append(cursor)
				cursor = calendar.date(byAdding: .hour, value: step, to: cursor)
					?? cursor.addingTimeInterval(Double(step) * 3_600)
			}
			return WidgetTimelineSchedule(entryDates: dates, reloadAfter: cursor)
		}
	}

	public static func saltedSeed(baseSeed: Int, salt: String) -> Int {
		var hash: UInt64 = 14_695_981_039_346_656_037
		for byte in salt.utf8 {
			hash ^= UInt64(byte)
			hash = hash &* 1_099_511_628_211
		}
		let mixed = UInt64(max(0, baseSeed)) &+ (hash % 1_000_003)
		return Int(mixed % UInt64(Int.max / 2))
	}

	public static func indexedPosition(count: Int, seed: Int, cursor: Int) -> Int? {
		guard count > 0 else { return nil }
		let raw = (seed + cursor) % count
		return raw >= 0 ? raw : (raw + count)
	}

	public static func stableRank(seed: Int, key: String) -> UInt64 {
		var hash: UInt64 = 14_695_981_039_346_656_037
		for byte in "\(seed):\(key)".utf8 {
			hash ^= UInt64(byte)
			hash = hash &* 1_099_511_628_211
		}
		return hash
	}

	public static func selectStableItem<T>(
		from items: [T],
		seed: Int,
		cursor: Int,
		key: (T) -> String
	) -> T? {
		guard !items.isEmpty else { return nil }
		let ranked = items.sorted { lhs, rhs in
			let lhsKey = key(lhs)
			let rhsKey = key(rhs)
			let lhsRank = stableRank(seed: seed, key: lhsKey)
			let rhsRank = stableRank(seed: seed, key: rhsKey)
			if lhsRank == rhsRank { return lhsKey < rhsKey }
			return lhsRank < rhsRank
		}
		let normalized = cursor % ranked.count
		let index = normalized >= 0 ? normalized : (normalized + ranked.count)
		return ranked[index]
	}

	/// Selects an item and pins its identity for `(seed, cursor)` so background pool
	/// refreshes do not shift the displayed item until the cadence bucket or manual cursor changes.
	public static func selectPinnedOrStableItem<T>(
		from items: [T],
		seed: Int,
		cursor: Int,
		cursorKey: String,
		persistPin: Bool = true,
		userDefaults: UserDefaults? = nil,
		key: (T) -> String
	) -> T? {
		guard !items.isEmpty else { return nil }
		if let pinned = WidgetSnapshotStore.pinnedSelection(forKey: cursorKey, userDefaults: userDefaults),
		   pinned.seed == seed,
		   pinned.cursor == cursor,
		   let match = items.first(where: { key($0) == pinned.itemID }) {
			return match
		}
		guard let chosen = selectStableItem(from: items, seed: seed, cursor: cursor, key: key) else {
			return nil
		}
		if persistPin {
			WidgetSnapshotStore.setPinnedSelection(
				WidgetPinnedSelection(seed: seed, cursor: cursor, itemID: key(chosen)),
				forKey: cursorKey,
				userDefaults: userDefaults
			)
		}
		return chosen
	}
}

public struct WidgetPinnedSelection: Codable, Equatable, Sendable {
	public let seed: Int
	public let cursor: Int
	public let itemID: String

	public init(seed: Int, cursor: Int, itemID: String) {
		self.seed = seed
		self.cursor = cursor
		self.itemID = itemID
	}
}

public struct WidgetHeatmapMonthTick: Equatable, Sendable {
	public let weekIndex: Int
	public let label: String

	public init(weekIndex: Int, label: String) {
		self.weekIndex = weekIndex
		self.label = label
	}
}

public enum WidgetHeatmapLayout {

	public static func monthTicks(
		for days: [WidgetHeatmapDay],
		weekCount: Int = WidgetAppGroup.heatmapWeekCount,
		minWeekGap: Int = 3,
		calendar: Calendar = .current
	) -> [WidgetHeatmapMonthTick] {
		guard weekCount > 0 else { return [] }
		let symbols = calendar.shortMonthSymbols
		var ticks: [WidgetHeatmapMonthTick] = []
		var lastMonth = -1
		var lastLabeledWeek = -minWeekGap

		for week in 0..<weekCount {
			let idx = week * 7
			guard idx < days.count else { break }
			let parts = days[idx].dateISO.split(separator: "-")
			guard parts.count >= 2, let month = Int(parts[1]), (1...12).contains(month) else {
				continue
			}
			if month != lastMonth {
				if week - lastLabeledWeek >= minWeekGap {
					let label = symbols.indices.contains(month - 1) ? symbols[month - 1] : "\(month)"
					ticks.append(WidgetHeatmapMonthTick(weekIndex: week, label: label))
					lastLabeledWeek = week
				}
				lastMonth = month
			}
		}
		return ticks
	}
}

public enum WidgetFormatting {

	public static func duration(minutes: Int) -> String {
		let clamped = max(0, minutes)
		if clamped < 60 { return "\(clamped)m" }
		let hours = clamped / 60
		let mins = clamped % 60
		return mins == 0 ? "\(hours)h" : "\(hours)h \(mins)m"
	}
}

public struct WidgetErrorRecord: Codable, Equatable, Sendable {
	public let timestamp: Date
	public let operation: String
	public let message: String

	public init(timestamp: Date = Date(), operation: String, message: String) {
		self.timestamp = timestamp
		self.operation = operation
		self.message = message
	}
}

// MARK: - App Group Snapshot & Action Store

public enum WidgetSnapshotStore {

	private static let logger = Logger(subsystem: "com.kyrielie.nectar.widgets", category: "snapshot")
	private static let cursorLock = NSLock()
	private static let actionLock = NSLock()
	private static let errorLock = NSLock()
	private static let maxErrorRecords = 50

	private static var isRunningTests: Bool {
		ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
			|| ProcessInfo.processInfo.environment["XCTestBundlePath"] != nil
			|| ProcessInfo.processInfo.environment["XCTestSessionIdentifier"] != nil
			|| NSClassFromString("XCTestCase") != nil
	}

	public static var cursorDefaults: UserDefaults {
		if isRunningTests {
			return UserDefaults(suiteName: "com.kyrielie.nectar.test-widget-cursor") ?? .standard
		}
		return UserDefaults(suiteName: WidgetAppGroup.resolvedGroupIdentifier) ?? .standard
	}

	public static func load(
		from url: URL? = WidgetAppGroup.snapshotURL,
		errorsURL: URL? = WidgetAppGroup.errorLogURL
	) -> WidgetSnapshot? {
		guard let url else { return nil }
		guard let data = try? coordinateRead(at: url, { try Data(contentsOf: $0) }) else {
			return nil
		}
		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601
		do {
			return try decoder.decode(WidgetSnapshot.self, from: data)
		} catch {
			let message = String(describing: error)
			logger.error("Failed to decode widget_snapshot.json: \(message, privacy: .public)")
			recordError(operation: "Decoding widget snapshot", message: message, errorsURL: errorsURL)
			return nil
		}
	}

	public static func save(_ snapshot: WidgetSnapshot, to url: URL? = WidgetAppGroup.snapshotURL) throws {
		guard let url else {
			throw NSError(
				domain: "com.kyrielie.nectar.widgets",
				code: 1,
				userInfo: [
					NSLocalizedDescriptionKey: "Widget App Group container is unavailable for \(WidgetAppGroup.resolvedGroupIdentifier)."
				]
			)
		}
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		let data = try encoder.encode(snapshot)
		try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
		try coordinateWrite(at: url) { coordinatedURL in
			try data.write(to: coordinatedURL, options: [.atomic])
		}
	}

	/// Appends a widget-extension diagnostic record to the shared App Group container
	/// so the host app can relay it into ErrorLog on next foreground.
	public static func recordError(
		operation: String,
		message: String,
		errorsURL: URL? = WidgetAppGroup.errorLogURL
	) {
		errorLock.lock()
		defer { errorLock.unlock() }
		guard let errorsURL else { return }
		var records = decodeErrorRecords(from: errorsURL)
		records.append(WidgetErrorRecord(operation: operation, message: message))
		if records.count > maxErrorRecords {
			records = Array(records.suffix(maxErrorRecords))
		}
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		if let data = try? encoder.encode(records) {
			try? FileManager.default.createDirectory(at: errorsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
			try? data.write(to: errorsURL, options: [.atomic])
		}
	}

	/// Reads and clears all queued widget-extension errors for the host app to record in ErrorLog.
	public static func drainErrors(from errorsURL: URL? = WidgetAppGroup.errorLogURL) -> [WidgetErrorRecord] {
		errorLock.lock()
		defer { errorLock.unlock() }
		guard let errorsURL else { return [] }
		let records = decodeErrorRecords(from: errorsURL)
		if !records.isEmpty {
			try? FileManager.default.removeItem(at: errorsURL)
		}
		return records
	}

	public static func cursor(forKey key: String, userDefaults: UserDefaults? = nil) -> Int {
		let defaults = userDefaults ?? cursorDefaults
		cursorLock.lock()
		defer { cursorLock.unlock() }
		return defaults.integer(forKey: key)
	}

	@discardableResult
	public static func incrementCursor(forKey key: String, by step: Int = 1, userDefaults: UserDefaults? = nil) -> Int {
		let defaults = userDefaults ?? cursorDefaults
		cursorLock.lock()
		defer { cursorLock.unlock() }
		let next = defaults.integer(forKey: key) + step
		defaults.set(next, forKey: key)
		return next
	}

	public static func pinnedSelection(forKey key: String, userDefaults: UserDefaults? = nil) -> WidgetPinnedSelection? {
		let defaults = userDefaults ?? cursorDefaults
		cursorLock.lock()
		defer { cursorLock.unlock() }
		guard let data = defaults.data(forKey: pinnedKey(for: key)) else { return nil }
		return try? JSONDecoder().decode(WidgetPinnedSelection.self, from: data)
	}

	public static func setPinnedSelection(_ selection: WidgetPinnedSelection, forKey key: String, userDefaults: UserDefaults? = nil) {
		let defaults = userDefaults ?? cursorDefaults
		cursorLock.lock()
		defer { cursorLock.unlock() }
		if let data = try? JSONEncoder().encode(selection) {
			defaults.set(data, forKey: pinnedKey(for: key))
		}
	}

	public static func clearPinnedSelection(forKey key: String, userDefaults: UserDefaults? = nil) {
		let defaults = userDefaults ?? cursorDefaults
		cursorLock.lock()
		defer { cursorLock.unlock() }
		defaults.removeObject(forKey: pinnedKey(for: key))
	}

	private static func pinnedKey(for key: String) -> String {
		"\(key).pinned"
	}

	/// Appends a pending widget mutation and optimistically patches `widget_snapshot.json`
	/// so interactive widget toggles update immediately without opening SQLite in the extension.
	/// Coordinates `actionsURL` and `snapshotURL` sequentially to avoid nested-lock deadlocks.
	@discardableResult
	public static func enqueuePendingAction(
		_ action: WidgetPendingAction,
		actionsURL: URL? = WidgetAppGroup.pendingActionsURL,
		snapshotURL: URL? = WidgetAppGroup.snapshotURL
	) -> Bool {
		actionLock.lock()
		defer { actionLock.unlock() }

		if let actionsURL {
			try? FileManager.default.createDirectory(at: actionsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
			try? coordinateWrite(at: actionsURL) { coordinatedURL in
				var existing = decodePendingActions(from: coordinatedURL)
				existing.append(action)
				let encoder = JSONEncoder()
				encoder.dateEncodingStrategy = .iso8601
				let data = try encoder.encode(existing)
				try data.write(to: coordinatedURL, options: [.atomic])
			}
		}

		if let snapshot = load(from: snapshotURL) {
			let patched = applyOptimistic(action: action, to: snapshot)
			try? save(patched, to: snapshotURL)
		}
		return true
	}

	/// Reads and atomically clears all queued widget actions for the host app to commit.
	public static func drainPendingActions(from actionsURL: URL? = WidgetAppGroup.pendingActionsURL) -> [WidgetPendingAction] {
		actionLock.lock()
		defer { actionLock.unlock() }

		guard let actionsURL else { return [] }
		var drained: [WidgetPendingAction] = []
		try? coordinateWrite(at: actionsURL) { coordinatedURL in
			let actions = decodePendingActions(from: coordinatedURL)
			if !actions.isEmpty {
				try? FileManager.default.removeItem(at: coordinatedURL)
			}
			drained = actions
		}
		return drained
	}

	private static func coordinateRead<T>(at url: URL, _ body: (URL) throws -> T) throws -> T {
		var coordinatorError: NSError?
		var result: Result<T, Error>?
		let coordinator = NSFileCoordinator(filePresenter: nil)
		coordinator.coordinate(readingItemAt: url, options: [.withoutChanges], error: &coordinatorError) { coordinatedURL in
			result = Result { try body(coordinatedURL) }
		}
		if let coordinatorError { throw coordinatorError }
		return try result!.get()
	}

	private static func coordinateWrite<T>(at url: URL, _ body: (URL) throws -> T) throws -> T {
		var coordinatorError: NSError?
		var result: Result<T, Error>?
		let coordinator = NSFileCoordinator(filePresenter: nil)
		coordinator.coordinate(writingItemAt: url, options: [.forReplacing], error: &coordinatorError) { coordinatedURL in
			result = Result { try body(coordinatedURL) }
		}
		if let coordinatorError { throw coordinatorError }
		return try result!.get()
	}

	public static func applyOptimistic(action: WidgetPendingAction, to snapshot: WidgetSnapshot) -> WidgetSnapshot {
		func patch(_ items: [WidgetWorkItem]) -> [WidgetWorkItem] {
			items.map { item in
				guard item.articleID == action.articleID else { return item }
				switch action.action {
				case .toggleLike:
					return item.toggling(isLiked: !item.isLiked)
				case .toggleReadLater:
					return item.toggling(isInReadLater: !item.isInReadLater)
				}
			}
		}
		let patchedAnniversaries = snapshot.anniversaryWorksByMonthDay.mapValues(patch)
		return WidgetSnapshot(
			schemaVersion: snapshot.schemaVersion,
			generatedAt: Date(),
			libraryName: snapshot.libraryName,
			theme: snapshot.theme,
			today: snapshot.today,
			currentlyReading: patch(snapshot.currentlyReading),
			insights: snapshot.insights,
			sentences: snapshot.sentences,
			readLaterPool: patch(snapshot.readLaterPool),
			freeformTags: snapshot.freeformTags,
			anniversaryWorksByMonthDay: patchedAnniversaries
		)
	}

	private static func decodePendingActions(from url: URL) -> [WidgetPendingAction] {
		guard let data = try? Data(contentsOf: url) else { return [] }
		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601
		return (try? decoder.decode([WidgetPendingAction].self, from: data)) ?? []
	}

	private static func decodeErrorRecords(from url: URL) -> [WidgetErrorRecord] {
		guard let data = try? Data(contentsOf: url) else { return [] }
		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601
		return (try? decoder.decode([WidgetErrorRecord].self, from: data)) ?? []
	}
}
