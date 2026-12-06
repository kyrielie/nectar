//
//  CustomIconRenderer.swift
//  Nectar
//

import UIKit
import Account
import AO3Kit
import RSCore
import Images

enum CustomIconRenderer {

	@MainActor static func iconImage(for customIcon: CustomIcon) -> IconImage? {
		switch customIcon {
		case .symbol(let name, let colorHex):
			let config = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
			guard let base = UIImage(systemName: name, withConfiguration: config) else {
				return nil
			}
			let tintColor = colorHex.flatMap { UIColor(hexString: $0) } ?? Assets.Colors.primaryAccent
			let tinted = base.withTintColor(tintColor, renderingMode: .alwaysOriginal)
			return IconImage(tinted, isSymbol: true, isBackgroundSuppressed: true, preferredColor: tintColor)

		case .emoji(let string):
			let size = CGSize(width: 48, height: 48)
			let renderer = UIGraphicsImageRenderer(size: size)
			let image = renderer.image { _ in
				let font = UIFont.systemFont(ofSize: 36)
				let attributes: [NSAttributedString.Key: Any] = [.font: font]
				let textSize = string.size(withAttributes: attributes)
				let rect = CGRect(
					x: (size.width - textSize.width) / 2,
					y: (size.height - textSize.height) / 2,
					width: textSize.width,
					height: textSize.height
				)
				string.draw(in: rect, withAttributes: attributes)
			}
			return IconImage(image, isBackgroundSuppressed: true)

		case .ao3Mark:
			return Feed.archiveOfOurOwnIcon
		}
	}

	@MainActor static func defaultAutoIcon(for feed: Feed) -> IconImage? {
		if feed.isManualImportShelf {
			return iconImage(for: .symbol(name: "link", colorHex: nil))
		}
		guard let url = URL(string: feed.url), let kind = AO3Link.listingKind(for: url) else {
			return nil
		}
		switch kind {
		case .tag:
			return iconImage(for: .symbol(name: "tag", colorHex: nil))
		case .search:
			return iconImage(for: .symbol(name: "magnifyingglass", colorHex: nil))
		case .author:
			return iconImage(for: .symbol(name: "person", colorHex: nil))
		case .bookmarks:
			return iconImage(for: .symbol(name: "bookmark", colorHex: nil))
		case .markedForLater:
			return iconImage(for: .symbol(name: "clock", colorHex: nil))
		case .subscriptions:
			return iconImage(for: .symbol(name: "bell", colorHex: nil))
		case .series:
			return iconImage(for: .symbol(name: "books.vertical", colorHex: nil))
		case .collection:
			return iconImage(for: .symbol(name: "tray.full", colorHex: nil))
		case .nativeFeed:
			return Feed.archiveOfOurOwnIcon
		}
	}
}

private extension UIColor {

	convenience init?(hexString: String) {
		var hex = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
		if hex.hasPrefix("#") {
			hex.removeFirst()
		}
		guard hex.count == 6, let value = UInt64(hex, radix: 16) else {
			return nil
		}
		let r = CGFloat((value & 0xFF0000) >> 16) / 255.0
		let g = CGFloat((value & 0x00FF00) >> 8) / 255.0
		let b = CGFloat(value & 0x0000FF) / 255.0
		self.init(red: r, green: g, blue: b, alpha: 1.0)
	}
}
