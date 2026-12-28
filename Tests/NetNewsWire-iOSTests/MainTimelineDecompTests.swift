//
//  MainTimelineDecompTests.swift
//  NetNewsWire-iOSTests
//

import XCTest
@testable import Nectar

@MainActor
final class MainTimelineDecompTests: XCTestCase {

	func testAO3LoadMoreFooterViewIntrinsicSizeTracksState() {
		let footer = AO3LoadMoreFooterView()
		footer.state = .hidden
		XCTAssertEqual(footer.intrinsicContentSize, .zero)

		footer.state = .loadMore
		XCTAssertEqual(footer.intrinsicContentSize.height, 44)

		footer.state = .loading
		XCTAssertEqual(footer.intrinsicContentSize.height, 44)

		footer.state = .error("Rate limited")
		XCTAssertEqual(footer.intrinsicContentSize.height, 44)
	}

	func testObserverBagUnregistersOnDeinit() {
		let center = NotificationCenter()
		let name = Notification.Name("MainTimelineDecompTests.Ping")
		var firedCount = 0

		autoreleasepool {
			let bag = ObserverBag(center: center)
			bag.observe(name: name, object: nil, queue: nil) { _ in
				MainActor.assumeIsolated {
					firedCount += 1
				}
			}
			center.post(name: name, object: nil)
			XCTAssertEqual(firedCount, 1)
		}

		center.post(name: name, object: nil)
		XCTAssertEqual(firedCount, 1)
	}
}
