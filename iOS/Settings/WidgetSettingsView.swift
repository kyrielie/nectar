//
//  WidgetSettingsView.swift
//  NetNewsWire-iOS
//
//  Home Screen & Lock Screen widget configuration and diagnostics.
//

import SwiftUI
import AppChrome

@MainActor final class WidgetSettingsModel: ObservableObject {

	@Published var bookPool: WidgetBookPool {
		didSet {
			guard oldValue != bookPool else { return }
			WidgetPreferences.bookPool = bookPool
			triggerForceRefresh()
		}
	}

	@Published var onThisDayOnly: Bool {
		didSet {
			guard oldValue != onThisDayOnly else { return }
			WidgetPreferences.onThisDayOnly = onThisDayOnly
			triggerForceRefresh()
		}
	}

	@Published var quoteField: WidgetQuoteField {
		didSet {
			guard oldValue != quoteField else { return }
			WidgetPreferences.quoteField = quoteField
			triggerForceRefresh()
		}
	}

	@Published var sentencePaperStyle: WidgetSentencePaperStyle {
		didSet {
			guard oldValue != sentencePaperStyle else { return }
			WidgetPreferences.sentencePaperStyle = sentencePaperStyle
			triggerStyleRefresh(affectedKinds: [WidgetKindID.plainSentence])
		}
	}

	@Published var sentenceFontStyle: WidgetSentenceFontStyle {
		didSet {
			guard oldValue != sentenceFontStyle else { return }
			WidgetPreferences.sentenceFontStyle = sentenceFontStyle
			triggerStyleRefresh(affectedKinds: [WidgetKindID.plainSentence])
		}
	}

	@Published var sentenceAlignment: WidgetSentenceAlignment {
		didSet {
			guard oldValue != sentenceAlignment else { return }
			WidgetPreferences.sentenceAlignment = sentenceAlignment
			triggerStyleRefresh(affectedKinds: [WidgetKindID.plainSentence])
		}
	}

	@Published var sentenceTextSize: WidgetSentenceTextSize {
		didSet {
			guard oldValue != sentenceTextSize else { return }
			WidgetPreferences.sentenceTextSize = sentenceTextSize
			triggerStyleRefresh(affectedKinds: [WidgetKindID.plainSentence])
		}
	}

	@Published var tagMode: WidgetTagMode {
		didSet {
			guard oldValue != tagMode else { return }
			WidgetPreferences.tagMode = tagMode
			triggerForceRefresh()
		}
	}

	@Published var tagMaxWorkCount: Int {
		didSet {
			let clamped = max(2, min(9_999, tagMaxWorkCount))
			if clamped != tagMaxWorkCount {
				tagMaxWorkCount = clamped
				return
			}
			guard oldValue != clamped else { return }
			WidgetPreferences.tagMaxWorkCount = clamped
			triggerForceRefresh()
		}
	}

	@Published var rotationCadence: WidgetRotationCadence {
		didSet {
			guard oldValue != rotationCadence else { return }
			WidgetPreferences.rotationCadence = rotationCadence
			triggerStyleRefresh(affectedKinds: WidgetKindID.rotatingKinds)
		}
	}

	@Published var defaultStyle: WidgetStyle {
		didSet {
			guard oldValue != defaultStyle else { return }
			WidgetDefaultStylePreference.set(defaultStyle)
			triggerStyleRefresh()
		}
	}

	@Published var tagPillStyle: WidgetTagPillStyle {
		didSet {
			guard oldValue != tagPillStyle else { return }
			WidgetPreferences.tagPillStyle = tagPillStyle
			triggerStyleRefresh()
		}
	}

	@Published var ratingCeiling: WidgetRatingCeiling {
		didSet {
			guard oldValue != ratingCeiling else { return }
			WidgetRatingCeilingPreference.set(ratingCeiling)
			triggerForceRefresh()
		}
	}

	@Published var isRefreshing = false
	@Published var lastRefreshedAt: Date?

