//
//  NectarAppGroupUserDefaults.swift
//  Account
//
//  Shared app-group UserDefaults lookup for the AO3/Ambrosia preference
//  types in this directory (AO3PrefaceRefetchPreference,
//  AO3KudosOnLikePreference, AO3PrefetchNewWorksPreference,
//  AmbrosiaAO3NetworkPreference) and AO3IgnoreList. Extracted from
//  byte-identical copies -- there's no cross-module layering reason for
//  these to be separate: every type that uses it lives in this module, so
//  sharing one lookup here adds no new coupling. Also read by Account's
//  Ambrosia transfer types.
//
import Foundation

public enum NectarAppGroupUserDefaults {

	// UserDefaults is internally thread-safe but isn't marked Sendable, so a
	// global `let` of it still trips the concurrency checker; nonisolated(unsafe)
	// reflects the actual (safe) runtime behavior here.
	public nonisolated(unsafe) static var store: UserDefaults = {
		// Nectar ships as a single-target sideloaded app without an App Group
		// entitlement (`com.apple.security.application-groups`), so both app
		// preferences and AO3Kit/Account preferences read/write `.standard`
		// uniformly instead of splitting across suites.
		return .standard
	}()
}
