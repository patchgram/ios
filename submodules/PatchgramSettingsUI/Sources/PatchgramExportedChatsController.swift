import Foundation
import TextFormat
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramPresentationData
import PresentationDataUtils
import AccountContext
import AvatarNode
import ItemListUI
import ItemListPeerItem
import ContextUI
import PatchgramDesignCore

private struct PatchgramExportedChatsState: Equatable {
    var editing: Bool = false
    var selectedIds: Set<String> = Set()
}

private final class PatchgramExportedChatsArguments {
    let context: AccountContext
    let open: (PatchgramExportedChat) -> Void
    let openContextMenu: (PatchgramExportedChat, ASDisplayNode, ContextGesture?) -> Void
    let toggleSelection: (String) -> Void
    let shareSelected: () -> Void
    let sendSelected: () -> Void
    let deleteSelected: () -> Void

    init(
        context: AccountContext,
        open: @escaping (PatchgramExportedChat) -> Void,
        openContextMenu: @escaping (PatchgramExportedChat, ASDisplayNode, ContextGesture?) -> Void,
        toggleSelection: @escaping (String) -> Void,
        shareSelected: @escaping () -> Void,
        sendSelected: @escaping () -> Void,
        deleteSelected: @escaping () -> Void
    ) {
        self.context = context
        self.open = open
        self.openContextMenu = openContextMenu
        self.toggleSelection = toggleSelection
        self.shareSelected = shareSelected
        self.sendSelected = sendSelected
        self.deleteSelected = deleteSelected
    }
}

private enum PatchgramExportedChatsSection: Int32 {
    case items
    case actions
}

private enum PatchgramExportedChatsEntry: ItemListNodeEntry {
    case empty(String)
    case item(index: Int, entry: PatchgramExportedChat, peer: EnginePeer, subtitle: String, isSavedMessages: Bool, editing: Bool, selected: Bool)
    case shareSelected(Int)
    case sendSelected(Int)
    case deleteSelected(Int)

    var section: ItemListSectionId {
        switch self {
        case .empty, .item:
            return PatchgramExportedChatsSection.items.rawValue
        case .shareSelected, .sendSelected, .deleteSelected:
            return PatchgramExportedChatsSection.actions.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .empty:
            return 0
        case let .item(index, _, _, _, _, _, _):
            return 1000 + Int32(index)
        case .shareSelected:
            return 2_000_000
        case .sendSelected:
            return 2_000_001
        case .deleteSelected:
            return 2_000_002
        }
    }

    static func ==(lhs: PatchgramExportedChatsEntry, rhs: PatchgramExportedChatsEntry) -> Bool {
        switch lhs {
        case let .empty(lhsText):
            if case let .empty(rhsText) = rhs {
                return lhsText == rhsText
            }
            return false
        case let .item(lhsIndex, lhsEntry, lhsPeer, lhsSubtitle, lhsIsSavedMessages, lhsEditing, lhsSelected):
            if case let .item(rhsIndex, rhsEntry, rhsPeer, rhsSubtitle, rhsIsSavedMessages, rhsEditing, rhsSelected) = rhs {
                return lhsIndex == rhsIndex && lhsEntry == rhsEntry && lhsPeer == rhsPeer && lhsSubtitle == rhsSubtitle && lhsIsSavedMessages == rhsIsSavedMessages && lhsEditing == rhsEditing && lhsSelected == rhsSelected
            }
            return false
        case let .shareSelected(lhsCount):
            if case let .shareSelected(rhsCount) = rhs {
                return lhsCount == rhsCount
            }
            return false
        case let .sendSelected(lhsCount):
            if case let .sendSelected(rhsCount) = rhs {
                return lhsCount == rhsCount
            }
            return false
        case let .deleteSelected(lhsCount):
            if case let .deleteSelected(rhsCount) = rhs {
                return lhsCount == rhsCount
            }
            return false
        }
    }

