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
//
// It reads every message of the account, tens of seconds on a large one, and everything else that
// needs the database waits for the transaction in front of it. So neither the walk nor the removal is
// ever one transaction: both go in batches (`patchgramRunInBatches`), with the queue free in between.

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

/// How long one batch may hold the postbox queue, and how many saved messages it may read.
private let patchgramExtendedCacheBatchDuration: Double = 0.03
private let patchgramExtendedCacheBatchMatches = 50
/// Between two batches: a screen waits for the result of the first, nobody for the second.
private let patchgramExtendedCacheInteractivePause: Double = 0.005
private let patchgramExtendedCacheBackgroundPause: Double = 0.05

/// Runs `batch` in a transaction of its own again and again, `pause` seconds apart, until it returns
/// true. Each batch waits for `canRun`, and the run ends early once `isCancelled` (asked on the main
/// queue) says so. A loop rather than signals nested in each other: a walk takes over a thousand batches.
private func patchgramRunInBatches(postbox: Postbox, canRun: Signal<Bool, NoError>, isCancelled: @escaping () -> Bool, pause: Double, _ batch: @escaping (Transaction) -> Bool) -> Signal<Never, NoError> {
    return Signal { subscriber in
        let isDisposed = Atomic<Bool>(value: false)
        let disposable = MetaDisposable()
        func next() {
            disposable.set((canRun
            |> filter { $0 }
            |> take(1)
            |> deliverOnMainQueue
            |> mapToSignal { _ -> Signal<Bool, NoError> in
                if isCancelled() {
                    return .single(true)
                }
                return postbox.transaction { transaction -> Bool in
                    return batch(transaction)
                }
            }
            |> deliverOnMainQueue).start(next: { isFinished in
                if isFinished {
                    subscriber.putCompletion()
                } else {
                    Queue.mainQueue().after(pause, {
                        if !isDisposed.with({ $0 }) {
                            next()
                        }
                    })
                }
            }))
        }
        next()
        return ActionDisposable {
            let _ = isDisposed.swap(true)
            disposable.dispose()
        }
    }
}

/// Walks the whole history in batches and hands `f` every message with saved material. Attributes are
/// filtered before messages are rendered. This includes local service messages and cached histories
/// outside the chat list; ordinary messages without saved material are never selected. A message that
/// arrives behind the walk is not seen by it.
private func patchgramEnumerateSavedMessages(postbox: Postbox, canRun: Signal<Bool, NoError> = .single(true), isCancelled: @escaping () -> Bool = { false }, pause: Double, _ f: @escaping (Transaction, PatchgramSavedMessage) -> Void) -> Signal<Never, NoError> {
    return Signal { subscriber in
        // Touched only inside the transactions, on the postbox queue.
        var position: MessageIndex?
        return patchgramRunInBatches(postbox: postbox, canRun: canRun, isCancelled: isCancelled, pause: pause, { transaction in
            let deadline = CFAbsoluteTimeGetCurrent() + patchgramExtendedCacheBatchDuration
            var ids: [MessageId] = []
            position = transaction.scanMessageAttributes(after: position) { index, attributes in
                if attributes.contains(where: { attribute in
                    attribute is PatchgramDeletedMessageAttribute || attribute is PatchgramEditHistoryAttribute || attribute is PatchgramBurnedMediaAttribute
                }) {
                    ids.append(index.id)
                }
                return ids.count < patchgramExtendedCacheBatchMatches && CFAbsoluteTimeGetCurrent() < deadline
            }
            for id in ids {
                if let message = transaction.getMessage(id), let saved = patchgramSavedMessage(message) {
                    f(transaction, saved)
                }
            }
            return position == nil
        }).start(completed: {
            subscriber.putCompletion()
        })
    }
}

