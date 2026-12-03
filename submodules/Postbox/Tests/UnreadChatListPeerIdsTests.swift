import Foundation
import XCTest
@testable import Postbox

/// "Read All" on a folder marks read exactly the chats `getUnreadChatListPeerIds` returns. They must be the unread chats
/// the folder's list shows and its badge counts: a chat the badge counts but this misses keeps the badge after the read.
final class UnreadChatListPeerIdsTests: XCTestCase {
    private var fixture: PostboxFixture!

    private let namespace = PostboxFixture.messageNamespace
    private let forumId = MessageHistoryTableFixture.peerId(900)
    private let userId = MessageHistoryTableFixture.peerId(901)
    private let secretChatId = MessageHistoryTableFixture.peerId(902)

    override func setUp() {
        super.setUp()
        self.fixture = PostboxFixture(name: "UnreadChatListPeerIdsTests")
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    private func message(peerId: PeerId, id: Int32, threadId: Int64? = nil) -> StoreMessage {
        return StoreMessage(id: MessageId(peerId: peerId, namespace: self.namespace, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadId, timestamp: 1000 + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "m\(id)", attributes: [], media: [])
    }

    private func threadInfo(unreadCount: Int32) -> StoredMessageHistoryThreadInfo {
        return StoredMessageHistoryThreadInfo(data: CodableEntry(data: Data()), summary: StoredMessageHistoryThreadInfo.Summary(totalUnreadCount: unreadCount, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0))
    }

    private func readState(count: Int32) -> PeerReadState {
        return .idBased(maxIncomingReadId: count == 0 ? 1 : 0, maxOutgoingReadId: 0, maxKnownId: 1, count: count, markedUnread: false)
    }

    private func unreadPeerIds(predicate: ChatListFilterPredicate?) -> [PeerId] {
        return self.fixture.transaction { transaction in
            return transaction.getUnreadChatListPeerIds(groupId: .root, filterPredicate: predicate, additionalFilter: nil, stopOnFirstMatch: false)
        } ?? []
    }

    /// A forum's unread state is its topics': the list shows it unread and the totals count it while the forum's own
    /// read state says read.
    func testAForumWithAnUnreadTopicIsUnreadWhateverItsOwnReadState() {
        self.fixture.transaction { transaction in
            transaction.updatePeersInternal([FixturePeer(id: self.forumId, title: "Forum", isForum: true)], update: { _, updated in updated })
            transaction.updatePeerChatListInclusion(self.forumId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            let _ = transaction.addMessages([self.message(peerId: self.forumId, id: 1, threadId: 1)], location: .Random)
            transaction.resetIncomingReadStates([self.forumId: [self.namespace: self.readState(count: 0)]])
            transaction.setMessageHistoryThreadInfo(peerId: self.forumId, threadId: 1, info: self.threadInfo(unreadCount: 2))
        }

        XCTAssertEqual(self.unreadPeerIds(predicate: nil), [self.forumId])
    }

    /// Guard: a forum whose topics are read is not returned, though its own read state still counts messages.
    func testAForumWithReadTopicsIsReadWhateverItsOwnReadState() {
        self.fixture.transaction { transaction in
            transaction.updatePeersInternal([FixturePeer(id: self.forumId, title: "Forum", isForum: true)], update: { _, updated in updated })
            transaction.updatePeerChatListInclusion(self.forumId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            let _ = transaction.addMessages([self.message(peerId: self.forumId, id: 1, threadId: 1)], location: .Random)
            transaction.resetIncomingReadStates([self.forumId: [self.namespace: self.readState(count: 3)]])
            transaction.setMessageHistoryThreadInfo(peerId: self.forumId, threadId: 1, info: self.threadInfo(unreadCount: 0))
        }

        XCTAssertEqual(self.unreadPeerIds(predicate: nil), [])
    }

    /// A secret chat with a contact is a contact's chat to the list and the totals, which resolve its contact status
    /// through its user. A Contacts-only folder showed and counted it, and reading the folder skipped it.
    func testASecretChatTakesItsContactStatusFromItsUser() {
        self.fixture.transaction { transaction in
            transaction.updatePeersInternal([
                FixturePeer(id: self.userId, title: "User"),
                FixturePeer(id: self.secretChatId, title: "Secret", associatedPeerId: self.userId, associatedPeerOverridesIdentity: true, notificationSettingsPeerId: self.userId),
            ], update: { _, updated in updated })
            transaction.replaceContactPeerIds([self.userId])
            transaction.updatePeerChatListInclusion(self.secretChatId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            let _ = transaction.addMessages([self.message(peerId: self.secretChatId, id: 1)], location: .Random)
            transaction.resetIncomingReadStates([self.secretChatId: [self.namespace: self.readState(count: 1)]])
        }
        let contactsOnly = ChatListFilterPredicate(includePeerIds: [], excludePeerIds: [], pinnedPeerIds: [], messageCounterKind: nil, includeAdditionalPeerGroupIds: [], include: { _, _, _, isContact, _ in
            return isContact
        })

        XCTAssertEqual(self.unreadPeerIds(predicate: contactsOnly), [self.secretChatId])
    }
}
