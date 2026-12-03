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
import PatchgramDesignCore
import GlassBackgroundComponent
import SettingsUI

// Patchgram: the New Design restyle, one switch per part. Appearance keeps a single row that pushes
// this screen. The master at the top is the same switch Appearance used to carry; the parts under it
// are inert while it is off, and everything here is inert while Old Design is on.
private final class PatchgramNewDesignArguments {
    let context: AccountContext
    let selectGlass: (Bool) -> Void
    let updateGlassSync: (Bool) -> Void
    let updateGlassLevel: (Double, Bool) -> Void
    let updateMaster: (Bool) -> Void
    let updatePart: (PatchgramProfileDesign.Part, Bool) -> Void
    let selectProfileStyle: (PatchgramProfileStyle) -> Void

    init(context: AccountContext, selectGlass: @escaping (Bool) -> Void, updateGlassSync: @escaping (Bool) -> Void, updateGlassLevel: @escaping (Double, Bool) -> Void, updateMaster: @escaping (Bool) -> Void, updatePart: @escaping (PatchgramProfileDesign.Part, Bool) -> Void, selectProfileStyle: @escaping (PatchgramProfileStyle) -> Void) {
        self.selectGlass = selectGlass
        self.context = context
        self.updateGlassSync = updateGlassSync
        self.updateGlassLevel = updateGlassLevel
        self.updateMaster = updateMaster
        self.updatePart = updatePart
        self.selectProfileStyle = selectProfileStyle
    }
}

private enum PatchgramNewDesignSection: Int32 {
    case master
    case liquidGlass
    case profile
    case chat
    case chatList
    case sheets
}

private enum PatchgramNewDesignEntry: ItemListNodeEntry {
    case master(Bool, Bool)
    case masterFooter
    case glassHeader
    case glassType(Bool, Bool)
    case glassPreview(PresentationData)
    case glassSync(Bool, Bool)
    case glassControls(Double, Bool, PresentationData)
    case glassFooter
    case profileHeader
    case profile(Bool, PatchgramProfileStyle, Bool)
    case profilePosts(Bool, Bool)
    case telegramSettings(Bool, Bool)
    case chatHeader
    case chatNavigation(Bool, Bool)
    case chatAvatar(Bool, Bool)
    case chatTitle(Bool, Bool)
    case chatAttachButton(Bool, Bool)
    case chatContextMenu(Bool, Bool)
    case message(Bool, Bool)
    case chatListHeader
    case chatList(Bool, Bool)
    case sheetsHeader
    case shareSheet(Bool, Bool)
    case shareStories(Bool, Bool)
    case alerts(Bool, Bool)

    var section: ItemListSectionId {
        switch self {
        case .master, .masterFooter:
            return PatchgramNewDesignSection.master.rawValue
        case .glassHeader, .glassType, .glassPreview, .glassSync, .glassControls, .glassFooter:
            return PatchgramNewDesignSection.liquidGlass.rawValue
        case .profileHeader, .profile, .profilePosts, .telegramSettings:
            return PatchgramNewDesignSection.profile.rawValue
        case .chatHeader, .chatNavigation, .chatAvatar, .chatTitle, .chatAttachButton, .chatContextMenu, .message:
            return PatchgramNewDesignSection.chat.rawValue
        case .chatListHeader, .chatList:
            return PatchgramNewDesignSection.chatList.rawValue
        case .sheetsHeader, .shareSheet, .shareStories, .alerts:
            return PatchgramNewDesignSection.sheets.rawValue
        }
    }

    // Must ascend in the order the entries are appended: the list is merged as a sorted sequence,
    // and an out-of-order id aborts the app on entry.
    var stableId: Int32 {
        switch self {
        case .master:
            return 0
        case .masterFooter:
            return 1
        case .glassHeader:
            return 2
        case .glassType:
            return 3
        case .glassPreview:
            return 4
        case .glassSync:
            return 5
        case .glassControls:
            return 6
        case .glassFooter:
            return 7
        case .profileHeader:
            return 8
        case .profile:
            return 9
        case .profilePosts:
            return 10
        case .telegramSettings:
            return 11
        case .chatHeader:
            return 12
        case .chatNavigation:
            return 13
        case .chatAvatar:
            return 14
        case .chatTitle:
            return 15
        case .chatAttachButton:
            return 16
        case .chatContextMenu:
            return 17
        case .message:
            return 18
        case .chatListHeader:
            return 19
        case .chatList:
            return 20
        case .sheetsHeader:
            return 21
        case .shareSheet:
            return 22
        case .shareStories:
            return 23
        case .alerts:
            return 24
        }
    }

