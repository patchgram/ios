import Foundation
import UIKit
import AccountContext
import AvatarNode
import PatchgramDesignCore
import ContextUI
import UndoUI
import PremiumUI
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import TelegramUIPreferences
import PatchgramPreferences

public struct PatchgramLinkedChat: Equatable {
    let link: PatchgramChatLink
    let sourceContext: AccountContext
    let sourcePeer: EnginePeer
    let item: EngineChatList.Item
    /// The list the row is shown in: `PatchgramChatLinksState.allChatsFilterId` or a folder id.
    var filterId: Int32 = PatchgramChatLinksState.allChatsFilterId
    /// Set while the chat is pinned in that list (see `patchgramPlaceLinkedChats`).
    var pinnedIndex: EngineChatList.Item.Index.ChatList?
    var editing: Bool = false

    public static func == (lhs: Self, rhs: Self) -> Bool {
        return lhs.link == rhs.link && lhs.sourceContext === rhs.sourceContext
            && lhs.sourcePeer == rhs.sourcePeer && lhs.item == rhs.item
            && lhs.filterId == rhs.filterId && lhs.pinnedIndex == rhs.pinnedIndex && lhs.editing == rhs.editing
    }

    var isPinned: Bool {
        return self.pinnedIndex != nil
    }

    var index: EngineChatList.Item.Index {
        if let pinnedIndex = self.pinnedIndex {
            return .chatList(pinnedIndex)
        }
        if case let .chatList(index) = item.index {
            return .chatList(.init(pinningIndex: nil, messageIndex: index.messageIndex))
        }
        return item.index
    }

    var title: String {
        let presentationData = self.sourceContext.sharedContext.currentPresentationData.with { $0 }
        return self.item.renderedPeer.chatMainPeer?.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder) ?? ""
    }
}

/// The destination account's linked chats, plus the stored state that places them (pins, folders).
struct PatchgramLinkedChatsSnapshot: Equatable {
    var chats: [PatchgramLinkedChat]
    var state: PatchgramChatLinksState

    static let empty = PatchgramLinkedChatsSnapshot(chats: [], state: PatchgramChatLinksState())
}

func patchgramLinkedChats(context: AccountContext) -> Signal<[PatchgramLinkedChat], NoError> {
    return patchgramLinkedChatsSnapshot(context: context)
    |> map { $0.chats }
    |> distinctUntilChanged
}

func patchgramLinkedChatsSnapshot(context: AccountContext) -> Signal<PatchgramLinkedChatsSnapshot, NoError> {
    let destinationId = context.account.id
    let updates = PatchgramChatLinksState.observeState(accountManager: context.sharedContext.accountManager)
    |> map { enabled, state -> (Bool, PatchgramChatLinksState, [PatchgramChatLink]) in
        return (enabled, state, state.links.filter { $0.destination == destinationId })
    }
    |> mapToSignal { enabled, state, destinationLinks -> Signal<PatchgramLinkedChatsSnapshot, NoError> in
        guard enabled, !destinationLinks.isEmpty else {
            return .single(PatchgramLinkedChatsSnapshot(chats: [], state: state))
        }
        return combineLatest(context.sharedContext.activeAccountContexts, context.sharedContext.activeAccountsWithInfo)
        |> mapToSignal { active, info -> Signal<PatchgramLinkedChatsSnapshot, NoError> in
            let accountIds = Set(active.accounts.map { $0.0 })
            let accountPeerIds = Set(active.accounts.map { $0.1.account.peerId })
            let links = destinationLinks.filter { $0.isAvailable(accountIds: accountIds, accountPeerIds: accountPeerIds) }
            let signals: [Signal<[PatchgramLinkedChat], NoError>] = active.accounts.compactMap { accountId, source, _ in
                let sourceLinks = links.filter { $0.source == accountId }
                guard !sourceLinks.isEmpty, let sourcePeer = info.accounts.first(where: { $0.account.id == accountId })?.peer else {
                    return nil
                }
                return source.engine.messages.patchgramLinkedChatItems(peerIds: Set(sourceLinks.map { $0.peerId }))
                |> mapToSignal { items -> Signal<ChatListNodeViewUpdate, NoError> in
                    let list = EngineChatList(items: items, groupItems: [], additionalItems: [], hasEarlier: false, hasLater: false, isLoading: false)
                    return chatListNodeViewUpdateHidingUnavailableMessages(account: source.account, update: ChatListNodeViewUpdate(list: list, type: .Generic, scrollPosition: nil))
                }
                |> map { update in
                    return update.list.items.compactMap { item in
                        guard let link = sourceLinks.first(where: { $0.peerId == item.renderedPeer.peerId }) else {
                            return nil
                        }
                        return PatchgramLinkedChat(link: link, sourceContext: source, sourcePeer: sourcePeer, item: item)
                    }
                }
            }
            guard !signals.isEmpty else {
                return .single(PatchgramLinkedChatsSnapshot(chats: [], state: state))
            }
            return combineLatest(signals)
            |> map { PatchgramLinkedChatsSnapshot(chats: $0.flatMap { $0 }, state: state) }
        }
    }
    // The account's own list can render while other account databases load.
    return Signal<PatchgramLinkedChatsSnapshot, NoError>.single(.empty)
    |> then(updates)
    |> distinctUntilChanged
}

