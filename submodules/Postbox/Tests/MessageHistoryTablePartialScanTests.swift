import Foundation
import XCTest
@testable import Postbox

/// The whole-history scan in parts (`scanMessageAttributes(after:)`), which long walks use so that they do not hold the
/// postbox queue: however it is cut, it visits each message once, in the order of the scan in one piece.
final class MessageHistoryTablePartialScanTests: XCTestCase {
    private func scan(_ fixture: MessageHistoryTableFixture, partLength: Int) -> (visited: [MessageId], parts: Int) {
        var visited: [MessageId] = []
        var parts = 0
        var position: MessageIndex?
        repeat {
            // Each part in a transaction of its own, as the callers run them.
            position = fixture.transaction { table, _ in
                var count = 0
                return table.scanMessageAttributes(after: position) { index, _ in
                    visited.append(index.id)
                    count += 1
                    return count < partLength
                }
            }
            parts += 1
        } while position != nil && parts < 100
        return (visited, parts)
    }

    func testPartsVisitEveryMessageOnce() {
        let fixture = MessageHistoryTableFixture(name: "MessageHistoryTablePartialScanTests")
        var messages: [StoreMessage] = []
        for peer in [Int64(1), 2, 777] {
            for id in Int32(1) ... 5 {
                // Ids against time: the key orders a peer's messages by timestamp.
                messages.append(MessageHistoryTableFixture.storeMessage(id: MessageHistoryTableFixture.messageId(peer: peer, id: id), timestamp: 100 - id))
            }
        }
        fixture.addMessages(messages)

        var whole: [MessageId] = []
        fixture.transaction { table, _ in
            table.scanMessageAttributes(peerId: nil) { id, _ in
                whole.append(id)
                return true
            }
        }
        XCTAssertEqual(Set(whole), Set(messages.compactMap { message -> MessageId? in
            if case let .Id(id) = message.id {
                return id
            }
            return nil
        }))

        for partLength in [1, 2, 5, 14, 15, 16] {
            XCTAssertEqual(self.scan(fixture, partLength: partLength).visited, whole, "parts of \(partLength)")
        }
        XCTAssertEqual(self.scan(fixture, partLength: 16).parts, 1)
    }

    func testEmptyHistoryEndsAtOnce() {
        let (visited, parts) = self.scan(MessageHistoryTableFixture(name: "MessageHistoryTablePartialScanTests"), partLength: 1)
        XCTAssertEqual(visited, [])
        XCTAssertEqual(parts, 1)
    }

    func testGoesOnAfterTheStoppedMessageIsRemoved() {
        let fixture = MessageHistoryTableFixture(name: "MessageHistoryTablePartialScanTests")
        let ids = (Int32(1) ... 3).map { MessageHistoryTableFixture.messageId(peer: 1, id: $0) }
        fixture.addMessages(ids.map { MessageHistoryTableFixture.storeMessage(id: $0, timestamp: $0.id) })

        let position = fixture.transaction { table, _ in
            table.scanMessageAttributes(after: nil) { _, _ in false }
        }
        XCTAssertEqual(position?.id, ids[0])
        fixture.removeMessages([ids[0]])

        var rest: [MessageId] = []
        let end = fixture.transaction { table, _ in
            table.scanMessageAttributes(after: position) { index, _ in
                rest.append(index.id)
                return true
            }
        }
        XCTAssertNil(end)
        XCTAssertEqual(rest, [ids[1], ids[2]])
    }
}
