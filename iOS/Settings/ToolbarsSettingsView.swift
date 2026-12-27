//
//  ToolbarsSettingsView.swift
//  NetNewsWire-iOS
//
//  SwiftUI replacement for `ToolbarsCustomizerViewController`: pure SwiftUI
//  bar preview (avoiding UIKit UINavigationBar/UIToolbar observation loops),
//  grouped On Bar / In Overflow / Available sections, leading SF Symbol icons,
//  live slot usage counter, and drag-to-reorder.
//

import SwiftUI
import UIKit
import AppChrome
import ArticleTheming
import HexColor

@MainActor final class ToolbarsSettingsModel: ObservableObject {

	enum Placement: String, CaseIterable, Identifiable {
		case bar
		case overflow
		case off

		var id: String { rawValue }

		var title: String {
			switch self {
			case .bar: return NSLocalizedString("Bar", comment: "Toolbar placement: inline on bar")
			case .overflow: return NSLocalizedString("Overflow", comment: "Toolbar placement: inside overflow menu")
			case .off: return NSLocalizedString("Off", comment: "Toolbar placement: hidden")
			}
		}
	}

	@Published var toolbarStyle: ToolbarStyle {
		didSet {
			guard oldValue != toolbarStyle else { return }
			AppDefaults.shared.toolbarStyle = toolbarStyle
		}
	}

	@Published var activeBar: ToolbarBar = .top {
		didSet {
			guard oldValue != activeBar else { return }
			reload()
		}
	}

	@Published private(set) var orderedFunctions: [ToolbarFunction] = []
	@Published private(set) var barFunctions: [ToolbarFunction] = []
	@Published private(set) var overflowFunctions: [ToolbarFunction] = []
	@Published private(set) var offFunctions: [ToolbarFunction] = []
	@Published private(set) var overflowMenuEnabled: Bool = false

	private let observerBag: ObserverBag

	init(notificationCenter: NotificationCenter = .default) {
		self.toolbarStyle = AppDefaults.shared.toolbarStyle
		self.observerBag = ObserverBag(center: notificationCenter)
		reload()
		observerBag.observe(name: .surfaceTintDidChange, object: nil, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated {
				guard let self else { return }
				let latest = AppDefaults.shared.toolbarStyle
				if self.toolbarStyle != latest {
					self.toolbarStyle = latest
				}
			}
		}
		observerBag.observe(name: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated {
				self?.reload()
			}
		}
		observerBag.observe(name: .toolbarConfigurationDidChange, object: nil, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated {
				self?.reload()
			}
		}
	}

	var maxSlots: Int {
		activeBar == .top ? 4 : 5
	}

	var slotsUsed: Int {
		let inlineSlots = barFunctions.reduce(0) { $0 + AppDefaults.toolbarFunctionSlotCost($1) }
		let overflowCost = overflowMenuEnabled ? 1 : 0
		return inlineSlots + overflowCost
	}

	var canEnableOverflowMenu: Bool {
		overflowMenuEnabled || slotsUsed + 1 <= maxSlots
	}

	var hasOverflowItems: Bool {
		overflowMenuEnabled && !overflowFunctions.isEmpty
	}

	func canPlaceOnBar(_ function: ToolbarFunction) -> Bool {
		if barFunctions.contains(function) {
			return true
		}
		return slotsUsed + AppDefaults.toolbarFunctionSlotCost(function) <= maxSlots
	}

	func placement(for function: ToolbarFunction) -> Placement {
		if barFunctions.contains(function) {
			return .bar
		}
		if overflowFunctions.contains(function) {
			return .overflow
		}
		return .off
	}

	func setPlacement(_ placement: Placement, for function: ToolbarFunction) {
		let defaults = AppDefaults.shared
		switch placement {
		case .bar:
			guard canPlaceOnBar(function) else { return }
			defaults.setToolbarFunctionEnabled(function, on: activeBar, true)
		case .overflow:
			guard overflowMenuEnabled else { return }
			defaults.setToolbarFunctionInOverflow(function, on: activeBar, true)
		case .off:
			defaults.setToolbarFunctionEnabled(function, on: activeBar, false)
			defaults.setToolbarFunctionInOverflow(function, on: activeBar, false)
		}
		reload()
	}

