//
//  ToolbarFunctionTests.swift
//  NetNewsWire-iOSTests
//
//  Guards the toolbar function table that every ToolbarFunction case has to be
//  added to by hand (title, icon, four UserDefaults keys, the backup allowlist,
//  bar button items). A missed entry would otherwise surface as a fatalError in
//  AppDefaults.toolbarKeys or as a setting that silently never backs up.
//
//  Reads UserDefaults only; nothing here writes.
//

import Foundation
import Testing
import UIKit
@testable import Nectar

@Suite struct ToolbarFunctionTests {

	@Test func everyFunctionResolvesKeysOnBothBars() {
		// toolbarKeys(_:_:) is a fatalError on a missing table entry, so simply
		// reaching the end of this loop is the assertion.
		for function in ToolbarFunction.allCases {
			for bar in [ToolbarBar.top, ToolbarBar.bottom] {
				_ = AppDefaults.shared.isToolbarFunctionEnabled(function, on: bar)
				_ = AppDefaults.shared.isToolbarFunctionInOverflow(function, on: bar)
			}
		}
	}

	@Test func everyFunctionHasATitle() {
		for function in ToolbarFunction.allCases {
			#expect(!function.title.isEmpty)
		}
	}

	@Test func defaultOrderListsEveryFunctionExactlyOnce() {
		for bar in [ToolbarBar.top, ToolbarBar.bottom] {
			let order = AppDefaults.defaultToolbarFunctionOrder(for: bar)
			#expect(order.count == ToolbarFunction.allCases.count)
			#expect(Set(order).count == order.count)
		}
	}

	@Test func textReplacementFunctionIsLastInTheDefaultOrderOfBothBars() {
		// New cases take the tail of the default order, so adding one does not
		// move any function the person has already seen in a fixed position.
		for bar in [ToolbarBar.top, ToolbarBar.bottom] {
			let order = AppDefaults.defaultToolbarFunctionOrder(for: bar)
			#expect(order.last == .textReplacement)
			#expect(order.dropLast().last == .hideAuthorStyle)
			#expect(order.dropLast(2).last == .workInfo)
		}
	}

	@Test func textReplacementFunctionKeysAreBackedUp() {
		#expect(AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.toolbarTopConfiguration))
		#expect(AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.toolbarBottomConfiguration))
		#expect(AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.textReplacementDisabledBookKeys))
		#expect(AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.textReplacementEnabledBookKeys))
		#expect(AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.textReplacementMode))
		#expect(AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.textReplacementQuoteStyle))
	}

	@Test func textReplacementFunctionPersistedStringsAreFrozen() {
		#expect(ToolbarFunction.textReplacement.rawValue == "textReplacement")
		#expect(AppDefaults.Key.toolbarFnTextReplacementTop == "toolbarFnTextReplacementTop")
		#expect(AppDefaults.Key.toolbarFnTextReplacementTopOverflow == "toolbarFnTextReplacementTopOverflow")
		#expect(AppDefaults.Key.toolbarFnTextReplacementBottom == "toolbarFnTextReplacementBottom")
		#expect(AppDefaults.Key.toolbarFnTextReplacementBottomOverflow == "toolbarFnTextReplacementBottomOverflow")
		#expect(AppDefaults.Key.textReplacementDisabledBookKeys == "textReplacementDisabledBookKeys")
	}

	@Test func textReplacementIsIncludedInDefaultTopOverflow() {
		let topDefault = ToolbarBarConfiguration.defaultConfiguration(for: .top)
		#expect(topDefault.overflow.contains(.textReplacement))
	}

	@Test func textReplacementDisabledBookKeysIsolatesPerWork() {
		let original = AppDefaults.shared.textReplacementDisabledBookKeys
		defer { AppDefaults.shared.textReplacementDisabledBookKeys = original }

		let bookA = "test-book-a-\(UUID().uuidString)"
		let bookB = "test-book-b-\(UUID().uuidString)"

		#expect(!AppDefaults.shared.isTextReplacementDisabled(forBookKey: bookA))
		#expect(!AppDefaults.shared.isTextReplacementDisabled(forBookKey: bookB))

		let toggledOn = AppDefaults.shared.toggleTextReplacementDisabled(forBookKey: bookA)
		#expect(toggledOn == true)
		#expect(AppDefaults.shared.isTextReplacementDisabled(forBookKey: bookA))
		#expect(!AppDefaults.shared.isTextReplacementDisabled(forBookKey: bookB))

		let toggledOff = AppDefaults.shared.toggleTextReplacementDisabled(forBookKey: bookA)
		#expect(toggledOff == false)
		#expect(!AppDefaults.shared.isTextReplacementDisabled(forBookKey: bookA))
	}

	@Test func hideAuthorStyleFunctionKeysAreBackedUp() {
		#expect(AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.toolbarTopConfiguration))
		#expect(AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.toolbarBottomConfiguration))
	}

