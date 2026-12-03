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

// Patchgram → Appearance → Chats & Channels → Multipanel: the row of quick actions under a chat's
// header (`PatchgramMultipanelSettings`). Each kind of chat has its own switch and, folded under it,
// the buttons it shows. Every row is always listed, so a deep link never has to switch anything on.

private final class PatchgramMultipanelSettingsArguments {
    let update: (@escaping (inout PatchgramMultipanelSettings) -> Void) -> Void
    let toggleExpanded: (PatchgramMultipanelChatType) -> Void

    init(update: @escaping (@escaping (inout PatchgramMultipanelSettings) -> Void) -> Void, toggleExpanded: @escaping (PatchgramMultipanelChatType) -> Void) {
        self.update = update
        self.toggleExpanded = toggleExpanded
    }
}

private enum PatchgramMultipanelSettingsSection: Int32 {
    case general
    case chatTypes
}

func patchgramMultipanelChatTypeTitle(_ type: PatchgramMultipanelChatType) -> String {
    switch type {
    case .users:
        return patchgramLocalized("Private Chats")
    case .groups:
        return patchgramLocalized("Groups")
    case .channels:
        return patchgramLocalized("Channels")
    case .bots:
        return patchgramLocalized("Bots")
    case .topics:
        return patchgramLocalized("Topics")
    }
}

func patchgramMultipanelButtonTitle(_ button: PatchgramMultipanelButton) -> String {
    switch button {
    case .pinned:
        return patchgramLocalized("Pinned Messages")
    case .scrollToTop:
        return patchgramLocalized("Scroll to Top")
    case .notifications:
        return patchgramLocalized("Notifications")
    case .media:
        return patchgramLocalized("Media")
    case .clearCache:
        return patchgramLocalized("Clear Cache")
    case .search:
        return patchgramLocalized("Search")
    case .call:
        return patchgramLocalized("Call")
    case .recentActions:
        return patchgramLocalized("Recent Actions")
    }
}

/// Stable ids of the chat-type rows (`pg://…/multipanel/<type>` links name them as `id:<n>`).
private func patchgramMultipanelChatTypeStableId(_ type: PatchgramMultipanelChatType) -> Int32 {
    switch type {
    case .users: return 101
    case .groups: return 102
    case .channels: return 103
    case .bots: return 104
    case .topics: return 105
    }
}

private enum PatchgramMultipanelSettingsEntry: ItemListNodeEntry {
    case enabled(Bool)
    case hideOnScroll(Bool)
    case generalFooter
    case chatTypesHeader
    case chatType(PatchgramMultipanelChatType, PatchgramMultipanelSettings.ChatTypeSettings, Bool)
    case chatTypesFooter

    var section: ItemListSectionId {
        switch self {
        case .enabled, .hideOnScroll, .generalFooter:
            return PatchgramMultipanelSettingsSection.general.rawValue
        case .chatTypesHeader, .chatType, .chatTypesFooter:
            return PatchgramMultipanelSettingsSection.chatTypes.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .enabled:
            return 0
        case .hideOnScroll:
            return 1
        case .generalFooter:
            return 2
        case .chatTypesHeader:
            return 100
        case let .chatType(type, _, _):
            return patchgramMultipanelChatTypeStableId(type)
        case .chatTypesFooter:
            return 200
        }
    }

