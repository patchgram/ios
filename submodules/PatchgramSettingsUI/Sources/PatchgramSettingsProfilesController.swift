import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import PatchgramPreferences
import PresentationDataUtils
import AccountContext
import ItemListUI
import ContextUI
import PromptUI
import OverlayStatusController
import PatchgramDesignCore

// Patchgram → Settings → Profiles.
//
// A profile is a named snapshot of the Patchgram switches. Saving one captures the current state,
// applying one writes it back in a single settings transaction, and publishing one hands out a link
// another install can import.
//
// Three `ItemListController` screens, in the same glass style as the rest of the Patchgram menu:
// the profile list, a code/link input, and a change preview. The preview is not decoration — it is
// the trust boundary. A link is data somebody else controls, so an imported profile is fetched,
// sanitized against the local field registry, and rendered as an explicit "this switch changes from
// X to Y" list before anything is written. There is no path from tapping a link to written settings
// that skips it.

private func patchgramProfileValueText(_ value: PatchgramProfileValue, field: PatchgramProfileField) -> String {
    // These wire keys retain the old negative meaning for compatibility, while the rows now
    // describe the visible buttons. The import preview must use the same positive wording.
    if (field.key == "hideExpandInputButton" || field.key == "hideSendAsButton"), case let .bool(hidden) = value {
        return patchgramLocalized(hidden ? "Off" : "On")
    }
    switch value {
    case let .bool(value):
        return patchgramLocalized(value ? "On" : "Off")
    case let .int(value):
        return "\(value)"
    case let .optionalInt(value):
        guard let value else {
            return patchgramLocalized("Default")
        }
        return String(format: "#%06X", value)
    case let .string(value):
        return value.isEmpty ? patchgramLocalized("None") : value
    // A list is summarised by its length: the elements are reaction strings and row ids, which say
    // nothing useful in a one-line preview.
    case let .stringArray(value):
        return value.isEmpty ? patchgramLocalized("None") : "\(value.count)"
    case let .intArray(value):
        return value.isEmpty ? patchgramLocalized("None") : "\(value.count)"
    }
}

private func patchgramProfileSubtitle(_ profile: PatchgramSettingsProfileEntry, settings: PatchgramSettings, appearance: PresentationThemeSettings, accountId: Int64) -> String {
    let changes = profile.payload.changes(against: settings, accountId: accountId).count + (profile.payload.appearanceChanges(against: appearance) ? 1 : 0)
    if changes == 0 {
        return patchgramLocalized("Applied")
    }
    return "\(changes) " + patchgramLocalized("changes")
}

// Row icons are drawn at the size ItemList expects and tinted with the list's own accent, so they
// sit in the same optical column as the icons on every other Patchgram screen.
private final class PatchgramProfileIconCache {
    static var images: [String: UIImage] = [:]
}

private func patchgramProfileRowIcon(_ name: String, theme: PresentationTheme) -> UIImage? {
    let key = "\(name)-\(ObjectIdentifier(theme).hashValue)"
    if let cached = PatchgramProfileIconCache.images[key] {
        return cached
    }
    guard let base = UIImage(bundleImageName: name) else {
        return nil
    }
    let tinted = generateTintedImage(image: base, color: theme.list.itemAccentColor) ?? base
    PatchgramProfileIconCache.images[key] = tinted
    return tinted
}

private enum PatchgramProfilesEntryTag: ItemListItemTag, Equatable {
    case profile(String)

    func isEqual(to other: ItemListItemTag) -> Bool {
        if let other = other as? PatchgramProfilesEntryTag {
            return self == other
        }
        return false
    }
}

private final class PatchgramProfilesContextReferenceContentSource: ContextReferenceContentSource {
    private let sourceView: UIView

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: UIScreen.main.bounds, insets: UIEdgeInsets(top: -4.0, left: 0.0, bottom: -4.0, right: 0.0))
    }
}

// MARK: - Profile list

private final class PatchgramProfilesArguments {
    let openProfile: (PatchgramSettingsProfileEntry) -> Void
    let saveCurrent: () -> Void
    let openImport: () -> Void

