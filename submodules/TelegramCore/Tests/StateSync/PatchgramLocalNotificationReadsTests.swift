import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// Mentions and reactions read here while "Disable read messages" withholds the receipts (PatchgramLocalNotifications.swift).
/// The server goes on listing and counting them, so what was read here must stay read whatever it answers, and only what is
/// new counts. The scripted server keeps one list of unread messages: a chat's request (no `top_msg_id`) lists it, a request
/// for a thread of a chat that is no forum lists nothing, as Telegram's does. Both targets share it.
final class PatchgramLocalNotificationReadsTests: StateSyncTestCase {
    private let channelId: Int64 = 330
    private let authorId: Int64 = 400
    private let getUnreadMentions = "messages.getUnreadMentions"
    private let getUnreadReactions = "messages.getUnreadReactions"

    private var channel: PeerId!
    private let unread = Atomic<[Int32: Api.Message]>(value: [:])
    /// Forum topics: the messages a topic's request lists.
    private let topicOf = Atomic<[Int32: Int32]>(value: [:])

    override func setUpWithError() throws {
        try super.setUpWithError()
        // The subscription the switch needs, for as long as the test runs.
        PatchgramRuntime.storeEntitlementLockedForTesting(PatchgramPremiumLease(responseData: Data(), requestId: "", method: "", path: "", sessionId: "", requestStartedAt: 0.0, deadline: Double.greatestFiniteMagnitude, bootIdentity: ""))
        PatchgramRuntime.disableReadMessages = true
    }

    override func tearDown() {
        PatchgramRuntime.disableReadMessages = false
        PatchgramRuntime.storeEntitlementLockedForTesting(nil)
        super.tearDown()
    }

    // MARK: - The server

