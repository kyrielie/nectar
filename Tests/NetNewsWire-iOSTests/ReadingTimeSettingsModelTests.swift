//
//  ReadingTimeSettingsModelTests.swift
//  NetNewsWire-iOSTests
//
//  Bedtime span clamping rewrites the opposite bound in AppDefaults, so
//  "Undo" must restore both bounds, not only the edited one.
//

import Testing
import Foundation
@testable import Nectar

@Suite(.serialized) @MainActor struct ReadingTimeSettingsModelTests {

	private func date(hour: Int, minute: Int = 0) -> Date {
		Calendar.current.date(from: DateComponents(hour: hour, minute: minute))!
	}

	private func resetBedtime() {
		AppDefaults.shared.readingTimeBedtimeStartMinutesFromMidnight = 22 * 60
		AppDefaults.shared.readingTimeBedtimeEndMinutesFromMidnight = 6 * 60
	}

	private func cleanup() {
		AppDefaults.store.removeObject(forKey: AppDefaults.Key.readingTimeBedtimeStartMinutesFromMidnight)
		AppDefaults.store.removeObject(forKey: AppDefaults.Key.readingTimeBedtimeEndMinutesFromMidnight)
	}

	@Test func undoAfterClampedStartEdit_restoresBothBounds() throws {
		resetBedtime()
		defer { cleanup() }
		let model = ReadingTimeSettingsModel()

		// 4pm to 6am is 14 hours, over the 12 hour cap, so the end moves.
		let newStart = date(hour: 16)
		model.start = newStart
		model.updateBedtimeStart(newStart)
		let confirmation = try #require(model.pendingConfirmation)
		#expect(AppDefaults.shared.readingTimeBedtimeEndMinutesFromMidnight != 6 * 60)

		confirmation.revert()

		#expect(AppDefaults.shared.readingTimeBedtimeStartMinutesFromMidnight == 22 * 60)
		#expect(AppDefaults.shared.readingTimeBedtimeEndMinutesFromMidnight == 6 * 60)
		#expect(Calendar.current.component(.hour, from: model.start) == 22)
		#expect(Calendar.current.component(.hour, from: model.end) == 6)
	}

	@Test func undoAfterClampedEndEdit_restoresBothBounds() throws {
		resetBedtime()
		defer { cleanup() }
		let model = ReadingTimeSettingsModel()

		// 10pm to 12pm is 14 hours, so the start moves.
		let newEnd = date(hour: 12)
		model.end = newEnd
		model.updateBedtimeEnd(newEnd)
		let confirmation = try #require(model.pendingConfirmation)
		#expect(AppDefaults.shared.readingTimeBedtimeStartMinutesFromMidnight != 22 * 60)

		confirmation.revert()

		#expect(AppDefaults.shared.readingTimeBedtimeStartMinutesFromMidnight == 22 * 60)
		#expect(AppDefaults.shared.readingTimeBedtimeEndMinutesFromMidnight == 6 * 60)
		#expect(Calendar.current.component(.hour, from: model.start) == 22)
		#expect(Calendar.current.component(.hour, from: model.end) == 6)
	}
}
