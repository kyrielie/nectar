//
//  TextReplacementPerWorkOverride.swift
//  Articles
//
//  Per-work replacement rule overrides keyed by `bookKey`, layered ahead of
//  global reader-insert and custom rules at apply time.
//

import Foundation

/// A user-editable map from `bookKey` to that work's own replacement rules,
/// layered ahead of global reader-insert and custom rules.
public struct TextReplacementPerWorkOverride: Codable, Sendable, Hashable {
	private var tablesByBookKey: [String: TextReplacementRuleTable]
	private var titlesByBookKey: [String: String]

	private enum CodingKeys: String, CodingKey {
		case tablesByBookKey
		case titlesByBookKey
	}

	public init(
		tablesByBookKey: [String: TextReplacementRuleTable] = [:],
		titlesByBookKey: [String: String] = [:]
	) {
		self.tablesByBookKey = tablesByBookKey
		self.titlesByBookKey = titlesByBookKey
	}

	public init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		self.tablesByBookKey = try container.decodeIfPresent([String: TextReplacementRuleTable].self, forKey: .tablesByBookKey) ?? [:]
		self.titlesByBookKey = try container.decodeIfPresent([String: String].self, forKey: .titlesByBookKey) ?? [:]
	}

	public func encode(to encoder: Encoder) throws {
		var container = encoder.container(keyedBy: CodingKeys.self)
		try container.encode(tablesByBookKey, forKey: .tablesByBookKey)
		if !titlesByBookKey.isEmpty {
			try container.encode(titlesByBookKey, forKey: .titlesByBookKey)
		}
	}

	/// Sorted list of all book keys that currently have non-empty override rules.
	public var allBookKeys: [String] {
		tablesByBookKey.keys.sorted()
	}

	/// The override table for `bookKey`, or nil if no override has been set.
	public func table(forBookKey bookKey: String?) -> TextReplacementRuleTable? {
		guard let bookKey else { return nil }
		return tablesByBookKey[bookKey]
	}

	/// Cached human-readable title for `bookKey`, if recorded when saving rules.
	public func title(forBookKey bookKey: String) -> String? {
		titlesByBookKey[bookKey]
	}

	/// Whether `bookKey` has a non-empty override table set.
	public func hasOverride(forBookKey bookKey: String?) -> Bool {
		table(forBookKey: bookKey) != nil
	}

	/// Records or clears a cached display title for `bookKey`.
	public mutating func setTitle(_ title: String?, forBookKey bookKey: String) {
		let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
		if trimmed.isEmpty {
			titlesByBookKey.removeValue(forKey: bookKey)
		} else {
			titlesByBookKey[bookKey] = trimmed
		}
	}

	/// Sets `bookKey`'s override table. A table with an empty `rules` array
	/// clears the entry (and its cached title) entirely.
	public mutating func setTable(_ table: TextReplacementRuleTable, forBookKey bookKey: String, title: String? = nil) {
		if table.rules.isEmpty {
			tablesByBookKey.removeValue(forKey: bookKey)
			titlesByBookKey.removeValue(forKey: bookKey)
		} else {
			tablesByBookKey[bookKey] = table
			if let title {
				setTitle(title, forBookKey: bookKey)
			}
		}
	}

	/// Prepends `bookKey`'s per-work override ahead of `global` reader-insert rules.
	public func mergedReaderInsertTable(forBookKey bookKey: String?, global: TextReplacementRuleTable) -> TextReplacementRuleTable {
		guard let overrideTable = table(forBookKey: bookKey) else { return global }
		return TextReplacementRuleTable(rules: overrideTable.rules + global.rules)
	}

	/// Prepends `bookKey`'s per-work override ahead of both global reader-insert
	/// and global custom rule tables so earlier per-work rules win on overlap.
	public func mergedRules(
		forBookKey bookKey: String?,
		globalReaderInsert: TextReplacementRuleTable,
		globalCustom: TextReplacementRuleTable
	) -> TextReplacementRuleTable {
		var combined: [TextReplacementRule] = []
		if let overrideTable = table(forBookKey: bookKey) {
			combined.append(contentsOf: overrideTable.rules)
		}
		combined.append(contentsOf: globalReaderInsert.rules)
		combined.append(contentsOf: globalCustom.rules)
		return TextReplacementRuleTable(rules: combined)
	}
}