    static func <(lhs: PatchgramMultipanelSettingsEntry, rhs: PatchgramMultipanelSettingsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramMultipanelSettingsArguments
        switch self {
        case let .enabled(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("Chat/Context Menu/Customize", theme: presentationData.theme), title: patchgramLocalized("Show Multipanel"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.update { $0.isEnabled = value }
            })
        case let .hideOnScroll(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("Chat/Context Menu/MoveUp", theme: presentationData.theme), title: patchgramLocalized("Hide panel on scroll"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.update { $0.hideOnScroll = value }
            })
        case .generalFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("A row of quick actions under the chat's title. While you scroll back through the chat it hides and returns when you stop.")), sectionId: self.section)
        case .chatTypesHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("CHAT TYPES"), sectionId: self.section)
        case let .chatType(type, value, isExpanded):
            return ItemListExpandableSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramMultipanelChatTypeTitle(type), value: value.isEnabled, isExpanded: isExpanded, subItems: type.availableButtons.map { button in
                return ItemListExpandableSwitchItem.SubItem(
                    id: AnyHashable(button.rawValue),
                    title: patchgramMultipanelButtonTitle(button),
                    isSelected: value.buttons.contains(button),
                    isEnabled: true
                )
            }, type: .icon, sectionId: self.section, style: .blocks, updated: { isEnabled in
                arguments.update { settings in
                    settings.update(type) { $0.isEnabled = isEnabled }
                }
            }, selectAction: {
                arguments.toggleExpanded(type)
            }, subAction: { item in
                guard let rawValue = item.id.base as? String, let button = PatchgramMultipanelButton(rawValue: rawValue) else {
                    return
                }
                arguments.update { settings in
                    settings.update(type) { value in
                        if let index = value.buttons.firstIndex(of: button) {
                            value.buttons.remove(at: index)
                        } else {
                            value.buttons.append(button)
                        }
                    }
                }
            })
        case .chatTypesFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("A button shows only where its action is available: Call in private chats, Recent Actions where you are an admin, Pinned Messages when the chat has any.")), sectionId: self.section)
        }
    }
}

extension PatchgramMultipanelSettingsEntry: PatchgramDeepLinkEntry {
    var deepLinkEntryId: String {
        switch self {
        case .enabled: return "enabled"
        case .hideOnScroll: return "hideOnScroll"
        case .generalFooter: return "generalFooter"
        case .chatTypesHeader: return "chatTypesHeader"
        case .chatType: return "chatType"
        case .chatTypesFooter: return "chatTypesFooter"
        }
    }
}

private func patchgramMultipanelSettingsEntries(settings: PatchgramMultipanelSettings, expanded: Set<PatchgramMultipanelChatType>) -> [PatchgramMultipanelSettingsEntry] {
    var entries: [PatchgramMultipanelSettingsEntry] = []
    entries.append(.enabled(settings.isEnabled))
    entries.append(.hideOnScroll(settings.hideOnScroll))
    entries.append(.generalFooter)
    entries.append(.chatTypesHeader)
    for type in PatchgramMultipanelChatType.allCases {
        entries.append(.chatType(type, settings.settings(for: type), expanded.contains(type)))
    }
    entries.append(.chatTypesFooter)
    return entries
}

public func patchgramMultipanelSettingsController(context: AccountContext, deepLinkEntry: String? = nil) -> ViewController {
    let deepLinkFocus = deepLinkEntry.map { PatchgramSettingsFocus(targetEntry: $0) }
    let expandedPromise = ValuePromise<Set<PatchgramMultipanelChatType>>(Set(), ignoreRepeated: true)
    let expandedValue = Atomic<Set<PatchgramMultipanelChatType>>(value: Set())

    let arguments = PatchgramMultipanelSettingsArguments(update: { f in
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
            var settings = settings
            f(&settings.multipanel)
            return settings
        }).start()
    }, toggleExpanded: { type in
        let updated = expandedValue.modify { value in
            var value = value
            if value.contains(type) {
                value.remove(type)
            } else {
                value.insert(type)
            }
            return value
        }
        expandedPromise.set(updated)
    })

    let signal = combineLatest(
        context.sharedContext.presentationData,
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager),
        expandedPromise.get()
    )
    |> deliverOnMainQueue
    |> map { presentationData, sharedData, expanded -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Multipanel")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let entries = patchgramLocalizedEntries(patchgramMultipanelSettingsEntries(settings: settings.multipanel, expanded: expanded), language: settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: patchgramPrepareDeepLinkEntries(entries, focus: deepLinkFocus), style: .blocks, initialScrollToItem: deepLinkFocus?.initialScrollToItem(), animateChanges: true)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    deepLinkFocus?.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    return controller
}