	func setOverflowMenuEnabled(_ enabled: Bool) {
		guard !enabled || canEnableOverflowMenu else { return }
		AppDefaults.shared.setToolbarOverflowMenuEnabled(on: activeBar, enabled)
		reload()
	}

	func moveBarFunctions(from source: IndexSet, to destination: Int) {
		moveSubset(barFunctions, from: source, to: destination)
	}

	func moveOverflowFunctions(from source: IndexSet, to destination: Int) {
		moveSubset(overflowFunctions, from: source, to: destination)
	}

	private func moveSubset(_ subset: [ToolbarFunction], from source: IndexSet, to destination: Int) {
		var reorderedSubset = subset
		reorderedSubset.move(fromOffsets: source, toOffset: destination)
		let subsetSet = Set(subset)
		var subsetIterator = reorderedSubset.makeIterator()
		let updatedOrder = orderedFunctions.map { item -> ToolbarFunction in
			guard subsetSet.contains(item), let replacement = subsetIterator.next() else {
				return item
			}
			return replacement
		}
		AppDefaults.shared.setToolbarFunctionOrder(updatedOrder, for: activeBar)
		reload()
	}

	func resetActiveBar() {
		AppDefaults.shared.resetToolbarDefaults(for: activeBar)
		reload()
	}

	func reload() {
		let defaults = AppDefaults.shared
		let latestOrder = defaults.toolbarFunctionOrder(for: activeBar)
		let latestOverflow = defaults.isToolbarOverflowMenuEnabled(on: activeBar)
		let latestBar = latestOrder.filter { defaults.isToolbarFunctionEnabled($0, on: activeBar) }
		let latestInOverflow = latestOverflow
			? latestOrder.filter { !defaults.isToolbarFunctionEnabled($0, on: activeBar) && defaults.isToolbarFunctionInOverflow($0, on: activeBar) }
			: []
		let latestOff = latestOrder.filter { function in
			!defaults.isToolbarFunctionEnabled(function, on: activeBar) &&
			(!latestOverflow || !defaults.isToolbarFunctionInOverflow(function, on: activeBar))
		}
		if orderedFunctions != latestOrder { orderedFunctions = latestOrder }
		if overflowMenuEnabled != latestOverflow { overflowMenuEnabled = latestOverflow }
		if barFunctions != latestBar { barFunctions = latestBar }
		if overflowFunctions != latestInOverflow { overflowFunctions = latestInOverflow }
		if offFunctions != latestOff { offFunctions = latestOff }
	}
}

struct ToolbarsSettingsView: View {

	@StateObject private var model = ToolbarsSettingsModel()
	@State private var isResetAlertPresented = false

