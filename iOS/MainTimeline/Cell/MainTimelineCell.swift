//
//  MainTimelineCell.swift
//  NetNewsWire-iOS
//
//  Created by Brent Simmons on 6/22/26.
//

import UIKit
import RSCore
import Images
import AppChrome
import HexColor

///  Manual-layout timeline cell modeled on the Mac timeline
///  and the pre-7.0 iOS table view cell.
final class MainTimelineCell: UICollectionViewCell {

	static let reuseIdentifier = "MainTimelineCell"

	var isPreview = false

	private let titleView = MainTimelineCell.multiLineLabel()
	private let summaryView = MainTimelineCell.multiLineLabel()
	// Pools rather than a single label: the number of metadata lines/badges
	// varies with TagDisplayMode (and, for badges, with how many fandom/
	// rating/warning values an article has), so these grow to the largest
	// count seen and hide any views beyond the current count -- see
	// ensureLabelCount.
	private var metadataLineViews: [UILabel] = []
	private var metadataBadgeViews: [UILabel] = []
	private let dateView = MainTimelineCell.singleLineLabel()
	private let feedNameView = MainTimelineCell.singleLineLabel()
	private lazy var iconView = IconView()
	private var indicatorImageViews: [UIImageView] = []
	private let topSeparator = UIView()
	private let progressTrackView = UIView()
	private let progressFillView = UIView()

	var cellData: MainTimelineCellData! {
		didSet {
			updateSubviews()
		}
	}

	override init(frame: CGRect) {
		super.init(frame: frame)
		commonInit()
	}

	required init?(coder: NSCoder) {
		super.init(coder: coder)
		commonInit()
	}

	override func prepareForReuse() {
		super.prepareForReuse()
		for view in indicatorImageViews {
			view.isHidden = true
		}
	}

	override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
		let layout = updatedLayout(width: layoutAttributes.frame.width)
		layoutAttributes.frame.size.height = layout.height
		return layoutAttributes
	}

	override func layoutSubviews() {
		super.layoutSubviews()

		let layout = updatedLayout(width: contentView.bounds.width)

		setFrame(for: titleView, rect: layout.titleRect)
		setFrame(for: progressTrackView, rect: layout.progressRect)
		setFrame(for: summaryView, rect: layout.summaryRect)

		for (index, rect) in layout.metadataLineRects.enumerated() where index < metadataLineViews.count {
			setFrame(for: metadataLineViews[index], rect: rect)
		}
		for (index, rect) in layout.metadataBadgeRects.enumerated() where index < metadataBadgeViews.count {
			let badgeView = metadataBadgeViews[index]
			setFrame(for: badgeView, rect: rect)
			badgeView.layer.cornerRadius = rect.height / 2
		}

		feedNameView.setFrameIfNotEqual(layout.feedNameRect)
		dateView.setFrameIfNotEqual(layout.dateRect)
		iconView.setFrameIfNotEqual(layout.iconImageRect)
		for (index, rect) in layout.indicatorRects.enumerated() where index < indicatorImageViews.count {
			indicatorImageViews[index].setFrameIfNotEqual(rect)
		}
		topSeparator.frame = CGRect(x: layout.separatorRect.minX, y: 0, width: layout.separatorRect.width, height: 1.0 / traitCollection.displayScale)
		layoutProgressFill()
	}

	override func updateConfiguration(using state: UICellConfigurationState) {
		super.updateConfiguration(using: state)

		var backgroundConfig: UIBackgroundConfiguration
		if #available(iOS 18, *) {
			backgroundConfig = UIBackgroundConfiguration.listCell().updated(for: state)
		} else {
			backgroundConfig = UIBackgroundConfiguration.listGroupedCell().updated(for: state)
		}
		if state.traitCollection.horizontalSizeClass == .compact {
			// Full-bleed rectangle selection in compact width; iPad (regular width) keeps the
			// rounded, inset selection below.
			backgroundConfig.cornerRadius = 0
			backgroundConfig.backgroundInsets = .zero
			backgroundConfig.edgesAddingLayoutMarginsToBackgroundInsets = []
		} else if #available(iOS 26, *) {
			backgroundConfig.cornerRadius = 20
			backgroundConfig.edgesAddingLayoutMarginsToBackgroundInsets = [.leading, .trailing]
			if UIDevice.current.userInterfaceIdiom == .pad {
				backgroundConfig.backgroundInsets = NSDirectionalEdgeInsets(top: 0, leading: -8, bottom: 0, trailing: -8)
			} else if isPreview {
				backgroundConfig.backgroundInsets = NSDirectionalEdgeInsets(top: 0, leading: -16, bottom: 0, trailing: -16)
			} else {
				backgroundConfig.backgroundInsets = NSDirectionalEdgeInsets(top: 0, leading: -12, bottom: 0, trailing: -12)
			}
		} else {
			backgroundConfig.cornerRadius = 0
		}

		// Resting-state cards are transparent, showing the collection view's
		// own listBackground straight through -- same token that's already
		// visible behind the transparent scroll-edge nav bar at the top of
		// the timeline, so the card and the surrounding chrome read as one
		// continuous surface instead of two different tones under a strongly-
		// tinted palette (Berry, Slate). (Previously this was an opaque
		// settingsCellBackground fill, matching MainFeedCollectionViewCell's
		// rows -- reverted per request; feed rows still use the opaque fill,
		// this is a deliberate difference between the two screens now.)
		// Swiped/selected states keep a tinted variant of settingsCellBackground
		// (Assets.Colors.pressedCellBackground) rather than a plain,
		// palette-blind system fill, so pressing a card under a
		// strongly-tinted palette doesn't flash back to plain system gray --
		// that part is unaffected by the revert above.
		if state.isSwiped || state.isSelected {
			backgroundConfig.backgroundColor = Assets.Colors.pressedCellBackground(for: traitCollection)
		} else {
			backgroundConfig.backgroundColor = .clear
		}

		let isActive = state.isSwiped || state.isSelected

		// The Settings live-preview cell (TimelineCustomizerCollectionViewController)
		// is the one legitimate exception: it sits directly on a
		// settingsBackground container with no listBackground layer beneath
		// it, so it still needs its own opaque fill to read as a card at all.
		if isPreview {
			backgroundConfig.backgroundColor = Assets.Colors.settingsCellBackground(for: traitCollection)
		}
		backgroundConfiguration = backgroundConfig

		topSeparator.alpha = (isActive || isPreview) ? 0.0 : 1.0

		updateColors()
		updateIndicatorView()
	}

	func setIconImage(_ image: IconImage) {
		iconView.iconImage = image
	}
}