    static func <(lhs: PatchgramNewDesignEntry, rhs: PatchgramNewDesignEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramNewDesignArguments
        func partItem(_ part: PatchgramProfileDesign.Part, _ icon: String, _ title: String, _ value: Bool, _ enabled: Bool) -> ListViewItem {
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon(icon, theme: presentationData.theme), title: patchgramLocalized(title), value: value, enabled: enabled, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updatePart(part, value)
            })
        }
        switch self {
        case let .master(value, enabled):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramProfileDesign", theme: presentationData.theme), title: patchgramLocalized("New Design"), value: value, enabled: enabled, sectionId: self.section, style: .blocks, updated: arguments.updateMaster)
        case .masterFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Rebuilds the profile and chat the way the official client's Liquid Glass concept renders them: an avatar-derived full-bleed background, floating glass cards and round icon-only action buttons, and a floating chat navigation. More screens will follow.")), sectionId: self.section)
        case .glassHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("LIQUID GLASS"), sectionId: self.section)
        case let .glassType(telegram, enabled):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramGlass", theme: presentationData.theme), title: patchgramLocalized("Glass"), enabled: enabled, label: patchgramLocalized(telegram ? "Telegram" : "System"), sectionId: self.section, style: .blocks, disclosureStyle: .optionArrows, action: {
                arguments.selectGlass(telegram)
            }, tag: PatchgramGlassTypeTag())
        case let .glassPreview(data):
            let messages = [
                ChatPreviewMessageItem(outgoing: false, reply: nil, text: data.strings.Appearance_PreviewIncomingText, nameColor: .preset(.blue), backgroundEmojiId: nil),
                ChatPreviewMessageItem(outgoing: true, reply: nil, text: data.strings.Appearance_PreviewOutgoingText, nameColor: .preset(.blue), backgroundEmojiId: nil)
            ]
            return ThemeSettingsChatPreviewItem(context: arguments.context, systemStyle: .glass, theme: data.theme, componentTheme: data.theme, strings: data.strings, sectionId: self.section, fontSize: data.chatFontSize, chatBubbleCorners: data.chatBubbleCorners, wallpaper: data.chatWallpaper, dateTimeFormat: data.dateTimeFormat, nameDisplayOrder: data.nameDisplayOrder, messageItems: messages, previewsMessageGlass: true)
        case let .glassSync(value, enabled):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Sync with System"), value: value, enabled: enabled, sectionId: self.section, style: .blocks, updated: arguments.updateGlassSync)
        case let .glassControls(level, enabled, data):
            return PatchgramLiquidGlassItem(presentationData: data, level: level, enabled: enabled, sectionId: self.section, updated: arguments.updateGlassLevel)
        case .glassFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Follow the system's Liquid Glass appearance, or turn off sync to adjust transparency for New Design.")), sectionId: self.section)
        case .profileHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("PROFILE"), sectionId: self.section)
        case let .profile(value, style, enabled):
            // One row: the switch turns the profile on, the design it turns on is under the title, and a tap on the
            // row picks it.
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramProfileDesign", theme: presentationData.theme), title: patchgramLocalized("Profile"), text: patchgramProfileStyleTitle(style), value: value, enabled: enabled, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updatePart(.profile, value)
            }, action: enabled ? {
                arguments.selectProfileStyle(style)
            } : nil, tag: PatchgramProfileStyleTag())
        case let .profilePosts(value, enabled):
            return partItem(.profilePosts, "PatchgramStories", "Posts panel", value, enabled)
        case let .telegramSettings(value, enabled):
            // Telegram's new Settings screen for the Settings tab, with the Patchgram menu's Settings icon. The tab is
            // swapped in place, so this page stays on screen.
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMenuSettings", theme: presentationData.theme), title: patchgramLocalized("Settings"), value: value, enabled: enabled, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                PatchgramProfileDesign.setTelegramSettings(value)
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, {
                    $0.withUpdatedNewDesignSettings(value)
                }).start()
            })
        case .chatHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("CHAT"), sectionId: self.section)
        case let .chatNavigation(value, enabled):
            return partItem(.chatNavigation, "PatchgramShow", "Floating navigation", value, enabled)
        case let .chatAvatar(value, enabled):
            return partItem(.chatAvatar, "PatchgramAccounts", "Header avatar", value, enabled)
        case let .chatTitle(value, enabled):
            return partItem(.chatTitle, "PatchgramText", "Chat title", value, enabled)
        case let .chatAttachButton(value, enabled):
            return partItem(.chatAttachButton, "PatchgramUpload", "Attach button", value, enabled)
        case let .chatContextMenu(value, enabled):
            return partItem(.chatContextMenu, "PatchgramContext", "Message menu", value, enabled)
        case let .message(value, enabled):
            return partItem(.message, "PatchgramMessage", "Message", value, enabled)
        case .chatListHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("CHAT LIST"), sectionId: self.section)
        case let .chatList(value, enabled):
            return partItem(.chatList, "PatchgramList", "Flat chat list", value, enabled)
        case .sheetsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("SHEETS"), sectionId: self.section)
        case let .shareSheet(value, enabled):
            return partItem(.shareSheet, "PatchgramUp", "Share sheet", value, enabled)
        case let .shareStories(value, enabled):
            return partItem(.shareStories, "PatchgramStoryRepost", "Share stories", value, enabled)
        case let .alerts(value, enabled):
            return partItem(.alerts, "PatchgramNotification", "Alerts", value, enabled)
        }
    }
}

