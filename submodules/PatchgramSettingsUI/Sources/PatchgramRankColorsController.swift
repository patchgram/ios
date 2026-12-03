import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import PatchgramPreferences
import ItemListUI
import PresentationDataUtils
import AccountContext
import PatchgramDesignCore

// Patchgram "Appearance — Rank colors": replace the owner (purple) and admin (green) rank-tag hues
// Telegram hardcodes. The picked colour reaches every surface that draws a rank — message bubbles,
// the members / administrators lists, member search, the profile panes and the rank info sheet —
// through `PatchgramRuntime`, so each section previews it with the real chat bubble rather than a
// swatch.

private final class PatchgramRankColorsArguments {
    let context: AccountContext
    let updateOwnerColor: (Int32?) -> Void
    let openOwnerCustomColor: () -> Void
    let updateAdminColor: (Int32?) -> Void
    let openAdminCustomColor: () -> Void

    init(context: AccountContext, updateOwnerColor: @escaping (Int32?) -> Void, openOwnerCustomColor: @escaping () -> Void, updateAdminColor: @escaping (Int32?) -> Void, openAdminCustomColor: @escaping () -> Void) {
        self.context = context
        self.updateOwnerColor = updateOwnerColor
        self.openOwnerCustomColor = openOwnerCustomColor
        self.updateAdminColor = updateAdminColor
        self.openAdminCustomColor = openAdminCustomColor
    }
}

private enum PatchgramRankColorsSection: Int32 {
    case owner
    case admin
}

private enum PatchgramRankColorsEntry: ItemListNodeEntry {
    case ownerHeader
    case ownerPreview(PresentationData, EnginePeer, Int32?)
    case ownerColor(PresentationTheme, Int32?)
    case adminHeader
    case adminPreview(PresentationData, EnginePeer, Int32?)
    case adminColor(PresentationTheme, Int32?)
    case footer

    var section: ItemListSectionId {
        switch self {
        case .ownerHeader, .ownerPreview, .ownerColor:
            return PatchgramRankColorsSection.owner.rawValue
        case .adminHeader, .adminPreview, .adminColor, .footer:
            return PatchgramRankColorsSection.admin.rawValue
        }
    }

    private var sortIndex: Int32 {
        switch self {
        case .ownerHeader:
            return 0
        case .ownerPreview:
            return 1
        case .ownerColor:
            return 2
        case .adminHeader:
            return 3
        case .adminPreview:
            return 4
        case .adminColor:
            return 5
        case .footer:
            return 6
        }
    }

    // Position and identity are separate here, which they usually are not.
    //
    // The preview is a real message bubble, and a bubble reuses the header it already laid out —
    // rank tag and all — when the list merely updates its row. So picking a colour changed the entry
    // but redrew nothing, and the new colour only appeared on the next visit to the screen. Giving
    // the preview rows an identity that carries the colour makes the list replace the row instead of
    // updating it: a fresh node has nothing cached to reuse. The ranges are far apart so a colour can
    // never collide with another row's id, and `sortIndex` keeps the order fixed.
    var stableId: Int32 {
        switch self {
        case let .ownerPreview(_, _, color):
            return 1_000_000 + (Int32(truncatingIfNeeded: color ?? -1) & 0xFFFF)
        case let .adminPreview(_, _, color):
            return 2_000_000 + (Int32(truncatingIfNeeded: color ?? -1) & 0xFFFF)
        default:
            return self.sortIndex
        }
    }

    static func <(lhs: PatchgramRankColorsEntry, rhs: PatchgramRankColorsEntry) -> Bool {
        return lhs.sortIndex < rhs.sortIndex
    }

