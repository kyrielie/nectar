//
//  WebViewFullscreenKeeperTests.swift
//  NetNewsWire-iOSTests
//

import Foundation
import Testing
import WebKit
@testable import Nectar

@Suite
struct WebViewFullscreenKeeperTests {

	@MainActor
	@Test func retainsWebViewDuringFullscreenAndReleasesWhenNotInFullscreen() {
		let keeper = WebViewFullscreenKeeper()
		let webView = WKWebView(frame: .zero)

		#expect(!keeper.isRetaining(webView))

		keeper.updateRetention(for: webView, state: .enteringFullscreen)
		#expect(keeper.isRetaining(webView))

		keeper.updateRetention(for: webView, state: .inFullscreen)
		#expect(keeper.isRetaining(webView))

		keeper.updateRetention(for: webView, state: .exitingFullscreen)
		#expect(keeper.isRetaining(webView))

		keeper.updateRetention(for: webView, state: .notInFullscreen)
		#expect(!keeper.isRetaining(webView))
	}

	@MainActor
	@Test func extractMediaSourceURLsFindsVideoAudioAndSourceElements() {
		let base = URL(string: "https://example.com/posts/1/")
		let html = """
		<article>
			<video src="/media/clip.mp4" controls>
				<source src="https://cdn.example.com/clip.webm" type="video/webm">
			</video>
			<audio src='audio/track.mp3'></audio>
			<a href="https://example.com/link">Link</a>
		</article>
		"""

		let urls = WebViewController.extractMediaSourceURLs(from: html, baseURL: base)
		#expect(urls.contains(URL(string: "https://example.com/media/clip.mp4")!))
		#expect(urls.contains(URL(string: "https://cdn.example.com/clip.webm")!))
		#expect(urls.contains(URL(string: "https://example.com/posts/1/audio/track.mp3")!))
		#expect(!urls.contains(URL(string: "https://example.com/link")!))
	}
}
