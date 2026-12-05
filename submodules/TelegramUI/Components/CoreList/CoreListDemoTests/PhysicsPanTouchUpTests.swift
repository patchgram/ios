import XCTest
import UIKit
@testable import CoreListDemo

/// A touch the list's pan stops receiving (another recognizer won it: a row's swipe, a pager, the chat's swipe to
/// reply) still reports its lift, so content caught overscrolled at touch-down springs back
/// (`PhysicsScrollEngine.handleTouchUp`). A failed recognizer gets no `touchesEnded`; its `reset()` is the only notice
/// that the touch is over.
final class PhysicsPanTouchUpTests: XCTestCase {
    func test_aResetWithoutTheTouchEndingReportsTheTouchUpOnce() {
        let pan = PhysicsPanGestureRecognizer(target: nil, action: nil)
        var ups = 0
        pan.onTouchUp = { ups += 1 }
        pan.noteTouchDown(timestamp: 1.0)
        pan.reset()
        XCTAssertEqual(ups, 1, "the failed pan's reset reports the touch-up the engine never got")
        pan.reset()
        XCTAssertEqual(ups, 1, "only once per touch")
    }

    func test_aTouchThatEndedReportsItsUpOnlyOnce() {
        let pan = PhysicsPanGestureRecognizer(target: nil, action: nil)
        var ups = 0
        pan.onTouchUp = { ups += 1 }
        pan.noteTouchDown(timestamp: 1.0)
        pan.noteTouchUp()
        pan.reset()
        XCTAssertEqual(ups, 1, "the reset after a delivered lift adds nothing")
    }

    func test_aResetWithoutATouchReportsNothing() {
        let pan = PhysicsPanGestureRecognizer(target: nil, action: nil)
        var ups = 0
        pan.onTouchUp = { ups += 1 }
        pan.reset()
        XCTAssertEqual(ups, 0, "trackpad scrolls send no touch, and their reset reports none")
    }

    /// A second finger joining a drag is not a new touch-down, and one of two lifting is not the touch-up: reported
    /// per finger, the engine took the drag for a tap and resumed the edge bounce under the still-moving finger.
    func test_aSecondFingerReportsNeitherATouchDownNorATouchUp() {
        let pan = PhysicsPanGestureRecognizer(target: nil, action: nil)
        var downs: [TimeInterval] = []
        var ups = 0
        pan.onTouchDown = { downs.append($0) }
        pan.onTouchUp = { ups += 1 }
        XCTAssertTrue(pan.noteTouchesBegan(count: 1, timestamp: 1.0))
        XCTAssertFalse(pan.noteTouchesBegan(count: 1, timestamp: 1.2), "the second finger is not a new touch")
        pan.noteTouchesLifted(count: 1)
        XCTAssertEqual(ups, 0, "one finger is still down")
        XCTAssertFalse(pan.noteTouchesBegan(count: 1, timestamp: 1.4), "a finger put back down mid-drag")
        pan.noteTouchesLifted(count: 1)
        pan.noteTouchesLifted(count: 1)
        XCTAssertEqual(downs, [1.0])
        XCTAssertEqual(ups, 1, "the last finger lifting is the touch-up")
        pan.reset()
        XCTAssertEqual(ups, 1)
    }

    func test_twoFingersLandingTogetherAreOneTouch() {
        let pan = PhysicsPanGestureRecognizer(target: nil, action: nil)
        var downs = 0
        var ups = 0
        pan.onTouchDown = { _ in downs += 1 }
        pan.onTouchUp = { ups += 1 }
        pan.noteTouchesBegan(count: 2, timestamp: 1.0)
        pan.noteTouchesLifted(count: 1)
        XCTAssertEqual(ups, 0)
        pan.noteTouchesLifted(count: 1)
        XCTAssertEqual(downs, 1)
        XCTAssertEqual(ups, 1)
    }

    func test_aResetWithOneOfTwoFingersStillDownStartsTheNextTouchFresh() {
        let pan = PhysicsPanGestureRecognizer(target: nil, action: nil)
        var downs = 0
        var ups = 0
        pan.onTouchDown = { _ in downs += 1 }
        pan.onTouchUp = { ups += 1 }
        pan.noteTouchesBegan(count: 2, timestamp: 1.0)
        pan.reset()
        XCTAssertEqual(ups, 1, "the failed pan's reset still reports the lift")
        XCTAssertTrue(pan.noteTouchesBegan(count: 1, timestamp: 2.0), "the next finger is a new touch")
        pan.noteTouchesLifted(count: 1)
        XCTAssertEqual(downs, 2)
        XCTAssertEqual(ups, 2)
    }

    func test_theTouchDownStillReachesTheEngine() {
        let pan = PhysicsPanGestureRecognizer(target: nil, action: nil)
        var downs: [TimeInterval] = []
        pan.onTouchDown = { downs.append($0) }
        pan.noteTouchDown(timestamp: 2.5)
        XCTAssertEqual(downs, [2.5])
    }
}
