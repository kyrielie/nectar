//
//  LabelSizerCacheTests.swift
//  Nectar-iOSTests
//

import UIKit
import XCTest
@testable import Nectar

@MainActor
final class LabelSizerCacheTests: XCTestCase {

	override func setUp() {
		super.setUp()
		MainActor.assumeIsolated {
			MultilineUILabelSizer.emptyCache()
			SingleLineUILabelSizer.emptyCache()
		}
	}

	override func tearDown() {
		MainActor.assumeIsolated {
			MultilineUILabelSizer.emptyCache()
			SingleLineUILabelSizer.emptyCache()
		}
		super.tearDown()
	}

	func testMultilineLabelSizerCapsCacheAtMaxEntries() {
		let font = UIFont.preferredFont(forTextStyle: .body)
		let count = MultilineUILabelSizer.maxCacheEntries + 25
		for index in 0..<count {
			_ = MultilineUILabelSizer.size(for: "Work title \(index)", font: font, numberOfLines: 2, width: 300)
		}
		XCTAssertLessThanOrEqual(MultilineUILabelSizer.cachedEntryCount, MultilineUILabelSizer.maxCacheEntries)

		MultilineUILabelSizer.emptyCache()
		XCTAssertEqual(MultilineUILabelSizer.cachedEntryCount, 0)
	}

	func testSingleLineLabelSizerCapsCacheAtMaxEntries() {
		let font = UIFont.preferredFont(forTextStyle: .footnote)
		let count = SingleLineUILabelSizer.maxCacheEntries + 25
		for index in 0..<count {
			_ = SingleLineUILabelSizer.size(for: "Author \(index)", font: font)
		}
		XCTAssertLessThanOrEqual(SingleLineUILabelSizer.cachedEntryCount, SingleLineUILabelSizer.maxCacheEntries)

		SingleLineUILabelSizer.emptyCache()
		XCTAssertEqual(SingleLineUILabelSizer.cachedEntryCount, 0)
	}
}
