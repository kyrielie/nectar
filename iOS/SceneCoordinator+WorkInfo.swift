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
		let hostingController = UIHostingController(
			rootView: AO3WorkInfoSheet(
				article: article,
				coordinator: self,
				openHistoryOnAppear: openHistory,
				onOpenURL: { [weak presenter] url in
					guard let presenter else { return }
					presenter.dismiss(animated: true) {
						InAppLinkRouter.open(url, from: presenter, mode: .respectSetting, tryUniversalLinks: true)
					}
				},
				onOpenSeries: { [weak self, weak presenter] entry in
					guard let presenter else { return }
					presenter.dismiss(animated: true) {
						Task { @MainActor [weak self] in
							await self?.openAO3SeriesTimeline(for: entry, article: article)
						}
					}
				},
				onSearchTag: { [weak self, weak presenter] category, value in
					guard let presenter else { return }
					presenter.dismiss(animated: true) {
						Task { @MainActor [weak self] in
							let state = LibrarySearchState(includedTags: [category: [value]])
							self?.openLibrarySearch(with: state)
						}
					}
				}
			)
		)
		hostingController.modalPresentationStyle = .pageSheet
		if let sheet = hostingController.sheetPresentationController {
			sheet.detents = [.large()]
			sheet.prefersGrabberVisible = true
		}
		presenter.present(hostingController, animated: true)
	}
}
