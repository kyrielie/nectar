//
//  ShareViewController.swift
//  NectarShareExtension
//
//  Lightweight iOS Share Extension that extracts shared URLs or text from the
//  host app (Safari, social apps, Notes, etc.) and hands them off to Nectar's
//  Add Links sheet via `nectar://smart-add?text=...`.
//

import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {

	private var didStartExtraction = false

	private let statusStack: UIStackView = {
		let stack = UIStackView()
		stack.axis = .vertical
		stack.alignment = .center
		stack.spacing = 12
		stack.translatesAutoresizingMaskIntoConstraints = false
		return stack
	}()

	private let spinner: UIActivityIndicatorView = {
		let indicator = UIActivityIndicatorView(style: .medium)
		indicator.hidesWhenStopped = true
		return indicator
	}()

	private let statusLabel: UILabel = {
		let label = UILabel()
		label.font = .preferredFont(forTextStyle: .subheadline)
		label.textColor = .secondaryLabel
		label.text = NSLocalizedString("Opening in Nectar…", comment: "Share Extension status message")
		return label
	}()

	override func viewDidLoad() {
		super.viewDidLoad()
		view.backgroundColor = .systemBackground

		statusStack.addArrangedSubview(spinner)
		statusStack.addArrangedSubview(statusLabel)
		view.addSubview(statusStack)

		NSLayoutConstraint.activate([
			statusStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
			statusStack.centerYAnchor.constraint(equalTo: view.centerYAnchor)
		])
		spinner.startAnimating()
	}

	override func viewDidAppear(_ animated: Bool) {
		super.viewDidAppear(animated)
		guard !didStartExtraction else { return }
		didStartExtraction = true

		Task { @MainActor [weak self] in
			await self?.extractAndHandoff()
		}
	}

	private func extractAndHandoff() async {
		let inputItems = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
		var collectedURLs: [URL] = []
		var collectedTexts: [String] = []

		for item in inputItems {
			if let attributedText = item.attributedContentText?.string, !attributedText.isEmpty {
				collectedTexts.append(attributedText)
			}
			for provider in item.attachments ?? [] {
				if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
				   let url = await loadURL(from: provider) {
					collectedURLs.append(url)
				} else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
						  let text = await loadText(from: provider) {
					collectedTexts.append(text)
				}
			}
		}

		guard let payload = ShareExtensionHandoff.normalizeSharedStrings(urls: collectedURLs, texts: collectedTexts) else {
			finishWithError(message: NSLocalizedString("No links found to add.", comment: "Share Extension empty payload message"), code: 1)
			return
		}
		guard let handoffURL = ShareExtensionHandoff.makeHandoffURL(for: payload) else {
			finishWithError(message: NSLocalizedString("Too many links selected to share at once. Paste them directly in Nectar's Add Links sheet.", comment: "Share Extension payload overflow message"), code: 2)
			return
		}

		openContainingApp(url: handoffURL)
	}

	private func loadURL(from provider: NSItemProvider) async -> URL? {
		await withCheckedContinuation { continuation in
			provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
				if let url = item as? URL {
					continuation.resume(returning: url)
				} else if let nsURL = item as? NSURL {
					continuation.resume(returning: nsURL as URL)
				} else if let string = item as? String, let url = URL(string: string) {
					continuation.resume(returning: url)
				} else {
					continuation.resume(returning: nil)
				}
			}
		}
	}

	private func loadText(from provider: NSItemProvider) async -> String? {
		await withCheckedContinuation { continuation in
			provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
				if let text = item as? String {
					continuation.resume(returning: text)
				} else if let attributed = item as? NSAttributedString {
					continuation.resume(returning: attributed.string)
				} else {
					continuation.resume(returning: nil)
				}
			}
		}
	}

	private func finishWithError(message: String, code: Int) {
		spinner.stopAnimating()
		statusLabel.text = message
		let error = NSError(
			domain: "com.kyrielie.nectar.ShareExtension",
			code: code,
			userInfo: [NSLocalizedDescriptionKey: message]
		)
		let alert = UIAlertController(
			title: NSLocalizedString("Unable to Share", comment: "Share Extension error alert title"),
			message: message,
			preferredStyle: .alert
		)
		alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "OK"), style: .default) { [weak self] _ in
			self?.extensionContext?.cancelRequest(withError: error)
		})
		present(alert, animated: true)
	}

	/// Opens the containing Nectar app via `UIApplication.open(_:options:completionHandler:)`
	/// discovered through the responder chain, which compiles cleanly under
	/// `APPLICATION_EXTENSION_API_ONLY = YES` and works on iOS 16 through iOS 18+.
	private func openContainingApp(url: URL) {
		typealias OpenURLCompletion = @convention(block) (Bool) -> Void
		typealias OpenURLIMP = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, OpenURLCompletion?) -> Void
		let selector = NSSelectorFromString("openURL:options:completionHandler:")

		var responder: UIResponder? = self
		while let current = responder {
			if current.responds(to: selector),
			   let method = class_getMethodImplementation(type(of: current), selector) {
				let openFunc = unsafeBitCast(method, to: OpenURLIMP.self)
				let completion: OpenURLCompletion = { [weak self] _ in
					DispatchQueue.main.async {
						self?.extensionContext?.completeRequest(returningItems: nil)
					}
				}
				openFunc(current, selector, url as NSURL, NSDictionary(), completion)
				return
			}
			responder = current.next
		}

		extensionContext?.completeRequest(returningItems: nil)
	}
}
