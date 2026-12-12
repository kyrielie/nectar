//
//  MainFeedCollectionViewFolderCell.swift
//  NetNewsWire-iOS
//
//  Created by Stuart Breckenridge on 14/07/2025.
//  Copyright © 2025 Ranchero Software. All rights reserved.
//

import UIKit
import Images

@MainActor protocol MainFeedCollectionViewFolderCellDelegate: AnyObject {
	func mainFeedCollectionFolderViewCellDisclosureDidToggle(_ sender: MainFeedCollectionViewFolderCell, expanding: Bool)
}

class MainFeedCollectionViewFolderCell: UICollectionViewCell {
	@IBOutlet var folderTitle: UILabel!
	@IBOutlet var faviconView: IconView!
	@IBOutlet var unreadCountLabel: UILabel!
	@IBOutlet var disclosureButton: UIButton!

	weak var delegate: MainFeedCollectionViewFolderCellDelegate?

	private var faviconLeadingConstraint: NSLayoutConstraint?

	/// A folder's indentation level is its own nesting depth: 0 for a
	/// top-level folder, 1 for a folder nested inside another folder,
	/// and so on up to the app's depth-3 folder-nesting cap. Mirrors
	/// MainFeedCollectionViewCell's own indentationLevel/formula.
	///
	/// On the storyboard, no leading constraint is set.
	var indentationLevel: Int = 0 {
		didSet {
			faviconLeadingConstraint?.constant = CGFloat(16 + 16 * max(indentationLevel, 0))
		}
	}

	private var _unreadCount: Int = 0
	var unreadCount: Int {
		get {
			return _unreadCount
		}
		set {
			_unreadCount = newValue
			if newValue == 0 {
				unreadCountLabel.isHidden = true
			} else {
				unreadCountLabel.isHidden = false
				updateUnreadCountVisibility()
			}
			unreadCountLabel.text = newValue.formatted()
		}
	}

	var iconImage: IconImage? {
		didSet {
			faviconView.iconImage = iconImage
			faviconView.tintColor = iconImage?.preferredColor ?? Assets.Colors.secondaryAccent
		}
	}

	// Mutate via setDisclosure(isExpanded:animated:) -- configure-time calls
	// (e.g. cell dequeue during a diffable snapshot apply) need to skip
	// animation, which a plain didSet can't distinguish from a user tap.
	private(set) var disclosureExpanded = true

	func setDisclosure(isExpanded: Bool, animated: Bool) {
		disclosureExpanded = isExpanded
		updateExpandedState(animate: animated)
		updateUnreadCountVisibility(animated: animated)
	}

	override func awakeFromNib() {
		MainActor.assumeIsolated {
			super.awakeFromNib()
			isAccessibilityElement = true
			folderTitle.isAccessibilityElement = false
			unreadCountLabel.isAccessibilityElement = false
			faviconView.isAccessibilityElement = false
			disclosureButton.isAccessibilityElement = false
			disclosureButton.addInteraction(UIPointerInteraction())
			faviconLeadingConstraint = faviconView.leadingAnchor.constraint(equalTo: contentView.safeAreaLayoutGuide.leadingAnchor)
			faviconLeadingConstraint?.isActive = true
		}
	}

	func updateExpandedState(animate: Bool) {
		let angle: CGFloat = disclosureExpanded ? 0 : -.pi / 2
		let transform = CGAffineTransform(rotationAngle: angle)
		let animations = {
			self.disclosureButton.transform = transform
		}
		if animate {
			UIView.animate(withDuration: 0.3, animations: animations)
		} else {
			animations()
		}
	}

	func updateUnreadCountVisibility(animated: Bool = true) {
		let alpha: CGFloat = (!disclosureExpanded && unreadCount > 0) ? 1 : 0
		if animated {
			UIView.animate(withDuration: 0.5, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0, options: []) {
				self.unreadCountLabel.alpha = alpha
			}
		} else {
			unreadCountLabel.alpha = alpha
		}
	}

