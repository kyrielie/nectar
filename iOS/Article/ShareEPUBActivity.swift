//
//  ShareEPUBActivity.swift
//  Nectar
//
//  Custom UIActivity that exports the current work as a Standard Ebooks & AO3
//  compliant EPUB 3.3 book, presenting the system share sheet (AirDrop, Books, Kindle, Files).
//

import UIKit
import Articles
import Account
import ErrorLog

final class ShareEPUBActivity: UIActivity, @unchecked Sendable {

	private let article: Article?
	private let account: Account?
	private weak var presentingViewController: UIViewController?

	init(article: Article?, account: Account?, presentingViewController: UIViewController? = nil) {
		self.article = article
		self.account = account
		self.presentingViewController = presentingViewController
		super.init()
	}

	override var activityTitle: String? {
		return NSLocalizedString("Export as EPUB", comment: "Export work as EPUB file")
	}

	override var activityImage: UIImage? {
		return UIImage(systemName: "book.pages", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .regular))
	}

	override var activityType: UIActivity.ActivityType? {
		return UIActivity.ActivityType(rawValue: "com.kyrielie.Nectar.exportEPUB")
	}

	override static var activityCategory: UIActivity.Category {
		return .action
	}

	override func canPerform(withActivityItems activityItems: [Any]) -> Bool {
		return article != nil
	}

	override func prepare(withActivityItems activityItems: [Any]) {
		// Target article and account captured at init time
	}

	override func perform() {
		MainActor.assumeIsolated {
			performOnMainActor()
		}
	}

	@MainActor
	private func performOnMainActor() {
		guard let article else {
			activityDidFinish(false)
			return
		}

		Task { @MainActor in
			do {
				let targetArticle: Article
				if !article.isBodyLoaded, let account, let full = await account.fetchArticlesAsync(.articleIDs([article.articleID])).first {
					targetArticle = full
				} else {
					targetArticle = article
				}
				let epubURL = try await EPUB3Generator.generateEPUB(for: targetArticle, account: account)
				self.activityDidFinish(true)

				let shareVC = UIActivityViewController(activityItems: [epubURL], applicationActivities: nil)
				shareVC.completionWithItemsHandler = { _, _, _, _ in
					try? FileManager.default.removeItem(at: epubURL)
				}
				self.presentAfterActivityDismissal(shareVC) {
					try? FileManager.default.removeItem(at: epubURL)
				}
			} catch {
				ErrorLogNotification.post(sourceName: "Export", sourceID: .importExport, operation: "Exporting EPUB", error: error)
				self.activityDidFinish(false)
				let alert = UIAlertController(
					title: NSLocalizedString("EPUB Export Failed", comment: "Alert title"),
					message: error.localizedDescription,
					preferredStyle: .alert
				)
				alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Dismiss button"), style: .default))
				self.presentAfterActivityDismissal(alert)
			}
		}
	}

	@MainActor
	private func presentAfterActivityDismissal(
		_ viewController: UIViewController,
		onNotPresented: (@MainActor () -> Void)? = nil
	) {
		let presentOnReadyPresenter: @MainActor () -> Void = {
			guard let presenter = self.presentingViewController ?? UIApplication.shared.topMostViewController else {
				onNotPresented?()
				return
			}
			if let popover = viewController.popoverPresentationController {
				popover.sourceView = presenter.view
				popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 0, height: 0)
				popover.permittedArrowDirections = []
			}
			presenter.present(viewController, animated: true)
		}

		if let coordinator = presentingViewController?.presentedViewController?.transitionCoordinator
			?? presentingViewController?.transitionCoordinator {
			coordinator.animate(alongsideTransition: nil) { _ in
				Task { @MainActor in
					presentOnReadyPresenter()
				}
			}
			return
		}

		if let presenter = presentingViewController, presenter.presentedViewController != nil {
			presenter.dismiss(animated: true) {
				Task { @MainActor in
					presentOnReadyPresenter()
				}
			}
			return
		}

		presentOnReadyPresenter()
	}
}
