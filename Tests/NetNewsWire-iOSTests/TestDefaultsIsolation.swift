//
//  TestDefaultsIsolation.swift
//  NetNewsWire-iOSTests
//
//  Provides per-test isolated UserDefaults suites for AppDefaults and
//  NectarAppGroupUserDefaults so unit tests never mutate the host app's
//  live UserDefaults.standard domain.
//

import Foundation
import AO3Kit
@testable import Nectar

@MainActor
func withIsolatedAppDefaults<T>(_ body: () throws -> T) rethrows -> T {
	let suiteName = "com.kyrielie.nectar.tests.\(UUID().uuidString)"
	guard let isolatedStore = UserDefaults(suiteName: suiteName) else {
		preconditionFailure("Unable to create isolated UserDefaults suite: \(suiteName)")
	}
	let previousAppStore = AppDefaults.store
	let previousGroupStore = NectarAppGroupUserDefaults.store

	AppDefaults.store = isolatedStore
	NectarAppGroupUserDefaults.store = isolatedStore
	AppDefaults.registerDefaults()

	defer {
		AppDefaults.store = previousAppStore
		NectarAppGroupUserDefaults.store = previousGroupStore
		isolatedStore.removePersistentDomain(forName: suiteName)
	}

	return try body()
}

@MainActor
func withIsolatedAppDefaults<T>(_ body: () async throws -> T) async rethrows -> T {
	let suiteName = "com.kyrielie.nectar.tests.\(UUID().uuidString)"
	guard let isolatedStore = UserDefaults(suiteName: suiteName) else {
		preconditionFailure("Unable to create isolated UserDefaults suite: \(suiteName)")
	}
	let previousAppStore = AppDefaults.store
	let previousGroupStore = NectarAppGroupUserDefaults.store

	AppDefaults.store = isolatedStore
	NectarAppGroupUserDefaults.store = isolatedStore
	AppDefaults.registerDefaults()

	defer {
		AppDefaults.store = previousAppStore
		NectarAppGroupUserDefaults.store = previousGroupStore
		isolatedStore.removePersistentDomain(forName: suiteName)
	}

	return try await body()
}
