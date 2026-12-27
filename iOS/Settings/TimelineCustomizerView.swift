//
//  TimelineCustomizerView.swift
//  NetNewsWire-iOS
//
//  Timeline layout settings: live preview on top, line count stepper, tag display
//  mode, conditional OKLCH Badges card (pill style + surface harmonies + fixed palettes),
//  margin indicators, and stats visibility.
//

import SwiftUI
import UIKit
import Articles
import AppChrome
import HexColor
import Images

@MainActor final class TimelineCustomizerModel: ObservableObject {

	static var previewArticle: Article {
		var components = DateComponents()
		components.year = 1954
		components.month = 7
		components.day = 29

		let calendar = Calendar.current
		let date = calendar.date(from: components)!

		return Article(
			accountID: "_testID",
			articleID: "_testArticleID",
			feedID: "_testFeedID",
			uniqueID: UUID().uuidString,
			title: "At The Sign Of The Prancing Pony",
			contentHTML: nil,
			contentText: "Bree was the chief village of Bree-land, a small country a few miles broad whose chief claim to fame was its aluminum siding industry. The Men of Bree were cheerful and independent: they belonged to nobody but themselves. In the lands beyond Bree there were mysterious wanderers.",
			markdown: nil,
			url: nil,
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			datePublished: date,
			dateModified: nil,
			authors: Set([Author(authorID: "_testAuthorID", name: "J. R. R. Tolkien", url: nil, avatarURL: nil, emailAddress: nil)!]),
			wordCount: 4231,
			isComplete: false,
			fandoms: ["The Lord of the Rings - J. R. R. Tolkien"],
			relationships: ["Aragorn/Arwen"],
			characters: ["Aragorn", "Frodo Baggins", "Barliman Butterbur"],
			ratings: ["Teen And Up Audiences"],
			warnings: ["No Archive Warnings Apply"],
			categories: ["Fluff", "Canon-Compliant", "Introspection"],
			status: ArticleStatus(articleID: "_testArticleID", read: false, starred: true, dateArrived: .now, loved: true)
		)
	}

	@Published var numberOfLines: Int {
		didSet {
			guard oldValue != numberOfLines else { return }
			AppDefaults.shared.timelineNumberOfLines = numberOfLines
		}
	}

	@Published var tagDisplayMode: TagDisplayMode {
		didSet {
			guard oldValue != tagDisplayMode else { return }
			AppDefaults.shared.timelineTagDisplayMode = tagDisplayMode
		}
	}

	@Published var statsVisible: Bool {
		didSet {
			guard oldValue != statsVisible else { return }
			AppDefaults.shared.statsVisible = statsVisible
		}
	}

	@Published var badgeColorMode: BadgeColorPalette {
		didSet {
			guard !isSyncing, oldValue != badgeColorMode else { return }
			AppDefaults.shared.badgeColorMode = badgeColorMode
		}
	}

	@Published var badgePillStyle: BadgePillStyle {
		didSet {
			guard !isSyncing, oldValue != badgePillStyle else { return }
			AppDefaults.shared.badgePillStyle = badgePillStyle
		}
	}

	@Published var badgeHarmony: AccentHarmony {
		didSet {
			guard !isSyncing, oldValue != badgeHarmony else { return }
			AppDefaults.shared.badgeHarmony = badgeHarmony
		}
	}

	@Published var statusIndicatorMode: TimelineStatusIndicatorMode {
		didSet {
			guard oldValue != statusIndicatorMode else { return }
			AppDefaults.shared.timelineStatusIndicatorMode = statusIndicatorMode
		}
	}

	@Published var showLastOpenedIndicator: Bool {
		didSet {
			guard oldValue != showLastOpenedIndicator else { return }
			AppDefaults.shared.timelineShowLastOpenedIndicator = showLastOpenedIndicator
		}
	}

	@Published private(set) var surfaceSeedHue: Double
	@Published private(set) var surfaceTintStrength: Double

	private var isSyncing = false
	private let observerBag: ObserverBag

