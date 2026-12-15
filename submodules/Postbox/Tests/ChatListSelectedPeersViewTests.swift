import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

/// A chat list view of exactly some chats (`ChatListFilterPredicate(onlyPeerIds:includeAdditionalPeerGroupIds:)`), which
/// Chat Links and Recent Chats use. It looks the chats up by id, and must show what the same choice made by a filter
/// shows: the chats as ordinary rows by their newest message, in the groups asked for, without the hidden ones.
final class ChatListSelectedPeersViewTests: XCTestCase {
    private static let archive = PeerGroupId.group(1)
    private let namespace = PostboxFixture.messageNamespace
    private var fixture: PostboxFixture!
    private var nextMessageId: Int32 = 1

    private var selected: Set<PeerId> {
        return Set([self.peerId(1), self.peerId(3), self.peerId(5)])
    }

    override func tearDown() {
        self.fixture?.close()
        self.fixture = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func peerId(_ index: Int) -> PeerId {
        return MessageHistoryTableFixture.peerId(Int64(1000 + index))
    }

    private func setUpChats(count: Int = 8, missing: Set<Int> = []) {
        self.fixture?.close()
        self.fixture = PostboxFixture(name: "ChatListSelectedPeersViewTests")
        self.nextMessageId = 1
        self.fixture.transaction { transaction in
            let indices = (0 ..< count).filter { !missing.contains($0) }
            transaction.updatePeersInternal(indices.map { FixturePeer(id: self.peerId($0), title: "p") }, update: { _, updated in updated })
            for index in indices {
                self.include(transaction, self.peerId(index), in: .root)
                self.send(transaction, to: self.peerId(index), timestamp: Int32(1000 + index * 10))
            }
        }
    }

    private func include(_ transaction: Transaction, _ peerId: PeerId, in groupId: PeerGroupId) {
        transaction.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(groupId: groupId, pinningIndex: nil, minTimestamp: nil))
    }

