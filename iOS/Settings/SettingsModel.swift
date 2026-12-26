//
//  SettingsModel.swift
//  NetNewsWire-iOS
//
//  Observable state behind `SettingsView`: owns app-wide preference bindings,
//  detail labels, availability gating, and notification observation.
//

import Foundation
import SwiftUI
import Account
import Articles
import ArticleTheming
import AppChrome
import AO3Kit

@MainActor final class SettingsModel: ObservableObject {

	@Published var ambrosiaFeedMode: AmbrosiaFeedMode {
		didSet {
			guard oldValue != ambrosiaFeedMode else { return }
			AmbrosiaFeedPreferences.feedMode = ambrosiaFeedMode
		}
	}

	@Published var ambrosiaLANAutoPrefetchEnabled: Bool {
		didSet {
			guard oldValue != ambrosiaLANAutoPrefetchEnabled else { return }
			AmbrosiaFeedPreferences.lanAutoPrefetchEnabled = ambrosiaLANAutoPrefetchEnabled
		}
	}

	@Published var timelineSortField: ArticleSorter.SortField {
		didSet {
			guard oldValue != timelineSortField else { return }
			AppDefaults.shared.timelineSortField = timelineSortField
		}
	}

	@Published var timelineSortDirection: ComparisonResult {
		didSet {
			guard oldValue != timelineSortDirection else { return }
			AppDefaults.shared.timelineSortDirection = timelineSortDirection
		}
	}

	@Published var showLastUpdatedLabel: Bool {
		didSet {
			guard oldValue != showLastUpdatedLabel else { return }
			AppDefaults.shared.showLastUpdatedLabel = showLastUpdatedLabel
		}
	}

	@Published var openLinksInNectar: Bool {
		didSet {
			guard oldValue != openLinksInNectar else { return }
			AppDefaults.shared.useSystemBrowser = !openLinksInNectar
		}
	}

	@Published var disableArticleLinks: Bool {
		didSet {
			guard oldValue != disableArticleLinks else { return }
			AppDefaults.shared.disableArticleLinks = disableArticleLinks
		}
	}

	@Published var ao3WorkLinkTapBehavior: AO3WorkLinkTapBehavior {
		didSet {
			guard oldValue != ao3WorkLinkTapBehavior else { return }
			AppDefaults.shared.ao3WorkLinkTapBehavior = ao3WorkLinkTapBehavior
		}
	}

	@Published var showFeedNameInReaderView: Bool {
		didSet {
			guard oldValue != showFeedNameInReaderView else { return }
			AppDefaults.shared.showFeedNameInReaderView = showFeedNameInReaderView
		}
	}

	@Published var hapticsEnabled: Bool {
		didSet {
			guard oldValue != hapticsEnabled else { return }
			AppDefaults.shared.hapticsEnabled = hapticsEnabled
			if hapticsEnabled {
				Haptics.selection()
			}
		}
	}

	@Published private(set) var isAO3SignedIn: Bool
	@Published private(set) var ao3HasSessionEnded: Bool
	@Published private(set) var ao3HasActiveRateLimit: Bool
	@Published private(set) var currentThemeName: String
	@Published private(set) var colorPaletteDescription: String
	@Published private(set) var accentColorDescription: String

	private let observerBag: ObserverBag

	init(notificationCenter: NotificationCenter = .default) {
		self.ambrosiaFeedMode = AmbrosiaFeedPreferences.feedMode
		self.ambrosiaLANAutoPrefetchEnabled = AmbrosiaFeedPreferences.lanAutoPrefetchEnabled
		self.timelineSortField = AppDefaults.shared.timelineSortField
		self.timelineSortDirection = AppDefaults.shared.timelineSortDirection
		self.showLastUpdatedLabel = AppDefaults.shared.showLastUpdatedLabel
		self.openLinksInNectar = !AppDefaults.shared.useSystemBrowser
		self.disableArticleLinks = AppDefaults.shared.disableArticleLinks
		self.ao3WorkLinkTapBehavior = AppDefaults.shared.ao3WorkLinkTapBehavior
		self.showFeedNameInReaderView = AppDefaults.shared.showFeedNameInReaderView
		self.hapticsEnabled = AppDefaults.shared.hapticsEnabled
		self.isAO3SignedIn = AO3SessionStore.isSignedIn
		self.ao3HasSessionEnded = !AO3SessionStore.isSignedIn && AO3SessionStore.lastEnded != nil
		self.ao3HasActiveRateLimit = AO3RateLimit.activeResumeDate() != nil
		self.currentThemeName = ArticleThemesManager.shared.currentTheme.name
		self.colorPaletteDescription = String(describing: AppDefaults.userInterfaceColorPalette)
		self.accentColorDescription = AppDefaults.shared.accentColor.description

		let names: [Notification.Name] = [
			.ao3SessionDidChange,
			.hostRateLimitDidChange,
			.CurrentArticleThemeDidChangeNotification,
			.ArticleThemeNamesDidChangeNotification,
			.accentColorDidChange,
			.surfaceTintDidChange,
			UserDefaults.didChangeNotification
		]
		self.observerBag = ObserverBag(center: notificationCenter)
		for name in names {
			observerBag.observe(name: name, object: nil, queue: .main) { [weak self] _ in
				MainActor.assumeIsolated {
					self?.refresh()
				}
			}
		}
	}

