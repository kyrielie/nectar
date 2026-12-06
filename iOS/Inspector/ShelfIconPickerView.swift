//
//  ShelfIconPickerView.swift
//  Nectar
//

import SwiftUI
import Account

struct ShelfIconPickerView: View {

	@Binding var selectedIcon: CustomIcon?
	let supportsAO3Mark: Bool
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

	init(selectedIcon: Binding<CustomIcon?>, supportsAO3Mark: Bool = true) {
		_selectedIcon = selectedIcon
		self.supportsAO3Mark = supportsAO3Mark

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
			_selectedTab = State(initialValue: .auto)
		}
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
						Button {
							selectedIcon = .ao3Mark
						} label: {
							Text("AO3")
								.font(.caption.bold())
								.frame(width: 44, height: 44)
								.background(Color(.secondarySystemBackground))
								.clipShape(RoundedRectangle(cornerRadius: 8))
						}
					}

					ForEach(filteredSymbols, id: \.self) { symbol in
						Button {
							selectedIcon = .symbol(name: symbol, colorHex: selectedColorHex)
						} label: {
							Image(systemName: symbol)
								.font(.title3)
								.foregroundStyle(selectedColorHex.flatMap { Color(hex: $0) } ?? Color(Assets.Colors.primaryAccent))
								.frame(width: 44, height: 44)
								.background(Color(.secondarySystemBackground))
								.clipShape(RoundedRectangle(cornerRadius: 8))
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
				TextField("Type an emoji", text: $emojiInput)
					.textFieldStyle(.roundedBorder)
					.padding(.horizontal)
					.onChange(of: emojiInput) { newValue in
						let emojiChars = newValue.filter { char in
							char.unicodeScalars.contains { $0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0x238C) }
						}
						if let last = emojiChars.last {
							let single = String(last)
							if newValue != single {
								DispatchQueue.main.async {
									emojiInput = single
								}
							}
							selectedIcon = .emoji(single)
						} else if !newValue.isEmpty {
							DispatchQueue.main.async {
								emojiInput = ""
							}
						}
					}

				LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 12) {
					ForEach(Self.quickEmojis, id: \.self) { emoji in
						Button {
							emojiInput = emoji
							selectedIcon = .emoji(emoji)
						} label: {
							Text(emoji)
								.font(.title2)
								.frame(width: 44, height: 44)
								.background(Color(.secondarySystemBackground))
								.clipShape(RoundedRectangle(cornerRadius: 8))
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