    init(
        openProfile: @escaping (PatchgramSettingsProfileEntry) -> Void,
        saveCurrent: @escaping () -> Void,
        openImport: @escaping () -> Void
    ) {
        self.openProfile = openProfile
        self.saveCurrent = saveCurrent
        self.openImport = openImport
    }
}

private enum PatchgramProfilesSection: Int32 {
    case profiles
    case actions
}

private enum PatchgramProfilesEntry: ItemListNodeEntry {
    case profilesHeader
    case empty(String)
    case profile(index: Int, entry: PatchgramSettingsProfileEntry, subtitle: String, isActive: Bool)
    case profilesFooter
    case actionsHeader
    case saveCurrent
    case importFromLink

    var section: ItemListSectionId {
        switch self {
        case .profilesHeader, .empty, .profile, .profilesFooter:
            return PatchgramProfilesSection.profiles.rawValue
        case .actionsHeader, .saveCurrent, .importFromLink:
            return PatchgramProfilesSection.actions.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .profilesHeader:
            return 0
        case .empty:
            return 1
        case let .profile(index, _, _, _):
            return 100 + Int32(index)
        case .profilesFooter:
            return 1000
        case .actionsHeader:
            return 1001
        case .saveCurrent:
            return 1002
        case .importFromLink:
            return 1003
        }
    }

    static func <(lhs: PatchgramProfilesEntry, rhs: PatchgramProfilesEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    static func ==(lhs: PatchgramProfilesEntry, rhs: PatchgramProfilesEntry) -> Bool {
        switch (lhs, rhs) {
        case (.profilesHeader, .profilesHeader), (.profilesFooter, .profilesFooter),
             (.actionsHeader, .actionsHeader), (.saveCurrent, .saveCurrent), (.importFromLink, .importFromLink):
            return true
        case let (.empty(lhsText), .empty(rhsText)):
            return lhsText == rhsText
        case let (.profile(lhsIndex, lhsEntry, lhsSubtitle, lhsActive), .profile(rhsIndex, rhsEntry, rhsSubtitle, rhsActive)):
            return lhsIndex == rhsIndex && lhsEntry == rhsEntry && lhsSubtitle == rhsSubtitle && lhsActive == rhsActive
        default:
            return false
        }
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramProfilesArguments
        switch self {
        case .profilesHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("PROFILES"), sectionId: self.section)
        case let .empty(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .profile(_, entry, subtitle, isActive):
            let title: String
            if let emoji = entry.emoji, !emoji.isEmpty {
                title = "\(emoji) \(entry.name)"
            } else {
                title = entry.name
            }
            // The applied profile is marked next to its name rather than by swapping the row icon,
            // so every row keeps the same left-hand glyph and the list still scans as a column.
            return ItemListDisclosureItem(
                presentationData: presentationData,
                systemStyle: .glass,
                icon: patchgramProfileRowIcon("Item List/Icons/Profile", theme: presentationData.theme),
                title: title,
                titleIcon: isActive ? PresentationResourcesItemList.checkIconImage(presentationData.theme) : nil,
                label: subtitle,
                labelStyle: .detailText,
                sectionId: self.section,
                style: .blocks,
                action: {
                    arguments.openProfile(entry)
                },
                tag: PatchgramProfilesEntryTag.profile(entry.id)
            )
        case .profilesFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("A profile stores the Patchgram switches under a name, so a whole configuration can be swapped in one tap. Call recording, gift confirmation and login-code protection are never part of a shared profile.")), sectionId: self.section)
        case .actionsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("ACTIONS"), sectionId: self.section)
        case .saveCurrent:
            return ItemListDisclosureItem(
                presentationData: presentationData,
                systemStyle: .glass,
                icon: patchgramProfileRowIcon("Item List/Icons/Download", theme: presentationData.theme),
                title: patchgramLocalized("Save current settings"),
                titleColor: .accent,
                label: "",
                sectionId: self.section,
                style: .blocks,
                disclosureStyle: .none,
                action: {
                    arguments.saveCurrent()
                }
            )
        case .importFromLink:
            return ItemListDisclosureItem(
                presentationData: presentationData,
                systemStyle: .glass,
                icon: patchgramProfileRowIcon("Item List/Icons/Link", theme: presentationData.theme),
                title: patchgramLocalized("Import from link"),
                titleColor: .accent,
                label: "",
                sectionId: self.section,
                style: .blocks,
                disclosureStyle: .arrow,
                action: {
                    arguments.openImport()
                }
            )
        }
    }
}

