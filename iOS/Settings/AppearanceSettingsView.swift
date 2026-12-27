//
//  AppearanceSettingsView.swift
//  Nectar
//
//  Unified Appearance screen: Color Scheme, OKLCH Surface Tint wheel + 8 linked Mood Pins,
//  and OKLCH Accent Color harmonies + Custom Color picker.
//

import SwiftUI
import UIKit
import AppChrome
import HexColor

@MainActor final class AppearanceSettingsModel: ObservableObject {

	@Published var userInterfaceColorPalette: UserInterfaceColorPalette {
		didSet {
			guard !isSyncing, oldValue != userInterfaceColorPalette else { return }
			AppDefaults.userInterfaceColorPalette = userInterfaceColorPalette
		}
	}

	@Published var surfaceSeedHue: Double {
		didSet {
			guard !isSyncing, abs(oldValue - surfaceSeedHue) > 0.01 else { return }
			AppDefaults.shared.surfaceSeedHue = surfaceSeedHue
		}
	}

	@Published var surfaceTintStrength: Double {
		didSet {
			guard !isSyncing, abs(oldValue - surfaceTintStrength) > 0.01 else { return }
			AppDefaults.shared.surfaceTintStrength = surfaceTintStrength
		}
	}

	@Published var accentMode: AccentSelectionMode {
		didSet {
			guard !isSyncing, oldValue != accentMode else { return }
			AppDefaults.shared.accentMode = accentMode
		}
	}

	@Published var accentHarmony: AccentHarmony {
		didSet {
			guard !isSyncing, oldValue != accentHarmony else { return }
			AppDefaults.shared.accentHarmony = accentHarmony
		}
	}

	@Published var customAccentHex: String {
		didSet {
			guard !isSyncing, oldValue != customAccentHex else { return }
			AppDefaults.shared.customAccentHex = customAccentHex
		}
	}

	private var isSyncing = false
	private let observerBag: ObserverBag

	init(notificationCenter: NotificationCenter = .default) {
		let defaults = AppDefaults.shared
		self.userInterfaceColorPalette = AppDefaults.userInterfaceColorPalette
		self.surfaceSeedHue = defaults.surfaceSeedHue
		self.surfaceTintStrength = defaults.surfaceTintStrength
		self.accentMode = defaults.accentMode
		self.accentHarmony = defaults.accentHarmony
		self.customAccentHex = defaults.customAccentHex

		self.observerBag = ObserverBag(center: notificationCenter)
		let names: [Notification.Name] = [
			.surfaceTintDidChange,
			.accentColorDidChange,
			.userInterfaceColorPaletteDidUpdate
		]
		for name in names {
			observerBag.observe(name: name, object: nil, queue: .main) { [weak self] _ in
				MainActor.assumeIsolated {
					self?.syncFromDefaults()
				}
			}
		}
	}

	var activeMoodPin: MoodPin? {
		guard accentMode == .harmony else { return nil }
		return OKLCHColorEngine.matchingPin(
			hue: surfaceSeedHue,
			tintStrength: surfaceTintStrength,
			harmony: accentHarmony
		)
	}

	func applyMoodPin(_ pin: MoodPin) {
		AppDefaults.shared.applyMoodPin(pin)
		syncFromDefaults()
	}

	func selectHarmony(_ harmony: AccentHarmony) {
		accentMode = .harmony
		accentHarmony = harmony
	}

	func selectCustomHex(_ hex: String) {
		accentMode = .custom
		customAccentHex = hex
	}

	func resetToDefaults() {
		AppDefaults.shared.resetAppearanceToDefaults()
		syncFromDefaults()
	}

