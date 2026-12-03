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

// Patchgram → Appearance → Settings menu.
//
// Which rows the stock settings screen shows, and which of the recommended folders the Chat Folders
// screen offers. Everything is on until switched off: `PatchgramSettings.hiddenSettingsRows` is a
// list of exceptions, so a row Telegram adds later appears on its own rather than waiting to be
// registered here.
//
// The rows carry their original icons and their original titles — this screen is a mirror of the
// one it governs, and a row renamed by a translation is renamed here too.

private struct PatchgramSettingsMenuRow {
    let id: String
    let title: String
    let icon: UIImage?
}

private func patchgramSettingsMenuRows(presentationData: PresentationData) -> [PatchgramSettingsMenuRow] {
    let strings = presentationData.strings
    let theme = presentationData.theme
    return [
        // Buttons in this screen's own header rather than rows in its list: Search, the QR code
        // on the left, and Edit on the right. They have no settings-row icon of their own — the QR one
        // borrows the button's glyph, Edit has none to borrow.
        // The glyph itself, not the navigation resource: that one is tinted white for a dark
        // circular button and vanishes into a light list.
        PatchgramSettingsMenuRow(id: "qrCode", title: strings.PeerInfo_QRCode_Title, icon: UIImage(bundleImageName: "Settings/QrIcon")),
        PatchgramSettingsMenuRow(id: "search", title: patchgramLocalized("Search"), icon: UIImage(bundleImageName: "Chat List/SearchIcon")),
        PatchgramSettingsMenuRow(id: "editProfile", title: strings.Common_Edit, icon: nil),
        PatchgramSettingsMenuRow(id: "emojiStatus", title: strings.PeerInfo_SetEmojiStatus, icon: UIImage(bundleImageName: "Settings/SetEmojiStatus")),
        PatchgramSettingsMenuRow(id: "profileColor", title: strings.PeerInfo_ChangeProfileColor, icon: UIImage(bundleImageName: "Premium/BoostPerk/CoverColor")),
        PatchgramSettingsMenuRow(id: "avatar", title: strings.Settings_SetProfilePhotoOrVideo, icon: UIImage(bundleImageName: "Settings/SetAvatar")),
        PatchgramSettingsMenuRow(id: "username", title: strings.Settings_SetUsername, icon: UIImage(bundleImageName: "Settings/SetUsername")),
        PatchgramSettingsMenuRow(id: "myProfile", title: strings.Settings_MyProfile, icon: PresentationResourcesSettings.myProfile),
        PatchgramSettingsMenuRow(id: "money", title: patchgramLocalized("Money"), icon: PresentationResourcesSettings.money),
        PatchgramSettingsMenuRow(id: "proxy", title: strings.Settings_Proxy, icon: PresentationResourcesSettings.proxy),
        PatchgramSettingsMenuRow(id: "savedMessages", title: strings.Settings_SavedMessages, icon: PresentationResourcesSettings.savedMessages),
        PatchgramSettingsMenuRow(id: "contacts", title: strings.Contacts_Title, icon: PresentationResourcesSettings.contacts),
        PatchgramSettingsMenuRow(id: "recentCalls", title: strings.CallSettings_RecentCalls, icon: PresentationResourcesSettings.recentCalls),
        PatchgramSettingsMenuRow(id: "devices", title: strings.Settings_Devices, icon: PresentationResourcesSettings.devices),
        PatchgramSettingsMenuRow(id: "chatFolders", title: strings.Settings_ChatFolders, icon: PresentationResourcesSettings.chatFolders),
        PatchgramSettingsMenuRow(id: "notifications", title: strings.Settings_NotificationsAndSounds, icon: PresentationResourcesSettings.notifications),
        PatchgramSettingsMenuRow(id: "privacy", title: strings.Settings_PrivacySettings, icon: PresentationResourcesSettings.security),
        PatchgramSettingsMenuRow(id: "dataAndStorage", title: strings.Settings_ChatSettings, icon: PresentationResourcesSettings.dataAndStorage),
        PatchgramSettingsMenuRow(id: "appearance", title: strings.Settings_Appearance, icon: PresentationResourcesSettings.appearance),
        PatchgramSettingsMenuRow(id: "powerSaving", title: strings.Settings_PowerSaving, icon: PresentationResourcesSettings.powerSaving),
        PatchgramSettingsMenuRow(id: "language", title: strings.Settings_AppLanguage, icon: PresentationResourcesSettings.language),
        PatchgramSettingsMenuRow(id: "premium", title: strings.Settings_Premium, icon: PresentationResourcesSettings.premium),
        PatchgramSettingsMenuRow(id: "stars", title: strings.Settings_Stars, icon: PresentationResourcesSettings.stars),
        PatchgramSettingsMenuRow(id: "ton", title: strings.Settings_MyTon, icon: PresentationResourcesSettings.ton),
        PatchgramSettingsMenuRow(id: "business", title: strings.Settings_Business, icon: PresentationResourcesSettings.business),
        PatchgramSettingsMenuRow(id: "sendGift", title: strings.Settings_SendGift, icon: PresentationResourcesSettings.premiumGift),
        PatchgramSettingsMenuRow(id: "passport", title: strings.Settings_Passport, icon: PresentationResourcesSettings.passport),
        PatchgramSettingsMenuRow(id: "watch", title: strings.Settings_AppleWatch, icon: PresentationResourcesSettings.watch),
        PatchgramSettingsMenuRow(id: "support", title: strings.Settings_Support, icon: PresentationResourcesSettings.support),
        PatchgramSettingsMenuRow(id: "faq", title: strings.Settings_FAQ, icon: PresentationResourcesSettings.faq),
        PatchgramSettingsMenuRow(id: "tips", title: strings.Settings_Tips, icon: PresentationResourcesSettings.tips),
        PatchgramSettingsMenuRow(id: "patchgramFeatures", title: patchgramLocalized("Patchgram Features"), icon: PresentationResourcesSettings.tips)
    ].map { row in
        // The theme-tinted resources above are already sized for a list row; the bundle images are
        // not tinted by the resource layer, so they get the list accent here.
        if row.icon != nil, row.id == "qrCode" || row.id == "search" || row.id == "emojiStatus" || row.id == "profileColor" || row.id == "avatar" || row.id == "username" {
            return PatchgramSettingsMenuRow(id: row.id, title: row.title, icon: generateTintedImage(image: row.icon, color: theme.list.itemAccentColor))
        }
        return row
    }
}

