//
//  TimelineCustomizerView.swift
//  NetNewsWire-iOS
//
//  SwiftUI replacement for `TimelineCustomizerCollectionViewController`:
//  Stepper for Number of Lines, segmented Picker for Tag Display, Toggle for
//  Show Stats, and live `MainTimelineCell` preview.
//

import SwiftUI
import UIKit
import Articles
import AppChrome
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
			guard oldValue != badgeColorMode else { return }
			AppDefaults.shared.badgeColorMode = badgeColorMode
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

	init() {
		self.numberOfLines = AppDefaults.shared.timelineNumberOfLines
		self.tagDisplayMode = AppDefaults.shared.timelineTagDisplayMode
		self.statsVisible = AppDefaults.shared.statsVisible
		self.badgeColorMode = AppDefaults.shared.badgeColorMode
		self.statusIndicatorMode = AppDefaults.shared.timelineStatusIndicatorMode
		self.showLastOpenedIndicator = AppDefaults.shared.timelineShowLastOpenedIndicator
	}
}

struct TimelineCustomizerView: View {

	@StateObject private var model = TimelineCustomizerModel()

	var body: some View {

		Form {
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

			Section {
				ForEach(BadgeColorPalette.allCases, id: \.self) { palette in
					Button {
						model.badgeColorMode = palette
					} label: {
						HStack(spacing: 10) {
							Text(palette.description)
								.foregroundStyle(.primary)
							Spacer()
							BadgePaletteSwatchesView(palette: palette)
							if model.badgeColorMode == palette {
								Image(systemName: "checkmark")
									.font(.body.weight(.semibold))
									.foregroundStyle(Color.accentColor)
							}
						}
					}
				}
			} header: {
				Text("Badge Colors", comment: "Badge color palette section header")
			} footer: {
				Text("Applies to timeline pills when Tag Display is set to Badges and to Nectar Solid widget pills.", comment: "Badge color palette footer")
			}
			.surfacePaletteRowBackground()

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

			Section {
				TimelinePreviewRepresentable(
					numberOfLines: model.numberOfLines,
					tagDisplayMode: model.tagDisplayMode,
					statsVisible: model.statsVisible,
					badgeColorMode: model.badgeColorMode,
					statusIndicatorMode: model.statusIndicatorMode,
					showLastOpenedIndicator: model.showLastOpenedIndicator
				)
				.listRowInsets(EdgeInsets())
			} header: {
				Text("Preview", comment: "Timeline layout: preview section header")
			}
			.surfacePaletteRowBackground()
		}
		.surfacePaletteListBackground()
		.navigationTitle(Text("Timeline Layout", comment: "Timeline Layout"))
		.navigationBarTitleDisplayMode(.inline)
	}
}

private struct BadgePaletteSwatchesView: View {
	let palette: BadgeColorPalette

	private var swatchColors: [Color] {
		switch palette {
		case .monochrome:
			return [Color(uiColor: .systemGray3), Color(uiColor: .systemGray4)]
		case .default:
			return [Color(uiColor: UIColor(cssHex: "#9ccfd8") ?? .systemTeal), Color(uiColor: UIColor(cssHex: "#3e8fb0") ?? .systemBlue), Color(uiColor: UIColor(cssHex: "#eb6f92") ?? .systemPink)]
		case .semantic, .transparent:
			return [Color(uiColor: UIColor(cssHex: "#6fa971") ?? .systemGreen), Color(uiColor: UIColor(cssHex: "#d9a941") ?? .systemYellow), Color(uiColor: UIColor(cssHex: "#c0483f") ?? .systemRed)]
		case .accent:
			let base = AppDefaults.shared.accentColor.primaryHex.flatMap { UIColor(cssHex: $0) } ?? .systemBlue
			let sec = AppDefaults.shared.accentColor.secondaryHex.flatMap { UIColor(cssHex: $0) } ?? .systemTeal
			return [Color(uiColor: base), Color(uiColor: sec)]
		}
	}

	var body: some View {
		HStack(spacing: 4) {
			ForEach(Array(swatchColors.enumerated()), id: \.offset) { _, color in
				Circle()
					.fill(palette == .transparent ? Color.clear : color)
					.overlay(Circle().stroke(color, lineWidth: palette == .transparent ? 1.5 : 0.5))
					.frame(width: 10, height: 10)
			}
		}
	}
}

private struct TimelinePreviewRepresentable: UIViewRepresentable {
	let numberOfLines: Int
	let tagDisplayMode: TagDisplayMode
	let statsVisible: Bool
	let badgeColorMode: BadgeColorPalette
	let statusIndicatorMode: TimelineStatusIndicatorMode
	let showLastOpenedIndicator: Bool

	func makeUIView(context: Context) -> TimelinePreviewContainerView {
		let containerView = TimelinePreviewContainerView()
		containerView.update(
			numberOfLines: numberOfLines,
			tagDisplayMode: tagDisplayMode,
			statsVisible: statsVisible,
			badgeColorMode: badgeColorMode,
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
		statusIndicatorMode: TimelineStatusIndicatorMode = AppDefaults.shared.timelineStatusIndicatorMode,
		showLastOpenedIndicator: Bool = AppDefaults.shared.timelineShowLastOpenedIndicator
	) {
		guard lastNumberOfLines != numberOfLines
			|| lastTagDisplayMode != tagDisplayMode
			|| lastStatsVisible != statsVisible
			|| lastAccentColor != accentColor
			|| lastBadgeColorMode != badgeColorMode
			|| lastStatusIndicatorMode != statusIndicatorMode
			|| lastShowLastOpenedIndicator != showLastOpenedIndicator else {
			return
		}
		lastNumberOfLines = numberOfLines
		lastTagDisplayMode = tagDisplayMode
		lastStatsVisible = statsVisible
		lastAccentColor = accentColor
		lastBadgeColorMode = badgeColorMode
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
