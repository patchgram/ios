import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit

func _internal_requestUpdatePeerIsBlocked(account: Account, peerId: PeerId, isBlocked: Bool, sourceMessageId: MessageId? = nil) -> Signal<Void, NoError> {
    return account.postbox.transaction { transaction -> Signal<Void, NoError> in
        if let peer = transaction.getPeer(peerId), let inputPeer = apiInputPeer(peer, sourceMessageId: sourceMessageId, transaction: transaction) {
            let signal: Signal<Api.Bool, MTRpcError>
            if isBlocked {
                signal = account.network.request(Api.functions.contacts.block(flags: 0, untilDate: nil, id: inputPeer))
            } else {
                signal = account.network.request(Api.functions.contacts.unblock(flags: 0, id: inputPeer))
            }
            return signal
                |> map(Optional.init)
                |> `catch` { _ -> Signal<Api.Bool?, NoError> in
                    return .single(nil)
                }
                |> mapToSignal { result -> Signal<Void, NoError> in
                    return account.postbox.transaction { transaction -> Void in
                        if result != nil {
                            // Patchgram "Hide Blocked Messages": the block list is only fetched at
                            // launch, so a block made here has to be recorded here too — otherwise
                            // the setting would not take effect until the app was restarted.
                            PatchgramRuntime.patchgramSetPeerBlocked(peerId.toInt64(), blocked: isBlocked)
                            transaction.updatePeerCachedData(peerIds: Set([peerId]), update: { _, current in
                                let previous: CachedUserData
                                if let current = current as? CachedUserData {
                                    previous = current
                                } else {
                                    previous = CachedUserData()
                                }
                                return previous.withUpdatedIsBlocked(isBlocked)
                            })
                        }
                    }
                }
        } else {
            return .complete()
        }
    } |> switchToLatest
}

func _internal_requestUpdatePeerIsBlockedFromStories(account: Account, peerId: PeerId, isBlocked: Bool) -> Signal<Void, NoError> {
    return account.postbox.transaction { transaction -> Signal<Void, NoError> in
        if let peer = transaction.getPeer(peerId), let inputPeer = apiInputPeer(peer) {
            let flags: Int32 = 1 << 0
            let signal: Signal<Api.Bool, MTRpcError>
            if isBlocked {
                signal = account.network.request(Api.functions.contacts.block(flags: flags, untilDate: nil, id: inputPeer))
            } else {
                signal = account.network.request(Api.functions.contacts.unblock(flags: flags, id: inputPeer))
            }
            return signal
                |> map(Optional.init)
                |> `catch` { _ -> Signal<Api.Bool?, NoError> in
                    return .single(nil)
                }
                |> mapToSignal { result -> Signal<Void, NoError> in
                    return account.postbox.transaction { transaction -> Void in
                        if result != nil {
                            // Patchgram "Hide Blocked Messages": the block list is only fetched at
                            // launch, so a block made here has to be recorded here too — otherwise
                            // the setting would not take effect until the app was restarted.
                            PatchgramRuntime.patchgramSetPeerBlocked(peerId.toInt64(), blocked: isBlocked)
                            transaction.updatePeerCachedData(peerIds: Set([peerId]), update: { _, current in
                                let previous: CachedUserData
                                if let current = current as? CachedUserData {
                                    previous = current
                                } else {
                                    previous = CachedUserData()
                                }
                                var userFlags = previous.flags
                                if isBlocked {
                                    userFlags.insert(.isBlockedFromStories)
                                } else {
                                    userFlags.remove(.isBlockedFromStories)
                                }
                                return previous.withUpdatedFlags(userFlags)
                            })
                        }
                    }
                }
        } else {
            return .complete()
        }
    } |> switchToLatest
}


/// Patchgram "Hide Blocked Messages": load who is blocked, once per launch.
///
/// Nothing local answers this question. `CachedUserData.isBlocked` exists only for people whose full
/// profile has been fetched, which in a group is almost nobody, and the block list itself is never
/// stored. So the list is read from the server and kept in memory, with blocks and unblocks made on
/// this device folded in as they happen.
public func patchgramRefreshBlockedPeerIds(account: Account) -> Signal<Never, NoError> {
    return account.network.request(Api.functions.contacts.getBlocked(flags: 0, offset: 0, limit: 500))
    |> `catch` { _ -> Signal<Api.contacts.Blocked, NoError> in
        return .complete()
    }
    |> mapToSignal { result -> Signal<Never, NoError> in
        var ids = Set<Int64>()
        let blocked: [Api.PeerBlocked]
        switch result {
        case let .blocked(blockedData):
            blocked = blockedData.blocked
        case let .blockedSlice(blockedSliceData):
            blocked = blockedSliceData.blocked
        }
        for blockedPeer in blocked {
            switch blockedPeer {
            case let .peerBlocked(peerBlockedData):
                ids.insert(peerBlockedData.peerId.peerId.toInt64())
            }
        }
        PatchgramRuntime.patchgramSetBlockedPeerIds(ids)
        return .complete()
    }
}
