import Foundation
import Postbox
import SwiftSignalKit

// The Recent Chats panel lists the chats the user opened, in the order they last opened them. The
// history is an ordered item list in the account's Postbox: deduplicated (reopening moves an entry to
// the front), bounded, per account, and kept across relaunches. Opening a chat or user profile
// records it in the history. Message updates never affect the order.
//
// The panel's other mode lists chats by their newest message instead; it reads the chat list and
// keeps no history of its own (see _internal_patchgramRecentChatsByLatestMessage).

/// Contents of an entry. The key carries everything the panel needs; the time is kept for diagnostics.
public final class PatchgramRecentlyOpenedChatItem: Codable {
    public let timestamp: Int32

    public init(timestamp: Int32) {
        self.timestamp = timestamp
    }
}

public enum PatchgramRecentlyOpenedChats {
    static func itemId(_ key: PatchgramRecentlyOpenedChatKey) -> MemoryBuffer {
        return MemoryBuffer(data: key.data)
    }

    public static func add(transaction: Transaction, peerId: PeerId, threadId: Int64?, timestamp: Int32 = Int32(Date().timeIntervalSince1970)) {
        let key = PatchgramRecentlyOpenedChatKey(peerId: peerId.toInt64(), threadId: threadId)
        guard let entry = CodableEntry(PatchgramRecentlyOpenedChatItem(timestamp: timestamp)) else {
            return
        }
        transaction.addOrMoveToFirstPositionOrderedItemListItem(
            collectionId: Namespaces.OrderedItemList.PatchgramRecentlyOpenedChats,
            item: OrderedItemListEntry(id: self.itemId(key), contents: entry),
            removeTailIfCountExceeds: PatchgramRecentlyOpenedChatsPolicy.storedLimit
        )
    }

    public static func remove(transaction: Transaction, peerId: PeerId, threadId: Int64?) {
        let key = PatchgramRecentlyOpenedChatKey(peerId: peerId.toInt64(), threadId: threadId)
        transaction.removeOrderedItemListItem(collectionId: Namespaces.OrderedItemList.PatchgramRecentlyOpenedChats, itemId: self.itemId(key))
    }

    /// The history, most recently opened first.
    public static func keys(transaction: Transaction) -> [PatchgramRecentlyOpenedChatKey] {
        return transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.PatchgramRecentlyOpenedChats).compactMap {
            PatchgramRecentlyOpenedChatKey(data: $0.id.makeData())
        }
    }
}

func _internal_patchgramNoteChatOpened(postbox: Postbox, peerId: PeerId, threadId: Int64?) -> Signal<Never, NoError> {
    return postbox.transaction { transaction -> Void in
        // Skip the write when the chat already heads the list: coming back to a chat from its
        // profile or a gallery re-runs viewDidAppear and would otherwise wake every observer.
        if PatchgramRecentlyOpenedChats.keys(transaction: transaction).first == PatchgramRecentlyOpenedChatKey(peerId: peerId.toInt64(), threadId: threadId) {
            return
        }
        PatchgramRecentlyOpenedChats.add(transaction: transaction, peerId: peerId, threadId: threadId)
    }
    |> ignoreValues
}

func _internal_patchgramRemoveRecentChat(postbox: Postbox, peerId: PeerId, threadId: Int64?) -> Signal<Never, NoError> {
    return postbox.transaction { transaction -> Void in
        PatchgramRecentlyOpenedChats.remove(transaction: transaction, peerId: peerId, threadId: threadId)
    }
    |> ignoreValues
}

private func patchgramRecentChatType(_ peer: Peer) -> Int {
    if let user = peer as? TelegramUser {
        return user.botInfo == nil ? 0 : 3
    } else if let channel = peer as? TelegramChannel {
        if case .broadcast = channel.info {
            return 2
        }
        return 1
    } else if peer is TelegramGroup || peer is TelegramCommunity {
        return 1
    }
    return 0
}

private func patchgramRecentTopicSummaries() -> ChatListEntrySummaryComponents {
    return ChatListEntrySummaryComponents(counterKinds: [.mention, .reaction])
}