public func patchgramSettingsProfilesController(context: AccountContext, importCode: String? = nil) -> ViewController {
    var pushControllerImpl: ((ViewController) -> Void)?
    var presentControllerImpl: ((ViewController) -> Void)?
    var presentInGlobalOverlayImpl: ((ViewController) -> Void)?
    var findProfileNode: ((String) -> ItemListDisclosureItemNode?)?

    // The profile list lives on disk rather than in the signal, so a change has to be announced.
    let reloadPromise = ValuePromise<Bool>(true, ignoreRepeated: false)
    var reloadToken = true
    let reload: () -> Void = {
        reloadToken.toggle()
        reloadPromise.set(reloadToken)
    }

    // The settings the screen last rendered with. Actions run outside the signal (from an action
    // sheet), and they need the same value the user was looking at when they tapped.
    let latestSettings = Atomic<PatchgramSettings>(value: PatchgramSettings.defaultSettings)
    let latestAppearance = Atomic<PresentationThemeSettings>(value: .defaultSettings)

    let presentMessage: (String) -> Void = { text in
        presentControllerImpl?(textAlertController(context: context, title: patchgramLocalized("Patchgram"), text: text, actions: [
            TextAlertAction(type: .defaultAction, title: patchgramLocalized("OK"), action: {})
        ]))
    }

    var dismissProgress: (() -> Void)?
    let beginProgress: () -> Void = {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let statusController = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
        presentControllerImpl?(statusController)
        dismissProgress = { [weak statusController] in
            statusController?.dismiss()
        }
    }
    let endProgress: () -> Void = {
        dismissProgress?()
        dismissProgress = nil
    }

    let applyPayload: (PatchgramProfilePayload) -> Void = { payload in
        beginProgress()
        let _ = (patchgramApplyProfile(context: context, payload: payload)
        |> deliverOnMainQueue).startStandalone(next: { result in
            endProgress()
            guard !result.cancelled else { return }
            guard result.success else {
                presentMessage(patchgramLocalized("Could not load the profile appearance. Your settings were not changed."))
                return
            }
            reload()
            if result.designChanged {
                patchgramPresentProfileRelaunch(context: context)
            }
        })
    }

    let shareProfile: (PatchgramSettingsProfileEntry) -> Void = { profile in
        let present: (String) -> Void = { code in
            let link = PatchgramSettingsProfileService.shareLink(code: code)
            // The app's own share sheet, the way an exported chat is shared. The system one was
            // reached through a UIKit presentation that a modally presented screen cannot host
            // properly, and it came up as a card wedged into a corner; this one is a Display
            // controller and goes out the same way as every other sheet here.
            presentControllerImpl?(context.sharedContext.makeShareScreen(
                context: context,
                params: ShareControllerParams(
                    subject: .url(link),
                    updatedPresentationData: nil
                )
            ))
        }
        if profile.isShareLinkValid, let code = profile.shareCode {
            present(code)
            return
        }
        beginProgress()
        PatchgramSettingsProfileService.publish(
            name: profile.name,
            emoji: profile.emoji,
            payload: profile.payload,
            completion: { result in
                endProgress()
                switch result {
                case let .success(published):
                    let _ = PatchgramSettingsProfileStore.shared.update(id: profile.id, { entry in
                        entry.shareCode = published.code
                        entry.shareExpiresAt = published.expiresAt?.timeIntervalSince1970
                    })
                    reload()
                    present(published.code)
                case let .failure(error):
                    presentMessage(error.displayText)
                }
            }
        )
    }

    let revokeShare: (PatchgramSettingsProfileEntry) -> Void = { profile in
        guard let code = profile.shareCode else {
            return
        }
        beginProgress()
        PatchgramSettingsProfileService.revoke(code: code, completion: { result in
            endProgress()
            switch result {
            case .success:
                let _ = PatchgramSettingsProfileStore.shared.update(id: profile.id, { entry in
                    entry.shareCode = nil
                    entry.shareExpiresAt = nil
                })
                reload()
                presentMessage(patchgramLocalized("Link revoked"))
            case let .failure(error):
                presentMessage(error.displayText)
            }
        })
    }

    let renameProfile: (PatchgramSettingsProfileEntry) -> Void = { profile in
        presentControllerImpl?(promptController(
            context: context,
            text: patchgramLocalized("Profile name"),
            value: profile.name,
            characterLimit: PatchgramSettingsProfile.maximumNameLength,
            apply: { value in
                guard let value else {
                    return
                }
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    return
                }
                let _ = PatchgramSettingsProfileStore.shared.update(id: profile.id, { entry in
                    entry.name = String(trimmed.prefix(PatchgramSettingsProfile.maximumNameLength))
                })
                reload()
            }
        ))
    }

    let arguments = PatchgramProfilesArguments(
        openProfile: { profile in
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let settings = latestSettings.with { $0 }
            let changes = profile.payload.changes(against: settings, accountId: context.account.id.int64)

            // (title, icon asset, destructive, action) — built once and rendered either as the
            // native pull-down anchored to the tapped row, or as the classic sheet under Old Design.
            var options: [(String, String, Bool, () -> Void)] = []
            if !changes.isEmpty || profile.payload.appearanceChanges(against: latestAppearance.with { $0 }) {
                options.append((patchgramLocalized("Apply"), "Chat/Context Menu/Check", false, {
                    applyPayload(profile.payload)
                }))
            }
            options.append((patchgramLocalized("Save current settings"), "Chat/Context Menu/Download", false, {
                let _ = PatchgramSettingsProfileStore.shared.update(id: profile.id, { entry in
                    entry.payload = PatchgramProfilePayload.capture(from: settings, appearance: latestAppearance.with { $0 }, accountId: context.account.id.int64)
                    // The published copy no longer matches what this profile now is, so the old link
                    // is dropped rather than left pointing at stale contents under the same name.
                    entry.shareCode = nil
                    entry.shareExpiresAt = nil
                })
                reload()
            }))
            options.append((patchgramLocalized("Edit"), "Chat/Context Menu/Pencil", false, {
                renameProfile(profile)
            }))
            options.append((patchgramLocalized("Share"), "Chat/Context Menu/Share", false, {
                shareProfile(profile)
            }))
            if profile.isShareLinkValid {
                options.append((patchgramLocalized("Revoke link"), "Chat/Context Menu/Delete", true, {
                    revokeShare(profile)
                }))
            }
            options.append((patchgramLocalized("Delete"), "Chat/Context Menu/Delete", true, {
                let _ = PatchgramSettingsProfileStore.shared.remove(id: profile.id)
                reload()
            }))

            let sourceNode = findProfileNode?(profile.id)
            if !PatchgramDesign.isLegacyDesignEnabled, let sourceNode {
                var items: [ContextMenuItem] = []
                for (title, iconName, isDestructive, action) in options {
                    items.append(.action(ContextMenuActionItem(text: title, textColor: isDestructive ? .destructive : .primary, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: iconName), color: isDestructive ? theme.contextMenu.destructiveColor : theme.contextMenu.primaryColor)
                    }, action: { _, f in
                        f(.dismissWithoutContent)
                        // Let the menu finish dismissing before a prompt or a share sheet goes up,
                        // or the two presentations race and the second one is swallowed.
                        Queue.mainQueue().after(0.2, action)
                    })))
                }
                let contextController = makeContextController(
                    presentationData: presentationData,
                    source: .reference(PatchgramProfilesContextReferenceContentSource(sourceView: sourceNode.view)),
                    items: .single(ContextController.Items(content: .list(items))),
                    gesture: nil
                )
                sourceNode.updateHasContextMenu(hasContextMenu: true)
                contextController.dismissed = { [weak sourceNode] in
                    sourceNode?.updateHasContextMenu(hasContextMenu: false)
                }
                presentInGlobalOverlayImpl?(contextController)
            } else {
                let actionSheet = ActionSheetController(presentationData: presentationData)
                var items: [ActionSheetItem] = [ActionSheetTextItem(title: profile.name)]
                for (title, _, isDestructive, action) in options {
                    items.append(ActionSheetButtonItem(title: title, color: isDestructive ? .destructive : .accent, action: { [weak actionSheet] in
                        actionSheet?.dismissAnimated()
                        Queue.mainQueue().after(0.2, action)
                    }))
                }
                actionSheet.setItemGroups([
                    ActionSheetItemGroup(items: items),
                    ActionSheetItemGroup(items: [
                        ActionSheetButtonItem(title: patchgramLocalized("Cancel"), color: .accent, font: .bold, action: { [weak actionSheet] in
                            actionSheet?.dismissAnimated()
                        })
                    ])
                ])
                presentControllerImpl?(actionSheet)
            }
        },
        saveCurrent: {
            let settings = latestSettings.with { $0 }
            let entry = PatchgramSettingsProfileEntry(
                name: PatchgramSettingsProfileStore.shared.uniqueName(basedOn: patchgramLocalized("Profile")),
                payload: PatchgramProfilePayload.capture(from: settings, appearance: latestAppearance.with { $0 }, accountId: context.account.id.int64)
            )
            guard PatchgramSettingsProfileStore.shared.upsert(entry) != nil else {
                presentMessage(patchgramLocalized("You have reached the maximum number of profiles."))
                return
            }
            reload()
            // Straight into the name prompt: a list of profiles all called "Profile 2", "Profile 3"
            // is worth nothing, and naming is only ever going to happen if it happens here.
            renameProfile(entry)
        },
        openImport: {
            pushControllerImpl?(patchgramProfileImportController(context: context, didImport: {
                reload()
            }))
        }
    )

    let settingsSignal = context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.patchgramSettings, ApplicationSpecificSharedDataKeys.presentationThemeSettings])
    |> map { sharedData -> (PatchgramSettings, PresentationThemeSettings) in
        return (sharedData.entries[ApplicationSpecificSharedDataKeys.patchgramSettings]?.get(PatchgramSettings.self) ?? .defaultSettings,
                sharedData.entries[ApplicationSpecificSharedDataKeys.presentationThemeSettings]?.get(PresentationThemeSettings.self) ?? .defaultSettings)
    }

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        settingsSignal,
        reloadPromise.get()
    )
    |> deliverOnMainQueue
    |> map { presentationData, settingsAndAppearance, _ -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let (settings, appearance) = settingsAndAppearance
        let _ = latestAppearance.swap(appearance)
        patchgramSetMenuLanguage(settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode))
        let _ = latestSettings.swap(settings)

        let profiles = PatchgramSettingsProfileStore.shared.profiles()
        var entries: [PatchgramProfilesEntry] = []
        entries.append(.profilesHeader)
        if profiles.isEmpty {
            entries.append(.empty(patchgramLocalized("No profiles yet. Save your current settings to create one.")))
        } else {
            for (index, profile) in profiles.enumerated() {
                entries.append(.profile(
                    index: index,
                    entry: profile,
                    subtitle: patchgramProfileSubtitle(profile, settings: settings, appearance: appearance, accountId: context.account.id.int64),
                    isActive: profile.matches(settings, accountId: context.account.id.int64) && !profile.payload.appearanceChanges(against: appearance)
                ))
            }
        }
        entries.append(.profilesFooter)
        entries.append(.actionsHeader)
        entries.append(.saveCurrent)
        entries.append(.importFromLink)

        let controllerState = ItemListControllerState(
            presentationData: ItemListPresentationData(presentationData),
            title: .text(patchgramLocalized("Profiles")),
            leftNavigationButton: nil,
            rightNavigationButton: nil,
            backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")),
            animateChanges: false
        )
        let listState = ItemListNodeState(
            presentationData: ItemListPresentationData(presentationData),
            entries: patchgramLocalizedEntries(entries, language: settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode)),
            style: .blocks,
            animateChanges: true
        )
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    pushControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    presentInGlobalOverlayImpl = { [weak controller] c in
        controller?.presentInGlobalOverlay(c, with: nil)
    }
    findProfileNode = { [weak controller] id in
        return controller?.itemNode(forTag: PatchgramProfilesEntryTag.profile(id)) as? ItemListDisclosureItemNode
    }
    // A code carried in from a tg://pgprofile link. Fetched once the screen is on screen, so a
    // failure lands on a screen the user is already looking at rather than on one still being pushed.
    if let importCode {
        Queue.mainQueue().after(0.4, {
            beginProgress()
            PatchgramSettingsProfileService.fetch(code: importCode, completion: { result in
                endProgress()
                switch result {
                case let .success(remote):
                    pushControllerImpl?(patchgramProfileImportPreviewController(context: context, remote: remote, applied: {
                        reload()
                    }))
                case let .failure(error):
                    presentMessage(error.displayText)
                }
            })
        })
    }

    return controller
}