/// Takes the saved material off `ids` in batches, freeing each batch's files as it goes, so a run the
/// system ends half-way leaves no files behind without a message.
private func patchgramRemoveSavedMessages(postbox: Postbox, ids: [MessageId], canRun: Signal<Bool, NoError> = .single(true), isCancelled: @escaping () -> Bool = { false }, pause: Double) -> Signal<Never, NoError> {
    guard !ids.isEmpty else {
        return .complete()
    }
    let mediaBox = postbox.mediaBox
    return Signal { subscriber in
        // Touched only inside the transactions, on the postbox queue.
        var position = 0
        return patchgramRunInBatches(postbox: postbox, canRun: canRun, isCancelled: isCancelled, pause: pause, { transaction in
            // Stripping these attributes goes through the same update path a refresh does, and that
            // path deliberately carries them over so the saved material survives being re-fetched.
            // Without saying which of the two this is, every attribute taken away here came straight
            // back and nothing was ever cleared.
            PatchgramRuntime.extendedCacheIsClearing = true
            defer { PatchgramRuntime.extendedCacheIsClearing = false }

            let deadline = CFAbsoluteTimeGetCurrent() + patchgramExtendedCacheBatchDuration
            var removableResourceIds: [MediaResourceId] = []
            while position < ids.count {
                // Read again: the message may have changed, or gone, since the walk found it.
                if let message = transaction.getMessage(ids[position]), let saved = patchgramSavedMessage(message) {
                    patchgramRemoveSavedMessage(transaction: transaction, saved: saved, removableResourceIds: &removableResourceIds)
                }
                position += 1
                if CFAbsoluteTimeGetCurrent() >= deadline {
                    break
                }
            }
            if !removableResourceIds.isEmpty {
                let _ = mediaBox.removeCachedResources(removableResourceIds, force: true).start()
            }
            return position >= ids.count
        }).start(completed: {
            subscriber.putCompletion()
        })
    }
}

