//
//  AmbrosiaFeedPreferences.swift
//  Account
//
//  User preferences governing how Nectar fetches Ambrosia LAN feeds and
//  pre-caches full book HTML over the local network.
//

import Foundation
import AO3Kit
import ArticlesDatabase

public enum AmbrosiaFeedMode: String, CaseIterable, Sendable {
	/// Lightweight metadata-only catalog (`?mode=summary`) paired with
	/// on-demand or LAN background fetching of `/book/<calibre_id>.html`.
	case summary
	/// Legacy inline-HTML catalog (`?mode=full`, bounded on the server).
	case full
}

public enum AmbrosiaFeedPreferences {

	private static let feedModeKey = "ambrosiaFeedMode"
	private static let lanAutoPrefetchKey = "ambrosiaLANAutoPrefetchEnabled"

	public static var feedMode: AmbrosiaFeedMode {
		get {
			let store = NectarAppGroupUserDefaults.store
			guard let raw = store.string(forKey: feedModeKey),
			      let mode = AmbrosiaFeedMode(rawValue: raw) else {
				return .summary
			}
			return mode
		}
		set {
			NectarAppGroupUserDefaults.store.set(newValue.rawValue, forKey: feedModeKey)
		}
	}

	public static var lanAutoPrefetchEnabled: Bool {
		get {
			let store = NectarAppGroupUserDefaults.store
			guard store.object(forKey: lanAutoPrefetchKey) != nil else {
				return true
			}
			return store.bool(forKey: lanAutoPrefetchKey)
		}
		set {
			NectarAppGroupUserDefaults.store.set(newValue, forKey: lanAutoPrefetchKey)
		}
	}
}
