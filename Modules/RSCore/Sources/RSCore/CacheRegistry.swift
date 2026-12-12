//
//  CacheRegistry.swift
//  RSCore
//

import Foundation

/// Central coordinator for memory-pressure and background cache trimming.
///
/// Combines kernel memory-pressure notifications (`DispatchSourceMemoryPressure`)
/// with Nectar's `.lowMemory` and `.appDidGoToBackground` notifications so caches
/// across modules can register once and trim proportionally.
@MainActor
public final class CacheRegistry {

	public enum MemoryPressureLevel: Sendable, Equatable {
		case warning
		case critical
	}

	public static let shared = CacheRegistry()

	private var handlers: [UUID: (name: String, handler: @MainActor (MemoryPressureLevel) async -> Void)] = [:]
	nonisolated(unsafe) private var pressureSource: DispatchSourceMemoryPressure?
	nonisolated(unsafe) private var notificationObservers: [NSObjectProtocol] = []

	public var registeredCount: Int {
		handlers.count
	}

	public init(observeSystemEvents: Bool = !Platform.isRunningUnitTests) {
		guard observeSystemEvents else { return }

		let source = DispatchSource.makeMemoryPressureSource(
			eventMask: [.warning, .critical],
			queue: .main
		)
		source.setEventHandler { [weak self] in
			guard let self else { return }
			let event = source.data
			let level: MemoryPressureLevel = event.contains(.critical) ? .critical : .warning
			Task { @MainActor in
				await self.handleMemoryPressure(level)
			}
		}
		source.resume()
		self.pressureSource = source

		let lowMemoryObserver = NotificationCenter.default.addObserver(
			forName: .lowMemory,
			object: nil,
			queue: .main
		) { [weak self] _ in
			guard let self else { return }
			Task { @MainActor in
				await self.handleMemoryPressure(.critical)
			}
		}
		let backgroundObserver = NotificationCenter.default.addObserver(
			forName: .appDidGoToBackground,
			object: nil,
			queue: .main
		) { [weak self] _ in
			guard let self else { return }
			Task { @MainActor in
				await self.handleMemoryPressure(.warning)
			}
		}
		notificationObservers = [lowMemoryObserver, backgroundObserver]
	}

	deinit {
		pressureSource?.cancel()
		for observer in notificationObservers {
			NotificationCenter.default.removeObserver(observer)
		}
	}

	@discardableResult
	public func register(
		name: String,
		handler: @escaping @MainActor (MemoryPressureLevel) async -> Void
	) -> UUID {
		let id = UUID()
		handlers[id] = (name, handler)
		return id
	}

	public func unregister(_ id: UUID) {
		handlers.removeValue(forKey: id)
	}

	public func handleMemoryPressure(_ level: MemoryPressureLevel) async {
		let snapshot = Array(handlers.values)
		for entry in snapshot {
			await entry.handler(level)
		}
	}
}
