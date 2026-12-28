//
//  WebViewController+Progress.swift
//  NetNewsWire-iOS
//
//  Thin UIScrollViewDelegate and scroll-action forwarding to ReaderProgressCoordinator.
//

import UIKit

extension WebViewController: UIScrollViewDelegate {

	public func scrollViewDidScroll(_ scrollView: UIScrollView) {
		let scrollY = Int(max(0, scrollView.contentOffset.y + scrollView.adjustedContentInset.top))
		progressCoordinator.handleDidScroll(
			scrollY: scrollY,
			scrollHeight: Double(scrollView.contentSize.height),
			viewportHeight: Double(scrollView.bounds.height)
		)
	}

	public func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
		if !decelerate {
			progressCoordinator.scheduleScrollPositionSave()
		}
	}

	public func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
		progressCoordinator.scheduleScrollPositionSave()
	}

	public func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
		progressCoordinator.scheduleScrollPositionSave()
	}

	func flushLastKnownScrollState(useBackgroundTask: Bool = false) {
		progressCoordinator.flushLastKnownScrollState(useBackgroundTask: useBackgroundTask)
	}

	func handleSameDocumentAnchor(_ url: URL) {
		progressCoordinator.handleSameDocumentAnchor(url)
	}

	func scrollToHeading(tocIndex: Int) {
		progressCoordinator.scrollToHeading(tocIndex: tocIndex)
	}

	func scrollBack() {
		progressCoordinator.scrollBack()
	}

	var isScrollBackAvailable: Bool {
		progressCoordinator.isScrollBackAvailable
	}

	func scrollToTop() {
		progressCoordinator.scrollToTop()
	}

	func scrollToBottom() {
		progressCoordinator.scrollToBottom()
	}
}
