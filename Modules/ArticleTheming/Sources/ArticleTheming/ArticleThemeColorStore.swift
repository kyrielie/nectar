//
//  ArticleThemeColorStore.swift
//  ArticleTheming
//
//  Where measured theme colors live. `colors(for:)` is synchronous and never
//  blocks: session memory, then the persisted cache, then the neutral
//  black/white fallback. Measuring (`ensureMeasured`) is separate, async,
//  and coalesced per theme. See docs/article-color-pipeline.md.
//

import UIKit
import os
import HexColor
import RSCore

// MARK: - Public store

public enum ArticleThemeColorStore {

	/// Shared state. Immutable reference; all mutation happens under the core's lock.
	static let core = ThemeColorStoreCore()

	/// Task-scoped overrides so tests run against an isolated store and measurer without
	/// interfering with `ArticleThemesManager.shared` in the app host or parallel suites.
	@TaskLocal static var scopedCore: ThemeColorStoreCore?
	@TaskLocal static var scopedMeasurer: (@MainActor @Sendable (ArticleTheme) async -> ArticleThemeColorMeasurement?)?

	static var activeCore: ThemeColorStoreCore {
		scopedCore ?? core
	}

	@MainActor private static var activeMeasurer: @MainActor @Sendable (ArticleTheme) async -> ArticleThemeColorMeasurement? {
		if let scopedMeasurer {
			return scopedMeasurer
		}
		return measurer
	}

	/// Test hook: how a theme gets measured. Defaults to the probe with the configured environment.
	@MainActor static var measurer: @MainActor @Sendable (ArticleTheme) async -> ArticleThemeColorMeasurement? = { theme in
		guard let environment = ArticleThemeColorStore.activeCore.environment else {
			return nil
		}
		return await ArticleThemeColorProbe.measure(theme, environment: environment)
	}

	/// Maximum measurement attempts per theme per launch (one retry).
	static let maximumAttempts = 2

	public static func configure(_ environment: ArticleThemeProbeEnvironment) {
		activeCore.setEnvironment(environment)
	}

	/// Never blocks. A measured theme gets its measured colors; any other theme gets the
	/// neutral black/white fallback, with `hasDarkModeVariant` taken from the theme's own stylesheet.
	public static func colors(for theme: ArticleTheme) -> ArticleThemeColorExtractor.ThemeColors {
		if let measurement = activeCore.measurement(forKey: theme.colorCacheKey),
		   let colors = themeColors(from: measurement) {
			return colors
		}
		var colors = ArticleThemeColorExtractor.colors(for: theme)
		colors.hasDarkModeVariant = ArticleThemeColorExtractor.declaresDarkBlock(theme.ownStylesheet)
		return colors
	}

	public static func hasMeasurement(for theme: ArticleTheme) -> Bool {
		return activeCore.measurement(forKey: theme.colorCacheKey) != nil
	}

	/// Measures `theme` unless it already has a measurement or has used up its attempts.
	/// Concurrent callers for the same theme share one measurement. Successes are persisted;
	/// failures are remembered for the session only.
	@MainActor public static func ensureMeasured(_ theme: ArticleTheme) async {
		let currentCore = activeCore
		let key = theme.colorCacheKey
		if currentCore.measurement(forKey: key) != nil {
			return
		}
		if let running = currentCore.inFlight[key] {
			await running.value
			return
		}
		guard currentCore.attempts(forKey: key) < maximumAttempts else {
			return
		}
		let measure = activeMeasurer
		let task = Task { @MainActor in
			if let measurement = await measure(theme) {
				currentCore.store(measurement, forKey: key)
			} else {
				currentCore.recordFailure(forKey: key)
			}
		}
		currentCore.inFlight[key] = task
		await task.value
		currentCore.inFlight[key] = nil
	}

	/// When the persisted cache was written under a different probe version,
	/// re-measure the given installed themes one at a time and replace the cache with the
	/// results. Entries stay in use meanwhile (no flash). Returns the keys whose values changed,
	/// so the caller can repost the current-theme notification.
	@MainActor @discardableResult
	public static func remeasureIfStale(_ themes: [ArticleTheme]) async -> Set<String> {
		let currentCore = activeCore
		guard currentCore.isPersistedCacheStale() else {
			return []
		}
		let measure = activeMeasurer
		let task = Task(priority: .utility) { @MainActor () -> Set<String> in
			var fresh = [String: ArticleThemeColorMeasurement]()
			var changed = Set<String>()
			for theme in themes {
				let key = theme.colorCacheKey
				let previous = currentCore.measurement(forKey: key)
				if let measurement = await measure(theme) {
					fresh[key] = measurement
					if previous != measurement {
						changed.insert(key)
					}
				} else if let previous {
					fresh[key] = previous
				}
				await Task.yield()
			}
			currentCore.replacePersistedEntries(with: fresh)
			return changed
		}
		return await task.value
	}

	// MARK: Conversion

	static func themeColors(from m: ArticleThemeColorMeasurement) -> ArticleThemeColorExtractor.ThemeColors? {
		guard let pageLight = UIColor(cssHex: m.pageLight), let pageDark = UIColor(cssHex: m.pageDark),
			  let inkLight = UIColor(cssHex: m.inkLight), let inkDark = UIColor(cssHex: m.inkDark),
			  let linkLight = UIColor(cssHex: m.linkLight), let linkDark = UIColor(cssHex: m.linkDark) else {
			return nil
		}
		return ArticleThemeColorExtractor.ThemeColors(
			textColor: inkLight, textColorDark: inkDark,
			backgroundColor: pageLight, backgroundColorDark: pageDark,
			linkColor: linkLight, linkColorDark: linkDark,
			hasDarkModeVariant: m.hasDarkModeVariant)
	}
}

