import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext

// When somebody joined a channel or group, for the "Show Joined Date" profile rows.
//
// Two callers share it. A channel or supergroup profile asks about this account's own membership;
// a member's profile opened from inside a group asks about that member's. Both are the same
// question — a join date lives on the membership, not on the peer, so neither can be read from the
// cached peer data and both take a `channels.getParticipant`.
//
// The answer never changes while the membership lasts, so it is kept for the lifetime of the
// process and each (peer, participant) pair is asked about once.
//
// The cache is keyed by account as well: two accounts in the same channel joined it on different
// days, and switching accounts must not show one account the other's date.
public final class PatchgramChannelJoinDateStore {
    public static let shared = PatchgramChannelJoinDateStore()

    public struct Key: Hashable {
        public let accountPeerId: EnginePeer.Id
        public let peerId: EnginePeer.Id
        public let participantId: EnginePeer.Id
    }

    private let lock = NSLock()
    private var cache: [Key: Int32] = [:]
    private var pending: Set<Key> = []

    private let updatedPipe = ValuePipe<Key>()
    public var updated: Signal<Key, NoError> {
        return self.updatedPipe.signal()
    }

    public func cachedDate(accountPeerId: EnginePeer.Id, peerId: EnginePeer.Id, participantId: EnginePeer.Id) -> Int32? {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.cache[Key(accountPeerId: accountPeerId, peerId: peerId, participantId: participantId)]
    }

    public func request(context: AccountContext, peerId: EnginePeer.Id, participantId: EnginePeer.Id) {
        let key = Key(accountPeerId: context.account.peerId, peerId: peerId, participantId: participantId)

        self.lock.lock()
        if self.cache[key] != nil || self.pending.contains(key) {
            self.lock.unlock()
            return
        }
        self.pending.insert(key)
        self.lock.unlock()

        let _ = (self.fetch(context: context, peerId: peerId, participantId: participantId)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] date in
            guard let self else {
                return
            }
            // A nil date means not a member, or a failed request. It is left uncached, so opening
            // the profile again asks once more rather than settling on "no date".
            self.lock.lock()
            self.pending.remove(key)
            if let date {
                self.cache[key] = date
            }
            self.lock.unlock()
            if date != nil {
                self.updatedPipe.putNext(key)
            }
        })
    }

    private func fetch(context: AccountContext, peerId: EnginePeer.Id, participantId: EnginePeer.Id) -> Signal<Int32?, NoError> {
        // A legacy group carries its whole participant list in the cached data, join dates included,
        // so it needs nothing fetched from the network.
        if peerId.namespace == Namespaces.Peer.CloudGroup {
            return context.engine.data.get(
                TelegramEngine.EngineData.Item.Peer.Peer(id: peerId),
                TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId)
            )
            |> map { peer, cachedData -> Int32? in
                guard let peer, case let .legacyGroup(group) = peer else {
                    return nil
                }
                guard let groupData = cachedData.flatMap({ $0 as? CachedGroupData }), let participants = groupData.participants else {
                    return nil
                }
                for participant in participants.participants where participant.peerId == participantId {
                    switch participant {
                    case let .member(_, _, invitedAt, _):
                        return invitedAt
                    case let .admin(_, _, invitedAt, _):
                        return invitedAt
                    case .creator:
                        // A creator predates their own membership record, so the group's creation
                        // date stands in.
                        return group.creationDate
                    }
                }
                return nil
            }
        }

        return context.engine.peers.fetchChannelParticipant(peerId: peerId, participantId: participantId)
        |> mapToSignal { participant -> Signal<Int32?, NoError> in
            guard let participant else {
                return .single(nil)
            }
            switch participant {
            case let .member(_, invitedAt, _, _, _, _):
                return .single(invitedAt)
            case .creator:
                // The creator was there from the start, and the server sends no date for them.
                return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                |> map { peer -> Int32? in
                    guard let peer, case let .channel(channel) = peer else {
                        return nil
                    }
                    return channel.creationDate
                }
            }
        }
    }
}
