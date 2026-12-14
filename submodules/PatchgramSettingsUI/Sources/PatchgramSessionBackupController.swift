import Foundation
import TextFormat
import UIKit
import Display
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import ItemListPeerItem
import PresentationDataUtils
import AccountContext
import AlertUI
import OverlayStatusController
import PatchgramDesignCore
import UndoUI

// Patchgram: Accounts → Session Backup.
//
// Saves the logged-in accounts' records into the keychain as synchronizable items and restores
// them from there — the working half lives in TelegramCore (`PatchgramSessionBackup.swift`),
// because the login screen offers the same restore before any context exists. This screen is the
// premium-facing management surface: back up, restore, inspect, delete.

private final class PatchgramSessionBackupArguments {
    let context: AccountContext
    let backupNow: () -> Void
    let restore: () -> Void
    let deleteAll: () -> Void
    let deleteOne: (Int64, String) -> Void
    let setPeerIdWithRevealedOptions: (EnginePeer.Id?, EnginePeer.Id?) -> Void

    init(context: AccountContext, backupNow: @escaping () -> Void, restore: @escaping () -> Void, deleteAll: @escaping () -> Void, deleteOne: @escaping (Int64, String) -> Void, setPeerIdWithRevealedOptions: @escaping (EnginePeer.Id?, EnginePeer.Id?) -> Void) {
        self.context = context
        self.backupNow = backupNow
        self.restore = restore
        self.deleteAll = deleteAll
        self.deleteOne = deleteOne
        self.setPeerIdWithRevealedOptions = setPeerIdWithRevealedOptions
    }
}

private struct PatchgramSessionBackupState: Equatable {
    var peerIdWithRevealedOptions: EnginePeer.Id?
}

private enum PatchgramSessionBackupSection: Int32 {
    case actions
    case sessions
}

private enum PatchgramSessionBackupEntry: ItemListNodeEntry {
    case backupNow
    case restore
    case deleteAll
    case actionsFooter
    case sessionsHeader
    // date/name/logged-in state are all part of the content: a row must re-render when its backup
    // is refreshed, which is what makes them part of equality rather than derived at render time.
    // `peer` is the real account peer when that account is signed in here (so the row draws its
    // photo) and a stand-in carrying the backed-up name otherwise — a backup outlives the login it
    // came from, and there is no photo left to draw for one whose account is gone.
    case session(index: Int32, peer: EnginePeer, title: String, subtitle: String, isLoggedIn: Bool, revealed: Bool)

    var section: ItemListSectionId {
        switch self {
        case .backupNow, .restore, .deleteAll, .actionsFooter:
            return PatchgramSessionBackupSection.actions.rawValue
        case .sessionsHeader, .session:
            return PatchgramSessionBackupSection.sessions.rawValue
        }
    }

    var stableId: Int64 {
        switch self {
        case .backupNow:
            return 0
        case .restore:
            return 1
        case .deleteAll:
            return 2
        case .actionsFooter:
            return 3
        case .sessionsHeader:
            return 4
        case let .session(_, peer, _, _, _, _):
            return 100 + peer.id.toInt64()
        }
    }

    private var sortIndex: Int64 {
        switch self {
        case let .session(index, _, _, _, _, _):
            return 100 + Int64(index)
        default:
            return self.stableId
        }
    }

    static func <(lhs: PatchgramSessionBackupEntry, rhs: PatchgramSessionBackupEntry) -> Bool {
        return lhs.sortIndex < rhs.sortIndex
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramSessionBackupArguments
        switch self {
        case .backupNow:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Back Up Sessions"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.backupNow()
            })
        case .restore:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Restore Sessions"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.restore()
            })
        case .deleteAll:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Delete All Backups"), kind: .destructive, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.deleteAll()
            })
        case .actionsFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Sessions are stored in the keychain and survive deleting the app. With iCloud Keychain enabled they follow you to a new device, where the login screen offers to restore them. Keep backups up to date: a session revoked or re-keyed after its backup cannot be restored.")), sectionId: self.section)
        case .sessionsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("BACKED UP SESSIONS"), sectionId: self.section)
        case let .session(_, peer, title, subtitle, isLoggedIn, revealed):
            // Deleting is a swipe, never a tap: the row used to delete on touch, which put a
            // destructive action under the one gesture a list row invites.
            return ItemListPeerItem(
                presentationData: presentationData,
                systemStyle: .glass,
                dateTimeFormat: PresentationDateTimeFormat(),
                nameDisplayOrder: presentationData.nameDisplayOrder,
                context: arguments.context,
                peer: peer,
                height: .peerList,
                aliasHandling: .standard,
                nameColor: .primary,
                presence: nil,
                text: .text(isLoggedIn ? patchgramLocalized("logged in") : subtitle, .secondary),
                label: .none,
                editing: ItemListPeerItemEditing(editable: true, editing: false, revealed: revealed),
                revealOptions: ItemListPeerItemRevealOptions(options: [ItemListPeerItemRevealOption(type: .destructive, title: presentationData.strings.Common_Delete, action: {
                    arguments.deleteOne(peer.id.toInt64(), title)
                })]),
                switchValue: nil,
                enabled: true,
                selectable: false,
                sectionId: self.section,
                action: nil,
                setPeerIdWithRevealedOptions: { lhs, rhs in
                    arguments.setPeerIdWithRevealedOptions(lhs, rhs)
                },
                removePeer: { _ in
                    arguments.deleteOne(peer.id.toInt64(), title)
                }
            )
        }
    }
}

