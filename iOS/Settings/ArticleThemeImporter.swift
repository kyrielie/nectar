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

	struct ValidatedThemeMetadata: Sendable, Equatable {
		let name: String
		let creatorName: String
		let creatorHomePage: String
	}

	nonisolated static func loadValidatedThemeMetadataSync(from url: URL) throws -> ValidatedThemeMetadata {
		// Reject symlinks, subfolders and unexpected files before reading anything.
		// Non-security-scoped local URLs return false here and remain readable directly.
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

		return ValidatedThemeMetadata(
			name: theme.name,
			creatorName: theme.creatorName,
			creatorHomePage: theme.creatorHomePage
		)
	}

	nonisolated static func loadValidatedThemeMetadata(from url: URL) async throws -> ValidatedThemeMetadata {
		try await Task.detached(priority: .userInitiated) {
			try loadValidatedThemeMetadataSync(from: url)
		}.value
	}

	static func importThemeFromPicker(url: URL) {
		guard let controller = UIApplication.shared.firstKeyWindow?.topViewController else { return }

		Task { @MainActor in
			do {
				let metadata = try await loadValidatedThemeMetadata(from: url)
				presentImportConfirmation(controller: controller, url: url, metadata: metadata)
			} catch {
				NotificationCenter.default.post(name: .didFailToImportThemeWithError, object: nil, userInfo: ["error": error])
			}
		}
	}

	static func importTheme(controller: UIViewController, url: URL) {
		Task { @MainActor in
			do {
				let metadata = try await loadValidatedThemeMetadata(from: url)
				presentImportConfirmation(controller: controller, url: url, metadata: metadata)
			} catch {
				NotificationCenter.default.post(name: .didFailToImportThemeWithError, object: nil, userInfo: ["error": error])
			}
		}
	}

	private static func presentImportConfirmation(controller: UIViewController, url: URL, metadata: ValidatedThemeMetadata) {
		let localizedTitleText = NSLocalizedString("Install theme “%@” by %@?", comment: "Theme message text")
		let title = NSString.localizedStringWithFormat(localizedTitleText as NSString, metadata.name, metadata.creatorName) as String

		let localizedMessageText = NSLocalizedString("Author’s website:\n%@", comment: "Authors website")
		let message = NSString.localizedStringWithFormat(localizedMessageText as NSString, metadata.creatorHomePage) as String

		let alertController = UIAlertController(title: title, message: message, preferredStyle: .alert)

		let cancelTitle = NSLocalizedString("Cancel", comment: "Cancel button")
		alertController.addAction(UIAlertAction(title: cancelTitle, style: .cancel))

		// Only a real web address gets the button: a theme with no CreatorHomePage reports
		// "Unknown", which parses as a relative URL and must not be opened.
		if let websiteURL = URL(string: metadata.creatorHomePage),
		   let scheme = websiteURL.scheme?.lowercased(), scheme == "http" || scheme == "https" {
			let visitSiteTitle = NSLocalizedString("Show Website", comment: "Show Website")
			let visitSiteAction = UIAlertAction(title: visitSiteTitle, style: .default) { _ in
				UIApplication.shared.open(websiteURL)
			}
			alertController.addAction(visitSiteAction)
		}

		func importTheme() {
			Task { @MainActor in
				do {
					try await Task.detached(priority: .userInitiated) {
						let hasAccess = url.startAccessingSecurityScopedResource()
						defer {
							if hasAccess {
								url.stopAccessingSecurityScopedResource()
							}
						}
						try ArticleThemesManager.shared.importTheme(filename: url.path)
					}.value
					confirmImportSuccess(controller: controller, themeName: metadata.name)
				} catch {
					controller.presentError(error)
				}
			}
		}

		let installThemeTitle = NSLocalizedString("Install Theme", comment: "Install Theme")
		let installThemeAction = UIAlertAction(title: installThemeTitle, style: .default) { _ in

			if ArticleThemesManager.shared.themeExists(filename: url.path) {
				let title = NSLocalizedString("Duplicate Theme", comment: "Duplicate Theme")
				let localizedMessageText = NSLocalizedString("The theme “%@” already exists. Overwrite it?", comment: "Overwrite theme")
				let message = NSString.localizedStringWithFormat(localizedMessageText as NSString, metadata.name) as String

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
