//
//  AO3UpdateCheckMessagingTests.swift
//  AO3KitTests
//

import Foundation
import Testing
import AO3Kit

@Suite("AO3UpdateCheckMessaging")
struct AO3UpdateCheckMessagingTests {

	@Test("Formats all AO3UpdateCheckOutcome cases and error flags")
	func outcomeMessagesAndErrorFlags() {
		#expect(AO3UpdateCheckMessaging.message(for: .newChapters(added: 1)) == "1 new chapter")
		#expect(AO3UpdateCheckMessaging.message(for: .newChapters(added: 3)) == "3 new chapters")
		#expect(AO3UpdateCheckMessaging.message(for: .upToDate(chapterCurrent: 3, chapterTotal: 5)) == "No new updates")
		#expect(AO3UpdateCheckMessaging.message(for: .refreshed) == "Work metadata updated")
		#expect(AO3UpdateCheckMessaging.message(for: .heldForReview) == "An update is waiting for your review")
		#expect(AO3UpdateCheckMessaging.message(for: .failed(message: "404", workMissing: true)) == "Not found on AO3")
		#expect(AO3UpdateCheckMessaging.message(for: .failed(message: "Timed out", workMissing: false)).contains("Timed out"))

		#expect(!AO3UpdateCheckMessaging.isError(.newChapters(added: 1)))
		#expect(!AO3UpdateCheckMessaging.isError(.upToDate(chapterCurrent: 3, chapterTotal: 5)))
		#expect(!AO3UpdateCheckMessaging.isError(.refreshed))
		#expect(!AO3UpdateCheckMessaging.isError(.heldForReview))
		#expect(AO3UpdateCheckMessaging.isError(.failed(message: "err", workMissing: false)))
		#expect(AO3UpdateCheckMessaging.isError(.failed(message: "404", workMissing: true)))
	}

	@Test("Formats all AO3UpdateCheckStart cases")
	func startResultMessages() {
		#expect(AO3UpdateCheckMessaging.message(for: .started) == nil)
		#expect(AO3UpdateCheckMessaging.message(for: .inFlight) != nil)
		#expect(AO3UpdateCheckMessaging.message(for: .throttled) != nil)
		#expect(AO3UpdateCheckMessaging.message(for: .anthologyUnsupported) != nil)
		#expect(AO3UpdateCheckMessaging.message(for: .noWorkID) != nil)
		#expect(AO3UpdateCheckMessaging.message(for: .pendingUpdate) != nil)
		#expect(AO3UpdateCheckMessaging.message(for: .updatesDisabled) != nil)
	}
}
