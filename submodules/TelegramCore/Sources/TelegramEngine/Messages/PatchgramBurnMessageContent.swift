import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit

// Patchgram "Burn": destroy a self-destructing message's media now, on purpose.
//
// This is the one action that has to happen *despite* "Disable TTL", which exists to stop exactly
// this from happening by itself. That setting suppresses the burn in three separate places — the
// "read contents" request is never sent, the autoremove worker leaves the message alone, and the
// media is never swapped for expired content — so a burn routed through the ordinary consume path
// is silently swallowed by all three. Hence a path of its own.
//
// What it does is what the timer would have done: the content is consumed, the media becomes
// expired content, and the message stays where it is reading "Expired photo" on both sides. It is
// not a deletion; a self-destructing message never disappears.
//
// Secret chats keep their own machinery and are left alone: there the timer is the protocol's, not
// ours, and the message really is deleted at the end of it.
func _internal_patchgramBurnMessageContent(account: Account, messageId: MessageId) -> Signal<Void, NoError> {
    return account.postbox.transaction { transaction -> Signal<Void, NoError> in
        guard let message = transaction.getMessage(messageId), messageId.peerId.namespace != Namespaces.Peer.SecretChat else {
            return .complete()
        }

        // The same rule the deletion path applies, so burning behaves like deleting where the
        // setting says it should — including the message namespaces it deliberately leaves out.
        let keepLocalCopy = patchgramShouldSaveDeletedMessage(transaction: transaction, id: messageId)

        let timestamp = Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)
        transaction.updateMessage(messageId, update: { currentMessage in
            var attributes = currentMessage.attributes
            var media = currentMessage.media
            var tags = currentMessage.tags

            for i in 0 ..< attributes.count {
                if let attribute = attributes[i] as? ConsumableContentMessageAttribute {
                    if !attribute.consumed {
                        attributes[i] = ConsumableContentMessageAttribute(consumed: true)
                    }
                } else if let attribute = attributes[i] as? ConsumablePersonalMentionMessageAttribute, !attribute.consumed {
                    if attribute.pending {
                        transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: messageId, action: nil)
                    }
                    attributes[i] = ConsumablePersonalMentionMessageAttribute(consumed: true, pending: false)
                } else if let attribute = attributes[i] as? AutoremoveTimeoutMessageAttribute {
                    // Backdated so nothing later mistakes this for a countdown still to run.
                    attributes[i] = AutoremoveTimeoutMessageAttribute(timeout: attribute.timeout, countdownBeginTime: timestamp - attribute.timeout)
                } else if let attribute = attributes[i] as? AutoclearTimeoutMessageAttribute {
                    attributes[i] = AutoclearTimeoutMessageAttribute(timeout: attribute.timeout, countdownBeginTime: timestamp - attribute.timeout)
                }
            }

            // With "Save deleted messages" on, the point of burning is that it goes for everybody
            // else while this device keeps its copy — the same bargain that setting strikes for a
            // deleted message. Keeping the copy is not this function's job beyond recording it: the
            // storage carries the attribute across every overwrite and puts its media back whenever
            // something tries to make the message expired, including the expiry set right below. So
            // the media is expired here unconditionally, and a message with a copy simply never
            // stays that way.
            if keepLocalCopy && !media.isEmpty && !media.contains(where: { $0 is TelegramMediaExpiredContent }) {
                attributes.removeAll(where: { $0 is PatchgramBurnedMediaAttribute })
                attributes.append(PatchgramBurnedMediaAttribute(media: media))
            }

            for i in 0 ..< media.count {
                if let _ = media[i] as? TelegramMediaImage {
                    media[i] = TelegramMediaExpiredContent(data: .image)
                } else if let file = media[i] as? TelegramMediaFile {
                    if file.isInstantVideo {
                        media[i] = TelegramMediaExpiredContent(data: .videoMessage)
                    } else if file.isVoice {
                        media[i] = TelegramMediaExpiredContent(data: .voiceMessage)
                    } else {
                        media[i] = TelegramMediaExpiredContent(data: .file)
                    }
                }
            }

            var storeForwardInfo: StoreMessageForwardInfo?
            if let forwardInfo = currentMessage.forwardInfo {
                storeForwardInfo = StoreMessageForwardInfo(authorId: forwardInfo.author?.id, sourceId: forwardInfo.source?.id, sourceMessageId: forwardInfo.sourceMessageId, date: forwardInfo.date, authorSignature: forwardInfo.authorSignature, psaType: forwardInfo.psaType, flags: forwardInfo.flags)
            }
            return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: media))
        })

        // The content is gone everywhere else, which is exactly what the trash is for: the kept copy
        // has to be presented as such, or burning something with the setting on would leave no trace
        // of what happened to it.
        if keepLocalCopy {
            patchgramMarkMessageDeleted(transaction: transaction, id: messageId)
        }

        // Told to the server directly rather than through the consume queue, whose worker returns
        // without doing anything while "Disable TTL" is on. Only an incoming message can be read;
        // an outgoing one burns for the other side when they open it.
        guard message.flags.contains(.Incoming) else {
            return .complete()
        }
        if messageId.peerId.namespace == Namespaces.Peer.CloudUser || messageId.peerId.namespace == Namespaces.Peer.CloudGroup {
            return account.network.request(Api.functions.messages.readMessageContents(id: [messageId.id]))
            |> `catch` { _ -> Signal<Api.messages.AffectedMessages, NoError> in
                return .complete()
            }
            |> mapToSignal { result -> Signal<Void, NoError> in
                if case let .affectedMessages(affectedMessagesData) = result {
                    account.stateManager.addUpdateGroups([.updatePts(pts: affectedMessagesData.pts, ptsCount: affectedMessagesData.ptsCount)])
                }
                return .complete()
            }
        } else if let peer = transaction.getPeer(messageId.peerId), let inputChannel = apiInputChannel(peer) {
            return account.network.request(Api.functions.channels.readMessageContents(channel: inputChannel, id: [messageId.id]))
            |> `catch` { _ -> Signal<Api.Bool, NoError> in
                return .complete()
            }
            |> mapToSignal { _ -> Signal<Void, NoError> in
                return .complete()
            }
        }
        return .complete()
    }
    |> switchToLatest
}

/// Whether this message has already been burned, so nothing offers to burn it a second time.
///
/// Only marks a burn writes itself. This used to infer one from the consumed flag and from a
/// countdown that had run out, on the grounds that a timer message could not acquire either while
/// "Disable TTL" is on — which is wrong. That setting suppresses the network half of consumption
/// (`ManagedSynchronizeConsumeMessageContentsOperations` returns without sending anything), while
/// `_internal_markMessageContentAsConsumedInteractively`, which runs when a voice message or a round
/// video is played, writes both `consumed` and a countdown start with no such guard. Playing an
/// incoming message therefore read as burning it, at once and again once the timeout had elapsed.
///
/// The two marks below cover both outcomes of a burn: with "Save deleted messages" off the media
/// becomes expired content, and with it on the kept copy is recorded in an attribute that survives
/// the storage putting the media back.
public func patchgramMessageWasBurned(_ message: Message) -> Bool {
    if message.media.contains(where: { $0 is TelegramMediaExpiredContent }) {
        return true
    }
    return message.attributes.contains(where: { $0 is PatchgramBurnedMediaAttribute })
}