/// The peer a backup's row draws. A signed-in account lends its own — photo, name and all. For the
/// rest there is nothing left to look up, so the backed-up name is wrapped in a stand-in user whose
/// id is the one the backup was filed under: the avatar then falls back to initials in the colour
/// that id derives, which is what the account itself showed before its photo loaded. The leading
/// "@" of a stored username is dropped, or every such row would take "@" for its initial.
private func patchgramSessionBackupPeer(session: PatchgramSessionBackup, title: String, loggedInPeers: [Int64: EnginePeer]) -> EnginePeer {
    if let peer = loggedInPeers[session.internalPeerId] {
        return peer
    }
    var name = title
    if name.hasPrefix("@") {
        name.removeFirst()
    }
    return EnginePeer(TelegramUser(
        id: EnginePeer.Id(session.internalPeerId),
        accessHash: nil,
        firstName: name,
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
    ))
}

private func patchgramSessionBackupEntries(presentationData: PresentationData, sessions: [PatchgramSessionBackup], loggedInPeerIds: Set<Int64>, loggedInPeers: [Int64: EnginePeer], peerIdWithRevealedOptions: EnginePeer.Id?) -> [PatchgramSessionBackupEntry] {
    var entries: [PatchgramSessionBackupEntry] = []
    entries.append(.backupNow)
    entries.append(.restore)
    if !sessions.isEmpty {
        entries.append(.deleteAll)
    }
    entries.append(.actionsFooter)
    if !sessions.isEmpty {
        entries.append(.sessionsHeader)
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        // `.medium` is the locale's time with seconds ("Seconds in messages").
        formatter.timeStyle = timestampsShowSeconds ? .medium : .short
        var index: Int32 = 0
        for session in sessions {
            let title: String
            if let name = session.name, !name.isEmpty {
                title = name
            } else {
                title = "id \(session.userId)"
            }
            let peer = patchgramSessionBackupPeer(session: session, title: title, loggedInPeers: loggedInPeers)
            entries.append(.session(index: index, peer: peer, title: title, subtitle: formatter.string(from: session.date), isLoggedIn: loggedInPeerIds.contains(session.internalPeerId), revealed: peerIdWithRevealedOptions == peer.id))
            index += 1
        }
    }
    return entries
}