	var body: some View {
		Form {
			Group {
				readerBarStyleSection
				barPickerSection
				previewSection
				overflowToggleSection
				onBarSection
				if model.overflowMenuEnabled {
					inOverflowSection
				}
				if !model.offFunctions.isEmpty {
					availableSection
				}
			}
			.surfacePaletteRowBackground()
		}
		.surfacePaletteListBackground()
		.environment(\.editMode, .constant(.active))
		.navigationTitle(NSLocalizedString("Toolbars", comment: "Toolbars screen title"))
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			ToolbarItem(placement: .primaryAction) {
				Button(NSLocalizedString("Reset", comment: "Toolbars screen: reset active bar to defaults")) {
					isResetAlertPresented = true
				}
				.foregroundStyle(.primary)
			}
		}
		.alert(
			NSLocalizedString("Reset Toolbar?", comment: "Reset toolbar confirmation"),
			isPresented: $isResetAlertPresented
		) {
			Button(NSLocalizedString("Cancel", comment: "Cancel button"), role: .cancel) {}
			Button(NSLocalizedString("Reset", comment: "Reset button"), role: .destructive) {
				model.resetActiveBar()
			}
		} message: {
			Text(NSLocalizedString("This will restore the default buttons and order for this bar.", comment: "Reset toolbar confirmation message"))
		}
	}

	private var readerBarStyleSection: some View {
		Section {
			Picker(NSLocalizedString("Reader Bar Style", comment: "Reader bar style picker label"), selection: $model.toolbarStyle) {
				ForEach(ToolbarStyle.allCases, id: \.self) { style in
					Text(style.description).tag(style)
				}
			}
			.pickerStyle(.segmented)
			.labelsHidden()

			ReaderBarStylePreviewView(toolbarStyle: model.toolbarStyle)
		} header: {
			Text("Reader Bar Style", comment: "Reader bar style section header")
		} footer: {
			Text("Blend matches the open work. Tinted follows your Surface Tint.", comment: "Reader bar style footer")
		}
	}

	private var barPickerSection: some View {
		Section {
			Picker(NSLocalizedString("Bar", comment: "Toolbar bar picker"), selection: $model.activeBar) {
				Text(NSLocalizedString("Top", comment: "Toolbars screen: top bar tab")).tag(ToolbarBar.top)
				Text(NSLocalizedString("Bottom", comment: "Toolbars screen: bottom bar tab")).tag(ToolbarBar.bottom)
			}
			.pickerStyle(.segmented)
			.labelsHidden()
		}
		.listRowBackground(Color.clear)
		.listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
	}

	private var previewSection: some View {
		Section {
			ToolbarPreviewView(
				activeBar: model.activeBar,
				barFunctions: model.barFunctions,
				hasOverflowItems: model.hasOverflowItems
			)
			.listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
		} header: {
			Text(NSLocalizedString("Preview", comment: "Toolbars preview header"))
		}
	}

	private var overflowToggleSection: some View {
		Section {
			Toggle(
				NSLocalizedString("Show Overflow Menu", comment: "Toolbars: overflow menu master toggle"),
				isOn: Binding(
					get: { model.overflowMenuEnabled },
					set: { model.setOverflowMenuEnabled($0) }
				)
			)
			.disabled(!model.canEnableOverflowMenu)
		} footer: {
			Text("Reserves 1 bar slot for the ⌘ menu when enabled. Placing Overflow actions requires this menu.", comment: "Toolbars overflow toggle footer")
		}
	}

	private var onBarSection: some View {
		Section {
			if model.barFunctions.isEmpty {
				Text(NSLocalizedString("No buttons on this bar.", comment: "Toolbars empty bar state"))
					.foregroundStyle(.secondary)
					.moveDisabled(true)
			} else {
				ForEach(model.barFunctions, id: \.self) { function in
					ToolbarFunctionRow(function: function, model: model)
				}
				.onMove { source, destination in
					model.moveBarFunctions(from: source, to: destination)
				}
			}
		} header: {
			Text(String(format: NSLocalizedString("On Bar (%d of %d slots)", comment: "Toolbars on-bar header with slot count"), model.slotsUsed, model.maxSlots))
		} footer: {
			Text("Drag to reorder buttons on the bar. Previous & Next Work uses 2 slots.", comment: "Toolbars on-bar footer")
		}
	}

	private var inOverflowSection: some View {
		Section {
			if model.overflowFunctions.isEmpty {
				Text(NSLocalizedString("No buttons in the overflow menu.", comment: "Toolbars empty overflow state"))
					.foregroundStyle(.secondary)
					.moveDisabled(true)
			} else {
				ForEach(model.overflowFunctions, id: \.self) { function in
					ToolbarFunctionRow(function: function, model: model)
				}
				.onMove { source, destination in
					model.moveOverflowFunctions(from: source, to: destination)
				}
			}
		} header: {
			Text(NSLocalizedString("In Overflow Menu", comment: "Toolbars overflow section header"))
		}
	}

	private var availableSection: some View {
		Section {
			ForEach(model.offFunctions, id: \.self) { function in
				ToolbarFunctionRow(function: function, model: model)
					.moveDisabled(true)
			}
		} header: {
			Text(NSLocalizedString("Available", comment: "Toolbars available/off section header"))
		}
	}
}

