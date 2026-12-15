//
//  FullTextSearchPreference.swift
//  AO3Kit
//
//  Default-on preference controlling whether the SQLite FTS5 `search`
//  virtual table is maintained inside `DB.sqlite3`. Stored in
//  `NectarAppGroupUserDefaults.store` so `Account` can read it without
//  depending on the iOS app target, and backed up via
//  `AppDefaults.appGroupBackupEligibleKeys`.
//

import Foundation

public extension Notification.Name {
	static let fullTextSearchSettingDidChange = Notification.Name("fullTextSearchSettingDidChange")
}

public enum FullTextSearchPreference {

	private static let key = "fullTextSearchEnabled"

	private static var store: UserDefaults { NectarAppGroupUserDefaults.store }

	/// On by default when the key has never been written.
	public static var isEnabled: Bool {
		get {
			if store.object(forKey: key) == nil {
				return true
			}
			return store.bool(forKey: key)
		}
		set {
			let previous = isEnabled
			store.set(newValue, forKey: key)
			if previous != newValue {
				NotificationCenter.default.post(name: .fullTextSearchSettingDidChange, object: nil)
			}
		}
	}
}
