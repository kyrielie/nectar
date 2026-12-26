import AO3Kit
import ArticlesDatabase
import BackupRestore
import Foundation

extension AppDefaults: BackupSettingsStoring {

	/// Person-facing preferences that live in `NectarAppGroupUserDefaults.store` (the app-group
	/// suite) rather than `AppDefaults.store`, because modules that cannot depend on the app
	/// target read them. Each key is private to its preference type, so the strings are repeated
	/// here; `AppDefaultsBackupTests` round-trips every one through its preference type so a
	/// rename there fails the test instead of silently dropping the setting from backups.
	///
	/// Deliberately not listed: `ao3SessionLastEnded*` (session bookkeeping, tied to credentials
	/// that are never backed up) and `ambrosiaSQLiteTransferWalkState.*` (in-flight transfer
	/// state). Activity history recording preferences live in `UserDefaults.standard`
	/// (via `ActivityEventsTable`) and are listed in `activityBackupEligibleKeys` below.
	static let appGroupBackupEligibleKeys: [String] = [
		"ao3KudosOnLikeEnabled", // AO3KudosOnLikePreference
		"ao3PrefetchNewWorksEnabled", // AO3PrefetchNewWorksPreference
		"ao3PrefaceRefetchInterval", // AO3PrefaceRefetchPreference
		"ambrosiaAO3StatsUpdatesEnabled", // AmbrosiaAO3NetworkPreference
		"ambrosiaFeedMode", // AmbrosiaFeedPreferences.feedMode
		"ambrosiaLANAutoPrefetchEnabled", // AmbrosiaFeedPreferences.lanAutoPrefetchEnabled
		"fullTextSearchEnabled" // FullTextSearchPreference
	]

	/// Widget configuration preferences stored in `WidgetPreferences.userDefaults`
	/// (`UserDefaults.standard` in production). Cursor keys (`widget.*Cursor*`)
	/// are intentionally omitted because they are ephemeral rotation state.
	static let widgetBackupEligibleKeys: [String] = [
		WidgetAppGroup.defaultStyleKey,
		WidgetAppGroup.ratingCeilingKey,
		"widget.bookPool",
		"widget.onThisDayOnly",
		"widget.quoteField",
		"widget.tagMode",
		"widget.tagMaxWorkCount",
		"widget.rotationCadence",
		"widget.sentencePaperStyle",
		"widget.sentenceFontStyle",
		"widget.sentenceAlignment",
		"widget.sentenceTextSize",
		"widget.tagPillStyle"
	]

	/// Activity history recording toggles stored in `UserDefaults.standard`
	/// by `ActivityEventsTable`.
	static let activityBackupEligibleKeys: [String] = [
		ActivityEventsTable.recordActivityKey,
		ActivityEventsTable.recordSearchKey
	]

	var eligibleKeys: [String] {
		Self.backupEligibleKeys + Self.appGroupBackupEligibleKeys + Self.widgetBackupEligibleKeys + Self.activityBackupEligibleKeys
	}

	func object(forKey key: String) -> Any? { Self.backupStore(for: key).object(forKey: key) }

	func set(_ value: Any, forKey key: String) { Self.backupStore(for: key).set(value, forKey: key) }

	private static func backupStore(for key: String) -> UserDefaults {
		if appGroupBackupEligibleKeys.contains(key) {
			return NectarAppGroupUserDefaults.store
		}
		if widgetBackupEligibleKeys.contains(key) {
			return WidgetPreferences.userDefaults
		}
		if activityBackupEligibleKeys.contains(key) {
			return .standard
		}
		return store
	}
}