	private func syncFromDefaults() {
		isSyncing = true
		defer { isSyncing = false }

		let defaults = AppDefaults.shared
		let latestScheme = AppDefaults.userInterfaceColorPalette
		if userInterfaceColorPalette != latestScheme {
			userInterfaceColorPalette = latestScheme
		}
		if abs(surfaceSeedHue - defaults.surfaceSeedHue) > 0.01 {
			surfaceSeedHue = defaults.surfaceSeedHue
		}
		if abs(surfaceTintStrength - defaults.surfaceTintStrength) > 0.01 {
			surfaceTintStrength = defaults.surfaceTintStrength
		}
		if accentMode != defaults.accentMode {
			accentMode = defaults.accentMode
		}
		if accentHarmony != defaults.accentHarmony {
			accentHarmony = defaults.accentHarmony
		}
		if customAccentHex != defaults.customAccentHex {
			customAccentHex = defaults.customAccentHex
		}
	}
}

struct AppearanceSettingsView: View {

	@StateObject private var model = AppearanceSettingsModel()
	@Environment(\.surfacePaletteObserver) private var surfaceObserver
	@Environment(\.colorScheme) private var colorScheme

	private var isDark: Bool {
		switch model.userInterfaceColorPalette {
		case .light: return false
		case .dark: return true
		case .automatic: return colorScheme == .dark
		}
	}

	private var resolvedSurface: OKLCHDerivedSurface {
		OKLCHColorEngine.deriveSurface(
			hue: model.surfaceSeedHue,
			tintStrength: model.surfaceTintStrength,
			harmony: model.accentHarmony,
			accentMode: model.accentMode,
			customAccentHex: model.customAccentHex,
			isDark: isDark
		)
	}

	private var accentTint: Color {
		UIColor(cssHex: resolvedSurface.accent).map(Color.init(uiColor:))
			?? surfaceObserver?.accentColor
			?? .accentColor
	}

	private var secondaryAccentColor: Color {
		UIColor(cssHex: resolvedSurface.secondaryAccent).map(Color.init(uiColor:)) ?? .teal
	}

	private var customColorBinding: Binding<Color> {
		Binding(
			get: {
				UIColor(cssHex: model.customAccentHex).map(Color.init(uiColor:)) ?? accentTint
			},
			set: { newColor in
				if let hex = Self.hexString(from: newColor) {
					model.selectCustomHex(hex)
				}
			}
		)
	}

	private var matchedPresetName: String {
		if let preset = OKLCHColorEngine.customAccentPresets.first(where: {
			$0.primaryHex.caseInsensitiveCompare(model.customAccentHex) == .orderedSame
		}) {
			return preset.name
		}
		return NSLocalizedString("Custom", comment: "Custom accent color label")
	}

	var body: some View {
		Form {
			colorSchemeSection
			surfaceTintSection
			accentColorSection
			resetSection
		}
		.surfacePaletteListBackground()
		.navigationTitle(Text("Appearance", comment: "Appearance navigation title"))
		.navigationBarTitleDisplayMode(.inline)
	}

	private var colorSchemeSection: some View {
		Section {
			Picker(NSLocalizedString("Color Scheme", comment: "Color scheme picker label"), selection: $model.userInterfaceColorPalette) {
				ForEach(UserInterfaceColorPalette.allCases, id: \.self) { palette in
					Text(String(describing: palette)).tag(palette)
				}
			}
			.pickerStyle(.segmented)
			.labelsHidden()
		} header: {
			Text("Color Scheme", comment: "Color scheme section header")
		}
		.surfacePaletteRowBackground()
	}

