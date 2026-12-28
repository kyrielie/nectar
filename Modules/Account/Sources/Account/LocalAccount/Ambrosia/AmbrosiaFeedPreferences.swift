//
//  AmbrosiaFeedPreferences.swift
//  Account
//
//  User preferences governing how Nectar pre-caches full book HTML from
//  Ambrosia v3 LAN feeds (`?mode=summary`) over the local network.
//

import Foundation
import AO3Kit
import ArticlesDatabase

public enum AmbrosiaFeedPreferences {

	private static let lanAutoPrefetchKey = "ambrosiaLANAutoPrefetchEnabled"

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
