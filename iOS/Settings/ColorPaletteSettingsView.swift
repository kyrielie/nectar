//
//  ColorPaletteSettingsView.swift
//  NetNewsWire-iOS
//
//  App-wide interface style, toolbar style, and surface palette settings.
//

import SwiftUI
import AppChrome
import ArticleTheming
import HexColor

@MainActor final class ColorPaletteSettingsModel: ObservableObject {

	@Published var userInterfaceColorPalette: UserInterfaceColorPalette {
		didSet {
			guard oldValue != userInterfaceColorPalette else { return }
			AppDefaults.userInterfaceColorPalette = userInterfaceColorPalette
		}
	}

	@Published var toolbarStyle: ToolbarStyle {
		didSet {
			guard oldValue != toolbarStyle else { return }
			AppDefaults.shared.toolbarStyle = toolbarStyle
		}
	}

	@Published var surfaceTint: SurfacePalette {
		didSet {
			guard oldValue != surfaceTint else { return }
			AppDefaults.shared.surfaceTint = surfaceTint
		}
	}

	nonisolated(unsafe) private var observer: NSObjectProtocol?
	nonisolated(unsafe) private var paletteObserver: NSObjectProtocol?

	init(notificationCenter: NotificationCenter = .default) {
		self.userInterfaceColorPalette = AppDefaults.userInterfaceColorPalette
		self.toolbarStyle = AppDefaults.shared.toolbarStyle
		self.surfaceTint = AppDefaults.shared.surfaceTint

		observer = notificationCenter.addObserver(forName: .surfaceTintDidChange, object: nil, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated {
				guard let self else { return }
				let latestToolbarStyle = AppDefaults.shared.toolbarStyle
				if self.toolbarStyle != latestToolbarStyle {
					self.toolbarStyle = latestToolbarStyle
				}
				let latestSurfaceTint = AppDefaults.shared.surfaceTint
				if self.surfaceTint != latestSurfaceTint {
					self.surfaceTint = latestSurfaceTint
				}
			}
		}

		paletteObserver = notificationCenter.addObserver(forName: .userInterfaceColorPaletteDidUpdate, object: nil, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated {
				guard let self else { return }
				let latestPalette = AppDefaults.userInterfaceColorPalette
				if self.userInterfaceColorPalette != latestPalette {
					self.userInterfaceColorPalette = latestPalette
				}
			}
		}
	}

	deinit {
		if let observer {
			NotificationCenter.default.removeObserver(observer)
		}
		if let paletteObserver {
			NotificationCenter.default.removeObserver(paletteObserver)
		}
	}
}

struct ColorPaletteSettingsView: View {

	@StateObject private var model = ColorPaletteSettingsModel()
	@Environment(\.surfacePaletteObserver) private var surfaceObserver
	@Environment(\.colorScheme) private var environmentColorScheme
	@State private var previewColorScheme: ColorScheme = .light
	@State private var didInitializePreviewScheme = false

	private var accentTint: Color {
		surfaceObserver?.accentColor ?? .accentColor
	}

	var body: some View {
		Form {
			interfaceStyleSection
			toolbarStyleSection
			surfacePaletteSection
			previewSection
		}
		.surfacePaletteListBackground()
		.navigationTitle(Text("Color Palette", comment: "Color Palette navigation title"))
		.navigationBarTitleDisplayMode(.inline)
		.onAppear {
			if !didInitializePreviewScheme {
				previewColorScheme = environmentColorScheme
				didInitializePreviewScheme = true
			}
		}
		.onChange(of: environmentColorScheme) { newValue in
			previewColorScheme = newValue
		}
	}

	private var interfaceStyleSection: some View {
		Section {
			ForEach(UserInterfaceColorPalette.allCases, id: \.self) { palette in
				SettingsSelectionRow(
					title: String(describing: palette),
					isSelected: model.userInterfaceColorPalette == palette,
					tint: accentTint
				) {
					model.userInterfaceColorPalette = palette
				}
			}
		}
		.surfacePaletteRowBackground()
	}

	private var toolbarStyleSection: some View {
		Section {
			ForEach(ToolbarStyle.allCases, id: \.self) { style in
				SettingsSelectionRow(
					title: style.description,
					isSelected: model.toolbarStyle == style,
					tint: accentTint
				) {
					model.toolbarStyle = style
				}
			}
		} footer: {
			Text("Default: the top navigation bar and bottom toolbar use plain system appearance. Blend: both bars match the current work's background color. Tinted: both bars pick up the Surface Palette's tint color.", comment: "Toolbar style picker footer")
		}
		.surfacePaletteRowBackground()
	}

	private var surfacePaletteSection: some View {
		Section {
			ForEach(SurfacePalette.allCases, id: \.self) { palette in
				SettingsSelectionRow(
					title: palette.description,
					isSelected: model.surfaceTint == palette,
					tint: accentTint
				) {
					model.surfaceTint = palette
				}
			}
		} header: {
			Text("Surface Palette", comment: "Surface palette section header")
		}
		.surfacePaletteRowBackground()
	}

