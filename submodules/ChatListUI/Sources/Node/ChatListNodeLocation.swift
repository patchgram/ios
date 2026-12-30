import Foundation
import Postbox
import TelegramCore
import SwiftSignalKit
import Display
import TelegramUIPreferences
import AccountContext

public enum ChatListNodeLocation: Equatable {
    case initial(count: Int, filter: ChatListFilter?)
    case navigation(index: EngineChatList.Item.Index, filter: ChatListFilter?)
    case scroll(index: EngineChatList.Item.Index, sourceIndex: EngineChatList.Item.Index, scrollPosition: ListViewScrollPosition, animated: Bool, filter: ChatListFilter?)
    
    public var filter: ChatListFilter? {
        switch self {
        case let .initial(_, filter):
            return filter
        case let .navigation(_, filter):
            return filter
        case let .scroll(_, _, _, _, filter):
            return filter
        }
    }
}

public struct ChatListNodeViewUpdate {
    public let list: EngineChatList
    public let type: ViewUpdateType
    public let scrollPosition: ChatListNodeViewScrollPosition?
    /// The window still holds a hole: chats past its items are not loaded yet. `list.isLoading` does not say so for a
    /// window at the top of the list once it has any chat above its highest hole, and `list.hasEarlier` is set only
    /// for a full window, so a window cut short by a hole otherwise reads as the whole list. A list that filters its
    /// chats (a peer picker) must not report "nothing matches" from such a window.
    public let hasHole: Bool
    
    public init(list: EngineChatList, type: ViewUpdateType, scrollPosition: ChatListNodeViewScrollPosition?, hasHole: Bool = false) {
        self.list = list
        self.type = type
        self.scrollPosition = scrollPosition
        self.hasHole = hasHole
    }
}

private func chatListViewHasHole(_ view: ChatListView) -> Bool {
    return view.entries.contains(where: { entry in
        if case .HoleEntry = entry {
            return true
        } else {
            return false
        }
    })
}

/// A picker's list with the groups and channels it does not hold: those past its window or its highest hole, archived
/// ones, and those the server left out of the chat list. The picker's filter then decides which of them show.
func chatListNodeViewUpdateAddingMemberChats(_ update: ChatListNodeViewUpdate, chats: [PatchgramMemberChat], type: ViewUpdateType, scrollPosition: ChatListNodeViewScrollPosition?) -> ChatListNodeViewUpdate {
    let listedPeerIds = Set(update.list.items.map(\.renderedPeer.peerId))
    let addedItems = chats.filter { chat in
        return !listedPeerIds.contains(chat.peer.id)
    }.map { chat -> EngineChatList.Item in
        return EngineChatList.Item(
            id: .chatList(chat.peer.id),
            index: .chatList(chat.index),
            messages: [],
            readCounters: nil,
            isMuted: false,
            draft: nil,
            threadData: nil,
            renderedPeer: EngineRenderedPeer(peer: chat.peer),
            presence: nil,
            hasUnseenMentions: false,
            hasUnseenReactions: false,
            hasUnseenPollVotes: false,
            forumTopicData: nil,
            topForumTopicItems: [],
            hasFailed: false,
            isContact: false,
            autoremoveTimeout: nil,
            storyStats: nil,
            displayAsTopicList: false,
            isPremiumRequiredToMessage: false,
            mediaDraftContentType: nil
        )
    }
    if addedItems.isEmpty {
        return ChatListNodeViewUpdate(list: update.list, type: type, scrollPosition: scrollPosition, hasHole: update.hasHole)
    }
    let list = EngineChatList(
        items: (update.list.items + addedItems).sorted(by: { $0.index < $1.index }),
        groupItems: update.list.groupItems,
        additionalItems: update.list.additionalItems,
        hasEarlier: update.list.hasEarlier,
        hasLater: update.list.hasLater,
        // A list still loading holds a hole, and `hasHole` keeps the picker loading while none of these chats matches.
        isLoading: false
    )
    return ChatListNodeViewUpdate(list: list, type: type, scrollPosition: scrollPosition, hasHole: update.hasHole)
}

private func communityPeerId(item: EngineChatList.Item) -> EnginePeer.Id? {
    guard case let .chatList(peerId) = item.id else {
        return nil
    }
    if let peer = item.renderedPeer.peer, case let .community(community) = peer, community.collapsedInDialogs == true {
        return peerId
    } else {
        return nil
    }
}

private func filteredCommunityChatListItems(_ items: [EngineChatList.Item]) -> [EngineChatList.Item] {
    return items.filter { item in
        if let peer = item.renderedPeer.peer, case let .community(community) = peer {
            return community.collapsedInDialogs == true
        } else {
            return true
        }
    }
}