/// The linked chats one list shows, each placed in it.
///
/// All Chats shows every linked chat; a folder shows the ones added to it on this device. A pinned
/// chat takes the pinning index of the destination's own pinned chat it is anchored to, and sorts
/// above it through a message index no real message reaches (`Int32.max` timestamps, counting down
/// in `pins` order), so several linked pins sharing an anchor keep their stored order. A pin whose
/// anchor is no longer pinned there goes below every pinned row of the list.
///
/// In edit mode only the pinned ones are shown, so they can be reordered among the native pins.
func patchgramPlaceLinkedChats(_ snapshot: PatchgramLinkedChatsSnapshot, destination: AccountRecordId, filter: ChatListFilter?, entries: [ChatListNodeEntry], hasLater: Bool, editing: Bool) -> [PatchgramLinkedChat] {
    let filterId = filter?.id ?? PatchgramChatLinksState.allChatsFilterId
    var chats = snapshot.chats
    if filterId != PatchgramChatLinksState.allChatsFilterId {
        let included = Set(snapshot.state.folderEntries(destination: destination, filterId: filterId))
        chats = chats.filter { included.contains($0.link) }
    }
    if chats.isEmpty {
        return []
    }

    var nativePinningIndices: [EnginePeer.Id: UInt16] = [:]
    var lowestPinningIndex: UInt16?
    for entry in entries {
        let pinningIndex: UInt16?
        switch entry {
        case let .PeerEntry(peerEntry):
            if case let .chatList(index) = peerEntry.index, let value = index.pinningIndex {
                pinningIndex = value
                if peerEntry.promoInfo == nil {
                    nativePinningIndices[index.messageIndex.id.peerId] = value
                }
            } else {
                pinningIndex = nil
            }
        case let .GroupReferenceEntry(groupEntry):
            if case let .chatList(index) = groupEntry.index {
                pinningIndex = index.pinningIndex
            } else {
                pinningIndex = nil
            }
        default:
            pinningIndex = nil
        }
        if let pinningIndex {
            lowestPinningIndex = max(lowestPinningIndex ?? 0, pinningIndex)
        }
    }
    let unanchoredPinningIndex: UInt16 = lowestPinningIndex.flatMap { $0 == UInt16.max ? $0 : $0 + 1 } ?? 0

    // The pinned section is only in the view while it is loaded from the top.
    let pins = hasLater ? [] : snapshot.state.pins(destination: destination, filterId: filterId)
    return chats.compactMap { chat -> PatchgramLinkedChat? in
        var chat = chat
        chat.filterId = filterId
        chat.editing = editing
        if let position = pins.firstIndex(where: { $0.link == chat.link }) {
            let pin = pins[position]
            let pinningIndex = pin.anchorPeerId.flatMap { nativePinningIndices[$0] } ?? unanchoredPinningIndex
            let messageIndex = EngineMessage.Index(id: EngineMessage.Id(peerId: chat.link.peerId, namespace: 0, id: 0), timestamp: Int32.max - 1 - Int32(clamping: position))
            chat.pinnedIndex = EngineChatList.Item.Index.ChatList(pinningIndex: pinningIndex, messageIndex: messageIndex)
        } else if editing {
            return nil
        }
        return chat
    }
}

