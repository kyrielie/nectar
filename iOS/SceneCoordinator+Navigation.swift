//
//  SceneCoordinator+Navigation.swift
//  NetNewsWire-iOS
//
//  Centralized cross-screen and modal-to-destination navigation helpers so
//  jumping across columns or out of modal sheets performs a single clean
//  transition without overlapping animations or intermediate-screen flashes.
//

import UIKit
import SwiftUI
import Account
import Articles
import ArticlesDatabase
import RSCore

enum ColumnPresentationPolicy: Equatable, Sendable {
	/// Normal interactive column transition.
	case animated
	/// Immediate column switch wrapped in UIView.performWithoutAnimation
	/// (used under an active modal, on cold launch, or for external deep links).
	case withoutAnimation
	/// Updates backing state without calling rootSplitViewController.show(_:),
	/// used for intermediate steps before a final column presentation.
	case deferred
}

enum ModalNavigationStyle: Equatable, Sendable {
	/// Prefetches data and updates the underlying split-view column without
	/// animation before dismissing the modal, so one slide-down reveals the
	/// destination directly.
	case revealDestinationUnderModal
	/// Dismisses the modal first and runs the follow-up action in the dismiss
	/// completion (used for same-screen actions or modal-to-modal handoffs).
	case dismissThenAct
}

@MainActor
extension SceneCoordinator {

	static func shouldShowColumn(for policy: ColumnPresentationPolicy) -> Bool {
		policy != .deferred
	}

	static func shouldWrapColumnShowWithoutAnimation(for policy: ColumnPresentationPolicy) -> Bool {
		policy == .withoutAnimation
	}

	static func resolvedModalNavigationStyle(changesUnderlyingScreen: Bool) -> ModalNavigationStyle {
		changesUnderlyingScreen ? .revealDestinationUnderModal : .dismissThenAct
	}

	/// Applies a split-view column presentation according to `policy`.
	func showColumn(_ column: UISplitViewController.Column, policy: ColumnPresentationPolicy) {
		guard Self.shouldShowColumn(for: policy) else {
			return
		}
		if Self.shouldWrapColumnShowWithoutAnimation(for: policy) {
			UIView.performWithoutAnimation {
				rootSplitViewController.show(column)
			}
		} else {
			rootSplitViewController.show(column)
		}
	}

	/// Single authoritative presenter for app-level cross-column modals so child
	/// column controllers (Timeline, Article) can be swapped cleanly underneath
	/// an active sheet without detaching its presentingViewController.
	func modalPresenterController() -> UIViewController {
		rootSplitViewController.topmostPresentedViewController
	}

	/// Coordinates async prefetch, underlying split-view updates, and modal
	/// dismissal so modal-to-screen jumps never overlap UIKit transitions or
	/// flash an unrelated intermediate screen.
	func dismissModalAndNavigate<Prepared>(
		from modalController: UIViewController?,
		style: ModalNavigationStyle = .revealDestinationUnderModal,
		prepare: @escaping @MainActor () async -> Prepared,
		applyUnderModal: (@MainActor (Prepared) -> Void)? = nil,
		afterDismiss: (@MainActor (Prepared) -> Void)? = nil
	) {
		Task { @MainActor [weak modalController] in
			let prepared = await prepare()

			switch style {
			case .revealDestinationUnderModal:
				if let applyUnderModal {
					UIView.performWithoutAnimation {
						applyUnderModal(prepared)
					}
				}
				if let modalController, modalController.presentingViewController != nil {
					modalController.dismiss(animated: true) {
						afterDismiss?(prepared)
					}
				} else {
					afterDismiss?(prepared)
				}

			case .dismissThenAct:
				if let modalController, modalController.presentingViewController != nil {
					modalController.dismiss(animated: true) {
						applyUnderModal?(prepared)
						afterDismiss?(prepared)
					}
				} else {
					applyUnderModal?(prepared)
					afterDismiss?(prepared)
				}
			}
		}
	}

