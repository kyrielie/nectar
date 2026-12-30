//
//  ReaderControlsAndTogglesTests.swift
//  NetNewsWire-iOSTests
//
//  Behavioral regression tests for reader link handling, Settings toggles,
//  Full Screen Reading toggles, Timeline layout toggles, Article Theme
//  override toggles, and Activity History privacy recording toggles.
//

import Foundation
import Testing
import ArticlesDatabase
import AppChrome
import AO3Kit
import ArticleTheming
@testable import Nectar

@MainActor
@Suite("ReaderControlsAndToggles", .serialized)
struct ReaderControlsAndTogglesTests {

	@Test("Same-document fragment navigation is recognized so footnotes bypass disableArticleLinks")
	func sameDocumentFragmentNavigationDetection() throws {
		let docURL = try #require(URL(string: "https://archiveofourown.org/works/12345?view_full_work=true"))
		let fragmentURL = try #require(URL(string: "https://archiveofourown.org/works/12345?view_full_work=true#end-notes"))
		let emptyFragmentURL = try #require(URL(string: "https://archiveofourown.org/works/12345?view_full_work=true#"))
		let externalURL = try #require(URL(string: "https://archiveofourown.org/works/99999#end-notes"))

		#expect(WebViewController.isSameDocumentFragmentNavigation(url: fragmentURL, documentURL: docURL) == true)
		#expect(WebViewController.isSameDocumentFragmentNavigation(url: docURL, documentURL: docURL) == false)
		#expect(WebViewController.isSameDocumentFragmentNavigation(url: emptyFragmentURL, documentURL: docURL) == false)
		#expect(WebViewController.isSameDocumentFragmentNavigation(url: externalURL, documentURL: docURL) == false)
		#expect(WebViewController.isSameDocumentFragmentNavigation(url: fragmentURL, documentURL: nil) == false)
	}

	@Test("SettingsModel toggles persist and invert openLinksInNectar accurately")
	func settingsModelTogglesPersist() {
		withIsolatedAppDefaults {
			let model = SettingsModel()

			model.openLinksInNectar = false
			#expect(AppDefaults.shared.useSystemBrowser == true)

			model.openLinksInNectar = true
			#expect(AppDefaults.shared.useSystemBrowser == false)

			model.disableArticleLinks = true
			model.showFeedNameInReaderView = true
			model.hapticsEnabled = false
			model.ao3WorkLinkTapBehavior = .importToShelf

			let reloaded = SettingsModel()
			#expect(reloaded.openLinksInNectar == true)
			#expect(reloaded.disableArticleLinks == true)
			#expect(reloaded.showFeedNameInReaderView == true)
			#expect(reloaded.hapticsEnabled == false)
			#expect(reloaded.ao3WorkLinkTapBehavior == .importToShelf)

			AppDefaults.shared.useSystemBrowser = true
			reloaded.refresh()
			#expect(reloaded.openLinksInNectar == false)
		}
	}

	@Test("FullScreenReadingModel toggles persist swipe, context menu, and scrollbar visibility")
	func fullScreenReadingModelTogglesPersist() {
		withIsolatedAppDefaults {
			let model = FullScreenReadingModel()
			model.articleFullscreenAvailable = false
			model.articleBackSwipeEnabled = true
			model.articlePagingSwipeEnabled = false
			model.articleFullscreenContextMenuEnabled = false
			model.articleScrollbarVisibility = .always

			let reloaded = FullScreenReadingModel()
			#expect(reloaded.articleFullscreenAvailable == false)
			#expect(reloaded.articleBackSwipeEnabled == true)
			#expect(reloaded.articlePagingSwipeEnabled == false)
			#expect(reloaded.articleFullscreenContextMenuEnabled == false)
			#expect(reloaded.articleScrollbarVisibility == .always)

			reloaded.articleScrollbarVisibility = .off
			#expect(AppDefaults.shared.articleScrollbarVisibility == .off)

			reloaded.articleScrollbarVisibility = .whenNotFullScreen
			#expect(AppDefaults.shared.articleScrollbarVisibility == .whenNotFullScreen)
		}
	}