/// Drops the pins and folder entries of folders this account has deleted (on any device). Only acts
/// on a synchronized folder list, so a list that has not loaded yet never reads as "no folders".
func patchgramChatLinksFolderCleanup(context: AccountContext) -> Signal<Never, NoError> {
    let destination = context.account.id
    let accountManager = context.sharedContext.accountManager
    return combineLatest(
        context.engine.peers.updatedChatListFiltersInfo(),
        PatchgramChatLinksState.observeState(accountManager: accountManager)
    )
    |> mapToSignal { filtersInfo, stored -> Signal<Never, NoError> in
        guard filtersInfo.synchronized else {
            return .complete()
        }
        let filterIds = Set(filtersInfo.filters.map(\.id))
        let state = stored.1
        let isStale: (PatchgramChatLink, Int32) -> Bool = { link, filterId in
            return link.destination == destination && filterId != PatchgramChatLinksState.allChatsFilterId && !filterIds.contains(filterId)
        }
        guard state.pins.contains(where: { isStale($0.link, $0.filterId) }) || state.folderEntries.contains(where: { isStale($0.link, $0.filterId) }) else {
            return .complete()
        }
        return PatchgramChatLinksState.updateState(accountManager: accountManager) { state in
            state.removeFolders(destination: destination, notIn: filterIds)
        }
        |> ignoreValues
    }
}

func patchgramPinLocation(filterId: Int32) -> TogglePeerChatPinnedLocation {
    if filterId == PatchgramChatLinksState.allChatsFilterId {
        return .group(.root)
    } else {
        return .filter(filterId)
    }
}

/// Pins or unpins a linked chat in the list it is shown in. Pinning counts against the same limit
/// as the account's own pins there (pinned chats in All Chats, chats per folder in a folder), with
/// the linked pins added in, and shows the same limit screen.
func patchgramSetLinkedChatPinned(context: AccountContext, chat: PatchgramLinkedChat, pinned: Bool, push: @escaping (ViewController) -> Void) {
    let accountManager = context.sharedContext.accountManager
    let link = chat.link
    let filterId = chat.filterId
    if !pinned {
        let _ = PatchgramChatLinksState.updateState(accountManager: accountManager) { state in
            state.setPinned(link, filterId: filterId, pinned: false, topPinnedPeerId: nil)
        }.startStandalone()
        return
    }
    let location = patchgramPinLocation(filterId: filterId)
    let _ = (combineLatest(
        context.engine.peers.getPinnedItemIds(location: location),
        context.engine.data.get(
            TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId),
            TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: false),
            TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: true)
        ),
        PatchgramChatLinksState.observeState(accountManager: accountManager) |> take(1)
    )
    |> deliverOnMainQueue).startStandalone(next: { pinnedItemIds, limitsData, stored in
        let (accountPeer, limits, premiumLimits) = limitsData
        let isPremium = accountPeer?.isPremium ?? false
        let isFolder = filterId != PatchgramChatLinksState.allChatsFilterId
        let limit = isFolder ? (isPremium ? premiumLimits.maxFolderChatsCount : limits.maxFolderChatsCount) : (isPremium ? premiumLimits.maxPinnedChatCount : limits.maxPinnedChatCount)
        let linkedPins = stored.1.pins(destination: context.account.id, filterId: filterId).filter { $0.link != link }
        let count = pinnedItemIds.count + linkedPins.count
        // Unlimited Pinned Chats lifts the limit for linked pins too: like a native pin past the
        // limit, a linked pin is kept on this device only.
        if !PatchgramRuntime.unlimitedPinnedChats && count >= Int(limit) {
            let subject: PremiumLimitScreen.Subject = isFolder ? .chatsPerFolder : .pins
            var replaceImpl: ((ViewController) -> Void)?
            let controller = PremiumLimitScreen(context: context, subject: subject, count: Int32(count), action: {
                if isPremium {
                    return true
                }
                replaceImpl?(PremiumIntroScreen(context: context, source: .pinnedChats))
                return true
            })
            replaceImpl = { [weak controller] c in
                controller?.replace(with: c)
            }
            push(controller)
            return
        }
        let topPinnedPeerId = pinnedItemIds.lazy.compactMap { itemId -> EnginePeer.Id? in
            if case let .peer(peerId) = itemId {
                return peerId
            }
            return nil
        }.first
        let _ = PatchgramChatLinksState.updateState(accountManager: accountManager) { state in
            state.setPinned(link, filterId: filterId, pinned: true, topPinnedPeerId: topPinnedPeerId)
        }.startStandalone()
    })
}

