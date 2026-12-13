//
//  CurrentActivityViewModelTests.swift
//  Nectar-iOSTests
//

import ActivityLog
import XCTest
@testable import Nectar

@MainActor
final class CurrentActivityViewModelTests: XCTestCase {

	func testDisplayTextRendersTitlesForAO3AndExportKinds() {
		let chapterActivity = Activity(id: 1, owner: .app, kind: .fetchAO3Chapter(workID: "12345"), detail: "Sample Work")
		let chapterText = CurrentActivityViewModel.displayText(for: chapterActivity)
		XCTAssertFalse(chapterText.title.isEmpty)
		XCTAssertEqual(chapterText.detail, "Sample Work")

		let kudosActivity = Activity(id: 2, owner: .ao3KudosManager, kind: .leaveAO3Kudos(workID: "67890"), detail: nil)
		let kudosText = CurrentActivityViewModel.displayText(for: kudosActivity)
		XCTAssertFalse(kudosText.title.isEmpty)
		XCTAssertEqual(kudosText.detail, "67890")

		let epubActivity = Activity(id: 3, owner: .app, kind: .exportEPUB(title: "My Story"), detail: nil)
		let epubText = CurrentActivityViewModel.displayText(for: epubActivity)
		XCTAssertFalse(epubText.title.isEmpty)
		XCTAssertEqual(epubText.detail, "My Story")

		let importActivity = Activity(id: 4, owner: .app, kind: .importAO3Links, detail: "Read Later")
		let importText = CurrentActivityViewModel.displayText(for: importActivity)
		XCTAssertFalse(importText.title.isEmpty)
		XCTAssertEqual(importText.detail, "Read Later")
	}
}
