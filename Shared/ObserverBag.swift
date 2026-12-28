//
//  ObserverBag.swift
//  Nectar
//

import Foundation

/// Owns NotificationCenter observer tokens and removes them automatically on deinit.
/// Storing an ObserverBag on a @MainActor type eliminates `nonisolated(unsafe)` observer
/// arrays and manual `deinit` cleanup boilerplate.
final class ObserverBag {

	private let center: NotificationCenter
	private var tokens: [NSObjectProtocol] = []

	init(center: NotificationCenter = .default) {
		self.center = center
	}

	deinit {
		for token in tokens {
			center.removeObserver(token)
		}
	}

	func add(_ token: NSObjectProtocol) {
		tokens.append(token)
	}

	@discardableResult
	func observe(
		name: Notification.Name,
		object: Any? = nil,
		queue: OperationQueue? = .main,
		using block: @escaping @Sendable (Notification) -> Void
	) -> NSObjectProtocol {
		let token = center.addObserver(forName: name, object: object, queue: queue, using: block)
		tokens.append(token)
		return token
	}

	@discardableResult
	func observeOnMain(
		name: Notification.Name,
		object: Any? = nil,
		using block: @escaping @MainActor (Notification) -> Void
	) -> NSObjectProtocol {
		let token = center.addObserver(forName: name, object: object, queue: .main) { note in
			nonisolated(unsafe) let notification = note
			MainActor.assumeIsolated {
				block(notification)
			}
		}
		tokens.append(token)
		return token
	}

	func removeAll() {
		for token in tokens {
			center.removeObserver(token)
		}
		tokens.removeAll()
	}

}