private func patchgramRecentUserItem(view: PeerView, types: Int32) -> EngineChatList.Item? {
    let peerId = view.peerId
    // A user can be opened before a conversation exists. Peers already in a chat list use
    // its real entry so that archive filtering and unread counters still apply.
    guard view.groupId == nil || view.groupId == .root,
          let user = view.peers[peerId] as? TelegramUser,
          !EnginePeer.user(user).isDeleted, types & (1 << patchgramRecentChatType(user)) != 0 else {
        return nil
    }
    let messageIndex = MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 0), timestamp: 0)
    let isMuted: Bool
    if let settings = view.notificationSettings as? TelegramPeerNotificationSettings, case .muted = settings.muteState {
        isMuted = true
    } else {
        isMuted = false
    }
    return EngineChatList.Item(
        id: .chatList(peerId), index: .chatList(ChatListIndex(pinningIndex: nil, messageIndex: messageIndex)),
        messages: [], readCounters: nil, isMuted: isMuted, draft: nil, threadData: nil,
        renderedPeer: EngineRenderedPeer(peer: .user(user)),
        presence: view.peerPresences[peerId].map { EnginePeer.Presence($0) },
        hasUnseenMentions: false, hasUnseenReactions: false, hasUnseenPollVotes: false,
        forumTopicData: nil, topForumTopicItems: [], hasFailed: false, isContact: view.peerIsContact,
        autoremoveTimeout: nil, storyStats: nil, displayAsTopicList: false, isPremiumRequiredToMessage: false, mediaDraftContentType: nil
    )
}

/// Whether a chat a community lists belongs in the panel while that community is shown as one chat.
/// Such a community takes its chats out of the chat list (`shouldExcludePeerFromChatList` makes their
/// inclusion `.notIncluded`) and only the community's row remains, so no chat list view has them. They
/// are the chats the chat list would otherwise show: channels and supergroups linked to the community
/// that the user is a member of.
func patchgramIsRecentChatOfCollapsedCommunity(_ peer: Peer, communityId: PeerId) -> Bool {
    guard let channel = peer as? TelegramChannel, channel.linkedCommunityId == communityId else {
        return false
    }
    return !channelShouldBeExcludedFromChatList(channel, isHiddenByCollapsedCommunity: { false })
}