private final class PatchgramSettingsMenuArguments {
    let updateRow: (String, Bool) -> Void

    init(updateRow: @escaping (String, Bool) -> Void) {
        self.updateRow = updateRow
    }
}

private enum PatchgramSettingsMenuSection: Int32 {
    case settings
    case folders
    case profile
}

private enum PatchgramSettingsMenuEntry: ItemListNodeEntry {
    case settingsHeader
    case settingsRow(index: Int, id: String, title: String, icon: UIImage?, value: Bool, enabled: Bool)
    case settingsFooter
    case foldersHeader
    case folderRow(index: Int, id: String, title: String, value: Bool)
    case foldersFooter
    case profileHeader
    case profileDescriptions(Bool)
    case profileFooter

    var section: ItemListSectionId {
        switch self {
        case .settingsHeader, .settingsRow, .settingsFooter:
            return PatchgramSettingsMenuSection.settings.rawValue
        case .foldersHeader, .folderRow, .foldersFooter:
            return PatchgramSettingsMenuSection.folders.rawValue
        case .profileHeader, .profileDescriptions, .profileFooter:
            return PatchgramSettingsMenuSection.profile.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .settingsHeader:
            return 0
        case let .settingsRow(index, _, _, _, _, _):
            return 1 + Int32(index)
        case .settingsFooter:
            return 1000
        case .foldersHeader:
            return 1001
        case let .folderRow(index, _, _, _):
            return 1002 + Int32(index)
        case .foldersFooter:
            return 2000
        case .profileHeader:
            return 2004
        case .profileDescriptions:
            return 2005
        case .profileFooter:
            return 2006
        }
    }

