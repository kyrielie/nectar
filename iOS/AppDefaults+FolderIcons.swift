//
//  AppDefaults+FolderIcons.swift
//  Nectar
//

import Foundation
import Account

extension Notification.Name {
	static let folderCustomIconsDidChange = Notification.Name("FolderCustomIconsDidChange")
}

extension AppDefaults {

	var lastImportManualShelfFeedID: String? {
		get { AppDefaults.string(for: Key.lastImportManualShelfFeedID) }
		set { AppDefaults.setString(for: Key.lastImportManualShelfFeedID, newValue) }
	}

	var folderCustomIcons: [String: CustomIcon] {
		get {
			guard let data = AppDefaults.store.data(forKey: Key.folderCustomIcons) else {
				return [:]
			}
			return (try? JSONDecoder().decode([String: CustomIcon].self, from: data)) ?? [:]
		}
		set {
			if newValue.isEmpty {
				AppDefaults.store.removeObject(forKey: Key.folderCustomIcons)
			} else if let data = try? JSONEncoder().encode(newValue) {
				AppDefaults.store.set(data, forKey: Key.folderCustomIcons)
			}
			NotificationCenter.default.post(name: .folderCustomIconsDidChange, object: nil)
		}
	}

	static func folderIconKey(for pathNames: [String]) -> String {
		pathNames.joined(separator: "\u{1}")
	}

	@MainActor
	func customIcon(for folder: Folder) -> CustomIcon? {
		let key = Self.folderIconKey(for: folder.pathNames)
		return folderCustomIcons[key]
	}

	@MainActor
	func setCustomIcon(_ icon: CustomIcon?, for folder: Folder) {
		let key = Self.folderIconKey(for: folder.pathNames)
		var dict = folderCustomIcons
		dict[key] = icon
		folderCustomIcons = dict
	}

	func migrateFolderIconPaths(from oldPathNames: [String], to newPathNames: [String]?) {
		let oldPrefix = Self.folderIconKey(for: oldPathNames)
		var dict = folderCustomIcons
		var changed = false
		for (key, value) in dict {
			if key == oldPrefix || key.hasPrefix(oldPrefix + "\u{1}") {
				dict.removeValue(forKey: key)
				if let newPathNames {
					let newPrefix = Self.folderIconKey(for: newPathNames)
					let suffix = String(key.dropFirst(oldPrefix.count))
					dict[newPrefix + suffix] = value
				}
				changed = true
			}
		}
		if changed {
			folderCustomIcons = dict
		}
	}
}