	let resolvedAppGroupIdentifier: String
	let isAppGroupContainerAvailable: Bool

	init() {
		self.bookPool = WidgetPreferences.bookPool
		self.onThisDayOnly = WidgetPreferences.onThisDayOnly
		self.quoteField = WidgetPreferences.quoteField
		self.sentencePaperStyle = WidgetPreferences.sentencePaperStyle
		self.sentenceFontStyle = WidgetPreferences.sentenceFontStyle
		self.sentenceAlignment = WidgetPreferences.sentenceAlignment
		self.sentenceTextSize = WidgetPreferences.sentenceTextSize
		self.tagMode = WidgetPreferences.tagMode
		self.tagMaxWorkCount = WidgetPreferences.tagMaxWorkCount
		self.rotationCadence = WidgetPreferences.rotationCadence
		self.defaultStyle = WidgetDefaultStylePreference.current()
		self.tagPillStyle = WidgetPreferences.tagPillStyle
		self.ratingCeiling = WidgetRatingCeilingPreference.current()
		self.lastRefreshedAt = WidgetSnapshotWriter.shared.lastWrittenSnapshot?.generatedAt
			?? WidgetSnapshotStore.load()?.generatedAt
		self.resolvedAppGroupIdentifier = WidgetAppGroup.resolvedGroupIdentifier
		self.isAppGroupContainerAvailable = WidgetAppGroup.containerURL != nil
	}

	func refreshNow() {
		guard !isRefreshing else { return }
		isRefreshing = true
		WidgetPreferences.bumpManualRefreshNonce()
		Task {
			await WidgetSnapshotWriter.shared.flushNow(force: true)
			lastRefreshedAt = Date()
			isRefreshing = false
		}
	}

	private func triggerForceRefresh() {
		Task {
			await WidgetSnapshotWriter.shared.flushNow(force: true)
			lastRefreshedAt = Date()
		}
	}

	private func triggerStyleRefresh(affectedKinds: [String]? = nil) {
		Task {
			await WidgetSnapshotWriter.shared.flushStyleOnly(affectedKinds: affectedKinds, force: true)
			lastRefreshedAt = Date()
		}
	}
}

struct WidgetSettingsView: View {

	@StateObject private var model = WidgetSettingsModel()
	@Environment(\.colorScheme) private var colorScheme

	private let previewColumns = [
		GridItem(.flexible(), spacing: 10),
		GridItem(.flexible(), spacing: 10)
	]

	var body: some View {
		Form {
			Group {
				discoverySection
				quotesSection
				randomTagsSection
				rotationSection
				styleSection
				privacySection
				diagnosticsSection
			}
			.surfacePaletteRowBackground()
		}
		.surfacePaletteListBackground()
		.navigationTitle(NSLocalizedString("Widgets", comment: "Widgets settings navigation title"))
		.navigationBarTitleDisplayMode(.inline)
	}

	private var discoverySection: some View {
		Section {
			Picker(NSLocalizedString("Book Pool", comment: "Widget book pool picker"), selection: $model.bookPool) {
				ForEach(WidgetBookPool.allCases) { pool in
					Text(pool.displayName).tag(pool)
				}
			}

			Toggle(NSLocalizedString("On This Day Only", comment: "Widget On This Day toggle"), isOn: $model.onThisDayOnly)
		} header: {
			Text("Random Books & Discovery", comment: "Widget discovery section header")
		} footer: {
			Text("On This Day restricts discovery widgets to works published or updated on today's calendar date in a previous year.", comment: "Widget discovery footer")
		}
	}

