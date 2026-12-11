//
//  InAppLinkRouterTests.swift
//  NetNewsWire-iOSTests
//

import XCTest
import SafariServices
@testable import Nectar

final class InAppLinkRouterTests: XCTestCase {

	func testAO3HostsRouteToAO3BrowserWhenInAppEnabled() {
		let ao3URLs = [
			URL(string: "https://archiveofourown.org/works/12345")!,
			URL(string: "https://ao3.org/series/67890")!,
			URL(string: "https://archive.transformativeworks.org/works/12345")!
		]
		for url in ao3URLs {
			XCTAssertEqual(
				InAppLinkRouter.destination(for: url, mode: .respectSetting, useSystemBrowser: false),
				.ao3InAppBrowser,
				"Expected \(url.absoluteString) to route to AO3 in-app browser"
			)
		}
	}

	func testNonAO3HostsRouteToSafariViewControllerWhenInAppEnabled() {
		let url = URL(string: "https://example.com/article")!
		XCTAssertEqual(
			InAppLinkRouter.destination(for: url, mode: .respectSetting, useSystemBrowser: false),
			.safariViewController
		)
	}

	func testRespectSettingUsesSystemBrowserWhenPreferenceEnabled() {
		let ao3URL = URL(string: "https://archiveofourown.org/works/12345")!
		let otherURL = URL(string: "https://example.com/article")!

		XCTAssertEqual(
			InAppLinkRouter.destination(for: ao3URL, mode: .respectSetting, useSystemBrowser: true),
			.systemBrowser
		)
		XCTAssertEqual(
			InAppLinkRouter.destination(for: otherURL, mode: .respectSetting, useSystemBrowser: true),
			.systemBrowser
		)
	}

	func testForceInAppOverridesSystemBrowserPreference() {
		let ao3URL = URL(string: "https://archiveofourown.org/works/12345")!
		let otherURL = URL(string: "https://example.com/article")!

		XCTAssertEqual(
			InAppLinkRouter.destination(for: ao3URL, mode: .forceInApp, useSystemBrowser: true),
			.ao3InAppBrowser
		)
		XCTAssertEqual(
			InAppLinkRouter.destination(for: otherURL, mode: .forceInApp, useSystemBrowser: true),
			.safariViewController
		)
	}

	func testForceSystemBrowserAlwaysUsesSystemBrowser() {
		let ao3URL = URL(string: "https://archiveofourown.org/works/12345")!
		let otherURL = URL(string: "https://example.com/article")!

		XCTAssertEqual(
			InAppLinkRouter.destination(for: ao3URL, mode: .forceSystemBrowser, useSystemBrowser: false),
			.systemBrowser
		)
		XCTAssertEqual(
			InAppLinkRouter.destination(for: otherURL, mode: .forceSystemBrowser, useSystemBrowser: false),
			.systemBrowser
		)
	}

	@MainActor
	func testIsInAppBrowserRecognizesAO3AndSafariControllers() {
		let ao3URL = URL(string: "https://archiveofourown.org/works/12345")!
		let ao3VC = AO3AuthenticatedWebViewController(url: ao3URL)
		let ao3Nav = UINavigationController(rootViewController: ao3VC)
		let safariVC = SFSafariViewController(url: URL(string: "https://example.com")!)
		let plainVC = UIViewController()
		let plainNav = UINavigationController(rootViewController: plainVC)

		XCTAssertTrue(InAppLinkRouter.isInAppBrowser(ao3VC))
		XCTAssertTrue(InAppLinkRouter.isInAppBrowser(ao3Nav))
		XCTAssertTrue(InAppLinkRouter.isInAppBrowser(safariVC))
		XCTAssertFalse(InAppLinkRouter.isInAppBrowser(plainVC))
		XCTAssertFalse(InAppLinkRouter.isInAppBrowser(plainNav))
	}
}
