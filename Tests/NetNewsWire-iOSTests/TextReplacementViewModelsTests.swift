//
//  TextReplacementViewModelsTests.swift
//  NetNewsWire-iOSTests
//
//  Feature-level behavioral tests for TextReplacementSettingsModel,
//  TextReplacementWorkSheetModel, ReaderProgressCoordinator.scrollToHeading,
//  and WorkHistoryViewModel helpers.
//

import Testing
import Foundation
import AnnotationsKit
@testable import Nectar

@MainActor
@Suite("TextReplacementViewModelsAndNavigation", .serialized)
struct TextReplacementViewModelsTests {

	@Test("TextReplacementSettingsModel switches 3-way mode, quote style, and rules cleanly")
	func settingsModelModesAndRules() {
		withIsolatedAppDefaults {
			let model = TextReplacementSettingsModel()
			#expect(model.mode == .off)
			#expect(model.quoteStyle == .original)

			model.setMode(.perWork)
			#expect(AppDefaults.shared.textReplacementMode == .perWork)

			model.setQuoteStyle(.single)
			#expect(AppDefaults.shared.textReplacementQuoteStyle == .single)

			model.saveCustomRule(existingID: nil, input: "teh", output: "the")
			#expect(model.customRules.count == 1)
			#expect(AppDefaults.shared.textReplacementCustomTable.rules.first?.output == "the")

			let savedID = model.customRules[0].id
			model.saveCustomRule(existingID: savedID, input: "teh", output: "the!")
			#expect(model.customRules.count == 1)
			#expect(model.customRules[0].output == "the!")

			model.deleteCustomRule(id: savedID)
			#expect(model.customRules.isEmpty)
		}
	}

	@Test("TextReplacementWorkSheetModel disables toggle when global mode is off and auto-enables on rule save in perWork mode")
	func workSheetModelAutoEnableAndToggle() {
		withIsolatedAppDefaults {
			let bookKey = "ao3:998877"
			AppDefaults.shared.textReplacementMode = .off

			let model = TextReplacementWorkSheetModel(bookKey: bookKey, workTitle: "Test Fic")
			#expect(model.canToggleWork == false)
			#expect(model.isWorkEnabled == false)

			// Toggling while global mode is off must be a no-op.
			model.setWorkEnabled(true)
			#expect(model.isWorkEnabled == false)
			#expect(AppDefaults.shared.textReplacementEnabledBookKeys.isEmpty)

			// Switch to perWork mode; saving a new per-work rule must auto-enable the work.
			AppDefaults.shared.textReplacementMode = .perWork
			model.reload()
			#expect(model.canToggleWork == true)
			#expect(model.isWorkEnabled == false)

			model.saveRule(existingID: nil, input: "(Y/N)", output: "Sam")
			#expect(AppDefaults.shared.effectiveTextReplacementEnabled(forBookKey: bookKey) == true)
			#expect(AppDefaults.shared.textReplacementEnabledBookKeys.contains(bookKey))
			#expect(AppDefaults.shared.textReplacementPerWorkOverride.title(forBookKey: bookKey) == "Test Fic")

			// Disabling the work removes it from enabledBookKeys.
			model.setWorkEnabled(false)
			#expect(AppDefaults.shared.effectiveTextReplacementEnabled(forBookKey: bookKey) == false)
		}
	}

	@Test("ReaderProgressCoordinator.scrollToHeading records jump origin for scrollBack")
	func scrollToHeadingRecordsJumpOrigin() {
		let bridge = ReaderJSBridge(
			webView: { nil },
			currentArticleID: { "article-1" },
			currentGeneration: { 1 }
		)
		let coordinator = ReaderProgressCoordinator(
			jsBridge: bridge,
			currentArticle: { nil },
			stateSnapshot: {
				ReaderProgressStateSnapshot(
					isRestoringScrollPosition: false,
					isContentProvisional: false,
					hasActiveInitialScrollFetch: false,
					hasCommittedCurrentArticleLoad: true,
					lastRenderedArticleID: "article-1",
					maxObservedScrollHeight: 5000,
					windowScrollY: 840
				)
			},
			updateObservedScroll: { _, _ in },
			updatePageCounterText: { _ in },
			markArticleReadFromScroll: {},
			recordStatsProgress: { _ in },
			saveScrollState: { _, _, _, _ in },
			openExternalLink: { _ in }
		)

		#expect(coordinator.isScrollBackAvailable == false)
		coordinator.scrollToHeading(tocIndex: 3)
		#expect(coordinator.isScrollBackAvailable == true)
		#expect(coordinator.scrollJumpHistory == [840])
	}

	@Test("WorkHistoryViewModel formats source labels and byte counts")
	func workHistoryFormattingHelpers() {
		#expect(WorkHistoryViewModel.sourceLabel("ambrosia") == "Ambrosia")
		#expect(WorkHistoryViewModel.sourceLabel("ao3") == "AO3")
		#expect(!WorkHistoryViewModel.formattedBytes(12_345).isEmpty)
	}
}