// MARK: - Private

private extension MainTimelineCell {

	static func singleLineLabel() -> UILabel {
		let label = NonIntrinsicLabel()
		label.lineBreakMode = .byTruncatingTail
		label.allowsDefaultTighteningForTruncation = false
		label.adjustsFontForContentSizeCategory = true
		return label
	}

	static func multiLineLabel() -> UILabel {
		let label = NonIntrinsicLabel()
		label.numberOfLines = 0
		label.lineBreakMode = .byTruncatingTail
		label.allowsDefaultTighteningForTruncation = false
		label.adjustsFontForContentSizeCategory = true
		return label
	}

	// A pill-styled label for .badges mode: centered text over a rounded,
	// tinted background. The rect from rectsForMetadataBadges already bakes
	// in horizontal/vertical padding around the text, so centering the text
	// within that (wider) frame reads as padding without a separate
	// container view. cornerRadius is set per-rect in layoutSubviews, since
	// it depends on the rect's (dynamic-type-dependent) height.
	static func badgeLabel() -> UILabel {
		let label = NonIntrinsicLabel()
		label.font = MainTimelineDefaultCellLayout.badgeFont
		label.textAlignment = .center
		label.lineBreakMode = .byTruncatingTail
		label.allowsDefaultTighteningForTruncation = false
		label.adjustsFontForContentSizeCategory = true
		label.backgroundColor = .tertiarySystemFill
		label.clipsToBounds = true
		return label
	}

	func commonInit() {
		isAccessibilityElement = true
		topSeparator.backgroundColor = .separator.withAlphaComponent(0.1)
		for view in [titleView, summaryView, dateView, feedNameView, iconView, topSeparator] {
			contentView.addSubview(view)
			view.isAccessibilityElement = false
		}

		progressTrackView.backgroundColor = .tertiarySystemFill
		progressTrackView.layer.cornerRadius = MainTimelineDefaultCellLayout.progressBarHeight / 2
		progressTrackView.clipsToBounds = true
		progressTrackView.isAccessibilityElement = false
		contentView.addSubview(progressTrackView)
		progressTrackView.addSubview(progressFillView)
		progressFillView.backgroundColor = Assets.Colors.secondaryAccent
		progressFillView.layer.cornerRadius = MainTimelineDefaultCellLayout.progressBarHeight / 2
	}