/// The chats of every community shown as one chat, as chat list items, read from the community's
/// linked peers since the chat list does not hold them. A community in the archive counts only when
/// the archive is included. Not filtered by chat type: each mode applies its own filters.
private func patchgramCollapsedCommunityChats(postbox: Postbox, includeArchive: Bool) -> Signal<[EngineChatList.Item], NoError> {
    return _internal_updatedCommunitiesState(postbox: postbox)
    |> map { state -> [PeerId] in
        return state.communityIds ?? []
    }
    |> distinctUntilChanged
    |> mapToSignal { communityIds -> Signal<[PeerId: PeerId], NoError> in
        if communityIds.isEmpty {
            return .single([:])
        }
        let keys: [PostboxViewKey] = communityIds.map { .peer(peerId: $0, components: [.cachedData, .groupId]) }
        return postbox.combinedView(keys: keys)
        |> map { views -> [PeerId: PeerId] in
            var communityByChat: [PeerId: PeerId] = [:]
            for key in keys {
                guard let view = views.views[key] as? PeerView, let community = view.peers[view.peerId] as? TelegramCommunity, community.participationStatus == .member, community.collapsedInDialogs == true, let cachedData = view.cachedData as? CachedCommunityData else {
                    continue
                }
                if view.groupId == Namespaces.PeerGroup.archive && !includeArchive {
                    continue
                }
                for linkedPeer in cachedData.linkedPeers where linkedPeer.peerId != view.peerId {
                    communityByChat[linkedPeer.peerId] = view.peerId
                }
            }
            return communityByChat
        }
        |> distinctUntilChanged
    }
    |> mapToSignal { communityByChat -> Signal<[EngineChatList.Item], NoError> in
        let peerIds = communityByChat.keys.sorted(by: { $0.toInt64() < $1.toInt64() })
        if peerIds.isEmpty {
            return .single([])
        }
        let namespace = Namespaces.Message.Cloud
        let topMessageKey: PostboxViewKey = .topChatMessage(peerIds: peerIds)
        let unreadKey: PostboxViewKey = .unreadCounts(items: peerIds.map { .peer(id: $0, handleThreads: true) })
        func peerKey(_ peerId: PeerId) -> PostboxViewKey {
            return .peer(peerId: peerId, components: [])
        }
        // A local read has already left its counter key, so nothing pending is subtracted.
        var counterKeys = Set<MessageCounterKey>()
        for peerId in peerIds {
            counterKeys.insert(MessageCounterKey(peerId: peerId, threadId: nil, kind: .mention))
            counterKeys.insert(MessageCounterKey(peerId: peerId, threadId: nil, kind: .reaction))
        }
        let countersKey: PostboxViewKey = .messageCounterStats(keys: counterKeys)
        var keys: [PostboxViewKey] = [topMessageKey, unreadKey, countersKey]
        for peerId in peerIds {
            keys.append(peerKey(peerId))
        }
        return postbox.combinedView(keys: keys)
        |> map { views -> [EngineChatList.Item] in
            let topMessages = (views.views[topMessageKey] as? TopChatMessageView)?.messages ?? [:]
            var readStates: [PeerId: CombinedPeerReadState] = [:]
            for entry in (views.views[unreadKey] as? UnreadMessageCountsView)?.entries ?? [] {
                if case let .peer(peerId, state) = entry, let state {
                    readStates[peerId] = state
                }
            }
            let counterStats = (views.views[countersKey] as? MessageCounterStatsView)?.stats ?? [:]
            func hasUnseen(_ peerId: PeerId, _ kind: MessageCounterKind) -> Bool {
                return (counterStats[MessageCounterKey(peerId: peerId, threadId: nil, kind: kind)]?.count ?? 0) > 0
            }
            var result: [EngineChatList.Item] = []
            for peerId in peerIds {
                guard let view = views.views[peerKey(peerId)] as? PeerView, let peer = view.peers[peerId], let communityId = communityByChat[peerId], patchgramIsRecentChatOfCollapsedCommunity(peer, communityId: communityId) else {
                    continue
                }
                let message = topMessages[peerId]
                let isMuted: Bool
                if let settings = view.notificationSettings as? TelegramPeerNotificationSettings, case .muted = settings.muteState {
                    isMuted = true
                } else {
                    isMuted = false
                }
                let messageIndex = message?.index ?? MessageIndex(id: MessageId(peerId: peerId, namespace: namespace, id: 0), timestamp: 0)
                result.append(EngineChatList.Item(
                    id: .chatList(peerId), index: .chatList(ChatListIndex(pinningIndex: nil, messageIndex: messageIndex)),
                    messages: message.map { [EngineMessage($0)] } ?? [], readCounters: readStates[peerId].map { EnginePeerReadCounters(state: $0, isMuted: isMuted) }, isMuted: isMuted, draft: nil, threadData: nil,
                    renderedPeer: EngineRenderedPeer(peer: EnginePeer(peer)), presence: nil,
                    hasUnseenMentions: hasUnseen(peerId, .mention), hasUnseenReactions: hasUnseen(peerId, .reaction),
                    hasUnseenPollVotes: false, forumTopicData: nil, topForumTopicItems: [], hasFailed: false, isContact: false,
                    autoremoveTimeout: nil, storyStats: nil, displayAsTopicList: false, isPremiumRequiredToMessage: false, mediaDraftContentType: nil
                ))
            }
            return result
        }
        |> distinctUntilChanged
    }
}

