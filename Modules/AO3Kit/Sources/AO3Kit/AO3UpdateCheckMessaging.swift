//
//  AO3UpdateCheckMessaging.swift
//  Nectar
//
//  Shared user-facing messages for explicit AO3 update checks across
//  AO3WorkInfoSheet, ArticleViewController, and WebViewController.
//

import Foundation

public enum AO3UpdateCheckMessaging {

	public static func message(for outcome: AO3UpdateCheckOutcome) -> String {
		switch outcome {
		case .newChapters(let added):
			if added == 1 {
				return NSLocalizedString("1 new chapter", comment: "AO3 update check outcome: 1 new chapter")
			}
			let format = NSLocalizedString("%d new chapters", comment: "AO3 update check outcome: N new chapters")
			return String.localizedStringWithFormat(format, added)
		case .upToDate:
			return NSLocalizedString("No new updates", comment: "AO3 update check outcome: up to date")
		case .refreshed:
			return NSLocalizedString("Work metadata updated", comment: "AO3 update check outcome: metadata refreshed")
		case .heldForReview:
			return NSLocalizedString("An update is waiting for your review", comment: "AO3 update check outcome: held for review")
		case .failed(let message, let workMissing):
			if workMissing {
				return NSLocalizedString("Not found on AO3", comment: "AO3 update check outcome: work missing")
			}
			let format = NSLocalizedString("Couldn’t check: %@", comment: "AO3 update check outcome: failed with reason")
			return String.localizedStringWithFormat(format, message)
		}
	}

	public static func message(for startFailure: AO3UpdateCheckStart) -> String? {
		switch startFailure {
		case .started:
			return nil
		case .inFlight:
			return NSLocalizedString("Already checking for updates.", comment: "AO3 update check start: already in flight")
		case .throttled:
			return NSLocalizedString("Please wait before checking again.", comment: "AO3 update check start: throttled")
		case .anthologyUnsupported:
			return NSLocalizedString("Anthologies can’t be checked individually.", comment: "AO3 update check start: anthology unsupported")
		case .noWorkID:
			return NSLocalizedString("This work has no AO3 link to check.", comment: "AO3 update check start: no AO3 work ID")
		case .pendingUpdate:
			return NSLocalizedString("An update is already waiting for your review.", comment: "AO3 update check start: pending update")
		case .updatesDisabled:
			return NSLocalizedString("AO3 update checks are turned off in Settings.", comment: "AO3 update check start: disabled in Settings")
		}
	}

	public static func isError(_ outcome: AO3UpdateCheckOutcome) -> Bool {
		if case .failed = outcome {
			return true
		}
		return false
	}
}