/// Whether any part of the restyle is still switched on.
///
/// The master and the parts are one control in two halves: with every part off the restyle draws
/// nothing, so leaving the master reading "on" would be a switch that claims to do something and
/// does not. `patchgramNewDesignPartValues` is the single list both this and the writers below walk,
/// so a part added later cannot be forgotten by one of them.
private func patchgramNewDesignPartValues(_ settings: PatchgramSettings) -> [(PatchgramProfileDesign.Part, Bool)] {
    return [
        (.profile, settings.newDesignProfile),
        (.profilePosts, settings.newDesignProfilePosts),
        (.chatNavigation, settings.newDesignChatNavigation),
        (.chatAvatar, settings.newDesignChatAvatar),
        (.chatTitle, settings.newDesignChatTitle),
        (.chatAttachButton, settings.newDesignChatAttachButton),
        (.chatContextMenu, settings.newDesignChatContextMenu),
        (.message, settings.newDesignMessage),
        (.chatList, settings.newDesignChatList),
        (.shareSheet, settings.newDesignShareSheet),
        (.shareStories, settings.newDesignShareStories),
        (.alerts, settings.newDesignAlerts)
    ]
}

private func patchgramNewDesignWithPart(_ part: PatchgramProfileDesign.Part, _ value: Bool, _ settings: PatchgramSettings) -> PatchgramSettings {
    switch part {
    case .profile:
        return settings.withUpdatedNewDesignProfile(value)
    case .profilePosts:
        return settings.withUpdatedNewDesignProfilePosts(value)
    case .chatNavigation:
        return settings.withUpdatedNewDesignChatNavigation(value)
    case .chatAvatar:
        return settings.withUpdatedNewDesignChatAvatar(value)
    case .chatTitle:
        return settings.withUpdatedNewDesignChatTitle(value)
    case .chatAttachButton:
        return settings.withUpdatedNewDesignChatAttachButton(value)
    case .chatContextMenu:
        return settings.withUpdatedNewDesignChatContextMenu(value)
    case .message:
        return settings.withUpdatedNewDesignMessage(value)
    case .chatList:
        return settings.withUpdatedNewDesignChatList(value)
    case .shareSheet:
        return settings.withUpdatedNewDesignShareSheet(value)
    case .shareStories:
        return settings.withUpdatedNewDesignShareStories(value)
    case .alerts:
        return settings.withUpdatedNewDesignAlerts(value)
    }
}

private struct PatchgramGlassTypeTag: ItemListItemTag {
    func isEqual(to other: ItemListItemTag) -> Bool { other is PatchgramGlassTypeTag }
}

private struct PatchgramProfileStyleTag: ItemListItemTag {
    func isEqual(to other: ItemListItemTag) -> Bool { other is PatchgramProfileStyleTag }
}

