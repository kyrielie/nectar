//
//  SceneCoordinator+WorkInfo.swift
//  Nectar
//
//  Shared modal presentation helper for AO3WorkInfoSheet so both the reader
//  toolbar and the Timeline context menu open the exact same Work Info flow.
//

import UIKit
import SwiftUI
import Articles
import ArticlesDatabase

@MainActor
extension SceneCoordinator {

	func presentWorkInfo(for article: Article, from presenter: UIViewController, openHistory: Bool = false) {
		let modalPresenter = modalPresenterController()
		let hostingController = UIHostingController(rootView: AnyView(EmptyView()))
		let sheetView = AO3WorkInfoSheet(
			article: article,
			coordinator: self,
			openHistoryOnAppear: openHistory,
			onOpenURL: { [weak self, weak hostingController, weak modalPresenter] url in
				guard let self else { return }
				self.dismissModalAndNavigate(
					from: hostingController,
					style: .dismissThenAct,
					afterDismiss: {
						let targetPresenter = modalPresenter ?? self.rootSplitViewController
						InAppLinkRouter.open(url, from: targetPresenter, mode: .respectSetting, tryUniversalLinks: true)
					}
				)
			},
			onOpenSeries: { [weak self, weak hostingController] entry in
				guard let self else { return }
				self.dismissModalAndNavigate(
					from: hostingController,
					style: .revealDestinationUnderModal,
					prepare: { () async -> SmartFeed? in
						self.showAO3SeriesTimelineImmediate(for: entry, article: article, columnPolicy: .withoutAnimation)
					},
					afterDismiss: { [weak self] smartFeed in
						guard let self, let smartFeed, let account = article.account else { return }
						Task { @MainActor in
							await self.refreshAO3SeriesTimelineIfNeeded(for: entry, article: article, account: account, smartFeed: smartFeed)
						}
					}
				)
			},
			onSearchTag: { [weak self, weak hostingController] category, value in
				guard let self else { return }
				let state = LibrarySearchState(includedTags: [category: [value]])
				self.dismissModalAndNavigate(
					from: hostingController,
					style: .revealDestinationUnderModal,
					applyUnderModal: { [weak self] in
						self?.openLibrarySearch(with: state, columnPolicy: .withoutAnimation)
					}
				)
			}
		)
		hostingController.rootView = AnyView(sheetView)
		hostingController.modalPresentationStyle = .pageSheet
		if let sheet = hostingController.sheetPresentationController {
			sheet.detents = [.large()]
			sheet.prefersGrabberVisible = true
		}
		modalPresenter.present(hostingController, animated: true)
	}
}
