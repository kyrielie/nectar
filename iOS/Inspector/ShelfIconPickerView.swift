//
//  ShelfIconPickerView.swift
//  Nectar
//

import SwiftUI
import UIKit
import HexColor
import Account
import Images

struct ShelfIconPickerView: View {

	@Binding var selectedIcon: CustomIcon?
	let supportsAO3Mark: Bool
	let fallbackIcon: IconImage?
	@Environment(\.dismiss) private var dismiss
	@Environment(\.surfacePaletteObserver) private var surfaceObserver

	private var cellTileBackground: Color {
		surfaceObserver?.settingsCellBackground ?? Color(uiColor: .secondarySystemGroupedBackground)
	}

	@State private var selectedTab: PickerTab = .symbols
	@State private var searchText: String = ""
	@State private var selectedColorHex: String?
	@State private var customColor: Color = Color(Assets.Colors.primaryAccent)
	@State private var emojiInput: String = ""

	enum PickerTab: String, CaseIterable, Identifiable {
		case symbols = "Symbols"
		case emoji = "Emoji"
		var id: String { rawValue }
	}

	private struct SymbolEntry: Hashable {
		let name: String
		let keywords: String
	}

	private struct SymbolCategory: Identifiable {
		let name: String
		let items: [SymbolEntry]
		var id: String { name }
	}

	private struct EmojiCategory: Identifiable {
		let name: String
		let items: [String]
		var id: String { name }
	}

	private static let symbolCategories: [SymbolCategory] = [
		SymbolCategory(name: "Reading & Library", items: [
			SymbolEntry(name: "book", keywords: "read novel fic"),
			SymbolEntry(name: "book.closed", keywords: "read novel hardcover"),
			SymbolEntry(name: "books.vertical", keywords: "shelf library series"),
			SymbolEntry(name: "bookmark", keywords: "save tbr later"),
			SymbolEntry(name: "tag", keywords: "fandom ship trope"),
			SymbolEntry(name: "magnifyingglass", keywords: "search filter query"),
			SymbolEntry(name: "doc.text", keywords: "chapter rss article"),
			SymbolEntry(name: "newspaper", keywords: "blog news rss"),
			SymbolEntry(name: "text.book.closed", keywords: "story anthology"),
			SymbolEntry(name: "eyeglasses", keywords: "read study"),
			SymbolEntry(name: "highlighter", keywords: "quote notes"),
			SymbolEntry(name: "quote.bubble", keywords: "dialogue commentary")
		]),
		SymbolCategory(name: "Fantasy & Mood", items: [
			SymbolEntry(name: "sparkles", keywords: "magic favorite shine"),
			SymbolEntry(name: "wand.and.stars", keywords: "magic fantasy wizard"),
			SymbolEntry(name: "heart", keywords: "romance ship love fluff"),
			SymbolEntry(name: "flame", keywords: "hot angst burn action"),
			SymbolEntry(name: "star", keywords: "top kudos best"),
			SymbolEntry(name: "crown", keywords: "royalty au favorite"),
			SymbolEntry(name: "bolt", keywords: "action thriller fast"),
			SymbolEntry(name: "theatermasks", keywords: "drama angst comedy"),
			SymbolEntry(name: "shield", keywords: "adventure knight fantasy"),
			SymbolEntry(name: "moon.stars", keywords: "night bedtime sleep dark"),
			SymbolEntry(name: "sun.max", keywords: "fluff warm comfort"),
			SymbolEntry(name: "snowflake", keywords: "winter hurt comfort")
		]),
		SymbolCategory(name: "Organization & People", items: [
			SymbolEntry(name: "clock", keywords: "time loop marked later history"),
			SymbolEntry(name: "hourglass", keywords: "slow burn time"),
			SymbolEntry(name: "folder", keywords: "collection group"),
			SymbolEntry(name: "tray.full", keywords: "inbox queue backlog"),
			SymbolEntry(name: "link", keywords: "import url manual"),
			SymbolEntry(name: "person", keywords: "author creator user"),
			SymbolEntry(name: "person.2", keywords: "ship pair duo"),
			SymbolEntry(name: "bell", keywords: "subscriptions notify alerts"),
			SymbolEntry(name: "pin", keywords: "pinned priority"),
			SymbolEntry(name: "flag", keywords: "review mark"),
			SymbolEntry(name: "archivebox", keywords: "completed archive"),
			SymbolEntry(name: "globe", keywords: "web rss site")
		]),
		SymbolCategory(name: "Nature & Vibes", items: [
			SymbolEntry(name: "leaf", keywords: "nature cozy slice of life"),
			SymbolEntry(name: "cup.and.saucer", keywords: "coffee shop au cozy"),
			SymbolEntry(name: "mug", keywords: "tea warm comfort"),
			SymbolEntry(name: "music.note", keywords: "songfic playlist"),
			SymbolEntry(name: "headphones", keywords: "podfic audio"),
			SymbolEntry(name: "airplane", keywords: "travel roadtrip"),
			SymbolEntry(name: "pawprint", keywords: "animals pets"),
			SymbolEntry(name: "bird", keywords: "freedom sky"),
			SymbolEntry(name: "drop", keywords: "ocean rain angst"),
			SymbolEntry(name: "cloud.rain", keywords: "rain cozy melancholy"),
			SymbolEntry(name: "camera", keywords: "visual art"),
			SymbolEntry(name: "gift", keywords: "exchange fest yuletide")
		])
	]