// Resolve preview visibility before building rows. A retained deletion that is hidden by the
// setting needs the previous visible message, just like a message from a blocked author.
// Keep the original list index: changing it here would invalidate the view's pagination anchors.
func chatListNodeViewUpdateHidingUnavailableMessages(account: Account, update: ChatListNodeViewUpdate) -> Signal<ChatListNodeViewUpdate, NoError> {
    return Signal { subscriber in
        var hasEmittedUpdate = false
        return (combineLatest(queue: .mainQueue(), PatchgramRuntime.blockedPeersUpdatedSignal, PatchgramRuntime.saveDeletedMessagesSignal)
        |> mapToSignal { _, showDeletedMessages -> Signal<ChatListNodeViewUpdate, NoError> in
            return chatListNodeViewUpdateWithUnavailableMessagesHidden(account: account, update: update, type: update.type, scrollPosition: update.scrollPosition, showDeletedMessages: showDeletedMessages)
            |> deliverOnMainQueue
            |> map { result -> ChatListNodeViewUpdate in
                // A cancelled search has not consumed the initial navigation. Inputs and this
                // emission run on the same queue, including premium updates from another queue.
                let type: ViewUpdateType = hasEmittedUpdate ? .Generic : update.type
                let scrollPosition: ChatListNodeViewScrollPosition? = hasEmittedUpdate ? nil : update.scrollPosition
                hasEmittedUpdate = true
                return ChatListNodeViewUpdate(list: result.list, type: type, scrollPosition: scrollPosition, hasHole: update.hasHole)
            }
        }).start(next: subscriber.putNext, completed: subscriber.putCompletion)
    }
}

