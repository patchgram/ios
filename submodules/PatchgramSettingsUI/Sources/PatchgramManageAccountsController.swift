import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramPresentationData
import ItemListUI
import PresentationDataUtils
import AccountContext
import AccountUtils
import ItemListPeerItem
import AlertUI
import ContextUI
import TelegramUIPreferences
import PatchgramPreferences
import PatchgramLegacyUI

// Patchgram: "Manage List Accounts" — lists every account in the client, lets you add accounts and
// delete a multi-selection either locally (keys only) or globally (server log out), each behind a
// confirmation alert.

private struct PatchgramManageAccountsState: Equatable {
    var editing: Bool = false
    var selectedIds: Set<AccountRecordId> = Set()
}

private final class PatchgramManageAccountContextReferenceContentSource: ContextReferenceContentSource {
    private let sourceView: UIView

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: UIScreen.main.bounds, insets: UIEdgeInsets(top: -4.0, left: 0.0, bottom: -4.0, right: 0.0))
    }
}

private final class PatchgramManageAccountsArguments {
    let context: AccountContext
    let accountTapped: (AccountRecordId) -> Void
    let accountContextAction: (AccountRecordId, PatchgramAccountHiding?, ASDisplayNode, ContextGesture?) -> Void
    let addProduction: () -> Void
    let addTest: () -> Void
    let addFromSession: () -> Void
    let updateHideSessionFileFeatures: (Bool) -> Void
    let deleteSelected: () -> Void
    let hideSelected: () -> Void

    init(context: AccountContext, accountTapped: @escaping (AccountRecordId) -> Void, accountContextAction: @escaping (AccountRecordId, PatchgramAccountHiding?, ASDisplayNode, ContextGesture?) -> Void, addProduction: @escaping () -> Void, addTest: @escaping () -> Void, addFromSession: @escaping () -> Void, updateHideSessionFileFeatures: @escaping (Bool) -> Void, deleteSelected: @escaping () -> Void, hideSelected: @escaping () -> Void) {
        self.context = context
        self.accountTapped = accountTapped
        self.accountContextAction = accountContextAction
        self.addProduction = addProduction
        self.addTest = addTest
        self.addFromSession = addFromSession
        self.updateHideSessionFileFeatures = updateHideSessionFileFeatures
        self.deleteSelected = deleteSelected
        self.hideSelected = hideSelected
    }
}

/// The two places an account can be hidden in, as the choice offers them.
private func patchgramAccountHidingTitle(_ hiding: PatchgramAccountHiding) -> String {
    switch hiding {
    case .inSettings:
        return patchgramLocalized("Only in Settings")
    case .everywhere:
        return patchgramLocalized("In Settings and Menu")
    }
}

/// An account's context menu. Where to hide it is the menu's second page, with a way back, like Add to Folder in the chat
/// list's menu.
private func patchgramAccountContextItems(hiding: PatchgramAccountHiding?, canHide: Bool, setHiding: @escaping (PatchgramAccountHiding?) -> Void, delete: @escaping () -> Void) -> [ContextMenuItem] {
    var items: [ContextMenuItem] = []
    if hiding != nil {
        items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Show Account"), icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Peer Info/ShowIcon"), color: theme.contextMenu.primaryColor)
        }, action: { _, f in
            f(.dismissWithoutContent)
            setHiding(nil)
        })))
    }
    if hiding != nil || canHide {
        items.append(.action(ContextMenuActionItem(text: patchgramLocalized(hiding != nil ? "Where Hidden" : "Hide Account"), icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Peer Info/HideIcon"), color: theme.contextMenu.primaryColor)
        }, action: { c, _ in
            var placeItems: [ContextMenuItem] = []
            placeItems.append(.action(ContextMenuActionItem(text: patchgramLocalized("Back"), icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Back"), color: theme.contextMenu.primaryColor)
            }, iconPosition: .left, action: { c, _ in
                let items = patchgramAccountContextItems(hiding: hiding, canHide: canHide, setHiding: setHiding, delete: delete)
                c?.setItems(.single(ContextController.Items(content: .list(items))), minHeight: nil, animated: true)
            })))
            placeItems.append(.separator)
            for place in PatchgramAccountHiding.allCases {
                placeItems.append(.action(ContextMenuActionItem(text: patchgramAccountHidingTitle(place), icon: { theme in
                    if place == hiding {
                        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor)
                    } else {
                        return UIImage()
                    }
                }, action: { _, f in
                    f(.dismissWithoutContent)
                    setHiding(place)
                })))
            }
            c?.setItems(.single(ContextController.Items(content: .list(placeItems))), minHeight: nil, animated: true)
        })))
    }
    items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Delete"), textColor: .destructive, icon: { theme in
        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Delete"), color: theme.contextMenu.destructiveColor)
    }, action: { _, f in
        f(.dismissWithoutContent)
        delete()
    })))
    return items
}