private struct ToolbarFunctionRow: View {
	@Environment(\.surfacePaletteObserver) private var surfaceObserver
	let function: ToolbarFunction
	@ObservedObject var model: ToolbarsSettingsModel

	private var slotCost: Int {
		AppDefaults.toolbarFunctionSlotCost(function)
	}

	var body: some View {
		HStack(spacing: 12) {
			if let uiImage = function.icon {
				Image(uiImage: uiImage)
					.renderingMode(.template)
					.foregroundStyle(surfaceObserver?.accentColor ?? .accentColor)
					.frame(width: 24, alignment: .center)
			}

			VStack(alignment: .leading, spacing: 2) {
				Text(function.title)
					.foregroundStyle(.primary)
				if slotCost > 1 {
					Text(String(format: NSLocalizedString("%d slots", comment: "Toolbar button slot cost"), slotCost))
						.font(.caption)
						.foregroundStyle(.secondary)
				}
			}

			Spacer(minLength: 8)

			Menu {
				Button {
					model.setPlacement(.bar, for: function)
				} label: {
					Label(ToolbarsSettingsModel.Placement.bar.title, systemImage: model.placement(for: function) == .bar ? "checkmark" : "")
				}
				.disabled(!model.canPlaceOnBar(function))

				if model.overflowMenuEnabled {
					Button {
						model.setPlacement(.overflow, for: function)
					} label: {
						Label(ToolbarsSettingsModel.Placement.overflow.title, systemImage: model.placement(for: function) == .overflow ? "checkmark" : "")
					}
				}

				Button {
					model.setPlacement(.off, for: function)
				} label: {
					Label(ToolbarsSettingsModel.Placement.off.title, systemImage: model.placement(for: function) == .off ? "checkmark" : "")
				}
			} label: {
				HStack(spacing: 4) {
					Text(model.placement(for: function).title)
					Image(systemName: "chevron.up.chevron.down")
						.font(.caption2)
				}
				.font(.subheadline)
				.foregroundStyle(.secondary)
				.padding(.horizontal, 10)
				.padding(.vertical, 5)
				.background(Color(uiColor: .tertiarySystemFill), in: Capsule())
			}
		}
	}
}

enum ToolbarPreviewItem: Equatable {
	case function(ToolbarFunction)
	case prevArticle
	case nextArticle
	case overflow

	@MainActor var icon: UIImage? {
		switch self {
		case .function(let function): return function.icon
		case .prevArticle: return Assets.Images.prevArticle
		case .nextArticle: return Assets.Images.nextArticle
		case .overflow: return Assets.Images.command
		}
	}
}

struct ToolbarPreviewView: View {
	@Environment(\.surfacePaletteObserver) private var surfaceObserver
	let activeBar: ToolbarBar
	let barFunctions: [ToolbarFunction]
	let hasOverflowItems: Bool

	/// Returns items in visual left-to-right order matching `ArticleViewController`:
	/// `.top` mirrors `UINavigationItem.rightBarButtonItems` (trailing-to-leading, so
	/// reversed for left-to-right `HStack`, placing `.overflow` on the far right);
	/// `.bottom` matches `UIToolbar` left-to-right with `.overflow` appended on the right.
	static func orderedPreviewItems(
		activeBar: ToolbarBar,
		barFunctions: [ToolbarFunction],
		hasOverflowItems: Bool
	) -> [ToolbarPreviewItem] {
		switch activeBar {
		case .top:
			var rightBarItems = [ToolbarPreviewItem]()
			if hasOverflowItems {
				rightBarItems.append(.overflow)
			}
			for function in barFunctions {
				if function == .prevNext {
					rightBarItems.append(.nextArticle)
					rightBarItems.append(.prevArticle)
				} else {
					rightBarItems.append(.function(function))
				}
			}
			return Array(rightBarItems.reversed())
		case .bottom:
			var bottomItems = [ToolbarPreviewItem]()
			for function in barFunctions {
				if function == .prevNext {
					bottomItems.append(.prevArticle)
					bottomItems.append(.nextArticle)
				} else {
					bottomItems.append(.function(function))
				}
			}
			if hasOverflowItems {
				bottomItems.append(.overflow)
			}
			return bottomItems
		}
	}

