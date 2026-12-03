import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import PatchgramPreferences
import ItemListUI
import ItemListPeerItem
import ItemListPeerActionItem
import PresentationDataUtils
import AccountContext
import ChatListUI
import PatchgramDesignCore

// Patchgram: the chats where "disable read messages" / "disable writing status" stand down.
//
// One screen, two callers. The only thing that differs between them is which set of chats it is
// reading and which kinds of chat it will offer — a channel cannot see a typing indicator, so the
// writing-status list has nothing to say about channels and does not ask.
//
// An entry means the feature does not apply in that chat. That is the ordinary reading of the word,
// and it matches the exceptions on the cache screen this is modelled on.

enum PatchgramSuppressionExceptionKind {
    case readMessages
    case writingStatus

    var title: String {
        switch self {
        case .readMessages:
            return patchgramLocalized("Disable read messages")
        case .writingStatus:
            return patchgramLocalized("Disable writing status")
        }
    }

    /// A channel never shows anyone typing, so offering it as an exception would be offering nothing.
    var categories: [PatchgramSuppressionExceptionCategory] {
        switch self {
        case .readMessages:
            return [.privateChats, .groups, .channels]
        case .writingStatus:
            return [.privateChats, .groups]
        }
    }

    func peerIds(in settings: PatchgramSettings) -> Set<Int64> {
        switch self {
        case .readMessages:
            return settings.disableReadMessagesExceptions
        case .writingStatus:
            return settings.disableWritingStatusExceptions
        }
    }

    func setPeerIds(_ peerIds: Set<Int64>, in settings: inout PatchgramSettings) {
        switch self {
        case .readMessages:
            settings.disableReadMessagesExceptions = peerIds
            PatchgramRuntime.disableReadMessagesExceptions = peerIds
        case .writingStatus:
            settings.disableWritingStatusExceptions = peerIds
            PatchgramRuntime.disableWritingStatusExceptions = peerIds
        }
    }
}

enum PatchgramSuppressionExceptionCategory: Int32 {
    case privateChats
    case groups
    case channels

    var title: String {
        switch self {
        case .privateChats:
            return patchgramLocalized("Private Chats")
        case .groups:
            return patchgramLocalized("Group Chats")
        case .channels:
            return patchgramLocalized("Channels")
        }
    }

    var peerFilter: ChatListNodePeersFilter {
        var filter: ChatListNodePeersFilter = [.excludeSecretChats, .removeSearchHeader]
        switch self {
        case .privateChats:
            filter.insert(.onlyPrivateChats)
        case .groups:
            filter.insert(.onlyGroups)
        case .channels:
            filter.insert(.onlyChannels)
        }
        return filter
    }

    /// From the resolved peer, not from the id: a supergroup and a broadcast channel share the
    /// `CloudChannel` namespace and cannot be told apart by id alone.
    static func of(peer: EnginePeer) -> PatchgramSuppressionExceptionCategory {
        switch peer {
        case .legacyGroup:
            return .groups
        case let .channel(channel):
            if case .broadcast = channel.info {
                return .channels
            }
            return .groups
        default:
            return .privateChats
        }
    }
}

private final class PatchgramSuppressionExceptionsArguments {
    let context: AccountContext
    let addException: (PatchgramSuppressionExceptionCategory) -> Void
    let removeException: (EnginePeer.Id) -> Void
    let setPeerIdWithRevealedOptions: (EnginePeer.Id?, EnginePeer.Id?) -> Void

    init(context: AccountContext, addException: @escaping (PatchgramSuppressionExceptionCategory) -> Void, removeException: @escaping (EnginePeer.Id) -> Void, setPeerIdWithRevealedOptions: @escaping (EnginePeer.Id?, EnginePeer.Id?) -> Void) {
        self.context = context
        self.addException = addException
        self.removeException = removeException
        self.setPeerIdWithRevealedOptions = setPeerIdWithRevealedOptions
    }
}

