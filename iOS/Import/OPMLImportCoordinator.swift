//
//  OPMLImportCoordinator.swift
//  Nectar
//
//  Copyright © 2026 Ranchero Software, LLC. All rights reserved.
//

import UIKit
import UniformTypeIdentifiers
import Account
import ActivityLog
import ErrorLog

/// Account-picker -> document-picker -> import flow for "pick an OPML file and import
/// it". Its entry point is Settings' Import OPML row (`SettingsViewController`). With
/// exactly one active account (the normal case: the on-device account), `start()` skips
/// the account picker and goes straight to the document picker.
@MainActor
final class OPMLImportCoordinator: NSObject {

	/// Kept alive for the duration of the picker flow -- UIDocumentPickerViewController
	/// holds its delegate weakly, and there's otherwise nothing else retaining this
	/// instance between presenting the account picker and the document-picker callback.
	private static var current: OPMLImportCoordinator?

	private weak var presentingController: UIViewController?
	private var account: Account?
	private var pendingFileURL: URL?
	private var barButtonItem: UIBarButtonItem?
	private var sourceView: UIView?
	private var sourceRect: CGRect = .zero
	private var securityScopedFileURL: URL?
	private var temporaryFileURL: URL?

	/// `barButtonItem`, when the trigger is a `UIBarButtonItem` (matches the existing
	/// `popoverPresentationController?.barButtonItem = sender` pattern already used by
	/// `MainFeedCollectionViewController.add(_:)` for its action sheet) -- prefer this
	/// over `sourceView`/`sourceRect` when both are available, since it tracks the
	/// button's actual frame automatically.
	static func begin(presentingController: UIViewController, barButtonItem: UIBarButtonItem? = nil, sourceView: UIView? = nil, sourceRect: CGRect = .zero) {
		guard current == nil else { return }
		let coordinator = OPMLImportCoordinator()
		coordinator.presentingController = presentingController
		coordinator.barButtonItem = barButtonItem
		coordinator.sourceView = sourceView
		coordinator.sourceRect = sourceRect
		current = coordinator
		coordinator.start()
	}

	static func begin(presentingController: UIViewController, fileURL: URL) {
		guard current == nil else { return }
		let coordinator = OPMLImportCoordinator()
		coordinator.presentingController = presentingController
		coordinator.pendingFileURL = fileURL
		if fileURL.startAccessingSecurityScopedResource() {
			coordinator.securityScopedFileURL = fileURL
		}
		let tempDir = FileManager.default.temporaryDirectory.standardizedFileURL
		if fileURL.deletingLastPathComponent().standardizedFileURL == tempDir,
		   fileURL.lastPathComponent.hasPrefix("OpenIn-") {
			coordinator.temporaryFileURL = fileURL
		}
		current = coordinator
		coordinator.start()
	}

	private func clearIfCurrent() {
		if Self.current === self {
			Self.current = nil
		}
	}

	private func stopSecurityScopedAccess() {
		securityScopedFileURL?.stopAccessingSecurityScopedResource()
		securityScopedFileURL = nil
		if let temporaryFileURL {
			try? FileManager.default.removeItem(at: temporaryFileURL)
			self.temporaryFileURL = nil
		}
	}

	private func start() {
		switch AccountManager.shared.activeAccounts.count {
		case 0:
			stopSecurityScopedAccess()
			presentingController?.presentError(title: "Error", message: NSLocalizedString("You must have at least one active account.", comment: "Missing active account"))
			clearIfCurrent()
		case 1:
			account = AccountManager.shared.activeAccounts.first
			if let pendingFileURL {
				importOPMLFile(pendingFileURL)
			} else {
				presentDocumentPicker()
			}
		default:
			presentAccountPicker()
		}
	}

	private func presentAccountPicker() {
		guard let presentingController else {
			stopSecurityScopedAccess()
			clearIfCurrent()
			return
		}

		let title = NSLocalizedString("Choose an account to receive the imported shelves and folders", comment: "Import Account")
		let alert = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)