/// The panel's chats: the opened history, filtered by chat type and archive, in open order. The
/// chat list view supplies each chat's unread counters, mute state and presence, so badges update in
/// place while the order only changes when a chat is opened or removed.
func _internal_patchgramRecentChats(account: Account, types: Int32, includeArchive: Bool) -> Signal<[EngineChatList.Item], NoError> {
    guard types & 31 != 0 else {
        return .single([])
    }
    let includeTopics = types & 16 != 0
    let accountPeerId = account.peerId
    let historyKey: PostboxViewKey = .orderedItemList(id: Namespaces.OrderedItemList.PatchgramRecentlyOpenedChats)
    return account.postbox.combinedView(keys: [historyKey])
    |> map { views -> [PatchgramRecentlyOpenedChatKey] in
        guard let view = views.views[historyKey] as? OrderedItemListView else {
            return []
        }
        return view.items.compactMap { item -> PatchgramRecentlyOpenedChatKey? in
            guard let key = PatchgramRecentlyOpenedChatKey(data: item.id.makeData()), key.peerId != accountPeerId.toInt64() else {
                return nil
            }
            if key.threadId != nil && !includeTopics {
                return nil
            }
            return key
        }
    }
    |> distinctUntilChanged
    |> mapToSignal { opened -> Signal<[EngineChatList.Item], NoError> in
        let peerIds = Set(opened.map { PeerId($0.peerId) })
        if peerIds.isEmpty {
            return .single([])
        }
        // Only the opened peers pass, so the window always holds all of them: no paging, and a chat
        // with an old last message is found just as well as a busy one. An empty pin list makes
        // Postbox merge pinned chats with ordinary ones. The archive is scanned only when enabled.
        let predicate = ChatListFilterPredicate(includePeerIds: [], excludePeerIds: [accountPeerId], pinnedPeerIds: [], messageCounterKind: nil, includeAdditionalPeerGroupIds: includeArchive ? [Namespaces.PeerGroup.archive] : [], include: { peer, _, _, _, _ in
            return peerIds.contains(peer.id)
        })
        let list = account.viewTracker.tailChatListView(groupId: .root, filterPredicate: predicate, count: peerIds.count + 1)
        |> map { view, _ in EngineChatList(view, accountPeerId: accountPeerId) }
        |> distinctUntilChanged
        // Chats of a community shown as one chat are not in the chat list; they come from the community.
        return combineLatest(list, patchgramCollapsedCommunityChats(postbox: account.postbox, includeArchive: includeArchive))
        |> mapToSignal { list, communityChats -> Signal<[EngineChatList.Item], NoError> in
            var available: [PatchgramRecentlyOpenedChatKey: EngineChatList.Item] = [:]
            var forumIds: [PeerId] = []
            for item in list.items + communityChats {
                guard case .chatList = item.id, let peer = item.renderedPeer.peer, !peer.isDeleted else {
                    continue
                }
                let key = PatchgramRecentlyOpenedChatKey(peerId: peer.id.toInt64(), threadId: nil)
                if available[key] != nil || forumIds.contains(peer.id) {
                    continue
                }
                if case let .channel(channel) = peer, channel.isForum {
                    forumIds.append(peer.id)
                }
                if types & (1 << patchgramRecentChatType(peer._asPeer())) != 0 {
                    available[key] = item
                }
            }
            let openedTopics = Set(opened.filter { $0.threadId != nil })
            var keys: [PostboxViewKey] = forumIds.filter { forumId in
                openedTopics.contains(where: { $0.peerId == forumId.toInt64() })
            }.map { .messageHistoryThreadIndex(id: $0, summaryComponents: patchgramRecentTopicSummaries()) }
            if types & 9 != 0 {
                keys += opened.compactMap { key in
                    let peerId = PeerId(key.peerId)
                    guard key.threadId == nil, peerId.namespace == Namespaces.Peer.CloudUser, available[key] == nil else {
                        return nil
                    }
                    return .peer(peerId: peerId, components: [.groupId])
                }
            }
            let supplementalItems: Signal<[PatchgramRecentlyOpenedChatKey: EngineChatList.Item], NoError>
            if keys.isEmpty {
                supplementalItems = .single([:])
            } else {
                supplementalItems = account.postbox.combinedView(keys: keys)
                |> map { views in
                    var result: [PatchgramRecentlyOpenedChatKey: EngineChatList.Item] = [:]
                    for key in keys {
                        if let view = views.views[key] as? PeerView {
                            if let item = patchgramRecentUserItem(view: view, types: types) {
                                result[PatchgramRecentlyOpenedChatKey(peerId: view.peerId.toInt64(), threadId: nil)] = item
                            }
                            continue
                        }
                        guard let view = views.views[key] as? MessageHistoryThreadIndexView, let peer = view.peer else { continue }
                        for topic in view.items {
                            let topicKey = PatchgramRecentlyOpenedChatKey(peerId: peer.id.toInt64(), threadId: topic.id)
                            guard openedTopics.contains(topicKey), let data = topic.info.get(MessageHistoryThreadData.self), !data.isHidden else { continue }
                            let message = topic.topMessage
                            let mentions = topic.messageCounters[.mention]
                            let reactions = topic.messageCounters[.reaction]
                            let isMuted: Bool
                            switch data.notificationSettings.muteState {
                            case .muted: isMuted = true
                            case .unmuted: isMuted = false
                            case .default:
                                if let settings = view.peerNotificationSettings as? TelegramPeerNotificationSettings, case .muted = settings.muteState { isMuted = true } else { isMuted = false }
                            }
                            result[topicKey] = EngineChatList.Item(
                                id: .forum(topic.id), index: .forum(pinnedIndex: .none, timestamp: message?.timestamp ?? 0, threadId: topic.id, namespace: message?.id.namespace ?? Namespaces.Message.Cloud, id: message?.id.id ?? 0),
                                messages: message.map { [EngineMessage($0)] } ?? [], readCounters: nil, isMuted: isMuted, draft: nil, threadData: data,
                                renderedPeer: EngineRenderedPeer(peer: EnginePeer(peer)), presence: nil,
                                hasUnseenMentions: (mentions?.count ?? 0) > 0,
                                hasUnseenReactions: (reactions?.count ?? 0) > 0,
                                hasUnseenPollVotes: false, forumTopicData: nil, topForumTopicItems: [], hasFailed: false, isContact: false,
                                autoremoveTimeout: nil, storyStats: nil, displayAsTopicList: false, isPremiumRequiredToMessage: false, mediaDraftContentType: nil
                            )
                        }
                    }
                    return result
                }
            }
            return supplementalItems
            |> map { items -> [EngineChatList.Item] in
                return PatchgramRecentlyOpenedChatsPolicy.ordered(opened: opened, available: available.merging(items, uniquingKeysWith: { lhs, _ in lhs }))
            }
        }
    }
    |> distinctUntilChanged
}