private struct PatchgramSuppressionExceptionsState: Equatable {
    var peerIdWithRevealedOptions: EnginePeer.Id?
}

private enum PatchgramSuppressionExceptionEntry: ItemListNodeEntry {
    case header(category: PatchgramSuppressionExceptionCategory)
    case peer(category: PatchgramSuppressionExceptionCategory, index: Int, peer: EnginePeer, revealed: Bool)
    case add(category: PatchgramSuppressionExceptionCategory)
    case footer

    var section: ItemListSectionId {
        switch self {
        case let .header(category), let .peer(category, _, _, _), let .add(category):
            // ItemListSectionId is Int32, which is what the category's rawValue already is.
            return category.rawValue
        case .footer:
            return 9
        }
    }

    /// Ordering within the screen: category first, then header → peers → add row.
    private var sortKey: (Int32, Int, Int) {
        switch self {
        case let .header(category):
            return (category.rawValue, 0, 0)
        case let .peer(category, index, _, _):
            return (category.rawValue, 1, index)
        case let .add(category):
            return (category.rawValue, 2, 0)
        case .footer:
            return (9, 0, 0)
        }
    }

    var stableId: Int64 {
        switch self {
        case let .header(category):
            return Int64(category.rawValue) * 3
        case let .add(category):
            return Int64(category.rawValue) * 3 + 1
        case .footer:
            return 50
        case let .peer(_, _, peer, _):
            return 1000 + peer.id.toInt64()
        }
    }

    static func <(lhs: PatchgramSuppressionExceptionEntry, rhs: PatchgramSuppressionExceptionEntry) -> Bool {
        let l = lhs.sortKey
        let r = rhs.sortKey
        if l.0 != r.0 {
            return l.0 < r.0
        }
        if l.1 != r.1 {
            return l.1 < r.1
        }
        return l.2 < r.2
    }

    static func ==(lhs: PatchgramSuppressionExceptionEntry, rhs: PatchgramSuppressionExceptionEntry) -> Bool {
        switch (lhs, rhs) {
        case let (.header(lhsCategory), .header(rhsCategory)):
            return lhsCategory == rhsCategory
        case let (.add(lhsCategory), .add(rhsCategory)):
            return lhsCategory == rhsCategory
        case (.footer, .footer):
            return true
        case let (.peer(lhsCategory, lhsIndex, lhsPeer, lhsRevealed), .peer(rhsCategory, rhsIndex, rhsPeer, rhsRevealed)):
            return lhsCategory == rhsCategory && lhsIndex == rhsIndex && lhsPeer == rhsPeer && lhsRevealed == rhsRevealed
        default:
            return false
        }
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramSuppressionExceptionsArguments
        switch self {
        case let .header(category):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: category.title.uppercased(), sectionId: self.section)
        case let .add(category):
            // The very icon the storage screen's own add-exception row uses.
            return ItemListPeerActionItem(presentationData: presentationData, systemStyle: .glass, icon: PresentationResourcesItemList.createGroupIcon(presentationData.theme), title: patchgramLocalized("Add Exception"), alwaysPlain: false, sectionId: self.section, editing: false, action: {
                arguments.addException(category)
            })
        case .footer:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Chats listed here behave as if the feature were switched off.")), sectionId: self.section)
        case let .peer(_, _, peer, revealed):
            return ItemListPeerItem(
                presentationData: presentationData,
                systemStyle: .glass,
                dateTimeFormat: PresentationDateTimeFormat(),
                nameDisplayOrder: .firstLast,
                context: arguments.context,
                peer: peer,
                height: .peerList,
                aliasHandling: .standard,
                nameColor: .primary,
                presence: nil,
                text: .none,
                label: .none,
                editing: ItemListPeerItemEditing(editable: true, editing: false, revealed: revealed),
                revealOptions: ItemListPeerItemRevealOptions(options: [ItemListPeerItemRevealOption(type: .destructive, title: patchgramLocalized("Delete"), action: {
                    arguments.removeException(peer.id)
                })]),
                switchValue: nil,
                enabled: true,
                selectable: false,
                sectionId: self.section,
                action: nil,
                setPeerIdWithRevealedOptions: { lhs, rhs in
                    arguments.setPeerIdWithRevealedOptions(lhs, rhs)
                },
                removePeer: { id in
                    arguments.removeException(id)
                }
            )
        }
    }
}

