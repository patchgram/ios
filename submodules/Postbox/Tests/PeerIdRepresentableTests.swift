import XCTest
@testable import Postbox

/// A Bot API style channel id (-100…) given as the bare id cannot be packed; the peer table must answer
/// "no peer" for it instead of trapping in `toInt64()`.
final class PeerIdRepresentableTests: XCTestCase {
    func testBotApiStyleIdIsNotRepresentable() {
        let bad = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(2), id: PeerId.Id._internalFromInt64Value(-1001524447354))
        XCTAssertFalse(bad.isRepresentableAsInt64)
        let good = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(2), id: PeerId.Id._internalFromInt64Value(1524447354))
        XCTAssertTrue(good.isRepresentableAsInt64)
        let smallNegative = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(2), id: PeerId.Id._internalFromInt64Value(-5))
        XCTAssertTrue(smallNegative.isRepresentableAsInt64)
    }
}
