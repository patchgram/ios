import XCTest
@testable import WebProxyTransport

final class RecoveryTests: XCTestCase {
    func testBriefBackgroundTransitionPreservesStreams() {
        var state = WebProxyRecoveryState(inForeground: true)
        XCTAssertFalse(state.updateForeground(false, now: 10))
        XCTAssertFalse(state.updateForeground(true, now: 11))
        XCTAssertFalse(state.updateForeground(true, now: 100))
    }

    func testLongBackgroundRecoversExactlyOnce() {
        var state = WebProxyRecoveryState(inForeground: true)
        XCTAssertFalse(state.updateForeground(false, now: 10))
        XCTAssertFalse(state.updateForeground(false, now: 60), "duplicate background cannot move deadline")
        XCTAssertTrue(state.updateForeground(true, now: 61))
        XCTAssertFalse(state.updateForeground(true, now: 62))
    }

    func testPathChangeRecoversOnlyWhileForeground() {
        var state = WebProxyRecoveryState(inForeground: true)
        XCTAssertFalse(state.updateNetwork("wifi"), "first snapshot must not discard startup streams")
        XCTAssertFalse(state.updateNetwork("wifi"))
        XCTAssertTrue(state.updateNetwork("cellular"))
        XCTAssertFalse(state.updateForeground(false, now: 10))
        XCTAssertFalse(state.updateNetwork("wifi"), "background callback must not start WebKit")
        XCTAssertTrue(state.updateForeground(true, now: 11), "changed path requires recovery even after brief background")
        XCTAssertFalse(state.updateForeground(true, now: 12))
    }
}