private func chatListNodeViewUpdateWithUnavailableMessagesHidden(account: Account, update: ChatListNodeViewUpdate, type: ViewUpdateType, scrollPosition: ChatListNodeViewScrollPosition?, showDeletedMessages: Bool) -> Signal<ChatListNodeViewUpdate, NoError> {
    let update = ChatListNodeViewUpdate(list: update.list, type: type, scrollPosition: scrollPosition, hasHole: update.hasHole)
    let signaledSaveDeletedMessages = showDeletedMessages
    let showDeletedMessages = PatchgramRuntime.saveDeletedMessages
    let hideBlockedMessages = PatchgramRuntime.hideBlockedMessages
    for item in update.list.items {
        patchgramRecordChatListPreview(stage: .engine, accountPeerId: account.peerId, item: item, outputCount: item.messages.count, producerSnapshot: showDeletedMessages, signaledSnapshot: signaledSaveDeletedMessages)
    }
    if !hideBlockedMessages && showDeletedMessages {
        return .single(withItems(update.list.items))
    }

    func isVisible(_ message: EngineMessage) -> Bool {
        if !showDeletedMessages && message.attributes.contains(where: { $0 is PatchgramDeletedMessageAttribute }) {
            return false
        }
        if hideBlockedMessages, let author = message.author, PatchgramRuntime.patchgramIsPeerBlocked(author.id.toInt64()) {
            return false
        }
        return true
    }

    func withItems(_ items: [EngineChatList.Item]) -> ChatListNodeViewUpdate {
        for (index, item) in items.enumerated() {
            patchgramRecordChatListPreview(stage: .producer, accountPeerId: account.peerId, item: update.list.items[index], outputCount: item.messages.count, producerSnapshot: showDeletedMessages, signaledSnapshot: signaledSaveDeletedMessages)
        }
        let list = EngineChatList(
            items: items,
            groupItems: update.list.groupItems,
            additionalItems: update.list.additionalItems,
            hasEarlier: update.list.hasEarlier,
            hasLater: update.list.hasLater,
            isLoading: update.list.isLoading
        )
        return ChatListNodeViewUpdate(list: list, type: update.type, scrollPosition: update.scrollPosition, hasHole: update.hasHole)
    }

    var items = update.list.items
    var fallbackIndices: [Int] = []
    for (index, item) in items.enumerated() {
        let visibleMessages = item.messages.filter(isVisible)
        if visibleMessages.count != item.messages.count {
            items[index] = item.withUpdatedMessages(visibleMessages)
            if visibleMessages.isEmpty {
                fallbackIndices.append(index)
            }
        }
    }
    // Ordinary updates and partially visible albums need no history transaction.
    if fallbackIndices.isEmpty {
        return .single(withItems(items))
    }

    return Signal { subscriber in
        let cancelled = Atomic<Bool>(value: false)
        let currentPage = MetaDisposable()
        let queue = Queue.mainQueue()
        let namespaces = [Namespaces.Message.Cloud, Namespaces.Message.Local, Namespaces.Message.SecretIncoming]
        // This state is confined to the main queue. Each page replaces the preceding subscription
        // and schedules its successor, so long histories do not build a recursive Signal chain.
        var position = 0
        var namespacePosition = 0
        var cursor: MessageIndex?
        var bestMessage: EngineMessage?
        var updatedItems = items

        func finishItem(_ messages: [EngineMessage]) {
            let index = fallbackIndices[position]
            updatedItems[index] = updatedItems[index].withUpdatedMessages(messages)
            position += 1
            namespacePosition = 0
            cursor = nil
            bestMessage = nil
            queue.justDispatch(step)
        }

        func step() {
            if cancelled.with({ $0 }) {
                return
            }
            guard position < fallbackIndices.count else {
                subscriber.putNext(withItems(updatedItems))
                subscriber.putCompletion()
                return
            }
            let index = fallbackIndices[position]
            guard let sourceMessage = update.list.items[index].messages.last else {
                finishItem([])
                return
            }
            let pageDisposable = MetaDisposable()
            currentPage.set(pageDisposable)
            if namespacePosition == namespaces.count {
                guard let replacement = bestMessage else {
                    finishItem([])
                    return
                }
                // Compare regular namespaces first; only the winning album needs to be rendered.
                pageDisposable.set(account.postbox.transaction { transaction -> [EngineMessage] in
                    guard !cancelled.with({ $0 }) else { return [] }
                    return (transaction.getMessageGroup(replacement.id)?.map(EngineMessage.init) ?? [replacement]).filter(isVisible)
                }.start(next: { messages in
                    queue.justDispatch {
                        guard !cancelled.with({ $0 }) else { return }
                        finishItem(messages)
                    }
                }))
                return
            }
            let namespace = namespaces[namespacePosition]
            let pageCursor = cursor
            let pageSize = 100
            pageDisposable.set(account.postbox.transaction { transaction -> (message: EngineMessage?, nextCursor: MessageIndex?) in
                // Postbox may execute queued transactions after disposal; skip their reads too.
                guard !cancelled.with({ $0 }) else { return (nil, nil) }
                var replacement: EngineMessage?
                var scannedCount = 0
                var lastIndex: MessageIndex?
                transaction.scanTopMessages(peerId: sourceMessage.id.peerId, namespace: namespace, fromIndex: pageCursor, limit: pageSize, { message in
                    guard !cancelled.with({ $0 }) else { return false }
                    scannedCount += 1
                    lastIndex = message.index
                    let candidate = EngineMessage(message)
                    if !isVisible(candidate) {
                        return true
                    }
                    replacement = candidate
                    return false
                })
                return (replacement, replacement == nil && scannedCount == pageSize ? lastIndex : nil)
            }.start(next: { message, nextCursor in
                queue.justDispatch {
                    guard !cancelled.with({ $0 }) else { return }
                    if let nextCursor = nextCursor {
                        cursor = nextCursor
                    } else {
                        if let message = message, bestMessage == nil || bestMessage!.index < message.index {
                            bestMessage = message
                        }
                        namespacePosition += 1
                        cursor = nil
                    }
                    step()
                }
            }))
        }

        queue.justDispatch(step)
        return ActionDisposable {
            let _ = cancelled.swap(true)
            currentPage.dispose()
        }
    }
}

private func chatListNodeViewUpdateWithCommunitySummaries(account: Account, update: ChatListNodeViewUpdate) -> Signal<ChatListNodeViewUpdate, NoError> {
    let baseItems = filteredCommunityChatListItems(update.list.items)
    let baseList = EngineChatList(
        items: baseItems,
        groupItems: update.list.groupItems,
        additionalItems: update.list.additionalItems,
        hasEarlier: update.list.hasEarlier,
        hasLater: update.list.hasLater,
        isLoading: update.list.isLoading
    )
    let baseUpdate = ChatListNodeViewUpdate(list: baseList, type: update.type, scrollPosition: update.scrollPosition, hasHole: update.hasHole)

    let communityIds = baseItems.compactMap { item in
        return communityPeerId(item: item)
    }
    if communityIds.isEmpty {
        return .single(baseUpdate)
    }

    var isFirstSummary = true
    return communityChatListItemSummaries(postbox: account.postbox, communityIds: communityIds)
    |> map { summaries -> ChatListNodeViewUpdate in
        let updatedType: ViewUpdateType
        let updatedScrollPosition: ChatListNodeViewScrollPosition?
        if isFirstSummary {
            updatedType = update.type
            updatedScrollPosition = update.scrollPosition
            isFirstSummary = false
        } else {
            updatedType = .Generic
            updatedScrollPosition = nil
        }

        let items = baseItems.map { item -> EngineChatList.Item in
            guard let communityId = communityPeerId(item: item), let summary = summaries[communityId], summary.hasLinkedPeers else {
                return item
            }
            let messages = summary.topMessage.map { [$0] } ?? item.messages
            return item.withUpdatedCommunitySummary(messages: messages, readCounters: summary.readCounters ?? item.readCounters)
        }

        let list = EngineChatList(
            items: items,
            groupItems: baseList.groupItems,
            additionalItems: baseList.additionalItems,
            hasEarlier: baseList.hasEarlier,
            hasLater: baseList.hasLater,
            isLoading: baseList.isLoading
        )
        return ChatListNodeViewUpdate(list: list, type: updatedType, scrollPosition: updatedScrollPosition, hasHole: update.hasHole)
    }
}