	private var previewSection: some View {
		Section {
			Toggle(isOn: Binding(
				get: { previewColorScheme == .dark },
				set: { previewColorScheme = $0 ? .dark : .light }
			)) {
				Label {
					Text("Preview Dark Mode", comment: "Surface palette preview dark mode toggle")
				} icon: {
					Image(systemName: previewColorScheme == .dark ? "moon" : "sun.max")
				}
			}

			SurfacePalettePreviewView(
				surfaceTint: model.surfaceTint,
				toolbarStyle: model.toolbarStyle,
				previewColorScheme: previewColorScheme
			)
		} header: {
			Text("Preview", comment: "Surface palette preview section header")
		}
		.surfacePaletteRowBackground()
	}
}

struct SurfacePalettePreviewView: View {
	let surfaceTint: SurfacePalette
	let toolbarStyle: ToolbarStyle
	let previewColorScheme: ColorScheme

	static func barPreviewColors(
		surfaceTint: SurfacePalette,
		toolbarStyle: ToolbarStyle,
		isDark: Bool,
		articleResolvedColors: (background: UIColor, text: UIColor)? = nil
	) -> (background: UIColor, foreground: UIColor) {
		switch toolbarStyle {
		case .system:
			return (.systemBackground, .label)
		case .tinted:
			let hexSet = isDark ? surfaceTint.darkHexSet : surfaceTint.lightHexSet
			let bg = hexSet.flatMap { UIColor(cssHex: $0.navigationBarBackground) } ?? .systemBackground
			let fg = hexSet.flatMap { UIColor(cssHex: $0.navigationBarTint) } ?? .label
			return (bg, fg)
		case .blend:
			let resolved = articleResolvedColors ?? ArticleResolvedColors.current(isDark: isDark)
			return (resolved.background, resolved.text)
		}
	}

	private var isDark: Bool {
		previewColorScheme == .dark
	}

	private var traitCollection: UITraitCollection {
		UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
	}

	var body: some View {
		let traits = traitCollection
		let barColors = Self.barPreviewColors(surfaceTint: surfaceTint, toolbarStyle: toolbarStyle, isDark: isDark)

		VStack(spacing: 12) {
			HStack(spacing: 10) {
				SurfaceSwatchItem(
					background: Color(uiColor: barColors.background),
					dot: Color(uiColor: barColors.foreground),
					caption: NSLocalizedString("Nav Bar", comment: "Surface palette preview: nav bar swatch caption")
				)
				SurfaceSwatchItem(
					background: Color(uiColor: barColors.background),
					dot: Color(uiColor: barColors.foreground),
					caption: NSLocalizedString("Bottom Bar", comment: "Surface palette preview: bottom bar swatch caption")
				)
				SurfaceSwatchItem(
					background: Color(uiColor: Assets.Colors.barBackground(for: traits)),
					dot: Color(uiColor: Assets.Colors.vibrantText(for: traits)),
					caption: NSLocalizedString("Search Bar", comment: "Surface palette preview: search bar swatch caption")
				)
			}

			HStack(spacing: 10) {
				SurfaceSwatchItem(
					background: Color(uiColor: Assets.Colors.fullScreenBackground(for: traits)),
					dot: nil,
					caption: NSLocalizedString("Full Screen", comment: "Surface palette preview: full screen swatch caption")
				)
				SurfaceSwatchItem(
					background: Color(uiColor: Assets.Colors.settingsBackground(for: traits)),
					dot: nil,
					caption: NSLocalizedString("Settings", comment: "Surface palette preview: settings background swatch caption")
				)
				SurfaceSwatchItem(
					background: Color(uiColor: Assets.Colors.settingsCellBackground(for: traits)),
					dot: nil,
					caption: NSLocalizedString("Settings Cell", comment: "Surface palette preview: settings cell swatch caption")
				)
				SurfaceSwatchItem(
					background: Color(uiColor: Assets.Colors.listBackground(for: traits)),
					dot: nil,
					caption: NSLocalizedString("List", comment: "Surface palette preview: list background swatch caption")
				)
			}
		}
		.frame(maxWidth: .infinity)
		.padding(.vertical, 6)
	}
}

private struct SurfaceSwatchItem: View {
	let background: Color
	let dot: Color?
	let caption: String

	var body: some View {
		VStack(spacing: 4) {
			ZStack {
				RoundedRectangle(cornerRadius: 8)
					.fill(background)
					.frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44)
					.overlay(
						RoundedRectangle(cornerRadius: 8)
							.stroke(Color(uiColor: .separator), lineWidth: 1)
					)
				if let dot {
					Circle()
						.fill(dot)
						.frame(width: 12, height: 12)
				}
			}
			Text(caption)
				.font(.caption)
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.center)
		}
		.frame(maxWidth: .infinity)
	}
}