// MARK: - Import input

private final class PatchgramProfileImportArguments {
    let updateText: (String) -> Void
    let confirm: () -> Void

    init(updateText: @escaping (String) -> Void, confirm: @escaping () -> Void) {
        self.updateText = updateText
        self.confirm = confirm
    }
}

private struct PatchgramProfileImportState: Equatable {
    var text: String = ""
}

private enum PatchgramProfileImportSection: Int32 {
    case input
    case action
}

private enum PatchgramProfileImportEntryTag: ItemListItemTag, Equatable {
    case input

    func isEqual(to other: ItemListItemTag) -> Bool {
        if let other = other as? PatchgramProfileImportEntryTag {
            return self == other
        }
        return false
    }
}

private enum PatchgramProfileImportEntry: ItemListNodeEntry {
    case input(String, String)
    case inputFooter
    case confirm(Bool)

    var section: ItemListSectionId {
        switch self {
        case .input, .inputFooter:
            return PatchgramProfileImportSection.input.rawValue
        case .confirm:
            return PatchgramProfileImportSection.action.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .input:
            return 0
        case .inputFooter:
            return 1
        case .confirm:
            return 2
        }
    }

    static func <(lhs: PatchgramProfileImportEntry, rhs: PatchgramProfileImportEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramProfileImportArguments
        switch self {
        case let .input(text, placeholder):
            return ItemListSingleLineInputItem(
                presentationData: presentationData,
                systemStyle: .glass,
                title: NSAttributedString(),
                text: text,
                placeholder: placeholder,
                type: .regular(capitalization: false, autocorrection: false),
                returnKeyType: .done,
                clearType: .always,
                tag: PatchgramProfileImportEntryTag.input,
                sectionId: self.section,
                textUpdated: { value in
                    arguments.updateText(value)
                },
                action: {
                    arguments.confirm()
                }
            )
        case .inputFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Paste a Patchgram profile link or its code.")), sectionId: self.section)
        case let .confirm(enabled):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Continue"), kind: enabled ? .generic : .disabled, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.confirm()
            })
        }
    }
}

