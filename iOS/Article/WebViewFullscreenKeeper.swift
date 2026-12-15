//
//  WebViewFullscreenKeeper.swift
//  NetNewsWire-iOS
//
//  Retains any WKWebView while it is entering, in, or exiting element
//  fullscreen so WebKit does not hit a RELEASE_ASSERT in
//  WebFullScreenManagerProxy if the view deallocates mid-transition.
//

import Foundation
import WebKit

@MainActor
final class WebViewFullscreenKeeper {
	static let shared = WebViewFullscreenKeeper()

	private var retainedWebViews = Set<WKWebView>()

	init() {}

	func updateRetention(for webView: WKWebView, state: WKWebView.FullscreenState) {
		if state == .notInFullscreen {
			retainedWebViews.remove(webView)
		} else {
			retainedWebViews.insert(webView)
		}
	}

	func isRetaining(_ webView: WKWebView) -> Bool {
		retainedWebViews.contains(webView)
	}

	func release(_ webView: WKWebView) {
		retainedWebViews.remove(webView)
	}
}
