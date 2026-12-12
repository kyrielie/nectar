//
//  PerformanceSignposts.swift
//  RSCore
//

import Foundation
import os

/// Release-capable timing helpers for launch, database, and rendering work.
///
/// Emits `OSSignposter` intervals and events under subsystem `com.kyrielie.nectar`
/// (category `Performance`) that appear in Instruments under Points of Interest
/// with near-zero overhead when no profiler is attached.
public enum PerformanceSignposts {

	public static let signposter = OSSignposter(subsystem: "com.kyrielie.nectar", category: "Performance")

	public static func begin(_ name: StaticString) -> OSSignpostIntervalState {
		signposter.beginInterval(name, id: signposter.makeSignpostID())
	}

	public static func end(_ name: StaticString, _ state: OSSignpostIntervalState) {
		signposter.endInterval(name, state)
	}

	/// Runs a synchronous body inside a named signpost interval.
	public static func measure<T>(_ name: StaticString, _ body: () throws -> T) rethrows -> T {
		let state = begin(name)
		defer { end(name, state) }
		return try body()
	}

	/// Emits a point-in-time signpost event with no duration.
	public static func event(_ name: StaticString) {
		signposter.emitEvent(name, id: signposter.makeSignpostID())
	}
}
