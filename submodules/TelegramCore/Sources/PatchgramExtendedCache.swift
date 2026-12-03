import Foundation
import Postbox
import SwiftSignalKit

// Patchgram "Extended essentials — Cache".
//
// What the feature keeps is not a cache in the usual sense: a deleted message stays where it was,
// marked rather than removed, an edit history rides on the live message it belongs to, and a burned
// message's copy hangs off the message as an attribute. So there is no directory to measure or
// empty — the saved material is spread across every chat, and finding it means walking the history.
//
// The walk is done on demand, on the postbox queue, and reports back what it found by kind. It is
// the only way to account for what was saved before this screen existed, which is most of it.

public enum PatchgramExtendedCacheKind: Int32, CaseIterable, Hashable {
    case messages
    case photos
    case videos
    case stickers
    case files
    case voiceMessages
    case roundVideos
}

public struct PatchgramExtendedCacheKindStats: Equatable {
    public var count: Int
    public var size: Int64

    public init(count: Int = 0, size: Int64 = 0) {
        self.count = count
        self.size = size
    }
}

public struct PatchgramExtendedCacheStats: Equatable {
    public var kinds: [PatchgramExtendedCacheKind: PatchgramExtendedCacheKindStats]

    public init(kinds: [PatchgramExtendedCacheKind: PatchgramExtendedCacheKindStats] = [:]) {
        self.kinds = kinds
    }

    public func stats(for kind: PatchgramExtendedCacheKind) -> PatchgramExtendedCacheKindStats {
        return self.kinds[kind] ?? PatchgramExtendedCacheKindStats()
    }

    public var totalCount: Int {
        return self.kinds.values.reduce(0, { $0 + $1.count })
    }

    public var totalSize: Int64 {
        return self.kinds.values.reduce(0, { $0 + $1.size })
    }
}

/// What a saved message is: a deletion that was kept, an edit history, or a burned message's copy.
/// A message can be more than one of these; the burned copy is what decides its kind, because that
/// is the part taking up room.
private struct PatchgramSavedMessage {
    let message: Message
    let isDeleted: Bool
    let hasEditHistory: Bool
    let burnedMedia: [Media]
}

private func patchgramSavedMessage(_ message: Message) -> PatchgramSavedMessage? {
    var isDeleted = false
    var hasEditHistory = false
    var burnedMedia: [Media] = []
    for attribute in message.attributes {
        if attribute is PatchgramDeletedMessageAttribute {
            isDeleted = true
        } else if let attribute = attribute as? PatchgramEditHistoryAttribute, !attribute.isEmpty {
            hasEditHistory = true
        } else if let attribute = attribute as? PatchgramBurnedMediaAttribute, !attribute.media.isEmpty {
            burnedMedia = attribute.media
        }
    }
    if !isDeleted && !hasEditHistory && burnedMedia.isEmpty {
        return nil
    }
    return PatchgramSavedMessage(message: message, isDeleted: isDeleted, hasEditHistory: hasEditHistory, burnedMedia: burnedMedia)
}

private func patchgramExtendedCacheKind(for media: [Media]) -> PatchgramExtendedCacheKind? {
    for item in media {
        if let file = item as? TelegramMediaFile {
            if file.isVoice {
                return .voiceMessages
            }
            if file.isInstantVideo {
                return .roundVideos
            }
            if file.isSticker || file.isAnimatedSticker || file.isVideoSticker {
                return .stickers
            }
            if file.isVideo || file.isAnimated {
                return .videos
            }
            return .files
        } else if item is TelegramMediaImage {
            return .photos
        }
    }
    return nil
}

private func patchgramSavedMessageKind(_ saved: PatchgramSavedMessage) -> PatchgramExtendedCacheKind {
    if let kind = patchgramExtendedCacheKind(for: saved.burnedMedia) {
        return kind
    }
    if let kind = patchgramExtendedCacheKind(for: saved.message.media) {
        return kind
    }
    return .messages
}

private func patchgramMediaResourceIds(_ media: [Media]) -> [MediaResourceId] {
    var result: [MediaResourceId] = []
    for item in media {
        if let file = item as? TelegramMediaFile {
            result.append(file.resource.id)
            for representation in file.previewRepresentations {
                result.append(representation.resource.id)
            }
            for thumbnail in file.videoThumbnails {
                result.append(thumbnail.resource.id)
            }
        } else if let image = item as? TelegramMediaImage {
            for representation in image.representations {
                result.append(representation.resource.id)
            }
            for representation in image.videoRepresentations {
                result.append(representation.resource.id)
            }
        }
    }
    return result
}

/// Counts only the text and media owned by the saved copy. An edit history on a live video must
/// not charge that video's entire download against the Extended Essentials ceiling.
private func patchgramSavedMessageSize(_ saved: PatchgramSavedMessage, mediaBox: MediaBox) -> Int64 {
    var media = saved.burnedMedia
    if saved.isDeleted {
        media.append(contentsOf: saved.message.media)
    }
    var size: Int64 = 0
    for resourceId in Set(patchgramMediaResourceIds(media)) {
        size += max(0, mediaBox.fileSizeForId(resourceId))
    }
    if saved.isDeleted {
        size += Int64(saved.message.text.utf8.count)
    }
    for attribute in saved.message.attributes {
        if let attribute = attribute as? PatchgramEditHistoryAttribute {
            size += attribute.textByteCount
        }
    }
    return size
}

