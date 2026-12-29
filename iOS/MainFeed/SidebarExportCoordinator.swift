//
//  SidebarExportCoordinator.swift
//  Nectar
//
//  Owns sidebar CSV and SQLite export orchestration, format picker presentation,
//  UIDocumentPickerDelegate handling, and temporary export file cleanup.
//

import UIKit
import Account
import Articles

@MainActor
protocol SidebarExportPresentationDelegate: AnyObject {
	func presentExportViewController(_ viewController: UIViewController, animated: Bool)
	func presentExportError(title: String, message: String)
}

@MainActor
final class SidebarExportCoordinator: NSObject, UIDocumentPickerDelegate {

	weak var presentationDelegate: SidebarExportPresentationDelegate?
	private(set) var pendingExportCleanupURL: URL?

	init(presentationDelegate: SidebarExportPresentationDelegate? = nil) {
		self.presentationDelegate = presentationDelegate
		super.init()
	}

	deinit {
		if let url = pendingExportCleanupURL {
			try? FileManager.default.removeItem(at: url)
		}
	}

	nonisolated static func sanitizedFilename(nameForDisplay: String, fileExtension: String) -> String {
		let name = ExportFilenameSanitizer.sanitize(nameForDisplay)
		return "Articles-\(name).\(fileExtension)"
	}

	/// Feed/Folder sidebar items resolve to concrete feedIDs, so both CSV and
	/// SQLite export are offered. Other SidebarItem kinds (smart feeds like
	/// Unread/Starred/Today) have no feedID-scoped meaning for the SQLite
	/// path's `WHERE feedID IN (...)` bulk copy, so only CSV is offered for
	/// those.
	static func feedIDs(for sidebarItem: SidebarItem) -> Set<String>? {
		if let feed = sidebarItem as? Feed {
			return [feed.feedID]
		} else if let folder = sidebarItem as? Folder {
			return Set(folder.flattenedFeeds().map { $0.feedID })
		}
		return nil
	}

	func presentExportFormatPicker(sourceView: UIView, sourceRect: CGRect, sidebarItem: SidebarItem) {
		let feedIDs = Self.feedIDs(for: sidebarItem)

		guard feedIDs != nil else {
			let nameForDisplay = sidebarItem.nameForDisplay
			Task { @MainActor [weak self] in
				let articles = await sidebarItem.fetchArticlesAsync()
				self?.exportArticlesCSV(articles: Array(articles), nameForDisplay: nameForDisplay)
			}
			return
		}

		let title = NSLocalizedString("Choose an export format", comment: "Export Format")
		let alert = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)

		if let popoverController = alert.popoverPresentationController {
			popoverController.sourceView = sourceView
			popoverController.sourceRect = sourceRect
		}

		let csvTitle = NSLocalizedString("CSV", comment: "Export format")
		alert.addAction(UIAlertAction(title: csvTitle, style: .default) { [weak self] _ in
			let nameForDisplay = sidebarItem.nameForDisplay
			Task { @MainActor [weak self] in
				let articles = await sidebarItem.fetchArticlesAsync()
				self?.exportArticlesCSV(articles: Array(articles), nameForDisplay: nameForDisplay)
			}
		})

		let sqliteTitle = NSLocalizedString("SQLite", comment: "Export format")
		alert.addAction(UIAlertAction(title: sqliteTitle, style: .default) { [weak self] _ in
			guard let account = sidebarItem.account else { return }
			self?.exportArticlesSQLite(account: account, feedIDs: feedIDs, nameForDisplay: sidebarItem.nameForDisplay)
		})

		let cancelTitle = NSLocalizedString("Cancel", comment: "Cancel button")
		alert.addAction(UIAlertAction(title: cancelTitle, style: .cancel))

