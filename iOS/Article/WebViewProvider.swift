//
//  WebViewProvider.swift
//  NetNewsWire-iOS
//
//  Created by Maurice Parker on 9/21/19.
//  Copyright © 2019 Ranchero Software. All rights reserved.
//

import Foundation
import os
import WebKit

/// WKWebView has an awful behavior of a flash to white on first load when in dark mode.
/// Keep a main-actor pool of WebViews where we have already done a trivial load so that by
/// the time we need them in the UI, they are past the flash-to-white part of their lifecycle.
@MainActor final class WebViewPool {

	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.nectar", category: "WebViewPool")
	private static let minimumPoolDepth = 1

	private let articleIconSchemeHandler: ArticleIconSchemeHandler
	private var pool: [PreloadedWebView] = []
	private let observerBag = ObserverBag()

	init(coordinator: SceneCoordinator) {
		articleIconSchemeHandler = ArticleIconSchemeHandler(coordinator: coordinator)
		replenishQueueIfNeeded()
		observerBag.observe(name: UIApplication.didReceiveMemoryWarningNotification) { [weak self] _ in
			Task { @MainActor in
				self?.evictPool()
			}
		}
		observerBag.observe(name: UIApplication.didEnterBackgroundNotification) { [weak self] _ in
			Task { @MainActor in
				self?.evictPool()
			}
		}
	}

	func evictPool() {
		pool.removeAll()
	}

	func replenishQueueIfNeeded() {
		while pool.count < Self.minimumPoolDepth {
			let webView = PreloadedWebView(articleIconSchemeHandler: articleIconSchemeHandler)
			webView.preload()
			pool.insert(webView, at: 0)
		}
	}

	func dequeueWebView(completion: @escaping (PreloadedWebView) -> Void) {
		let webView: PreloadedWebView
		if let preloaded = pool.popLast() {
			if !preloaded.isPreloadReady {
				preloaded.prepareForImmediateLoad()
			}
			webView = preloaded
		} else {
			Self.logger.debug("Creating PreloadedWebView on demand; pool has run dry.")
			let onDemand = PreloadedWebView(articleIconSchemeHandler: articleIconSchemeHandler)
			onDemand.prepareForImmediateLoad()
			webView = onDemand
		}
		completion(webView)
		replenishQueueIfNeeded()
	}

}

typealias WebViewProvider = WebViewPool