    static func ==(lhs: PatchgramRankColorsEntry, rhs: PatchgramRankColorsEntry) -> Bool {
        switch (lhs, rhs) {
        case (.ownerHeader, .ownerHeader), (.adminHeader, .adminHeader), (.footer, .footer):
            return true
        case let (.ownerPreview(lData, lPeer, lColor), .ownerPreview(rData, rPeer, rColor)),
             let (.adminPreview(lData, lPeer, lColor), .adminPreview(rData, rPeer, rColor)):
            // The colour is part of the identity even though the preview item does not take it: it
            // is read from the runtime mirror while the bubble lays itself out, so the entry has to
            // change for the list to re-run that layout.
            return lData.theme === rData.theme && lData.chatWallpaper == rData.chatWallpaper && lPeer == rPeer && lColor == rColor
        case let (.ownerColor(lTheme, lValue), .ownerColor(rTheme, rValue)),
             let (.adminColor(lTheme, lValue), .adminColor(rTheme, rValue)):
            return lTheme === rTheme && lValue == rValue
        default:
            return false
        }
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramRankColorsArguments
        switch self {
        case .ownerHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("OWNER TAG"), sectionId: self.section)
        case let .ownerPreview(data, peer, _):
            return patchgramRankPreviewItem(context: arguments.context, data: data, peer: peer, rank: data.strings.Conversation_Owner, rankRole: .creator, sectionId: self.section)
        case let .ownerColor(theme, value):
            return PatchgramColorSwatchItem(theme: theme, title: patchgramLocalized("Tag color"), defaultColor: patchgramDefaultOwnerRankColor, value: value, sectionId: self.section, updated: { newValue in
                arguments.updateOwnerColor(newValue)
            }, openCustom: {
                arguments.openOwnerCustomColor()
            })
        case .adminHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("ADMIN TAG"), sectionId: self.section)
        case let .adminPreview(data, peer, _):
            return patchgramRankPreviewItem(context: arguments.context, data: data, peer: peer, rank: data.strings.Conversation_Admin, rankRole: .admin, sectionId: self.section)
        case let .adminColor(theme, value):
            return PatchgramColorSwatchItem(theme: theme, title: patchgramLocalized("Tag color"), defaultColor: patchgramDefaultAdminRankColor, value: value, sectionId: self.section, updated: { newValue in
                arguments.updateAdminColor(newValue)
            }, openCustom: {
                arguments.openAdminCustomColor()
            })
        case .footer:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("The colors are used everywhere a rank is shown — in chats, in member and administrator lists, and on the profile.")), sectionId: self.section)
        }
    }
}

private func patchgramRankPreviewItem(context: AccountContext, data: PresentationData, peer: EnginePeer, rank: String, rankRole: ChatRankInfoScreenRole, sectionId: ItemListSectionId) -> ListViewItem {
    return context.sharedContext.makeChatRankPreviewItem(context: context, peer: peer, rank: rank, rankRole: rankRole, theme: data.theme, strings: data.strings, wallpaper: data.chatWallpaper, fontSize: data.chatFontSize, chatBubbleCorners: data.chatBubbleCorners, dateTimeFormat: data.dateTimeFormat, nameOrder: data.nameDisplayOrder, sectionId: sectionId)
}

public func patchgramRankColorsController(context: AccountContext) -> ViewController {
    let updateSettings: (@escaping (PatchgramSettings) -> PatchgramSettings) -> Void = { f in
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, f).start()
    }

    // The runtime mirror is what the rendering stack reads, and the settings write is asynchronous,
    // so it is set first — otherwise the preview below the swatches would lag one tap behind.
    let updateOwnerColor: (Int32?) -> Void = { value in
        PatchgramRuntime.ownerRankColor = value.map(Int64.init) ?? -1
        updateSettings { $0.withUpdatedOwnerRankColor(value) }
    }
    let updateAdminColor: (Int32?) -> Void = { value in
        PatchgramRuntime.adminRankColor = value.map(Int64.init) ?? -1
        updateSettings { $0.withUpdatedAdminRankColor(value) }
    }
    var presentColorPickerImpl: ((Int32?, @escaping (Int32) -> Void) -> Void)?

    let arguments = PatchgramRankColorsArguments(
        context: context,
        updateOwnerColor: updateOwnerColor,
        openOwnerCustomColor: {
            let current: Int32? = PatchgramRuntime.ownerRankColor >= 0 ? Int32(PatchgramRuntime.ownerRankColor) : nil
            presentColorPickerImpl?(current, updateOwnerColor)
        },
        updateAdminColor: updateAdminColor,
        openAdminCustomColor: {
            let current: Int32? = PatchgramRuntime.adminRankColor >= 0 ? Int32(PatchgramRuntime.adminRankColor) : nil
            presentColorPickerImpl?(current, updateAdminColor)
        }
    )

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager),
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
    )
    |> deliverOnMainQueue
    |> map { presentationData, sharedData, accountPeer -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData

        var entries: [PatchgramRankColorsEntry] = []
        entries.append(.ownerHeader)
        // The preview borrows the account's own name and avatar, the way the rank editor does; until
        // the peer is loaded there is nothing to draw a bubble around, so the swatches stand alone.
        if let accountPeer {
            entries.append(.ownerPreview(presentationData, accountPeer, settings.ownerRankColor))
        }
        entries.append(.ownerColor(presentationData.theme, settings.ownerRankColor))
        entries.append(.adminHeader)
        if let accountPeer {
            entries.append(.adminPreview(presentationData, accountPeer, settings.adminRankColor))
        }
        entries.append(.adminColor(presentationData.theme, settings.adminRankColor))
        entries.append(.footer)

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Rank Colors")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: false)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    presentColorPickerImpl = { [weak controller] current, onSelect in
        guard let controller else {
            return
        }
        presentPatchgramColorPicker(from: controller, current: current, onSelect: onSelect)
    }
    return controller
}