	@IBAction
	func toggleDisclosure() {
		setDisclosure(isExpanded: !disclosureExpanded, animated: true)
		delegate?.mainFeedCollectionFolderViewCellDisclosureDidToggle(self, expanding: disclosureExpanded)
	}

	override var accessibilityLabel: String? {
		get {
			let name = folderTitle.text ?? ""
			if unreadCount > 0 {
				let unreadLabel = NSLocalizedString("unread", comment: "Unread label for accessibility")
				return "\(name) \(unreadCount) \(unreadLabel) \(expandedStateMessage)"
			} else {
				return "\(name) \(expandedStateMessage)"
			}
		}
		set {}
	}

	private var expandedStateMessage: String {
		if disclosureExpanded {
			return NSLocalizedString("Expanded", comment: "Expanded")
		}
		return NSLocalizedString("Collapsed", comment: "Collapsed")
	}

	override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
		get {
			let name: String
			if disclosureExpanded {
				name = NSLocalizedString("Collapse", comment: "Collapse")
			} else {
				name = NSLocalizedString("Expand", comment: "Expand")
			}
			let toggleAction = UIAccessibilityCustomAction(name: name) { [weak self] _ in
				self?.toggleDisclosure()
				return true
			}
			return [toggleAction]
		}
		set {}
	}

	override func updateConfiguration(using state: UICellConfigurationState) {
		var backgroundConfig: UIBackgroundConfiguration
		if #available(iOS 18, *) {
			backgroundConfig = UIBackgroundConfiguration.listCell().updated(for: state)
		} else if traitCollection.userInterfaceIdiom == .pad {
			backgroundConfig = UIBackgroundConfiguration.listSidebarCell().updated(for: state)
		} else {
			backgroundConfig = UIBackgroundConfiguration.listGroupedCell().updated(for: state)
		}

		switch (state.isHighlighted || state.isSelected || state.isFocused, traitCollection.userInterfaceIdiom) {
		case (true, .pad):
			// Palette-aware pressed fill -- see MainFeedCollectionViewCell's
			// matching case.
			backgroundConfig.backgroundColor = Assets.Colors.pressedCellBackground(for: traitCollection)
			folderTitle.textColor = Assets.Colors.primaryAccent
			folderTitle.font = UIFont.systemFont(ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize, weight: .semibold)
			unreadCountLabel.textColor = Assets.Colors.primaryAccent
			unreadCountLabel.font = UIFont.systemFont(ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize, weight: .semibold)
		case (false, .pad):
			// See MainFeedCollectionViewCell's matching (false, .pad) case --
			// backgroundConfig.backgroundColor must stay untouched (nil) so
			// the sidebar's intentionally-.clear glass background isn't
			// painted over with an opaque listBackground square.
			folderTitle.textColor = .label
			faviconView.tintColor = iconImage?.preferredColor ?? Assets.Colors.secondaryAccent
			folderTitle.font = UIFont.preferredFont(forTextStyle: .body)
			unreadCountLabel.textColor = .secondaryLabel
			unreadCountLabel.font = UIFont.preferredFont(forTextStyle: .body)
		default:
			// See MainFeedCollectionViewCell's matching fix -- same
			// SurfacePalette settingsCellBackground wiring, same reason (a
			// row should read as lighter than the list's own background,
			// matching MainTimelineCell's card contrast, not match it exactly).
			// Phone/insetGrouped only -- see (false, .pad) above.
			backgroundConfig.backgroundColor = Assets.Colors.settingsCellBackground(for: traitCollection)
			folderTitle.textColor = .label
			faviconView.tintColor = iconImage?.preferredColor ?? Assets.Colors.secondaryAccent
			folderTitle.font = UIFont.preferredFont(forTextStyle: .body)
			unreadCountLabel.textColor = .secondaryLabel
			unreadCountLabel.font = UIFont.preferredFont(forTextStyle: .body)
		}

		if state.cellDropState == .targeted {
			backgroundConfig.backgroundColor = .tertiarySystemFill
		}

		self.backgroundConfiguration = backgroundConfig
	}
}
