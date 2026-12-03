import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

// Patchgram "Read Actions": reads the user asked for by name ("Mark as Read up to Here", "Read and Send
// Receipt"), modelled on the Telegram Desktop fork Tele.
//
// Reading a chat normally moves the local read state, and the synchronizer pushes it to the server.
// "Disable read messages" drops that push (`pushPeerReadState`), so a chat read under it is read on this
// device only and the local mark is usually already at the newest message. Moving the local mark
// again would therefore push nothing at all. An explicit read action asks the server directly instead:
// the user named the action, so the receipt goes out whatever the suppression says.

public extension PatchgramRuntime {
    /// Whether reading this chat currently keeps the read receipt on the device ("Disable read messages",
    /// minus its exceptions and "Read on action"). The same answer holds for the chat's threads (forum topics, a
    /// post's comments in this discussion group, direct-messages threads): see `pushThreadReadReceipt`.
    static func readReceiptsHidden(peerId: EnginePeer.Id) -> Bool {
        return self.shouldSuppressMessageReadReceipts(peerId: peerId.toInt64())
    }
}

private enum PatchgramReadReceiptRequest {
    case history(Api.InputPeer, maxId: Int32)
    case channel(Api.InputChannel, maxId: Int32)
    case discussion(Api.InputPeer, threadId: Int32, maxId: Int32)
    case savedHistory(parent: Api.InputPeer, peer: Api.InputPeer, maxId: Int32)
    case encrypted(Api.InputEncryptedChat, maxDate: Int32)
}

/// The id a whole-chat read ends at: the server's newest message, which can be newer than anything stored
/// (the dialog's `top_message` lives in the read state as `maxKnownId`). Same rule as
/// `_internal_readPeerHistoryToTopInteractively`.
private func patchgramServerTopMessageId(transaction: Transaction, peerId: PeerId) -> Int32? {
    var result = transaction.getTopPeerMessageIndex(peerId: peerId, namespace: Namespaces.Message.Cloud)?.id.id
    if let states = transaction.getPeerReadStates(peerId) {
        for (namespace, state) in states where namespace == Namespaces.Message.Cloud {
            if case let .idBased(maxIncomingReadId, _, maxKnownId, _, _) = state, maxKnownId < Int32.max - 1 {
                result = max(result ?? 0, max(maxKnownId, maxIncomingReadId))
            }
        }
    }
    if let result, result > 0 {
        return result
    }
    return nil
}

private func patchgramThreadTopMessageId(transaction: Transaction, peerId: PeerId, threadId: Int64) -> Int32? {
    if let index = transaction.getMessageHistoryThreadTopMessage(peerId: peerId, threadId: threadId, namespaces: Set([Namespaces.Message.Cloud])) {
        return index.id.id
    }
    return transaction.getMessagesWithThreadId(peerId: peerId, namespace: Namespaces.Message.Cloud, threadId: threadId, from: MessageIndex.upperBound(peerId: peerId, namespace: Namespaces.Message.Cloud), includeFrom: false, to: MessageIndex.lowerBound(peerId: peerId, namespace: Namespaces.Message.Cloud), limit: 1).first?.id.id
}

private func patchgramReadReceiptRequest(transaction: Transaction, peerId: PeerId, threadId: Int64?, index: MessageIndex?) -> PatchgramReadReceiptRequest? {
    guard let peer = transaction.getPeer(peerId) else {
        return nil
    }
    // A channel the account is not a member of has no read state on the server.
    guard peerKeepsReadState(peer) else {
        return nil
    }
    if peerId.namespace == Namespaces.Peer.SecretChat {
        guard let inputChat = apiInputSecretChat(peer) else {
            return nil
        }
        var maxDate = index?.timestamp ?? 0
        if index == nil {
            maxDate = transaction.getTopPeerMessageIndex(peerId: peerId)?.timestamp ?? 0
        }
        // A zero date is rejected (MAX_DATE_INVALID), see `pushPeerReadState`.
        guard maxDate > 0 else {
            return nil
        }
        return .encrypted(inputChat, maxDate: maxDate)
    }
    if let index, index.id.namespace != Namespaces.Message.Cloud {
        // Local and scheduled messages have no server id to read up to.
        return nil
    }
    guard let inputPeer = apiInputPeer(peer) else {
        return nil
    }
    var threadId = threadId
    // A forum (or a channel's direct messages) shown as one list reads by topic, the way the topics
    // themselves do; Tele's "mark as read up to here" does the same with the message's topic.
    if threadId == nil, let index, peer.isForumOrMonoForum, let messageThreadId = transaction.getMessage(index.id)?.threadId {
        threadId = messageThreadId
    }
    if let threadId {
        if let channel = peer as? TelegramChannel, channel.flags.contains(.isMonoforum) {
            guard let subPeer = transaction.getPeer(PeerId(threadId)).flatMap(apiInputPeer) else {
                return nil
            }
            guard let maxId = index?.id.id ?? patchgramThreadTopMessageId(transaction: transaction, peerId: peerId, threadId: threadId) else {
                return nil
            }
            return .savedHistory(parent: inputPeer, peer: subPeer, maxId: maxId)
        } else {
            // A forum topic, or a reply thread (a post's comments in its discussion group).
            guard let maxId = index?.id.id ?? patchgramThreadTopMessageId(transaction: transaction, peerId: peerId, threadId: threadId) else {
                return nil
            }
            return .discussion(inputPeer, threadId: Int32(clamping: threadId), maxId: maxId)
        }
    }
    guard let maxId = index?.id.id ?? patchgramServerTopMessageId(transaction: transaction, peerId: peerId) else {
        return nil
    }
    if peerId.namespace == Namespaces.Peer.CloudChannel {
        guard let inputChannel = apiInputChannel(peer) else {
            return nil
        }
        return .channel(inputChannel, maxId: maxId)
    }
    return .history(inputPeer, maxId: maxId)
}