private enum PatchgramManageAccountsSection: Int32 {
    case accounts
    case delete
    case add
    case sessionFeatures
}

// Identity, not position: a reordered account is the same row in a new place, and a stable id built
// from its position would make the list replace every row it moved past instead of moving one.
private enum PatchgramManageAccountsEntryId: Hashable {
    case index(Int32)
    case account(Int64)
}

private enum PatchgramManageAccountsEntry: ItemListNodeEntry {
    case accountsHeader(String)
    case account(index: Int, context: AccountContext, peer: EnginePeer, recordId: AccountRecordId, selected: Bool, editing: Bool, hiding: PatchgramAccountHiding?)
    case hideSelected(count: Int, showAction: Bool)
    case deleteSelected(Int)
    case addProduction
    case addTest
    case addFromSession
    case hideSessionFileFeatures(Bool)

    var section: ItemListSectionId {
        switch self {
        case .accountsHeader, .account:
            return PatchgramManageAccountsSection.accounts.rawValue
        case .hideSelected, .deleteSelected:
            return PatchgramManageAccountsSection.delete.rawValue
        case .addProduction, .addTest, .addFromSession:
            return PatchgramManageAccountsSection.add.rawValue
        case .hideSessionFileFeatures:
            return PatchgramManageAccountsSection.sessionFeatures.rawValue
        }
    }

    var stableId: PatchgramManageAccountsEntryId {
        switch self {
        case .accountsHeader:
            return .index(0)
        case let .account(_, _, _, recordId, _, _, _):
            return .account(recordId.int64)
        case .hideSelected:
            return .index(9999)
        case .deleteSelected:
            return .index(10000)
        case .addProduction:
            return .index(10001)
        case .addTest:
            return .index(10002)
        case .addFromSession:
            return .index(10003)
        case .hideSessionFileFeatures:
            return .index(10004)
        }
    }

    var sortIndex: Int32 {
        switch self {
        case .accountsHeader:
            return 0
        case let .account(index, _, _, _, _, _, _):
            return 100 + Int32(index)
        case .hideSelected:
            return 9999
        case .deleteSelected:
            return 10000
        case .addProduction:
            return 10001
        case .addTest:
            return 10002
        case .addFromSession:
            return 10003
        case .hideSessionFileFeatures:
            return 10004
        }
    }

    static func <(lhs: PatchgramManageAccountsEntry, rhs: PatchgramManageAccountsEntry) -> Bool {
        return lhs.sortIndex < rhs.sortIndex
    }

