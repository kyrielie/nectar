//
//  GuideAnchorRegistry.swift
//  NetNewsWire-iOS
//
//  Lightweight registry mapping semantic Guide spotlight targets to live
//  UIView / UIBarButtonItem / dynamic frame providers in window coordinates.
//

import UIKit

enum GuideAnchorID: String, CaseIterable, Hashable, Sendable {
	case smartShelves
	case addButton
	case timelineFilter
	case firstTimelineRow
	case readerThemeButton
	case readerBody
	case readerTocButton
}

@MainActor final class GuideAnchorRegistry {

	static let shared = GuideAnchorRegistry()

	private enum Entry {
		case view(WeakBox<UIView>)
		case barButtonItem(WeakBox<UIBarButtonItem>)
		case frameProvider(@MainActor (UIView) -> CGRect?)
	}

	private final class WeakBox<T: AnyObject> {
		weak var value: T?
		init(_ value: T) { self.value = value }
	}

	private var entries: [GuideAnchorID: Entry] = [:]

	private init() {}

	func register(_ id: GuideAnchorID, view: UIView?) {
		guard let view else {
			entries.removeValue(forKey: id)
			return
		}
		entries[id] = .view(WeakBox(view))
	}

	func register(_ id: GuideAnchorID, barButtonItem: UIBarButtonItem?) {
		guard let barButtonItem else {
			entries.removeValue(forKey: id)
			return
		}
		entries[id] = .barButtonItem(WeakBox(barButtonItem))
	}

	func register(_ id: GuideAnchorID, frameProvider: @escaping @MainActor (UIView) -> CGRect?) {
		entries[id] = .frameProvider(frameProvider)
	}

	func unregister(_ id: GuideAnchorID) {
		entries.removeValue(forKey: id)
	}

	/// Resolves the current live frame of `id` converted into `targetView`'s coordinate space.
	func rect(for id: GuideAnchorID, in targetView: UIView) -> CGRect? {
		guard let entry = entries[id] else { return nil }
		let rawRect: CGRect?
		switch entry {
		case .view(let box):
			guard let view = box.value, view.window != nil, !view.isHidden, view.alpha > 0.01 else {
				return nil
			}
			rawRect = view.convert(view.bounds, to: targetView)
		case .barButtonItem(let box):
			guard let item = box.value,
			      let itemView = (item.customView ?? (item.value(forKey: "view") as? UIView)),
			      itemView.window != nil, !itemView.isHidden, itemView.alpha > 0.01 else {
				return nil
			}
			rawRect = itemView.convert(itemView.bounds, to: targetView)
		case .frameProvider(let provider):
			rawRect = provider(targetView)
		}

		guard let rect = rawRect, !rect.isNull, !rect.isEmpty, rect.intersects(targetView.bounds) else {
			return nil
		}
		return rect
	}
}