public func chatListFilterPredicate(filter: ChatListFilterData, accountPeerId: EnginePeer.Id) -> ChatListFilterPredicate {
    var includePeers = Set(filter.includePeers.peers)
    var excludePeers = Set(filter.excludePeers)
    
    if !filter.includePeers.pinnedPeers.isEmpty {
        includePeers.subtract(filter.includePeers.pinnedPeers)
        excludePeers.subtract(filter.includePeers.pinnedPeers)
    }
    
    var includeAdditionalPeerGroupIds: [PeerGroupId] = []
    if !filter.excludeArchived {
        includeAdditionalPeerGroupIds.append(Namespaces.PeerGroup.archive)
    }
    
    // A chat with an unread mention counts as unread, and a muted one as unmuted (the counter index's mention key).
    var messageCounterKind: MessageCounterKind?
    if filter.excludeRead || filter.excludeMuted {
        messageCounterKind = .mention
    }
    return ChatListFilterPredicate(includePeerIds: includePeers, excludePeerIds: excludePeers, pinnedPeerIds: filter.includePeers.pinnedPeers, messageCounterKind: messageCounterKind, includeAdditionalPeerGroupIds: includeAdditionalPeerGroupIds, include: { peer, isMuted, isUnread, isContact, messageTagSummaryResult in
        // Saved Messages is a contact in a folder's chat types, as in TDLib (`DialogFilter::need_dialog`), whether or
        // not the contact list holds the account itself: it enters and leaves that list with each user object the
        // server sends for the account (`updateContacts`), so going by it made the folder's list change with it.
        let isContact = isContact || peer.id == accountPeerId
        if filter.excludeRead {
            var effectiveUnread = isUnread
            if let messageTagSummaryResult = messageTagSummaryResult, messageTagSummaryResult {
                effectiveUnread = true
            }
            if !effectiveUnread {
                return false
            }
        }
        if filter.excludeMuted {
            if isMuted {
                if let messageTagSummaryResult = messageTagSummaryResult, messageTagSummaryResult {
                } else {
                    return false
                }
            }
        }
        if !filter.categories.contains(.contacts) && isContact {
            if let user = peer as? TelegramUser {
                if user.botInfo == nil && !user.flags.contains(.isSupport) {
                    return false
                }
            } else if let _ = peer as? TelegramSecretChat {
                return false
            }
        }
        if !filter.categories.contains(.nonContacts) && !isContact {
            if let user = peer as? TelegramUser {
                if user.botInfo == nil {
                    return false
                }
            } else if let _ = peer as? TelegramSecretChat {
                return false
            }
        }
        if !filter.categories.contains(.bots) {
            if let user = peer as? TelegramUser {
                if user.botInfo != nil || user.flags.contains(.isSupport) {
                    return false
                }
            }
        }
        if !filter.categories.contains(.groups) {
            if let _ = peer as? TelegramGroup {
                return false
            } else if let channel = peer as? TelegramChannel {
                if case .group = channel.info {
                    return false
                }
            } else if let _ = peer as? TelegramCommunity {
                return false
            }
        }
        if !filter.categories.contains(.channels) {
            if let channel = peer as? TelegramChannel {
                if case .broadcast = channel.info {
                    return false
                }
            }
        }
        return true
    })
}

