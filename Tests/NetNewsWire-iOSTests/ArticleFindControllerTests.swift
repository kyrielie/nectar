//
//  ArticleFindControllerTests.swift
//  NetNewsWire-iOSTests
//

import XCTest
@testable import Nectar

final class ArticleFindControllerTests: XCTestCase {

	func testNextSelectedResultClampsAtTotal() {
		XCTAssertEqual(ArticleFindController.nextSelectedResult(current: 1, total: 3), 2)
		XCTAssertEqual(ArticleFindController.nextSelectedResult(current: 2, total: 3), 3)
		XCTAssertNil(ArticleFindController.nextSelectedResult(current: 3, total: 3))
		XCTAssertNil(ArticleFindController.nextSelectedResult(current: 0, total: 0))
	}

	func testPreviousSelectedResultClampsAtOne() {
		XCTAssertEqual(ArticleFindController.previousSelectedResult(current: 3), 2)
		XCTAssertEqual(ArticleFindController.previousSelectedResult(current: 2), 1)
		XCTAssertNil(ArticleFindController.previousSelectedResult(current: 1))
		XCTAssertNil(ArticleFindController.previousSelectedResult(current: 0))
	}

	func testBottomInsetForKeyboardComputesConstraintAndWebViewInset() {
		let result = ArticleFindController.bottomInsetForKeyboard(
			safeAreaMaxY: 800,
			keyboardMinY: 500,
			searchBarHeight: 44
		)
		XCTAssertEqual(result.constraintConstant, 300, accuracy: 0.001)
		XCTAssertEqual(result.webViewBottomInset, 354, accuracy: 0.001)
	}
}