private func patchgramProfileImportController(context: AccountContext, didImport: @escaping () -> Void) -> ViewController {
    var pushControllerImpl: ((ViewController) -> Void)?
    var presentControllerImpl: ((ViewController) -> Void)?
    var popControllerImpl: (() -> Void)?

    let stateValue = Atomic<PatchgramProfileImportState>(value: PatchgramProfileImportState())
    let statePromise = ValuePromise<PatchgramProfileImportState>(PatchgramProfileImportState(), ignoreRepeated: true)
    let updateState: ((PatchgramProfileImportState) -> PatchgramProfileImportState) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }

    var dismissProgress: (() -> Void)?

    let presentMessage: (String) -> Void = { text in
        presentControllerImpl?(textAlertController(context: context, title: patchgramLocalized("Patchgram"), text: text, actions: [
            TextAlertAction(type: .defaultAction, title: patchgramLocalized("OK"), action: {})
        ]))
    }

    let arguments = PatchgramProfileImportArguments(
        updateText: { value in
            updateState { current in
                var current = current
                current.text = value
                return current
            }
        },
        confirm: {
            let text = stateValue.with { $0.text }
            guard let code = PatchgramSettingsProfileService.parseCode(from: text) else {
                presentMessage(patchgramLocalized("This is not a Patchgram profile link."))
                return
            }
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let statusController = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
            presentControllerImpl?(statusController)
            dismissProgress = { [weak statusController] in
                statusController?.dismiss()
            }
            PatchgramSettingsProfileService.fetch(code: code, completion: { result in
                dismissProgress?()
                dismissProgress = nil
                switch result {
                case let .success(remote):
                    pushControllerImpl?(patchgramProfileImportPreviewController(context: context, remote: remote, applied: {
                        didImport()
                        popControllerImpl?()
                    }))
                case let .failure(error):
                    presentMessage(error.displayText)
                }
            })
        }
    )

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        statePromise.get()
    )
    |> deliverOnMainQueue
    |> map { presentationData, state -> (ItemListControllerState, (ItemListNodeState, Any)) in
        var entries: [PatchgramProfileImportEntry] = []
        entries.append(.input(state.text, patchgramLocalized("Link or code")))
        entries.append(.inputFooter)
        entries.append(.confirm(!state.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))

        let controllerState = ItemListControllerState(
            presentationData: ItemListPresentationData(presentationData),
            title: .text(patchgramLocalized("Import from link")),
            leftNavigationButton: nil,
            rightNavigationButton: nil,
            backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")),
            animateChanges: false
        )
        let listState = ItemListNodeState(
            presentationData: ItemListPresentationData(presentationData),
            entries: entries,
            style: .blocks,
            animateChanges: false
        )
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    pushControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    popControllerImpl = { [weak controller] in
        let _ = (controller?.navigationController as? NavigationController)?.popViewController(animated: true)
    }
    return controller
}