/// The chat list's temporary "Show Unread" mode: the chats of `base` (every chat of the group when nil) that have
/// something unread, a mention included. A folder's own `excludeRead` cannot express it: a folder's included and pinned
/// chats bypass its rules (`ChatListFilterPredicate.includes`), so the mode moves them into the `include` closure,
/// where the unread rule applies to them too. Pinned chats lose their pinned place while the mode is on.
func chatListUnreadOnlyFilterPredicate(base: ChatListFilterPredicate?) -> ChatListFilterPredicate {
    return ChatListFilterPredicate(includePeerIds: Set(), excludePeerIds: base?.excludePeerIds ?? Set(), pinnedPeerIds: [], messageCounterKind: .mention, includeAdditionalPeerGroupIds: base?.includeAdditionalPeerGroupIds ?? [], include: { peer, isMuted, isUnread, isContact, messageTagSummaryResult in
        if !isUnread && messageTagSummaryResult != true {
            return false
        }
        guard let base else {
            return true
        }
        let includePeerId: PeerId
        if let associatedPeerId = peer.associatedPeerId, peer.associatedPeerOverridesIdentity {
            includePeerId = associatedPeerId
        } else {
            includePeerId = peer.id
        }
        if base.pinnedPeerIds.contains(peer.id) || base.includePeerIds.contains(includePeerId) {
            return true
        }
        return base.include(peer, isMuted, isUnread, isContact, messageTagSummaryResult)
    })
}

/// Every chat of the group and of the archive, for a list without a folder that shows both (a bot's peer request). As in
/// a folder, a chat pinned in either lies among the others by its date.
private func chatListWithArchiveFilterPredicate() -> ChatListFilterPredicate {
    return ChatListFilterPredicate(includePeerIds: [], excludePeerIds: [], pinnedPeerIds: [], messageCounterKind: nil, includeAdditionalPeerGroupIds: [Namespaces.PeerGroup.archive], include: { _, _, _, _, _ in
        return true
    })
}