/// Applies a drag in edit mode to the native pins and the linked ones together. `entries` is the
/// list's sorted entries as the drag saw them (bottom first); the moved row ends up at `toIndex`
/// counted from the top. Native order goes to the server, linked order and anchors to this device.
func patchgramReorderPinnedEntries(context: AccountContext, entries: [ChatListNodeEntry], fromIndex: Int, toIndex: Int, filterId: Int32) -> Signal<Bool, NoError> {
    enum Row: Equatable {
        case native(EnginePeer.Id)
        case linked(PatchgramChatLink)
    }
    func pinnedRow(_ entry: ChatListNodeEntry) -> Row? {
        switch entry {
        case let .PeerEntry(peerEntry):
            if peerEntry.promoInfo == nil, case let .chatList(index) = peerEntry.index, index.pinningIndex != nil {
                return .native(index.messageIndex.id.peerId)
            }
        case let .LinkedChat(chat, _):
            if chat.isPinned {
                return .linked(chat.link)
            }
        default:
            break
        }
        return nil
    }

    var display = Array(entries.reversed())
    guard fromIndex >= 0, fromIndex < display.count, toIndex >= 0, toIndex < display.count, let moved = pinnedRow(display[fromIndex]) else {
        return .single(false)
    }
    let movedEntry = display.remove(at: fromIndex)
    display.insert(movedEntry, at: toIndex)
    let rows = display.compactMap(pinnedRow)

    var linkedOrder: [PatchgramChatLinkPin] = []
    for (i, row) in rows.enumerated() {
        guard case let .linked(link) = row else {
            continue
        }
        let anchor = rows[(i + 1)...].lazy.compactMap { row -> EnginePeer.Id? in
            if case let .native(peerId) = row {
                return peerId
            }
            return nil
        }.first
        linkedOrder.append(PatchgramChatLinkPin(link: link, filterId: filterId, anchorPeerId: anchor))
    }
    let destination = context.account.id
    let updateLinked = PatchgramChatLinksState.updateState(accountManager: context.sharedContext.accountManager) { state in
        state.reorderPins(destination: destination, filterId: filterId, ordered: linkedOrder)
    }

    guard case let .native(movedPeerId) = moved else {
        return updateLinked |> map { _ in true }
    }
    // The server list may hold pins this view does not show: keep them, move only the dragged one
    // to just below the native pin now above it.
    let movedPosition = rows.firstIndex(of: moved) ?? 0
    let previousNative = rows[..<movedPosition].reversed().lazy.compactMap { row -> EnginePeer.Id? in
        if case let .native(peerId) = row {
            return peerId
        }
        return nil
    }.first
    let location = patchgramPinLocation(filterId: filterId)
    let engine = context.engine
    return updateLinked
    |> mapToSignal { _ -> Signal<Bool, NoError> in
        return engine.peers.getPinnedItemIds(location: location)
        |> mapToSignal { itemIds -> Signal<Bool, NoError> in
            var itemIds = itemIds.filter { $0 != .peer(movedPeerId) }
            if let previousNative, let i = itemIds.firstIndex(of: .peer(previousNative)) {
                itemIds.insert(.peer(movedPeerId), at: i + 1)
            } else {
                itemIds.insert(.peer(movedPeerId), at: 0)
            }
            return engine.peers.reorderPinnedItemIds(location: location, itemIds: itemIds)
        }
    }
}

