import AO3Kit
import ErrorLog
//
//  AO3AuthenticatedWebViewController.swift
//  NetNewsWire-iOS
//
//  Opens AO3 links using the AO3 user's Nectar login, if signed in --
//  see docs/ao3-authenticated-reading.md.
//
//  SFSafariViewController always uses the system's shared Safari
//  cookie jar, with no API to hand it a custom cookie store -- so an
//  AO3 session can never follow an in-app link tap into it. This is a
//  small, dedicated WKWebView-based browser instead, scoped to AO3
//  links opened in-app (WebViewController routes them here instead of
//  SFSafariViewController -- see AO3Link.isAO3Host(_:)).
//
//  Deliberately NOT wired to AO3SessionStore (the Settings > Sign In
//  to AO3 flow's captured session -- see AO3LoginViewController): that
//  store exists for AO3AuthenticatedFetcher's manual Cookie header
//  replay on plain URLSession requests, a different mechanism with a
//  different shape (a single Cookie-header string, not a cookie jar).
//  This view instead uses its own WKWebsiteDataStore, scoped to a
//  fixed identifier and persistent across launches -- WKWebView/WebKit
//  handle all Set-Cookie/session-cookie persistence for it
//  automatically, the same way any browser would, including a
//  "remember me" login performed directly inside this view. No cookie
//  reading, writing, or capturing code is needed here for that to
//  work.
//
//  The fixed identifier -- not WKWebsiteDataStore.default() -- keeps
//  this session isolated from the article-reading WKWebView elsewhere
//  in the app (WebViewController), which renders arbitrary feed/
//  article HTML+JS. That content shouldn't be able to reach a signed-
//  in AO3 session's cookies just by sharing a data store.
//
//  The one place the two sessions are tied together is an explicit
//  "Sign Out" in AO3AccountSettingsView, which also calls
//  clearBrowserData() below so signing out ends both. An automatic
//  session-ended event (AO3 rejecting the stored Cookie header) does
//  not touch this store, since that store holds its own session.
//

import UIKit
import WebKit
import Account

final class AO3AuthenticatedWebViewController: UIViewController {

	/// Fixed, not per-instance -- WKWebsiteDataStore(forIdentifier:) with
	/// a stable UUID is what makes this persistent across separate opens
	/// of this screen (and across app relaunches, since it's disk-backed
	/// the same way .default() is). Generating a fresh UUID per-open
	/// would create a new, empty store every time and defeat persistence
	/// entirely -- this must never become `UUID()`.
	private static let dataStoreIdentifier = UUID(uuidString: "8C6C7C7E-9A8B-4B2C-9C2E-2E6E9B7B9E4A")!

	/// iOS 16 has no identifier-scoped persistent store (`WKWebsiteDataStore(forIdentifier:)`
	/// is iOS 17+). Falling back to `.default()` would share cookies with the article reader's
	/// web views, which render arbitrary feed HTML and JS, so iOS 16 uses one app-lifetime
	/// non-persistent store instead: still isolated, shared across opens of this screen,
	/// but the AO3 browser sign-in is lost when the app relaunches.
	@MainActor private static let nonPersistentFallbackDataStore = WKWebsiteDataStore.nonPersistent()

