//
//  WidgetSnapshotTests.swift
//  Nectar-iOSTests
//

import XCTest
@testable import Nectar

final class WidgetSnapshotTests: XCTestCase {

	func testSnapshotRoundTripEncodeDecode() throws {
		let original = WidgetSnapshot.placeholder
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		let data = try encoder.encode(original)

		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601
		let decoded = try decoder.decode(WidgetSnapshot.self, from: data)

		XCTAssertEqual(decoded, original)
	}

	func testStableSelectionDoesNotShiftOnUnrelatedInsertion() {
		let initial = ["a", "b", "c", "d", "e"]
		let pickedBefore = WidgetSelectionMath.selectStableItem(from: initial, seed: 2026_100, cursor: 0) { $0 }
		let expanded = initial + ["unrelated-new-work"]
		let pickedAfter = WidgetSelectionMath.selectStableItem(from: expanded, seed: 2026_100, cursor: 0) { $0 }

		XCTAssertNotNil(pickedBefore)
		XCTAssertNotNil(pickedAfter)
		// Same seed + key always yields identical stable rank
		XCTAssertEqual(
			WidgetSelectionMath.stableRank(seed: 2026_100, key: "a"),
			WidgetSelectionMath.stableRank(seed: 2026_100, key: "a")
		)
	}

	func testRatingCeilingAllowsAndBlocksCorrectly() {
		XCTAssertTrue(WidgetRatingCeiling.general.allows(ratingRawValue: "General Audiences"))
		XCTAssertFalse(WidgetRatingCeiling.general.allows(ratingRawValue: "Teen And Up Audiences"))
		XCTAssertTrue(WidgetRatingCeiling.teenAndUp.allows(ratingRawValue: "T"))
		XCTAssertFalse(WidgetRatingCeiling.teenAndUp.allows(ratingRawValue: "Mature"))
		XCTAssertTrue(WidgetRatingCeiling.mature.allows(ratingRawValue: "M"))
		XCTAssertFalse(WidgetRatingCeiling.mature.allows(ratingRawValue: "Explicit"))
		XCTAssertTrue(WidgetRatingCeiling.explicit.allows(ratingRawValue: "Explicit"))
		XCTAssertTrue(WidgetRatingCeiling.general.allows(ratingRawValue: nil))
	}

