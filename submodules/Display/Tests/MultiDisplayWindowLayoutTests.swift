import XCTest
import UIKit
@testable import Display

/// iPhone Duo window size and keyboard decisions. Postures: FP 466x678, FL 678x466, UP 669x951, UL 951x669.
final class MultiDisplayWindowLayoutTests: XCTestCase {
    // MARK: - Window size

    func test_launchedUnfolded_coverSizedLayoutFollowsTheInnerWindow() {
        // The scene attaches on the inner screen; the layout still has the cover screen's size.
        XCTAssertTrue(multiDisplayWindowSizeNeedsUpdate(stored: CGSize(width: 466.0, height: 678.0), actual: CGSize(width: 669.0, height: 951.0), isInSizeTransition: false))
        XCTAssertTrue(multiDisplayWindowSizeNeedsUpdate(stored: CGSize(width: 466.0, height: 678.0), actual: CGSize(width: 951.0, height: 669.0), isInSizeTransition: false))
    }

    func test_oneStaleDimension_isUpdated() {
        // Unfolded landscape with the cover's width (the chat in a 466pt column) or its landscape height.
        XCTAssertTrue(multiDisplayWindowSizeNeedsUpdate(stored: CGSize(width: 466.0, height: 669.0), actual: CGSize(width: 951.0, height: 669.0), isInSizeTransition: false))
        XCTAssertTrue(multiDisplayWindowSizeNeedsUpdate(stored: CGSize(width: 951.0, height: 466.0), actual: CGSize(width: 951.0, height: 669.0), isInSizeTransition: false))
    }

    func test_insideASizeTransition_theTransitionWins() {
        XCTAssertFalse(multiDisplayWindowSizeNeedsUpdate(stored: CGSize(width: 678.0, height: 466.0), actual: CGSize(width: 951.0, height: 669.0), isInSizeTransition: true))
    }

    func test_matchingOrEmptySize_isLeftAlone() {
        XCTAssertFalse(multiDisplayWindowSizeNeedsUpdate(stored: CGSize(width: 951.0, height: 669.0), actual: CGSize(width: 951.0, height: 669.0), isInSizeTransition: false))
        XCTAssertFalse(multiDisplayWindowSizeNeedsUpdate(stored: CGSize(width: 951.0, height: 669.0), actual: CGSize(width: 951.3, height: 669.0), isInSizeTransition: false))
        XCTAssertFalse(multiDisplayWindowSizeNeedsUpdate(stored: CGSize(width: 466.0, height: 678.0), actual: CGSize(), isInSizeTransition: false))
    }

    // MARK: - Keyboard

    func test_hiddenKeyboardInCoverCoordinates_isNoKeyboard() {
        // `{{0, 466}, {678, 0}}` on the 669pt unfolded screen was read as a 203pt keyboard.
        XCTAssertEqual(multiDisplayKeyboardHeight(endFrameHeight: 0.0, endFrameMinYInWindow: 466.0, windowHeight: 669.0), 0.0)
    }

    func test_keyboardBelowTheWindow_isNoKeyboard() {
        XCTAssertEqual(multiDisplayKeyboardHeight(endFrameHeight: 300.0, endFrameMinYInWindow: 669.0, windowHeight: 669.0), 0.0)
        XCTAssertEqual(multiDisplayKeyboardHeight(endFrameHeight: 300.0, endFrameMinYInWindow: 951.0, windowHeight: 669.0), 0.0)
    }

    func test_visibleKeyboard_isMeasuredFromTheWindowBottom() {
        XCTAssertEqual(multiDisplayKeyboardHeight(endFrameHeight: 291.0, endFrameMinYInWindow: 378.0, windowHeight: 669.0), 291.0)
        XCTAssertEqual(multiDisplayKeyboardHeight(endFrameHeight: 336.0, endFrameMinYInWindow: 342.0, windowHeight: 678.0), 336.0)
    }
}
