//
//  AppDefaults+Toolbars.swift
//  Nectar
//

import Foundation

extension Notification.Name {
	static let toolbarConfigurationDidChange = Notification.Name("toolbarConfigurationDidChange")
}

struct ToolbarBarConfiguration: Codable, Equatable, Sendable {
	var inline: [ToolbarFunction]
	var overflow: [ToolbarFunction]
	var overflowEnabled: Bool
	var order: [ToolbarFunction]

	static func defaultConfiguration(for bar: ToolbarBar) -> ToolbarBarConfiguration {
		switch bar {
		case .top:
			return ToolbarBarConfiguration(
				inline: [.workInfo, .tableOfContents, .lock],
				overflow: [.theme, .find, .checkForUpdates, .annotations, .ignore, .readingStats, .scrollBack, .scrollToTop, .scrollToBottom, .settings],
				overflowEnabled: true,
				order: AppDefaults.defaultToolbarFunctionOrder(for: .top)
			)
		case .bottom:
			return ToolbarBarConfiguration(
				inline: [.read, .star, .heart, .action],
				overflow: [],
				overflowEnabled: false,
				order: AppDefaults.defaultToolbarFunctionOrder(for: .bottom)
			)
		}
	}
}

extension AppDefaults {

	private static let toolbarFunctionKeys: [ToolbarFunction: [ToolbarBar: (inline: String, overflow: String)]] = [
		.theme: [.top: (Key.toolbarFnThemeTop, Key.toolbarFnThemeTopOverflow), .bottom: (Key.toolbarFnThemeBottom, Key.toolbarFnThemeBottomOverflow)],
		.tableOfContents: [.top: (Key.toolbarFnTableOfContentsTop, Key.toolbarFnTableOfContentsTopOverflow), .bottom: (Key.toolbarFnTableOfContentsBottom, Key.toolbarFnTableOfContentsBottomOverflow)],
		.find: [.top: (Key.toolbarFnFindTop, Key.toolbarFnFindTopOverflow), .bottom: (Key.toolbarFnFindBottom, Key.toolbarFnFindBottomOverflow)],
		.prevNext: [.top: (Key.toolbarFnPrevNextTop, Key.toolbarFnPrevNextTopOverflow), .bottom: (Key.toolbarFnPrevNextBottom, Key.toolbarFnPrevNextBottomOverflow)],
		.lock: [.top: (Key.toolbarFnLockTop, Key.toolbarFnLockTopOverflow), .bottom: (Key.toolbarFnLockBottom, Key.toolbarFnLockBottomOverflow)],
		.annotations: [.top: (Key.toolbarFnAnnotationsTop, Key.toolbarFnAnnotationsTopOverflow), .bottom: (Key.toolbarFnAnnotationsBottom, Key.toolbarFnAnnotationsBottomOverflow)],
		.settings: [.top: (Key.toolbarFnSettingsTop, Key.toolbarFnSettingsTopOverflow), .bottom: (Key.toolbarFnSettingsBottom, Key.toolbarFnSettingsBottomOverflow)],
		.checkForUpdates: [.top: (Key.toolbarFnCheckForUpdatesTop, Key.toolbarFnCheckForUpdatesTopOverflow), .bottom: (Key.toolbarFnCheckForUpdatesBottom, Key.toolbarFnCheckForUpdatesBottomOverflow)],
		.read: [.top: (Key.toolbarFnReadTop, Key.toolbarFnReadTopOverflow), .bottom: (Key.toolbarFnReadBottom, Key.toolbarFnReadBottomOverflow)],
		.star: [.top: (Key.toolbarFnStarTop, Key.toolbarFnStarTopOverflow), .bottom: (Key.toolbarFnStarBottom, Key.toolbarFnStarBottomOverflow)],
		.heart: [.top: (Key.toolbarFnHeartTop, Key.toolbarFnHeartTopOverflow), .bottom: (Key.toolbarFnHeartBottom, Key.toolbarFnHeartBottomOverflow)],
		.nextUnread: [.top: (Key.toolbarFnNextUnreadTop, Key.toolbarFnNextUnreadTopOverflow), .bottom: (Key.toolbarFnNextUnreadBottom, Key.toolbarFnNextUnreadBottomOverflow)],
		.action: [.top: (Key.toolbarFnActionTop, Key.toolbarFnActionTopOverflow), .bottom: (Key.toolbarFnActionBottom, Key.toolbarFnActionBottomOverflow)],
		.scrollBack: [.top: (Key.toolbarFnScrollBackTop, Key.toolbarFnScrollBackTopOverflow), .bottom: (Key.toolbarFnScrollBackBottom, Key.toolbarFnScrollBackBottomOverflow)],
		.scrollToTop: [.top: (Key.toolbarFnScrollToTopTop, Key.toolbarFnScrollToTopTopOverflow), .bottom: (Key.toolbarFnScrollToTopBottom, Key.toolbarFnScrollToTopBottomOverflow)],
		.scrollToBottom: [.top: (Key.toolbarFnScrollToBottomTop, Key.toolbarFnScrollToBottomTopOverflow), .bottom: (Key.toolbarFnScrollToBottomBottom, Key.toolbarFnScrollToBottomBottomOverflow)],
		.readingTimeRemaining: [.top: (Key.toolbarFnReadingTimeRemainingTop, Key.toolbarFnReadingTimeRemainingTopOverflow), .bottom: (Key.toolbarFnReadingTimeRemainingBottom, Key.toolbarFnReadingTimeRemainingBottomOverflow)],
		.readingStats: [.top: (Key.toolbarFnReadingStatsTop, Key.toolbarFnReadingStatsTopOverflow), .bottom: (Key.toolbarFnReadingStatsBottom, Key.toolbarFnReadingStatsBottomOverflow)],
		.ignore: [.top: (Key.toolbarFnIgnoreTop, Key.toolbarFnIgnoreTopOverflow), .bottom: (Key.toolbarFnIgnoreBottom, Key.toolbarFnIgnoreBottomOverflow)],
		.workInfo: [.top: (Key.toolbarFnWorkInfoTop, Key.toolbarFnWorkInfoTopOverflow), .bottom: (Key.toolbarFnWorkInfoBottom, Key.toolbarFnWorkInfoBottomOverflow)]
	]

