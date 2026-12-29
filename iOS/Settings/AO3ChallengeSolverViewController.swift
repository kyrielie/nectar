import AO3Kit
//
//  AO3ChallengeSolverViewController.swift
//  NetNewsWire-iOS
//
//  Nectar AO3 direct-reading support -- Cloudflare-challenge pass-through.
//
//  In-app WKWebView against a real, live AO3 search-results URL (the same
//  kind of URL AO3SearchResultsFetcher fetches headlessly). Mirrors
//  AO3LoginViewController's shape closely -- see that file's header
//  comment -- but captures a Cloudflare clearance cookie instead of a
//  login session, and detects success by content (no more challenge-page
//  markers in the rendered HTML) rather than by URL, since Cloudflare's
//  challenge resolves in place at the same URL rather than redirecting
//  elsewhere the way a successful AO3 login does.
//
//  This exists because a Cloudflare challenge is, by design, something
//  only a real browser executing real JS (and, for an interactive
//  Turnstile-style challenge, real touch input) can satisfy -- there's no
//  way to pass it from AO3SearchResultsFetcher's headless request, and
//  trying to fake one would defeat the point of showing this screen at
//  all. This screen doesn't do anything Cloudflare doesn't already expect
//  a browser to do; it just gives the person's own real browser session a
//  place to run inside the app, and hands the resulting cookie back to
//  the exact one-shot fetcher that needed it.
//

import UIKit
import WebKit
import Account

@MainActor protocol AO3ChallengeSolverViewControllerDelegate: AnyObject {
	/// Called once, either after the challenge clears (AO3ChallengeSessionStore
	/// already has the new cookie by the time this fires) or after the person
	/// taps Cancel. Callers should re-check AO3ChallengeSessionStore rather
	/// than assume success -- this single callback covers both outcomes,
	/// same as AO3LoginViewControllerDelegate.
	func ao3ChallengeSolverViewControllerDidFinish(_ viewController: AO3ChallengeSolverViewController)
}

final class AO3ChallengeSolverViewController: UIViewController {

	weak var delegate: AO3ChallengeSolverViewControllerDelegate?

	private var webView: WKWebView!
	private var didCaptureSession = false

	/// The AO3 URL to load -- normally the exact search-results URL that
	/// came back challenged, so the person is verifying against the actual
	/// page AO3SearchResultsFetcher needs, not just AO3's home page (which
	/// Cloudflare may gate independently, or not gate at all).
	private let challengeURL: URL

	/// Optional harvest callback (Workstream C, WKWebView HTML-harvest
	/// fallback): invoked with the already-cleared page's rendered HTML,
	/// once, right before `delegate?.ao3ChallengeSolverViewControllerDidFinish`.
	/// The Settings entrypoint (`AO3AccountSettingsView` /
	/// `AO3ChallengeSolverRepresentable`) keeps working unchanged since it
	/// simply doesn't pass this parameter -- cookie capture there stays
	/// the only side effect.
	private let onHTMLHarvested: ((String) -> Void)?

	init(challengeURL: URL, onHTMLHarvested: ((String) -> Void)? = nil) {
		self.challengeURL = challengeURL
		self.onHTMLHarvested = onHTMLHarvested
		super.init(nibName: nil, bundle: nil)
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	override func viewDidLoad() {
		super.viewDidLoad()

		title = NSLocalizedString("Verify Browser Access", comment: "AO3 Cloudflare challenge screen title")
		navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancelTapped))

		// Non-persistent, matching AO3LoginViewController: this screen
		// always starts clean, so success here always reflects this
		// attempt's own challenge, not a stale Cloudflare cookie left over
		// from a previous run of this same screen.
		let configuration = WKWebViewConfiguration()
		configuration.websiteDataStore = .nonPersistent()

		let webView = WKWebView(frame: .zero, configuration: configuration)
		webView.navigationDelegate = self
		webView.translatesAutoresizingMaskIntoConstraints = false
		view.addSubview(webView)
		self.webView = webView

