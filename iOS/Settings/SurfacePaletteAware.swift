//
//  SurfacePaletteAware.swift
//  NetNewsWire-iOS
//
//  See docs/app-chrome-palette.md ("Badge Colors"). SwiftUI counterpart to
//  SettingsPaletteBackgroundHosting: applies `settingsBackground`,
//  `settingsCellBackground`, `navigationBarBackground`, `navigationBarTint`,
//  and `accentColor` to SwiftUI Settings screens and modal sheets.
//

import SwiftUI
import UIKit

@MainActor
final class SurfacePaletteObserver: ObservableObject {
	@Published var settingsBackground: Color
	@Published var settingsCellBackground: Color
	@Published var navigationBarBackground: Color?
	@Published var navigationBarTint: Color?
	@Published var accentColor: Color

	private nonisolated(unsafe) var accentObserver: NSObjectProtocol?
	private nonisolated(unsafe) var surfaceObserver: NSObjectProtocol?
	private var latestTraitCollection: UITraitCollection

	/// Takes an explicit trait collection rather than reading
	/// UITraitCollection.current -- see refresh(for:) below for why.
	init(traitCollection: UITraitCollection) {
		latestTraitCollection = traitCollection
		settingsBackground = Color(Assets.Colors.settingsBackground(for: traitCollection))
		settingsCellBackground = Color(Assets.Colors.settingsCellBackground(for: traitCollection))
		let navColors = Self.resolveNavigationBarColors(for: traitCollection)
		navigationBarBackground = navColors.background
		navigationBarTint = navColors.tint
		accentColor = Color(Assets.Colors.primaryAccent)

		accentObserver = NotificationCenter.default.addObserver(forName: .accentColorDidChange, object: nil, queue: .main) { [weak self] _ in
			Task { @MainActor in
				self?.accentColor = Color(Assets.Colors.primaryAccent)
			}
		}
		surfaceObserver = NotificationCenter.default.addObserver(forName: .surfaceTintDidChange, object: nil, queue: .main) { [weak self] _ in
			Task { @MainActor in
				guard let self else { return }
				self.refresh(for: self.latestTraitCollection)
			}
		}
	}

	/// Called from the hosting controller's observeTraits
	/// handler when userInterfaceStyle changes, since light/dark HexSet
	/// selection depends on it.
	func refresh(for traitCollection: UITraitCollection) {
		latestTraitCollection = traitCollection
		settingsBackground = Color(Assets.Colors.settingsBackground(for: traitCollection))
		settingsCellBackground = Color(Assets.Colors.settingsCellBackground(for: traitCollection))
		let navColors = Self.resolveNavigationBarColors(for: traitCollection)
		navigationBarBackground = navColors.background
		navigationBarTint = navColors.tint
	}

	private static func resolveNavigationBarColors(for traitCollection: UITraitCollection) -> (background: Color?, tint: Color?) {
		guard AppDefaults.shared.toolbarStyle == .tinted,
			  let uiTint = Assets.Colors.navigationBarTint(for: traitCollection) else {
			return (nil, nil)
		}
		let uiBg = Assets.Colors.navigationBarBackground(for: traitCollection)
		return (Color(uiBg), Color(uiTint))
	}

	deinit {
		if let accentObserver { NotificationCenter.default.removeObserver(accentObserver) }
		if let surfaceObserver { NotificationCenter.default.removeObserver(surfaceObserver) }
	}
}

private struct SurfacePaletteObserverKey: EnvironmentKey {
	static let defaultValue: SurfacePaletteObserver? = nil
}

extension EnvironmentValues {
	var surfacePaletteObserver: SurfacePaletteObserver? {
		get { self[SurfacePaletteObserverKey.self] }
		set { self[SurfacePaletteObserverKey.self] = newValue }
	}
}

struct SurfacePaletteAware: ViewModifier {
	@ObservedObject var observer: SurfacePaletteObserver

	func body(content: Content) -> some View {
		content
			.scrollContentBackground(.hidden)
			.background(observer.settingsBackground.ignoresSafeArea())
			.tint(observer.accentColor)
			.environment(\.surfacePaletteObserver, observer)
	}
}

struct SurfacePaletteNavigationBarModifier: ViewModifier {
	@Environment(\.surfacePaletteObserver) private var observer

	func body(content: Content) -> some View {
		if let observer {
			ObservedSurfacePaletteNavigationBar(observer: observer, content: content)
		} else {
			content
		}
	}
}

private struct ObservedSurfacePaletteNavigationBar<Content: View>: View {
	@ObservedObject var observer: SurfacePaletteObserver
	let content: Content

	var body: some View {
		if let navBg = observer.navigationBarBackground {
			content
				.toolbarBackground(navBg, for: .navigationBar)
				.toolbarBackground(.visible, for: .navigationBar)
		} else {
			content
				.toolbarBackground(.automatic, for: .navigationBar)
		}
	}
}

