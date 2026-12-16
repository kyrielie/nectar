//
//  GuideTourCoordinator.swift
//  NetNewsWire-iOS
//
//  Window/root-level coordinator for the interactive Guide tour.
//  Seeds a temporary 2-chapter sample work, drives SceneCoordinator across
//  Shelves -> Timeline -> Reader while keeping GuideOverlayView continuously
//  visible, resolves live spotlight rects from GuideAnchorRegistry, and
//  deletes the temporary sample work + shelf on completion or close.
//

import UIKit
import SwiftUI
import Combine
import Account
import Articles

@MainActor final class GuideTourCoordinator: ObservableObject {

	static let shared = GuideTourCoordinator()

	@Published private(set) var pageIndex: Int = 0
	@Published private(set) var spotlightRect: CGRect?
	@Published private(set) var isActive: Bool = false

	let pages: [GuidePage]

	private weak var rootSplitViewController: RootSplitViewController?
	private var overlayHostingController: UIHostingController<GuideOverlayView>?
	private var sampleAccount: Account?
	private var sampleFeed: Feed?
	private var sampleArticle: Article?
	private var currentDestination: GuideDestination?
	private var sampleSetupTask: Task<Void, Never>?
	private var navigationTask: Task<Void, Never>?

	var currentPage: GuidePage {
		pages[min(max(pageIndex, 0), pages.count - 1)]
	}

	var isFirstPage: Bool { pageIndex == 0 }
	var isLastPage: Bool { pageIndex >= pages.count - 1 }

	init(pages: [GuidePage] = GuideContent.pages) {
		self.pages = pages
	}

	/// Preview-only instance with no live navigation dependencies.
	static func preview(pageIndex: Int = 0, spotlightRect: CGRect? = nil) -> GuideTourCoordinator {
		let coordinator = GuideTourCoordinator()
		coordinator.pageIndex = pageIndex
		coordinator.spotlightRect = spotlightRect
		return coordinator
	}

	func start(from rootSplit: RootSplitViewController) {
		if isActive {
			endTour(completed: false)
		}

		guard let account = AccountManager.shared.activeAccounts.first(where: { $0.type == .onMyMac })
			?? AccountManager.shared.activeAccounts.first else {
			return
		}

		rootSplitViewController = rootSplit
		sampleAccount = account
		pageIndex = 0
		spotlightRect = nil
		currentDestination = nil
		isActive = true

		attachOverlay(to: rootSplit)

		sampleSetupTask?.cancel()
		sampleSetupTask = Task { @MainActor [weak self] in
			guard let self else { return }
			if let sample = await GuideSampleWork.createSampleWork(in: account),
			   !Task.isCancelled, self.isActive {
				self.sampleFeed = sample.feed
				self.sampleArticle = sample.article
			}
		}

		navigationTask?.cancel()
		navigationTask = Task { @MainActor [weak self] in
			await self?.applyStep(at: 0)
		}
	}

	func nextStep() {
		guard isActive else { return }
		if isLastPage {
			Haptics.notification(.success)
			endTour(completed: true)
			return
		}
		Haptics.selection()
		let targetIndex = pageIndex + 1
		pageIndex = targetIndex
		navigationTask?.cancel()
		navigationTask = Task { @MainActor [weak self] in
			await self?.applyStep(at: targetIndex)
		}
	}

	func previousStep() {
		guard isActive, !isFirstPage else { return }
		Haptics.selection()
		let targetIndex = pageIndex - 1
		pageIndex = targetIndex
		navigationTask?.cancel()
		navigationTask = Task { @MainActor [weak self] in
			await self?.applyStep(at: targetIndex)
		}
	}

	func refreshSpotlight() {
		guard isActive, let containerView = rootSplitViewController?.view else { return }
		if let anchor = currentPage.anchor {
			spotlightRect = GuideAnchorRegistry.shared.rect(for: anchor, in: containerView)
		} else {
			spotlightRect = nil
		}
	}

