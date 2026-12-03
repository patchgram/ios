import XCTest
@testable import Postbox

/// A peer id's text is built from its own `description`s, never from reflection: release builds strip field names
/// (`-disable-reflection-names`), and a reflected `PeerId.Id` then reads "Id()" for every peer, so string keys built
/// from peer ids collide.
final class PeerIdDescriptionTests: XCTestCase {
    private func peerId(namespace: Int32, id: Int64) -> PeerId {
        return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(namespace), id: PeerId.Id._internalFromInt64Value(id))
    }

    func test_interpolatedPeerId_carriesNamespaceAndNumber() {
        XCTAssertEqual("\(self.peerId(namespace: 0, id: 5002666613))", "0:5002666613")
        XCTAssertEqual(String(describing: self.peerId(namespace: 2, id: 2200981741)), "2:2200981741")
    }

    func test_idPart_isDescribedByItsNumber() {
        XCTAssertEqual("\(PeerId.Id._internalFromInt64Value(777000))", "777000")
    }

    func test_distinctPeersOfOneNamespace_haveDistinctText() {
        XCTAssertNotEqual("\(self.peerId(namespace: 0, id: 1))", "\(self.peerId(namespace: 0, id: 2))")
    }
}