	/// Grows `views` to `count` (adding new views made by `makeView`, inserted
	/// into the content view) and hides -- without removing, so they're ready
	/// to reuse if the count grows again -- any existing views beyond `count`.
	func ensureViewCount(_ count: Int, in views: inout [UILabel], makeView: () -> UILabel) {
		while views.count < count {
			let view = makeView()
			view.isAccessibilityElement = false
			contentView.addSubview(view)
			views.append(view)
		}
		if views.count > count {
			for index in count..<views.count {
				views[index].isHidden = true
			}
		}
	}

	func updatedLayout(width: CGFloat) -> MainTimelineCellLayout {
		guard cellData != nil else {
			return MainTimelineDefaultCellLayout(width: width, insets: .zero, cellData: MainTimelineCellData())
		}
		if traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
			return MainTimelineAccessibilityCellLayout(width: width, insets: .zero, cellData: cellData)
		}
		return MainTimelineDefaultCellLayout(width: width, insets: .zero, cellData: cellData)
	}

	func setFrame(for view: UIView, rect: CGRect) {
		if Int(floor(rect.height)) == 0 || Int(floor(rect.width)) == 0 {
			view.isHidden = true
		} else {
			view.isHidden = false
			view.setFrameIfNotEqual(rect)
		}
	}

	/// The track (progressTrackView) is a plain UIView, not a UILabel, so it's framed
	/// directly rather than through setFrame(for:rect:) -- same hidden-when-zero rule,
	/// applied by hand since there's no label to hide.
	func layoutProgressFill() {
		guard !progressTrackView.isHidden, cellData != nil else {
			progressFillView.frame = .zero
			return
		}
		let progress = min(max(cellData.readingProgress ?? 0, 0), 1)
		let trackBounds = progressTrackView.bounds
		progressFillView.frame = CGRect(x: 0, y: 0, width: trackBounds.width * CGFloat(progress), height: trackBounds.height)
	}

	func updateSubviews() {
		titleView.font = MainTimelineDefaultCellLayout.titleFont
		titleView.attributedText = cellData.attributedTitle.applyingBaseFont(MainTimelineDefaultCellLayout.titleFont)

		summaryView.font = MainTimelineDefaultCellLayout.summaryFont
		if let attributedSummary = cellData.attributedSummary {
			summaryView.attributedText = attributedSummary
		} else {
			summaryView.text = cellData.summary
		}

		updateMetadataLines()
		updateMetadataBadges()

		dateView.font = MainTimelineDefaultCellLayout.dateFont
		dateView.text = cellData.dateString

		switch cellData.showFeedName {
		case .feed:
			feedNameView.font = MainTimelineDefaultCellLayout.feedNameFont
			feedNameView.text = cellData.feedName
			feedNameView.isHidden = false
		case .byline:
			feedNameView.font = MainTimelineDefaultCellLayout.feedNameFont
			feedNameView.text = cellData.byline
			feedNameView.isHidden = false
		case .none:
			feedNameView.isHidden = true
		}

		if cellData.showIcon, let iconImage = cellData.iconImage {
			iconView.iconImage = iconImage
			iconView.isHidden = false
		} else {
			iconView.iconImage = nil
			iconView.isHidden = true
		}

		updateColors()
		updateIndicatorView()
		updateAccessibilityLabel()
		setNeedsLayout()
	}

	func updateMetadataLines() {
		let lines = cellData.metadataLines
		ensureViewCount(lines.count, in: &metadataLineViews, makeView: MainTimelineCell.singleLineLabel)
		for (index, line) in lines.enumerated() {
			let label = metadataLineViews[index]
			label.font = MainTimelineDefaultCellLayout.metadataFont
			label.textColor = .secondaryLabel
			label.text = line
		}
	}

	func updateMetadataBadges() {
		guard let cellData else { return }
		let badges = cellData.metadataBadges
		ensureViewCount(badges.count, in: &metadataBadgeViews, makeView: MainTimelineCell.badgeLabel)
		let defaults = AppDefaults.shared
		let palette = defaults.badgeColorMode
		let pillStyle = defaults.badgePillStyle
		let useOKLCHResolver = palette == .harmony || palette == .editorial || palette == .accent || pillStyle != .solid
		let isDark = traitCollection.userInterfaceStyle == .dark
		let surface = useOKLCHResolver ? defaults.resolvedOKLCHSurface(isDark: isDark) : nil

		for (index, badge) in badges.enumerated() {
			let label = metadataBadgeViews[index]
			if let surface, let category = badge.category {
				let role: OKLCHBadgeRole = switch category {
				case .rating: .rating
				case .warning: .warning
				case .category: .category
				case .fandom: .fandom
				}
				let resolved = OKLCHBadgeResolver.resolve(
					role: role,
					palette: palette,
					pillStyle: pillStyle,
					badgeHarmony: defaults.badgeHarmony,
					seedHue: defaults.surfaceSeedHue,
					surface: surface,
					isDark: isDark
				)
				label.backgroundColor = resolved.backgroundHex.flatMap {
					UIColor(cssHex: $0)?.withAlphaComponent(resolved.backgroundAlpha)
				} ?? .clear
				label.textColor = UIColor(cssHex: resolved.textHex) ?? .label
				if let borderHex = resolved.borderHex, resolved.borderAlpha > 0, let borderColor = UIColor(cssHex: borderHex) {
					label.layer.borderWidth = 1.0
					label.layer.borderColor = borderColor.withAlphaComponent(resolved.borderAlpha).cgColor
				} else {
					label.layer.borderWidth = 0
					label.layer.borderColor = nil
				}
			} else {
				let colors = BadgeColorTable.colors(for: badge.text, category: badge.category, palette: palette)
				label.backgroundColor = colors.background
				label.textColor = colors.text
				label.layer.borderWidth = 0
				label.layer.borderColor = nil
			}
			label.text = badge.text
		}
	}

	func updateColors() {
		titleView.textColor = .label
		if cellData.attributedSummary == nil {
			summaryView.textColor = cellData.title.isEmpty ? .label : .secondaryLabel
		}
		for label in metadataLineViews {
			label.textColor = .secondaryLabel
		}
		dateView.textColor = .secondaryLabel
		feedNameView.textColor = .secondaryLabel
		// Only set once in commonInit() otherwise -- accent color can change
		// live via Settings, and this cell instance may be reused (not
		// reconstructed) across that change, so it needs to be re-applied on
		// every cellData set the same way the other colors on this method are.
		progressFillView.backgroundColor = Assets.Colors.secondaryAccent
		if cellData != nil {
			updateMetadataBadges()
		}
	}

	func ensureIndicatorViewCount(_ count: Int) {
		while indicatorImageViews.count < count {
			let imageView = UIImageView()
			imageView.contentMode = .scaleAspectFit
			imageView.isAccessibilityElement = false
			contentView.addSubview(imageView)
			indicatorImageViews.append(imageView)
		}
		for index in count..<indicatorImageViews.count {
			indicatorImageViews[index].isHidden = true
		}
	}

	func updateIndicatorView() {
		guard let cellData else {
			for view in indicatorImageViews {
				view.isHidden = true
			}
			return
		}
		let indicators = cellData.activeIndicators
		ensureIndicatorViewCount(indicators.count)
		for (index, kind) in indicators.enumerated() {
			let imageView = indicatorImageViews[index]
			switch kind {
			case .lastOpened:
				let config = UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)
				imageView.image = UIImage(systemName: "chevron.right", withConfiguration: config)?.withRenderingMode(.alwaysTemplate)
				imageView.tintColor = Assets.Colors.primaryAccent
			case .starred:
				let icon = Assets.Images.starredFeed
				imageView.image = icon.image.withRenderingMode(.alwaysTemplate)
				imageView.tintColor = icon.preferredColor ?? Assets.Colors.star
			case .loved:
				let icon = Assets.Images.lovedFeed
				imageView.image = icon.image.withRenderingMode(.alwaysTemplate)
				imageView.tintColor = icon.preferredColor ?? RSColor.systemRed
			case .unread:
				let icon = Assets.Images.unreadCellIndicator
				imageView.image = icon.image.withRenderingMode(.alwaysTemplate)
				imageView.tintColor = icon.preferredColor ?? Assets.Colors.secondaryAccent
			}
			imageView.isHidden = false
		}
	}

	func updateAccessibilityLabel() {
		let lastOpenedStatus = cellData.isLastOpened ? "\(NSLocalizedString("Last opened", comment: "Last opened")), " : ""
		let starredStatus = cellData.starred ? "\(NSLocalizedString("Read Later", comment: "Read Later")), " : ""
		let lovedStatus = cellData.loved ? "\(NSLocalizedString("Loved", comment: "Loved")), " : ""
		let unreadStatus = cellData.read ? "" : "\(NSLocalizedString("Unread", comment: "Unread")), "
		accessibilityLabel = lastOpenedStatus + starredStatus + lovedStatus + unreadStatus + "\(cellData.feedName), \(cellData.title), \(cellData.summary), \(cellData.dateString)"
	}
}
