import Foundation

typealias PeerId = Int64
public struct MessageId: Codable, Equatable { public typealias Id = Int32; public typealias Namespace = Int32; var peerId: PeerId = 1; var namespace: Int32 = 0; let id: Int32 }
struct MessageIndex { let id: MessageId }
struct ReplySubject: Codable { let messageId: MessageId }
struct SynchronizeableChatInputState: Codable { let text: String; let timestamp: Int32; var replySubject: ReplySubject? = nil }
struct MediaDraftState: Codable { let timestamp: Int32 }
struct InternalChatInterfaceState: Codable {
    let synchronizeableInputState: SynchronizeableChatInputState?
    let historyScrollMessageIndex: Int?
    let mediaDraftState: MediaDraftState?
    let opaqueData: Data?
}
typealias AdaptedPostboxDecoder = JSONDecoder
typealias AdaptedPostboxEncoder = JSONEncoder
struct StoredPeerChatInterfaceState {
    let overrideChatTimestamp: Int32?
    let historyScrollMessageIndex: Int?
    let associatedMessageIds: [MessageId]
    let data: Data?
}
struct MessageHistoryThreadData {
    var isClosed = false
    var isOwnedByMe = false
    var incomingUnreadCount: Int32 = 0
    var isMarkedUnread = false
    var maxIncomingReadId: Int32 = 0
    var maxKnownMessageId: Int32 = 0
}
struct StoredMessageHistoryThreadInfo {
    var data: StoredMessageHistoryThreadInfo { self }
    private let value: MessageHistoryThreadData
    init?(_ value: MessageHistoryThreadData) { self.value = value }
    func get<T>(_ type: T.Type) -> T? { value as? T }
}
struct ChannelFlags: OptionSet {
    let rawValue: Int
    static let isForum = Self(rawValue: 1)
    static let isCreator = Self(rawValue: 2)
}
enum Permission { case manageTopics }
class Peer {
    var isForum: Bool { false }
    var isMonoForum: Bool { false }
    var isForumOrMonoForum: Bool { isForum || isMonoForum }
}
final class TelegramChannel: Peer {
    var flags: ChannelFlags = [.isForum]
    var canManageTopics = false
    var monoforum = false
    override var isMonoForum: Bool { monoforum }
    override var isForum: Bool { flags.contains(.isForum) }
    func hasPermission(_ permission: Permission) -> Bool { canManageTopics }
}
final class Transaction {
    let peer = TelegramChannel()
    var threads: [Int64: MessageHistoryThreadData] = [:]
    var drafts: [Int64: StoredPeerChatInterfaceState] = [:]
    var rootDraft: StoredPeerChatInterfaceState?
    var syncOperations: [Int64?] = []
    var summaries: [Int64: TagSummary] = [:]
    var filterCountsUsingCachedMessages = false
    var operations: [LogEntry] = []
    var nextOperationId: Int32 = 0
    var topMessage: MessageIndex? = MessageIndex(id: MessageId(id: 100))
    func getPeer(_ id: PeerId) -> Peer? { peer }
    func getMessageHistoryThreadInfo(peerId: PeerId, threadId: Int64) -> StoredMessageHistoryThreadInfo? { threads[threadId].flatMap(StoredMessageHistoryThreadInfo.init) }
    func getPeerChatThreadInterfaceState(_ peerId: PeerId, threadId: Int64) -> StoredPeerChatInterfaceState? { drafts[threadId] }
    func getPeerChatInterfaceState(_ peerId: PeerId) -> StoredPeerChatInterfaceState? { rootDraft }
    func setPeerChatThreadInterfaceState(_ peerId: PeerId, threadId: Int64, state: StoredPeerChatInterfaceState) { drafts[threadId] = state }
    func setPeerChatInterfaceState(_ peerId: PeerId, state: StoredPeerChatInterfaceState) { rootDraft = state }
    func getMessageHistoryThreadTopMessage(peerId: PeerId, threadId: Int64, namespaces: Set<Int32>) -> MessageIndex? { topMessage }
    func setMessageHistoryThreadInfo(peerId: PeerId, threadId: Int64, info: StoredMessageHistoryThreadInfo) { threads[threadId] = info.get(MessageHistoryThreadData.self) }
}
func addSynchronizeChatInputStateOperation(transaction: Transaction, peerId: PeerId, threadId: Int64?) { transaction.syncOperations.append(threadId) }
final class AccountViewTracker {
    var marked: [Int64?] = []
    func updateMarkAllMentionsSeen(peerId: PeerId, threadId: Int64?) { marked.append(threadId) }
}
enum Namespaces { enum Message { static let Cloud: Int32 = 0 } }
func apiInputPeer(_ peer: Peer) -> Int? { 1 }
struct Request { func start() {} }
struct Network { func request(_ value: Int) -> Request { Request() } }
enum Api { enum functions { enum messages {
    static func getUnreadMentions(flags: Int32, peer: Int, topMsgId: Int32?, offsetId: Int32, addOffset: Int32, limit: Int32, maxId: Int32, minId: Int32) -> MentionRequest { MentionRequest(flags: flags, threadId: topMsgId) }
    static func readDiscussion(peer: Int, msgId: Int32, readMaxId: Int32) -> Int { 1 }
    static func readSavedHistory(parentPeer: Int, peer: Int, maxId: Int32) -> Int { 2 }
} } }
struct TagSummary { struct Range { let maxId: Int32 }; let count: Int32; let range: Range }
enum MessageTags { case unseenPersonalMessage }
extension Transaction {
    func setMessageHistoryThreads(peerId: PeerId) -> [Int64] { threads.keys.sorted() }
    func getMessageTagSummary(peerId: PeerId, threadId: Int64?, tagMask: MessageTags, namespace: Int32, customTag: Data?) -> TagSummary? { summaries[threadId ?? 0] }
    func replaceMessageTagSummary(peerId: PeerId, threadId: Int64?, tagMask: MessageTags, namespace: Int32, customTag: Data?, count: Int32, maxId: Int32, applyLocalFilter: Bool = true) { summaries[threadId ?? 0] = TagSummary(count: filterCountsUsingCachedMessages && applyLocalFilter ? 0 : count, range: .init(maxId: maxId)) }
}
public protocol PostboxCoding {}
public final class PostboxDecoder {
    let values: [String: Int64]
    init(_ values: [String: Int64]) { self.values = values }
    public func decodeOptionalInt64ForKey(_ key: String) -> Int64? { values[key] }
    public func decodeInt32ForKey(_ key: String, orElse: Int32) -> Int32 { values[key].map(Int32.init) ?? orElse }
}
public final class PostboxEncoder {
    var values: [String: Int64] = [:]
    public func encodeInt64(_ value: Int64, forKey key: String) { values[key] = value }
    public func encodeInt32(_ value: Int32, forKey key: String) { values[key] = Int64(value) }
    public func encodeNil(forKey key: String) { values.removeValue(forKey: key) }
}
typealias PeerOperationLogTag = Int32
enum OperationLogTags { static let SynchronizeMarkAllUnseenPersonalMessages: Int32 = 1 }
struct LogEntry { let tagLocalIndex: Int32; let contents: Any }
enum LogIndex { case automatic }
extension Transaction {
    func operationLogEnumerateEntries(peerId: PeerId, tag: PeerOperationLogTag, _ f: (LogEntry) -> Bool) { for entry in operations { if !f(entry) { break } } }
    func operationLogRemoveEntry(peerId: PeerId, tag: PeerOperationLogTag, tagLocalIndex: Int32) { operations.removeAll { $0.tagLocalIndex == tagLocalIndex } }
    func operationLogAddEntry(peerId: PeerId, tag: PeerOperationLogTag, tagLocalIndex: LogIndex, tagMergedIndex: LogIndex, contents: Any) { nextOperationId += 1; operations.append(LogEntry(tagLocalIndex: nextOperationId, contents: contents)) }
}

struct MentionRequest { let flags: Int32; let threadId: Int32? }

struct PendingMessageActionsEntry { let id: MessageId }

struct RevealState { var hiddenItemShouldBeTemporaryRevealed = false; var editing = false }
struct RevealEntry { let hasUnseenMentions: Bool }
