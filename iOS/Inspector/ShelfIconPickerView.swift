//
//  ShelfIconPickerView.swift
//  Nectar
//

import SwiftUI
import Account
import Images

struct ShelfIconPickerView: View {

	@Binding var selectedIcon: CustomIcon?
	let supportsAO3Mark: Bool
	let fallbackIcon: IconImage?
	@Environment(\.dismiss) private var dismiss

	@State private var selectedTab: PickerTab = .symbols
	@State private var searchText: String = ""
	@State private var selectedColorHex: String?
	@State private var emojiInput: String = ""

	enum PickerTab: String, CaseIterable, Identifiable {
		case symbols = "Symbols"
		case emoji = "Emoji"
		case auto = "Auto"
		var id: String { rawValue }
	}

	private static let curatedSymbols: [String] = [
		"book", "books.vertical", "bookmark", "tag", "magnifyingglass",
		"sparkles", "heart", "star", "flame", "moon.stars",
		"sun.max", "clock", "bell", "tray.full", "folder",
		"link", "person", "person.2", "wand.and.stars", "leaf"
	]

	private static let quickEmojis: [String] = [
		"📚", "📖", "🔖", "✨", "❤️", "⭐️", "🔥", "🌙",
		"☀️", "🕰️", "🔔", "📁", "🔗", "🪄", "🌿", "🍂",
		"🐉", "🗡️", "👑", "☕️", "🍵", "🎭", "💌", "📝"
	]

	private static let colorSwatches: [(name: String, hex: String?)] = [
		("Accent", nil),
		("Crimson", "#D9383A"),
		("Coral", "#E86A58"),
		("Amber", "#E69F00"),
		("Emerald", "#2E9F65"),
		("Teal", "#1F9D97"),
		("Cobalt", "#2D6CDF"),
		("Indigo", "#5856D6"),
		("Plum", "#9B4DCA"),
		("Rose", "#D64E8A"),
		("Slate", "#6C757D")
	]

	init(
		selectedIcon: Binding<CustomIcon?>,
		supportsAO3Mark: Bool = true,
		fallbackIcon: IconImage? = nil
	) {
		_selectedIcon = selectedIcon
		self.supportsAO3Mark = supportsAO3Mark
		self.fallbackIcon = fallbackIcon

		switch selectedIcon.wrappedValue {
		case .symbol(_, let colorHex):
			_selectedTab = State(initialValue: .symbols)
			_selectedColorHex = State(initialValue: colorHex)
		case .ao3Mark:
			_selectedTab = State(initialValue: .symbols)
		case .emoji(let emoji):
			_selectedTab = State(initialValue: .emoji)
			_emojiInput = State(initialValue: emoji)
		case nil:
			_selectedTab = State(initialValue: .symbols)
		}
	}

	/// Extracts the last emoji grapheme cluster from `text`, supporting standard
	/// emoji presentation scalars, variation-selector emojis (U+FE0F), keycap
	/// sequences (U+20E3), ZWJ sequences (U+200D), and skin-tone modifiers while
	/// ignoring plain ASCII letters, digits, and punctuation.
	nonisolated static func extractLastEmoji(from text: String) -> String? {
		let emojiClusters = text.filter { character in
			let scalars = character.unicodeScalars
			if scalars.contains(where: { $0.properties.isEmojiPresentation }) {
				return true
			}
			let hasEmojiScalar = scalars.contains(where: { $0.properties.isEmoji })
			guard hasEmojiScalar else { return false }
			let hasEmojiModifierOrCombiner = scalars.contains { scalar in
				scalar.value == 0xFE0F || scalar.value == 0x20E3 || scalar.value == 0x200D
			}
			if hasEmojiModifierOrCombiner {
				return true
			}
			return scalars.contains { $0.properties.isEmoji && $0.value >= 0x203C }
		}
		guard let last = emojiClusters.last else {
			return nil
		}
		return String(last)
	}

