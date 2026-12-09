//
//  ArticleThemeImporter.swift
//  NetNewsWire
//
//  Created by Maurice Parker on 9/18/21.
//  Copyright © 2021 Ranchero Software. All rights reserved.
//

import UIKit
import ArticleTheming

@MainActor struct ArticleThemeImporter {

	static func importThemeFromPicker(url: URL) {
		guard let controller = UIApplication.shared.firstKeyWindow?.topViewController else { return }

		if url.startAccessingSecurityScopedResource() {
			defer {
				url.stopAccessingSecurityScopedResource()
			}

			do {
				try importTheme(controller: controller, url: url)
			} catch {
				NotificationCenter.default.post(name: .didFailToImportThemeWithError, object: nil, userInfo: ["error": error])
			}
		}
	}

	static func importTheme(controller: UIViewController, url: URL) throws {
		// Reject symlinks, subfolders and unexpected files before reading anything.
		let hasAccess = url.startAccessingSecurityScopedResource()
		defer {
			if hasAccess {
				url.stopAccessingSecurityScopedResource()
			}
		}
		try ArticleThemeBundleValidator.validate(directory: url)

		let theme = try ArticleTheme(url: url, isAppTheme: false)

		// A theme named like a built-in one could be installed but never selected.
		if ArticleThemesManager.shared.isBuiltInThemeName(theme.name) {
			throw ArticleThemesManagerError.nameReservedByBuiltInTheme(theme.name)
		}

		let localizedTitleText = NSLocalizedString("Install theme “%@” by %@?", comment: "Theme message text")
		let title = NSString.localizedStringWithFormat(localizedTitleText as NSString, theme.name, theme.creatorName) as String

		let localizedMessageText = NSLocalizedString("Author’s website:\n%@", comment: "Authors website")
		let message = NSString.localizedStringWithFormat(localizedMessageText as NSString, theme.creatorHomePage) as String

		let alertController = UIAlertController(title: title, message: message, preferredStyle: .alert)

		let cancelTitle = NSLocalizedString("Cancel", comment: "Cancel button")
		alertController.addAction(UIAlertAction(title: cancelTitle, style: .cancel))

		// Only a real web address gets the button: a theme with no CreatorHomePage reports
		// "Unknown", which parses as a relative URL and must not be opened.
		if let websiteURL = URL(string: theme.creatorHomePage),
		   let scheme = websiteURL.scheme?.lowercased(), scheme == "http" || scheme == "https" {
			let visitSiteTitle = NSLocalizedString("Show Website", comment: "Show Website")
			let visitSiteAction = UIAlertAction(title: visitSiteTitle, style: .default) { _ in
				UIApplication.shared.open(websiteURL)
				try? Self.importTheme(controller: controller, url: url)
			}
			alertController.addAction(visitSiteAction)
		}

		func importTheme() {

			let hasAccess = url.startAccessingSecurityScopedResource()
			defer {
				if hasAccess {
					url.stopAccessingSecurityScopedResource()
				}
			}

			do {
				try ArticleThemesManager.shared.importTheme(filename: url.path)
				confirmImportSuccess(controller: controller, themeName: theme.name)
			} catch {
				controller.presentError(error)
			}
		}

		let installThemeTitle = NSLocalizedString("Install Theme", comment: "Install Theme")
		let installThemeAction = UIAlertAction(title: installThemeTitle, style: .default) { _ in

			if ArticleThemesManager.shared.themeExists(filename: url.path) {
				let title = NSLocalizedString("Duplicate Theme", comment: "Duplicate Theme")
				let localizedMessageText = NSLocalizedString("The theme “%@” already exists. Overwrite it?", comment: "Overwrite theme")
				let message = NSString.localizedStringWithFormat(localizedMessageText as NSString, theme.name) as String

				let alertController = UIAlertController(title: title, message: message, preferredStyle: .alert)

				let cancelTitle = NSLocalizedString("Cancel", comment: "Cancel button")
				alertController.addAction(UIAlertAction(title: cancelTitle, style: .cancel))

				let overwriteAction = UIAlertAction(title: NSLocalizedString("Overwrite", comment: "Overwrite"), style: .default) { _ in
					importTheme()
				}
				alertController.addAction(overwriteAction)
				alertController.preferredAction = overwriteAction

				controller.present(alertController, animated: true)
			} else {
				importTheme()
			}
		}

		alertController.addAction(installThemeAction)
		alertController.preferredAction = installThemeAction

		controller.present(alertController, animated: true)
	}
}

private extension ArticleThemeImporter {

	static func confirmImportSuccess(controller: UIViewController, themeName: String) {
		let title = NSLocalizedString("Theme installed", comment: "Theme installed")

		let localizedMessageText = NSLocalizedString("The theme “%@” has been installed.", comment: "Theme installed")
		let message = NSString.localizedStringWithFormat(localizedMessageText as NSString, themeName) as String

		let alertController = UIAlertController(title: title, message: message, preferredStyle: .alert)

		let doneTitle = NSLocalizedString("Done", comment: "Done")
		alertController.addAction(UIAlertAction(title: doneTitle, style: .default))

		controller.present(alertController, animated: true)
	}
}

private extension UIApplication {
	var firstKeyWindow: UIWindow? {
		connectedScenes
			.compactMap { $0 as? UIWindowScene }
			.flatMap { $0.windows }
			.first { $0.isKeyWindow }
	}
}