	init(notificationCenter: NotificationCenter = .default) {
		let defaults = AppDefaults.shared
		self.numberOfLines = defaults.timelineNumberOfLines
		self.tagDisplayMode = defaults.timelineTagDisplayMode
		self.statsVisible = defaults.statsVisible
		self.badgeColorMode = defaults.badgeColorMode
		self.badgePillStyle = defaults.badgePillStyle
		self.badgeHarmony = defaults.badgeHarmony
		self.statusIndicatorMode = defaults.timelineStatusIndicatorMode
		self.showLastOpenedIndicator = defaults.timelineShowLastOpenedIndicator
		self.surfaceSeedHue = defaults.surfaceSeedHue
		self.surfaceTintStrength = defaults.surfaceTintStrength

		self.observerBag = ObserverBag(center: notificationCenter)
		let names: [Notification.Name] = [
			.surfaceTintDidChange,
			.accentColorDidChange,
			.badgeColorModeDidChange
		]
		for name in names {
			observerBag.observe(name: name, object: nil, queue: .main) { [weak self] _ in
				MainActor.assumeIsolated {
					self?.syncAppearanceTokens()
				}
			}
		}
	}

	func selectBadgeHarmony(_ harmony: AccentHarmony) {
		badgeColorMode = .harmony
		badgeHarmony = harmony
	}

	private func syncAppearanceTokens() {
		isSyncing = true
		defer { isSyncing = false }

		let defaults = AppDefaults.shared
		if badgeColorMode != defaults.badgeColorMode {
			badgeColorMode = defaults.badgeColorMode
		}
		if badgePillStyle != defaults.badgePillStyle {
			badgePillStyle = defaults.badgePillStyle
		}
		if badgeHarmony != defaults.badgeHarmony {
			badgeHarmony = defaults.badgeHarmony
		}
		if abs(surfaceSeedHue - defaults.surfaceSeedHue) > 0.01 {
			surfaceSeedHue = defaults.surfaceSeedHue
		}
		if abs(surfaceTintStrength - defaults.surfaceTintStrength) > 0.01 {
			surfaceTintStrength = defaults.surfaceTintStrength
		}
	}
}

struct TimelineCustomizerView: View {

	@StateObject private var model = TimelineCustomizerModel()
	@Environment(\.surfacePaletteObserver) private var surfaceObserver
	@Environment(\.colorScheme) private var colorScheme

	private var isDark: Bool {
		colorScheme == .dark
	}

	private var accentTint: Color {
		surfaceObserver?.accentColor ?? .accentColor
	}

	private var resolvedSurface: OKLCHDerivedSurface {
		AppDefaults.shared.resolvedOKLCHSurface(isDark: isDark)
	}

	var body: some View {
		Form {
			Section {
				TimelinePreviewRepresentable(
					numberOfLines: model.numberOfLines,
					tagDisplayMode: model.tagDisplayMode,
					statsVisible: model.statsVisible,
					badgeColorMode: model.badgeColorMode,
					badgePillStyle: model.badgePillStyle,
					badgeHarmony: model.badgeHarmony,
					surfaceSeedHue: model.surfaceSeedHue,
					surfaceTintStrength: model.surfaceTintStrength,
					statusIndicatorMode: model.statusIndicatorMode,
					showLastOpenedIndicator: model.showLastOpenedIndicator
				)
				.listRowInsets(EdgeInsets())
			} header: {
				Text("Preview", comment: "Timeline layout: preview section header")
			}
			.surfacePaletteRowBackground()

			Section {
				Stepper(value: $model.numberOfLines, in: 1...6) {
					LabeledContent(
						NSLocalizedString("Title & Summary Lines", comment: "Timeline layout: number of lines"),
						value: "\(model.numberOfLines)"
					)
				}
			} footer: {
				Text("Maximum combined lines for the work title and summary. Longer titles leave fewer lines for the summary.", comment: "Timeline layout: number of lines footer")
			}
			.surfacePaletteRowBackground()

			Section {
				Picker(NSLocalizedString("Tag Display", comment: "Timeline layout: tag display"), selection: $model.tagDisplayMode) {
					Text(TagDisplayMode.compact.description).tag(TagDisplayMode.compact)
					Text(TagDisplayMode.expanded.description).tag(TagDisplayMode.expanded)
					Text(TagDisplayMode.badges.description).tag(TagDisplayMode.badges)
				}
				.pickerStyle(.segmented)
				.labelsHidden()
			} header: {
				Text("Tag Display", comment: "Timeline layout: tag display section header")
			}
			.surfacePaletteRowBackground()

			if model.tagDisplayMode == .badges {
				badgesSection
			}

			Section {
				Picker(NSLocalizedString("Status Icons", comment: "Timeline layout: status indicators mode"), selection: $model.statusIndicatorMode) {
					ForEach(TimelineStatusIndicatorMode.allCases, id: \.self) { mode in
						Text(mode.description).tag(mode)
					}
				}
				.pickerStyle(.segmented)
				Toggle(NSLocalizedString("Last-Opened Arrow (>)", comment: "Timeline layout: last opened indicator toggle"), isOn: $model.showLastOpenedIndicator)
			} header: {
				Text("Margin Indicators", comment: "Timeline layout: margin indicators section header")
			} footer: {
				Text("Single shows the highest-priority icon (Bookmark, Heart, or Unread). Show All stacks all active icons vertically in the left margin. The arrow marks the work you last opened in each shelf.", comment: "Timeline layout: margin indicators footer")
			}
			.surfacePaletteRowBackground()

			Section {
				Toggle(NSLocalizedString("Show Stats", comment: "Stats visibility toggle"), isOn: $model.statsVisible)
			} footer: {
				Text("Shows word count, completion status, and work tags in the timeline.", comment: "Timeline layout: show stats footer")
			}
			.surfacePaletteRowBackground()
		}
		.surfacePaletteListBackground()
		.navigationTitle(Text("Timeline Layout", comment: "Timeline Layout"))
		.navigationBarTitleDisplayMode(.inline)
	}

