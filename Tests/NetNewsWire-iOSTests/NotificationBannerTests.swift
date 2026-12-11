//
//  NotificationBannerTests.swift
//  NetNewsWire-iOSTests
//

import Testing
import UIKit
@testable import Nectar

@Suite("NotificationBannerPresenter")
struct NotificationBannerTests {

	@MainActor
	@Test("Retains hosting controller and removes subview cleanly on dismiss")
	func retainsHostingControllerAndDismissesCleanly() {
		let hostView = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
		let presenter = NotificationBannerPresenter()

		presenter.show(message: "Metadata refreshed", style: .info, in: hostView)
		#expect(presenter.isPresenting == true)
		#expect(hostView.subviews.count == 1)

		presenter.dismiss(animated: false)
		#expect(presenter.isPresenting == false)
		#expect(hostView.subviews.isEmpty)
	}

	@MainActor
	@Test("Showing a second banner replaces the first without stacking subviews")
	func replacesExistingBannerWithoutStacking() {
		let hostView = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
		let presenter = NotificationBannerPresenter()

		presenter.show(message: "First banner", style: .info, in: hostView)
		#expect(hostView.subviews.count == 1)

		presenter.show(message: "Second banner", style: .error, in: hostView)
		#expect(presenter.isPresenting == true)
		#expect(hostView.subviews.count == 1)

		presenter.dismiss(animated: false)
		#expect(hostView.subviews.isEmpty)
	}

	@MainActor
	@Test("Auto-dismisses after the configured duration")
	func autoDismissesAfterDuration() async throws {
		let hostView = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
		let presenter = NotificationBannerPresenter()

		presenter.show(message: "Saved", style: .success, duration: .milliseconds(50), in: hostView)
		#expect(presenter.isPresenting == true)

		let deadline = ContinuousClock.now + .seconds(3)
		while presenter.isPresenting && ContinuousClock.now < deadline {
			try await Task.sleep(for: .milliseconds(25))
		}
		#expect(presenter.isPresenting == false)
	}

	@Test("Banner styles expose expected default system images")
	func stylesExposeDefaultSystemImages() {
		#expect(NotificationBannerStyle.info.defaultSystemImage == "info.circle.fill")
		#expect(NotificationBannerStyle.success.defaultSystemImage == "checkmark.circle.fill")
		#expect(NotificationBannerStyle.warning.defaultSystemImage == "exclamationmark.triangle.fill")
		#expect(NotificationBannerStyle.error.defaultSystemImage == "exclamationmark.triangle.fill")
	}
}