	private var surfaceTintSection: some View {
		Section {
			VStack(spacing: 16) {
				OKLCHColorWheelView(
					hue: $model.surfaceSeedHue,
					tintStrength: $model.surfaceTintStrength,
					isDark: isDark,
					pins: OKLCHColorEngine.moodPins,
					onSelectPin: { pin in
						Haptics.selection()
						model.applyMoodPin(pin)
					}
				)
				.frame(maxWidth: .infinity)
				.padding(.top, 4)

				LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
					ForEach(OKLCHColorEngine.moodPins) { pin in
						let isSelected = model.activeMoodPin?.id == pin.id
						MoodPinChip(
							pin: pin,
							isSelected: isSelected,
							accentColor: accentTint
						) {
							Haptics.selection()
							model.applyMoodPin(pin)
						}
					}
				}
			}
			.padding(.vertical, 4)

			VStack(alignment: .leading, spacing: 6) {
				HStack {
					Text("Tint Strength", comment: "Surface tint strength slider label")
						.font(.subheadline)
					Spacer()
					Text(model.surfaceTintStrength <= 1
						 ? NSLocalizedString("Off", comment: "Tint strength off")
						 : "\(Int(model.surfaceTintStrength.rounded()))%")
						.font(.subheadline)
						.foregroundStyle(.secondary)
						.monospacedDigit()
				}
				Slider(value: $model.surfaceTintStrength, in: 0...100, step: 1)
					.tint(accentTint)
			}
		} header: {
			Text("Surface Tint", comment: "Surface tint section header")
		}
		.surfacePaletteRowBackground()
	}

	private var accentColorSection: some View {
		let surface = resolvedSurface
		return Section {
			HStack(spacing: 8) {
				ForEach(AccentHarmony.allCases) { harmony in
					let pair = OKLCHColorEngine.computeHarmonyAccent(
						seedHue: model.surfaceSeedHue,
						tintStrength: model.surfaceTintStrength,
						harmony: harmony,
						cardHex: surface.card,
						isDark: isDark
					)
					let isSelected = model.accentMode == .harmony && model.accentHarmony == harmony
					HarmonyAccentCard(
						title: harmony.displayName,
						primaryHex: pair.primary,
						secondaryHex: pair.secondary,
						isSelected: isSelected,
						accentColor: accentTint
					) {
						Haptics.selection()
						model.selectHarmony(harmony)
					}
				}
			}
			.padding(.vertical, 4)

			HStack(spacing: 10) {
				HStack(spacing: 6) {
					Text("Custom Color", comment: "Custom accent color row label")
						.foregroundStyle(.primary)
					if model.accentMode == .custom {
						Image(systemName: "checkmark.circle.fill")
							.font(.footnote)
							.foregroundStyle(accentTint)
					}
				}

				Spacer(minLength: 8)

				Menu {
					ForEach(OKLCHColorEngine.customAccentPresets) { preset in
						Button {
							Haptics.selection()
							model.selectCustomHex(preset.primaryHex)
						} label: {
							HStack {
								Text(preset.name)
								if model.accentMode == .custom,
								   preset.primaryHex.caseInsensitiveCompare(model.customAccentHex) == .orderedSame {
									Image(systemName: "checkmark")
								}
							}
						}
					}
				} label: {
					HStack(spacing: 6) {
						Circle()
							.fill(UIColor(cssHex: model.customAccentHex).map(Color.init(uiColor:)) ?? accentTint)
							.frame(width: 12, height: 12)
							.overlay(Circle().stroke(Color(uiColor: .separator), lineWidth: 0.75))
						Text(model.accentMode == .custom ? matchedPresetName : NSLocalizedString("Presets", comment: "Custom accent presets menu label"))
							.font(.subheadline)
							.foregroundStyle(model.accentMode == .custom ? .primary : .secondary)
						Image(systemName: "chevron.up.chevron.down")
							.font(.caption2)
							.foregroundStyle(.secondary)
					}
					.padding(.horizontal, 10)
					.padding(.vertical, 5)
					.background(Color(uiColor: .tertiarySystemFill), in: Capsule())
				}

				ColorPicker("", selection: customColorBinding, supportsOpacity: false)
					.labelsHidden()
			}

			AccentLiveFeedbackBar(primary: accentTint, secondary: secondaryAccentColor)
		} header: {
			Text("Accent Color", comment: "Accent color section header")
		}
		.surfacePaletteRowBackground()
	}

	private var resetSection: some View {
		Section {
			Button(role: .destructive) {
				Haptics.selection()
				model.resetToDefaults()
			} label: {
				Text("Reset Appearance to Defaults", comment: "Reset appearance settings button")
					.frame(maxWidth: .infinity, alignment: .center)
			}
		}
		.surfacePaletteRowBackground()
	}

	private static func hexString(from color: Color) -> String? {
		let uiColor = UIColor(color)
		var r: CGFloat = 0
		var g: CGFloat = 0
		var b: CGFloat = 0
		var a: CGFloat = 0
		guard uiColor.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
		let ri = min(max(Int((r * 255.0).rounded()), 0), 255)
		let gi = min(max(Int((g * 255.0).rounded()), 0), 255)
		let bi = min(max(Int((b * 255.0).rounded()), 0), 255)
		return String(format: "#%02X%02X%02X", ri, gi, bi)
	}
}