/// The kinds of chat saved material can come from, kept apart the way Storage Usage keeps media:
/// what is worth holding on to from a conversation is rarely what is worth holding on to from a
/// channel.
public enum PatchgramExtendedCachePeerCategory: Int32, CaseIterable, Hashable {
    case privateChats
    case groups
    case channels
}

func patchgramExtendedCachePeerCategory(transaction: Transaction, peerId: PeerId) -> PatchgramExtendedCachePeerCategory {
    switch peerId.namespace {
    case Namespaces.Peer.CloudGroup:
        return .groups
    case Namespaces.Peer.CloudChannel:
        // A channel id covers both a broadcast and a supergroup; only the peer itself says which.
        if let peer = transaction.getPeer(peerId) as? TelegramChannel, case .group = peer.info {
            return .groups
        }
        return .channels
    default:
        return .privateChats
    }
}

/// Filters attributes before rendering messages. This includes local service messages and cached
/// histories outside the chat list; ordinary messages without saved material are never selected.
@discardableResult
private func patchgramEnumerateSavedMessages(transaction: Transaction, isCancelled: () -> Bool = { false }, _ f: (PatchgramSavedMessage) -> Void) -> Bool {
    var didFinish = true
    transaction.scanMessageAttributes { id, attributes in
        if isCancelled() {
            didFinish = false
            return false
        }
        guard attributes.contains(where: { attribute in
            attribute is PatchgramDeletedMessageAttribute || attribute is PatchgramEditHistoryAttribute || attribute is PatchgramBurnedMediaAttribute
        }) else {
            return true
        }
        if let message = transaction.getMessage(id), let saved = patchgramSavedMessage(message) {
            f(saved)
        }
        return true
    }
    return didFinish
}

public func patchgramExtendedCacheStats(account: Account) -> Signal<PatchgramExtendedCacheStats, NoError> {
    let mediaBox = account.postbox.mediaBox
    return account.postbox.transaction { transaction -> PatchgramExtendedCacheStats in
        var kinds: [PatchgramExtendedCacheKind: PatchgramExtendedCacheKindStats] = [:]
        patchgramEnumerateSavedMessages(transaction: transaction, { saved in
            let kind = patchgramSavedMessageKind(saved)
            var stats = kinds[kind] ?? PatchgramExtendedCacheKindStats()
            stats.count += 1
            stats.size += patchgramSavedMessageSize(saved, mediaBox: mediaBox)
            kinds[kind] = stats
        })
        return PatchgramExtendedCacheStats(kinds: kinds)
    }
}

/// Removing a saved message means different things depending on how it was saved, and the
/// difference matters: a tombstone is a message nobody else has any more, so it goes; an edit
/// history and a burned copy hang off a message that is still in the chat, so only what was kept
/// gets stripped and the message itself is left alone.
private func patchgramRemoveSavedMessage(transaction: Transaction, saved: PatchgramSavedMessage, removableResourceIds: inout [MediaResourceId]) {
    if saved.isDeleted {
        removableResourceIds.append(contentsOf: patchgramMediaResourceIds(saved.message.media))
        removableResourceIds.append(contentsOf: patchgramMediaResourceIds(saved.burnedMedia))
        transaction.deleteMessages([saved.message.id], forEachMedia: nil)
        return
    }

    // Only the copy's own files are freed. The live message's media is still the chat's, and
    // clearing what was saved is not a reason to take it away.
    removableResourceIds.append(contentsOf: patchgramMediaResourceIds(saved.burnedMedia))

    transaction.updateMessage(saved.message.id, update: { currentMessage in
        var attributes = currentMessage.attributes
        attributes.removeAll(where: { $0 is PatchgramEditHistoryAttribute || $0 is PatchgramBurnedMediaAttribute })
        if attributes.count == currentMessage.attributes.count {
            return .skip
        }
        let storeForwardInfo = currentMessage.forwardInfo.flatMap(StoreMessageForwardInfo.init)
        return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
    })
}

