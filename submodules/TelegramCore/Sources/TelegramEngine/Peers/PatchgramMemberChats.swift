import Foundation
import Postbox
import SwiftSignalKit

/// A group or channel the account is a member of, placed where its row lies in a chat list sorted by date.
public struct PatchgramMemberChat: Equatable {
    public let peer: EnginePeer
    public let index: EngineChatListIndex
    
    public init(peer: EnginePeer, index: EngineChatListIndex) {
        self.peer = peer
        self.index = index
    }
}

private func patchgramIsMemberChat(_ peer: Peer) -> Bool {
    if let channel = peer as? TelegramChannel {
        return channel.participationStatus == .member && !channel.isMonoForum
    } else if let group = peer as? TelegramGroup {
        return group.membership == .Member && !group.flags.contains(.deactivated) && group.migrationReference == nil
    } else {
        return false
    }
}

private func patchgramMemberChat(transaction: Transaction, peerId: PeerId) -> PatchgramMemberChat? {
    guard let peer = transaction.getPeer(peerId), patchgramIsMemberChat(peer) else {
        return nil
    }
    let messageIndex: MessageIndex
    if let (_, index) = transaction.getPeerChatListIndex(peerId) {
        messageIndex = index.messageIndex
    } else if let index = transaction.getTopPeerMessageIndex(peerId: peerId) {
        messageIndex = index
    } else {
        let creationDate = (peer as? TelegramChannel)?.creationDate ?? (peer as? TelegramGroup)?.creationDate ?? 0
        messageIndex = MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 0), timestamp: creationDate)
    }
    // A pin is a place in one list; here the chats of every list lie together, by date.
    return PatchgramMemberChat(peer: EnginePeer(peer), index: ChatListIndex(pinningIndex: nil, messageIndex: messageIndex))
}

/// The groups and channels the account is a member of, the newest first, for a picker that needs all of them.
///
/// A chat list view is not enough there: it shows the chats above its highest hole, an account reset takes every chat out
/// of the list until the server's pages name it again, and a page without chats ends the list for good. The chat list's
/// index keeps a row for every chat that ever stored a message, listed or not, so the first value comes from there at
/// once. The next ones add what only the server knows, from two requests that do not go through the dialogs: the
/// public chats the account administers, and the chats it may post stories to (private ones too).
func _internal_patchgramMemberChats(account: Account) -> Signal<[PatchgramMemberChat], NoError> {
    let administered: Signal<[PeerId], NoError> = .single([])
    |> then(_internal_adminedPublicChannels(account: account)
    |> map { channels -> [PeerId] in
        return channels.map(\.peer.id)
    })
    let postingStories: Signal<[PeerId], NoError> = .single([])
    |> then(_internal_channelsForStories(account: account)
    |> map { peers -> [PeerId] in
        return peers.map(\.id)
    })
    
    return combineLatest(administered, postingStories)
    |> map { administered, postingStories -> Set<PeerId> in
        return Set(administered).union(postingStories)
    }
    |> distinctUntilChanged
    |> mapToSignal { serverPeerIds -> Signal<[PatchgramMemberChat], NoError> in
        return account.postbox.transaction { transaction -> [PatchgramMemberChat] in
            let peerIds = serverPeerIds.union(transaction.chatListGetAllPeerIds().filter { peerId in
                return peerId.namespace == Namespaces.Peer.CloudChannel || peerId.namespace == Namespaces.Peer.CloudGroup
            })
            return peerIds.compactMap { peerId in
                return patchgramMemberChat(transaction: transaction, peerId: peerId)
            }.sorted(by: { $0.index > $1.index })
        }
    }
    |> distinctUntilChanged
}