	private static let emojiCategories: [EmojiCategory] = [
		EmojiCategory(name: "Reading & Notes", items: [
			"📚", "📖", "🔖", "📝", "💌", "🗞️"
		]),
		EmojiCategory(name: "Genres & Tropes", items: [
			"✨", "⏳", "🗡️", "🐉", "👑", "🪄",
			"🔥", "❤️", "🎭", "🌌", "🩸", "🕵️"
		]),
		EmojiCategory(name: "Vibes & Nature", items: [
			"🌙", "☀️", "☕️", "🍵", "🌿", "🍂",
			"🌊", "❄️", "🦋", "🦊", "🐈‍⬛", "🕯️"
		])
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
			if let colorHex, let color = Color(hex: colorHex) {
				_customColor = State(initialValue: color)
			}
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
			VStack(spacing: 12) {
				previewCard
					.padding(.horizontal)
					.padding(.top, 8)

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
				}
			}
			.surfacePaletteListBackground()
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
		.surfacePaletteModalSheet()
	}

	private var previewCard: some View {
		HStack(spacing: 12) {
			previewGlyph
				.frame(width: 52, height: 52)
				.background(Color.secondary.opacity(0.10))
				.clipShape(RoundedRectangle(cornerRadius: 12))

			VStack(alignment: .leading, spacing: 2) {
				Text(previewTitle)
					.font(.subheadline.weight(.semibold))
				Text(selectedIcon == nil ? "Matches shelf type" : "Custom override active")
					.font(.caption)
					.foregroundStyle(.secondary)
			}

			Spacer()

			if selectedIcon != nil {
				Button("Auto") {
					selectedIcon = nil
					emojiInput = ""
				}
				.font(.caption.weight(.semibold))
				.buttonStyle(.bordered)
				.buttonBorderShape(.capsule)
			}
		}
		.padding(12)
		.background(cellTileBackground)
		.clipShape(RoundedRectangle(cornerRadius: 14))
	}

	private var previewTitle: String {
		switch selectedIcon {
		case .ao3Mark:
			return "AO3 Mark"
		case .emoji:
			return "Custom Emoji"
		case .symbol:
			return "SF Symbol"
		case nil:
			return "Automatic Icon"
		}
	}

	private var previewGlyph: some View {
		Group {
			if let selectedIcon, let image = CustomIconRenderer.iconImage(for: selectedIcon)?.image {
				Image(uiImage: image)
					.resizable()
					.scaledToFit()
					.padding(8)
			} else if let fallbackIcon {
				if fallbackIcon.isSymbol {
					Image(uiImage: fallbackIcon.image.withRenderingMode(.alwaysTemplate))
						.resizable()
						.scaledToFit()
						.foregroundStyle(Color(fallbackIcon.preferredColor ?? Assets.Colors.secondaryAccent))
						.padding(8)
				} else {
					Image(uiImage: fallbackIcon.image)
						.resizable()
						.scaledToFit()
						.padding(8)
				}
			} else {
				Image(systemName: "books.vertical")
					.font(.title2)
					.foregroundStyle(.secondary)
			}
		}
	}

	private var activeSymbolTint: Color {
		selectedColorHex.flatMap { Color(hex: $0) } ?? Color(Assets.Colors.primaryAccent)
	}

	private var symbolsContent: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 14) {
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
											.stroke(Color.primary, lineWidth: selectedColorHex == swatch.hex ? 2.5 : 0)
											.padding(-2)
									)
							}
							.accessibilityLabel(swatch.name)
						}

						ColorPicker("Custom Color", selection: $customColor, supportsOpacity: false)
							.labelsHidden()
							.onChange(of: customColor) { newColor in
								if let hex = newColor.hexString {
									selectedColorHex = hex
									if case .symbol(let name, _) = selectedIcon {
										selectedIcon = .symbol(name: name, colorHex: hex)
									}
								}
							}
					}
					.padding(.horizontal)
					.padding(.vertical, 4)
				}

				TextField("Search symbols (e.g. magic, book, time)", text: $searchText)
					.textFieldStyle(.roundedBorder)
					.padding(.horizontal)

				let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

				if supportsAO3Mark && (query.isEmpty || "ao3 archive logo".contains(query)) {
					VStack(alignment: .leading, spacing: 8) {
						Text("ARCHIVE OF OUR OWN")
							.font(.caption.weight(.semibold))
							.foregroundStyle(.secondary)
							.padding(.horizontal)

						LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 10) {
							let isSelected = selectedIcon == .ao3Mark
							Button {
								selectedIcon = .ao3Mark
							} label: {
								Text("AO3")
									.font(.caption.bold())
									.foregroundStyle(Color(hex: "#990000") ?? .red)
									.frame(width: 46, height: 46)
									.background(cellTileBackground)
									.clipShape(RoundedRectangle(cornerRadius: 10))
									.overlay(
										RoundedRectangle(cornerRadius: 10)
											.stroke(Color.accentColor, lineWidth: isSelected ? 2 : 0)
									)
							}
						}
						.padding(.horizontal)
					}
				}

				ForEach(filteredCategories) { category in
					VStack(alignment: .leading, spacing: 8) {
						Text(category.name.uppercased())
							.font(.caption.weight(.semibold))
							.foregroundStyle(.secondary)
							.padding(.horizontal)

						LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 10) {
							ForEach(category.items, id: \.name) { entry in
								let isSelected: Bool = {
									if case .symbol(let name, _) = selectedIcon {
										return name == entry.name
									}
									return false
								}()
								Button {
									selectedIcon = .symbol(name: entry.name, colorHex: selectedColorHex)
								} label: {
									Image(systemName: entry.name)
										.font(.title3)
										.foregroundStyle(activeSymbolTint)
										.frame(width: 46, height: 46)
										.background(cellTileBackground)
										.clipShape(RoundedRectangle(cornerRadius: 10))
										.overlay(
											RoundedRectangle(cornerRadius: 10)
												.stroke(Color.accentColor, lineWidth: isSelected ? 2 : 0)
										)
								}
							}
						}
						.padding(.horizontal)
					}
				}
			}
			.padding(.bottom, 20)
		}
	}

	private var filteredCategories: [SymbolCategory] {
		let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		guard !query.isEmpty else {
			return Self.symbolCategories
		}
		return Self.symbolCategories.compactMap { category in
			let matches = category.items.filter {
				$0.name.lowercased().contains(query) || $0.keywords.lowercased().contains(query)
			}
			return matches.isEmpty ? nil : SymbolCategory(name: category.name, items: matches)
		}
	}

	private var emojiContent: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 14) {
				HStack(spacing: 8) {
					TextField("Type or paste any emoji", text: $emojiInput)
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

				ForEach(Self.emojiCategories) { category in
					VStack(alignment: .leading, spacing: 8) {
						Text(category.name.uppercased())
							.font(.caption.weight(.semibold))
							.foregroundStyle(.secondary)
							.padding(.horizontal)

						LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 10) {
							ForEach(category.items, id: \.self) { emoji in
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
										.frame(width: 46, height: 46)
										.background(cellTileBackground)
										.clipShape(RoundedRectangle(cornerRadius: 10))
										.overlay(
											RoundedRectangle(cornerRadius: 10)
												.stroke(Color.accentColor, lineWidth: isSelected ? 2 : 0)
										)
								}
							}
						}
						.padding(.horizontal)
					}
				}
			}
			.padding(.bottom, 20)
		}
	}
}

private extension Color {
	init?(hex: String) {
		guard let uiColor = UIColor(cssHex: hex) else {
			return nil
		}
		self.init(uiColor: uiColor)
	}

	var hexString: String? {
		let uiColor = UIColor(self)
		var r: CGFloat = 0
		var g: CGFloat = 0
		var b: CGFloat = 0
		var a: CGFloat = 0
		guard uiColor.getRed(&r, green: &g, blue: &b, alpha: &a) else {
			return nil
		}
		return String(format: "#%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
	}
}
