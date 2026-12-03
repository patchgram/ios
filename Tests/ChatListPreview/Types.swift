import Foundation
import SwiftSignalKit

// Small in-memory storage boundary: production pagination, preview selection,
// consumer filtering and SwiftSignalKit subscriptions execute unchanged.
struct PeerId: Hashable { let value: Int64; func toInt64() -> Int64 { value } }
struct MessageId: Hashable { typealias Namespace = Int32; let peerId: PeerId; let namespace: Int32; let id: Int32 }
struct MessageIndex: Comparable {
    let id: MessageId
    var timestamp: Int32 { id.id }
    static func lowerBound(peerId: PeerId, namespace: Int32) -> Self { Self(id: MessageId(peerId: peerId, namespace: namespace, id: .min)) }
    static func upperBound(peerId: PeerId, namespace: Int32) -> Self { Self(id: MessageId(peerId: peerId, namespace: namespace, id: .max)) }
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.id.id < rhs.id.id }
}
struct EnginePeer { typealias Id = PeerId; let id: PeerId }
protocol MessageAttribute {}
struct PatchgramDeletedMessageAttribute: MessageAttribute {}
struct Message {
    let id: MessageId
    let author: EnginePeer?
    let attributes: [MessageAttribute]
    let groupingKey: Int64?
    var index: MessageIndex { MessageIndex(id: id) }
}
struct EngineMessage {
    let raw: Message
    init(_ message: Message) { raw = message }
    var id: MessageId { raw.id }
    var author: EnginePeer? { raw.author }
    var attributes: [MessageAttribute] { raw.attributes }
    var index: MessageIndex { raw.index }
    func _asMessage() -> Message { raw }
}
enum Namespaces { enum Message { static let Cloud: Int32 = 0; static let Local: Int32 = 1; static let SecretIncoming: Int32 = 2 } }
enum ViewUpdateType: Equatable { case Generic, Initial }
enum ChatListNodeViewScrollPosition: Equatable { case anchor }
struct EngineChatList {
    struct Item {
        let messages: [EngineMessage]
        let renderedPeer: RenderedPeer
        let index: Int
        func withUpdatedMessages(_ messages: [EngineMessage]) -> Self { Self(messages: messages, renderedPeer: renderedPeer, index: index) }
    }
    struct RenderedPeer { let peerId: PeerId }
    let items: [Item]
    let groupItems: [Int]
    let additionalItems: [Int]
    let hasEarlier: Bool
    let hasLater: Bool
    let isLoading: Bool
}
struct ChatListNodeViewUpdate {
    let list: EngineChatList
    let type: ViewUpdateType
    let scrollPosition: ChatListNodeViewScrollPosition?
}
enum PatchgramRuntime {
    static let saved = ValuePromise<Bool>(false, ignoreRepeated: true)
    private static var effective = false
    static var effectiveReads = 0
    static var premiumReads = 0
    static var saveDeletedMessages: Bool {
        get { effectiveReads += 1; return effective }
        set { effective = newValue; saved.set(newValue) }
    }
    static var saveDeletedMessagesSignal: Signal<Bool, NoError> { saved.get() }
    static let blocked = ValuePromise<Int>(0, ignoreRepeated: false)
    static var blockedPeersUpdatedSignal: Signal<Int, NoError> { blocked.get() }
    static var premiumActive: Bool { premiumReads += 1; return effective }
    static var hideBlockedMessages = false
    static var blockedIds = Set<Int64>()
    static func patchgramIsPeerBlocked(_ id: Int64) -> Bool { blockedIds.contains(id) }
}
final class HistoryTable {
    var messages: [Message]
    var fetched = 0
    var virtualDescendingCount: Int?
    init(_ messages: [Message]) { self.messages = messages }
    func fetch(peerId: PeerId, namespace: Int32, tag: Int?, customTag: Int?, threadId: Int64?, from: MessageIndex, includeFrom: Bool, to: MessageIndex, ignoreMessagesInTimestampRange: Int?, ignoreMessageIds: Set<MessageId>, limit: Int) -> [Message] {
        if let total = virtualDescendingCount {
            guard namespace == 0 else { return [] }
            let upper = min(Int(from.id.id) - (includeFrom ? 0 : 1), total)
            let lower = max(1, upper - limit + 1)
            guard lower <= upper else { return [] }
            let result = stride(from: upper, through: lower, by: -1).map { message(Int32($0), deleted: $0 != 1) }
            fetched += result.count
            return result
        }
        let result = Array(messages.filter { $0.id.peerId == peerId && $0.id.namespace == namespace && (includeFrom ? $0.index <= from : $0.index < from) && $0.index > to }.sorted { $0.index > $1.index }.prefix(limit))
        fetched += result.count
        return result
    }
}
final class Transaction {
    let messageHistoryTable: HistoryTable
    init(_ messages: [Message]) { messageHistoryTable = HistoryTable(messages) }
    func renderIntermediateMessage(_ message: Message) -> Message { message }
    func getMessageGroup(_ id: MessageId) -> [Message]? {
        guard let message = messageHistoryTable.messages.first(where: { $0.id == id }) else { return nil }
        guard let key = message.groupingKey else { return [message] }
        return messageHistoryTable.messages.filter { $0.id.peerId == id.peerId && $0.id.namespace == id.namespace && $0.groupingKey == key }.sorted { $0.index < $1.index }
    }
    // PRODUCTION_SCANNER
}
final class Postbox {
    let storage: Transaction
    var transactions = 0
    var deferred = false
    var pending: [() -> Void] = []
    var readsPerTransaction: [Int] = []
    init(_ messages: [Message]) { storage = Transaction(messages) }
    func transaction<T>(_ f: @escaping (Transaction) -> T) -> Signal<T, NoError> {
        return Signal { subscriber in
            let work = {
                self.transactions += 1
                let before = self.storage.messageHistoryTable.fetched
                let value = f(self.storage)
                self.readsPerTransaction.append(self.storage.messageHistoryTable.fetched - before)
                subscriber.putNext(value)
                subscriber.putCompletion()
            }
            if self.deferred { self.pending.append(work) } else { work() }
            // Matches PostboxImpl.transaction: queued closures still run after disposal.
            return EmptyDisposable
        }
    }
    func drainOne() { if !pending.isEmpty { pending.removeFirst()() } }
    func drain() { while !pending.isEmpty { drainOne() } }
}
struct Account { let postbox: Postbox; let peerId = PeerId(value: 77) }

final class Logger { static let shared = Logger(); func log(_ domain: String, _ message: String) {} }