/// Custom is Patchgram's Liquid Glass profile; Telegram is Telegram's own new profile screen (Profile v2).
private func patchgramProfileStyleTitle(_ style: PatchgramProfileStyle) -> String {
    switch style {
    case .custom:
        // Proper names, as on the Glass row: the shared "Custom" key reads "Other" in Russian.
        return "Custom"
    case .telegram:
        return "Telegram"
    }
}

func patchgramNewDesignController(context: AccountContext, deepLinkEntry: String? = nil) -> ViewController {
    let deepLinkFocus = deepLinkEntry.map { PatchgramSettingsFocus(targetEntry: $0) }
    weak var controllerReference: ItemListController?

    // Both updaters push the mirror before persisting, so the switch is felt on the next layout
    // rather than when the settings observer catches up; the observer pushes the same values again
    // a moment later.
    let arguments = PatchgramNewDesignArguments(
        context: context,
        selectGlass: { telegram in
            guard #available(iOS 26.0, *), !PatchgramDesign.isLegacyDesignEnabled else { return }
            patchgramPresentSelector(context: context, sourceNode: controllerReference?.itemNode(forTag: PatchgramGlassTypeTag()) as? ItemListDisclosureItemNode, presentInGlobalOverlay: { controllerReference?.presentInGlobalOverlay($0, with: nil) }, presentActionSheet: { controllerReference?.present($0, in: .window(.root)) }, options: [true, false].map { useTelegram in
                (title: patchgramLocalized(useTelegram ? "Telegram" : "System"), isSelected: telegram == useTelegram, action: {
                    GlassBackgroundView.useCustomGlassImpl = useTelegram
                    let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                        var settings = settings
                        settings.newDesignTelegramGlass = useTelegram
                        return settings
                    }).start()
                })
            })
        },
        updateGlassSync: { value in
            PatchgramLiquidGlass.set(syncWithSystem: value, level: PatchgramLiquidGlass.level)
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, {
                $0.withUpdatedNewDesignGlassSyncSystem(value)
            }).start()
        },
        updateGlassLevel: { value, finished in
            // Repaint existing native glass on every movement, persist the completed gesture.
            PatchgramLiquidGlass.set(syncWithSystem: false, level: value)
            if finished {
                let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, {
                    $0.withUpdatedNewDesignGlassLevel(value)
                }).start()
            }
        },
        updateMaster: { value in
            PatchgramProfileDesign.setEnabled(value)
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                var settings = settings.withUpdatedNewProfileDesign(value)
                // Switching the master back on when nothing is left on would turn on nothing at all,
                // and the parts are unreachable while it is off — so it restores the default parts.
                // Message glass stays opt-in.
                if value, !patchgramNewDesignPartValues(settings).contains(where: { $0.1 }) {
                    for (part, _) in patchgramNewDesignPartValues(settings) {
                        settings = patchgramNewDesignWithPart(part, part != .message, settings)
                    }
                }
                return settings
            }).start()
        },
        updatePart: { part, value in
            PatchgramProfileDesign.setPart(part, value)
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                var settings = patchgramNewDesignWithPart(part, value, settings)
                // Turning off the last part leaves the restyle drawing nothing, so the master follows
                // it down rather than sitting there claiming to be on.
                if !patchgramNewDesignPartValues(settings).contains(where: { $0.1 }) {
                    settings = settings.withUpdatedNewProfileDesign(false)
                }
                return settings
            }).start()
        },
        selectProfileStyle: { current in
            patchgramPresentSelector(context: context, sourceNode: nil, sourceView: (controllerReference?.itemNode(forTag: PatchgramProfileStyleTag()) as? ItemListSwitchItemNode)?.view, alignToLeadingEdge: true, presentInGlobalOverlay: { controllerReference?.presentInGlobalOverlay($0, with: nil) }, presentActionSheet: { controllerReference?.present($0, in: .window(.root)) }, options: PatchgramProfileStyle.allCases.map { style in
                (title: patchgramProfileStyleTitle(style), isSelected: current == style, action: {
                    PatchgramProfileDesign.setProfileStyleTelegram(style == .telegram)
                    let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, {
                        $0.withUpdatedNewDesignProfileStyle(style)
                    }).start()
                })
            })
        }
    )

    let rowReveal = PatchgramRowRevealAnimation()
    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.patchgramSettings, ApplicationSpecificSharedDataKeys.experimentalUISettings])
    )
    |> deliverOnMainQueue
    |> map { presentationData, sharedData -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.patchgramSettings]?.get(PatchgramSettings.self) ?? PatchgramSettings.defaultSettings
        // The parts are shown whatever the master says — a person should be able to see what the
        // restyle is made of before turning it on — but they cannot be set while it is off.
        let enabled = settings.newProfileDesign
        var entries: [PatchgramNewDesignEntry] = [
            // Locked while Old Design is on, unless it is itself on — see the note beside the Old
            // Design row for why the rule is asymmetric.
            .master(settings.newProfileDesign, settings.newProfileDesign || !PatchgramDesign.effectiveUseOldDesign(settings.useOldDesign)),
            .masterFooter
        ]
        if !PatchgramDesign.effectiveUseOldDesign(settings.useOldDesign) {
            let supportsSystem: Bool
            if #available(iOS 26.0, *) { supportsSystem = true } else { supportsSystem = false }
            let experimental = sharedData.entries[ApplicationSpecificSharedDataKeys.experimentalUISettings]?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
            let telegram = !supportsSystem || (settings.newDesignTelegramGlass ?? experimental.fakeGlass)
            entries += [.glassHeader, .glassType(telegram, supportsSystem)]
            if !telegram {
                entries += [.glassPreview(presentationData), .glassSync(settings.newDesignGlassSyncSystem, enabled && GlassBackgroundView.supportsManualGlassLevel)]
                if !settings.newDesignGlassSyncSystem {
                    entries.append(.glassControls(settings.newDesignGlassLevel, enabled && GlassBackgroundView.supportsManualGlassLevel, presentationData))
                }
                entries.append(.glassFooter)
            }
        }
        entries += [
            .profileHeader,
            .profile(settings.newDesignProfile, settings.newDesignProfileStyle, enabled),
            .profilePosts(settings.newDesignProfilePosts, enabled),
            .telegramSettings(settings.newDesignSettings, enabled),
            .chatHeader,
            .chatNavigation(settings.newDesignChatNavigation, enabled),
            .chatAvatar(settings.newDesignChatAvatar, enabled),
            .chatTitle(settings.newDesignChatTitle, enabled),
            .chatAttachButton(settings.newDesignChatAttachButton, enabled),
            .chatContextMenu(settings.newDesignChatContextMenu, enabled),
            .message(settings.newDesignMessage, enabled),
            .chatListHeader,
            .chatList(settings.newDesignChatList, enabled),
            .sheetsHeader,
            .shareSheet(settings.newDesignShareSheet, enabled),
            .shareStories(settings.newDesignShareStories, enabled),
            .alerts(settings.newDesignAlerts, enabled)
        ]
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("New Design")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let preparedEntries = patchgramPrepareDeepLinkEntries(patchgramLocalizedEntries(entries, language: settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode)), focus: deepLinkFocus)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: preparedEntries, style: .blocks, initialScrollToItem: deepLinkFocus?.initialScrollToItem(), animateChanges: rowReveal.shouldAnimate(preparedEntries))
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    deepLinkFocus?.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    controllerReference = controller
    return controller
}

extension PatchgramNewDesignEntry: PatchgramDeepLinkEntry {
    var deepLinkEntryId: String {
        switch self {
        case .master: return "master"
        case .masterFooter: return "masterFooter"
        case .glassHeader: return "glassHeader"
        case .glassType: return "glassType"
        case .glassPreview: return "glassPreview"
        case .glassSync: return "glassSync"
        case .glassControls: return "glassControls"
        case .glassFooter: return "glassFooter"
        case .profileHeader: return "profileHeader"
        case .profile: return "profile"
        case .profilePosts: return "profilePosts"
        case .telegramSettings: return "telegramSettings"
        case .chatHeader: return "chatHeader"
        case .chatNavigation: return "chatNavigation"
        case .chatAvatar: return "chatAvatar"
        case .chatTitle: return "chatTitle"
        case .chatAttachButton: return "chatAttachButton"
        case .chatContextMenu: return "chatContextMenu"
        case .message: return "message"
        case .chatListHeader: return "chatListHeader"
        case .chatList: return "chatList"
        case .sheetsHeader: return "sheetsHeader"
        case .shareSheet: return "shareSheet"
        case .shareStories: return "shareStories"
        case .alerts: return "alerts"
        }
    }
}