func _internal_patchgramSendReadReceipt(account: Account, peerId: PeerId, threadId: Int64?, index: MessageIndex?) -> Signal<Bool, NoError> {
    let network = account.network
    let stateManager = account.stateManager
    return account.postbox.transaction { transaction -> PatchgramReadReceiptRequest? in
        return patchgramReadReceiptRequest(transaction: transaction, peerId: peerId, threadId: threadId, index: index)
    }
    |> mapToSignal { request -> Signal<Bool, NoError> in
        guard let request else {
            return .single(false)
        }
        switch request {
        case let .history(inputPeer, maxId):
            return network.request(Api.functions.messages.readHistory(peer: inputPeer, maxId: maxId))
            |> map(Optional.init)
            |> `catch` { _ -> Signal<Api.messages.AffectedMessages?, NoError> in
                return .single(nil)
            }
            |> map { result -> Bool in
                guard let result else {
                    return false
                }
                switch result {
                case let .affectedMessages(affectedMessagesData):
                    // The answer moves the account's pts; leaving it out opens a gap the next update has to
                    // fetch a difference for.
                    stateManager?.addUpdateGroups([.updatePts(pts: affectedMessagesData.pts, ptsCount: affectedMessagesData.ptsCount)])
                }
                return true
            }
        case let .channel(inputChannel, maxId):
            return network.request(Api.functions.channels.readHistory(channel: inputChannel, maxId: maxId))
            |> map { _ -> Bool in true }
            |> `catch` { _ -> Signal<Bool, NoError> in
                return .single(false)
            }
        case let .discussion(inputPeer, threadId, maxId):
            return network.request(Api.functions.messages.readDiscussion(peer: inputPeer, msgId: threadId, readMaxId: maxId))
            |> map { _ -> Bool in true }
            |> `catch` { _ -> Signal<Bool, NoError> in
                return .single(false)
            }
        case let .savedHistory(parent, peer, maxId):
            return network.request(Api.functions.messages.readSavedHistory(parentPeer: parent, peer: peer, maxId: maxId))
            |> map { _ -> Bool in true }
            |> `catch` { _ -> Signal<Bool, NoError> in
                return .single(false)
            }
        case let .encrypted(inputChat, maxDate):
            return network.request(Api.functions.messages.readEncryptedHistory(peer: inputChat, maxDate: maxDate))
            |> map { _ -> Bool in true }
            |> `catch` { _ -> Signal<Bool, NoError> in
                return .single(false)
            }
        }
    }
}

public extension TelegramEngine.Messages {
    /// Tells the server the chat (or one topic, reply thread or direct-messages thread) is read up to
    /// `index`, or up to its newest message when `index` is nil, regardless of "Disable read messages".
    /// Only the receipt: callers move the local read state themselves, through the path that fits the
    /// screen (`applyMaxReadIndex(for:)` in a chat, `togglePeersUnreadMarkInteractively` in the chat list).
    /// Reports whether the server accepted it.
    func patchgramSendReadReceipt(peerId: EnginePeer.Id, threadId: Int64?, index: EngineMessage.Index?) -> Signal<Bool, NoError> {
        return _internal_patchgramSendReadReceipt(account: self.account, peerId: peerId, threadId: threadId, index: index)
    }

    /// Clears a chat's (or topic's) unread mentions. Follows "Disable read messages" like every other read:
    /// with it on, the mentions are cleared on this device only.
    func patchgramReadAllMentions(peerId: EnginePeer.Id, threadId: Int64?) -> Signal<Never, NoError> {
        return clearPeerUnseenPersonalMessagesInteractively(account: self.account, peerId: peerId, threadId: threadId)
    }

    /// Clears a chat's (or topic's) unread reactions and poll votes, under the same rule as mentions.
    func patchgramReadAllReactions(peerId: EnginePeer.Id, threadId: Int64?) -> Signal<Never, NoError> {
        return clearPeerUnseenReactionsAndPollVotesInteractively(account: self.account, peerId: peerId, threadId: threadId)
    }
}