	@Test("TimelineCustomizerModel persists status indicators, last-opened indicator, and badge pill style")
	func timelineCustomizerModelTogglesPersist() {
		withIsolatedAppDefaults {
			let model = TimelineCustomizerModel()
			model.statusIndicatorMode = .stacked
			model.showLastOpenedIndicator = false
			model.badgePillStyle = .outline
			model.statsVisible = false
			model.numberOfLines = 4

			let reloaded = TimelineCustomizerModel()
			#expect(reloaded.statusIndicatorMode == .stacked)
			#expect(reloaded.showLastOpenedIndicator == false)
			#expect(reloaded.badgePillStyle == .outline)
			#expect(reloaded.statsVisible == false)
			#expect(reloaded.numberOfLines == 4)
		}
	}

	@Test("ArticleThemeSettingsModel persists paragraph indent, hideAuthorStyle, and resets cleanly")
	func articleThemeSettingsOverridesAndReset() {
		withIsolatedAppDefaults {
			let model = ArticleThemeSettingsModel()
			model.resetToThemeDefaults()
			#expect(model.activeOverrideCount == 0)
			#expect(AppDefaults.shared.articleThemeOverrides.paragraphIndent == nil)

			model.useCustomParagraphIndent = true
			model.paragraphIndent = 1.5
			model.hideAuthorStyle = true
			model.useCustomJustifyText = true
			model.justifyText = true
			model.useCustomHyphenate = true
			model.hyphenate = true

			#expect(model.activeOverrideCount == 4)
			#expect(AppDefaults.shared.articleThemeOverrides.paragraphIndent == 1.5)
			#expect(AppDefaults.shared.articleThemeOverrides.hideAuthorStyle == true)
			#expect(AppDefaults.shared.articleThemeOverrides.justifyText == true)
			#expect(AppDefaults.shared.articleThemeOverrides.hyphenate == true)
			#expect(model.previewCSS.contains("text-indent"))

			let reloaded = ArticleThemeSettingsModel()
			#expect(reloaded.useCustomParagraphIndent == true)
			#expect(reloaded.paragraphIndent == 1.5)
			#expect(reloaded.hideAuthorStyle == true)

			reloaded.resetToThemeDefaults()
			#expect(reloaded.activeOverrideCount == 0)
			#expect(reloaded.useCustomParagraphIndent == false)
			#expect(reloaded.hideAuthorStyle == false)
			#expect(AppDefaults.shared.articleThemeOverrides.paragraphIndent == nil)
			#expect(AppDefaults.shared.articleThemeOverrides.hideAuthorStyle == nil)
		}
	}

	@Test("Activity recording privacy toggles default on and persist off through ActivityEventsTable")
	func activityRecordingPrivacyTogglesPersist() throws {
		let suiteName = "com.kyrielie.nectar.tests.activity.\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suiteName))
		let store = UserDefaultsActivityRecordingPreferencesStore(defaults: defaults)

		ActivityEventsTable.configurePreferencesStore(store)
		defer {
			ActivityEventsTable.configurePreferencesStore(UserDefaultsActivityRecordingPreferencesStore())
			defaults.removePersistentDomain(forName: suiteName)
		}

		#expect(ActivityEventsTable.isRecordingEnabled == true)
		#expect(ActivityEventsTable.isSearchRecordingEnabled == true)

		ActivityEventsTable.isRecordingEnabled = false
		ActivityEventsTable.isSearchRecordingEnabled = false

		#expect(defaults.object(forKey: ActivityEventsTable.recordActivityKey) as? Bool == false)
		#expect(defaults.object(forKey: ActivityEventsTable.recordSearchKey) as? Bool == false)

		let reloadedStore = UserDefaultsActivityRecordingPreferencesStore(defaults: defaults)
		#expect(reloadedStore.isRecordingEnabled == false)
		#expect(reloadedStore.isSearchRecordingEnabled == false)

		ActivityEventsTable.isRecordingEnabled = true
		#expect(reloadedStore.isRecordingEnabled == true)
		#expect(reloadedStore.isSearchRecordingEnabled == false)
	}
}