func patchgramChatLinkIcon(_ theme: PresentationTheme) -> UIImage? {
    return generateTintedImage(image: UIImage(bundleImageName: "PatchgramChatLink"), color: theme.contextMenu.primaryColor)
}

func patchgramAddChatLinkAction(context: AccountContext, peerId: EnginePeer.Id, accounts: [AccountWithInfo], back: @escaping () -> Signal<[ContextMenuItem], NoError>) -> ContextMenuItem? {
    let sourceId = context.account.id
    guard peerId != context.account.peerId, peerId.namespace != Namespaces.Peer.SecretChat,
          !accounts.contains(where: { $0.account.peerId == peerId }) else {
        return nil
    }
    let destinations = accounts.filter { $0.account.id != sourceId }
    guard !destinations.isEmpty else {
        return nil
    }
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let language = presentationData.strings.baseLanguageCode
    return .action(ContextMenuActionItem(text: patchgramLocalized("Add to Account", languageCode: language), icon: patchgramChatLinkIcon, action: { controller, _ in
        var items: [ContextMenuItem] = [
            .action(ContextMenuActionItem(text: presentationData.strings.ChatList_Context_Back, icon: { theme in
                generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Back"), color: theme.contextMenu.primaryColor)
            }, iconPosition: .left, action: { controller, _ in
                controller?.setItems(back() |> map { ContextController.Items(content: .list($0), context: context) }, minHeight: nil, animated: true)
            })),
            .separator
        ]
        let size = CGSize(width: 26.0, height: 26.0)
        for destination in destinations {
            let link = PatchgramChatLink(source: sourceId, destination: destination.account.id, peerId: peerId)
            items.append(.action(ContextMenuActionItem(
                text: destination.peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder),
                icon: { _ in nil },
                iconSource: ContextMenuActionItemIconSource(size: size, signal: peerAvatarCompleteImage(account: destination.account, peer: destination.peer, size: size)),
                iconPosition: .left,
                action: { _, finish in
                    let _ = (context.sharedContext.activeAccountContexts
                    |> take(1)
                    |> deliverOnMainQueue).startStandalone(next: { active in
                        let ids = Set(active.accounts.map { $0.0 })
                        let peers = Set(active.accounts.map { $0.1.account.peerId })
                        if link.isAvailable(accountIds: ids, accountPeerIds: peers) {
                            let _ = PatchgramChatLinksState.update(accountManager: context.sharedContext.accountManager) { links in
                                if !links.contains(link) {
                                    links.append(link)
                                }
                            }.startStandalone()
                        }
                        finish(.default)
                    })
                }
            )))
        }
        controller?.setItems(.single(ContextController.Items(content: .list(items), context: context)), minHeight: nil, animated: true)
    }))
}

private func patchgramFolderMenuIcon(_ data: ChatListFilterData) -> String {
    switch chatListFilterType(data) {
    case .generic:
        return "Chat/Context Menu/List"
    case .unmuted:
        return "Chat/Context Menu/Unmute"
    case .unread:
        return "Chat/Context Menu/MarkAsUnread"
    case .channels:
        return "Chat/Context Menu/Channels"
    case .groups:
        return "Chat/Context Menu/Groups"
    case .bots:
        return "Chat/Context Menu/Bots"
    case .contacts:
        return "Chat/Context Menu/User"
    case .nonContacts:
        return "Chat/Context Menu/UnknownUser"
    }
}