	private var previewIcons: [UIImage] {
		Self.orderedPreviewItems(
			activeBar: activeBar,
			barFunctions: barFunctions,
			hasOverflowItems: hasOverflowItems
		)
		.compactMap(\.icon)
	}

	var body: some View {
		let icons = previewIcons
		Group {
			if icons.isEmpty {
				Text(NSLocalizedString("Empty bar", comment: "Toolbar preview empty state"))
					.font(.footnote)
					.foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, alignment: .center)
			} else if activeBar == .top {
				HStack(spacing: 18) {
					Spacer(minLength: 0)
					ForEach(Array(icons.enumerated()), id: \.offset) { _, image in
						previewIcon(image)
					}
				}
			} else {
				HStack(spacing: 0) {
					ForEach(Array(icons.enumerated()), id: \.offset) { index, image in
						if index > 0 {
							Spacer(minLength: 8)
						}
						previewIcon(image)
					}
				}
			}
		}
		.frame(height: 44)
		.padding(.horizontal, 16)
		.background(
			RoundedRectangle(cornerRadius: 22, style: .continuous)
				.fill(Color(uiColor: .tertiarySystemFill))
		)
		.overlay(
			RoundedRectangle(cornerRadius: 22, style: .continuous)
				.stroke(Color(uiColor: .separator).opacity(0.35), lineWidth: 0.5)
		)
	}

	private func previewIcon(_ image: UIImage) -> some View {
		Image(uiImage: image)
			.renderingMode(.template)
			.resizable()
			.scaledToFit()
			.frame(width: 20, height: 20)
			.foregroundStyle(surfaceObserver?.accentColor ?? .accentColor)
	}
}

struct ReaderBarStylePreviewView: View {
	let toolbarStyle: ToolbarStyle
	@Environment(\.colorScheme) private var colorScheme

	static func barPreviewColors(
		toolbarStyle: ToolbarStyle,
		isDark: Bool,
		articleResolvedColors: (background: UIColor, text: UIColor)? = nil
	) -> (background: UIColor, foreground: UIColor) {
		switch toolbarStyle {
		case .system:
			return (.systemBackground, .label)
		case .tinted:
			let traits = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
			let bg = Assets.Colors.navigationBarBackground(for: traits)
			let fg = Assets.Colors.navigationBarTint(for: traits) ?? .label
			return (bg, fg)
		case .blend:
			let resolved = articleResolvedColors ?? ArticleResolvedColors.current(isDark: isDark)
			return (resolved.background, resolved.text)
		}
	}

	var body: some View {
		let isDark = colorScheme == .dark
		let colors = Self.barPreviewColors(toolbarStyle: toolbarStyle, isDark: isDark)
		let bg = Color(uiColor: colors.background)
		let fg = Color(uiColor: colors.foreground)

		VStack(spacing: 0) {
			HStack {
				Image(systemName: "chevron.left")
				Spacer()
				Text("Chapter 1", comment: "Reader bar style preview sample title")
					.font(.caption.weight(.semibold))
				Spacer()
				Image(systemName: "textformat.size")
			}
			.font(.caption)
			.foregroundStyle(fg)
			.padding(.horizontal, 12)
			.padding(.vertical, 8)
			.background(bg)

			Divider()

			HStack {
				Image(systemName: "circle")
				Spacer()
				Image(systemName: "star")
				Spacer()
				Image(systemName: "square.and.arrow.up")
			}
			.font(.caption)
			.foregroundStyle(fg)
			.padding(.horizontal, 24)
			.padding(.vertical, 7)
			.background(bg)
		}
		.clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
		.overlay(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.stroke(Color(uiColor: .separator), lineWidth: 0.75)
		)
		.padding(.vertical, 2)
	}
}