		if let popoverController = alert.popoverPresentationController {
			if let barButtonItem {
				popoverController.barButtonItem = barButtonItem
			} else {
				popoverController.sourceView = sourceView ?? presentingController.view
				popoverController.sourceRect = sourceRect
			}
		}

		for account in AccountManager.shared.sortedActiveAccounts {
			let action = UIAlertAction(title: account.nameForDisplay, style: .default) { [weak self] _ in
				self?.account = account
				self?.presentDocumentPicker()
			}
			alert.addAction(action)
		}

		let cancelTitle = NSLocalizedString("Cancel", comment: "Cancel button")
		alert.addAction(UIAlertAction(title: cancelTitle, style: .cancel) { [weak self] _ in
			self?.stopSecurityScopedAccess()
			self?.clearIfCurrent()
		})

		presentingController.present(alert, animated: true)
	}

	private func presentDocumentPicker() {
		if let pendingFileURL {
			importOPMLFile(pendingFileURL)
			return
		}
		guard let presentingController else {
			stopSecurityScopedAccess()
			clearIfCurrent()
			return
		}

		var contentTypes: [UTType] = []

		// Create UTType for .opml files by extension, without requiring conformance.
		// This ensures files ending in .opml can be selected no matter how OPML is
		// registered. <https://github.com/Ranchero-Software/NetNewsWire/issues/4858>
		if let opmlByExtension = UTType(filenameExtension: "opml") {
			contentTypes.append(opmlByExtension)
		}
		if let registeredOPML = UTType("org.opml.opml") {
			contentTypes.append(registeredOPML)
		}
		contentTypes.append(.xml)

		let documentPicker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
		documentPicker.delegate = self
		documentPicker.modalPresentationStyle = .formSheet
		presentingController.present(documentPicker, animated: true)
	}
}

extension OPMLImportCoordinator: UIDocumentPickerDelegate {

	private func importOPMLFile(_ url: URL) {
		guard let account else {
			stopSecurityScopedAccess()
			clearIfCurrent()
			return
		}
		let presentingController = self.presentingController
		let activityID = ActivityLog.shared.createActivity(owner: .app, kind: .importOPML, detail: url.lastPathComponent)
		ActivityLog.shared.didStart(id: activityID)
		account.importOPML(url) { result in
			switch result {
			case .success:
				ActivityLog.shared.didComplete(id: activityID)
			case .failure(let error):
				ActivityLog.shared.didFail(id: activityID, error: error)
				ErrorLogNotification.post(sourceName: "Import", sourceID: .importExport, operation: "Importing OPML", error: error)
				let title = NSLocalizedString("Import Failed", comment: "Import Failed")
				let message = NSLocalizedString("We were unable to process the selected file.  Please ensure that it is a properly formatted OPML file.", comment: "Import Failed Message")
				presentingController?.whenReadyToPresent {
					presentingController?.presentError(title: title, message: message)
				}
			}
			self.stopSecurityScopedAccess()
			self.clearIfCurrent()
		}
	}

	func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
		let presentingController = self.presentingController
		let account = self.account
		for url in urls {
			let activityID = ActivityLog.shared.createActivity(owner: .app, kind: .importOPML, detail: url.lastPathComponent)
			ActivityLog.shared.didStart(id: activityID)
			account?.importOPML(url) { result in
				switch result {
				case .success:
					ActivityLog.shared.didComplete(id: activityID)
				case .failure(let error):
					ActivityLog.shared.didFail(id: activityID, error: error)
					ErrorLogNotification.post(sourceName: "Import", sourceID: .importExport, operation: "Importing OPML", error: error)
					let title = NSLocalizedString("Import Failed", comment: "Import Failed")
					let message = NSLocalizedString("We were unable to process the selected file.  Please ensure that it is a properly formatted OPML file.", comment: "Import Failed Message")
					presentingController?.whenReadyToPresent {
						presentingController?.presentError(title: title, message: message)
					}
				}
			}
		}
		clearIfCurrent()
	}

	func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
		stopSecurityScopedAccess()
		clearIfCurrent()
	}
}
