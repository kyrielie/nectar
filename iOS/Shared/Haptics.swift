//
//  Haptics.swift
//  Nectar
//
//  Centralized haptic feedback helper gated on `AppDefaults.shared.hapticsEnabled`.
//

import UIKit
import RSCore

@MainActor enum Haptics {

	static var isEnabled: Bool {
		AppDefaults.shared.hapticsEnabled && !Platform.isRunningUnitTests
	}

	static func selection() {
		guard isEnabled else { return }
		let generator = UISelectionFeedbackGenerator()
		generator.selectionChanged()
	}

	static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
		guard isEnabled else { return }
		let generator = UIImpactFeedbackGenerator(style: style)
		generator.impactOccurred()
	}

	static func notification(_ type: UINotificationFeedbackGenerator.FeedbackType) {
		guard isEnabled else { return }
		let generator = UINotificationFeedbackGenerator()
		generator.notificationOccurred(type)
	}
}