func patchgramSuppressionExceptionsController(context: AccountContext, kind: PatchgramSuppressionExceptionKind) -> ViewController {
    var pushControllerImpl: ((ViewController) -> Void)?

    let statePromise = ValuePromise(PatchgramSuppressionExceptionsState(), ignoreRepeated: true)
    let stateValue = Atomic(value: PatchgramSuppressionExceptionsState())
    let updateState: ((PatchgramSuppressionExceptionsState) -> PatchgramSuppressionExceptionsState) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }

    let updateExceptions: (@escaping (inout Set<Int64>) -> Void) -> Void = { f in
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
            var settings = settings
            var peerIds = kind.peerIds(in: settings)
            f(&peerIds)
            kind.setPeerIds(peerIds, in: &settings)
            return settings
        }).start()
    }

    let arguments = PatchgramSuppressionExceptionsArguments(
        context: context,
        addException: { category in
            let selectionController = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: category.peerFilter, hasContactSelector: false, title: patchgramLocalized("Add Exception")))
            selectionController.peerSelected = { [weak selectionController] peer, _ in
                // The whole id, namespace and all: the inner number alone cannot be turned back
                // into a peer, so a chat stored without it would never appear in the list.
                updateExceptions { peerIds in
                    peerIds.insert(peer.id.toInt64())
                }
                selectionController?.dismiss()
            }
            pushControllerImpl?(selectionController)
        },
        removeException: { peerId in
            updateExceptions { peerIds in
                peerIds.remove(peerId.toInt64())
            }
            updateState { state in
                var state = state
                state.peerIdWithRevealedOptions = nil
                return state
            }
        },
        setPeerIdWithRevealedOptions: { peerId, fromPeerId in
            updateState { state in
                var state = state
                if (peerId == nil && fromPeerId == state.peerIdWithRevealedOptions) || (peerId != nil && fromPeerId == nil) {
                    state.peerIdWithRevealedOptions = peerId
                }
                return state
            }
        }
    )

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        statePromise.get(),
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager)
    )
    |> mapToSignal { presentationData, state, sharedData -> Signal<(PresentationData, PatchgramSuppressionExceptionsState, [EnginePeer.Id: EnginePeer?]), NoError> in
        let settings = sharedData
        let peerIds = kind.peerIds(in: settings).map { EnginePeer.Id($0) }
        guard !peerIds.isEmpty else {
            return .single((presentationData, state, [:]))
        }
        return context.engine.data.subscribe(EngineDataMap(peerIds.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) }))
        |> map { peers in
            return (presentationData, state, peers)
        }
    }
    |> deliverOnMainQueue
    |> map { presentationData, state, peers -> (ItemListControllerState, (ItemListNodeState, Any)) in
        var peersByCategory: [PatchgramSuppressionExceptionCategory: [EnginePeer]] = [:]
        for (_, peer) in peers {
            guard let peer else {
                continue
            }
            peersByCategory[PatchgramSuppressionExceptionCategory.of(peer: peer), default: []].append(peer)
        }

        var entries: [PatchgramSuppressionExceptionEntry] = []
        for category in kind.categories {
            entries.append(.header(category: category))
            var categoryPeers = peersByCategory[category] ?? []
            categoryPeers.sort(by: { $0.debugDisplayTitle < $1.debugDisplayTitle })
            var index = 0
            for peer in categoryPeers {
                entries.append(.peer(category: category, index: index, peer: peer, revealed: state.peerIdWithRevealedOptions == peer.id))
                index += 1
            }
            entries.append(.add(category: category))
        }
        entries.append(.footer)

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(kind.title), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: true)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    pushControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    return controller
}
