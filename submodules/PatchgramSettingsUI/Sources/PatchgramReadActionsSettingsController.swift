import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import PatchgramPreferences
import PresentationDataUtils
import AccountContext
import ItemListUI
import PatchgramDesignCore

// Patchgram → Messages → Read Actions: the read actions added after the Telegram Desktop fork Tele, and
// where each one shows up (`PatchgramReadActionsSettings`). Every row is always listed, so a deep link
// never has to switch something on to reach the row it names.

private final class PatchgramReadActionsSettingsArguments {
    let update: (@escaping (inout PatchgramReadActionsSettings) -> Void) -> Void

    init(update: @escaping (@escaping (inout PatchgramReadActionsSettings) -> Void) -> Void) {
        self.update = update
    }
}

private enum PatchgramReadActionsSettingsSection: Int32 {
    case messageMenu
    case chatList
    case receipts
}

private enum PatchgramReadActionsSettingsEntry: ItemListNodeEntry {
    case messageMenuHeader
    case messageMenu(Bool)
    case messageMenuAlways(Bool)
    case messageMenuFooter
    case chatListHeader
    case chatListReceipt(Bool)
    case chatListMentions(Bool)
    case chatListReactions(Bool)
    case readAllChats(Bool)
    case chatListFooter
    case confirmReceipt(Bool)
    case confirmReceiptFooter

    var section: ItemListSectionId {
        switch self {
        case .messageMenuHeader, .messageMenu, .messageMenuAlways, .messageMenuFooter:
            return PatchgramReadActionsSettingsSection.messageMenu.rawValue
        case .chatListHeader, .chatListReceipt, .chatListMentions, .chatListReactions, .readAllChats, .chatListFooter:
            return PatchgramReadActionsSettingsSection.chatList.rawValue
        case .confirmReceipt, .confirmReceiptFooter:
            return PatchgramReadActionsSettingsSection.receipts.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .messageMenuHeader:
            return 0
        case .messageMenu:
            return 1
        case .messageMenuAlways:
            return 2
        case .messageMenuFooter:
            return 4
        case .chatListHeader:
            return 100
        case .chatListReceipt:
            return 101
        case .chatListMentions:
            return 102
        case .chatListReactions:
            return 103
        case .readAllChats:
            return 104
        case .chatListFooter:
            return 105
        case .confirmReceipt:
            return 200
        case .confirmReceiptFooter:
            return 201
        }
    }

    static func <(lhs: PatchgramReadActionsSettingsEntry, rhs: PatchgramReadActionsSettingsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramReadActionsSettingsArguments
        switch self {
        case .messageMenuHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("MESSAGE MENU"), sectionId: self.section)
        case let .messageMenu(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("Chat/Context Menu/MarkAsRead", theme: presentationData.theme), title: patchgramLocalized("Mark as Read up to Here"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.update { $0.messageMenu = value }
            })
        case let .messageMenuAlways(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Show in every chat"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.update { $0.messageMenuAlways = value }
            })
        case .messageMenuFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Reads the chat up to the message and sends the read receipt. Without \"Show in every chat\" it appears only in chats whose read receipts are off (Disable read messages), since elsewhere scrolling already reads messages. Whether it sits in the menu itself or in the Patchgram submenu is set in Context Menu.")), sectionId: self.section)
        case .chatListHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("CHAT LIST"), sectionId: self.section)
        case let .chatListReceipt(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("Chat/Context Menu/Read", theme: presentationData.theme), title: patchgramLocalized("Read and Send Receipt"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.update { $0.chatListReceipt = value }
            })
        case let .chatListMentions(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("Chat/Context Menu/Mention", theme: presentationData.theme), title: patchgramLocalized("Read Mentions"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.update { $0.chatListMentions = value }
            })
        case let .chatListReactions(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("Chat/Context Menu/Reactions", theme: presentationData.theme), title: patchgramLocalized("Read Reactions"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.update { $0.chatListReactions = value }
            })
        case let .readAllChats(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("Chat/Context Menu/ReadAll", theme: presentationData.theme), title: patchgramLocalized("Read All Chats"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.update { $0.readAllChats = value }
            })
        case .chatListFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Long-press a chat to read it with a receipt (only where read receipts are off) or to clear just its mentions or reactions. Read All Chats is in the menus of the All Chats tab and the Chats tab.")), sectionId: self.section)
        case let .confirmReceipt(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramNotify", theme: presentationData.theme), title: patchgramLocalized("Ask before sending a receipt"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.update { $0.confirmReceipt = value }
            })
        case .confirmReceiptFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Mark as Read up to Here and Read and Send Receipt send the read receipt even while Disable read messages is on, because you asked for it. Turn this on to confirm first.")), sectionId: self.section)
        }
    }
}

extension PatchgramReadActionsSettingsEntry: PatchgramDeepLinkEntry {
    var deepLinkEntryId: String {
        switch self {
        case .messageMenuHeader: return "messageMenuHeader"
        case .messageMenu: return "messageMenu"
        case .messageMenuAlways: return "messageMenuAlways"
        case .messageMenuFooter: return "messageMenuFooter"
        case .chatListHeader: return "chatListHeader"
        case .chatListReceipt: return "chatListReceipt"
        case .chatListMentions: return "chatListMentions"
        case .chatListReactions: return "chatListReactions"
        case .readAllChats: return "readAllChats"
        case .chatListFooter: return "chatListFooter"
        case .confirmReceipt: return "confirmReceipt"
        case .confirmReceiptFooter: return "confirmReceiptFooter"
        }
    }
}

private func patchgramReadActionsSettingsEntries(settings: PatchgramReadActionsSettings) -> [PatchgramReadActionsSettingsEntry] {
    var entries: [PatchgramReadActionsSettingsEntry] = []
    entries.append(.messageMenuHeader)
    entries.append(.messageMenu(settings.messageMenu))
    entries.append(.messageMenuAlways(settings.messageMenuAlways))
    entries.append(.messageMenuFooter)
    entries.append(.chatListHeader)
    entries.append(.chatListReceipt(settings.chatListReceipt))
    entries.append(.chatListMentions(settings.chatListMentions))
    entries.append(.chatListReactions(settings.chatListReactions))
    entries.append(.readAllChats(settings.readAllChats))
    entries.append(.chatListFooter)
    entries.append(.confirmReceipt(settings.confirmReceipt))
    entries.append(.confirmReceiptFooter)
    return entries
}

public func patchgramReadActionsSettingsController(context: AccountContext, deepLinkEntry: String? = nil) -> ViewController {
    let deepLinkFocus = deepLinkEntry.map { PatchgramSettingsFocus(targetEntry: $0) }
    let arguments = PatchgramReadActionsSettingsArguments(update: { f in
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
            var settings = settings
            f(&settings.readActions)
            return settings
        }).start()
    })

    let signal = combineLatest(
        context.sharedContext.presentationData,
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager)
    )
    |> deliverOnMainQueue
    |> map { presentationData, sharedData -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Read Actions")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let entries = patchgramLocalizedEntries(patchgramReadActionsSettingsEntries(settings: settings.readActions), language: settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: patchgramPrepareDeepLinkEntries(entries, focus: deepLinkFocus), style: .blocks, initialScrollToItem: deepLinkFocus?.initialScrollToItem(), animateChanges: false)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    deepLinkFocus?.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    return controller
}