// MARK: - Import preview

private enum PatchgramProfileImportPreviewEntry: ItemListNodeEntry {
    case summary(String)
    case categoryHeader(index: Int, title: String)
    case change(index: Int, categoryIndex: Int, title: String, detail: String, iconName: String)
    case apply(Bool)

    var section: ItemListSectionId {
        switch self {
        case .summary:
            return 0
        case let .categoryHeader(index, _):
            return ItemListSectionId(index + 1)
        case let .change(_, categoryIndex, _, _, _):
            return ItemListSectionId(categoryIndex + 1)
        case .apply:
            return 1000
        }
    }

    var stableId: Int32 {
        switch self {
        case .summary:
            return 0
        case let .categoryHeader(index, _):
            return 1 + Int32(index) * 1000
        case let .change(index, categoryIndex, _, _, _):
            return 2 + Int32(categoryIndex) * 1000 + Int32(index)
        case .apply:
            return 100000
        }
    }

    static func <(lhs: PatchgramProfileImportPreviewEntry, rhs: PatchgramProfileImportPreviewEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let applyAction = arguments as! () -> Void
        switch self {
        case let .summary(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .categoryHeader(_, title):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: title.uppercased(), sectionId: self.section)
        case let .change(_, _, title, detail, iconName):
            // A label row, not a control: the preview states what would change, and only the Apply
            // action at the bottom writes anything.
            return ItemListDisclosureItem(
                presentationData: presentationData,
                systemStyle: .glass,
                icon: iconName.hasPrefix("system:")
                    ? patchgramSettingsIcon(systemName: String(iconName.dropFirst("system:".count)), theme: presentationData.theme)
                    : patchgramSettingsIcon(iconName, theme: presentationData.theme),
                title: title,
                label: detail,
                labelStyle: .text,
                sectionId: self.section,
                style: .blocks,
                disclosureStyle: .none,
                action: nil
            )
        case let .apply(enabled):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Apply"), kind: enabled ? .generic : .disabled, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                applyAction()
            })
        }
    }
}