	private var quotesSection: some View {
		Section {
			Picker(NSLocalizedString("Quote Source", comment: "Widget quote source picker"), selection: $model.quoteField) {
				ForEach(WidgetQuoteField.allCases) { field in
					Text(field.displayName).tag(field)
				}
			}

			Picker(NSLocalizedString("Sentence Paper", comment: "Widget sentence paper picker"), selection: $model.sentencePaperStyle) {
				ForEach(WidgetSentencePaperStyle.allCases) { style in
					Text(style.displayName).tag(style)
				}
			}

			Picker(NSLocalizedString("Sentence Font", comment: "Widget sentence font picker"), selection: $model.sentenceFontStyle) {
				ForEach(WidgetSentenceFontStyle.allCases) { style in
					Text(style.displayName).tag(style)
				}
			}

			Picker(NSLocalizedString("Sentence Alignment", comment: "Widget sentence alignment picker"), selection: $model.sentenceAlignment) {
				ForEach(WidgetSentenceAlignment.allCases) { alignment in
					Text(alignment.displayName).tag(alignment)
				}
			}

			Picker(NSLocalizedString("Sentence Size", comment: "Widget sentence size picker"), selection: $model.sentenceTextSize) {
				ForEach(WidgetSentenceTextSize.allCases) { size in
					Text(size.displayName).tag(size)
				}
			}
			.pickerStyle(.segmented)
		} header: {
			Text("Plain Sentence & Quotes", comment: "Widget quotes section header")
		}
	}

	private var randomTagsSection: some View {
		Section {
			Picker(NSLocalizedString("Tag Mode", comment: "Widget tag mode picker"), selection: $model.tagMode) {
				ForEach(WidgetTagMode.allCases) { mode in
					Text(mode.displayName).tag(mode)
				}
			}

			if model.tagMode == .customMaxWorks {
				Stepper(
					value: $model.tagMaxWorkCount,
					in: 2...9_999
				) {
					LabeledContent(NSLocalizedString("Fewer Than", comment: "Widget max work count label")) {
						Text("\(model.tagMaxWorkCount) works")
							.foregroundStyle(.secondary)
					}
				}
			}
		} header: {
			Text("Random Freeform Tags", comment: "Widget random tags section header")
		}
	}

	private var rotationSection: some View {
		Section {
			Picker(NSLocalizedString("Rotate Discovery Widgets", comment: "Widget rotation cadence picker"), selection: $model.rotationCadence) {
				ForEach(WidgetRotationCadence.allCases) { cadence in
					Text(cadence.displayName).tag(cadence)
				}
			}
		} header: {
			Text("Rotation Cadence", comment: "Widget rotation section header")
		} footer: {
			Text("Controls how often Plain Sentence, Random Book, Read Later, and Random Freeform Tag rotate to a new item. Reading stats always refresh when you read.", comment: "Widget rotation footer")
		}
	}

	private var styleSection: some View {
		Section {
			Picker(NSLocalizedString("Default Style", comment: "Widget default style picker"), selection: $model.defaultStyle) {
				ForEach(WidgetStyle.allCases) { style in
					Text(style.displayName).tag(style)
				}
			}
			.pickerStyle(.segmented)

			Picker(NSLocalizedString("Tag Pill Style", comment: "Widget tag pill style picker"), selection: $model.tagPillStyle) {
				ForEach(WidgetTagPillStyle.allCases) { pillStyle in
					Text(pillStyle.displayName).tag(pillStyle)
				}
			}
			.pickerStyle(.segmented)

			livePreviewGrid
				.padding(.vertical, 4)
		} header: {
			Text("Widget Style", comment: "Widget style section header")
		}
	}

	private var privacySection: some View {
		Section {
			Picker(NSLocalizedString("Widget Rating Ceiling", comment: "Widget rating ceiling picker"), selection: $model.ratingCeiling) {
				ForEach(WidgetRatingCeiling.allCases) { ceiling in
					Text(ceiling.displayName).tag(ceiling)
				}
			}
		} header: {
			Text("Privacy & Content", comment: "Widget privacy section header")
		} footer: {
			Text("Works rated above this ceiling and works hidden by your tag blocklist are excluded from Home Screen and Lock Screen widgets.", comment: "Widget privacy footer")
		}
	}