public func patchgramExtendedCacheStats(account: Account) -> Signal<PatchgramExtendedCacheStats, NoError> {
    let postbox = account.postbox
    let mediaBox = postbox.mediaBox
    return Signal { subscriber in
        // Filled on the postbox queue, read once the walk has ended.
        var kinds: [PatchgramExtendedCacheKind: PatchgramExtendedCacheKindStats] = [:]
        return patchgramEnumerateSavedMessages(postbox: postbox, pause: patchgramExtendedCacheInteractivePause, { _, saved in
            let kind = patchgramSavedMessageKind(saved)
            var stats = kinds[kind] ?? PatchgramExtendedCacheKindStats()
            stats.count += 1
            stats.size += patchgramSavedMessageSize(saved, mediaBox: mediaBox)
            kinds[kind] = stats
        }).start(completed: {
            subscriber.putNext(PatchgramExtendedCacheStats(kinds: kinds))
            subscriber.putCompletion()
        })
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
    let postbox = account.postbox
    return Signal { subscriber in
        // Filled on the postbox queue, read once the walk has ended.
        var ids: [MessageId] = []
        return (patchgramEnumerateSavedMessages(postbox: postbox, pause: patchgramExtendedCacheInteractivePause, { _, saved in
            if kinds.contains(patchgramSavedMessageKind(saved)) {
                ids.append(saved.message.id)
            }
        })
        |> then(deferred { () -> Signal<Never, NoError> in
            return patchgramRemoveSavedMessages(postbox: postbox, ids: ids, pause: patchgramExtendedCacheInteractivePause)
        })).start(completed: {
            subscriber.putCompletion()
        })
    }
}

/// What the automatic cleanups need to know of a saved message, without keeping the message itself.
struct PatchgramExtendedCacheEntry {
    let id: MessageId
    let timestamp: Int32
    let size: Int64
    let category: PatchgramExtendedCachePeerCategory
}

/// What the automatic cleanups remove of `entries`: everything older than its chat's limit, then the
/// oldest of the rest until what is left fits `limitBytes`.
func patchgramExtendedCacheExpiredEntries(_ entries: [PatchgramExtendedCacheEntry], limitBytes: Int64, maximumAgeHours: [PatchgramExtendedCachePeerCategory: Int32], peerExceptions: [Int64: Int32], referenceTimestamp: Int32) -> [MessageId] {
    var total = entries.reduce(Int64(0), { $0 + $1.size })
    var removed: [MessageId] = []
    var remaining: [PatchgramExtendedCacheEntry] = []
    for entry in entries.sorted(by: { $0.timestamp < $1.timestamp }) {
        // A chat with an answer of its own is answered by it; the rest follow their kind.
        let hours = peerExceptions[entry.id.peerId.toInt64()] ?? maximumAgeHours[entry.category] ?? 0
        if hours > 0 && Int64(entry.timestamp) < Int64(referenceTimestamp) - Int64(hours) * 60 * 60 {
            removed.append(entry.id)
            total -= entry.size
        } else {
            remaining.append(entry)
        }
    }
    if limitBytes > 0 {
        for entry in remaining {
            if total <= limitBytes {
                break
            }
            removed.append(entry.id)
            total -= entry.size
        }
    }
    return removed
}

/// The automatic cleanups: drop what has grown older than `maximumAgeHours`, then trim whatever is
/// left down to `limitBytes`, oldest first. Kinds listed in `excludedKinds` are left alone by both —
/// an exception is about what happens without asking, so clearing by hand still takes them.
///
/// Oldest by the message's own date rather than by when it was saved: nothing records the latter,
/// and for a deletion the two are close enough that the difference never decides anything.
///
/// The database lives in the shared container, and an app still holding it when the system suspends it
/// is killed for that (RUNNINGBOARD 0xdead10cc). So every batch waits for `canRun`: the caller passes
/// whether the app is in front, and a run the user left goes on once they are back. `isCancelled`,
/// asked on the main queue before each batch, ends the run for good, for a setting changed meanwhile.
/// A walk that did not reach the end removes nothing, because a total counted from half the chats would
/// delete against a ceiling nobody set.
public func patchgramEnforceExtendedCacheLimit(account: Account, limitBytes: Int64, maximumAgeHours: [PatchgramExtendedCachePeerCategory: Int32] = [:], excludedKinds: Set<PatchgramExtendedCacheKind> = [], peerExceptions: [Int64: Int32] = [:], referenceTimestamp: Int32, canRun: Signal<Bool, NoError> = .single(true), isCancelled: @escaping () -> Bool = { false }) -> Signal<Never, NoError> {
    let hasAgeLimit = maximumAgeHours.values.contains(where: { $0 > 0 }) || peerExceptions.values.contains(where: { $0 > 0 })
    guard limitBytes > 0 || hasAgeLimit else {
        return .complete()
    }
    let postbox = account.postbox
    let mediaBox = postbox.mediaBox
    return Signal { subscriber in
        // Filled on the postbox queue, read once the walk has ended.
        var entries: [PatchgramExtendedCacheEntry] = []
        return (patchgramEnumerateSavedMessages(postbox: postbox, canRun: canRun, isCancelled: isCancelled, pause: patchgramExtendedCacheBackgroundPause, { transaction, saved in
            let id = saved.message.id
            if excludedKinds.contains(patchgramSavedMessageKind(saved)) || peerExceptions[id.peerId.toInt64()] == 0 {
                // Protected bytes cannot be reclaimed and must not force eligible chats over
                // the ceiling, just as excluded kinds do not contribute to that ceiling.
                return
            }
            entries.append(PatchgramExtendedCacheEntry(
                id: id,
                timestamp: saved.message.timestamp,
                size: patchgramSavedMessageSize(saved, mediaBox: mediaBox),
                category: patchgramExtendedCachePeerCategory(transaction: transaction, peerId: id.peerId)
            ))
        })
        |> then(deferred { () -> Signal<Never, NoError> in
            // On the main queue, where the walk's end is reported: a cancelled walk ends here too.
            if isCancelled() {
                return .complete()
            }
            let ids = patchgramExtendedCacheExpiredEntries(entries, limitBytes: limitBytes, maximumAgeHours: maximumAgeHours, peerExceptions: peerExceptions, referenceTimestamp: referenceTimestamp)
            return patchgramRemoveSavedMessages(postbox: postbox, ids: ids, canRun: canRun, isCancelled: isCancelled, pause: patchgramExtendedCacheBackgroundPause)
        })).start(completed: {
            subscriber.putCompletion()
        })
    }
}
