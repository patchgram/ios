import Foundation
public struct PeerId: Hashable { public let value: Int64; public init(_ value: Int64) { self.value = value } }
public struct MessageId: Hashable { public let peerId: PeerId; public let namespace: Int32; public let id: Int32; public init(peerId: PeerId, namespace: Int32, id: Int32) { self.peerId = peerId; self.namespace = namespace; self.id = id } }
public protocol Peer { var id: PeerId { get } }
public protocol MessageAttribute: AnyObject {}
open class Media { public let resourceId: String; public init(_ resourceId: String = "media") { self.resourceId = resourceId } }
public struct MessageForwardInfo {}
public struct StoreMessageForwardInfo { public init(_ info: MessageForwardInfo) {} }
public struct StoreMessageFlags { public let value: Int; public init(_ value: Int) { self.value = value } }
public final class Message {
    public let id: MessageId
    public let globallyUniqueId: Int64? = nil
    public let groupingKey: Int64? = nil
    public let threadId: Int64? = nil
    public let timestamp: Int32 = 42
    public let flags: Int = 0
    public let tags: Int = 0
    public let globalTags: Int = 0
    public let localTags: Int = 0
    public let forwardInfo: MessageForwardInfo? = nil
    public let author: Peer? = nil
    public var effectiveAuthor: Peer? { self.author }
    public var text: String
    public var attributes: [MessageAttribute]
    public var media: [Media]
    public init(id: MessageId, text: String, attributes: [MessageAttribute], media: [Media]) { self.id = id; self.text = text; self.attributes = attributes; self.media = media }
}
public struct StoreMessage {
    public let id: MessageId; public let text: String; public let attributes: [MessageAttribute]; public let media: [Media]
    public init(id: MessageId, customStableId: Int64?, globallyUniqueId: Int64?, groupingKey: Int64?, threadId: Int64?, timestamp: Int32, flags: StoreMessageFlags, tags: Int, globalTags: Int, localTags: Int, forwardInfo: StoreMessageForwardInfo?, authorId: PeerId?, text: String, attributes: [MessageAttribute], media: [Media]) { self.id = id; self.text = text; self.attributes = attributes; self.media = media }
}
public enum PostboxUpdateMessage { case update(StoreMessage) }
public final class Transaction {
    public var messages: [MessageId: Message] = [:]
    public var peers: [PeerId: Peer] = [:]
    public func getPeer(_ id: PeerId) -> Peer? { self.peers[id] }
    public var updateCount = 0
    public var removedResources: Set<String> = []
    public init(_ messages: [Message]) { for message in messages { self.messages[message.id] = message } }
    public func getMessage(_ id: MessageId) -> Message? { self.messages[id] }
    public func updateMessage(_ id: MessageId, update: (Message) -> PostboxUpdateMessage) {
        guard let message = self.messages[id] else { return }
        if case let .update(value) = update(message) { self.messages[id] = Message(id: id, text: value.text, attributes: value.attributes, media: value.media); self.updateCount += 1 }
    }
    public func messageIdsForGlobalIds(_ ids: [Int32]) -> [MessageId] { ids.compactMap { raw in self.messages.keys.first { $0.namespace == 0 && $0.id == raw } } }
    public func deleteMessages(_ ids: [MessageId]) { for id in ids { if let message = self.messages.removeValue(forKey: id) { for media in message.media { self.removedResources.insert(media.resourceId) } } } }
    public func deleteMessagesWithGlobalIds(_ ids: [Int32]) { self.deleteMessages(self.messageIdsForGlobalIds(ids)) }
}