    private func send(_ transaction: Transaction, to peerId: PeerId, timestamp: Int32) {
        let id = self.nextMessageId
        self.nextMessageId += 1
        let _ = transaction.addMessages([MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peerId, namespace: self.namespace, id: id), timestamp: timestamp, text: "m", flags: [.Incoming])], location: .Random)
    }

    private func observe(_ predicate: ChatListFilterPredicate, count: Int = 4) -> PostboxFixture.Recorder<ChatListView> {
        return self.fixture.observe(self.fixture.postbox.tailChatListView(groupId: .root, filterPredicate: predicate, count: count, summaryComponents: ChatListEntrySummaryComponents()) |> map { $0.0 })
    }

    private func observeSelected(archive: Bool = true) -> PostboxFixture.Recorder<ChatListView> {
        let view = self.observe(ChatListFilterPredicate(onlyPeerIds: self.selected, includeAdditionalPeerGroupIds: archive ? [Self.archive] : []))
        self.settle()
        return view
    }

    /// The same chats chosen by a filter over the whole list.
    private func observeFiltered(archive: Bool = true) -> PostboxFixture.Recorder<ChatListView> {
        let selected = self.selected
        let view = self.observe(ChatListFilterPredicate(includePeerIds: [], excludePeerIds: [], pinnedPeerIds: [], messageCounterKind: nil, includeAdditionalPeerGroupIds: archive ? [Self.archive] : [], include: { peer, _, _, _, _ in
            return selected.contains(peer.id)
        }))
        self.settle()
        return view
    }

    private func settle() {
        self.fixture.transaction { _ in }
    }

    /// "chat:message", oldest first.
    private func rows(_ recorder: PostboxFixture.Recorder<ChatListView>) -> [String] {
        return (recorder.values.last?.entries ?? []).map { entry in
            guard case let .MessageEntry(data) = entry else {
                return "hole"
            }
            let pinned = data.index.pinningIndex == nil ? "" : " pinned"
            return "\(data.index.messageIndex.id.peerId.id._internalGetInt64Value() - 1000):\(data.messages.first?.id.id ?? -1) \(data.renderedPeer.peer == nil ? "no peer" : "")\(data.readState?.state.count ?? -1)\(pinned)"
        }
    }

    private func chats(_ recorder: PostboxFixture.Recorder<ChatListView>) -> [Int64] {
        return (recorder.values.last?.entries ?? []).compactMap { entry in
            guard case let .MessageEntry(data) = entry else {
                return nil
            }
            return data.index.messageIndex.id.peerId.id._internalGetInt64Value() - 1000
        }
    }

    // MARK: - Rows

    func testShowsOnlyTheChosenChatsByTheirNewestMessage() {
        self.setUpChats()
        let view = self.observeSelected()
        XCTAssertEqual(self.chats(view), [1, 3, 5])
        self.fixture.transaction { self.send($0, to: self.peerId(1), timestamp: 2000) }
        self.settle()
        XCTAssertEqual(self.chats(view), [3, 5, 1])
    }

    func testAPinnedChatIsOneOrdinaryRowThatFollowsItsMessages() {
        self.setUpChats()
        self.fixture.transaction { $0.setPinnedItemIds(groupId: .root, itemIds: [.peer(self.peerId(3))]) }
        let view = self.observeSelected()
        XCTAssertEqual(self.chats(view), [1, 3, 5])
        self.fixture.transaction { self.send($0, to: self.peerId(3), timestamp: 2000) }
        self.settle()
        XCTAssertEqual(self.chats(view), [1, 5, 3])
        XCTAssertFalse(self.rows(view).contains(where: { $0.contains("pinned") }))
    }

    func testAnArchivedChatStaysOnlyWhereTheArchiveCounts() {
        self.setUpChats()
        let both = self.observeSelected()
        let rootOnly = self.observeSelected(archive: false)
        self.fixture.transaction { self.include($0, self.peerId(3), in: Self.archive) }
        self.settle()
        XCTAssertEqual(self.chats(both), [1, 3, 5])
        XCTAssertEqual(self.chats(rootOnly), [1, 5])
        self.fixture.transaction { self.include($0, self.peerId(3), in: .root) }
        self.settle()
        XCTAssertEqual(self.chats(rootOnly), [1, 3, 5])
    }

    func testAHiddenChatIsLeftOutAlsoWhenItGetsAMessage() {
        self.setUpChats()
        let view = self.observeSelected()
        let hidden = self.fixture.postbox.addHiddenChatIds(peerIds: [self.peerId(3)])
        self.fixture.transaction { self.send($0, to: self.peerId(3), timestamp: 2000) }
        self.settle()
        XCTAssertEqual(self.chats(view), [1, 5])
        hidden.dispose()
        self.fixture.transaction { self.send($0, to: self.peerId(0), timestamp: 2001) }
        self.settle()
        XCTAssertEqual(self.chats(view), [1, 5, 3])
    }

    func testRowDetailsFollowTheirChat() {
        self.setUpChats()
        let view = self.observeSelected()
        self.fixture.transaction { transaction in
            transaction.resetIncomingReadStates([self.peerId(3): [self.namespace: .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 1, count: 7, markedUnread: false)]])
            transaction.updatePeersInternal([FixturePeer(id: self.peerId(5), title: "renamed")], update: { _, updated in updated })
        }
        self.settle()
        let data = (view.values.last?.entries ?? []).compactMap { entry -> ChatListEntry.MessageEntryData? in
            if case let .MessageEntry(data) = entry {
                return data
            }
            return nil
        }
        XCTAssertEqual(data.count, 3)
        XCTAssertEqual(data.first(where: { $0.index.messageIndex.id.peerId == self.peerId(3) })?.readState?.state.count, 7)
        XCTAssertEqual((data.first(where: { $0.index.messageIndex.id.peerId == self.peerId(5) })?.renderedPeer.peer as? FixturePeer)?.title, "renamed")
    }

    func testAnotherChatsMessageDoesNotUpdateTheView() {
        self.setUpChats()
        let view = self.observeSelected()
        let count = view.values.count
        self.fixture.transaction { self.send($0, to: self.peerId(0), timestamp: 2000) }
        self.settle()
        XCTAssertEqual(view.values.count, count)
    }

    // MARK: - Loading the list

    private func holes() -> PostboxFixture.Recorder<ChatListHolesView> {
        let view = self.fixture.observe(self.fixture.postbox.chatListHolesView())
        self.settle()
        return view
    }

    private func hole(_ timestamp: Int32) -> ChatListHole {
        return ChatListHole(index: MessageIndex(id: MessageId(peerId: self.peerId(90), namespace: self.namespace, id: 1), timestamp: timestamp))
    }

    func testAMissingChatAsksForTheHighestHoleUntilItArrives() {
        self.setUpChats(missing: [5])
        self.fixture.transaction { transaction in
            transaction.addChatListHole(groupId: .root, hole: self.hole(1035))
            transaction.addChatListHole(groupId: Self.archive, hole: self.hole(900))
        }
        let holes = self.holes()
        let view = self.observeSelected()
        XCTAssertEqual(self.chats(view), [1, 3], "a chat below a hole is shown")
        XCTAssertEqual(holes.values.last?.entries, [ChatListHolesEntry(groupId: .root, hole: self.hole(1035))])

        self.fixture.transaction { $0.replaceChatListHole(groupId: .root, index: self.hole(1035).index, hole: self.hole(500)) }
        self.settle()
        XCTAssertEqual(holes.values.last?.entries, [ChatListHolesEntry(groupId: Self.archive, hole: self.hole(900))])

        self.fixture.transaction { transaction in
            transaction.updatePeersInternal([FixturePeer(id: self.peerId(5), title: "p")], update: { _, updated in updated })
            self.include(transaction, self.peerId(5), in: Self.archive)
            self.send(transaction, to: self.peerId(5), timestamp: 950)
        }
        self.settle()
        XCTAssertEqual(self.chats(view), [5, 1, 3])
        XCTAssertEqual(holes.values.last?.entries, [], "nothing is missing, so nothing is loaded")
    }

    func testNothingIsLoadedWhenEveryChatIsThere() {
        self.setUpChats()
        self.fixture.transaction { $0.addChatListHole(groupId: .root, hole: self.hole(900)) }
        let holes = self.holes()
        let _ = self.observeSelected()
        XCTAssertEqual(holes.values.last?.entries, [])
        self.fixture.transaction { $0.updatePeerChatListInclusion(self.peerId(3), inclusion: .notIncluded) }
        self.settle()
        XCTAssertEqual(holes.values.last?.entries, [ChatListHolesEntry(groupId: .root, hole: self.hole(900))])
        self.fixture.transaction { $0.replaceChatListHole(groupId: .root, index: self.hole(900).index, hole: nil) }
        self.settle()
        XCTAssertEqual(holes.values.last?.entries, [], "a list loaded to its end is not asked for again")
    }

    // MARK: - Against the filter

    private struct Random {
        var state: UInt64
        mutating func next(_ bound: Int) -> Int {
            self.state = self.state &* 6364136223846793005 &+ 1442695040888963407
            return Int((self.state >> 33) % UInt64(bound))
        }
    }

    /// Random changes; after each, the live view shows what a filter over the whole list, opened now, shows.
    func testMatchesAFreshFilteredViewAfterRandomChanges() {
        for seed in 0 ..< 120 {
            self.setUpChats(missing: seed % 3 == 0 ? [5] : [])
            let usesArchive = seed % 2 == 0
            var random = Random(state: UInt64(seed + 1))
            let live = self.observeSelected(archive: usesArchive)
            var timestamp: Int32 = 2000
            var hidden: Disposable?
            for step in 0 ..< 25 {
                let operation = random.next(9)
                let who = self.peerId(random.next(8))
                let groupId: PeerGroupId = random.next(3) == 0 ? Self.archive : .root
                let count = random.next(3)
                timestamp += 1
                if operation == 7 {
                    if let current = hidden {
                        current.dispose()
                        hidden = nil
                    } else {
                        hidden = self.fixture.postbox.addHiddenChatIds(peerIds: [who])
                    }
                }
                self.fixture.transaction { transaction in
                    switch operation {
                    case 0, 1:
                        if transaction.getPeer(who) == nil {
                            transaction.updatePeersInternal([FixturePeer(id: who, title: "late")], update: { _, updated in updated })
                            self.include(transaction, who, in: .root)
                        }
                        self.send(transaction, to: who, timestamp: timestamp)
                    case 2:
                        let pinned = (0 ..< count).map { self.peerId(($0 * 3 + Int(timestamp)) % 8) }.filter { transaction.getPeerChatListIndex($0)?.0 == .root }
                        transaction.setPinnedItemIds(groupId: .root, itemIds: pinned.map { .peer($0) })
                    case 3:
                        if transaction.getPeer(who) != nil {
                            self.include(transaction, who, in: groupId)
                        }
                    case 4:
                        transaction.updatePeerChatListInclusion(who, inclusion: .notIncluded)
                    case 5:
                        if let top = transaction.getTopPeerMessageIndex(peerId: who) {
                            transaction.deleteMessages([top.id], forEachMedia: nil)
                        }
                    case 6:
                        transaction.resetIncomingReadStates([who: [self.namespace: .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 1, count: Int32(count), markedUnread: false)]])
                    default:
                        transaction.updatePeersInternal([FixturePeer(id: self.peerId(0), title: "z\(timestamp)")], update: { _, updated in updated })
                    }
                }
                self.settle()
                let expected = self.rows(self.observeFiltered(archive: usesArchive))
                let actual = self.rows(live)
                if actual != expected {
                    XCTFail("seed \(seed) step \(step) operation \(operation): \(actual), a filter shows \(expected)")
                    break
                }
            }
            hidden?.dispose()
        }
    }
}