	/// Convenience overload when no async preparation value needs to be threaded
	/// into `applyUnderModal` or `afterDismiss`.
	func dismissModalAndNavigate(
		from modalController: UIViewController?,
		style: ModalNavigationStyle = .revealDestinationUnderModal,
		prepare: (@MainActor () async -> Void)? = nil,
		applyUnderModal: (@MainActor () -> Void)? = nil,
		afterDismiss: (@MainActor () -> Void)? = nil
	) {
		dismissModalAndNavigate(
			from: modalController,
			style: style,
			prepare: {
				await prepare?()
			},
			applyUnderModal: applyUnderModal.map { action in { _ in action() } },
			afterDismiss: afterDismiss.map { action in { _ in action() } }
		)
	}

	/// Async wrapper around `discloseFeed` so modal routers can finish expanding
	/// folders and selecting the shelf before dismissing the covering sheet.
	func discloseFeedAsync(
		_ feed: Feed,
		animations: Animations = [],
		columnPolicy: ColumnPresentationPolicy = .withoutAnimation
	) async {
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			discloseFeed(feed, animations: animations, columnPolicy: columnPolicy) {
				continuation.resume()
			}
		}
	}

	/// Opens a shelf from a modal sheet (such as Smart Add) by expanding/selecting
	/// it underneath the sheet and revealing it in a single dismiss animation.
	func openFeedFromModal(_ feed: Feed, dismissing modalController: UIViewController?) {
		dismissModalAndNavigate(
			from: modalController,
			style: .revealDestinationUnderModal,
			prepare: { [weak self] in
				guard let self else { return }
				await self.discloseFeedAsync(feed, animations: [.scroll], columnPolicy: .withoutAnimation)
			}
		)
	}

	func openLibrarySearch(with state: LibrarySearchState, columnPolicy: ColumnPresentationPolicy = .animated) {
		self.currentFeedIndexPath = nil
		self.mainFeedCollectionViewController.updateFeedSelection(animations: [])
		self.selectArticle(nil, columnPolicy: .deferred)
		self.activityManager.invalidateSelecting()
		self.showColumn(.supplementary, policy: columnPolicy)
		self.setTimelineFeed(SmartFeed(delegate: LibrarySearchFeedDelegate(state: state)), animated: columnPolicy == .animated)
	}

	func presentLibrarySearch(initialState: LibrarySearchState = LibrarySearchState(), editingSavedSearch: SavedSearch? = nil) {
		let presenter = modalPresenterController()
		let hostingController = UIHostingController(rootView: AnyView(EmptyView()))
		let view = LibrarySearchSheetView(
			initialState: initialState,
			editingSavedSearch: editingSavedSearch,
			onSearch: { [weak self, weak hostingController] state in
				guard let self else { return }
				self.dismissModalAndNavigate(
					from: hostingController,
					style: .revealDestinationUnderModal,
					applyUnderModal: { [weak self] in
						self?.openLibrarySearch(with: state, columnPolicy: .withoutAnimation)
					}
				)
			},
			onSave: { [weak self, weak hostingController] savedSearch in
				guard let self else { return }
				SavedSearchStore.shared.save(savedSearch)
				self.markExpanded(SavedSearchesController.shared)
				self.dismissModalAndNavigate(
					from: hostingController,
					style: .revealDestinationUnderModal,
					applyUnderModal: { [weak self] in
						guard let self else { return }
						self.rebuildBackingStores { [weak self] in
							guard let self else { return }
							let savedItemID = SidebarItemIdentifier.smartFeed("\(LibrarySearchFeedDelegate.savedSearchPrefix)\(savedSearch.id.uuidString)")
							if let node = self.nodeFor(sidebarItemID: savedItemID),
							   let indexPath = self.indexPathFor(node) {
								self.selectSidebarItem(indexPath: indexPath, columnPolicy: .withoutAnimation)
							} else {
								self.selectArticle(nil, columnPolicy: .deferred)
								self.showColumn(.supplementary, policy: .withoutAnimation)
								self.setTimelineFeed(SmartFeed(delegate: LibrarySearchFeedDelegate(savedSearch: savedSearch)), animated: false)
							}
						}
					}
				)
			},
			onCancel: { [weak hostingController] in
				hostingController?.dismiss(animated: true)
			}
		)
		hostingController.rootView = AnyView(view)
		hostingController.modalPresentationStyle = .fullScreen
		presenter.present(hostingController, animated: true)
	}
}
