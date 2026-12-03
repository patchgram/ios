import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import PatchgramPreferences
import ItemListUI
import AccountContext
import PatchgramLegacyUI
import PatchgramSounds

private extension PatchgramContextMenuAction {
    var title: String {
        switch self {
        case .viewInChat: return patchgramLocalized("View in Chat")
        case .addToFavorites: return patchgramLocalized("Add to Favorites")
        case .shareCallStats: return patchgramLocalized("Share Call Stats")
        case .rateCall: return patchgramLocalized("Rate Call")
        case .saveTelegramTone: return patchgramLocalized("Save for Notifications")
        case .saveAsNotificationSound: return patchgramLocalized("Save as notification sound")
        case .saveForSoundpad: return patchgramLocalized("Save for Soundpad")
        case .increaseSpeed: return patchgramLocalized("Increase Speed")
        case .sendGift: return patchgramLocalized("Send a Gift")
        case .reply: return patchgramLocalized("Reply")
        case .sendNow: return patchgramLocalized("Send Now")
        case .editTime: return patchgramLocalized("Edit Time")
        case .copyStickerId: return patchgramLocalized("Copy sticker id")
        case .downloadSticker: return patchgramLocalized("Download sticker")
        case .editHistory: return patchgramLocalized("Edit history")
        case .shot: return patchgramLocalized("Shot")
        case .markReadUpToHere: return patchgramLocalized("Mark as Read up to Here")
        case .copy: return patchgramLocalized("Copy")
        case .translate: return patchgramLocalized("Translate")
        case .speak: return patchgramLocalized("Speak")
        case .saveMedia: return patchgramLocalized("Save media")
        case .saveToFiles: return patchgramLocalized("Save to Files")
        case .sendLogs: return patchgramLocalized("Send Logs")
        case .messageReplies: return patchgramLocalized("Message replies")
        case .edit: return patchgramLocalized("Edit")
        case .renameFile: return patchgramLocalized("Rename File")
        case .editPrice: return patchgramLocalized("Edit Price")
        case .suggestPost: return patchgramLocalized("Suggest Post")
        case .unvote: return patchgramLocalized("Retract Vote")
        case .addTask: return patchgramLocalized("Add Task")
        case .pin: return patchgramLocalized("Pin")
        case .stopPoll: return patchgramLocalized("Stop Poll")
        case .copyLink: return patchgramLocalized("Copy Link")
        case .saveGif: return patchgramLocalized("Save GIF")
        case .editSticker: return patchgramLocalized("Edit Sticker")
        case .viewStickerSet: return patchgramLocalized("View Sticker Set")
        case .forward: return patchgramLocalized("Forward")
        case .hideForwardName: return patchgramLocalized("Hide sender name")
        case .saveToCloud: return patchgramLocalized("Save to Cloud")
        case .patchgram: return patchgramLocalized("Patchgram")
        case .selectFromUser: return patchgramLocalized("Select from user")
        case .embed: return patchgramLocalized("Embed")
        case .report: return patchgramLocalized("Report")
        case .restrict: return patchgramLocalized("Restrict")
        case .statistics: return patchgramLocalized("Statistics")
        case .pollStats: return patchgramLocalized("Poll Statistics")
        case .factCheck: return patchgramLocalized("Fact Check")
        case .viewInChannel: return patchgramLocalized("View in Channel")
        case .burn: return patchgramLocalized("Burn")
        case .delete: return patchgramLocalized("Delete")
        case .select: return patchgramLocalized("Select")
        }
    }