    static func <(lhs: PatchgramSettingsMenuEntry, rhs: PatchgramSettingsMenuEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    static func ==(lhs: PatchgramSettingsMenuEntry, rhs: PatchgramSettingsMenuEntry) -> Bool {
        switch (lhs, rhs) {
        case (.settingsHeader, .settingsHeader), (.settingsFooter, .settingsFooter),
             (.foldersHeader, .foldersHeader), (.foldersFooter, .foldersFooter),
             (.profileHeader, .profileHeader), (.profileFooter, .profileFooter):
            return true
        case let (.profileDescriptions(lhsValue), .profileDescriptions(rhsValue)):
            return lhsValue == rhsValue
        case let (.settingsRow(lhsIndex, lhsId, lhsTitle, _, lhsValue, lhsEnabled), .settingsRow(rhsIndex, rhsId, rhsTitle, _, rhsValue, rhsEnabled)):
            return lhsIndex == rhsIndex && lhsId == rhsId && lhsTitle == rhsTitle && lhsValue == rhsValue && lhsEnabled == rhsEnabled
        case let (.folderRow(lhsIndex, lhsId, lhsTitle, lhsValue), .folderRow(rhsIndex, rhsId, rhsTitle, rhsValue)):
            return lhsIndex == rhsIndex && lhsId == rhsId && lhsTitle == rhsTitle && lhsValue == rhsValue
        default:
            return false
        }
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramSettingsMenuArguments
        switch self {
        case .settingsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("SETTINGS"), sectionId: self.section)
        case let .settingsRow(_, id, title, icon, value, enabled):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: icon, title: title, value: value, enabled: enabled, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateRow(id, value)
            })
        case .settingsFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Choose which rows the Telegram settings screen shows. The Patchgram row cannot be switched off from here.")), sectionId: self.section)
        case .foldersHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("FOLDERS"), sectionId: self.section)
        case let .folderRow(_, id, title, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateRow(id, value)
            })
        case .foldersFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Recommended folders offered on the Chat Folders screen. Folders you have already created are not affected.")), sectionId: self.section)
        case .profileHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("PROFILE"), sectionId: self.section)
        case let .profileDescriptions(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Descriptions"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateRow("profile.descriptions", value)
            })
        case .profileFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("The explanatory lines under the fields on the profile editing and colour screens.")), sectionId: self.section)
        }
    }
}

public func patchgramSettingsMenuController(context: AccountContext) -> ViewController {
    let arguments = PatchgramSettingsMenuArguments(updateRow: { id, value in
        guard id != "money" || !PatchgramRuntime.disablePaidVisualsMoney else { return }
        // The stored set lists what is hidden, so an enabled switch means "not in the set".
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedSettingsRowHidden(id, !value) }).start()
    })

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager)
    )
    |> deliverOnMainQueue
    |> map { presentationData, sharedData -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData
        patchgramSetMenuLanguage(settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode))

        var entries: [PatchgramSettingsMenuEntry] = []
        entries.append(.settingsHeader)
        for (index, row) in patchgramSettingsMenuRows(presentationData: presentationData).enumerated() {
            entries.append(.settingsRow(index: index, id: row.id, title: row.title, icon: row.icon, value: !settings.hiddenSettingsRows.contains(row.id), enabled: row.id != "money" || !(settings.disableAllPaidVisuals && settings.disablePaidVisualsMoney)))
        }
        entries.append(.settingsFooter)

        entries.append(.foldersHeader)
        entries.append(.folderRow(index: 0, id: "folders.unread", title: presentationData.strings.ChatListFolder_NameUnread, value: !settings.hiddenSettingsRows.contains("folders.unread")))
        entries.append(.folderRow(index: 1, id: "folders.personal", title: presentationData.strings.ChatListFolder_CategoryContacts, value: !settings.hiddenSettingsRows.contains("folders.personal")))
        entries.append(.foldersFooter)

        entries.append(.profileHeader)
        entries.append(.profileDescriptions(!settings.hiddenSettingsRows.contains("profile.descriptions")))
        entries.append(.profileFooter)

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Settings menu")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: patchgramLocalizedEntries(entries, language: settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode)), style: .blocks, animateChanges: false)

        return (controllerState, (listState, arguments))
    }

    return ItemListController(context: context, state: signal)
}