struct SurfacePaletteListContainer: ViewModifier {
	@Environment(\.surfacePaletteObserver) private var observer

	func body(content: Content) -> some View {
		if let observer {
			ObservedSurfacePaletteListContainer(observer: observer, content: content)
		} else {
			content
		}
	}
}

private struct ObservedSurfacePaletteListContainer<Content: View>: View {
	@ObservedObject var observer: SurfacePaletteObserver
	let content: Content

	var body: some View {
		content
			.scrollContentBackground(.hidden)
			.background(observer.settingsBackground.ignoresSafeArea())
			.tint(observer.accentColor)
			.surfacePaletteNavigationBar()
	}
}

private struct ObservedSurfacePaletteRowBackground: ViewModifier {
	@ObservedObject var observer: SurfacePaletteObserver

	func body(content: Content) -> some View {
		content.listRowBackground(observer.settingsCellBackground)
	}
}

struct SurfacePaletteRowBackground: ViewModifier {
	@Environment(\.surfacePaletteObserver) private var observer

	func body(content: Content) -> some View {
		if let observer {
			content.modifier(ObservedSurfacePaletteRowBackground(observer: observer))
		} else {
			content
		}
	}
}

/// Ensures standalone modal sheets receive a live `SurfacePaletteObserver`
/// even when presented outside `SettingsView`'s hosting controller.
private struct SurfacePaletteModalSheetModifier: ViewModifier {
	@Environment(\.surfacePaletteObserver) private var inheritedObserver
	@Environment(\.colorScheme) private var colorScheme
	@StateObject private var fallbackObserver = SurfacePaletteObserver(traitCollection: UITraitCollection.current)

	func body(content: Content) -> some View {
		if inheritedObserver != nil {
			content
		} else {
			content
				.surfacePaletteAware(observer: fallbackObserver)
				.onAppear {
					refreshFallback(for: colorScheme)
				}
				.onChange(of: colorScheme) { newScheme in
					refreshFallback(for: newScheme)
				}
		}
	}

	private func refreshFallback(for scheme: ColorScheme) {
		let style: UIUserInterfaceStyle = scheme == .dark ? .dark : .light
		fallbackObserver.refresh(for: UITraitCollection(userInterfaceStyle: style))
	}
}

struct SettingsSelectionRow<Leading: View>: View {
	let title: String
	let subtitle: String?
	let isSelected: Bool
	var tint: Color = .accentColor
	let action: () -> Void
	@ViewBuilder let leading: () -> Leading

	init(
		title: String,
		subtitle: String? = nil,
		isSelected: Bool,
		tint: Color = .accentColor,
		action: @escaping () -> Void,
		@ViewBuilder leading: @escaping () -> Leading
	) {
		self.title = title
		self.subtitle = subtitle
		self.isSelected = isSelected
		self.tint = tint
		self.action = action
		self.leading = leading
	}

	var body: some View {
		Button {
			Haptics.selection()
			action()
		} label: {
			HStack(spacing: 12) {
				leading()
				VStack(alignment: .leading, spacing: 2) {
					Text(title)
						.foregroundStyle(.primary)
					if let subtitle {
						Text(subtitle)
							.font(.caption2)
							.foregroundStyle(.secondary)
					}
				}
				Spacer()
				if isSelected {
					Image(systemName: "checkmark")
						.font(.body.weight(.semibold))
						.foregroundStyle(tint)
				}
			}
			.contentShape(Rectangle())
		}
		.accessibilityAddTraits(isSelected ? .isSelected : [])
	}
}

extension SettingsSelectionRow where Leading == EmptyView {
	init(
		title: String,
		subtitle: String? = nil,
		isSelected: Bool,
		tint: Color = .accentColor,
		action: @escaping () -> Void
	) {
		self.init(
			title: title,
			subtitle: subtitle,
			isSelected: isSelected,
			tint: tint,
			action: action,
			leading: { EmptyView() }
		)
	}
}

extension View {
	func surfacePaletteAware(observer: SurfacePaletteObserver) -> some View {
		modifier(SurfacePaletteAware(observer: observer))
	}

	func surfacePaletteNavigationBar() -> some View {
		modifier(SurfacePaletteNavigationBarModifier())
	}

	func surfacePaletteListBackground() -> some View {
		modifier(SurfacePaletteListContainer())
	}

	func surfacePaletteRowBackground() -> some View {
		modifier(SurfacePaletteRowBackground())
	}

	func settingsSurfaceList() -> some View {
		listStyle(.insetGrouped)
			.surfacePaletteListBackground()
	}

	func settingsSurfaceSection() -> some View {
		surfacePaletteRowBackground()
	}

	func surfacePaletteModalSheet() -> some View {
		modifier(SurfacePaletteModalSheetModifier())
	}
}