    private func message(_ id: Int32, date: Int32? = nil, mentions: Bool = true, unread: Bool = true, topic: Int32? = nil, editDate: Int32? = nil, editHidden: Bool = false, reactionDates: [Int32] = []) -> Api.Message {
        var flags: Int32 = 1 << 8
        if mentions {
            flags |= 1 << 4
        }
        if mentions && unread {
            flags |= 1 << 5
        }
        if editDate != nil {
            flags |= 1 << 15
        }
        if editHidden {
            flags |= 1 << 21
        }
        var replyTo: Api.MessageReplyHeader?
        if let topic {
            flags |= 1 << 3
            replyTo = .messageReplyHeader(.init(flags: (1 << 3) | (1 << 4), replyToMsgId: topic, replyToPeerId: nil, replyFrom: nil, replyMedia: nil, replyToTopId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, todoItemId: nil, pollOption: nil, quoteRich: nil))
        }
        var reactions: Api.MessageReactions?
        if !reactionDates.isEmpty {
            flags |= 1 << 20
            reactions = self.reactions(reactionDates)
        }
        return .message(.init(flags: flags, flags2: 0, id: id, fromId: StateSyncApi.peerUser(self.authorId), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(self.channelId), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: replyTo, date: date ?? (self.baseDate + id), message: "message", transcriptionTimestamps: nil, media: nil, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: editDate, postAuthor: nil, groupedId: nil, reactions: reactions, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
    }

    /// Unseen reactions, one a date, each from its own user.
    private func reactions(_ dates: [Int32]) -> Api.MessageReactions {
        let reaction: Api.Reaction = .reactionEmoji(.init(emoticon: "a"))
        let recent: [Api.MessagePeerReaction] = dates.enumerated().map { index, date in
            return .messagePeerReaction(.init(flags: 1 << 1, peerId: StateSyncApi.peerUser(self.authorId + Int64(index)), date: date, reaction: reaction))
        }
        return .messageReactions(.init(flags: 1 << 1, results: [.reactionCount(.init(flags: 0, chosenOrder: nil, reaction: reaction, count: Int32(dates.count)))], recentReactions: recent, topReactors: nil))
    }

    private func page(_ messages: [Api.Message]) -> ScriptedAnswer {
        return .result(Api.messages.Messages.channelMessages(.init(flags: 0, pts: 50, count: Int32(messages.count), offsetIdOffset: nil, messages: messages, topics: [], chats: [], users: [StateSyncApi.user(id: self.authorId, firstName: "Author")])))
    }

    private func start(forum: Bool = false) {
        self.launchIdle()
        self.channel = StateSyncFixture.channelPeerId(self.channelId)
        let channel = StateSyncFixture.makeChannel(id: self.channel, accessHash: 1, title: "Group", isBroadcast: false)
        self.fixture.seedChannel(forum ? channel.withUpdatedFlags([.isForum]) : channel, state: ChannelState(pts: 50, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        self.fixture.seedChat(peerId: self.channel)
        let inputPeer: Api.InputPeer = .inputPeerChannel(.init(channelId: self.channelId, accessHash: 1))
        let list: (Data, (Int32?) -> Data) -> [Api.Message] = { [unread, topicOf] payload, request in
            let all = unread.with { $0 }
            let topics = topicOf.with { $0 }
            let ids = all.keys.sorted(by: >)
            if payload == request(nil) {
                return ids.compactMap { all[$0] }
            }
            for topic in Set(topics.values) where payload == request(topic) {
                return ids.filter { topics[$0] == topic }.compactMap { all[$0] }
            }
            return []
        }
        self.server.always(self.getUnreadMentions, { [unowned self] request in
            return self.page(list(request.payload, { topic in
                Api.functions.messages.getUnreadMentions(flags: topic == nil ? 0 : 1, peer: inputPeer, topMsgId: topic, offsetId: 0, addOffset: 0, limit: 100, maxId: 0, minId: 0).1.makeData()
            }))
        })
        self.server.always(self.getUnreadReactions, { [unowned self] request in
            return self.page(list(request.payload, { topic in
                Api.functions.messages.getUnreadReactions(flags: topic == nil ? 0 : 1, peer: inputPeer, topMsgId: topic, savedPeerId: nil, offsetId: 0, addOffset: 0, limit: 100, maxId: 0, minId: 0).1.makeData()
            }))
        })
        for loop in [
            managedConsumePersonalMessagesActions(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager),
            managedReadReactionOrPollVoteActions(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager)
        ] {
            let disposable = loop.start()
            self.addTeardownBlock {
                disposable.dispose()
            }
        }
        self.startValidations()
    }

    /// The account's validations, as a launch starts them.
    private func startValidations() {
        let disposable = managedPatchgramLocalNotifications(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId).start()
        self.addTeardownBlock {
            disposable.dispose()
        }
    }

    // MARK: - Events

    /// The message reaches the server's unread list, and the device unless `delivered` is false.
    private func arrive(_ message: Api.Message, topic: Int32? = nil, delivered: Bool = true) {
        let id = message.id(namespace: Namespaces.Message.Cloud)!.id
        let _ = self.unread.modify { current in
            var current = current
            current[id] = message
            return current
        }
        if let topic {
            let _ = self.topicOf.modify { current in
                var current = current
                current[id] = topic
                return current
            }
        }
        if delivered {
            self.store(message)
        }
    }

    private func store(_ message: Api.Message) {
        self.fixture.transaction { transaction -> Void in
            let isForum = transaction.getPeer(self.channel)?.isForumOrMonoForum ?? false
            let stored = StoreMessage(apiMessage: message, accountPeerId: StateSyncFixture.accountPeerId, peerIsForum: isForum)!
            let _ = transaction.addMessages([stored], location: .Random)
        }
    }

    /// The server's count of the key, as a chat list page or a confirmation writes it.
    private func writeServerCount(_ kind: MessageCounterKind, threadId: Int64? = nil) {
        let ids = self.unread.with { $0 }.keys
        self.fixture.transaction { transaction -> Void in
            writeServerMessageCounter(transaction: transaction, peerId: self.channel, threadId: threadId, counterKind: kind, topMessageId: ids.max() ?? 1, count: Int32(ids.count), kind: .page)
        }
        self.settle()
    }

    /// Until no validation is left: each finished one ends its scope's pending mark.
    private func settle(file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(20.0)
        var quiet = 0
        while Date() < deadline {
            let isBusy = self.fixture.transaction { transaction -> Bool in
                return !patchgramPendingLocalNotificationValidations(transaction: transaction).isEmpty
                    || !transaction.getPendingMessageActions(type: .consumeUnseenPersonalMessage).isEmpty
                    || !transaction.getPendingMessageActions(type: .readReactionOrPollVote).isEmpty
            } ?? true
            quiet = isBusy ? 0 : quiet + 1
            if quiet >= 5 {
                return
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        XCTFail("the validations did not end", file: file, line: line)
    }

    /// What `AccountViewTracker.updateMarkMentionsSeenForMessageIds` and its reactions' sibling do for a message shown.
    private func view(_ id: Int32, _ kind: MessageCounterKind) {
        self.fixture.transaction { transaction -> Void in
            let id = self.messageId(self.channel, id)
            patchgramRecordLocalNotificationRead(transaction: transaction, message: transaction.getMessage(id)!, kind: kind, timestamp: self.now)
            if kind == .mention {
                markMentionsSeenInteractively(transaction: transaction, ids: [id])
            } else {
                transaction.setPendingMessageAction(type: .readReactionOrPollVote, id: id, action: ReadReactionAction())
            }
        }
        self.settle()
    }

    /// "Clear" on the chat's @ or reaction button.
    private func clear(_ kind: MessageCounterKind, threadId: Int64? = nil) {
        self.fixture.transaction { transaction -> Void in
            patchgramRecordAllLocalNotificationsRead(transaction: transaction, peerId: self.channel, threadId: threadId, kind: kind, timestamp: self.now)
            if kind == .mention {
                let _ = markAllMentionsSeenInteractively(transaction: transaction, peerId: self.channel, threadId: threadId)
            } else {
                let _ = markAllReactionsAndPollVotesSeenInteractively(transaction: transaction, peerId: self.channel, threadId: threadId)
            }
        }
        self.settle()
    }

    /// The server's clock, which dates the reads here and the validations.
    private var now: Int32 {
        return Int32(self.network.context.globalTime())
    }

    /// A date after everything done so far, and past by the time it returns.
    private func later() -> Int32 {
        self.network.context.setGlobalTimeDifference(self.network.context.globalTimeDifference() + 100.0)
        return self.now - 50
    }

    private func count(_ kind: MessageCounterKind, threadId: Int64? = nil) -> Int32? {
        return (self.fixture.transaction { transaction -> MessageCounterStats? in
            return transaction.getMessageCounterStats(MessageCounterKey(peerId: self.channel, threadId: threadId, kind: kind))
        } ?? nil)?.count
    }

    private func assertNothingReadOnTheServer(file: StaticString = #filePath, line: UInt = #line) {
        let names = self.server.requests.map { $0.name }.filter { $0.lowercased().contains(".read") }
        XCTAssertEqual(names, [], file: file, line: line)
    }

    // MARK: - Mentions

    /// The user's report: a mention seen in an ordinary group came back at once, and was counted again with the next one.
    /// Such a group's messages lie in thread 1, for which the server lists nothing.
    func testAMentionSeenInAGroupStaysReadWhenANewOneArrives() {
        self.start()
        self.writeServerCount(.mention)
        self.arrive(self.message(12))
        self.writeServerCount(.mention)
        XCTAssertEqual(self.count(.mention), 1)

        self.view(12, .mention)
        XCTAssertEqual(self.count(.mention), 0)
        self.writeServerCount(.mention)
        XCTAssertEqual(self.count(.mention), 0)

        self.arrive(self.message(15, date: self.later()))
        self.writeServerCount(.mention)
        XCTAssertEqual(self.count(.mention), 1)

        // A launch validates every scope again.
        self.startValidations()
        self.settle()
        XCTAssertEqual(self.count(.mention), 1)

        // Read on another device: nothing is left, and the next one counts from zero.
        let _ = self.unread.swap([:])
        self.writeServerCount(.mention)
        XCTAssertEqual(self.count(.mention), 0)
        self.arrive(self.message(17, date: self.later()))
        self.writeServerCount(.mention)
        XCTAssertEqual(self.count(.mention), 1)
        self.assertNothingReadOnTheServer()
    }

    /// "Clear" covers the mentions the device never stored too.
    func testClearedMentionsStayClearedWhenANewOneArrives() {
        self.start()
        for id: Int32 in [10, 11, 12] {
            self.arrive(self.message(id), delivered: id == 12)
        }
        self.writeServerCount(.mention)
        XCTAssertEqual(self.count(.mention), 3)

        self.clear(.mention)
        XCTAssertEqual(self.count(.mention), 0)
        self.arrive(self.message(15, date: self.later()))
        self.writeServerCount(.mention)
        XCTAssertEqual(self.count(.mention), 1)
        self.view(15, .mention)
        self.arrive(self.message(16, date: self.later()))
        self.writeServerCount(.mention)
        XCTAssertEqual(self.count(.mention), 1)
        self.assertNothingReadOnTheServer()
    }

    /// A reaction or a changed button dates an edit the server hides (`edit_hide`), and a shown edit of a mention read
    /// here makes no new one either.
    func testAnEditOfAReadMentionDoesNotBringItBack() {
        self.start()
        self.arrive(self.message(11))
        self.arrive(self.message(12))
        self.writeServerCount(.mention)
        self.clear(.mention)

        self.arrive(self.message(11, editDate: self.later(), editHidden: true))
        self.arrive(self.message(12, editDate: self.later()))
        self.writeServerCount(.mention)
        XCTAssertEqual(self.count(.mention), 0)
    }

    /// An edit that adds the mention after the clear is a new one, and stays so when it is stored again.
    func testAMentionAddedByAnEditAfterTheClearCounts() {
        self.start()
        self.arrive(self.message(11))
        self.store(self.message(12, mentions: false))
        self.writeServerCount(.mention)
        self.clear(.mention)

        let edited = self.message(12, editDate: self.later())
        self.arrive(edited)
        self.writeServerCount(.mention)
        XCTAssertEqual(self.count(.mention), 1)
        self.store(edited)
        XCTAssertEqual(self.count(.mention), 1)
    }

    /// A forum topic keeps counters of its own: its clear leaves the other topics' mentions.
    func testClearingATopicKeepsTheOthers() {
        self.start(forum: true)
        self.arrive(self.message(11, topic: 5), topic: 5)
        self.arrive(self.message(12, topic: 6), topic: 6)
        self.writeServerCount(.mention)
        XCTAssertEqual(self.count(.mention), 2)

        self.clear(.mention, threadId: 5)
        self.writeServerCount(.mention)
        XCTAssertEqual(self.count(.mention), 1)
        self.arrive(self.message(15, date: self.later(), topic: 5), topic: 5)
        self.writeServerCount(.mention)
        XCTAssertEqual(self.count(.mention), 2)
        self.assertNothingReadOnTheServer()
    }

    // MARK: - Reactions

    func testAReactionSeenInAGroupStaysSeenWhenANewOneArrives() {
        self.start()
        self.arrive(self.message(12, mentions: false, reactionDates: [self.baseDate + 20]))
        self.writeServerCount(.reaction)
        XCTAssertEqual(self.count(.reaction), 1)

        self.view(12, .reaction)
        self.writeServerCount(.reaction)
        XCTAssertEqual(self.count(.reaction), 0)

        // On another message, then on the same one: the seen reaction is still listed as unread beside the new one.
        self.arrive(self.message(13, mentions: false, reactionDates: [self.later()]))
        self.writeServerCount(.reaction)
        XCTAssertEqual(self.count(.reaction), 1)
        self.arrive(self.message(12, mentions: false, reactionDates: [self.baseDate + 20, self.later()]))
        self.writeServerCount(.reaction)
        XCTAssertEqual(self.count(.reaction), 2)

        self.clear(.reaction)
        self.writeServerCount(.reaction)
        XCTAssertEqual(self.count(.reaction), 0)

        let _ = self.unread.swap([:])
        self.writeServerCount(.reaction)
        XCTAssertEqual(self.count(.reaction), 0)
        self.assertNothingReadOnTheServer()
    }

    /// An update of a message the device does not store names its reactions, the cleared ones among them.
    func testAnUpdateOfAnUnstoredMessageCountsOnlyNewReactions() {
        self.start()
        self.arrive(self.message(12, mentions: false, reactionDates: [self.baseDate + 20]))
        self.writeServerCount(.reaction)
        self.clear(.reaction)

        let unseen: (Int32, [Int32]) -> Bool = { id, dates in
            return self.fixture.transaction { transaction -> Bool in
                return patchgramHasUnseenReactions(transaction: transaction, id: self.messageId(self.channel, id), threadId: nil, reactions: ReactionsMessageAttribute(apiReactions: self.reactions(dates)))
            } ?? false
        }
        XCTAssertFalse(unseen(9, [self.baseDate + 20]))
        XCTAssertTrue(unseen(9, [self.baseDate + 20, self.later()]))
    }
}