    var iconName: String {
        switch self {
        case .viewInChat: return "Chat/Context Menu/GoToMessage"
        case .addToFavorites: return "Chat/Context Menu/Fave"
        case .shareCallStats: return "Chat/Context Menu/Forward"
        case .rateCall: return "Chat/Context Menu/Rate"
        case .saveTelegramTone: return "Chat/Context Menu/DownloadTone"
        case .saveAsNotificationSound: return "PatchgramNotification"
        case .saveForSoundpad: return "PatchgramSoundpad"
        case .increaseSpeed: return "Chat/Context Menu/Speed"
        case .sendGift: return "Chat/Context Menu/Gift"
        case .reply: return "Chat/Context Menu/Reply"
        case .sendNow: return "Chat/Context Menu/Resend"
        case .editTime: return "Chat/Context Menu/Schedule"
        case .copyStickerId: return "Chat/Context Menu/Copy"
        case .downloadSticker: return "Chat/Context Menu/Download"
        case .editHistory: return "Chat/Context Menu/Edit"
        case .shot: return "PatchgramShot"
        case .markReadUpToHere: return "Chat/Context Menu/MarkAsRead"
        case .copy: return "Chat/Context Menu/Copy"
        case .translate: return "Chat/Context Menu/Translate"
        case .speak: return "Chat/Context Menu/Message"
        case .saveMedia: return "Chat/Context Menu/Save"
        case .saveToFiles: return "Chat/Context Menu/Save"
        case .sendLogs: return "Chat/Context Menu/Message"
        case .messageReplies: return "Chat/Context Menu/Replies"
        case .edit: return "Chat/Context Menu/Edit"
        case .renameFile: return "Chat/Context Menu/TagEditName"
        case .editPrice: return "Chat/Context Menu/PriceTag"
        case .suggestPost: return "Chat/Context Menu/Customize"
        case .unvote: return "Chat/Context Menu/Unvote"
        case .addTask: return "Chat/Context Menu/AddCircle"
        case .pin: return "Chat/Context Menu/Pin"
        case .stopPoll: return "Chat/Context Menu/StopPoll"
        case .copyLink: return "Chat/Context Menu/Link"
        case .saveGif: return "Chat/Context Menu/Save"
        case .editSticker: return "Chat/Context Menu/Edit"
        case .viewStickerSet: return "Chat/Context Menu/Sticker"
        case .forward: return "Chat/Context Menu/Forward"
        case .hideForwardName: return "Chat/Context Menu/Forward"
        case .saveToCloud: return "Chat/Context Menu/Fave"
        case .patchgram: return "PatchgramLogo"
        case .selectFromUser: return "Chat/Context Menu/SelectAll"
        case .embed: return "PatchgramEmbed"
        case .report: return "Chat/Context Menu/Report"
        case .restrict: return "Chat/Context Menu/Restrict"
        case .statistics: return "Chat/Context Menu/Statistics"
        case .pollStats: return "Chat/Context Menu/Statistics"
        case .factCheck: return "Chat/Context Menu/FactCheck"
        case .viewInChannel: return "Chat/Context Menu/GoToMessage"
        case .burn: return "PatchgramFlame"
        case .delete: return "Chat/Context Menu/Delete"
        case .select: return "Chat/Context Menu/Select"
        }
    }

    var legacySetting: PatchgramContextMenuSetting? {
        switch self {
        case .selectFromUser: return .selectFromUser
        case .saveToCloud: return .saveToCloud
        case .hideForwardName: return .hideForwardName
        case .restrict: return .restrict
        case .report: return .report
        case .reply: return .reply
        case .pin: return .pin
        case .saveMedia: return .saveMedia
        case .messageReplies: return .messageReplies
        case .embed: return .embed
        case .burn: return .burn
        case .patchgram: return .patchgram
        case .sendLogs: return .sendLogs
        case .copyStickerId: return .copyStickerId
        case .editSticker: return .editSticker
        case .viewStickerSet: return .viewStickerSet
        case .addToFavorites: return .addToFavorites
        case .saveAsNotificationSound: return .saveAsNotificationSound
        case .saveForSoundpad: return .saveForSoundpad
        default: return nil
        }
    }

    func isShown(in settings: PatchgramSettings) -> Bool {
        guard self.canHide else { return true }
        switch self {
        case .selectFromUser: return settings.contextShowSelectFromUser
        case .saveToCloud: return settings.contextShowSaveToCloud
        case .hideForwardName: return settings.contextShowHideForwardName
        case .restrict: return settings.contextShowRestrict
        case .report: return settings.contextShowReport
        case .reply: return settings.contextShowReply
        case .pin: return settings.contextShowPin
        case .saveMedia: return settings.contextShowSaveMedia
        case .messageReplies: return settings.contextShowMessageReplies
        case .embed: return settings.contextShowEmbed
        case .burn: return settings.contextShowBurn
        case .patchgram: return settings.contextShowPatchgram
        case .sendLogs: return settings.contextShowSendLogs
        case .copyStickerId: return settings.contextShowCopyStickerId
        case .editSticker: return settings.contextShowEditSticker
        case .viewStickerSet: return settings.contextShowViewStickerSet
        case .addToFavorites: return settings.contextShowAddToFavorites
        case .saveAsNotificationSound: return settings.contextShowSaveAsNotificationSound
        case .saveForSoundpad: return settings.contextShowSaveForSoundpad
        default: return !settings.contextMenuHiddenActions.contains(self.rawValue)
        }
    }
}

private final class PatchgramContextMenuSettingsArguments {
    let update: (PatchgramContextMenuAction, Bool) -> Void
    init(update: @escaping (PatchgramContextMenuAction, Bool) -> Void) { self.update = update }
}

private enum PatchgramContextMenuSettingsEntry: ItemListNodeEntry {
    case header
    case action(Int, PatchgramContextMenuAction, Bool, Bool)
    case footer