	private func toolbarKeys(_ function: ToolbarFunction, _ bar: ToolbarBar) -> (inline: String, overflow: String) {
		guard let keys = AppDefaults.toolbarFunctionKeys[function]?[bar] else {
			fatalError("Missing toolbarFunctionKeys entry for \(function)/\(bar) -- every ToolbarFunction x ToolbarBar pair must be present in the table above.")
		}
		return keys
	}

	private static func configurationKey(for bar: ToolbarBar) -> String {
		bar == .top ? Key.toolbarTopConfiguration : Key.toolbarBottomConfiguration
	}

	func toolbarConfiguration(for bar: ToolbarBar) -> ToolbarBarConfiguration {
		let key = Self.configurationKey(for: bar)
		if let data = AppDefaults.store.data(forKey: key),
		   let decoded = try? JSONDecoder().decode(ToolbarBarConfiguration.self, from: data) {
			return decoded
		}
		return .defaultConfiguration(for: bar)
	}

	func setToolbarConfiguration(_ config: ToolbarBarConfiguration, for bar: ToolbarBar) {
		let key = Self.configurationKey(for: bar)
		if let data = try? JSONEncoder().encode(config) {
			AppDefaults.store.set(data, forKey: key)
			NotificationCenter.default.post(name: .toolbarConfigurationDidChange, object: self)
		}
	}

	func migrateLegacyToolbarConfigurationIfNeeded(
		in store: UserDefaults = AppDefaults.store,
		suiteName: String? = Bundle.main.bundleIdentifier,
		isFirstRun: Bool = AppDefaults.shared.isFirstRun
	) {
		guard !store.bool(forKey: Key.toolbarConfigurationMigratedV1) else { return }

		let legacyKeys: [String] = [ToolbarBar.top, ToolbarBar.bottom].flatMap { bar in
			ToolbarFunction.allCases.flatMap { function -> [String] in
				let keys = toolbarKeys(function, bar)
				return [keys.inline, keys.overflow]
			}
		} + [
			Key.toolbarTopUseOverflowMenu,
			Key.toolbarBottomUseOverflowMenu,
			Key.toolbarTopFunctionOrder,
			Key.toolbarBottomFunctionOrder
		]

		let persistentDomain = suiteName.flatMap { store.persistentDomain(forName: $0) } ?? [:]
		let hasPersistedLegacyKeys = !isFirstRun && legacyKeys.contains { persistentDomain[$0] != nil }

		if hasPersistedLegacyKeys {
			for bar in [ToolbarBar.top, ToolbarBar.bottom] {
				let key = Self.configurationKey(for: bar)
				if store.data(forKey: key) == nil {
					var inline: [ToolbarFunction] = []
					var overflow: [ToolbarFunction] = []
					for function in ToolbarFunction.allCases {
						let keys = toolbarKeys(function, bar)
						if store.bool(forKey: keys.inline) {
							inline.append(function)
						} else if store.bool(forKey: keys.overflow) {
							overflow.append(function)
						}
					}
					let overflowKey = bar == .top ? Key.toolbarTopUseOverflowMenu : Key.toolbarBottomUseOverflowMenu
					let overflowEnabled = store.bool(forKey: overflowKey)
					let orderKey = bar == .top ? Key.toolbarTopFunctionOrder : Key.toolbarBottomFunctionOrder
					let storedOrder = (store.stringArray(forKey: orderKey) ?? []).compactMap { ToolbarFunction(rawValue: $0) }
					let missing = ToolbarFunction.allCases.filter { !storedOrder.contains($0) }
					let order = storedOrder + AppDefaults.defaultToolbarFunctionOrder(for: bar).filter { missing.contains($0) }
					let config = ToolbarBarConfiguration(inline: inline, overflow: overflow, overflowEnabled: overflowEnabled, order: order)
					if let data = try? JSONEncoder().encode(config) {
						store.set(data, forKey: key)
					}
				}
			}
		}
		store.set(true, forKey: Key.toolbarConfigurationMigratedV1)
	}