public func patchgramClearExtendedCache(account: Account, kinds: Set<PatchgramExtendedCacheKind>) -> Signal<Never, NoError> {
    guard !kinds.isEmpty else {
        return .complete()
    }
    let mediaBox = account.postbox.mediaBox
    return account.postbox.transaction { transaction -> [MediaResourceId] in
        // Stripping these attributes goes through the same update path a refresh does, and that
        // path deliberately carries them over so the saved material survives being re-fetched.
        // Without saying which of the two this is, every attribute taken away here came straight
        // back and nothing was ever cleared.
        PatchgramRuntime.extendedCacheIsClearing = true
        defer { PatchgramRuntime.extendedCacheIsClearing = false }

        var saved: [PatchgramSavedMessage] = []
        patchgramEnumerateSavedMessages(transaction: transaction, { item in
            if kinds.contains(patchgramSavedMessageKind(item)) {
                saved.append(item)
            }
        })
        var removableResourceIds: [MediaResourceId] = []
        for item in saved {
            patchgramRemoveSavedMessage(transaction: transaction, saved: item, removableResourceIds: &removableResourceIds)
        }
        return removableResourceIds
    }
    |> mapToSignal { resourceIds -> Signal<Never, NoError> in
        guard !resourceIds.isEmpty else {
            return .complete()
        }
        return mediaBox.removeCachedResources(resourceIds, force: true)
        |> ignoreValues
    }
}

/// The automatic cleanups: drop what has grown older than `maximumAgeHours`, then trim whatever is
/// left down to `limitBytes`, oldest first. Kinds listed in `excludedKinds` are left alone by both —
/// an exception is about what happens without asking, so clearing by hand still takes them.
///
/// Oldest by the message's own date rather than by when it was saved: nothing records the latter,
/// and for a deletion the two are close enough that the difference never decides anything.
/// `isCancelled` is asked for every message as the history is walked. Finding the saved material means
/// reading the whole message database, and the database lives in the shared container: an app still
/// holding it when the system suspends it is killed for that (RUNNINGBOARD 0xdead10cc). The caller
/// says when the app is no longer in front, and this then leaves the run for the next launch rather
/// than finishing it on borrowed time — an abandoned run also removes nothing, because a total
/// counted from half the chats would delete against a ceiling nobody set.
public func patchgramEnforceExtendedCacheLimit(account: Account, limitBytes: Int64, maximumAgeHours: [PatchgramExtendedCachePeerCategory: Int32] = [:], excludedKinds: Set<PatchgramExtendedCacheKind> = [], peerExceptions: [Int64: Int32] = [:], referenceTimestamp: Int32, isCancelled: @escaping () -> Bool = { false }) -> Signal<Never, NoError> {
    let hasAgeLimit = maximumAgeHours.values.contains(where: { $0 > 0 }) || peerExceptions.values.contains(where: { $0 > 0 })
    guard limitBytes > 0 || hasAgeLimit else {
        return .complete()
    }
    let mediaBox = account.postbox.mediaBox
    return account.postbox.transaction { transaction -> [MediaResourceId] in
        PatchgramRuntime.extendedCacheIsClearing = true
        defer { PatchgramRuntime.extendedCacheIsClearing = false }

        var saved: [(item: PatchgramSavedMessage, size: Int64)] = []
        var total: Int64 = 0
        let didFinish = patchgramEnumerateSavedMessages(transaction: transaction, isCancelled: isCancelled, { item in
            if excludedKinds.contains(patchgramSavedMessageKind(item)) || peerExceptions[item.message.id.peerId.toInt64()] == 0 {
                // Protected bytes cannot be reclaimed and must not force eligible chats over
                // the ceiling, just as excluded kinds do not contribute to that ceiling.
                return
            }
            let size = patchgramSavedMessageSize(item, mediaBox: mediaBox)
            total += size
            saved.append((item, size))
        })
        guard didFinish else {
            return []
        }
        saved.sort(by: { $0.item.message.timestamp < $1.item.message.timestamp })

        var removableResourceIds: [MediaResourceId] = []
        var remaining: [(item: PatchgramSavedMessage, size: Int64)] = []

        if hasAgeLimit {
            for entry in saved {
                // A chat with an answer of its own is answered by it; the rest follow their kind.
                let peerId = entry.item.message.id.peerId.toInt64()
                let hours: Int32
                if let peerHours = peerExceptions[peerId] {
                    hours = peerHours
                } else {
                    hours = maximumAgeHours[patchgramExtendedCachePeerCategory(transaction: transaction, peerId: entry.item.message.id.peerId)] ?? 0
                }
                if hours > 0 && Int64(entry.item.message.timestamp) < Int64(referenceTimestamp) - Int64(hours) * 60 * 60 {
                    patchgramRemoveSavedMessage(transaction: transaction, saved: entry.item, removableResourceIds: &removableResourceIds)
                    total -= entry.size
                } else {
                    remaining.append(entry)
                }
            }
        } else {
            remaining = saved
        }

        if limitBytes > 0 {
            for entry in remaining {
                if peerExceptions[entry.item.message.id.peerId.toInt64()] == 0 {
                    // Never, and the ceiling is an automatic cleanup too.
                    continue
                }
                if total <= limitBytes {
                    break
                }
                patchgramRemoveSavedMessage(transaction: transaction, saved: entry.item, removableResourceIds: &removableResourceIds)
                total -= entry.size
            }
        }
        return removableResourceIds
    }
    |> mapToSignal { resourceIds -> Signal<Never, NoError> in
        guard !resourceIds.isEmpty else {
            return .complete()
        }
        return mediaBox.removeCachedResources(resourceIds, force: true)
        |> ignoreValues
    }
}