	func endTour(completed: Bool) {
		guard isActive else { return }
		isActive = false
		sampleSetupTask?.cancel()
		sampleSetupTask = nil
		navigationTask?.cancel()
		navigationTask = nil

		let accountToClean = sampleAccount
		let rootSplit = rootSplitViewController
		let overlay = overlayHostingController

		sampleAccount = nil
		sampleFeed = nil
		sampleArticle = nil
		currentDestination = nil
		spotlightRect = nil
		overlayHostingController = nil
		rootSplitViewController = nil

		if let overlay {
			UIView.animate(withDuration: 0.2, animations: {
				overlay.view.alpha = 0
			}, completion: { _ in
				overlay.willMove(toParent: nil)
				overlay.view.removeFromSuperview()
				overlay.removeFromParent()
			})
		}

		// Return cleanly to Shelves if the sample work/shelf was open, then delete it.
		if let rootSplit {
			rootSplit.coordinator?.selectArticle(nil)
			if rootSplit.isCollapsed,
			   let primaryNav = rootSplit.viewController(for: .primary) as? UINavigationController {
				primaryNav.popToRootViewController(animated: true)
			}
		}

		Task { @MainActor in
			if let accountToClean {
				await GuideSampleWork.cleanupSampleWork(in: accountToClean)
			} else {
				await GuideSampleWork.cleanupAllAccounts()
			}
		}
	}

	// MARK: - Private Navigation & Overlay Mounting

	private func attachOverlay(to rootSplit: RootSplitViewController) {
		let hosting = UIHostingController(rootView: GuideOverlayView(tour: self))
		hosting.view.backgroundColor = .clear
		hosting.view.translatesAutoresizingMaskIntoConstraints = false
		hosting.view.alpha = 0

		rootSplit.addChild(hosting)
		rootSplit.view.addSubview(hosting.view)
		NSLayoutConstraint.activate([
			hosting.view.leadingAnchor.constraint(equalTo: rootSplit.view.leadingAnchor),
			hosting.view.trailingAnchor.constraint(equalTo: rootSplit.view.trailingAnchor),
			hosting.view.topAnchor.constraint(equalTo: rootSplit.view.topAnchor),
			hosting.view.bottomAnchor.constraint(equalTo: rootSplit.view.bottomAnchor)
		])
		hosting.didMove(toParent: rootSplit)
		overlayHostingController = hosting

		UIView.animate(withDuration: 0.22) {
			hosting.view.alpha = 1
		}
	}

	private func applyStep(at index: Int) async {
		guard isActive, index < pages.count, let rootSplit = rootSplitViewController else { return }
		let page = pages[index]

		if page.destination == .sampleTimeline || page.destination == .sampleReader {
			await sampleSetupTask?.value
			guard !Task.isCancelled, isActive, pageIndex == index else { return }
		}

		let destinationChanged = (currentDestination != page.destination)

		if destinationChanged {
			// Clear stale spotlight while transitioning screens
			spotlightRect = nil
			await navigate(to: page.destination, in: rootSplit)
			currentDestination = page.destination
			// Give UIKit push/pop & layout pass time to settle before measuring anchor frames
			try? await Task.sleep(for: .milliseconds(360))
		} else {
			try? await Task.sleep(for: .milliseconds(50))
		}

		guard !Task.isCancelled, isActive, pageIndex == index else { return }
		rootSplit.view.layoutIfNeeded()
		refreshSpotlight()
	}

	private func navigate(to destination: GuideDestination, in rootSplit: RootSplitViewController) async {
		guard let sceneCoordinator = rootSplit.coordinator else { return }

		switch destination {
		case .shelves:
			if rootSplit.isCollapsed,
			   let primaryNav = rootSplit.viewController(for: .primary) as? UINavigationController {
				primaryNav.popToRootViewController(animated: true)
			} else {
				rootSplit.show(.primary)
			}

		case .sampleTimeline:
			if let sampleFeed {
				await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
					sceneCoordinator.discloseFeed(sampleFeed, animations: [.navigation]) {
						continuation.resume()
					}
				}
			}

		case .sampleReader:
			if let sampleArticle, let sampleAccount {
				_ = await sceneCoordinator.selectArticleDirectly(
					sampleArticle.articleID,
					account: sampleAccount,
					ensureTimeline: true
				)
			}
		}
	}
}