    static func <(lhs: PatchgramExportedChatsEntry, rhs: PatchgramExportedChatsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramExportedChatsArguments
        switch self {
        case let .empty(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .item(_, entry, peer, subtitle, isSavedMessages, editing, selected):
            return ItemListPeerItem(
                presentationData: presentationData,
                systemStyle: .glass,
                dateTimeFormat: presentationData.dateTimeFormat,
                nameDisplayOrder: presentationData.nameDisplayOrder,
                context: arguments.context,
                peer: peer,
                height: .peerList,
                customAvatarIcon: isSavedMessages ? generateAvatarImage(size: CGSize(width: 40.0, height: 40.0), icon: savedMessagesIcon, iconScale: 0.5, color: .blue) : nil,
                presence: nil,
                text: .text(subtitle, .secondary),
                label: .none,
                editing: ItemListPeerItemEditing(editable: false, editing: false, revealed: false),
                switchValue: editing ? ItemListPeerItemSwitch(value: selected, style: .leftCheck, isEnabled: true) : nil,
                enabled: true,
                selectable: true,
                sectionId: self.section,
                action: {
                    if editing {
                        arguments.toggleSelection(entry.id)
                    } else {
                        arguments.open(entry)
                    }
                },
                setPeerIdWithRevealedOptions: { _, _ in },
                removePeer: { _ in },
                contextAction: editing ? nil : { node, gesture in
                    arguments.openContextMenu(entry, node, gesture)
                }
            )
        case let .shareSelected(count):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalizedFormat("Export selected (%d)", count), kind: count > 0 ? .generic : .disabled, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.shareSelected()
            })
        case let .sendSelected(count):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalizedFormat("Send selected (%d)", count), kind: count > 0 ? .generic : .disabled, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.sendSelected()
            })
        case let .deleteSelected(count):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalizedFormat("Delete selected (%d)", count), kind: count > 0 ? .destructive : .disabled, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.deleteSelected()
            })
        }
    }
}

private func patchgramExportedChatsSubtitle(entry: PatchgramExportedChat, presentationData: PresentationData) -> String {
    let dateFormatter = DateFormatter()
    dateFormatter.locale = Locale.current
    dateFormatter.dateStyle = .medium
    // `.medium` is the locale's time with seconds ("Seconds in messages").
    dateFormatter.timeStyle = timestampsShowSeconds ? .medium : .short
    let dateString = dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(entry.date)))
    let sizeString = dataSizeString(entry.size, formatting: DataSizeStringFormatting(strings: presentationData.strings, decimalSeparator: presentationData.dateTimeFormat.decimalSeparator))
    return "\(dateString) · \(sizeString)"
}

private func patchgramExportedChatsPlaceholderPeer(entry: PatchgramExportedChat, title: String? = nil) -> EnginePeer {
    let user = TelegramUser(
        id: PeerId(entry.peerId),
        accessHash: nil,
        firstName: (title ?? entry.title).isEmpty ? "Chat" : (title ?? entry.title),
        lastName: nil,
        username: nil,
        phone: nil,
        photo: [],
        botInfo: nil,
        restrictionInfo: nil,
        flags: [],
        emojiStatus: nil,
        usernames: [],
        storiesHidden: nil,
        nameColor: nil,
        backgroundEmojiId: nil,
        profileColor: nil,
        profileBackgroundEmojiId: nil,
        subscriberCount: nil,
        verificationIconFileId: nil
    )
    return EnginePeer.user(user)
}