// MARK: - Core (state, disk)

/// The persisted file's shape. Older files on disk that still carry a `coreCSSHash`
/// key decode cleanly because `JSONDecoder` ignores unknown keys.
struct ThemeColorCacheEnvelope: Codable, Equatable, Sendable {
	var probeVersion: Int
	var entries: [String: ArticleThemeColorMeasurement]
}

final class ThemeColorStoreCore: Sendable {

	private struct State {
		var fileURL: URL?
		var environment: ArticleThemeProbeEnvironment?
		var memory = [String: ArticleThemeColorMeasurement]()
		var disk = [String: ArticleThemeColorMeasurement]()
		var diskLoaded = false
		var persistedProbeVersion: Int?
		var attempts = [String: Int]()
	}

	private let state: OSAllocatedUnfairLock<State>
	@MainActor var inFlight = [String: Task<Void, Never>]()

	init(fileURL: URL? = ThemeColorStoreCore.defaultFileURL()) {
		var initial = State()
		initial.fileURL = fileURL
		state = OSAllocatedUnfairLock(initialState: initial)
	}

	// MARK: Defaults

	static func defaultFileURL() -> URL? {
		guard let folder = Platform.dataSubfolder(forApplication: nil, folderName: "ThemeColorCache") else {
			return nil
		}
		return URL(fileURLWithPath: folder).appendingPathComponent("ThemeColors.json")
	}

	// MARK: Configuration

	var environment: ArticleThemeProbeEnvironment? {
		state.withLock { $0.environment }
	}

	func setEnvironment(_ environment: ArticleThemeProbeEnvironment) {
		state.withLock { $0.environment = environment }
	}

	/// Resets everything and points the core at a new file. For tests.
	func resetForTesting(fileURL: URL?) {
		state.withLock {
			$0 = State()
			$0.fileURL = fileURL
		}
	}

	// MARK: Lookup (memory, disk)

	func measurement(forKey key: String) -> ArticleThemeColorMeasurement? {
		state.withLock { s in
			if let hit = s.memory[key] {
				return hit
			}
			Self.loadDiskIfNeeded(&s)
			return s.disk[key]
		}
	}

	// MARK: Writes

	/// Remembers a success in memory and persists it. The disk write runs on a detached
	/// utility task and captures only `Sendable` values.
	func store(_ measurement: ArticleThemeColorMeasurement, forKey key: String) {
		let pending: (URL, Data)? = state.withLock { s in
			Self.loadDiskIfNeeded(&s)
			s.memory[key] = measurement
			s.disk[key] = measurement
			s.attempts[key] = nil
			return Self.encodedEnvelope(&s)
		}
		Self.write(pending)
	}

	func recordFailure(forKey key: String) {
		state.withLock { $0.attempts[key, default: 0] += 1 }
	}

	func attempts(forKey key: String) -> Int {
		state.withLock { $0.attempts[key] ?? 0 }
	}

	// MARK: Staleness

	/// True when a persisted file exists and was written under a different probe version.
	/// No file: not stale.
	func isPersistedCacheStale() -> Bool {
		state.withLock { s in
			Self.loadDiskIfNeeded(&s)
			guard let version = s.persistedProbeVersion else {
				return false
			}
			return version != ArticleThemeColorProbe.version
		}
	}

	/// Replaces the persisted entries (and session memory for those keys) and stamps the
	/// file with the current probe version.
	func replacePersistedEntries(with entries: [String: ArticleThemeColorMeasurement]) {
		let pending: (URL, Data)? = state.withLock { s in
			Self.loadDiskIfNeeded(&s)
			s.disk = entries
			s.memory.merge(entries) { _, new in new }
			s.persistedProbeVersion = ArticleThemeColorProbe.version
			return Self.encodedEnvelope(&s)
		}
		Self.write(pending)
	}

	// MARK: Disk

	private static func loadDiskIfNeeded(_ s: inout State) {
		guard !s.diskLoaded else {
			return
		}
		s.diskLoaded = true
		guard let url = s.fileURL, let data = try? Data(contentsOf: url) else {
			return
		}
		// A corrupt file is discarded silently.
		guard let envelope = try? JSONDecoder().decode(ThemeColorCacheEnvelope.self, from: data) else {
			return
		}
		s.disk = envelope.entries
		s.persistedProbeVersion = envelope.probeVersion
	}

	/// Encodes the file as it will be written. A file that already exists keeps its own
	/// probe version (so a stale file stays stale until it is re-measured); a new file is
	/// stamped with the current version.
	private static func encodedEnvelope(_ s: inout State) -> (URL, Data)? {
		guard let url = s.fileURL else {
			return nil
		}
		if s.persistedProbeVersion == nil {
			s.persistedProbeVersion = ArticleThemeColorProbe.version
		}
		let envelope = ThemeColorCacheEnvelope(probeVersion: s.persistedProbeVersion ?? ArticleThemeColorProbe.version,
											   entries: s.disk)
		guard let data = try? JSONEncoder().encode(envelope) else {
			return nil
		}
		return (url, data)
	}

	/// Writes go through one serial queue, in the order they were requested. Separate
	/// detached tasks could finish out of order and leave an older snapshot on disk.
	private static let writeQueue = DispatchQueue(label: "ArticleThemeColorStore.write", qos: .utility)

	private static func write(_ pending: (URL, Data)?) {
		guard let (url, data) = pending else {
			return
		}
		writeQueue.async {
			try? data.write(to: url, options: .atomic)
		}
	}
}