	@MainActor private static func makeDataStore() -> WKWebsiteDataStore {
		if #available(iOS 17, *) {
			return WKWebsiteDataStore(forIdentifier: dataStoreIdentifier)
		}
		return nonPersistentFallbackDataStore
	}

	/// Removes everything this browser's persistent data store holds
	/// (cookies, local storage, caches), which signs the in-app AO3
	/// browser out. Called from AO3AccountSettingsView's explicit Sign Out.
	/// Reaches the same store through the same identifier the web view
	/// uses, so it works whether or not a browser screen is currently open.
	static func clearBrowserData() async {
		let dataStore = makeDataStore()
		await dataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
	}

	private var webView: WKWebView!
	private var progressObservation: NSKeyValueObservation?
	private var canGoBackObservation: NSKeyValueObservation?
	private var canGoForwardObservation: NSKeyValueObservation?
	private var backBarButtonItem: UIBarButtonItem!
	private var forwardBarButtonItem: UIBarButtonItem!

	private let initialURL: URL

	init(url: URL) {
		self.initialURL = url
		super.init(nibName: nil, bundle: nil)
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	override func viewDidLoad() {
		super.viewDidLoad()

		navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(doneTapped))

		let safariItem = UIBarButtonItem(image: UIImage(systemName: "safari"), style: .plain, target: self, action: #selector(openInSafariTapped))
		safariItem.accessibilityLabel = NSLocalizedString("Open in Safari", comment: "AO3 in-app browser open in Safari button")

		let forwardItem = UIBarButtonItem(image: UIImage(systemName: "chevron.forward"), style: .plain, target: self, action: #selector(goForwardTapped))
		forwardItem.accessibilityLabel = NSLocalizedString("Forward", comment: "AO3 in-app browser forward button")
		forwardItem.isEnabled = false
		self.forwardBarButtonItem = forwardItem

		let backItem = UIBarButtonItem(image: UIImage(systemName: "chevron.backward"), style: .plain, target: self, action: #selector(goBackTapped))
		backItem.accessibilityLabel = NSLocalizedString("Back", comment: "AO3 in-app browser back button")
		backItem.isEnabled = false
		self.backBarButtonItem = backItem

		navigationItem.rightBarButtonItems = [safariItem, forwardItem, backItem]

		let configuration = WKWebViewConfiguration()
		configuration.websiteDataStore = Self.makeDataStore()

		let webView = WKWebView(frame: .zero, configuration: configuration)
		webView.navigationDelegate = self
		webView.uiDelegate = self
		webView.translatesAutoresizingMaskIntoConstraints = false
		view.addSubview(webView)
		self.webView = webView

		NSLayoutConstraint.activate([
			webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
			webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
			webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
			webView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
		])

		// Mirrors the article reader's own titlebar behavior -- the page's
		// own <title> once known, a static fallback until then.
		title = NSLocalizedString("AO3", comment: "AO3 in-app browser fallback title")
		// KVO's observe(_:options:changeHandler:) closure is non-isolated
		// (fires synchronously off whatever thread the KVO change happens
		// on, in principle -- WKWebView's own `title` KVO only ever fires
		// on main in practice, but the closure's type doesn't know that),
		// so it can't touch either `webView.title` (WKWebView, like any
		// UIView subclass, is main-actor-isolated) or `self.title`
		// (UIViewController's own `title`) directly. DispatchQueue.main.async
		// hops back to the main actor to read and write both there --
		// deliberately not `Task { @MainActor in ... }`, which would make
		// the closure `@Sendable` and flag capturing the non-Sendable
		// `webView`/`self` in the first place; GCD's plain `() -> Void`
		// closure type predates Sendable checking and isn't held to it.
		progressObservation = webView.observe(\.title, options: [.new]) { [weak self] webView, _ in
			DispatchQueue.main.async {
				guard let newTitle = webView.title, !newTitle.isEmpty else { return }
				self?.title = newTitle
			}
		}
		canGoBackObservation = webView.observe(\.canGoBack, options: [.new]) { [weak self] webView, _ in
			DispatchQueue.main.async {
				self?.backBarButtonItem.isEnabled = webView.canGoBack
			}
		}
		canGoForwardObservation = webView.observe(\.canGoForward, options: [.new]) { [weak self] webView, _ in
			DispatchQueue.main.async {
				self?.forwardBarButtonItem.isEnabled = webView.canGoForward
			}
		}

		webView.load(URLRequest(url: initialURL))
	}

	@objc private func doneTapped() {
		dismiss(animated: true)
	}

	@objc private func goBackTapped() {
		webView.goBack()
	}

	@objc private func goForwardTapped() {
		webView.goForward()
	}

	@objc private func openInSafariTapped() {
		// Escape hatch mirroring what SFSafariViewController gave for
		// free -- this hands off to the system browser, not this
		// screen's own persistent session (there's no API to carry a
		// WKWebsiteDataStore's cookies into Safari.app).
		let url = webView.url ?? initialURL
		guard Self.isAllowedBrowserURL(url) else {
			return
		}
		UIApplication.shared.open(url, options: [:])
	}

	static func isAllowedBrowserURL(_ url: URL) -> Bool {
		guard let scheme = url.scheme?.lowercased() else {
			return false
		}
		return scheme == "http" || scheme == "https"
	}
}

extension AO3AuthenticatedWebViewController: WKUIDelegate {

	func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
		if navigationAction.targetFrame == nil,
		   let url = navigationAction.request.url,
		   Self.isAllowedBrowserURL(url) {
			webView.load(navigationAction.request)
		}
		return nil
	}
}

extension AO3AuthenticatedWebViewController: WKNavigationDelegate {

	func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
		if let url = navigationAction.request.url,
		   Self.isAllowedBrowserURL(url) || url.absoluteString.lowercased() == "about:blank" {
			decisionHandler(.allow)
		} else {
			decisionHandler(.cancel)
		}
	}

	func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
		presentLoadError(error)
	}

	func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
		presentLoadError(error)
	}

	private func presentLoadError(_ error: Error) {
		// (NSURLErrorDomain, -999) is a benign cancellation (e.g. a second
		// load starting before the first finishes) -- not worth an alert.
		let nsError = error as NSError
		guard !(nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled) else {
			return
		}
		ErrorLogNotification.post(sourceName: "AO3", sourceID: .ao3, operation: "Loading AO3 web page", error: error)
		guard presentedViewController == nil else {
			return
		}
		let alert = UIAlertController(title: NSLocalizedString("Couldn't Load Page", comment: "AO3 in-app browser load error title"), message: error.localizedDescription, preferredStyle: .alert)
		alert.addAction(.init(title: NSLocalizedString("Dismiss", comment: "Dismiss"), style: .cancel, handler: nil))
		present(alert, animated: true)
	}
}