    var section: ItemListSectionId { return 0 }
    var stableId: Int32 {
        switch self {
        case .header: return 100
        case let .action(_, action, _, _): return Int32(PatchgramContextMenuAction.allCases.firstIndex(of: action)!) + 1
        case .footer: return 1000
        }
    }
    private var sortIndex: Int {
        switch self {
        case .header: return -1
        case let .action(index, _, _, _): return index
        case .footer: return 1000
        }
    }
    static func <(lhs: Self, rhs: Self) -> Bool {
        return lhs.sortIndex < rhs.sortIndex
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramContextMenuSettingsArguments
        switch self {
        case .header:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("ACTIONS"), sectionId: self.section)
        case let .action(_, action, value, editing):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon(action.iconName, theme: presentationData.theme, contentScale: action == .patchgram ? 1.38 : 1.0), title: action.title, value: value, enabled: editing || action.canHide, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                guard action.canHide else { return }
                arguments.update(action, value)
            }, displayReorderControl: editing && action.canMove, displaySwitch: !editing, reorderingGroup: editing ? AnyHashable(self.section) : nil)
        case .footer:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Drag actions in Edit mode to change their order. Patchgram and Delete stay in place. Copy, Edit, Forward, Delete and Select are always enabled.")), sectionId: self.section)
        }
    }
}

func patchgramContextMenuSettingsController(context: AccountContext) -> ViewController {
    let editing = ValuePromise<Bool>(false, ignoreRepeated: true)
    let arguments = PatchgramContextMenuSettingsArguments(update: { action, value in
        guard action.canHide else { return }
        if let setting = action.legacySetting {
            patchgramUpdateContextMenuSetting(context: context, setting: setting, value: value)
        } else {
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
                var settings = current
                var hidden = Set(settings.contextMenuHiddenActions)
                if value { hidden.remove(action.rawValue) } else { hidden.insert(action.rawValue) }
                settings.contextMenuHiddenActions = PatchgramContextMenuAction.hidden(Array(hidden))
                return settings
            }).start()
        }
    })

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager),
        PatchgramPremiumManager.shared.state,
        editing.get()
    )
    |> deliverOnMainQueue
    |> map { presentationData, sharedData, premiumState, isEditing -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData
        var entries: [PatchgramContextMenuSettingsEntry] = [.header]
        for (index, action) in PatchgramContextMenuAction.ordered(settings.contextMenuOrder).enumerated() {
            if action.legacySetting == nil && action.canHide && action != .shot && action != .downloadSticker && action != .markReadUpToHere && action != .renameFile { continue }
            if action == .shot && !settings.shot { continue }
            if action == .downloadSticker && !settings.stickerDownloads { continue }
            if action == .markReadUpToHere && !settings.readActions.messageMenu { continue }
            if action == .burn && !premiumState.active { continue }
            if action == .saveAsNotificationSound && !patchgramNotificationSoundsVisible { continue }
            if action == .saveForSoundpad && (!premiumState.active || !settings.soundpad) { continue }
            entries.append(.action(index, action, action.isShown(in: settings), isEditing))
        }
        entries.append(.footer)
        let editButton = ItemListNavigationButton(content: .text(patchgramLocalized(isEditing ? "Done" : "Edit")), style: isEditing ? .bold : .regular, enabled: true, action: { editing.set(!isEditing) })
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Context Menu")), leftNavigationButton: nil, rightNavigationButton: editButton, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: patchgramLocalizedEntries(entries, language: settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode)), style: .blocks, animateChanges: true)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    controller.reorderingRequiresLongPress = false
    controller.reorderedItemHasShadow = false
    controller.setReorderEntry({ (fromIndex: Int, toIndex: Int, wrapped: [PatchgramLocalizedEntry<PatchgramContextMenuSettingsEntry>]) -> Signal<Bool, NoError> in
        guard wrapped.indices.contains(fromIndex), wrapped.indices.contains(toIndex),
              case let .action(_, source, _, isEditing) = wrapped[fromIndex].entry, isEditing, source.canMove,
              case let .action(_, target, _, _) = wrapped[toIndex].entry, target.canMove else {
            return .single(false)
        }
        return updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
            var settings = current
            var order = PatchgramContextMenuAction.ordered(settings.contextMenuOrder)
            let visible = Set(wrapped.compactMap { entry -> PatchgramContextMenuAction? in
                if case let .action(_, action, _, _) = entry.entry { return action }
                return nil
            })
            let slots = order.indices.filter { order[$0].canMove && visible.contains(order[$0]) }
            var movable = slots.map { order[$0] }
            guard let sourceIndex = movable.firstIndex(of: source), let targetIndex = movable.firstIndex(of: target) else { return settings }
            movable.remove(at: sourceIndex)
            movable.insert(source, at: targetIndex)
            for (slot, action) in zip(slots, movable) { order[slot] = action }
            settings.contextMenuOrder = order == PatchgramContextMenuAction.allCases ? [] : order.map(\.rawValue)
            return settings
        }) |> map { _ in true }
    })
    return controller
}