    static func ==(lhs: PatchgramManageAccountsEntry, rhs: PatchgramManageAccountsEntry) -> Bool {
        switch lhs {
        case let .accountsHeader(text):
            if case let .accountsHeader(rText) = rhs { return rText == text } else { return false }
        case let .account(index, _, lhsPeer, recordId, selected, editing, hiding):
            if case let .account(rIndex, _, rPeer, rRecordId, rSelected, rEditing, rHiding) = rhs, index == rIndex, lhsPeer == rPeer, recordId == rRecordId, selected == rSelected, editing == rEditing, hiding == rHiding {
                return true
            }
            return false
        case let .hideSelected(count, showAction):
            if case let .hideSelected(rCount, rShowAction) = rhs, count == rCount, showAction == rShowAction { return true } else { return false }
        case let .deleteSelected(count):
            if case let .deleteSelected(rCount) = rhs { return rCount == count } else { return false }
        case .addProduction:
            if case .addProduction = rhs { return true } else { return false }
        case .addTest:
            if case .addTest = rhs { return true } else { return false }
        case .addFromSession:
            if case .addFromSession = rhs { return true } else { return false }
        case let .hideSessionFileFeatures(value):
            if case let .hideSessionFileFeatures(otherValue) = rhs { return value == otherValue } else { return false }
        }
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramManageAccountsArguments
        switch self {
        case let .accountsHeader(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .account(_, accountContext, peer, recordId, selected, editing, hiding):
            var subtitle = "\(accountContext.account.testingEnvironment ? "[T] " : "")id \(peer.id.id._internalGetInt64Value())"
            // Use addressName (resolves the active username from the multi-username list), not the legacy
            // `username` field, which is nil for peers whose handle lives only in the usernames array.
            if let username = peer.addressName, !username.isEmpty {
                subtitle += "   @\(username)"
            }
            let item = ItemListPeerItem(
                presentationData: presentationData,
                systemStyle: .glass,
                dateTimeFormat: PresentationDateTimeFormat(),
                nameDisplayOrder: presentationData.nameDisplayOrder,
                context: accountContext,
                peer: peer,
                presence: nil,
                text: .text(subtitle, .secondary),
                label: .none,
                // Edit mode keeps selection on the left and exposes a drag handle on the right.
                // The row itself remains available for selection without starting a drag.
                editing: ItemListPeerItemEditing(editable: false, editing: false, canBeReordered: editing, showsReorderControl: editing, revealed: false),
                switchValue: editing ? ItemListPeerItemSwitch(value: selected, style: .leftCheck, isEnabled: true) : nil,
                enabled: true,
                selectable: true,
                highlightable: true,
                sectionId: self.section,
                action: {
                    arguments.accountTapped(recordId)
                },
                setPeerIdWithRevealedOptions: { _, _ in },
                removePeer: { _ in },
                contextAction: editing ? nil : { node, gesture in
                    arguments.accountContextAction(recordId, hiding, node, gesture)
                }
            )
            switch hiding {
            case .none:
                break
            case .inSettings:
                item.trailingText = patchgramLocalized("Hidden in Settings")
            case .everywhere:
                item.trailingText = patchgramLocalized("Hidden Everywhere")
            }
            return item
        case let .hideSelected(count, showAction):
            let title = patchgramLocalizedFormat(showAction ? "Show in Telegram List (%d)" : "Hide from Telegram List (%d)", count)
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: title, kind: count > 0 ? .generic : .disabled, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.hideSelected()
            })
        case let .deleteSelected(count):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalizedFormat("Delete selected (%d)", count), kind: count > 0 ? .destructive : .disabled, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.deleteSelected()
            })
        case .addProduction:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Add account"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.addProduction()
            })
        case .addTest:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Add test account"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.addTest()
            })
        case .addFromSession:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Add account from .session"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.addFromSession()
            })
        case let .hideSessionFileFeatures(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramAccounts", theme: presentationData.theme), title: patchgramLocalized("Hide Session File Features"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateHideSessionFileFeatures)
        }
    }
}

extension PatchgramManageAccountsEntry: PatchgramDeepLinkEntry {
    var deepLinkEntryId: String {
        switch self {
        case .accountsHeader: return "accountsHeader"
        case .account: return "account"
        case .hideSelected: return "hideSelected"
        case .deleteSelected: return "deleteSelected"
        case .addProduction: return "addProduction"
        case .addTest: return "addTest"
        case .addFromSession: return "addFromSession"
        case .hideSessionFileFeatures: return "hideSessionFileFeatures"
        }
    }
}

