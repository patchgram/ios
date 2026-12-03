import Foundation
import Postbox

// Patchgram "Extended Essentials" state helpers, used by AccountStateManagementUtils.

// Whether a deletion of this message should be kept and marked rather than carried out.
//
// "Save deleted messages" is about chat history. Scheduled and quick-reply messages are working
// lists instead, and the commonest reason one leaves its list is that it was *sent* — the chat
// already holds the real copy, so a tombstone left behind would sit in the queue forever looking
// like it is still pending, dated for a send that already happened. Cancelling one is the same
// story from the other end: the point of cancelling is that it stops being queued.
//
// Every deletion path asks this instead of reading the flag directly, so no path can leave a
// tombstone in a list that has no way to show one.
func patchgramShouldSaveDeletedMessage(transaction: Transaction, id: MessageId) -> Bool {
    guard PatchgramRuntime.saveDeletedMessages else {
        return false
    }
    if !PatchgramRuntime.saveDeletedFromBots, let user = transaction.getPeer(id.peerId) as? TelegramUser, user.botInfo != nil {
        return false
    }
    return !Namespaces.Message.allNonRegular.contains(id.namespace)
}

// Whether an existing tombstone is worth leaving in place when validation finds the server no
// longer reports the message.
//
// Messages saved while "Save deleted messages" was on stay saved after it is switched off — but
// only in chat history. One stranded in the scheduled or quick-reply list has no surface that can
// present it as deleted, so validation is where it gets swept up, including tombstones written by
// builds that predate patchgramShouldSaveDeletedMessage.
func patchgramShouldPreserveDeletedMessage(transaction: Transaction, id: MessageId) -> Bool {
    if Namespaces.Message.allNonRegular.contains(id.namespace) {
        return false
    }
    return transaction.getMessage(id)?.attributes.contains(where: { $0 is PatchgramDeletedMessageAttribute }) == true
}

// Apply "Save deleted messages" to a batch, and report back the ids it did not keep — those are
// still the caller's to delete for real, which is why the result is not discardable.
//
// Public because the notification extension applies the `MESSAGE_DELETED` push against the app's
// own postbox, so it has to honour the setting as well: otherwise every deletion that arrives
// while the app is not in the foreground is hard-deleted before the app ever sees it, which is
// most of them.
public func patchgramMarkMessagesDeleted(transaction: Transaction, ids: [MessageId]) -> [MessageId] {
    var notKept: [MessageId] = []
    for id in ids {
        if patchgramShouldPreserveDeletedMessage(transaction: transaction, id: id) {
            continue
        } else if patchgramShouldSaveDeletedMessage(transaction: transaction, id: id) {
            patchgramMarkMessageDeleted(transaction: transaction, id: id)
        } else {
            notKept.append(id)
        }
    }
    return notKept
}

// The global-id index contains Cloud history only. Preserve existing saved history even
// after access expires, while leaving unresolved ids in the stock deletion/event path.
func patchgramMarkMessagesDeletedWithGlobalIds(transaction: Transaction, ids: [Int32]) -> [Int32] {
    let messageIds = transaction.messageIdsForGlobalIds(ids)
    if PatchgramRuntime.saveDeletedMessages {
        var notKept = Set<Int32>()
        for messageId in messageIds {
            if patchgramShouldPreserveDeletedMessage(transaction: transaction, id: messageId) || patchgramShouldSaveDeletedMessage(transaction: transaction, id: messageId) {
                patchgramMarkMessageDeleted(transaction: transaction, id: messageId)
            } else {
                notKept.insert(messageId.id)
            }
        }
        return ids.filter { notKept.contains($0) }
    }
    let preservedIds = Set(messageIds.filter {
        patchgramShouldPreserveDeletedMessage(transaction: transaction, id: $0)
    }.map { $0.id })
    return ids.filter { !preservedIds.contains($0) }
}