/// `context` is the destination account, the one whose list shows the row.
func patchgramLinkedChatMenu(context: AccountContext, linkedChat: PatchgramLinkedChat, chatListController: ChatListControllerImpl?) -> [ContextMenuItem] {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings
    let accountManager = context.sharedContext.accountManager
    let link = linkedChat.link
    let unread = linkedChat.item.readCounters?.isUnread == true || linkedChat.item.hasUnseenMentions
    let markTitle = unread ? strings.ChatList_Context_MarkAsRead : strings.ChatList_Context_MarkAsUnread
    var items: [ContextMenuItem] = []

    if linkedChat.filterId != PatchgramChatLinksState.allChatsFilterId {
        let filterId = linkedChat.filterId
        items.append(.action(ContextMenuActionItem(text: strings.ChatList_Context_RemoveFromFolder, icon: { theme in
            generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/RemoveFromFolder"), color: theme.contextMenu.primaryColor)
        }, action: { c, _ in
            let _ = (combineLatest(
                context.engine.peers.currentChatListFilters(),
                PatchgramChatLinksState.updateState(accountManager: accountManager) { state in
                    state.setInFolder(link, filterId: filterId, included: false)
                }
            )
            |> deliverOnMainQueue).startStandalone(next: { filters, _ in
                c?.dismiss(completion: {
                    guard let filter = filters.first(where: { $0.id == filterId }), case let .filter(_, folderTitle, _, _) = filter else {
                        return
                    }
                    chatListController?.present(UndoOverlayController(presentationData: presentationData, content: .chatRemovedFromFolder(context: context, chatTitle: linkedChat.title, folderTitle: folderTitle.rawAttributedString), elevatedLayout: false, animateInAsReplacement: true, action: { _ in
                        return false
                    }), in: .current)
                })
            })
        })))
    } else {
        items.append(.action(ContextMenuActionItem(text: strings.ChatList_Context_AddToFolder, icon: { theme in
            generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Folder"), color: theme.contextMenu.primaryColor)
        }, action: { c, _ in
            let _ = (combineLatest(
                context.engine.peers.currentChatListFilters(),
                PatchgramChatLinksState.observeState(accountManager: accountManager) |> take(1)
            )
            |> deliverOnMainQueue).startStandalone(next: { filters, stored in
                var folderItems: [ContextMenuItem] = [
                    .action(ContextMenuActionItem(text: strings.ChatList_Context_Back, icon: { theme in
                        generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Back"), color: theme.contextMenu.primaryColor)
                    }, iconPosition: .left, action: { c, _ in
                        c?.setItems(.single(ContextController.Items(content: .list(patchgramLinkedChatMenu(context: context, linkedChat: linkedChat, chatListController: chatListController)), context: context)), minHeight: nil, animated: true)
                    })),
                    .separator
                ]
                var hasFolders = false
                for case let .filter(id, title, _, data) in filters where !stored.1.isInFolder(link, filterId: id) {
                    hasFolders = true
                    let iconName = patchgramFolderMenuIcon(data)
                    folderItems.append(.action(ContextMenuActionItem(text: title.text, entities: title.entities, enableEntityAnimations: title.enableAnimations, icon: { theme in
                        generateTintedImage(image: UIImage(bundleImageName: iconName), color: theme.contextMenu.primaryColor)
                    }, action: { c, _ in
                        c?.dismiss(completion: {
                            let _ = PatchgramChatLinksState.updateState(accountManager: accountManager) { state in
                                state.setInFolder(link, filterId: id, included: true)
                            }.startStandalone()
                            chatListController?.present(UndoOverlayController(presentationData: presentationData, content: .chatAddedToFolder(context: context, chatTitle: linkedChat.title, folderTitle: title.rawAttributedString), elevatedLayout: false, animateInAsReplacement: true, action: { _ in
                                return false
                            }), in: .current)
                        })
                    })))
                }
                if !hasFolders {
                    folderItems.append(.action(ContextMenuActionItem(text: patchgramLocalized("No folders to add this chat to", languageCode: strings.baseLanguageCode), textLayout: .multiline, icon: { _ in nil }, action: { _, f in f(.default) })))
                }
                c?.setItems(.single(ContextController.Items(content: .list(folderItems), context: context)), minHeight: nil, animated: true)
            })
        })))
    }
    items.append(.separator)

    items.append(.action(ContextMenuActionItem(text: markTitle, icon: { theme in
        generateTintedImage(image: UIImage(bundleImageName: unread ? "Chat/Context Menu/MarkAsRead" : "Chat/Context Menu/MarkAsUnread"), color: theme.contextMenu.primaryColor)
    }, action: { _, finish in
        let _ = linkedChat.sourceContext.engine.messages.togglePeersUnreadMarkInteractively(peerIds: [link.peerId], setToValue: !unread).startStandalone()
        finish(.default)
    })))
    items.append(.action(ContextMenuActionItem(text: linkedChat.isPinned ? strings.ChatList_Context_Unpin : strings.ChatList_Context_Pin, icon: { theme in
        generateTintedImage(image: UIImage(bundleImageName: linkedChat.isPinned ? "Chat/Context Menu/Unpin" : "Chat/Context Menu/Pin"), color: theme.contextMenu.primaryColor)
    }, action: { _, finish in
        finish(.default)
        patchgramSetLinkedChatPinned(context: context, chat: linkedChat, pinned: !linkedChat.isPinned, push: { controller in
            chatListController?.push(controller)
        })
    })))
    items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Remove Link", languageCode: strings.baseLanguageCode), icon: patchgramChatLinkIcon, action: { _, finish in
        let _ = PatchgramChatLinksState.updateState(accountManager: accountManager) { state in
            state.removeLink(link)
        }.startStandalone()
        finish(.default)
    })))
    return items
}