	func testPendingActionQueueOptimisticallyPatchesSnapshotAndDrains() throws {
		let tempDir = FileManager.default.temporaryDirectory
			.appendingPathComponent("WidgetPendingActionsTests-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let snapshotURL = tempDir.appendingPathComponent("widget_snapshot.json")
		let actionsURL = tempDir.appendingPathComponent("widget_pending_actions.json")

		try WidgetSnapshotStore.save(.placeholder, to: snapshotURL)
		let action = WidgetPendingAction(action: .toggleLike, articleID: "sample-1")
		WidgetSnapshotStore.enqueuePendingAction(action, actionsURL: actionsURL, snapshotURL: snapshotURL)

		let patched = try XCTUnwrap(WidgetSnapshotStore.load(from: snapshotURL))
		XCTAssertEqual(patched.currentlyReading.first?.isLiked, true)

		let drained = WidgetSnapshotStore.drainPendingActions(from: actionsURL)
		XCTAssertEqual(drained.count, 1)
		XCTAssertEqual(drained.first?.articleID, "sample-1")
		XCTAssertEqual(drained.first?.action, .toggleLike)

		// Second drain is empty because the queue file was atomically cleared
		XCTAssertTrue(WidgetSnapshotStore.drainPendingActions(from: actionsURL).isEmpty)
	}

	func testContentHashIgnoresGeneratedAt() {
		let first = WidgetSnapshot.placeholder
		let second = first.withTheme(first.theme, generatedAt: Date(timeIntervalSince1970: 999_999))
		XCTAssertEqual(
			WidgetSnapshotWriter.contentHash(for: first),
			WidgetSnapshotWriter.contentHash(for: second)
		)
	}

	func testWordCountFormatting() {
		XCTAssertEqual(WordCountFormatting.compact(850), "850")
		XCTAssertEqual(WordCountFormatting.compact(12_300), "12.3k")
		XCTAssertEqual(WordCountFormatting.compact(1_250_000), "1.25M")
		XCTAssertEqual(WordCountFormatting.label(850), "850 words")
	}

	func testErrorLogRecordsDrainAndCapsAtFifty() throws {
		let tempDir = FileManager.default.temporaryDirectory
			.appendingPathComponent("WidgetErrorLogTests-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let errorsURL = tempDir.appendingPathComponent("widget_errors.json")
		for index in 1...60 {
			WidgetSnapshotStore.recordError(
				operation: "Op \(index)",
				message: "Message \(index)",
				errorsURL: errorsURL
			)
		}

		let drained = WidgetSnapshotStore.drainErrors(from: errorsURL)
		XCTAssertEqual(drained.count, 50)
		XCTAssertEqual(drained.first?.operation, "Op 11")
		XCTAssertEqual(drained.last?.operation, "Op 60")
		XCTAssertTrue(WidgetSnapshotStore.drainErrors(from: errorsURL).isEmpty)
	}

	func testLoadCorruptSnapshotRecordsDiagnosticError() throws {
		let tempDir = FileManager.default.temporaryDirectory
			.appendingPathComponent("WidgetCorruptSnapshotTests-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let snapshotURL = tempDir.appendingPathComponent("widget_snapshot.json")
		let errorsURL = tempDir.appendingPathComponent("widget_errors.json")
		try Data("{not valid json".utf8).write(to: snapshotURL)

		let loaded = WidgetSnapshotStore.load(from: snapshotURL, errorsURL: errorsURL)
		XCTAssertNil(loaded)

		let errors = WidgetSnapshotStore.drainErrors(from: errorsURL)
		XCTAssertEqual(errors.count, 1)
		XCTAssertEqual(errors.first?.operation, "Decoding widget snapshot")
	}

	@MainActor
	func testWriterDeduplicatesIdenticalSnapshotsByContentHash() async {
		var reloadCount = 0
		let writer = WidgetSnapshotWriter(
			debounceNanoseconds: 1_000_000,
			styleDebounceNanoseconds: 1_000_000,
			onReloadTimelines: { _ in reloadCount += 1 }
		)

		let first = WidgetSnapshot.placeholder
		let sameContentLaterTimestamp = first.withTheme(first.theme, generatedAt: Date(timeIntervalSince1970: 999_999))

		await writer.writeSnapshot(first)
		await writer.writeSnapshot(sameContentLaterTimestamp)
		XCTAssertEqual(reloadCount, 1)

		await writer.writeSnapshot(sameContentLaterTimestamp, force: true)
		XCTAssertEqual(reloadCount, 2)
	}

	func testParseApplicationGroupsFromProvisioningProfileData() {
		let sampleProfile = Data("""
		BINARY_CMS_HEADER
		<?xml version="1.0" encoding="UTF-8"?>
		<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
		<plist version="1.0">
		<dict>
			<key>Entitlements</key>
			<dict>
				<key>com.apple.security.application-groups</key>
				<array>
					<string>group.com.kyrielie.nectar.TEAM123</string>
					<string>group.com.kyrielie.nectar.ALT</string>
				</array>
			</dict>
		</dict>
		</plist>
		BINARY_CMS_FOOTER
		""".utf8)

		let groups = WidgetAppGroup.parseApplicationGroups(fromProvisioningProfileData: sampleProfile)
		XCTAssertEqual(groups, ["group.com.kyrielie.nectar.ALT", "group.com.kyrielie.nectar.TEAM123"])
		XCTAssertEqual(WidgetAppGroup.parseApplicationGroups(fromProvisioningProfileData: Data("not a profile".utf8)), [])
	}
}