/// Topic items of the given forums, and whether any of them is still loading.
private func patchgramRecentTopicItems(account: Account, forums: [PeerId]) -> Signal<([EngineChatList.Item], Bool), NoError> {
    let keys: [PostboxViewKey] = forums.map { .messageHistoryThreadIndex(id: $0, summaryComponents: patchgramRecentTopicSummaries()) }
    if keys.isEmpty {
        return .single(([], false))
    } else {
        return account.postbox.combinedView(keys: keys)
        |> map { views in
            var result: [EngineChatList.Item] = []
            var isLoading = false
            for key in keys {
                guard let view = views.views[key] as? MessageHistoryThreadIndexView, let peer = view.peer else { continue }
                isLoading = isLoading || view.isLoading
                for topic in view.items {
                    guard let data = topic.info.get(MessageHistoryThreadData.self), !data.isHidden, let message = topic.topMessage else { continue }
                    let mentions = topic.messageCounters[.mention]
                    let reactions = topic.messageCounters[.reaction]
                    let isMuted: Bool
                    switch data.notificationSettings.muteState {
                    case .muted: isMuted = true
                    case .unmuted: isMuted = false
                    case .default:
                        if let settings = view.peerNotificationSettings as? TelegramPeerNotificationSettings, case .muted = settings.muteState { isMuted = true } else { isMuted = false }
                    }
                    result.append(EngineChatList.Item(
                        id: .forum(topic.id), index: .forum(pinnedIndex: .none, timestamp: message.timestamp, threadId: topic.id, namespace: message.id.namespace, id: message.id.id),
                        messages: [EngineMessage(message)], readCounters: nil, isMuted: isMuted, draft: nil, threadData: data,
                        renderedPeer: EngineRenderedPeer(peer: EnginePeer(peer)), presence: nil,
                        hasUnseenMentions: (mentions?.count ?? 0) > 0,
                        hasUnseenReactions: (reactions?.count ?? 0) > 0,
                        hasUnseenPollVotes: false, forumTopicData: nil, topForumTopicItems: [], hasFailed: false, isContact: false,
                        autoremoveTimeout: nil, storyStats: nil, displayAsTopicList: false, isPremiumRequiredToMessage: false, mediaDraftContentType: nil
                    ))
                }
            }
            return (result, isLoading)
        }
    }
}

