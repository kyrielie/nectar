//
//  UIViewController-Extensions.swift
//  NetNewsWire-iOS
//
//  Created by Maurice Parker on 1/16/20.
//  Copyright © 2020 Ranchero Software. All rights reserved.
//

import UIKit
import RSCore
import Account

extension UIViewController {

	var topmostPresentedViewController: UIViewController {
		var top = self
		while let next = top.presentedViewController {
			top = next
		}
		return top
	}

	/// Runs `body` once any active dismissal on `self` has completed so UIKit does not
	/// silently drop an alert presented while a sheet or document picker is dismissing.
	func whenReadyToPresent(_ body: @escaping @MainActor () -> Void) {
		guard let presented = presentedViewController else {
			body()
			return
		}
		if presented.isBeingDismissed {
			if let transitionCoordinator = presented.transitionCoordinator {
				transitionCoordinator.animate(alongsideTransition: nil) { _ in
					Task { @MainActor in
						body()
					}
				}
			} else {
				DispatchQueue.main.async {
					body()
				}
			}
		} else {
			presented.dismiss(animated: true) {
				Task { @MainActor in
					body()
				}
			}
		}
	}

	func presentError(_ error: Error, dismiss: (() -> Void)? = nil) {
		if let accountError = error as? AccountError, accountError.isCredentialsError {
			presentAccountError(accountError, dismiss: dismiss)
		} else if let decodingError = error as? DecodingError {
			let errorTitle = NSLocalizedString("Error", comment: "Error")
			var informativeText: String = ""
			switch decodingError {
			case .typeMismatch(let type, _):
				let localizedError = NSLocalizedString("This theme cannot be used because the the type—“%@”—is mismatched in the Info.plist", comment: "Type mismatch")
				informativeText = NSString.localizedStringWithFormat(localizedError as NSString, String(describing: type)) as String
				presentError(title: errorTitle, message: informativeText, dismiss: dismiss)
			case .valueNotFound(let value, _):
				let localizedError = NSLocalizedString("This theme cannot be used because the the value—“%@”—is not found in the Info.plist.", comment: "Decoding value missing")
				informativeText = NSString.localizedStringWithFormat(localizedError as NSString, String(describing: value)) as String
				presentError(title: errorTitle, message: informativeText, dismiss: dismiss)
			case .keyNotFound(let codingKey, _):
				let localizedError = NSLocalizedString("This theme cannot be used because the the key—“%@”—is not found in the Info.plist.", comment: "Decoding key missing")
				informativeText = NSString.localizedStringWithFormat(localizedError as NSString, codingKey.stringValue) as String
				presentError(title: errorTitle, message: informativeText, dismiss: dismiss)
			case .dataCorrupted(let context):
				guard let error = context.underlyingError as NSError?,
					  let debugDescription = error.userInfo["NSDebugDescription"] as? String else {
					informativeText = error.localizedDescription
					presentError(title: errorTitle, message: informativeText, dismiss: dismiss)
					return
				}
				let localizedError = NSLocalizedString("This theme cannot be used because of data corruption in the Info.plist. %@.", comment: "Decoding key missing")
				informativeText = NSString.localizedStringWithFormat(localizedError as NSString, debugDescription) as String
				presentError(title: errorTitle, message: informativeText, dismiss: dismiss)

			default:
				informativeText = error.localizedDescription
				presentError(title: errorTitle, message: informativeText, dismiss: dismiss)
			}
		} else {
			// Check if error supports recovery options
			if let recoverableError = error as? (RecoverableError & LocalizedError),
			   !recoverableError.recoveryOptions.isEmpty {
				presentErrorWithRecovery(error: recoverableError, dismiss: dismiss)
			} else {
				let errorTitle = NSLocalizedString("Error", comment: "Error")
				presentError(title: errorTitle, message: error.localizedDescription, dismiss: dismiss)
			}
		}
	}

}

private extension UIViewController {

	func presentAccountError(_ error: AccountError, dismiss: (() -> Void)? = nil) {
		let title = NSLocalizedString("Account Error", comment: "Account Error")
		let alertController = UIAlertController(title: title, message: error.localizedDescription, preferredStyle: .alert)

		let dismissTitle = NSLocalizedString("OK", comment: "OK button")
		let dismissAction = UIAlertAction(title: dismissTitle, style: .default) { _ in
			dismiss?()
		}
		alertController.addAction(dismissAction)

		self.present(alertController, animated: true, completion: nil)
	}

	func presentErrorWithRecovery(error: RecoverableError & LocalizedError, dismiss: (() -> Void)? = nil) {
		let title = error.errorDescription ?? NSLocalizedString("Error", comment: "Error")
		let message = [error.failureReason, error.recoverySuggestion].compactMap { $0 }.joined(separator: " ")

		let alertController = UIAlertController(title: title, message: message, preferredStyle: .alert)

		// Add recovery options as buttons
		for (index, option) in error.recoveryOptions.enumerated() {
			let action = UIAlertAction(title: option, style: index == 0 ? .default : .cancel) { _ in
				dismiss?()
				_ = error.attemptRecovery(optionIndex: index)
			}
			alertController.addAction(action)

			// Make the first option the preferred action
			if index == 0 {
				alertController.preferredAction = action
			}
		}

		self.present(alertController, animated: true, completion: nil)
	}

}
