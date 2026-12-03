import Foundation
import Postbox
import SwiftSignalKit

enum CachedSentMediaReferenceKey {
    case image(hash: Data)
    case file(hash: Data)
    
    var key: ValueBoxKey {
        switch self {
            case let .image(hash):
                let result = ValueBoxKey(length: 1 + hash.count)
                result.setUInt8(0, value: 0)
                hash.withUnsafeBytes { rawBytes -> Void in
                    let bytes = rawBytes.baseAddress!.assumingMemoryBound(to: Int8.self)
                    memcpy(result.memory.advanced(by: 1), bytes, hash.count)
                }
                return result
            case let .file(hash):
                let result = ValueBoxKey(length: 1 + hash.count)
                result.setUInt8(0, value: 1)
                hash.withUnsafeBytes { rawBytes -> Void in
                    let bytes = rawBytes.baseAddress!.assumingMemoryBound(to: Int8.self)
                    memcpy(result.memory.advanced(by: 1), bytes, hash.count)
                }
                return result
        }
    }
}

private struct CachedMediaReferenceEntry: Codable {
    var data: Data
    // Patchgram: the sent message the media came from, when the caller asked for it (see
    // PatchgramSentMediaCache). Optional, so entries written before it decode unchanged.
    var messagePeerId: Int64?
    var messageNamespace: Int32?
    var messageId: Int32?
}

func cachedSentMediaReference(postbox: Postbox, key: CachedSentMediaReferenceKey) -> Signal<Media?, NoError> {
    return postbox.transaction { transaction -> Media? in
        guard let entry = transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedSentMediaReferences, key: key.key))?.get(CachedMediaReferenceEntry.self) else {
            return nil
        }
        
        return PostboxDecoder(buffer: MemoryBuffer(data: entry.data)).decodeRootObject() as? Media
    }
}

func cachedSentMediaReferenceEntry(transaction: Transaction, key: CachedSentMediaReferenceKey) -> (media: Media, messageId: MessageId?)? {
    guard let entry = transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedSentMediaReferences, key: key.key))?.get(CachedMediaReferenceEntry.self) else {
        return nil
    }
    guard let media = PostboxDecoder(buffer: MemoryBuffer(data: entry.data)).decodeRootObject() as? Media else {
        return nil
    }
    var messageId: MessageId?
    if let peerId = entry.messagePeerId, let namespace = entry.messageNamespace, let id = entry.messageId {
        messageId = MessageId(peerId: PeerId(peerId), namespace: namespace, id: id)
    }
    return (media, messageId)
}

func removeCachedSentMediaReference(transaction: Transaction, key: CachedSentMediaReferenceKey) {
    transaction.removeItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedSentMediaReferences, key: key.key))
}

func storeCachedSentMediaReference(transaction: Transaction, key: CachedSentMediaReferenceKey, media: Media, messageId: MessageId? = nil) {
    let encoder = PostboxEncoder()
    encoder.encodeRootObject(media)
    let mediaData = encoder.makeData()
    
    guard let entry = CodableEntry(CachedMediaReferenceEntry(data: mediaData, messagePeerId: messageId?.peerId.toInt64(), messageNamespace: messageId?.namespace, messageId: messageId?.id)) else {
        return
    }
    transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedSentMediaReferences, key: key.key), entry: entry)
}