public func patchgramExportedChatsController(context: AccountContext) -> ViewController {
    var pushControllerImpl: ((ViewController) -> Void)?
    var presentInGlobalOverlayImpl: ((ViewController) -> Void)?
    var getControllerImpl: (() -> ViewController?)?
    var presentActivityImpl: ((UIActivityViewController) -> Void)?

    let stateValue = Atomic<PatchgramExportedChatsState>(value: PatchgramExportedChatsState())
    let statePromise = ValuePromise<PatchgramExportedChatsState>(PatchgramExportedChatsState(), ignoreRepeated: true)
    let updateState: ((PatchgramExportedChatsState) -> PatchgramExportedChatsState) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }

    let reloadPromise = ValuePromise<Bool>(true, ignoreRepeated: false)
    var reloadToken = true

    let reload: () -> Void = {
        reloadToken.toggle()
        reloadPromise.set(reloadToken)
    }

    let selectedEntries: () -> [PatchgramExportedChat] = {
        let selected = stateValue.with { $0.selectedIds }
        return PatchgramExportedChatsStore.shared.list().filter { selected.contains($0.id) }
    }

    let arguments = PatchgramExportedChatsArguments(
        context: context,
        open: { entry in
            pushControllerImpl?(PatchgramExportedChatViewController(context: context, entry: entry))
        },
        openContextMenu: { entry, sourceNode, gesture in
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            var items: [ContextMenuItem] = []

            items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Share"), icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Share"), color: theme.contextMenu.primaryColor)
            }, action: { _, f in
                f(.dismissWithoutContent)
                if let controller = getControllerImpl?() {
                    patchgramShareExportedChatFile(context: context, entry: entry, from: controller)
                }
            })))

            items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Send"), icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Forward"), color: theme.contextMenu.primaryColor)
            }, action: { _, f in
                f(.dismissWithoutContent)
                if let controller = getControllerImpl?() {
                    patchgramSendExportedChatFile(context: context, entry: entry, from: controller)
                }
            })))

            items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Delete"), textColor: .destructive, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Delete"), color: theme.contextMenu.destructiveColor)
            }, action: { _, f in
                f(.dismissWithoutContent)
                PatchgramExportedChatsStore.shared.remove(id: entry.id)
                reload()
            })))

            guard let controller = getControllerImpl?() else {
                gesture?.cancel()
                return
            }
            let contextController = makeContextController(
                presentationData: presentationData,
                source: .reference(PatchgramExportedChatsContextReferenceContentSource(controller: controller, sourceNode: sourceNode)),
                items: .single(ContextController.Items(content: .list(items))),
                gesture: gesture
            )
            presentInGlobalOverlayImpl?(contextController)
        },
        toggleSelection: { id in
            updateState { current in
                var current = current
                if current.selectedIds.contains(id) {
                    current.selectedIds.remove(id)
                } else {
                    current.selectedIds.insert(id)
                }
                return current
            }
        },
        shareSelected: {
            guard let controller = getControllerImpl?() else {
                return
            }
            patchgramPrepareExportedChatZips(context: context, entries: selectedEntries(), from: controller, completion: { files in
                guard !files.isEmpty else {
                    return
                }
                let activityController = UIActivityViewController(activityItems: files.map { $0.url }, applicationActivities: nil)
                presentActivityImpl?(activityController)
            })
        },
        sendSelected: {
            guard let controller = getControllerImpl?() else {
                return
            }
            patchgramPrepareExportedChatZips(context: context, entries: selectedEntries(), from: controller, completion: { files in
                patchgramSendLocalFilesToChat(context: context, files: files.map { (path: $0.url.path, fileName: $0.fileName, mimeType: "application/zip", caption: nil) }, from: controller)
            })
        },
        deleteSelected: {
            for entry in selectedEntries() {
                PatchgramExportedChatsStore.shared.remove(id: entry.id)
            }
            updateState { current in
                var current = current
                current.selectedIds = Set()
                current.editing = false
                return current
            }
            reload()
        }
    )

    let dataSignal: Signal<[PatchgramExportedChat], NoError> = reloadPromise.get()
    |> mapToSignal { _ -> Signal<[PatchgramExportedChat], NoError> in
        return Signal { subscriber in
            let list = PatchgramExportedChatsStore.shared.list()
            subscriber.putNext(list)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        |> runOn(Queue.concurrentDefaultQueue())
        |> deliverOnMainQueue
    }

    let peersSignal: Signal<([PatchgramExportedChat], [Int64: EnginePeer]), NoError> = dataSignal
    |> mapToSignal { exports -> Signal<([PatchgramExportedChat], [Int64: EnginePeer]), NoError> in
        if exports.isEmpty {
            return .single((exports, [:]))
        }
        let peerIds = exports.map { PeerId($0.peerId) }
        return context.engine.data.get(EngineDataList(peerIds.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) }))
        |> map { peers -> ([PatchgramExportedChat], [Int64: EnginePeer]) in
            var dict: [Int64: EnginePeer] = [:]
            for (index, peer) in peers.enumerated() {
                if let peer {
                    dict[peerIds[index].toInt64()] = peer
                }
            }
            return (exports, dict)
        }
    }

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        peersSignal,
        statePromise.get()
    )
    |> map { presentationData, data, state -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let (exports, peers) = data

        var entries: [PatchgramExportedChatsEntry] = []
        if exports.isEmpty {
            entries.append(.empty(patchgramLocalized("Chats you export appear here. Open a chat, tap ⋯ and choose Export chat history.")))
        } else {
            for (index, entry) in exports.enumerated() {
                let isSavedMessages = entry.isSavedMessages
                let peer: EnginePeer
                if isSavedMessages {
                    peer = patchgramExportedChatsPlaceholderPeer(entry: entry, title: presentationData.strings.DialogList_SavedMessages)
                } else {
                    peer = peers[entry.peerId] ?? patchgramExportedChatsPlaceholderPeer(entry: entry)
                }
                let subtitle = patchgramExportedChatsSubtitle(entry: entry, presentationData: presentationData)
                entries.append(.item(index: index, entry: entry, peer: peer, subtitle: subtitle, isSavedMessages: isSavedMessages, editing: state.editing, selected: state.selectedIds.contains(entry.id)))
            }
            if state.editing {
                entries.append(.shareSelected(state.selectedIds.count))
                entries.append(.sendSelected(state.selectedIds.count))
                entries.append(.deleteSelected(state.selectedIds.count))
            }
        }

        var rightNavigationButton: ItemListNavigationButton?
        if !exports.isEmpty {
            if state.editing {
                rightNavigationButton = ItemListNavigationButton(content: .text(patchgramLocalized("Done")), style: .bold, enabled: true, action: {
                    updateState { current in
                        var current = current
                        current.editing = false
                        current.selectedIds = Set()
                        return current
                    }
                })
            } else {
                rightNavigationButton = ItemListNavigationButton(content: .text(patchgramLocalized("Edit")), style: .regular, enabled: true, action: {
                    updateState { current in
                        var current = current
                        current.editing = true
                        return current
                    }
                })
            }
        }

        let controllerState = ItemListControllerState(
            presentationData: ItemListPresentationData(presentationData),
            title: .text(patchgramLocalized("Exported chats")),
            leftNavigationButton: nil,
            rightNavigationButton: rightNavigationButton,
            backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")),
            animateChanges: false
        )
        let listState = ItemListNodeState(
            presentationData: ItemListPresentationData(presentationData),
            entries: entries,
            style: .blocks,
            animateChanges: true
        )
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    pushControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    presentInGlobalOverlayImpl = { [weak controller] c in
        controller?.presentInGlobalOverlay(c, with: nil)
    }
    getControllerImpl = { [weak controller] in
        return controller
    }
    presentActivityImpl = { [weak controller] activityController in
        guard let controller else {
            return
        }
        if let popover = activityController.popoverPresentationController {
            popover.sourceView = controller.view
            popover.sourceRect = CGRect(x: controller.view.bounds.midX, y: controller.view.bounds.midY, width: 0.0, height: 0.0)
            popover.permittedArrowDirections = []
        }
        controller.present(activityController, animated: true, completion: nil)
    }
    return controller
}

private final class PatchgramExportedChatsContextReferenceContentSource: ContextReferenceContentSource {
    private let controller: ViewController
    private let sourceNode: ASDisplayNode

    init(controller: ViewController, sourceNode: ASDisplayNode) {
        self.controller = controller
        self.sourceNode = sourceNode
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceNode.view, contentAreaInScreenSpace: UIScreen.main.bounds)
    }
}
