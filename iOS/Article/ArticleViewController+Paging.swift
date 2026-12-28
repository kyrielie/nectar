//
//  ArticleViewController+Paging.swift
//  Nectar
//

import UIKit
import Articles

// MARK: UIPageViewControllerDataSource

extension ArticleViewController: UIPageViewControllerDataSource {

	func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
		guard let webViewController = viewController as? WebViewController,
			let currentArticle = webViewController.article,
			let article = coordinator.findPrevArticle(currentArticle) else {
			return nil
		}
		return createWebViewController(article)
	}

	func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
		guard let webViewController = viewController as? WebViewController,
			let currentArticle = webViewController.article,
			let article = coordinator.findNextArticle(currentArticle) else {
			return nil
		}
		return createWebViewController(article)
	}

}

// MARK: UIPageViewControllerDelegate

extension ArticleViewController: UIPageViewControllerDelegate {

	func pageViewController(_ pageViewController: UIPageViewController, willTransitionTo pendingViewControllers: [UIViewController]) {
		isPageTransitionInProgress = true
	}

	func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
		isPageTransitionInProgress = false

		if let pending = pendingSetViewController {
			pendingSetViewController = nil
			pageViewController.setViewControllers([pending], direction: .forward, animated: false, completion: nil)
		}

		guard finished, completed else { return }
		guard let article = currentWebViewController?.article else { return }

		syncLastKnownNeighborArticleIDs(for: article)
		coordinator.selectArticle(article, animations: [.select, .scroll, .navigation])

		for viewController in previousViewControllers {
			if let webViewController = viewController as? WebViewController {
				webViewController.stopWebViewActivity()
			}
		}
	}
}

// MARK: UIGestureRecognizerDelegate

extension ArticleViewController {

	nonisolated static let leftEdgeBackSwipeDeadZoneWidth: CGFloat = 40

	nonisolated static func shouldBlockLeftEdgePaging(touchX: CGFloat, backSwipeEnabled: Bool, gesturesLocked: Bool) -> Bool {
		backSwipeEnabled && !gesturesLocked && touchX <= leftEdgeBackSwipeDeadZoneWidth
	}

	func refreshPageViewControllerNeighborsIfNeeded() {
		guard isViewLoaded,
			let coordinator,
			let controller = currentWebViewController,
			let currentArticle = controller.article else {
			return
		}
		let prevID = coordinator.findPrevArticle(currentArticle)?.articleID
		let nextID = coordinator.findNextArticle(currentArticle)?.articleID
		guard prevID != lastKnownPrevArticleID || nextID != lastKnownNextArticleID else {
			return
		}
		lastKnownPrevArticleID = prevID
		lastKnownNextArticleID = nextID

		if isPageTransitionInProgress {
			pendingSetViewController = controller
		} else {
			DispatchQueue.main.async { [weak self] in
				guard let self, let current = self.currentWebViewController, current === controller else {
					return
				}
				if self.isPageTransitionInProgress {
					self.pendingSetViewController = current
				} else {
					self.pageViewController.setViewControllers([current], direction: .forward, animated: false, completion: nil)
				}
			}
		}
		updateUI()
	}

	func syncLastKnownNeighborArticleIDs(for article: Article?) {
		guard let article, let coordinator else {
			lastKnownPrevArticleID = nil
			lastKnownNextArticleID = nil
			return
		}
		lastKnownPrevArticleID = coordinator.findPrevArticle(article)?.articleID
		lastKnownNextArticleID = coordinator.findNextArticle(article)?.articleID
	}

}

extension ArticleViewController: UIGestureRecognizerDelegate {

	func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
		// This gates the extra edge-detection pan added to
		// pageViewController.scrollViewInsidePageControl in viewDidLoad, used only
		// to prevent simultaneous interactive back-swipe + page-back at the left edge.
		// When back-swipe is disabled or gestures are locked, do not claim left-edge
		// touches so swiping from the left edge can still page to the previous article.
		if gestureRecognizer === leftEdgePagingBlockerGesture {
			let point = gestureRecognizer.location(in: nil)
			return Self.shouldBlockLeftEdgePaging(
				touchX: point.x,
				backSwipeEnabled: AppDefaults.shared.articleBackSwipeEnabled,
				gesturesLocked: coordinator?.isArticleGesturesLocked ?? false
			)
		}
		return true
	}

	func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
		guard gestureRecognizer === leftEdgePagingBlockerGesture else {
			return false
		}
		let point = gestureRecognizer.location(in: nil)
		return !Self.shouldBlockLeftEdgePaging(
			touchX: point.x,
			backSwipeEnabled: AppDefaults.shared.articleBackSwipeEnabled,
			gesturesLocked: coordinator?.isArticleGesturesLocked ?? false
		)
	}

	// Tap-passthrough with an exclusion zone: the nav-bar tap gesture added in
	// configureNavigationBarTapGestureIfNeeded(on:) covers the whole bar, so
	// this rejects touches that fall over the back button or the visible right
	// bar button items and lets those controls handle them instead. Both
	// exclusion widths below are estimates, not measured -- same category of
	// approximation the old titleView <= 150pt cap already was, just now
	// correctly tracking button count instead of a fixed number:
	//   - trailing: 44pt per visible right bar button item, matching the
	//     standard system tap-target width used elsewhere in the app.
	//   - leading: a conservative 80pt constant for the back button. Its actual
	//     width varies with chevron-only vs. chevron+label, which depends on
	//     the previous screen's title and available space, and there's no
	//     public API to read its real frame.
	// If bug 5 turns out to be a hit-testing problem (the gesture never
	// receiving touches at all) rather than an undersized tap zone, this
	// change won't fix that on its own -- but it removes titleView layout as a
	// variable, which was one of the two live hypotheses in that
	// investigation. isFullScreenAvailable (and this whole flow) is
	// phone-only, so no iPad-specific exclusion logic is needed here.
	func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
		guard gestureRecognizer === navigationBarTapGesture else {
			return true
		}
		// Same parentNavController resolution used in viewDidAppear/
		// configureNavigationBarTapGestureIfNeeded(on:): this is the nav bar the
		// gesture was actually installed on.
		guard let parentNavController = navigationController?.parent as? UINavigationController else {
			return true
		}
		let navigationBar = parentNavController.navigationBar

		let location = touch.location(in: navigationBar)

		let backButtonExclusionWidth: CGFloat = 80
		if location.x < backButtonExclusionWidth {
			return false
		}

		let perButtonWidth: CGFloat = 44
		let rightButtonCount = navigationItem.rightBarButtonItems?.count ?? 0
		let trailingExclusionWidth = CGFloat(rightButtonCount) * perButtonWidth
		if location.x > navigationBar.bounds.width - trailingExclusionWidth {
			return false
		}

		return true
	}

}