func patchgramManageAccountsController(context: AccountContext, deepLinkEntry: String? = nil) -> ViewController {
    let deepLinkFocus = deepLinkEntry.map { PatchgramSettingsFocus(targetEntry: $0) }
    let statePromise = ValuePromise(PatchgramManageAccountsState(), ignoreRepeated: true)
    let stateValue = Atomic(value: PatchgramManageAccountsState())
    let updateState: ((PatchgramManageAccountsState) -> PatchgramManageAccountsState) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }
    // The order being dragged, held here until the finger comes up. Writing it to the account
    // records straight away would work, but the write travels back through the shared context and
    // rebuilds the list mid-drag, which leaves the rows fighting the drag for their positions.
    let reorderedAccountIds = ValuePromise<[AccountRecordId]?>(nil, ignoreRepeated: false)
    let reorderedAccountIdsValue = Atomic<[AccountRecordId]?>(value: nil)

    // Latest (recordId, isPrimary) list, kept for the delete flow (pick a survivor when the current
    // account is removed).
    let accountIdsValue = Atomic<[AccountRecordId]>(value: [])
    // Latest hidden accounts, kept for the hide/show toggle.
    let hiddenAccountsValue = Atomic<PatchgramHiddenAccounts>(value: PatchgramHiddenAccounts(ids: Set(), menuIds: Set()))

    var pushControllerImpl: ((ViewController) -> Void)?
    var presentControllerImpl: ((ViewController) -> Void)?

    let performDelete: (Set<AccountRecordId>, Bool) -> Void = { ids, global in
        guard !ids.isEmpty else {
            return
        }
        // If the current account is being removed, switch to a remaining account first so the UI
        // doesn't tear down under us.
        let currentId = context.account.id
        if ids.contains(currentId) {
            let all = accountIdsValue.with { $0 }
            if let survivor = all.first(where: { !ids.contains($0) }) {
                context.sharedContext.switchToAccount(id: survivor, fromSettingsController: nil, withChatListController: nil)
            }
        }
        for id in ids {
            // Local delete leaves the server session alive (alreadyLoggedOutRemotely: true); global
            // marks the record logged-out so the background cleanup sends auth.logOut then removes it.
            let _ = logoutFromAccount(id: id, accountManager: context.sharedContext.accountManager, alreadyLoggedOutRemotely: !global).start()
        }
        updateState { state in
            var state = state
            state.editing = false
            state.selectedIds = Set()
            return state
        }
    }

    // "Delete locally", but with the sessions written to the keychain first — and only deleted once
    // every backup verifiably landed: trading live sessions for backups that failed to write is the
    // one outcome this flow exists to prevent.
    let performBackupThenDelete: (Set<AccountRecordId>) -> Void = { ids in
        let _ = (context.sharedContext.activeAccountsWithInfo
        |> take(1)
        |> mapToSignal { _, accounts -> Signal<[Bool], NoError> in
            var signals: [Signal<Bool, NoError>] = []
            for id in ids {
                var name: String?
                if let info = accounts.first(where: { $0.account.id == id }) {
                    if let username = info.peer.addressName, !username.isEmpty {
                        name = "@\(username)"
                    } else {
                        name = info.peer.debugDisplayTitle
                    }
                }
                signals.append(patchgramBackupSession(accountManager: context.sharedContext.accountManager, accountId: id, name: name))
            }
            return combineLatest(signals)
        }
        |> deliverOnMainQueue).start(next: { results in
            let failed = results.filter { !$0 }.count
            guard failed == 0 else {
                presentControllerImpl?(textAlertController(context: context, title: nil, text: patchgramLocalizedFormat("Could not save %d account(s) to the keychain. Nothing was deleted.", failed), actions: [
                    TextAlertAction(type: .defaultAction, title: patchgramLocalized("OK"), action: {})
                ]))
                return
            }
            performDelete(ids, false)
        })
    }

    let presentDeleteFlow: (Set<AccountRecordId>) -> Void = { ids in
        guard !ids.isEmpty else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let confirm: (Bool) -> Void = { global in
            let text = ids.count == 1 ? patchgramLocalized("Delete this account?") : patchgramLocalizedFormat("Delete %d accounts?", ids.count)
            let detail = global ? patchgramLocalized(" They will be logged out on all devices.") : patchgramLocalized(" Only the local keys are removed; the sessions stay active elsewhere.")
            presentControllerImpl?(textAlertController(context: context, title: nil, text: text + detail, actions: [
                TextAlertAction(type: .genericAction, title: patchgramLocalized("Cancel"), action: {}),
                TextAlertAction(type: .destructiveAction, title: patchgramLocalized("Delete"), action: {
                    performDelete(ids, global)
                })
            ]))
        }
        let confirmBackup: () -> Void = {
            let text = ids.count == 1 ? patchgramLocalized("Save this account to the keychain and delete it locally?") : patchgramLocalizedFormat("Save %d accounts to the keychain and delete them locally?", ids.count)
            presentControllerImpl?(textAlertController(context: context, title: nil, text: text + patchgramLocalized(" The sessions stay active and can be restored from the backup."), actions: [
                TextAlertAction(type: .genericAction, title: patchgramLocalized("Cancel"), action: {}),
                TextAlertAction(type: .defaultAction, title: patchgramLocalized("Save & Delete"), action: {
                    performBackupThenDelete(ids)
                })
            ]))
        }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        actionSheet.setItemGroups([
            ActionSheetItemGroup(items: [
                ActionSheetButtonItem(title: patchgramLocalized("Save to Keychain & delete locally"), color: .accent, action: { [weak actionSheet] in
                    actionSheet?.dismissAnimated()
                    confirmBackup()
                }),
                ActionSheetButtonItem(title: patchgramLocalized("Delete locally"), color: .destructive, action: { [weak actionSheet] in
                    actionSheet?.dismissAnimated()
                    confirm(false)
                }),
                ActionSheetButtonItem(title: patchgramLocalized("Delete from account"), color: .destructive, action: { [weak actionSheet] in
                    actionSheet?.dismissAnimated()
                    confirm(true)
                })
            ]),
            ActionSheetItemGroup(items: [
                ActionSheetButtonItem(title: patchgramLocalized("Cancel"), color: .accent, font: .bold, action: { [weak actionSheet] in
                    actionSheet?.dismissAnimated()
                })
            ])
        ])
        presentControllerImpl?(actionSheet)
    }

    let updateAccountHiding: (Set<AccountRecordId>, PatchgramAccountHiding?) -> Bool = { ids, hiding in
        guard !ids.isEmpty else {
            return false
        }
        let accountIds = Set(ids.map { $0.int64 })
        let hiddenIds = hiddenAccountsValue.with { $0.ids }
        // Moving accounts that are already hidden to another place hides nothing more.
        if hiding != nil && !accountIds.isSubset(of: hiddenIds) {
            let allAccountIds = Set(accountIdsValue.with { $0 }.map { $0.int64 })
            let wouldBeHidden = hiddenIds.union(accountIds)
            if !allAccountIds.isEmpty && allAccountIds.isSubset(of: wouldBeHidden) {
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                presentControllerImpl?(textAlertController(context: context, title: nil, text: patchgramLocalized("At least one account must stay visible. Leave one account unhidden."), actions: [
                    TextAlertAction(type: .defaultAction, title: patchgramLocalized("OK"), action: {})
                ]))
                return false
            }
        }
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
            var settings = settings
            settings.hiddenAccounts.set(hiding, for: accountIds)
            return settings
        }).start()
        return true
    }

    let arguments = PatchgramManageAccountsArguments(
        context: context,
        accountTapped: { recordId in
            let isEditing = stateValue.with { $0.editing }
            if isEditing {
                updateState { state in
                    var state = state
                    if state.selectedIds.contains(recordId) {
                        state.selectedIds.remove(recordId)
                    } else {
                        state.selectedIds.insert(recordId)
                    }
                    return state
                }
            } else {
                context.sharedContext.switchToAccount(id: recordId, fromSettingsController: nil, withChatListController: nil)
            }
        },
        accountContextAction: { recordId, hiding, node, gesture in
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let items = patchgramAccountContextItems(hiding: hiding, canHide: accountIdsValue.with({ $0.count }) > 1, setHiding: { hiding in
                let _ = updateAccountHiding(Set([recordId]), hiding)
            }, delete: {
                Queue.mainQueue().after(0.2) {
                    presentDeleteFlow(Set([recordId]))
                }
            })
            let contextController = makeContextController(
                presentationData: presentationData,
                source: .reference(PatchgramManageAccountContextReferenceContentSource(sourceView: node.view)),
                items: .single(ContextController.Items(content: .list(items))),
                gesture: gesture
            )
            presentControllerImpl?(contextController)
        },
        addProduction: {
            context.sharedContext.beginNewAuth(testingEnvironment: false)
        },
        addTest: {
            context.sharedContext.beginNewAuth(testingEnvironment: true)
        },
        addFromSession: {
            pushControllerImpl?(PatchgramSessionImportController(context: context))
        },
        updateHideSessionFileFeatures: { value in
            PatchgramRuntime.hideSessionFileFeatures = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedHideSessionFileFeatures(value) }).start()
        },
        deleteSelected: {
            let selected = stateValue.with { $0.selectedIds }
            presentDeleteFlow(selected)
        },
        hideSelected: {
            let selected = stateValue.with { $0.selectedIds }
            guard !selected.isEmpty else {
                return
            }
            let apply: (PatchgramAccountHiding?) -> Void = { hiding in
                guard updateAccountHiding(selected, hiding) else {
                    return
                }
                updateState { state in
                    var state = state
                    state.selectedIds = Set()
                    return state
                }
            }
            // If every selected account is already hidden, the button acts as "Show"; otherwise it asks where to hide them.
            let selectedInt64 = Set(selected.map { $0.int64 })
            if selectedInt64.isSubset(of: hiddenAccountsValue.with { $0.ids }) {
                apply(nil)
                return
            }
            let actionSheet = ActionSheetController(presentationData: context.sharedContext.currentPresentationData.with { $0 })
            actionSheet.setItemGroups([
                ActionSheetItemGroup(items: PatchgramAccountHiding.allCases.map { place in
                    return ActionSheetButtonItem(title: patchgramAccountHidingTitle(place), color: .accent, action: { [weak actionSheet] in
                        actionSheet?.dismissAnimated()
                        apply(place)
                    })
                }),
                ActionSheetItemGroup(items: [
                    ActionSheetButtonItem(title: patchgramLocalized("Cancel"), color: .accent, font: .bold, action: { [weak actionSheet] in
                        actionSheet?.dismissAnimated()
                    })
                ])
            ])
            presentControllerImpl?(actionSheet)
        }
    )

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        statePromise.get(),
        activeAccountsAndPeers(context: context, includePrimary: true),
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager),
        reorderedAccountIds.get(),
        PatchgramPremiumManager.shared.state
    )
    |> deliverOnMainQueue
    |> map { presentationData, state, accountsAndPeers, sharedData, reorderedIds, premiumState -> (ItemListControllerState, (ItemListNodeState, Any)) in
        var accounts = accountsAndPeers.1
        if let reorderedIds {
            // An account that is not in the dragged order is one that arrived since — it goes last
            // rather than being dropped from the list.
            accounts.sort(by: { lhs, rhs in
                let lhsIndex = reorderedIds.firstIndex(of: lhs.0.account.id) ?? Int.max
                let rhsIndex = reorderedIds.firstIndex(of: rhs.0.account.id) ?? Int.max
                return lhsIndex < rhsIndex
            })
        }
        let _ = accountIdsValue.swap(accounts.map { $0.0.account.id })

        let settings = sharedData
        let hiddenAccounts = settings.hiddenAccounts
        let _ = hiddenAccountsValue.swap(hiddenAccounts)

        var entries: [PatchgramManageAccountsEntry] = []
        entries.append(.accountsHeader(patchgramLocalized("ACCOUNTS")))
        var index = 0
        for (accountContext, peer, _) in accounts {
            let recordId = accountContext.account.id
            entries.append(.account(index: index, context: accountContext, peer: peer, recordId: recordId, selected: state.selectedIds.contains(recordId), editing: state.editing, hiding: hiddenAccounts.hiding(of: recordId.int64)))
            index += 1
        }

        if state.editing {
            let selectedInt64 = Set(state.selectedIds.map { $0.int64 })
            let showAction = !selectedInt64.isEmpty && selectedInt64.isSubset(of: hiddenAccounts.ids)
            entries.append(.hideSelected(count: state.selectedIds.count, showAction: showAction))
            entries.append(.deleteSelected(state.selectedIds.count))
        } else {
            entries.append(.addProduction)
            entries.append(.addTest)
            entries.append(.addFromSession)
            if premiumState.active {
                entries.append(.hideSessionFileFeatures(settings.hideSessionFileFeatures))
            }
        }

        var rightNavigationButton: ItemListNavigationButton?
        if state.editing {
            rightNavigationButton = ItemListNavigationButton(content: .text(patchgramLocalized("Done")), style: .bold, enabled: true, action: {
                updateState { state in
                    var state = state
                    state.editing = false
                    state.selectedIds = Set()
                    return state
                }
            })
        } else if !accounts.isEmpty {
            rightNavigationButton = ItemListNavigationButton(content: .text(patchgramLocalized("Edit")), style: .regular, enabled: true, action: {
                updateState { state in
                    var state = state
                    state.editing = true
                    state.selectedIds = Set()
                    return state
                }
            })
        }

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Accounts")), leftNavigationButton: nil, rightNavigationButton: rightNavigationButton, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: patchgramPrepareDeepLinkEntries(entries, focus: deepLinkFocus), style: .blocks, initialScrollToItem: deepLinkFocus?.initialScrollToItem(), animateChanges: true)

        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    // The grip starts dragging immediately; the row's reorder group keeps it inside the account block.
    controller.reorderingRequiresLongPress = false
    controller.reorderedItemHasShadow = false
    deepLinkFocus?.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)

    // The order is a per-record attribute, and it is what every account list in the app reads — the
    // switcher in Settings, the sidebar, the notification screen — so moving a row here moves it
    // everywhere.
    controller.setReorderEntry({ (fromIndex: Int, toIndex: Int, entries: [PatchgramManageAccountsEntry]) -> Signal<Bool, NoError> in
        let fromEntry = entries[fromIndex]
        guard case let .account(_, _, _, fromRecordId, _, _, _) = fromEntry else {
            return .single(false)
        }
        // Only swaps with another account count. A row dragged towards the section header or the
        // buttons below would otherwise be accepted and land outside its own block, taking the
        // block's rounded edges and insets with it.
        guard toIndex < entries.count, case let .account(_, _, _, referenceId, _, _, _) = entries[toIndex] else {
            return .single(false)
        }

        var orderedIds: [AccountRecordId] = []
        for entry in entries {
            if case let .account(_, _, _, recordId, _, _, _) = entry {
                orderedIds.append(recordId)
            }
        }
        let initialOrder = orderedIds
        orderedIds.removeAll(where: { $0 == fromRecordId })
        if let index = orderedIds.firstIndex(of: referenceId) {
            orderedIds.insert(fromRecordId, at: fromIndex < toIndex ? index + 1 : index)
        } else {
            orderedIds.append(fromRecordId)
        }

        guard orderedIds != initialOrder else {
            return .single(false)
        }
        let _ = reorderedAccountIdsValue.swap(orderedIds)
        reorderedAccountIds.set(orderedIds)
        return .single(true)
    })

    // The drag is over, so the order can go into the account records — every account list in the
    // app reads it from there.
    controller.setReorderCompleted({ (_: [PatchgramManageAccountsEntry]) -> Void in
        guard let orderedIds = reorderedAccountIdsValue.with({ $0 }) else {
            return
        }
        let _ = (context.sharedContext.accountManager.transaction { transaction -> Void in
            for (index, recordId) in orderedIds.enumerated() {
                transaction.updateRecord(recordId, { current in
                    guard let current else {
                        return nil
                    }
                    var attributes = current.attributes.filter { attribute in
                        if case .sortOrder = attribute {
                            return false
                        }
                        return true
                    }
                    attributes.append(.sortOrder(AccountSortOrderAttribute(order: Int32(index))))
                    return AccountRecord(id: current.id, attributes: attributes, temporarySessionId: current.temporarySessionId)
                })
            }
        }).start()
    })

    pushControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    return controller
}
