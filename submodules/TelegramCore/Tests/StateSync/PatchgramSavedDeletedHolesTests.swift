import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// Patchgram "Save deleted messages" against the confirm-first history fills. A message kept as deleted
/// (`PatchgramDeletedMessageAttribute`) is gone on the server for good and stays on purpose, so the fills
/// must not treat it as a missed deletion. They did: the chat-list hole fill put a private chat under a hole
/// from it to the top on every page that fetched the dialog, and each history fill asked about it again and
/// reopened a hole over it (`reopenedIds`). When it was the chat's newest message, the open chat's view was
/// clipped to nothing and went back to its loading spinner on every round.
final class PatchgramSavedDeletedHolesTests: StateSyncTestCase {
    private let rootHole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1))

    private func keepAsDeleted(_ id: MessageId) {
        self.fixture.transaction { transaction -> Void in
            patchgramMarkMessageDeleted(transaction: transaction, id: id)
        }
        XCTAssertTrue(self.fixture.transaction { transaction -> Bool in
            return patchgramShouldPreserveDeletedMessage(transaction: transaction, id: id)
        } ?? false, "precondition: the message is kept as deleted")
    }

    private func fillRootHole(file: StaticString = #filePath, line: UInt = #line) {
        let finished: Signal<Bool, NoError> = fetchChatListHole(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, groupId: .root, hole: self.rootHole)
        |> map { _ -> Bool in }
        |> then(Signal<Bool, NoError>.single(true))
        XCTAssertEqual(self.fixture.wait(finished, file: file, line: line), true, "the fill did not complete", file: file, line: line)
    }

    /// The other side deleted its newest message (11), which this client kept as deleted. The server's top is 10
    /// from then on. A chat-list page naming that top leaves 11 stored and opens no hole over it.
    func testChatListFillOpensNoHoleOverAMessageKeptAsDeleted() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 10, timestamp: self.baseDate, authorId: user, text: "top")
        self.fixture.storeMessage(peerId: user, id: 11, timestamp: self.baseDate + 1, authorId: user, text: "kept as deleted")
        self.keepAsDeleted(self.messageId(user, 11))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 10)], messages: [self.incomingMessage(10, from: 200, date: self.baseDate)], users: [StateSyncApi.user(id: 200, firstName: "U200")])))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))))

        self.fillRootHole()

        XCTAssertEqual(self.fixture.message(self.messageId(user, 11))?.text, "kept as deleted")
        XCTAssertFalse(self.fixture.holes(peerId: user).contains(11), "the chat-list fill put a message kept as deleted under a hole")
        XCTAssertFalse(self.fixture.holes(peerId: user).contains(10))
    }

    /// A history fill whose answer leaves out a message kept as deleted does not ask the server about it and
    /// closes the hole over it: it is no candidate, and no hole is reopened over it.
    func testHistoryFillDoesNotReopenAHoleOverAMessageKeptAsDeleted() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 10, timestamp: self.baseDate, authorId: user, text: "top")
        self.fixture.storeMessage(peerId: user, id: 11, timestamp: self.baseDate + 1, authorId: user, text: "kept as deleted")
        self.keepAsDeleted(self.messageId(user, 11))
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: user, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
        self.server.on("messages.getHistory", .result(StateSyncApi.messages([self.incomingMessage(10, from: 200, date: self.baseDate)])))

        let _ = self.runHistoryFill(peerInput: .direct(peerId: user, threadId: nil), direction: self.downwardFillDirection(user))

        XCTAssertFalse(self.server.requestNames.contains("messages.getMessages"), "the fill asked about a message kept as deleted: \(self.server.requestNames)")
        XCTAssertEqual(self.fixture.message(self.messageId(user, 11))?.text, "kept as deleted")
        XCTAssertFalse(self.fixture.holes(peerId: user).contains(11), "the fill left a message kept as deleted under a hole")
    }
}