		NSLayoutConstraint.activate([
			webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
			webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
			webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
			webView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
		])

		webView.load(URLRequest(url: challengeURL))
	}

	@objc private func cancelTapped() {
		delegate?.ao3ChallengeSolverViewControllerDidFinish(self)
	}
}

// MARK: - WKNavigationDelegate

extension AO3ChallengeSolverViewController {

	static func isAllowedNavigationURL(_ url: URL?) -> Bool {
		guard let url else {
			return false
		}
		guard let scheme = url.scheme?.lowercased() else {
			return false
		}
		return scheme == "http" || scheme == "https" || url.absoluteString.lowercased() == "about:blank"
	}

	static func shouldHarvest(url: URL?, html: String) -> Bool {
		guard let url, AO3Link.isAO3Host(url), !html.isEmpty else {
			return false
		}
		return !AO3CloudflareChallenge.isChallengePage(html)
	}
}

extension AO3ChallengeSolverViewController: WKNavigationDelegate {

	func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
		if Self.isAllowedNavigationURL(navigationAction.request.url) {
			decisionHandler(.allow)
		} else {
			decisionHandler(.cancel)
		}
	}

	func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
		guard !didCaptureSession else {
			return
		}
		guard let currentURL = webView.url, AO3Link.isAO3Host(currentURL) else {
			return
		}

		// A navigation finishing doesn't by itself mean the challenge
		// cleared -- the interstitial page itself "finishes loading" too,
		// before its own JS resolves and (for an automatic, non-interactive
		// challenge) silently reloads the same URL, or (for an interactive
		// one) waits on the person. Check the rendered document itself for
		// the same markers AO3SearchResultsFetcher's headless fetch checks
		// for -- only their absence means this is the real results page.
		webView.evaluateJavaScript("document.documentElement.outerHTML") { [weak self] result, _ in
			guard let self, let html = result as? String else {
				return
			}
			guard Self.shouldHarvest(url: webView.url, html: html) else {
				// Still on (or back on) the challenge page, or navigated off AO3 --
				// nothing to capture yet. Leave the screen up; either Cloudflare's own
				// JS will navigate again (triggering another didFinish) or
				// the person is still working through an interactive
				// challenge on screen.
				return
			}
			self.didCaptureSession = true
			self.captureSessionAndFinish(html: html)
		}
	}

	/// `html` is the already-evaluated `outerHTML` from `didFinish` above
	/// (threaded through rather than re-evaluating JS a second time).
	private func captureSessionAndFinish(html: String) {
		webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
			guard let self else {
				return
			}

			guard let cookieHeaderValue = AO3CookieCapture.headerValue(from: cookies) else {
				// Landed on a non-challenge page but got no AO3 cookies at all
				// -- treat as not actually cleared rather than storing an
				// empty session. Let the person try again.
				self.didCaptureSession = false
				return
			}

			AO3ChallengeSessionStore.saveSession(cookieHeaderValue: cookieHeaderValue)
			self.onHTMLHarvested?(html)
			self.delegate?.ao3ChallengeSolverViewControllerDidFinish(self)
		}
	}

	func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
		presentLoadError(error)
	}

	func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
		presentLoadError(error)
	}

	private func presentLoadError(_ error: Error) {
		let nsError = error as NSError
		guard !(nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled) else {
			return
		}
		guard presentedViewController == nil else {
			return
		}
		let alert = UIAlertController(
			title: NSLocalizedString("Couldn't Load Verification", comment: "AO3 challenge webview error title"),
			message: error.localizedDescription,
			preferredStyle: .alert
		)
		alert.addAction(UIAlertAction(title: NSLocalizedString("Retry", comment: "Retry loading AO3 challenge"), style: .default) { [weak self] _ in
			guard let self else { return }
			self.webView.load(URLRequest(url: self.challengeURL))
		})
		alert.addAction(UIAlertAction(title: NSLocalizedString("Dismiss", comment: "Dismiss"), style: .cancel))
		present(alert, animated: true)
	}
}
