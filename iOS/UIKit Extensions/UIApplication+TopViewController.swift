//
//  UIApplication+TopViewController.swift
//  NetNewsWire-iOS
//
//  Shared key-window and top-most view controller lookup used by presenters
//  that need to display sheets or alerts without duplicating window-scene traversal.
//

import UIKit

@MainActor
extension UIApplication {

	var firstKeyWindow: UIWindow? {
		connectedScenes
			.compactMap { $0 as? UIWindowScene }
			.flatMap { $0.windows }
			.first { $0.isKeyWindow }
	}

	var topMostViewController: UIViewController? {
		var top = firstKeyWindow?.rootViewController
		while let presented = top?.presentedViewController {
			top = presented
		}
		return top
	}
}