	private var badgesSection: some View {
		let surface = resolvedSurface
		return Section {
			Picker(NSLocalizedString("Badge Style", comment: "Timeline layout: badge pill style"), selection: $model.badgePillStyle) {
				ForEach(BadgePillStyle.allCases) { style in
					Text(style.displayName).tag(style)
				}
			}
			.pickerStyle(.segmented)
			.labelsHidden()

			HStack(spacing: 8) {
				ForEach(AccentHarmony.allCases) { harmony in
					let triple = OKLCHColorEngine.computeHarmonyBadgeHexes(
						seedHue: model.surfaceSeedHue,
						harmony: harmony,
						cardHex: surface.card,
						isDark: isDark
					)
					let isSelected = (model.badgeColorMode == .harmony || model.badgeColorMode == .accent)
						&& model.badgeHarmony == harmony
					BadgeHarmonyCard(
						title: harmony.displayName,
						hexes: [triple.rating, triple.fandom, triple.warning],
						pillStyle: model.badgePillStyle,
						isSelected: isSelected,
						accentColor: accentTint
					) {
						Haptics.selection()
						model.selectBadgeHarmony(harmony)
					}
				}
			}
			.padding(.vertical, 4)

			ForEach(BadgeColorPalette.fixedPickerOrder, id: \.self) { palette in
				Button {
					Haptics.selection()
					model.badgeColorMode = palette
				} label: {
					HStack(spacing: 10) {
						Text(palette.description)
							.foregroundStyle(.primary)
						Spacer()
						BadgePaletteSwatchesView(
							palette: palette,
							pillStyle: model.badgePillStyle,
							surface: surface,
							isDark: isDark
						)
						if model.badgeColorMode == palette {
							Image(systemName: "checkmark")
								.font(.body.weight(.semibold))
								.foregroundStyle(accentTint)
						}
					}
				}
			}
		} header: {
			Text("Badges", comment: "Timeline layout: badges section header")
		}
		.surfacePaletteRowBackground()
	}
}

private struct BadgeHarmonyCard: View {
	let title: String
	let hexes: [String]
	let pillStyle: BadgePillStyle
	let isSelected: Bool
	let accentColor: Color
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			VStack(spacing: 6) {
				HStack(spacing: 5) {
					ForEach(Array(hexes.enumerated()), id: \.offset) { _, hex in
						let color = UIColor(cssHex: hex).map(Color.init(uiColor:)) ?? accentColor
						BadgePreviewDot(color: color, pillStyle: pillStyle)
					}
				}
				Text(title)
					.font(.caption.weight(isSelected ? .semibold : .medium))
					.foregroundStyle(.primary)
					.lineLimit(1)
			}
			.frame(maxWidth: .infinity)
			.padding(.vertical, 9)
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

private struct BadgePreviewDot: View {
	let color: Color
	let pillStyle: BadgePillStyle

