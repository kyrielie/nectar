//
//  InAppLinkRouter.swift
//  Nectar
//
//  Single routing point for opening http(s) links across the app so every
//  surface consistently honors `AppDefaults.shared.useSystemBrowser` and
//  routes AO3 hosts to `AO3AuthenticatedWebViewController` when opening in-app.
//

import UIKit
import SwiftUI
import SafariServices
import AO3Kit

enum InAppLinkDestination: Equatable, Sendable {
	case systemBrowser
	case ao3InAppBrowser
	case safariViewController
}

enum InAppLinkPresentationMode: Equatable, Sendable {
	case respectSetting
	case forceInApp
	case forceSystemBrowser
}

enum InAppLinkRouter {

	/// Pure routing decision separated from UIKit presentation for unit testing.
	nonisolated static func destination(
		for url: URL,
		mode: InAppLinkPresentationMode = .respectSetting,
		useSystemBrowser: Bool
	) -> InAppLinkDestination {
		switch mode {
		case .forceSystemBrowser:
			return .systemBrowser
		case .respectSetting where useSystemBrowser:
			return .systemBrowser
		case .respectSetting, .forceInApp:
			return AO3Link.isAO3Host(url) ? .ao3InAppBrowser : .safariViewController
		}
	}

	/// Opens `url` according to `mode` and `AppDefaults.shared.useSystemBrowser`.
	/// When opening in-app with `tryUniversalLinks == true`, iOS is first given a
	/// chance to hand the link to an installed universal-link app before falling back
	/// to the in-app browser.
	@MainActor static func open(
		_ url: URL,
		from presenter: UIViewController?,
		mode: InAppLinkPresentationMode = .respectSetting,
		tryUniversalLinks: Bool = true
	) {
		let target = destination(for: url, mode: mode, useSystemBrowser: AppDefaults.shared.useSystemBrowser)
		guard target != .systemBrowser else {
			UIApplication.shared.open(url, options: [:])
			return
		}

		if tryUniversalLinks {
			UIApplication.shared.open(url, options: [.universalLinksOnly: true]) { [weak presenter] didOpen in
				guard !didOpen else {
					return
				}
				Task { @MainActor in
					presentInAppBrowser(url, destination: target, from: presenter)
				}
			}
		} else {
			presentInAppBrowser(url, destination: target, from: presenter)
		}
	}

	@MainActor static func presentInAppBrowser(
		_ url: URL,
		destination: InAppLinkDestination,
		from presenter: UIViewController?
	) {
		guard let presenter else {
			UIApplication.shared.open(url, options: [:])
			return
		}
		let host = presenter.topmostPresentedViewController
		switch destination {
		case .systemBrowser:
			UIApplication.shared.open(url, options: [:])
		case .ao3InAppBrowser:
			let browserVC = AO3AuthenticatedWebViewController(url: url)
			let nav = UINavigationController(rootViewController: browserVC)
			host.present(nav, animated: true)
		case .safariViewController:
			guard let safariVC = SFSafariViewController.safeSafariViewController(url) else {
				return
			}
			host.present(safariVC, animated: true)
		}
	}

	/// Returns true when `viewController` is either in-app browser presentation
	/// (`SFSafariViewController` or `AO3AuthenticatedWebViewController`, directly
	/// or wrapped in a `UINavigationController`).
	@MainActor static func isInAppBrowser(_ viewController: UIViewController) -> Bool {
		if viewController is SFSafariViewController || viewController is AO3AuthenticatedWebViewController {
			return true
		}
		if let nav = viewController as? UINavigationController,
		   nav.viewControllers.first is AO3AuthenticatedWebViewController {
			return true
		}
		return false
	}

	/// Builds the appropriate in-app browser controller for SwiftUI `.sheet` callers.
	@MainActor static func makeInAppBrowserViewController(for url: URL) -> UIViewController {
		if AO3Link.isAO3Host(url) {
			return UINavigationController(rootViewController: AO3AuthenticatedWebViewController(url: url))
		}
		if let safariVC = SFSafariViewController.safeSafariViewController(url) {
			return safariVC
		}
		return UIViewController()
	}
}

struct InAppBrowserSheetView: UIViewControllerRepresentable {

	let url: URL

	func makeUIViewController(context: Context) -> UIViewController {
		InAppLinkRouter.makeInAppBrowserViewController(for: url)
	}

	func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}