	var body: some View {
		NavigationStack {
			VStack(spacing: 16) {
				previewHeader

				Picker("Mode", selection: $selectedTab) {
					ForEach(PickerTab.allCases) { tab in
						Text(tab.rawValue).tag(tab)
					}
				}
				.pickerStyle(.segmented)
				.padding(.horizontal)

				switch selectedTab {
				case .symbols:
					symbolsContent
				case .emoji:
					emojiContent
				case .auto:
					autoContent
				}

				Spacer()
			}
			.navigationTitle("Choose Icon")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .confirmationAction) {
					Button("Done") {
						dismiss()
					}
				}
			}
		}
	}

	private var previewHeader: some View {
		Group {
			if let selectedIcon, let image = CustomIconRenderer.iconImage(for: selectedIcon)?.image {
				Image(uiImage: image)
					.resizable()
					.scaledToFit()
			} else if let fallbackIcon {
				if fallbackIcon.isSymbol {
					Image(uiImage: fallbackIcon.image.withRenderingMode(.alwaysTemplate))
						.resizable()
						.scaledToFit()
						.foregroundStyle(Color(fallbackIcon.preferredColor ?? Assets.Colors.secondaryAccent))
				} else {
					Image(uiImage: fallbackIcon.image)
						.resizable()
						.scaledToFit()
				}
			} else {
				Image(systemName: "app.dashed")
					.resizable()
					.scaledToFit()
					.foregroundStyle(.secondary)
			}
		}
		.frame(width: 56, height: 56)
		.padding(.top, 12)
	}

	private var symbolsContent: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 16) {
				TextField("Search symbols", text: $searchText)
					.textFieldStyle(.roundedBorder)
					.padding(.horizontal)

				ScrollView(.horizontal, showsIndicators: false) {
					HStack(spacing: 10) {
						ForEach(Self.colorSwatches, id: \.name) { swatch in
							Button {
								selectedColorHex = swatch.hex
								if case .symbol(let name, _) = selectedIcon {
									selectedIcon = .symbol(name: name, colorHex: swatch.hex)
								}
							} label: {
								Circle()
									.fill(swatch.hex.flatMap { Color(hex: $0) } ?? Color(Assets.Colors.primaryAccent))
									.frame(width: 28, height: 28)
									.overlay(
										Circle()
											.stroke(Color.primary, lineWidth: selectedColorHex == swatch.hex ? 2 : 0)
									)
							}
						}
					}
					.padding(.horizontal)
				}

				LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 12) {
					if supportsAO3Mark {
						let isSelected = selectedIcon == .ao3Mark
						Button {
							selectedIcon = .ao3Mark
						} label: {
							Text("AO3")
								.font(.caption.bold())
								.frame(width: 44, height: 44)
								.background(Color(.secondarySystemBackground))
								.clipShape(RoundedRectangle(cornerRadius: 8))
								.overlay(
									RoundedRectangle(cornerRadius: 8)
										.stroke(Color.accentColor, lineWidth: isSelected ? 2 : 0)
								)
						}
					}

					ForEach(filteredSymbols, id: \.self) { symbol in
						let isSelected: Bool = {
							if case .symbol(let name, _) = selectedIcon {
								return name == symbol
							}
							return false
						}()
						Button {
							selectedIcon = .symbol(name: symbol, colorHex: selectedColorHex)
						} label: {
							Image(systemName: symbol)
								.font(.title3)
								.foregroundStyle(selectedColorHex.flatMap { Color(hex: $0) } ?? Color(Assets.Colors.primaryAccent))
								.frame(width: 44, height: 44)
								.background(Color(.secondarySystemBackground))
								.clipShape(RoundedRectangle(cornerRadius: 8))
								.overlay(
									RoundedRectangle(cornerRadius: 8)
										.stroke(Color.accentColor, lineWidth: isSelected ? 2 : 0)
								)
						}
					}
				}
				.padding(.horizontal)
			}
		}
	}

	private var filteredSymbols: [String] {
		let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return Self.curatedSymbols }
		return Self.curatedSymbols.filter { $0.localizedCaseInsensitiveContains(trimmed) }
	}

	private var emojiContent: some View {
		ScrollView {
			VStack(spacing: 16) {
				HStack(spacing: 8) {
					TextField("Type an emoji", text: $emojiInput)
						.textFieldStyle(.roundedBorder)
						.onChange(of: emojiInput) { newValue in
							if let emoji = Self.extractLastEmoji(from: newValue) {
								selectedIcon = .emoji(emoji)
								if newValue != emoji {
									emojiInput = emoji
								}
							}
						}

					if !emojiInput.isEmpty {
						Button {
							emojiInput = ""
						} label: {
							Image(systemName: "xmark.circle.fill")
								.foregroundStyle(.secondary)
						}
						.buttonStyle(.plain)
						.accessibilityLabel("Clear emoji")
					}
				}
				.padding(.horizontal)

				LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 12) {
					ForEach(Self.quickEmojis, id: \.self) { emoji in
						let isSelected: Bool = {
							if case .emoji(let value) = selectedIcon {
								return value == emoji
							}
							return false
						}()
						Button {
							emojiInput = emoji
							selectedIcon = .emoji(emoji)
						} label: {
							Text(emoji)
								.font(.title2)
								.frame(width: 44, height: 44)
								.background(Color(.secondarySystemBackground))
								.clipShape(RoundedRectangle(cornerRadius: 8))
								.overlay(
									RoundedRectangle(cornerRadius: 8)
										.stroke(Color.accentColor, lineWidth: isSelected ? 2 : 0)
								)
						}
					}
				}
				.padding(.horizontal)
			}
		}
	}

	private var autoContent: some View {
		VStack(spacing: 12) {
			Text("Use the automatic icon based on the shelf type.")
				.font(.subheadline)
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.center)
				.padding(.horizontal)

			Button("Reset to Auto") {
				selectedIcon = nil
			}
			.buttonStyle(.borderedProminent)
		}
		.padding(.top, 24)
	}
}

private extension Color {
	init?(hex: String) {
		var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
		if cleaned.hasPrefix("#") {
			cleaned.removeFirst()
		}
		guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
			return nil
		}
		let r = Double((value & 0xFF0000) >> 16) / 255.0
		let g = Double((value & 0x00FF00) >> 8) / 255.0
		let b = Double(value & 0x0000FF) / 255.0
		self.init(red: r, green: g, blue: b)
	}
}