	var body: some View {
		switch pillStyle {
		case .solid:
			Circle()
				.fill(color)
				.frame(width: 11, height: 11)
		case .translucent:
			Circle()
				.fill(color.opacity(0.24))
				.overlay(Circle().stroke(color, lineWidth: 1.25))
				.frame(width: 11, height: 11)
		case .outline:
			Circle()
				.fill(Color.clear)
				.overlay(Circle().stroke(color, lineWidth: 1.5))
				.frame(width: 11, height: 11)
		}
	}
}

private struct BadgePaletteSwatchesView: View {
	let palette: BadgeColorPalette
	let pillStyle: BadgePillStyle
	let surface: OKLCHDerivedSurface
	let isDark: Bool

	private var swatchColors: [Color] {
		let roles: [OKLCHBadgeRole] = [.rating, .fandom, .warning]
		return roles.map { role in
			let resolved = OKLCHBadgeResolver.resolve(
				role: role,
				palette: palette,
				pillStyle: pillStyle,
				badgeHarmony: .matched,
				seedHue: AppDefaults.shared.surfaceSeedHue,
				surface: surface,
				isDark: isDark
			)
			let hex = (pillStyle == .solid ? resolved.backgroundHex : resolved.textHex) ?? resolved.textHex
			return UIColor(cssHex: hex).map(Color.init(uiColor:)) ?? Color(uiColor: .systemGray3)
		}
	}

	var body: some View {
		HStack(spacing: 5) {
			ForEach(Array(swatchColors.enumerated()), id: \.offset) { _, color in
				BadgePreviewDot(color: color, pillStyle: pillStyle)
			}
		}
	}
}

private struct TimelinePreviewRepresentable: UIViewRepresentable {
	let numberOfLines: Int
	let tagDisplayMode: TagDisplayMode
	let statsVisible: Bool
	let badgeColorMode: BadgeColorPalette
	let badgePillStyle: BadgePillStyle
	let badgeHarmony: AccentHarmony
	let surfaceSeedHue: Double
	let surfaceTintStrength: Double
	let statusIndicatorMode: TimelineStatusIndicatorMode
	let showLastOpenedIndicator: Bool

	func makeUIView(context: Context) -> TimelinePreviewContainerView {
		let containerView = TimelinePreviewContainerView()
		containerView.update(
			numberOfLines: numberOfLines,
			tagDisplayMode: tagDisplayMode,
			statsVisible: statsVisible,
			badgeColorMode: badgeColorMode,
			badgePillStyle: badgePillStyle,
			badgeHarmony: badgeHarmony,
			surfaceSeedHue: surfaceSeedHue,
			surfaceTintStrength: surfaceTintStrength,
			statusIndicatorMode: statusIndicatorMode,
			showLastOpenedIndicator: showLastOpenedIndicator
		)
		return containerView
	}

	func updateUIView(_ containerView: TimelinePreviewContainerView, context: Context) {
		containerView.update(
			numberOfLines: numberOfLines,
			tagDisplayMode: tagDisplayMode,
			statsVisible: statsVisible,
			badgeColorMode: badgeColorMode,
			badgePillStyle: badgePillStyle,
			badgeHarmony: badgeHarmony,
			surfaceSeedHue: surfaceSeedHue,
			surfaceTintStrength: surfaceTintStrength,
			statusIndicatorMode: statusIndicatorMode,
			showLastOpenedIndicator: showLastOpenedIndicator
		)
	}

	func sizeThatFits(_ proposal: ProposedViewSize, uiView containerView: TimelinePreviewContainerView, context: Context) -> CGSize? {
		let width = proposal.width ?? 320
		let height = containerView.preferredHeight(forWidth: width)
		return CGSize(width: width, height: height)
	}
}

final class TimelinePreviewContainerView: UIView {