	private var diagnosticsSection: some View {
		Section {
			Button {
				model.refreshNow()
			} label: {
				HStack {
					Text(model.isRefreshing
						 ? NSLocalizedString("Refreshing…", comment: "Widgets refreshing status")
						 : NSLocalizedString("Refresh Widgets Now", comment: "Refresh widgets button"))
					if model.isRefreshing {
						Spacer()
						ProgressView()
					}
				}
			}
			.disabled(model.isRefreshing)

			LabeledContent(NSLocalizedString("Last Updated", comment: "Widget last updated label")) {
				if let lastRefreshedAt = model.lastRefreshedAt {
					Text(lastRefreshedAt.formatted(date: .abbreviated, time: .shortened))
						.foregroundStyle(.secondary)
				} else {
					Text(NSLocalizedString("Never", comment: "Widget never updated"))
						.foregroundStyle(.secondary)
				}
			}

			LabeledContent(NSLocalizedString("App Group", comment: "Widget app group label")) {
				Text(model.isAppGroupContainerAvailable
					 ? model.resolvedAppGroupIdentifier
					 : "\(model.resolvedAppGroupIdentifier) (Unavailable)")
					.font(.caption)
					.foregroundStyle(model.isAppGroupContainerAvailable ? Color.secondary : Color.orange)
					.lineLimit(1)
					.truncationMode(.middle)
			}
		} header: {
			Text("Sync & Diagnostics", comment: "Widget sync and diagnostics section header")
		}
	}

	private var livePreviewGrid: some View {
		let theme = WidgetSnapshotWriter.shared.buildThemeSnapshot()
		return LazyVGrid(columns: previewColumns, spacing: 10) {
			ForEach(WidgetStyle.allCases) { style in
				let palette = WidgetStylePalette.resolve(
					style: style,
					colorScheme: colorScheme,
					renderMode: .fullColor,
					theme: theme
				)
				Button {
					model.defaultStyle = style
				} label: {
					previewCard(style: style, palette: palette, isSelected: model.defaultStyle == style)
				}
				.buttonStyle(.plain)
			}
		}
	}

	private func previewCard(style: WidgetStyle, palette: WidgetStylePalette, isSelected: Bool) -> some View {
		VStack(alignment: .leading, spacing: 6) {
			Text(style.displayName)
				.font(.system(size: 10, weight: .bold))
				.foregroundStyle(Color(widgetHex: palette.secondaryTextHex))

			Text("The Stars Between Chapters")
				.font(style == .ao3 ? .custom("Georgia", size: 11).weight(.semibold) : .system(size: 11, weight: .semibold))
				.foregroundStyle(Color(widgetHex: style == .ao3 ? palette.accentHex : palette.primaryTextHex))
				.lineLimit(2)

			Spacer(minLength: 2)

			RoundedRectangle(cornerRadius: 3)
				.fill(Color(widgetHex: palette.accentHex))
				.frame(height: palette.progressHeight)
		}
		.padding(10)
		.frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
		.background {
			if palette.usesMaterialCanvas {
				RoundedRectangle(cornerRadius: 12, style: .continuous)
					.fill(.ultraThinMaterial)
					.overlay(
						RoundedRectangle(cornerRadius: 12, style: .continuous)
							.fill(Color(widgetHex: palette.canvasBackgroundHex).opacity(0.10))
					)
			} else if palette.canvasGradientHexes.count >= 2 {
				RoundedRectangle(cornerRadius: 12, style: .continuous)
					.fill(
						LinearGradient(
							colors: palette.canvasGradientHexes.map { Color(widgetHex: $0) },
							startPoint: .topLeading,
							endPoint: .bottomTrailing
						)
					)
			} else {
				RoundedRectangle(cornerRadius: 12, style: .continuous)
					.fill(Color(widgetHex: palette.canvasBackgroundHex))
			}
		}
		.overlay {
			RoundedRectangle(cornerRadius: 12, style: .continuous)
				.strokeBorder(
					isSelected ? Color.accentColor : Color(widgetHex: palette.borderHex).opacity(palette.borderOpacity),
					lineWidth: isSelected ? 2 : 1
				)
		}
	}
}
