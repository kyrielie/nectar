//
//  AppDefaults+TextReplacement.swift
//  Nectar
//

import Foundation
import AnnotationsKit

/// Global activation mode for automatic render-time text replacement.
enum TextReplacementMode: String, Codable, Sendable, CaseIterable, Hashable {
	case off
	case perWork
	case allWorks
}

extension AppDefaults {

	/// Global activation mode: `.off` (disabled everywhere), `.perWork`
	/// (opt-in via `textReplacementEnabledBookKeys`), or `.allWorks`
	/// (opt-out via `textReplacementDisabledBookKeys`).
	///
	/// Falls back to legacy `textReplacementApplyAutomatically` when unset so
	/// upgrades and older backups preserve prior state cleanly.
	var textReplacementMode: TextReplacementMode {
		get {
			if let raw = AppDefaults.string(for: Key.textReplacementMode),
			   let mode = TextReplacementMode(rawValue: raw) {
				return mode
			}
			return textReplacementApplyAutomatically ? .allWorks : .off
		}
		set {
			AppDefaults.setString(for: Key.textReplacementMode, newValue.rawValue)
			AppDefaults.setBool(for: Key.textReplacementApplyAutomatically, newValue == .allWorks)
			postTextReplacementSettingsDidChange()
		}
	}

	/// Legacy boolean alias retained for backup/restore compatibility.
	var textReplacementApplyAutomatically: Bool {
		get {
			return AppDefaults.bool(for: Key.textReplacementApplyAutomatically)
		}
		set {
			AppDefaults.setBool(for: Key.textReplacementApplyAutomatically, newValue)
			AppDefaults.setString(for: Key.textReplacementMode, (newValue ? TextReplacementMode.allWorks : .off).rawValue)
			postTextReplacementSettingsDidChange()
		}
	}

	/// Target quote normalization style (`original`, `double`, or `single`).
	/// Falls back to legacy `textReplacementQuoteConversionEnabled` when unset.
	var textReplacementQuoteStyle: TextReplacementQuoteStyle {
		get {
			if let raw = AppDefaults.string(for: Key.textReplacementQuoteStyle),
			   let style = TextReplacementQuoteStyle(rawValue: raw) {
				return style
			}
			return textReplacementQuoteConversionEnabled ? .double : .original
		}
		set {
			AppDefaults.setString(for: Key.textReplacementQuoteStyle, newValue.rawValue)
			AppDefaults.setBool(for: Key.textReplacementQuoteConversionEnabled, newValue == .double)
			postTextReplacementSettingsDidChange()
		}
	}

	/// Legacy boolean alias retained for backup/restore compatibility.
	var textReplacementQuoteConversionEnabled: Bool {
		get {
			return AppDefaults.bool(for: Key.textReplacementQuoteConversionEnabled)
		}
		set {
			AppDefaults.setBool(for: Key.textReplacementQuoteConversionEnabled, newValue)
			AppDefaults.setString(for: Key.textReplacementQuoteStyle, (newValue ? TextReplacementQuoteStyle.double : .original).rawValue)
			postTextReplacementSettingsDidChange()
		}
	}

	/// User-editable reader-insert placeholder table, seeded from
	/// `TextReplacementRuleTable.defaultReaderInsertTable` on first read.
	var textReplacementReaderInsertTable: TextReplacementRuleTable {
		get { AppDefaults.decode(TextReplacementRuleTable.self, key: Key.textReplacementReaderInsertTable, default: .defaultReaderInsertTable) }
		set {
			AppDefaults.encode(newValue, key: Key.textReplacementReaderInsertTable)
			postTextReplacementSettingsDidChange()
		}
	}

	/// Global user-added find/replace rules. Empty by default.
	var textReplacementCustomTable: TextReplacementRuleTable {
		get { AppDefaults.decode(TextReplacementRuleTable.self, key: Key.textReplacementCustomTable, default: TextReplacementRuleTable()) }
		set {
			AppDefaults.encode(newValue, key: Key.textReplacementCustomTable)
			postTextReplacementSettingsDidChange()
		}
	}

	/// Per-work replacement rule overrides, layered ahead of both global
	/// reader-insert and global custom rules at apply time.
	var textReplacementPerWorkOverride: TextReplacementPerWorkOverride {
		get { AppDefaults.decode(TextReplacementPerWorkOverride.self, key: Key.textReplacementPerWorkOverride, default: TextReplacementPerWorkOverride()) }
		set {
			AppDefaults.encode(newValue, key: Key.textReplacementPerWorkOverride)
			postTextReplacementSettingsDidChange()
		}
	}