private func patchgramProfileImportPreviewController(
    context: AccountContext,
    remote: PatchgramRemoteProfile,
    applied: @escaping () -> Void
) -> ViewController {
    var popControllerImpl: (() -> Void)?

    let payload = remote.payload.sanitizedForImport()

    let applyAction: () -> Void = {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let progress = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
        context.sharedContext.presentGlobalController(progress, nil)
        let _ = (patchgramApplyProfile(context: context, payload: payload)
        |> deliverOnMainQueue).startStandalone(next: { result in
            progress.dismiss()
            guard !result.cancelled else { return }
            guard result.success else {
                context.sharedContext.presentGlobalController(textAlertController(context: context, title: nil,
                    text: patchgramLocalized("Could not load the profile appearance. Your settings were not changed."),
                    actions: [TextAlertAction(type: .defaultAction, title: patchgramLocalized("OK"), action: {})]), nil)
                return
            }
            let entry = PatchgramSettingsProfileEntry(name: PatchgramSettingsProfileStore.shared.uniqueName(basedOn: remote.name), emoji: remote.emoji, payload: payload)
            let _ = PatchgramSettingsProfileStore.shared.upsert(entry)
            applied()
            popControllerImpl?()
            if result.designChanged { patchgramPresentProfileRelaunch(context: context) }
        })
    }

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.patchgramSettings, ApplicationSpecificSharedDataKeys.presentationThemeSettings])
    )
    |> deliverOnMainQueue
    |> map { presentationData, sharedData -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.patchgramSettings]?.get(PatchgramSettings.self) ?? PatchgramSettings.defaultSettings
        let changes = payload.changes(against: settings, accountId: context.account.id.int64)
        let currentAppearance = sharedData.entries[ApplicationSpecificSharedDataKeys.presentationThemeSettings]?.get(PresentationThemeSettings.self) ?? .defaultSettings
        let appearanceChanged = payload.appearanceChanges(against: currentAppearance)

        var entries: [PatchgramProfileImportPreviewEntry] = []
        if changes.isEmpty && !appearanceChanged {
            entries.append(.summary(patchgramLocalized("This profile matches your current settings.")))
        } else {
            entries.append(.summary(patchgramLocalized("These settings will change. Everything else stays as it is.")))
            var categoryIndex = 0
            for category in PatchgramProfileCategory.allCases {
                let categoryChanges = changes.filter({ $0.field.category == category })
                if categoryChanges.isEmpty {
                    continue
                }
                entries.append(.categoryHeader(index: categoryIndex, title: patchgramLocalized(category.title)))
                for (index, change) in categoryChanges.enumerated() {
                    let detail = "\(patchgramProfileValueText(change.currentValue, field: change.field)) → \(patchgramProfileValueText(change.newValue, field: change.field))"
                    entries.append(.change(
                        index: index,
                        categoryIndex: categoryIndex,
                        title: patchgramLocalized(change.field.title),
                        detail: detail,
                        iconName: PatchgramProfileFieldIcons.name(for: change.field.key)
                    ))
                }
                categoryIndex += 1
            }
        }
        if appearanceChanged {
            entries.append(.categoryHeader(index: 99, title: patchgramLocalized("Appearance")))
            entries.append(.change(index: 0, categoryIndex: 99, title: patchgramLocalized("Appearance"), detail: patchgramLocalized("Theme, colors, wallpaper, text size and bubbles"), iconName: "PatchgramMenuAppearance"))
        }
        entries.append(.apply(!changes.isEmpty || appearanceChanged))

        let controllerState = ItemListControllerState(
            presentationData: ItemListPresentationData(presentationData),
            title: .text(remote.name),
            leftNavigationButton: nil,
            rightNavigationButton: nil,
            backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")),
            animateChanges: false
        )
        let listState = ItemListNodeState(
            presentationData: ItemListPresentationData(presentationData),
            entries: entries,
            style: .blocks,
            animateChanges: false
        )
        return (controllerState, (listState, applyAction))
    }

    let controller = ItemListController(context: context, state: signal)
    popControllerImpl = { [weak controller] in
        let _ = (controller?.navigationController as? NavigationController)?.popViewController(animated: true)
    }
    return controller
}
