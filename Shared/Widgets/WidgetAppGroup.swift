//
//  WidgetAppGroup.swift
//  Nectar
//

import Foundation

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
			  let data = try? Data(contentsOf: executableURL, options: .mappedIfSafe) else {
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
