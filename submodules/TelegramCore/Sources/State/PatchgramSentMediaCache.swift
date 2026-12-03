import Foundation
import Postbox
import SwiftSignalKit

// Patchgram: a sent-media cache keyed by where a file came from, not by its bytes.
//
// Telegram already reuses an upload when the same local file is sent twice (CachedSentMediaReferences,
// keyed by a content hash). A file the app downloads itself — a TikTok video fetched from a link — is
// new bytes every time, and the point is to skip the download too, so its key has to be known before
// any byte arrives. The producer registers the local file's resource under a key of its own choosing
// (`register`); when a message carrying that file is sent, `applyUpdateMessage` stores the cloud copy
// under that key together with the sent message. The next lookup hands back the file as that message
// now holds it, so the caller can send it with a message reference that revalidates an expired file
// reference, and a lookup whose message is gone drops the entry so the caller downloads again.
//
// Works for files in the message's media and in a rich message's page, since a downloaded video can
// be sent either way. Registration is in memory: a message still unsent when the app quits is simply
// not cached.
public enum PatchgramSentMediaCache {
    private static let lock = NSLock()
    private static var referenceHashes: [MediaResourceId: Data] = [:]

    public static func register(resourceId: MediaResourceId, referenceHash: Data) {
        self.lock.lock()
        self.referenceHashes[resourceId] = referenceHash
        self.lock.unlock()
    }

    static func referenceHash(media: [Media], attributes: [MessageAttribute]) -> Data? {
        let files = patchgramSentMediaCacheFiles(media: media, attributes: attributes)
        guard !files.isEmpty else {
            return nil
        }
        self.lock.lock()
        defer { self.lock.unlock() }
        for file in files {
            if let hash = self.referenceHashes[file.resource.id] {
                return hash
            }
        }
        return nil
    }
}

func patchgramSentMediaCacheFiles(media: [Media], attributes: [MessageAttribute]) -> [TelegramMediaFile] {
    var result: [TelegramMediaFile] = media.compactMap { $0 as? TelegramMediaFile }
    for attribute in attributes {
        if let attribute = attribute as? RichTextMessageAttribute {
            for media in attribute.instantPage.rawMedia.values {
                if let file = media as? TelegramMediaFile {
                    result.append(file)
                }
            }
        }
    }
    return result
}

func _internal_patchgramCachedSentFile(postbox: Postbox, referenceHash: Data) -> Signal<(TelegramMediaFile, Message)?, NoError> {
    return postbox.transaction { transaction -> (TelegramMediaFile, Message)? in
        let key = CachedSentMediaReferenceKey.file(hash: referenceHash)
        guard let (media, messageId) = cachedSentMediaReferenceEntry(transaction: transaction, key: key), let cachedFile = media as? TelegramMediaFile else {
            return nil
        }
        guard let messageId, let message = transaction.getMessage(messageId), let file = patchgramSentMediaCacheFiles(media: message.media, attributes: message.attributes).first(where: { $0.fileId == cachedFile.fileId }) else {
            removeCachedSentMediaReference(transaction: transaction, key: key)
            return nil
        }
        return (file, message)
    }
}