func _internal_patchgramRecentChatsByLatestMessage(account: Account, types: Int32, includeArchive: Bool, count: Int = 50) -> Signal<[EngineChatList.Item], NoError> {
    guard types & 31 != 0 else {
        return .single([])
    }
    let includeTopics = types & 16 != 0
    // An empty pin list makes Postbox merge pinned chats by timestamp with ordinary chats.
    // Apply category/archive filters before taking a window, so quiet selected categories
    // are not crowded out by excluded chats.
    let predicate = ChatListFilterPredicate(includePeerIds: [], excludePeerIds: [account.peerId], pinnedPeerIds: [], messageCounterKind: nil, includeAdditionalPeerGroupIds: includeArchive ? [Namespaces.PeerGroup.archive] : [], include: { peer, _, _, _, _ in
        if includeTopics, let channel = peer as? TelegramChannel, channel.isForum {
            return true
        }
        return types & (1 << patchgramRecentChatType(peer)) != 0
    })
    let list = account.viewTracker.tailChatListView(groupId: .root, filterPredicate: predicate, count: count)
    |> map { view, _ in EngineChatList(view, accountPeerId: account.peerId) }
    |> distinctUntilChanged
    // Chats of a community shown as one chat are not in the chat list; they come from the community.
    // They join regardless of the window: the window bounds only what the chat list holds.
    return combineLatest(list, patchgramCollapsedCommunityChats(postbox: account.postbox, includeArchive: includeArchive))
    |> mapToSignal { list, communityChats -> Signal<[EngineChatList.Item], NoError> in
        let listPeerIds = Set(list.items.compactMap { $0.renderedPeer.peer?.id })
        let candidates = list.items + communityChats.filter { item in
            guard let peerId = item.renderedPeer.peer?.id else { return false }
            return !listPeerIds.contains(peerId)
        }
        let forums = includeTopics ? candidates.compactMap { item -> PeerId? in
            if let peer = item.renderedPeer.peer, case let .channel(channel) = peer, channel.isForum {
                return peer.id
            }
            return nil
        } : []
        let topics = patchgramRecentTopicItems(account: account, forums: forums)
        return topics |> mapToSignal { topics, topicsLoading -> Signal<[EngineChatList.Item], NoError> in
            var items = candidates.filter { item in
                guard let peer = item.renderedPeer.peer, !peer.isDeleted, !item.messages.isEmpty else { return false }
                return types & (1 << patchgramRecentChatType(peer._asPeer())) != 0
            }
            items.append(contentsOf: topics)
            items.sort { lhs, rhs in
                let lhsMessage = lhs.messages.max(by: { $0.timestamp < $1.timestamp })!
                let rhsMessage = rhs.messages.max(by: { $0.timestamp < $1.timestamp })!
                if lhsMessage.timestamp != rhsMessage.timestamp { return lhsMessage.timestamp > rhsMessage.timestamp }
                if lhsMessage.id != rhsMessage.id { return lhsMessage.id > rhsMessage.id }
                // A topic and its parent can share their newest message.
                if case .forum = lhs.id, case .chatList = rhs.id { return true }
                return false
            }
            // Draft timestamps can lift old messages above newer chats. Expand only when
            // the unseen window could still contain a newer candidate than our 25th item.
            let boundary = list.items.compactMap { item -> Int32? in
                if case let .chatList(index) = item.index { return index.messageIndex.timestamp }
                return nil
            }.min()
            let cutoff = items.count >= 25 ? items[24].messages.map(\.timestamp).max() : nil
            if list.hasEarlier, !list.isLoading, !topicsLoading, let boundary, cutoff == nil || boundary >= cutoff! {
                return _internal_patchgramRecentChatsByLatestMessage(account: account, types: types, includeArchive: includeArchive, count: count * 2)
            }
            return .single(Array(items.prefix(25)))
        }
    }
    |> distinctUntilChanged
}
