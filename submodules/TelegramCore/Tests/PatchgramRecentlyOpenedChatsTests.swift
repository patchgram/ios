import Foundation
import XCTest
import Postbox
import SwiftSignalKit
@testable import TelegramCore

/// The Recent Chats panel's history of opened chats: most recently opened first, one entry per chat
/// or topic, bounded, and kept in the account's database across relaunches.
final class PatchgramRecentlyOpenedChatsTests: XCTestCase {
    private var postbox: Postbox!
    private var directory: URL!

    private func peer(_ id: Int64) -> PeerId {
        return PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id))
    }

    private func key(_ id: Int64, _ threadId: Int64? = nil) -> PatchgramRecentlyOpenedChatKey {
        return PatchgramRecentlyOpenedChatKey(peerId: self.peer(id).toInt64(), threadId: threadId)
    }

    private func open() throws -> Postbox {
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(count: 32))), salt: try XCTUnwrap(.init(data: Data(count: 16))))
        let opened = try value(openPostbox(basePath: directory.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: Int32(Date().timeIntervalSince1970), isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: false)
            |> filter { result in
                if case .upgrading = result { return false }
                return true
            })
        guard case let .postbox(postbox) = opened else {
            throw NSError(domain: "PatchgramRecentlyOpenedChatsTests", code: 1)
        }
        return postbox
    }

    private func close() throws {
        if let postbox = postbox {
            let _ = try value(postbox.transaction { _ in })
            let _ = try value(postbox.mediaBox.storageBox.all())
            let _ = try value(postbox.mediaBox.cacheStorageBox.all())
            postbox.mediaBox.dataQueue.sync {}
        }
        postbox = nil
        Postbox.sharedQueue.sync {}
    }

    override func setUpWithError() throws {
        initializeAccountManagement()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("recently-opened-chats-tests-" + UUID().uuidString)
        postbox = try open()
    }

    override func tearDownWithError() throws {
        try close()
        if let directory = directory {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func value<T>(_ signal: Signal<T, NoError>, file: StaticString = #filePath, line: UInt = #line) throws -> T {
        let completed = expectation(description: "signal completed")
        let result = Atomic<T?>(value: nil)
        let disposable = (signal |> take(1)).start(next: { value in
            let _ = result.swap(value)
        }, completed: { completed.fulfill() })
        defer { disposable.dispose() }
        wait(for: [completed], timeout: 15)
        return try XCTUnwrap(result.with { $0 }, file: file, line: line)
    }

    private func noteOpened(_ id: Int64, _ threadId: Int64? = nil) throws {
        let finished = expectation(description: "open recorded")
        let disposable = _internal_patchgramNoteChatOpened(postbox: postbox, peerId: peer(id), threadId: threadId).start(completed: {
            finished.fulfill()
        })
        defer { disposable.dispose() }
        wait(for: [finished], timeout: 5)
    }

    private func history() throws -> [PatchgramRecentlyOpenedChatKey] {
        return try value(postbox.transaction { transaction in
            PatchgramRecentlyOpenedChats.keys(transaction: transaction)
        })
    }

    func testMostRecentlyOpenedComesFirst() throws {
        try noteOpened(1)
        try noteOpened(2)
        try noteOpened(3)
        XCTAssertEqual(try history(), [key(3), key(2), key(1)])
    }

    func testReopeningMovesTheChatToTheFrontWithoutDuplicating() throws {
        try noteOpened(1)
        try noteOpened(2)
        try noteOpened(3)
        try noteOpened(1)
        XCTAssertEqual(try history(), [key(1), key(3), key(2)])
        try noteOpened(1)
        XCTAssertEqual(try history(), [key(1), key(3), key(2)])
    }

    func testTopicsAreSeparateEntriesFromTheirChat() throws {
        try noteOpened(1)
        try noteOpened(1, 5)
        try noteOpened(1, 6)
        try noteOpened(1, 5)
        XCTAssertEqual(try history(), [key(1, 5), key(1, 6), key(1)])
    }

    func testHistoryIsBounded() throws {
        let limit = PatchgramRecentlyOpenedChatsPolicy.storedLimit
        for id in 1 ... Int64(limit + 10) {
            try noteOpened(id)
        }
        let history = try history()
        XCTAssertEqual(history.count, limit)
        XCTAssertEqual(history.first, key(Int64(limit + 10)))
        XCTAssertEqual(history.last, key(11), "the least recently opened chats are dropped")
    }

    func testRemovingDropsOnlyThatEntryUntilReopened() throws {
        try noteOpened(1)
        try noteOpened(1, 5)
        try noteOpened(2)
        let finished = expectation(description: "removed")
        let disposable = _internal_patchgramRemoveRecentChat(postbox: postbox, peerId: peer(1), threadId: nil).start(completed: {
            finished.fulfill()
        })
        wait(for: [finished], timeout: 5)
        disposable.dispose()
        XCTAssertEqual(try history(), [key(2), key(1, 5)])
        try noteOpened(1)
        XCTAssertEqual(try history(), [key(1), key(2), key(1, 5)])
    }

    func testHistorySurvivesRelaunch() throws {
        try noteOpened(1)
        try noteOpened(2, 7)
        try noteOpened(3)
        try close()
        postbox = try open()
        XCTAssertEqual(try history(), [key(3), key(2, 7), key(1)])
    }
}
