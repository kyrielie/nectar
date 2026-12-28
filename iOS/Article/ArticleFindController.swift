//
//  ArticleFindController.swift
//  Nectar
//
//  Owns Find-in-Article search bar delegation, keyboard frame inset math,
//  and begin/end find presentation transitions for ArticleViewController.
//

import UIKit

public extension Notification.Name {
	static let FindInArticle = Notification.Name("FindInArticle")
	static let EndFindInArticle = Notification.Name("EndFindInArticle")
}

@MainActor
final class ArticleFindController: NSObject, SearchBarDelegate {

	private weak var hostView: UIView?
	private weak var searchBar: ArticleSearchBar?
	private weak var searchBarBottomConstraint: NSLayoutConstraint?
	private let navigationControllerProvider: () -> UINavigationController?
	private let currentWebViewControllerProvider: () -> WebViewController?

	init(
		hostView: UIView,
		searchBar: ArticleSearchBar,
		searchBarBottomConstraint: NSLayoutConstraint,
		navigationController: @escaping () -> UINavigationController?,
		currentWebViewController: @escaping () -> WebViewController?
	) {
		self.hostView = hostView
		self.searchBar = searchBar
		self.searchBarBottomConstraint = searchBarBottomConstraint
		self.navigationControllerProvider = navigationController
		self.currentWebViewControllerProvider = currentWebViewController
		super.init()
	}

	// MARK: - Pure Helpers

	nonisolated static func nextSelectedResult(current: UInt, total: UInt) -> UInt? {
		guard current < total else { return nil }
		return current + 1
	}

	nonisolated static func previousSelectedResult(current: UInt) -> UInt? {
		guard current > 1 else { return nil }
		return current - 1
	}

	nonisolated static func bottomInsetForKeyboard(
		safeAreaMaxY: CGFloat,
		keyboardMinY: CGFloat,
		searchBarHeight: CGFloat
	) -> (constraintConstant: CGFloat, webViewBottomInset: CGFloat) {
		let newHeight = safeAreaMaxY - keyboardMinY
		return (newHeight, newHeight + searchBarHeight + 10)
	}

	// MARK: - Lifecycle

	func beginFind() {
		guard let searchBar else { return }
		searchBar.isHidden = false
		navigationControllerProvider()?.setToolbarHidden(true, animated: true)
		currentWebViewControllerProvider()?.additionalSafeAreaInsets.bottom = searchBar.frame.height
		searchBar.becomeFirstResponder()
	}

	func endFind() {
		guard let searchBar else { return }
		searchBar.resignFirstResponder()
		searchBar.isHidden = true
		if AppDefaults.shared.logicalArticleFullscreenEnabled {
			navigationControllerProvider()?.setToolbarHidden(true, animated: true)
			currentWebViewControllerProvider()?.updateBottomSafeAreaForFullScreen()
		} else {
			navigationControllerProvider()?.setToolbarHidden(false, animated: true)
			currentWebViewControllerProvider()?.additionalSafeAreaInsets.bottom = 0
		}
		currentWebViewControllerProvider()?.endSearch()
	}

	func handleKeyboardWillChangeFrame(_ notification: Notification) {
		guard let searchBar,
			  !searchBar.isHidden,
			  let hostView,
			  let duration = notification.userInfo?[UIWindow.keyboardAnimationDurationUserInfoKey] as? Double,
			  let curveRaw = notification.userInfo?[UIWindow.keyboardAnimationCurveUserInfoKey] as? UInt,
			  let frame = notification.userInfo?[UIWindow.keyboardFrameEndUserInfoKey] as? CGRect else {
			return
		}

		let curve = UIView.AnimationOptions(rawValue: curveRaw)
		let insets = Self.bottomInsetForKeyboard(
			safeAreaMaxY: hostView.safeAreaLayoutGuide.layoutFrame.maxY,
			keyboardMinY: frame.minY,
			searchBarHeight: searchBar.frame.height
		)
		currentWebViewControllerProvider()?.additionalSafeAreaInsets.bottom = insets.webViewBottomInset
		searchBarBottomConstraint?.constant = insets.constraintConstant
		UIView.animate(withDuration: duration, delay: 0, options: curve, animations: {
			hostView.layoutIfNeeded()
		})
	}

	// MARK: - SearchBarDelegate

	func searchBar(_ searchBar: ArticleSearchBar, textDidChange searchText: String) {
		currentWebViewControllerProvider()?.searchText(searchText) { found in
			searchBar.resultsCount = found.count
			if let index = found.index {
				searchBar.selectedResult = index + 1
			}
		}
	}

	func doneWasPressed(_ searchBar: ArticleSearchBar) {
		NotificationCenter.default.post(name: .EndFindInArticle, object: nil)
	}

	func nextWasPressed(_ searchBar: ArticleSearchBar) {
		if let next = Self.nextSelectedResult(current: searchBar.selectedResult, total: searchBar.resultsCount) {
			currentWebViewControllerProvider()?.selectNextSearchResult()
			searchBar.selectedResult = next
		}
	}

	func previousWasPressed(_ searchBar: ArticleSearchBar) {
		if let previous = Self.previousSelectedResult(current: searchBar.selectedResult) {
			currentWebViewControllerProvider()?.selectPreviousSearchResult()
			searchBar.selectedResult = previous
		}
	}
}
