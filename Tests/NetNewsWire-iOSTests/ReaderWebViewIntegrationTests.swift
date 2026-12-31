//
//  ReaderWebViewIntegrationTests.swift
//  NetNewsWire-iOSTests
//
//  Live simulator WKWebView integration tests exercising real reader scripts
//  (main_ios.js, annotations.js, core.css, and scrollRestoreUserScript) for
//  TOC chapter jumps, scroll-restore cancellation, same-document anchor jumps,
//  Find-in-page scrolling, scroll-to-top/bottom bounds, and ephemeral text
//  replacement isolation.
//

import Testing
import Foundation
import UIKit
import WebKit
@testable import Nectar

@MainActor
@Suite("ReaderWebViewIntegration", .serialized)
struct ReaderWebViewIntegrationTests {

	@MainActor
	private final class NavigationWaiter: NSObject, WKNavigationDelegate {
		private var continuation: CheckedContinuation<Void, Error>?

		func waitForFinish() async throws {
			try await withCheckedThrowingContinuation { cont in
				self.continuation = cont
			}
		}

		func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
			continuation?.resume()
			continuation = nil
		}

		func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
			continuation?.resume(throwing: error)
			continuation = nil
		}

		func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
			continuation?.resume(throwing: error)
			continuation = nil
		}
	}

	private static func encodeBase64JSON(_ dict: [String: Any]) throws -> String {
		let data = try JSONSerialization.data(withJSONObject: dict)
		return data.base64EncodedString()
	}

	private static func loadCoreCSS() -> String {
		if let url = Bundle.main.url(forResource: "core", withExtension: "css"),
		   let css = try? String(contentsOf: url, encoding: .utf8) {
			return css
		}
		return "html, body { overflow-x: hidden; margin: 0; padding: 0; }"
	}

	private static func multiChapterHTML() -> String {
		let css = loadCoreCSS()
		let filler = "<p style='height: 300px; margin: 0 0 20px 0;'>Filler paragraph for scroll height.</p>"
		let chapterBody = String(repeating: filler, count: 5)
		return """
		<!doctype html>
		<html>
		<head>
			<meta name="viewport" content="width=device-width, initial-scale=1.0">
			<style>
				\(css)
				body { font-size: 18px; line-height: 1.5; }
				h2.heading { margin: 24px 0 12px 0; }
			</style>
		</head>
		<body>
			<article>
				<div class="articleTitle"><h1>Multi-Chapter Test Work</h1></div>
				<div class="articleBody">
					<div id="workskin">
						<div class="chapter preface group"><h2 class="heading">Chapter 1</h2></div>
						<div class="userstuff"><p>Hello (Y/N), welcome to Chapter 1.</p>\(chapterBody)</div>
						<div class="chapter preface group"><h2 class="heading">Chapter 2</h2></div>
						<div class="userstuff"><p>Chapter 2 opening.</p>\(chapterBody)</div>
						<div class="chapter preface group"><h2 class="heading">Chapter 3</h2></div>
						<div class="userstuff"><p>Chapter 3 opening.</p>\(chapterBody)</div>
						<div class="chapter preface group"><h2 class="heading">Chapter 4</h2></div>
						<div class="userstuff"><p>Chapter 4 target needle phrase.</p>\(chapterBody)</div>
						<div class="chapter preface group"><h2 class="heading">Chapter 5</h2></div>
						<div class="userstuff"><p>Chapter 5 second needle phrase.</p>\(chapterBody)<p id="end-notes">End notes section.</p></div>
					</div>
				</div>
			</article>
		</body>
		</html>
		"""
	}

	private static func makeHostedWebView(windowScrollY: Int, generation: Int = 1) async throws -> (window: UIWindow, webView: WKWebView) {
		let frame = CGRect(x: 0, y: 0, width: 390, height: 844)
		let window = UIWindow(frame: frame)
		let config = WKWebViewConfiguration()
		config.websiteDataStore = .nonPersistent()
		let webView = WKWebView(frame: frame, configuration: config)
		window.addSubview(webView)
		window.isHidden = false
		webView.layoutIfNeeded()

		WebViewConfiguration.installArticleScripts(in: webView, windowScrollY: windowScrollY, generation: generation)

		let waiter = NavigationWaiter()
		webView.navigationDelegate = waiter
		webView.loadHTMLString(multiChapterHTML(), baseURL: nil)
		try await waiter.waitForFinish()
		return (window, webView)
	}

	private static func readScrollY(_ webView: WKWebView) async throws -> Double {
		let value = try await webView.evaluateJavaScript("window.scrollY")
		return (value as? NSNumber)?.doubleValue ?? 0
	}

	@Test("TOC scrollToHeading jumps to an arbitrary chapter in a real WKWebView with core.css")
	func tocJumpLandsOnArbitraryChapter() async throws {
		let (window, webView) = try await Self.makeHostedWebView(windowScrollY: 0)
		defer { window.isHidden = true }

		// Wait past scrollRestoreUserScript's 250ms quiet period so restore has settled.
		try await Task.sleep(nanoseconds: 400_000_000)

		let targetTop = try #require(
			(try await webView.evaluateJavaScript(
				"(() => { const h = document.querySelectorAll('#workskin > .chapter.preface.group > h2.heading')[3]; return h.getBoundingClientRect().top + window.scrollY; })()"
			) as? NSNumber)?.doubleValue
		)
		#expect(targetTop > 2000)

		// tocIndex 4 = Chapter 4 (index 0 is h1 title, 1..5 are Chapters 1..5)
		let encoded = try Self.encodeBase64JSON(["tocIndex": 4])
		_ = try await webView.evaluateJavaScript("scrollToHeading(\"\(encoded)\")")
		try await Task.sleep(nanoseconds: 100_000_000)

		let actualScrollY = try await Self.readScrollY(webView)
		#expect(abs(actualScrollY - targetTop) < 120, "Expected scrollY near Chapter 4 (\(targetTop)), got \(actualScrollY)")
	}

	@Test("Early TOC jump without prior touchstart is not snapped back by scrollRestoreUserScript")
	func earlyTOCJumpIsNotRevertedByScrollRestore() async throws {
		let (window, webView) = try await Self.makeHostedWebView(windowScrollY: 300)
		defer { window.isHidden = true }

		let targetTop = try #require(
			(try await webView.evaluateJavaScript(
				"(() => { const h = document.querySelectorAll('#workskin > .chapter.preface.group > h2.heading')[4]; return h.getBoundingClientRect().top + window.scrollY; })()"
			) as? NSNumber)?.doubleValue
		)
		#expect(targetTop > 3000)

		// Jump immediately after didFinish without any touchstart event.
		let encoded = try Self.encodeBase64JSON(["tocIndex": 5])
		_ = try await webView.evaluateJavaScript("scrollToHeading(\"\(encoded)\")")

		// Wait past scrollRestoreUserScript's 250ms settle timer.
		try await Task.sleep(nanoseconds: 450_000_000)

		let actualScrollY = try await Self.readScrollY(webView)
		#expect(abs(actualScrollY - targetTop) < 150, "TOC jump was pulled back (expected near \(targetTop), got \(actualScrollY))")
	}

	@Test("scrollToAnchor and scrollToWindowY jump to fragment and return cleanly")
	func anchorJumpAndScrollBack() async throws {
		let (window, webView) = try await Self.makeHostedWebView(windowScrollY: 0)
		defer { window.isHidden = true }
		try await Task.sleep(nanoseconds: 400_000_000)

		let anchorArg = try Self.encodeBase64JSON(["id": "end-notes"])
		let found = try await webView.evaluateJavaScript("scrollToAnchor(\"\(anchorArg)\")") as? Bool
		#expect(found == true)
		try await Task.sleep(nanoseconds: 100_000_000)

		let afterAnchorY = try await Self.readScrollY(webView)
		#expect(afterAnchorY > 2500)

		let backArg = try Self.encodeBase64JSON(["y": 150])
		_ = try await webView.evaluateJavaScript("scrollToWindowY(\"\(backArg)\")")
		try await Task.sleep(nanoseconds: 100_000_000)

		let afterBackY = try await Self.readScrollY(webView)
		#expect(abs(afterBackY - 150) < 40)
	}

	@Test("updateFind and selectNextResult scroll to off-screen matches in real WKWebView")
	func findInPageScrollsToOffscreenMatches() async throws {
		let (window, webView) = try await Self.makeHostedWebView(windowScrollY: 0)
		defer { window.isHidden = true }
		try await Task.sleep(nanoseconds: 400_000_000)

		let findArg = try Self.encodeBase64JSON(["text": "needle phrase", "caseSensitive": false, "regex": false])
		_ = try await webView.evaluateJavaScript("updateFind(\"\(findArg)\")")
		try await Task.sleep(nanoseconds: 100_000_000)

		let firstMatchY = try await Self.readScrollY(webView)
		#expect(firstMatchY > 1500, "Expected Find to scroll to Chapter 4 match, got \(firstMatchY)")

		let emptyArg = try Self.encodeBase64JSON([:])
		_ = try await webView.evaluateJavaScript("selectNextResult(\"\(emptyArg)\")")
		try await Task.sleep(nanoseconds: 100_000_000)

		let secondMatchY = try await Self.readScrollY(webView)
		#expect(secondMatchY > firstMatchY + 500, "Expected selectNextResult to advance to Chapter 5 match")
	}

	@Test("scrollToBottom and scrollToTop jump to document bounds in live WKWebView")
	func scrollToBottomAndTopReachDocumentBounds() async throws {
		let (window, webView) = try await Self.makeHostedWebView(windowScrollY: 0)
		defer { window.isHidden = true }
		try await Task.sleep(nanoseconds: 400_000_000)

		let scrollHeight = try #require(
			(try await webView.evaluateJavaScript("document.body.scrollHeight") as? NSNumber)?.doubleValue
		)
		let innerHeight = try #require(
			(try await webView.evaluateJavaScript("window.innerHeight") as? NSNumber)?.doubleValue
		)
		#expect(scrollHeight > innerHeight + 2000)

		_ = try await webView.evaluateJavaScript("window.scrollTo({ top: document.body.scrollHeight, behavior: 'instant' });")
		try await Task.sleep(nanoseconds: 100_000_000)

		let bottomY = try await Self.readScrollY(webView)
		let expectedMaxY = scrollHeight - innerHeight
		#expect(abs(bottomY - expectedMaxY) < 120, "Expected bottom scroll near \(expectedMaxY), got \(bottomY)")

		_ = try await webView.evaluateJavaScript("window.scrollTo({ top: 0, behavior: 'instant' });")
		try await Task.sleep(nanoseconds: 100_000_000)

		let topY = try await Self.readScrollY(webView)
		#expect(topY < 10, "Expected top scroll near 0, got \(topY)")
	}

	@Test("Ephemeral text replacement applies and reverts cleanly in live WKWebView DOM")
	func ephemeralTextReplacementRoundTrip() async throws {
		let (window, webView) = try await Self.makeHostedWebView(windowScrollY: 0)
		defer { window.isHidden = true }

		let offsetValue = try #require(
			(try await webView.evaluateJavaScript(
				"document.querySelector('.articleBody').textContent.indexOf('(Y/N)')"
			) as? NSNumber)?.intValue
		)
		#expect(offsetValue >= 0)

		let payload = try JSONSerialization.data(withJSONObject: [[
			"startOffset": offsetValue,
			"endOffset": offsetValue + 5,
			"replacementText": "Alexander"
		]]).base64EncodedString()

		let applied = (try await webView.evaluateJavaScript("Annotations.applyEphemeralReplacementsEncoded(\"\(payload)\")") as? NSNumber)?.intValue
		#expect(applied == 1)

		let replacedText = try await webView.evaluateJavaScript("document.querySelector('.articleBody .userstuff p').textContent") as? String
		#expect(replacedText == "Hello Alexander, welcome to Chapter 1.")

		let reverted = (try await webView.evaluateJavaScript("Annotations.revertEphemeralReplacements()") as? NSNumber)?.intValue
		#expect(reverted == 1)

		let restoredText = try await webView.evaluateJavaScript("document.querySelector('.articleBody .userstuff p').textContent") as? String
		#expect(restoredText == "Hello (Y/N), welcome to Chapter 1.")
	}

	@Test("Vanilla dark nnwtheme without ao3 variables auto-adapts preface, cards, and disabled nav")
	func vanillaDarkThemeAutoAdaptsNectarElements() async throws {
		let frame = CGRect(x: 0, y: 0, width: 390, height: 844)
		let window = UIWindow(frame: frame)
		let config = WKWebViewConfiguration()
		config.websiteDataStore = .nonPersistent()
		let webView = WKWebView(frame: frame, configuration: config)
		window.addSubview(webView)
		window.isHidden = false
		defer { window.isHidden = true }

		let css = Self.loadCoreCSS()
		let html = """
		<!doctype html>
		<html>
		<head>
			<style>
				\(css)
				body { background-color: #111111; color: #eeeeee; }
			</style>
		</head>
		<body>
			<div id="ao3Preface" class="ao3Preface"><dl class="tags"><dt>Rating:</dt><dd>General</dd></dl></div>
			<div class="ao3ChapterFetchNotice"><p>Stub</p><a class="nectarButton ao3ChapterFetchButton" href="nectar-ao3-fetch://fetch">Fetch</a></div>
			<div class="ao3ChapterCommentBox"><a class="nectarButton ao3ChapterCommentButton" href="#comments">Comment</a></div>
			<div id="ao3SeriesFooter"><div class="ao3SeriesFooterEntry"><span class="ao3SeriesFooterName">Part 1</span><span class="ao3SeriesFooterLinks"><span class="ao3SeriesNavDisabled">Previous</span></span></div></div>
		</body>
		</html>
		"""

		let waiter = NavigationWaiter()
		webView.navigationDelegate = waiter
		webView.loadHTMLString(html, baseURL: nil)
		try await waiter.waitForFinish()

		let probeJS = """
		(() => {
			const redChannel = (str) => {
				const rgbMatch = /rgba?\\(\\s*(\\d+(?:\\.\\d+)?)/.exec(str || "");
				if (rgbMatch) {
					return parseFloat(rgbMatch[1]);
				}
				const srgbMatch = /color\\(srgb\\s+(\\d+(?:\\.\\d+)?)/.exec(str || "");
				if (srgbMatch) {
					return parseFloat(srgbMatch[1]) * 255;
				}
				return -1;
			};
			const prefaceBorder = getComputedStyle(document.getElementById("ao3Preface")).borderBottomColor;
			const footerBg = getComputedStyle(document.querySelector(".ao3SeriesFooterEntry")).backgroundColor;
			const commentBg = getComputedStyle(document.querySelector(".ao3ChapterCommentBox")).backgroundColor;
			const disabledColor = getComputedStyle(document.querySelector(".ao3SeriesNavDisabled")).color;
			return [redChannel(prefaceBorder), redChannel(footerBg), redChannel(commentBg), redChannel(disabledColor)];
		})()
		"""
		let channels = try #require(try await webView.evaluateJavaScript(probeJS) as? [NSNumber]).map(\.doubleValue)
		#expect(channels.count == 4)
		#expect(channels[0] > 180, "Expected light-tinted preface border on dark theme, got red=\(channels[0])")
		#expect(channels[1] > 180, "Expected light-tinted series footer card on dark theme, got red=\(channels[1])")
		#expect(channels[2] > 180, "Expected light-tinted comment box on dark theme, got red=\(channels[2])")
		#expect(channels[3] > 180, "Expected light muted disabled nav label on dark theme, got red=\(channels[3])")
	}
}