	/// Book keys opted out of text replacement when `textReplacementMode == .allWorks`.
	/// Stored as a sorted array for deterministic settings backup output.
	var textReplacementDisabledBookKeys: Set<String> {
		get { Set(AppDefaults.decode([String].self, key: Key.textReplacementDisabledBookKeys, default: [])) }
		set {
			AppDefaults.encode(Array(newValue).sorted(), key: Key.textReplacementDisabledBookKeys)
			postTextReplacementSettingsDidChange()
		}
	}

	/// Book keys opted into text replacement when `textReplacementMode == .perWork`.
	/// Stored as a sorted array for deterministic settings backup output.
	var textReplacementEnabledBookKeys: Set<String> {
		get { Set(AppDefaults.decode([String].self, key: Key.textReplacementEnabledBookKeys, default: [])) }
		set {
			AppDefaults.encode(Array(newValue).sorted(), key: Key.textReplacementEnabledBookKeys)
			postTextReplacementSettingsDidChange()
		}
	}

	func isTextReplacementDisabled(forBookKey bookKey: String) -> Bool {
		textReplacementDisabledBookKeys.contains(bookKey)
	}

	func setTextReplacementDisabled(_ disabled: Bool, forBookKey bookKey: String) {
		var keys = textReplacementDisabledBookKeys
		if disabled {
			keys.insert(bookKey)
		} else {
			keys.remove(bookKey)
		}
		textReplacementDisabledBookKeys = keys
	}

	@discardableResult
	func toggleTextReplacementDisabled(forBookKey bookKey: String) -> Bool {
		let nextDisabled = !isTextReplacementDisabled(forBookKey: bookKey)
		setTextReplacementDisabled(nextDisabled, forBookKey: bookKey)
		return nextDisabled
	}

	func isTextReplacementEnabled(forBookKey bookKey: String) -> Bool {
		textReplacementEnabledBookKeys.contains(bookKey)
	}

	func setTextReplacementEnabled(_ enabled: Bool, forBookKey bookKey: String) {
		var keys = textReplacementEnabledBookKeys
		if enabled {
			keys.insert(bookKey)
		} else {
			keys.remove(bookKey)
		}
		textReplacementEnabledBookKeys = keys
	}

	/// Resolved effective enabled state for `bookKey` under the current `textReplacementMode`.
	func effectiveTextReplacementEnabled(forBookKey bookKey: String) -> Bool {
		switch textReplacementMode {
		case .off:
			return false
		case .perWork:
			return isTextReplacementEnabled(forBookKey: bookKey)
		case .allWorks:
			return !isTextReplacementDisabled(forBookKey: bookKey)
		}
	}

	/// Updates the per-work enabled state for `bookKey` in the active mode.
	/// No-op when `textReplacementMode == .off`.
	func setTextReplacementEnabledForWork(_ enabled: Bool, bookKey: String) {
		switch textReplacementMode {
		case .off:
			return
		case .perWork:
			setTextReplacementEnabled(enabled, forBookKey: bookKey)
		case .allWorks:
			setTextReplacementDisabled(!enabled, forBookKey: bookKey)
		}
	}

	/// Ghost-free list of book keys that have active-mode overrides or
	/// custom per-work rules. Inert keys from an inactive mode are excluded.
	var textReplacementOverriddenBookKeys: [String] {
		var keys = Set(textReplacementPerWorkOverride.allBookKeys)
		switch textReplacementMode {
		case .off:
			break
		case .perWork:
			keys.formUnion(textReplacementEnabledBookKeys)
		case .allWorks:
			keys.formUnion(textReplacementDisabledBookKeys)
		}
		return keys.sorted()
	}

	/// Resets per-work rules and the active-mode opt-in/opt-out state for `bookKey`.
	func resetTextReplacementOverride(forBookKey bookKey: String) {
		var override = textReplacementPerWorkOverride
		override.setTable(TextReplacementRuleTable(), forBookKey: bookKey)
		AppDefaults.encode(override, key: Key.textReplacementPerWorkOverride)

		switch textReplacementMode {
		case .off:
			break
		case .perWork:
			var enabled = textReplacementEnabledBookKeys
			enabled.remove(bookKey)
			AppDefaults.encode(Array(enabled).sorted(), key: Key.textReplacementEnabledBookKeys)
		case .allWorks:
			var disabled = textReplacementDisabledBookKeys
			disabled.remove(bookKey)
			AppDefaults.encode(Array(disabled).sorted(), key: Key.textReplacementDisabledBookKeys)
		}
		postTextReplacementSettingsDidChange()
	}

	private func postTextReplacementSettingsDidChange() {
		NotificationCenter.default.post(name: .textReplacementSettingsDidChange, object: self)
	}
}