	var ao3StatusText: String {
		if ao3HasActiveRateLimit {
			return NSLocalizedString("Rate Limited", comment: "AO3 status: rate limited")
		}
		if ao3HasSessionEnded {
			return NSLocalizedString("Session Expired", comment: "AO3 status: session expired")
		}
		return isAO3SignedIn
			? NSLocalizedString("Signed In", comment: "AO3 status: signed in")
			: NSLocalizedString("Not Signed In", comment: "AO3 status: not signed in")
	}

	var ambrosiaFeedModeText: String {
		ambrosiaFeedMode == .full
			? NSLocalizedString("Full Text", comment: "Ambrosia feed mode")
			: NSLocalizedString("Summary (On-Demand)", comment: "Ambrosia feed mode")
	}

	var sortDirectionOptions: [(direction: ComparisonResult, label: String)] {
		[
			(.orderedDescending, timelineSortField.descendingLabel),
			(.orderedAscending, timelineSortField.ascendingLabel)
		]
	}

	var buildVersionText: String {
		"\(Bundle.main.appName) \(Bundle.main.versionNumber) (Build \(Bundle.main.buildNumber))"
	}

	func refresh() {
		let defaults = AppDefaults.shared
		let latestFeedMode = AmbrosiaFeedPreferences.feedMode
		if ambrosiaFeedMode != latestFeedMode {
			ambrosiaFeedMode = latestFeedMode
		}
		let latestAutoPrefetch = AmbrosiaFeedPreferences.lanAutoPrefetchEnabled
		if ambrosiaLANAutoPrefetchEnabled != latestAutoPrefetch {
			ambrosiaLANAutoPrefetchEnabled = latestAutoPrefetch
		}
		if timelineSortField != defaults.timelineSortField {
			timelineSortField = defaults.timelineSortField
		}
		if timelineSortDirection != defaults.timelineSortDirection {
			timelineSortDirection = defaults.timelineSortDirection
		}
		if showLastUpdatedLabel != defaults.showLastUpdatedLabel {
			showLastUpdatedLabel = defaults.showLastUpdatedLabel
		}
		let latestOpenLinksInNectar = !defaults.useSystemBrowser
		if openLinksInNectar != latestOpenLinksInNectar {
			openLinksInNectar = latestOpenLinksInNectar
		}
		if disableArticleLinks != defaults.disableArticleLinks {
			disableArticleLinks = defaults.disableArticleLinks
		}
		if ao3WorkLinkTapBehavior != defaults.ao3WorkLinkTapBehavior {
			ao3WorkLinkTapBehavior = defaults.ao3WorkLinkTapBehavior
		}
		if showFeedNameInReaderView != defaults.showFeedNameInReaderView {
			showFeedNameInReaderView = defaults.showFeedNameInReaderView
		}
		if hapticsEnabled != defaults.hapticsEnabled {
			hapticsEnabled = defaults.hapticsEnabled
		}
		isAO3SignedIn = AO3SessionStore.isSignedIn
		ao3HasSessionEnded = !AO3SessionStore.isSignedIn && AO3SessionStore.lastEnded != nil
		ao3HasActiveRateLimit = AO3RateLimit.activeResumeDate() != nil
		currentThemeName = ArticleThemesManager.shared.currentTheme.name
		colorPaletteDescription = String(describing: AppDefaults.userInterfaceColorPalette)
		accentColorDescription = defaults.accentColor.description
	}
}