	private let cell = MainTimelineCell(frame: .zero)
	private var lastNumberOfLines: Int?
	private var lastTagDisplayMode: TagDisplayMode?
	private var lastStatsVisible: Bool?
	private var lastAccentColor: AccentColor?
	private var lastBadgeColorMode: BadgeColorPalette?
	private var lastBadgePillStyle: BadgePillStyle?
	private var lastBadgeHarmony: AccentHarmony?
	private var lastSurfaceSeedHue: Double?
	private var lastSurfaceTintStrength: Double?
	private var lastStatusIndicatorMode: TimelineStatusIndicatorMode?
	private var lastShowLastOpenedIndicator: Bool?

	override init(frame: CGRect) {
		super.init(frame: frame)
		backgroundColor = .clear
		cell.isPreview = true
		addSubview(cell)
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		cell.frame = bounds
		cell.layoutIfNeeded()
	}

	func update(
		numberOfLines: Int,
		tagDisplayMode: TagDisplayMode,
		statsVisible: Bool,
		accentColor: AccentColor = AppDefaults.shared.accentColor,
		badgeColorMode: BadgeColorPalette = AppDefaults.shared.badgeColorMode,
		badgePillStyle: BadgePillStyle = AppDefaults.shared.badgePillStyle,
		badgeHarmony: AccentHarmony = AppDefaults.shared.badgeHarmony,
		surfaceSeedHue: Double = AppDefaults.shared.surfaceSeedHue,
		surfaceTintStrength: Double = AppDefaults.shared.surfaceTintStrength,
		statusIndicatorMode: TimelineStatusIndicatorMode = AppDefaults.shared.timelineStatusIndicatorMode,
		showLastOpenedIndicator: Bool = AppDefaults.shared.timelineShowLastOpenedIndicator
	) {
		guard lastNumberOfLines != numberOfLines
			|| lastTagDisplayMode != tagDisplayMode
			|| lastStatsVisible != statsVisible
			|| lastAccentColor != accentColor
			|| lastBadgeColorMode != badgeColorMode
			|| lastBadgePillStyle != badgePillStyle
			|| lastBadgeHarmony != badgeHarmony
			|| lastSurfaceSeedHue != surfaceSeedHue
			|| lastSurfaceTintStrength != surfaceTintStrength
			|| lastStatusIndicatorMode != statusIndicatorMode
			|| lastShowLastOpenedIndicator != showLastOpenedIndicator else {
			return
		}
		lastNumberOfLines = numberOfLines
		lastTagDisplayMode = tagDisplayMode
		lastStatsVisible = statsVisible
		lastAccentColor = accentColor
		lastBadgeColorMode = badgeColorMode
		lastBadgePillStyle = badgePillStyle
		lastBadgeHarmony = badgeHarmony
		lastSurfaceSeedHue = surfaceSeedHue
		lastSurfaceTintStrength = surfaceTintStrength
		lastStatusIndicatorMode = statusIndicatorMode
		lastShowLastOpenedIndicator = showLastOpenedIndicator

		cell.cellData = MainTimelineCellData(
			article: TimelineCustomizerModel.previewArticle,
			showFeedName: .byline,
			feedName: "The Fellowship of the Ring",
			byline: "J. R. R. Tolkien",
			iconImage: IconImage(Assets.Images.nnwFeedIcon),
			showIcon: false,
			numberOfLines: numberOfLines,
			iconSize: AppDefaults.shared.timelineIconSize,
			tagDisplayMode: tagDisplayMode,
			isLastOpened: true,
			indicatorMode: statusIndicatorMode,
			showLastOpenedIndicator: showLastOpenedIndicator
		)
		cell.updateConfiguration(using: UICellConfigurationState(traitCollection: traitCollection))
		cell.setNeedsLayout()
		cell.layoutIfNeeded()
		setNeedsLayout()
		invalidateIntrinsicContentSize()
	}

	func preferredHeight(forWidth width: CGFloat) -> CGFloat {
		let targetWidth = max(width, 1)
		let attributes = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: 0, section: 0))
		attributes.frame = CGRect(x: 0, y: 0, width: targetWidth, height: 1000)
		return max(cell.preferredLayoutAttributesFitting(attributes).frame.height, 44)
	}
}