private struct MoodPinChip: View {
	let pin: MoodPin
	let isSelected: Bool
	let accentColor: Color
	let action: () -> Void

	var body: some View {
		let dotColor = UIColor(cssHex: pin.dotHex).map(Color.init(uiColor:)) ?? .gray
		Button(action: action) {
			VStack(spacing: 4) {
				Circle()
					.fill(dotColor)
					.frame(width: 14, height: 14)
					.overlay(
						Circle()
							.stroke(Color.white.opacity(0.6), lineWidth: 1)
					)
				Text(pin.label)
					.font(.caption2.weight(isSelected ? .semibold : .regular))
					.foregroundStyle(.primary)
					.lineLimit(1)
					.minimumScaleFactor(0.8)
			}
			.frame(maxWidth: .infinity)
			.padding(.vertical, 7)
			.padding(.horizontal, 4)
			.background(
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.fill(isSelected ? accentColor.opacity(0.14) : Color(uiColor: .tertiarySystemFill))
			)
			.overlay(
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.stroke(isSelected ? accentColor : Color.clear, lineWidth: 1.5)
			)
		}
		.buttonStyle(.plain)
	}
}

private struct HarmonyAccentCard: View {
	let title: String
	let primaryHex: String
	let secondaryHex: String
	let isSelected: Bool
	let accentColor: Color
	let action: () -> Void

	var body: some View {
		let primary = UIColor(cssHex: primaryHex).map(Color.init(uiColor:)) ?? accentColor
		let secondary = UIColor(cssHex: secondaryHex).map(Color.init(uiColor:)) ?? .teal
		Button(action: action) {
			VStack(spacing: 6) {
				HStack(spacing: 6) {
					Circle()
						.fill(primary)
						.frame(width: 16, height: 16)
					Circle()
						.fill(secondary)
						.frame(width: 12, height: 12)
				}
				Text(title)
					.font(.caption.weight(isSelected ? .semibold : .medium))
					.foregroundStyle(.primary)
					.lineLimit(1)
			}
			.frame(maxWidth: .infinity)
			.padding(.vertical, 10)
			.padding(.horizontal, 6)
			.background(
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.fill(isSelected ? accentColor.opacity(0.14) : Color(uiColor: .tertiarySystemFill))
			)
			.overlay(
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.stroke(isSelected ? accentColor : Color.clear, lineWidth: 1.5)
			)
		}
		.buttonStyle(.plain)
	}
}

private struct AccentLiveFeedbackBar: View {
	let primary: Color
	let secondary: Color

	var body: some View {
		HStack(spacing: 14) {
			HStack(spacing: 6) {
				Circle()
					.fill(primary)
					.frame(width: 9, height: 9)
				Text("Unread", comment: "Accent color preview: unread indicator label")
					.font(.subheadline)
					.foregroundStyle(.primary)
			}

			Spacer(minLength: 8)

			Label {
				Text("Action", comment: "Accent color preview: primary action label")
			} icon: {
				Image(systemName: "star.fill")
			}
			.font(.subheadline.weight(.medium))
			.foregroundStyle(primary)

			HStack(spacing: 5) {
				Circle()
					.fill(secondary)
					.frame(width: 7, height: 7)
				Text("Secondary", comment: "Accent color preview: secondary accent label")
					.font(.caption.weight(.medium))
					.foregroundStyle(secondary)
			}
			.padding(.horizontal, 8)
			.padding(.vertical, 3)
			.background(secondary.opacity(0.14), in: Capsule())
		}
		.padding(.vertical, 2)
	}
}