	func isToolbarFunctionEnabled(_ function: ToolbarFunction, on bar: ToolbarBar) -> Bool {
		toolbarConfiguration(for: bar).inline.contains(function)
	}

	func setToolbarFunctionEnabled(_ function: ToolbarFunction, on bar: ToolbarBar, _ enabled: Bool) {
		var config = toolbarConfiguration(for: bar)
		if enabled {
			if !config.inline.contains(function) {
				config.inline.append(function)
			}
			config.overflow.removeAll { $0 == function }
		} else {
			config.inline.removeAll { $0 == function }
		}
		setToolbarConfiguration(config, for: bar)
	}

	func isToolbarFunctionOverflow(_ function: ToolbarFunction, on bar: ToolbarBar) -> Bool {
		toolbarConfiguration(for: bar).overflow.contains(function)
	}

	func setToolbarFunctionOverflow(_ function: ToolbarFunction, on bar: ToolbarBar, _ overflow: Bool) {
		var config = toolbarConfiguration(for: bar)
		if overflow {
			if !config.overflow.contains(function) {
				config.overflow.append(function)
			}
			config.inline.removeAll { $0 == function }
		} else {
			config.overflow.removeAll { $0 == function }
		}
		setToolbarConfiguration(config, for: bar)
	}

	static func toolbarFunctionSlotCost(_ function: ToolbarFunction) -> Int {
		function == .prevNext ? 2 : 1
	}

	static func defaultToolbarFunctionOrder(for bar: ToolbarBar) -> [ToolbarFunction] {
		let native: [ToolbarFunction] = bar == .top
			? [.theme, .tableOfContents, .find, .prevNext, .lock, .annotations, .settings, .checkForUpdates]
			: [.read, .star, .heart, .nextUnread, .action]
		let rest = ToolbarFunction.allCases.filter { !native.contains($0) }
		return native + rest
	}

	func toolbarFunctionOrder(for bar: ToolbarBar) -> [ToolbarFunction] {
		let stored = toolbarConfiguration(for: bar).order
		let missing = ToolbarFunction.allCases.filter { !stored.contains($0) }
		return stored + AppDefaults.defaultToolbarFunctionOrder(for: bar).filter { missing.contains($0) }
	}

	func setToolbarFunctionOrder(_ order: [ToolbarFunction], for bar: ToolbarBar) {
		var config = toolbarConfiguration(for: bar)
		config.order = order
		setToolbarConfiguration(config, for: bar)
	}

	func resetToolbarDefaults(for bar: ToolbarBar) {
		AppDefaults.store.removeObject(forKey: Self.configurationKey(for: bar))
		NotificationCenter.default.post(name: .toolbarConfigurationDidChange, object: self)
	}

	var toolbarTopUseOverflowMenu: Bool {
		get { toolbarConfiguration(for: .top).overflowEnabled }
		set {
			var config = toolbarConfiguration(for: .top)
			config.overflowEnabled = newValue
			setToolbarConfiguration(config, for: .top)
		}
	}

	var toolbarBottomUseOverflowMenu: Bool {
		get { toolbarConfiguration(for: .bottom).overflowEnabled }
		set {
			var config = toolbarConfiguration(for: .bottom)
			config.overflowEnabled = newValue
			setToolbarConfiguration(config, for: .bottom)
		}
	}

	func isToolbarOverflowMenuEnabled(on bar: ToolbarBar) -> Bool {
		switch bar {
		case .top: return toolbarTopUseOverflowMenu
		case .bottom: return toolbarBottomUseOverflowMenu
		}
	}

	func setToolbarOverflowMenuEnabled(on bar: ToolbarBar, _ enabled: Bool) {
		switch bar {
		case .top: toolbarTopUseOverflowMenu = enabled
		case .bottom: toolbarBottomUseOverflowMenu = enabled
		}
	}

	func isToolbarFunctionInOverflow(_ function: ToolbarFunction, on bar: ToolbarBar) -> Bool {
		let config = toolbarConfiguration(for: bar)
		return config.overflow.contains(function)
	}

	func setToolbarFunctionInOverflow(_ function: ToolbarFunction, on bar: ToolbarBar, _ inOverflow: Bool) {
		if inOverflow {
			setToolbarFunctionEnabled(function, on: bar, false)
			var config = toolbarConfiguration(for: bar)
			if !config.overflow.contains(function) {
				config.overflow.append(function)
				setToolbarConfiguration(config, for: bar)
			}
		} else {
			var config = toolbarConfiguration(for: bar)
			config.overflow.removeAll { $0 == function }
			setToolbarConfiguration(config, for: bar)
		}
	}
}