// Mark a message as deleted in place (keeping it in the postbox) instead of removing it.
// No-op if the message is already gone or already marked.
func patchgramMarkMessageDeleted(transaction: Transaction, id: MessageId) {
    guard let message = transaction.getMessage(id) else {
        return
    }
    if message.attributes.contains(where: { $0 is PatchgramDeletedMessageAttribute }) {
        return
    }
    transaction.updateMessage(id, update: { currentMessage in
        var attributes = currentMessage.attributes
        attributes.append(PatchgramDeletedMessageAttribute(timestamp: Int32(Date().timeIntervalSince1970)))
        let storeForwardInfo = currentMessage.forwardInfo.flatMap(StoreMessageForwardInfo.init)
        return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
    })
}

// Locale-independent display title for a peer (used only for the reply snapshot; the
// UI still prefers the live peer name when the message is available).
private func patchgramPeerDisplayTitle(_ peer: Peer?) -> String {
    guard let peer = peer else {
        return ""
    }
    if let user = peer as? TelegramUser {
        let parts = [user.firstName, user.lastName].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.joined(separator: " ")
    } else if let channel = peer as? TelegramChannel {
        return channel.title
    } else if let group = peer as? TelegramGroup {
        return group.title
    }
    return ""
}

// Classify a message's primary media into a locale-stable tag for the reply snapshot.
// Returns nil for text-only messages.
private func patchgramReplyMediaKind(from message: Message) -> String? {
    for media in message.media {
        if media is TelegramMediaImage {
            return "photo"
        } else if let file = media as? TelegramMediaFile {
            if file.isInstantVideo {
                return "round"
            } else if file.isVoice {
                return "voice"
            } else if file.isSticker || file.isVideoSticker || file.isAnimatedSticker {
                return "sticker"
            } else if file.isAnimated {
                return "gif"
            } else if file.isVideo {
                return "video"
            } else if file.isMusic {
                return "audio"
            } else {
                return "file"
            }
        } else if media is TelegramMediaContact {
            return "contact"
        } else if media is TelegramMediaMap {
            return "location"
        } else if media is TelegramMediaPoll {
            return "poll"
        }
    }
    return nil
}

// Build a reply snapshot for the message being replied to, so the reply quote box can
// still show a label if that message is later deleted (and drops out of associatedMessages).
func patchgramMakeReplySnapshot(for message: Message) -> PatchgramReplySnapshotAttribute {
    let mediaKind = patchgramReplyMediaKind(from: message)
    let captionText = String(message.text.prefix(100))
    let authorName = patchgramPeerDisplayTitle(message.effectiveAuthor)
    return PatchgramReplySnapshotAttribute(mediaKind: mediaKind, captionText: captionText, authorName: authorName)
}

// Build the edit-history attribute list for an edit that is about to be applied:
// carries over the previous versions and appends the previous (now-outgoing) text.
// Returns nil when nothing needs to be recorded (text unchanged, or history disabled).
func patchgramEditHistoryAttributes(previousMessage: Message, newText: String) -> [MessageAttribute]? {
    guard PatchgramRuntime.saveEditHistory else {
        return nil
    }
    if previousMessage.text == newText {
        return nil
    }
    if previousMessage.text.isEmpty && previousMessage.media.isEmpty {
        return nil
    }
    // The date of the version being superseded: the date of the last recorded edit if we
    // already have history, otherwise the original message date.
    let previousVersionDate: Int32
    if let editAttribute = previousMessage.attributes.first(where: { $0 is EditedMessageAttribute }) as? EditedMessageAttribute {
        previousVersionDate = editAttribute.date
    } else {
        previousVersionDate = previousMessage.timestamp
    }
    let previousEntities = (previousMessage.attributes.first(where: { $0 is TextEntitiesMessageAttribute }) as? TextEntitiesMessageAttribute)?.entities ?? []
    let entry = PatchgramEditHistoryEntry(date: previousVersionDate, text: previousMessage.text, entities: previousEntities)
    if let existing = previousMessage.attributes.first(where: { $0 is PatchgramEditHistoryAttribute }) as? PatchgramEditHistoryAttribute {
        return [existing.appending(entry)]
    }
    return [PatchgramEditHistoryAttribute(entries: [entry])]
}