func patchgramLinkedChatItem(_ chat: PatchgramLinkedChat, presentationData: ChatListPresentationData, interaction: ChatListNodeInteraction) -> ChatListItem {
    let sourceItem = chat.item
    let item = ChatListItem(
        presentationData: presentationData,
        context: chat.sourceContext,
        chatListLocation: .chatList(groupId: .root),
        filterData: nil,
        index: chat.index,
        content: .peer(ChatListItemContent.PeerData(
            messages: sourceItem.messages,
            peer: sourceItem.renderedPeer,
            threadInfo: nil,
            combinedReadState: sourceItem.readCounters,
            isRemovedFromTotalUnreadCount: sourceItem.isMuted,
            presence: sourceItem.presence,
            hasUnseenMentions: sourceItem.hasUnseenMentions,
            hasUnseenReactions: sourceItem.hasUnseenReactions,
            hasUnseenPollVotes: sourceItem.hasUnseenPollVotes,
            draftState: sourceItem.draft.map { ChatListItemContent.DraftState(draft: $0) },
            mediaDraftContentType: sourceItem.mediaDraftContentType,
            inputActivities: nil,
            promoInfo: nil,
            ignoreUnreadBadge: false,
            displayAsMessage: false,
            hasFailedMessages: sourceItem.hasFailed,
            forumTopicData: sourceItem.forumTopicData,
            topForumTopicItems: [],
            autoremoveTimeout: sourceItem.autoremoveTimeout,
            storyState: nil,
            requiresPremiumForMessaging: sourceItem.isPremiumRequiredToMessage,
            displayAsTopicList: sourceItem.displayAsTopicList,
            tags: []
        )),
        editing: chat.editing,
        hasActiveRevealControls: false,
        selected: false,
        header: nil,
        enabledContextActions: .auto,
        hiddenOffset: false,
        interaction: interaction
    )
    item.patchgramLinkedChat = chat
    return item
}

/// Opens the linked chat in its source account; `threadId` opens one of a forum's topics instead.
func patchgramOpenLinkedChat(_ chat: PatchgramLinkedChat, threadId: Int64? = nil) {
    let source = chat.sourceContext
    guard let peer = chat.item.renderedPeer.peer,
          let navigation = source.sharedContext.mainWindow?.viewController as? NavigationController else {
        return
    }
    let _ = (source.sharedContext.activeAccountContexts |> take(1) |> deliverOnMainQueue).startStandalone(next: { active in
        guard active.primary?.account.id == chat.link.destination,
              active.accounts.contains(where: { $0.1 === source }),
              chat.link.isAvailable(accountIds: Set(active.accounts.map { $0.0 }), accountPeerIds: Set(active.accounts.map { $0.1.account.peerId })) else {
            return
        }
        if let threadId, case let .channel(channel) = peer, channel.isForum {
            let _ = source.sharedContext.navigateToForumThread(context: source, peerId: peer.id, threadId: threadId, messageId: nil, navigationController: navigation, activateInput: nil, scrollToEndIfExists: false, keepStack: .always, animated: true).startStandalone()
            return
        }
        source.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigation, context: source, chatLocation: .peer(peer), keepStack: .always, useExisting: false, showsUnreadChatsBackBadge: false))
    })
}