public func patchgramSessionBackupController(context: AccountContext) -> ViewController {
    var presentControllerImpl: ((ViewController) -> Void)?

    // Promise rather than ValuePromise: the backups are not Equatable, and every refresh should
    // re-render anyway.
    let sessionsPromise = Promise<[PatchgramSessionBackup]>(patchgramBackedUpSessions())

    let statePromise = ValuePromise(PatchgramSessionBackupState(), ignoreRepeated: true)
    let stateValue = Atomic(value: PatchgramSessionBackupState())
    let updateState: ((PatchgramSessionBackupState) -> PatchgramSessionBackupState) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }

    let arguments = PatchgramSessionBackupArguments(
        context: context,
        backupNow: {
            guard PatchgramRuntime.hasPremiumFeature(.accounts) else {
                return
            }
            let _ = (context.sharedContext.activeAccountsWithInfo
            |> take(1)
            |> mapToSignal { _, accounts -> Signal<Int, NoError> in
                var names: [Int64: String] = [:]
                for info in accounts {
                    if let username = info.peer.addressName, !username.isEmpty {
                        names[info.peer.id.toInt64()] = "@\(username)"
                    } else {
                        names[info.peer.id.toInt64()] = info.peer.debugDisplayTitle
                    }
                }
                return patchgramBackupSessions(accountManager: context.sharedContext.accountManager, names: names)
            }
            |> deliverOnMainQueue).start(next: { count in
                sessionsPromise.set(.single(patchgramBackedUpSessions()))
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                presentControllerImpl?(UndoOverlayController(presentationData: presentationData, content: .succeed(text: patchgramLocalizedFormat("Backed up %d session(s)", count), timeout: nil, customUndoText: nil), elevatedLayout: false, action: { _ in return false }))
            })
        },
        restore: {
            let progress = OverlayStatusController(theme: context.sharedContext.currentPresentationData.with { $0 }.theme, type: .loading(cancelled: nil))
            presentControllerImpl?(progress)
            let _ = (patchgramRestoreSessions(accountManager: context.sharedContext.accountManager, networkArguments: context.sharedContext.networkArguments)
            |> deliverOnMainQueue).start(next: { count in
                progress.dismiss()
                sessionsPromise.set(.single(patchgramBackedUpSessions()))
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                guard count > 0 else {
                    presentControllerImpl?(textAlertController(context: context, title: nil, text: patchgramLocalized("No new sessions could be restored. Check your connection or sign in again."), actions: [
                        TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})
                    ]))
                    return
                }
                presentControllerImpl?(UndoOverlayController(presentationData: presentationData, content: .succeed(text: patchgramLocalizedFormat("Restored %d session(s)", count), timeout: nil, customUndoText: nil), elevatedLayout: false, action: { _ in return false }))
            })
        },
        deleteAll: {
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            presentControllerImpl?(textAlertController(context: context, title: patchgramLocalized("Delete All Backups"), text: patchgramLocalized("The backed up sessions will be removed from the keychain on every device using this iCloud. Logged-in accounts are not affected."), actions: [
                TextAlertAction(type: .destructiveAction, title: presentationData.strings.Common_Delete, action: {
                    try? PatchgramSessionBackupKeychain.shared.deleteAllSessions()
                    sessionsPromise.set(.single(patchgramBackedUpSessions()))
                }),
                TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_Cancel, action: {})
            ]))
        },
        deleteOne: { peerId, title in
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            // Both endings put the swipe away: confirming removes the row, cancelling leaves one
            // that would otherwise stay open with its Delete showing.
            let closeRevealed: () -> Void = {
                updateState { state in
                    var state = state
                    state.peerIdWithRevealedOptions = nil
                    return state
                }
            }
            presentControllerImpl?(textAlertController(context: context, title: patchgramLocalized("Delete Backup"), text: patchgramLocalizedFormat("Remove the backup of %@? The logged-in account is not affected.", title), actions: [
                TextAlertAction(type: .destructiveAction, title: presentationData.strings.Common_Delete, action: {
                    try? PatchgramSessionBackupKeychain.shared.deleteSession(for: "\(peerId)")
                    sessionsPromise.set(.single(patchgramBackedUpSessions()))
                    closeRevealed()
                }),
                TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_Cancel, action: {
                    closeRevealed()
                })
            ]))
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

    let loggedInPeerIds: Signal<Set<Int64>, NoError> = context.sharedContext.accountManager.accountRecords()
    |> map { view -> Set<Int64> in
        var result = Set<Int64>()
        for record in view.records {
            var isLoggedOut = false
            var peerId: Int64 = 0
            for attribute in record.attributes {
                if case .loggedOut = attribute {
                    isLoggedOut = true
                } else if case let .backupData(backupData) = attribute {
                    peerId = backupData.data?.peerId ?? 0
                }
            }
            if !isLoggedOut && peerId != 0 {
                result.insert(peerId)
            }
        }
        return result
    }
    |> distinctUntilChanged

    // Only for the avatars: the "logged in" label keeps reading the account records above, which
    // also account for records this list does not surface.
    let loggedInPeers: Signal<[Int64: EnginePeer], NoError> = context.sharedContext.activeAccountsWithInfo
    |> map { _, accounts -> [Int64: EnginePeer] in
        var result: [Int64: EnginePeer] = [:]
        for info in accounts {
            result[info.peer.id.toInt64()] = info.peer
        }
        return result
    }
    |> distinctUntilChanged

    let signal = combineLatest(context.sharedContext.presentationData, sessionsPromise.get(), loggedInPeerIds, loggedInPeers, statePromise.get())
    |> map { presentationData, sessions, loggedInPeerIds, loggedInPeers, state -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Accounts Backup")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: patchgramSessionBackupEntries(presentationData: presentationData, sessions: sessions, loggedInPeerIds: loggedInPeerIds, loggedInPeers: loggedInPeers, peerIdWithRevealedOptions: state.peerIdWithRevealedOptions), style: .blocks)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    return controller
}