/// `includeArchive` adds the archive's chats to the main list's; a folder decides that by its own rules.
public func chatListViewForLocation(chatListLocation: ChatListControllerLocation, location: ChatListNodeLocation, account: Account, shouldLoadCanMessagePeer: Bool, unreadOnly: Bool = false, includeArchive: Bool = false, navigationCount: Int = 80) -> Signal<ChatListNodeViewUpdate, NoError> {
    let accountPeerId = account.peerId

    switch chatListLocation {
    case let .chatList(groupId):
        var filterPredicate: ChatListFilterPredicate?
        if let filter = location.filter, case let .filter(_, _, _, data) = filter {
            filterPredicate = chatListFilterPredicate(filter: data, accountPeerId: account.peerId)
        } else if includeArchive, case .root = groupId {
            filterPredicate = chatListWithArchiveFilterPredicate()
        } else {
            filterPredicate = nil
        }
        if unreadOnly {
            filterPredicate = chatListUnreadOnlyFilterPredicate(base: filterPredicate)
        }
        
        switch location {
        case let .initial(count, _):
            let signal: Signal<(ChatListView, ViewUpdateType), NoError>
            signal = account.viewTracker.tailChatListView(groupId: groupId._asGroup(), filterPredicate: filterPredicate, count: count, shouldLoadCanMessagePeer: shouldLoadCanMessagePeer)
            return signal
            |> map { view, updateType -> ChatListNodeViewUpdate in
                return ChatListNodeViewUpdate(list: EngineChatList(view, accountPeerId: accountPeerId), type: updateType, scrollPosition: nil, hasHole: chatListViewHasHole(view))
            }
            |> mapToSignal { update -> Signal<ChatListNodeViewUpdate, NoError> in
                return chatListNodeViewUpdateWithCommunitySummaries(account: account, update: update)
                |> mapToSignal { update -> Signal<ChatListNodeViewUpdate, NoError> in
                    return chatListNodeViewUpdateHidingUnavailableMessages(account: account, update: update)
                }
            }
        case let .navigation(index, _):
            guard case let .chatList(index) = index else {
                return .never()
            }
            var first = true
            return account.viewTracker.aroundChatListView(groupId: groupId._asGroup(), filterPredicate: filterPredicate, index: index, count: navigationCount, shouldLoadCanMessagePeer: shouldLoadCanMessagePeer)
            |> map { view, updateType -> ChatListNodeViewUpdate in
                let genericType: ViewUpdateType
                if first {
                    first = false
                    genericType = ViewUpdateType.UpdateVisible
                } else {
                    genericType = updateType
                }
                return ChatListNodeViewUpdate(list: EngineChatList(view, accountPeerId: accountPeerId), type: genericType, scrollPosition: nil, hasHole: chatListViewHasHole(view))
            }
            |> mapToSignal { update -> Signal<ChatListNodeViewUpdate, NoError> in
                return chatListNodeViewUpdateWithCommunitySummaries(account: account, update: update)
                |> mapToSignal { update -> Signal<ChatListNodeViewUpdate, NoError> in
                    return chatListNodeViewUpdateHidingUnavailableMessages(account: account, update: update)
                }
            }
        case let .scroll(index, sourceIndex, scrollPosition, animated, _):
            guard case let .chatList(index) = index else {
                return .never()
            }
            
            let directionHint: ListViewScrollToItemDirectionHint = sourceIndex > .chatList(index) ? .Down : .Up
            let chatScrollPosition: ChatListNodeViewScrollPosition = .index(index: index, position: scrollPosition, directionHint: directionHint, animated: animated)
            var first = true
            return account.viewTracker.aroundChatListView(groupId: groupId._asGroup(), filterPredicate: filterPredicate, index: index, count: navigationCount, shouldLoadCanMessagePeer: shouldLoadCanMessagePeer)
            |> map { view, updateType -> ChatListNodeViewUpdate in
                let genericType: ViewUpdateType
                let scrollPosition: ChatListNodeViewScrollPosition? = first ? chatScrollPosition : nil
                if first {
                    first = false
                    genericType = ViewUpdateType.UpdateVisible
                } else {
                    genericType = updateType
                }
                return ChatListNodeViewUpdate(list: EngineChatList(view, accountPeerId: accountPeerId), type: genericType, scrollPosition: scrollPosition, hasHole: chatListViewHasHole(view))
            }
            |> mapToSignal { update -> Signal<ChatListNodeViewUpdate, NoError> in
                return chatListNodeViewUpdateWithCommunitySummaries(account: account, update: update)
                |> mapToSignal { update -> Signal<ChatListNodeViewUpdate, NoError> in
                    return chatListNodeViewUpdateHidingUnavailableMessages(account: account, update: update)
                }
            }
        }
    case let .forum(peerId):
        let viewKey: PostboxViewKey = .messageHistoryThreadIndex(
            id: peerId,
            summaryComponents: ChatListEntrySummaryComponents(counterKinds: [.mention, .reaction, .pollVote])
        )
        
        let readStateKey: PostboxViewKey = .combinedReadState(peerId: peerId, handleThreads: false)
        
        var isFirst = false
        return TelegramEngine(account: account).peers.clearClosedForumTopicDrafts(peerId: peerId)
        |> mapToSignal { _ in account.postbox.combinedView(keys: [viewKey, readStateKey]) }
        |> map { views -> ChatListNodeViewUpdate in
            guard let view = views.views[viewKey] as? MessageHistoryThreadIndexView else {
                preconditionFailure()
            }
            guard let readStateView = views.views[readStateKey] as? CombinedReadStateView else {
                preconditionFailure()
            }
            
            var maxReadId: Int32 = 0
            if let state = readStateView.state?.states.first(where: { $0.0 == Namespaces.Message.Cloud }) {
                if case let .idBased(maxIncomingReadId, _, _, _, _) = state.1 {
                    maxReadId = maxIncomingReadId
                }
            }
            
            var items: [EngineChatList.Item] = []
            for item in view.items {
                guard let peer = view.peer else {
                    continue
                }
                guard let data = item.info.get(MessageHistoryThreadData.self) else {
                    continue
                }
                
                let defaultPeerNotificationSettings: TelegramPeerNotificationSettings = (view.peerNotificationSettings as? TelegramPeerNotificationSettings) ?? .defaultSettings
                
                var hasUnseenMentions = false
                
                var isMuted = false
                switch data.notificationSettings.muteState {
                case .muted:
                    isMuted = true
                case .unmuted:
                    isMuted = false
                case .default:
                    if case .default = data.notificationSettings.muteState {
                        if case .muted = defaultPeerNotificationSettings.muteState {
                            isMuted = true
                        }
                    }
                }
                
                // The topic's counter keys (a local read has already left them).
                hasUnseenMentions = (item.messageCounters[.mention]?.count ?? 0) > 0
                let hasUnseenReactions = (item.messageCounters[.reaction]?.count ?? 0) > 0
                let hasUnseenPollVotes = (item.messageCounters[.pollVote]?.count ?? 0) > 0
                
                let pinnedIndex: EngineChatList.Item.PinnedIndex
                if let index = item.pinnedIndex {
                    pinnedIndex = .index(index)
                } else {
                    pinnedIndex = .none
                }
                
                var topicMaxIncomingReadId = data.maxIncomingReadId
                if data.maxIncomingReadId == 0 && maxReadId != 0 && Int64(maxReadId) <= item.id {
                    topicMaxIncomingReadId = max(topicMaxIncomingReadId, maxReadId)
                }
                
                let readCounters = EnginePeerReadCounters(state: CombinedPeerReadState(states: [(Namespaces.Message.Cloud, .idBased(maxIncomingReadId: topicMaxIncomingReadId, maxOutgoingReadId: data.maxOutgoingReadId, maxKnownId: 1, count: data.incomingUnreadCount, markedUnread: false))]), isMuted: false)
                
                var draft: EngineChatList.Draft?
                if let embeddedState = item.embeddedInterfaceState, let _ = embeddedState.overrideChatTimestamp {
                    if let opaqueState = _internal_decodeStoredChatInterfaceState(state: embeddedState) {
                        if let text = opaqueState.synchronizeableInputState?.text {
                            draft = EngineChatList.Draft(text: text, entities: opaqueState.synchronizeableInputState?.entities ?? [])
                        }
                    }
                }
                
                items.append(EngineChatList.Item(
                    id: .forum(item.id),
                    index: .forum(pinnedIndex: pinnedIndex, timestamp: item.index.timestamp, threadId: item.id, namespace: item.index.id.namespace, id: item.index.id.id),
                    messages: item.topMessage.flatMap { [EngineMessage($0)] } ?? [],
                    readCounters: readCounters,
                    isMuted: isMuted,
                    draft: draft,
                    threadData: data,
                    renderedPeer: EngineRenderedPeer(peer: EnginePeer(peer)),
                    presence: nil,
                    hasUnseenMentions: hasUnseenMentions,
                    hasUnseenReactions: hasUnseenReactions,
                    hasUnseenPollVotes: hasUnseenPollVotes,
                    forumTopicData: nil,
                    topForumTopicItems: [],
                    hasFailed: false,
                    isContact: false,
                    autoremoveTimeout: nil,
                    storyStats: nil,
                    displayAsTopicList: false,
                    isPremiumRequiredToMessage: false,
                    mediaDraftContentType: nil
                ))
            }
            
            let list = EngineChatList(
                items: items.reversed(),
                groupItems: [],
                additionalItems: [],
                hasEarlier: false,
                hasLater: false,
                isLoading: view.isLoading
            )
            
            let type: ViewUpdateType
            if isFirst {
                type = .Initial
            } else {
                type = .Generic
            }
            isFirst = false
            return ChatListNodeViewUpdate(list: list, type: type, scrollPosition: nil)
        }
    case let .savedMessagesChats(peerId):
        let viewKey: PostboxViewKey = .savedMessagesIndex(peerId: peerId)
        let interfaceStateKey: PostboxViewKey = .chatInterfaceState(peerId: peerId)
        
        var isFirst = true
        return account.postbox.combinedView(keys: [viewKey, interfaceStateKey])
        |> map { views -> ChatListNodeViewUpdate in
            guard let view = views.views[viewKey] as? MessageHistorySavedMessagesIndexView else {
                preconditionFailure()
            }
            
            var draft: EngineChatList.Draft?
            if let interfaceStateView = views.views[interfaceStateKey] as? ChatInterfaceStateView {
                if let embeddedState = interfaceStateView.value, let _ = embeddedState.overrideChatTimestamp {
                    if let opaqueState = _internal_decodeStoredChatInterfaceState(state: embeddedState) {
                        if let text = opaqueState.synchronizeableInputState?.text {
                            draft = EngineChatList.Draft(text: text, entities: opaqueState.synchronizeableInputState?.entities ?? [])
                        }
                    }
                }
            }
             
            var items: [EngineChatList.Item] = []
            for item in view.items {
                guard let sourcePeer = item.peer else {
                    continue
                }
                
                let sourceId = PeerId(item.id)
                
                var messages: [EngineMessage] = []
                if let topMessage = item.topMessage {
                    messages.append(EngineMessage(topMessage))
                }
                
                let mappedMessageIndex = MessageIndex(id: MessageId(peerId: sourceId, namespace: item.index.id.namespace, id: item.index.id.id), timestamp: item.index.timestamp)
                
                let readCounters = EnginePeerReadCounters(state: CombinedPeerReadState(states: [(Namespaces.Message.Cloud, .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 0, count: Int32(item.unreadCount), markedUnread: item.markedUnread))]), isMuted: false)
                
                var itemDraft: EngineChatList.Draft?
                if let embeddedState = item.embeddedInterfaceState, let _ = embeddedState.overrideChatTimestamp {
                    if let opaqueState = _internal_decodeStoredChatInterfaceState(state: embeddedState) {
                        if let text = opaqueState.synchronizeableInputState?.text {
                            itemDraft = EngineChatList.Draft(text: text, entities: opaqueState.synchronizeableInputState?.entities ?? [])
                        }
                    }
                }
                
                items.append(EngineChatList.Item(
                    id: .chatList(sourceId),
                    index: .chatList(ChatListIndex(pinningIndex: item.pinnedIndex.flatMap(UInt16.init), messageIndex: mappedMessageIndex)),
                    messages: messages,
                    readCounters: readCounters,
                    isMuted: false,
                    draft: sourceId == accountPeerId ? draft : itemDraft,
                    threadData: nil,
                    renderedPeer: EngineRenderedPeer(peer: EnginePeer(sourcePeer)),
                    presence: nil,
                    hasUnseenMentions: false,
                    hasUnseenReactions: false,
                    hasUnseenPollVotes: false,
                    forumTopicData: nil,
                    topForumTopicItems: [],
                    hasFailed: false,
                    isContact: false,
                    autoremoveTimeout: nil,
                    storyStats: nil,
                    displayAsTopicList: false,
                    isPremiumRequiredToMessage: false,
                    mediaDraftContentType: nil
                ))
            }
            
            let list = EngineChatList(
                items: items.reversed(),
                groupItems: [],
                additionalItems: [],
                hasEarlier: false,
                hasLater: false,
                isLoading: view.isLoading
            )
            
            let type: ViewUpdateType
            if isFirst {
                type = .Initial
            } else {
                type = .Generic
            }
            isFirst = false
            return ChatListNodeViewUpdate(list: list, type: type, scrollPosition: nil)
        }
    }
}