		presentationDelegate?.presentExportViewController(alert, animated: true)
	}

	func exportArticlesCSV(articles: [Article], nameForDisplay: String) {
		let filename = Self.sanitizedFilename(nameForDisplay: nameForDisplay, fileExtension: "csv")
		let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
		Task { @MainActor [weak self] in
			guard let self else { return }
			do {
				try await Task.detached(priority: .userInitiated) {
					let csvString = ArticleCSVExporter.CSVString(with: articles)
					try csvString.write(to: tempFile, atomically: true, encoding: String.Encoding.utf8)
				}.value
				self.presentExportDocumentPicker(for: tempFile)
			} catch {
				try? FileManager.default.removeItem(at: tempFile)
				self.presentationDelegate?.presentExportError(title: "CSV Export Error", message: error.localizedDescription)
			}
		}
	}

	func exportArticlesSQLite(account: Account, feedIDs: Set<String>?, nameForDisplay: String) {
		let filename = Self.sanitizedFilename(nameForDisplay: nameForDisplay, fileExtension: "sqlite")
		let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
		// exportArticlesSQLite (ArticlesDatabase.ArticleSQLiteExportTable) ATTACHes
		// destinationPath as a new database and requires it not already exist.
		try? FileManager.default.removeItem(at: tempFile)
		Task { @MainActor [weak self] in
			guard let self else { return }
			do {
				try await account.exportArticlesSQLiteAsync(feedIDs: feedIDs, toPath: tempFile.path)
				self.presentExportDocumentPicker(for: tempFile)
			} catch {
				try? FileManager.default.removeItem(at: tempFile)
				self.presentationDelegate?.presentExportError(title: "SQLite Export Error", message: error.localizedDescription)
			}
		}
	}

	func registerPendingExportURLForTesting(_ url: URL) {
		cleanupPendingExportURL()
		pendingExportCleanupURL = url
	}

	func cleanupPendingExportURL() {
		if let url = pendingExportCleanupURL {
			try? FileManager.default.removeItem(at: url)
			pendingExportCleanupURL = nil
		}
	}

	private func presentExportDocumentPicker(for tempFile: URL) {
		cleanupPendingExportURL()
		pendingExportCleanupURL = tempFile
		let docPicker = UIDocumentPickerViewController(forExporting: [tempFile])
		docPicker.delegate = self
		docPicker.modalPresentationStyle = .formSheet
		presentationDelegate?.presentExportViewController(docPicker, animated: true)
	}

	// MARK: - UIDocumentPickerDelegate

	func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
		cleanupPendingExportURL()
	}

	func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
		cleanupPendingExportURL()
	}
}

enum ExportFilenameSanitizer {
	/// Sanitizes an arbitrary display name (such as an account name, shelf name,
	/// or AO3 ship tag like `A/B`) for safe single-component export filenames.
	/// Replaces path separators (`/`, `\`), `:`, and control characters with `-`,
	/// removes spaces, and falls back to `fallback` when empty or dot-only.
	static func sanitize(_ raw: String, fallback: String = "Export") -> String {
		var result = ""
		result.reserveCapacity(raw.count)
		for scalar in raw.unicodeScalars {
			if scalar == " " {
				continue
			}
			if scalar == "/" || scalar == ":" || scalar == "\\" || CharacterSet.controlCharacters.contains(scalar) {
				result.append("-")
			} else {
				result.unicodeScalars.append(scalar)
			}
		}
		let trimmed = result.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".-")))
		return trimmed.isEmpty ? fallback : trimmed
	}

	/// Sanitizes a human-readable title or author string for EPUB filenames while
	/// preserving single internal spaces, stripping path separators and control characters,
	/// and capping length to `maxLen`.
	static func sanitizeReadable(_ raw: String, fallback: String = "Unknown", maxLen: Int = 80) -> String {
		let forbidden = CharacterSet(charactersIn: "/\\:*?%\"<>|").union(.controlCharacters).union(.newlines)
		var cleaned = raw.components(separatedBy: forbidden).joined(separator: "-")
		cleaned = cleaned.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
			.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
		if cleaned.isEmpty || cleaned == "." || cleaned == ".." {
			return fallback
		}
		if cleaned.count > maxLen {
			cleaned = String(cleaned.prefix(maxLen))
				.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
		}
		return cleaned.isEmpty || cleaned == "." || cleaned == ".." ? fallback : cleaned
	}
}