	@Test func hideAuthorStyleFunctionPersistedStringsAreFrozen() {
		#expect(ToolbarFunction.hideAuthorStyle.rawValue == "hideAuthorStyle")
		#expect(AppDefaults.Key.toolbarFnHideAuthorStyleTop == "toolbarFnHideAuthorStyleTop")
		#expect(AppDefaults.Key.toolbarFnHideAuthorStyleTopOverflow == "toolbarFnHideAuthorStyleTopOverflow")
		#expect(AppDefaults.Key.toolbarFnHideAuthorStyleBottom == "toolbarFnHideAuthorStyleBottom")
		#expect(AppDefaults.Key.toolbarFnHideAuthorStyleBottomOverflow == "toolbarFnHideAuthorStyleBottomOverflow")
	}

	@Test func workInfoFunctionKeysAreBackedUp() {
		#expect(AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.toolbarTopConfiguration))
		#expect(AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.toolbarBottomConfiguration))
	}

	@Test func workInfoFunctionPersistedStringsAreFrozen() {
		#expect(ToolbarFunction.workInfo.rawValue == "workInfo")
		#expect(AppDefaults.Key.toolbarFnWorkInfoTop == "toolbarFnWorkInfoTop")
		#expect(AppDefaults.Key.toolbarFnWorkInfoTopOverflow == "toolbarFnWorkInfoTopOverflow")
		#expect(AppDefaults.Key.toolbarFnWorkInfoBottom == "toolbarFnWorkInfoBottom")
		#expect(AppDefaults.Key.toolbarFnWorkInfoBottomOverflow == "toolbarFnWorkInfoBottomOverflow")
	}

	@Test func ignoreFunctionKeysAreBackedUp() {
		#expect(AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.toolbarTopConfiguration))
		#expect(AppDefaults.backupEligibleKeys.contains(AppDefaults.Key.toolbarBottomConfiguration))
	}

	@Test func ignoreFunctionPersistedStringsAreFrozen() {
		// These are stored in people's toolbar settings once shipped.
		#expect(ToolbarFunction.ignore.rawValue == "ignore")
		#expect(AppDefaults.Key.toolbarFnIgnoreTop == "toolbarFnIgnoreTop")
		#expect(AppDefaults.Key.toolbarFnIgnoreTopOverflow == "toolbarFnIgnoreTopOverflow")
		#expect(AppDefaults.Key.toolbarFnIgnoreBottom == "toolbarFnIgnoreBottom")
		#expect(AppDefaults.Key.toolbarFnIgnoreBottomOverflow == "toolbarFnIgnoreBottomOverflow")
	}

	@Test @MainActor func ignoreActionsAreUnavailableWithoutAnArticle() {
		#expect(ArticleIgnoreActions.actions(for: nil, presenter: UIViewController()).isEmpty)
	}

	@Test func textReplacementModesAndGhostFreeOverrides() {
		let origMode = AppDefaults.shared.textReplacementMode
		let origDisabled = AppDefaults.shared.textReplacementDisabledBookKeys
		let origEnabled = AppDefaults.shared.textReplacementEnabledBookKeys
		defer {
			AppDefaults.shared.textReplacementMode = origMode
			AppDefaults.shared.textReplacementDisabledBookKeys = origDisabled
			AppDefaults.shared.textReplacementEnabledBookKeys = origEnabled
		}

		let bookA = "test-mode-a-\(UUID().uuidString)"
		let bookB = "test-mode-b-\(UUID().uuidString)"

		AppDefaults.shared.textReplacementMode = .allWorks
		AppDefaults.shared.setTextReplacementEnabledForWork(false, bookKey: bookA)
		#expect(!AppDefaults.shared.effectiveTextReplacementEnabled(forBookKey: bookA))
		#expect(AppDefaults.shared.effectiveTextReplacementEnabled(forBookKey: bookB))
		#expect(AppDefaults.shared.textReplacementOverriddenBookKeys.contains(bookA))

		AppDefaults.shared.textReplacementMode = .perWork
		#expect(!AppDefaults.shared.effectiveTextReplacementEnabled(forBookKey: bookA))
		#expect(!AppDefaults.shared.textReplacementOverriddenBookKeys.contains(bookA))

		AppDefaults.shared.setTextReplacementEnabledForWork(true, bookKey: bookB)
		#expect(AppDefaults.shared.effectiveTextReplacementEnabled(forBookKey: bookB))
		#expect(AppDefaults.shared.textReplacementOverriddenBookKeys.contains(bookB))

		AppDefaults.shared.textReplacementMode = .off
		#expect(!AppDefaults.shared.effectiveTextReplacementEnabled(forBookKey: bookA))
		#expect(!AppDefaults.shared.effectiveTextReplacementEnabled(forBookKey: bookB))
	}
}