/// Marks every chat of `groupId` (and of the groups the folder also includes) read, within `filter` when given: the
/// selection toolbar's Read All and a folder's Read All, on both chat list screens.
public func chatListMarkAllChatsRead(context: AccountContext, groupId: EngineChatList.Group, filter: ChatListFilter?) -> Signal<Never, NoError> {
    let filterPredicate: ChatListFilterPredicate?
    if let filter, case let .filter(_, _, _, data) = filter {
        filterPredicate = chatListFilterPredicate(filter: data, accountPeerId: context.account.peerId)
    } else {
        filterPredicate = nil
    }
    var markItems: [(groupId: EngineChatList.Group, filterPredicate: ChatListFilterPredicate?)] = []
    markItems.append((groupId, filterPredicate))
    if let filterPredicate = filterPredicate {
        for additionalGroupId in filterPredicate.includeAdditionalPeerGroupIds {
            markItems.append((EngineChatList.Group(additionalGroupId), filterPredicate))
        }
    }
    return context.engine.messages.markAllChatsAsReadInteractively(items: markItems)
}

/// Whether every chat of a folder is muted, and the chats (`ChatListControllerImpl.tabContextGesture`'s Mute All /
/// Unmute All); nil for a folder that is gone.
public func chatListFolderPeersMuteState(context: AccountContext, filterId: Int32?) -> Signal<(areMuted: Bool, peerIds: [EnginePeer.Id])?, NoError> {
    return context.engine.peers.currentChatListFilters()
    |> take(1)
    |> mapToSignal { filters -> Signal<(areMuted: Bool, peerIds: [EnginePeer.Id])?, NoError> in
        guard let filter = filters.first(where: { $0.id == filterId }) else {
            return .single(nil)
        }
        guard case let .filter(_, _, _, data) = filter else {
            return .single(nil)
        }

        let filterPredicate: ChatListFilterPredicate = chatListFilterPredicate(filter: data, accountPeerId: context.account.peerId)
        return context.engine.peers.getChatListPeers(filterPredicate: filterPredicate)
        |> mapToSignal { peers -> Signal<(areMuted: Bool, peerIds: [EnginePeer.Id])?, NoError> in
            let peerIds = peers.map(\.id)
            return context.engine.data.get(
                EngineDataMap(peerIds.map(TelegramEngine.EngineData.Item.Peer.NotificationSettings.init(id:))),
                TelegramEngine.EngineData.Item.NotificationSettings.Global()
            )
            |> map { list, globalSettings -> (areMuted: Bool, peerIds: [EnginePeer.Id])? in
                for peer in peers {
                    switch list[peer.id]?.muteState {
                    case .unmuted:
                        return (false, peerIds)
                    case .default:
                        let globalValue: EngineGlobalNotificationSettings.CategorySettings
                        switch peer {
                        case .user, .secretChat:
                            globalValue = globalSettings.privateChats
                        case .legacyGroup:
                            globalValue = globalSettings.groupChats
                        case let .channel(channel):
                            if case .broadcast = channel.info {
                                globalValue = globalSettings.channels
                            } else {
                                globalValue = globalSettings.groupChats
                            }
                        case .community:
                            globalValue = globalSettings.channels
                        }
                        if globalValue.enabled {
                            return (false, peerIds)
                        }
                    default:
                        break
                    }
                }
                return (true, peerIds)
            }
        }
    }
}
