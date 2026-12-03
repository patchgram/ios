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
import ItemListPeerItem
import AccountUtils
import PatchgramDesignCore

// Patchgram → Accounts → Notifications.
//
// One switch per signed-in account. Off means the account's push token is not registered, so the
// server has nowhere to deliver to and sends nothing for it — the account itself stays signed in,
// keeps its chats and still shows its unread counts when the app is open. That is the difference
// between this and muting: muting asks the server to stay quiet about particular chats, this stops
// the delivery route for the whole account.
//
// It is deliberately not possible to switch off every account at once here; the last one on stays
// on, so a user cannot silence the app entirely from a screen that does not say it would.

private final class PatchgramAccountNotificationsArguments {
    let context: AccountContext
    let updateAccount: (EnginePeer.Id, Bool) -> Void
    let updateHideAccountName: (Bool) -> Void

    init(context: AccountContext, updateAccount: @escaping (EnginePeer.Id, Bool) -> Void, updateHideAccountName: @escaping (Bool) -> Void) {
        self.context = context
        self.updateAccount = updateAccount
        self.updateHideAccountName = updateHideAccountName
    }
}

private enum PatchgramAccountNotificationsSection: Int32 {
    case privacy
    case accounts
}

private enum PatchgramAccountNotificationsEntry: ItemListNodeEntry {
    case hideAccountName(Bool)
    case hideAccountNameInfo
    case header
    case account(index: Int, account: Account, peer: EnginePeer, value: Bool, enabled: Bool)
    case footer

    var section: ItemListSectionId {
        switch self {
        case .hideAccountName, .hideAccountNameInfo:
            return PatchgramAccountNotificationsSection.privacy.rawValue
        case .header, .account, .footer:
            return PatchgramAccountNotificationsSection.accounts.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .hideAccountName:
            return -2
        case .hideAccountNameInfo:
            return -1
        case .header:
            return 0
        case let .account(index, _, _, _, _):
            return 1 + Int32(index)
        case .footer:
            return 1000
        }
    }

    static func <(lhs: PatchgramAccountNotificationsEntry, rhs: PatchgramAccountNotificationsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    static func ==(lhs: PatchgramAccountNotificationsEntry, rhs: PatchgramAccountNotificationsEntry) -> Bool {
        switch (lhs, rhs) {
        case let (.hideAccountName(lhsValue), .hideAccountName(rhsValue)):
            return lhsValue == rhsValue
        case (.hideAccountNameInfo, .hideAccountNameInfo), (.header, .header), (.footer, .footer):
            return true
        case let (.account(lhsIndex, lhsAccount, lhsPeer, lhsValue, lhsEnabled), .account(rhsIndex, rhsAccount, rhsPeer, rhsValue, rhsEnabled)):
            return lhsIndex == rhsIndex && lhsAccount.id == rhsAccount.id && lhsPeer == rhsPeer && lhsValue == rhsValue && lhsEnabled == rhsEnabled
        default:
            return false
        }
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramAccountNotificationsArguments
        switch self {
        case let .hideAccountName(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Hide account name"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateHideAccountName)
        case .hideAccountNameInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Hide the destination account name in notifications. Sender and chat names remain visible.")), sectionId: self.section)
        case .header:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("ACCOUNTS"), sectionId: self.section)
        case let .account(_, account, peer, value, enabled):
            return ItemListPeerItem(
                presentationData: presentationData,
                systemStyle: .glass,
                dateTimeFormat: PresentationDateTimeFormat(),
                nameDisplayOrder: .firstLast,
                context: arguments.context.sharedContext.makeTempAccountContext(account: account),
                peer: peer,
                height: .generic,
                aliasHandling: .standard,
                nameStyle: .plain,
                presence: nil,
                text: .none,
                label: .none,
                editing: ItemListPeerItemEditing(editable: false, editing: false, revealed: false),
                revealOptions: nil,
                switchValue: ItemListPeerItemSwitch(value: value, style: .standard, isEnabled: enabled),
                enabled: true,
                selectable: true,
                sectionId: self.section,
                action: {
                    guard enabled || !value else {
                        return
                    }
                    arguments.updateAccount(peer.id, !value)
                },
                setPeerIdWithRevealedOptions: { _, _ in },
                removePeer: { _ in },
                // The switch reports its own flips through here. Without it only a tap on the row
                // saved anything: the knob moved, nothing was written, and the row came back as it
                // was the next time the screen was built.
                toggleUpdated: { updatedValue in
                    guard enabled || !value else {
                        return
                    }
                    arguments.updateAccount(peer.id, updatedValue)
                }
            )
        case .footer:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("An account switched off receives no notifications at all: it is left out of the push registration, so nothing is sent for it. It stays signed in, and its unread counts are still there when you open the app.")), sectionId: self.section)
        }
    }
}

public func patchgramAccountNotificationsController(context: AccountContext) -> ViewController {
    let arguments = PatchgramAccountNotificationsArguments(context: context, updateAccount: { peerId, enabled in
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
            return settings.withUpdatedAccountNotificationsDisabled(peerId.id._internalGetInt64Value(), !enabled)
        }).start()
    }, updateHideAccountName: { value in
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
            var settings = settings
            settings.hideNotificationAccountName = value
            return settings
        }).start()
    })

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager),
        activeAccountsAndPeers(context: context, includePrimary: true)
    )
    |> deliverOnMainQueue
    |> map { presentationData, sharedData, accounts -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData
        patchgramSetMenuLanguage(settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode))

        let enabledCount = accounts.1.filter({ !settings.notificationsDisabledAccounts.contains($0.1.id.id._internalGetInt64Value()) }).count

        var entries: [PatchgramAccountNotificationsEntry] = []
        entries.append(.hideAccountName(settings.hideNotificationAccountName))
        entries.append(.hideAccountNameInfo)
        entries.append(.header)
        for (index, entry) in accounts.1.enumerated() {
            let (accountContext, peer, _) = entry
            let value = !settings.notificationsDisabledAccounts.contains(peer.id.id._internalGetInt64Value())
            // The last account still receiving notifications cannot be switched off from here.
            entries.append(.account(index: index, account: accountContext.account, peer: peer, value: value, enabled: !(value && enabledCount <= 1)))
        }
        entries.append(.footer)

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Notifications")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: patchgramLocalizedEntries(entries, language: settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode)), style: .blocks, animateChanges: false)

        return (controllerState, (listState, arguments))
    }

    return ItemListController(context: context, state: signal)
}
