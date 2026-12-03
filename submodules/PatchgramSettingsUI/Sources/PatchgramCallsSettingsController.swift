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
import PatchgramCallRecording

// Patchgram: the CALLS group of Misc, lifted onto a screen of its own. Misc keeps one row that
// pushes this one. No section header — the navigation title already names the group — and no
// search pill.
private final class PatchgramCallsSettingsArguments {
    let updateRecordCalls: (Bool) -> Void
    let openRecordingSettings: () -> Void
    let openRecordings: () -> Void
    let updateCallConfirmation: (Bool) -> Void
    let updateForceVoipTcp: (Bool) -> Void
    let updateSoundpad: (Bool) -> Void
    let openSoundpadSettings: () -> Void

    init(
        updateRecordCalls: @escaping (Bool) -> Void,
        openRecordingSettings: @escaping () -> Void,
        openRecordings: @escaping () -> Void,
        updateCallConfirmation: @escaping (Bool) -> Void,
        updateForceVoipTcp: @escaping (Bool) -> Void,
        updateSoundpad: @escaping (Bool) -> Void,
        openSoundpadSettings: @escaping () -> Void
    ) {
        self.updateRecordCalls = updateRecordCalls
        self.openRecordingSettings = openRecordingSettings
        self.openRecordings = openRecordings
        self.updateCallConfirmation = updateCallConfirmation
        self.updateForceVoipTcp = updateForceVoipTcp
        self.updateSoundpad = updateSoundpad
        self.openSoundpadSettings = openSoundpadSettings
    }
}

private enum PatchgramCallsSettingsSection: Int32 {
    case calls
}

private enum PatchgramCallsSettingsEntry: ItemListNodeEntry {
    case recordCalls(Bool)
    case settingsRecord
    case recordings(Int)
    case callConfirmation(Bool)
    case forceVoipTcp(Bool)
    case soundpad(Bool)
    case soundpadSettings

    var section: ItemListSectionId {
        return PatchgramCallsSettingsSection.calls.rawValue
    }

    // Must ascend in the order the entries are appended: the list is merged as a sorted sequence,
    // and an out-of-order id aborts the app on entry.
    var stableId: Int32 {
        switch self {
        case .recordCalls:
            return 0
        case .settingsRecord:
            return 1
        case .recordings:
            return 2
        case .callConfirmation:
            return 3
        case .forceVoipTcp:
            return 4
        case .soundpad:
            return 5
        case .soundpadSettings:
            return 6
        }
    }

    static func <(lhs: PatchgramCallsSettingsEntry, rhs: PatchgramCallsSettingsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramCallsSettingsArguments
        switch self {
        case let .recordCalls(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMic", theme: presentationData.theme), title: patchgramLocalized("Recording calls"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateRecordCalls)
        case .settingsRecord:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramPhone", theme: presentationData.theme), title: patchgramLocalized("Settings recording"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openRecordingSettings()
            })
        case let .recordings(count):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramList", theme: presentationData.theme), title: patchgramLocalized("Recordings"), label: count > 0 ? "\(count)" : "", labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.openRecordings()
            })
        case let .callConfirmation(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramShield", theme: presentationData.theme), title: patchgramLocalized("Call Confirmation"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateCallConfirmation)
        case let .forceVoipTcp(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramServer", theme: presentationData.theme), title: patchgramLocalized("Force TCP"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateForceVoipTcp(value)
            })
        case let .soundpad(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramSoundpad", theme: presentationData.theme), title: patchgramLocalized("Soundpad"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateSoundpad)
        case .soundpadSettings:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramList", theme: presentationData.theme), title: patchgramLocalized("Soundpad sounds"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openSoundpadSettings()
            })
        }
    }
}

func patchgramCallsSettingsController(context: AccountContext, premiumFocus: PatchgramSettingsFocus? = nil, deepLinkEntry: String? = nil) -> ViewController {
    let deepLinkFocus = deepLinkEntry.map { PatchgramSettingsFocus(targetEntry: $0) }
    var pushControllerImpl: ((ViewController) -> Void)?

    let arguments = PatchgramCallsSettingsArguments(
        updateRecordCalls: { value in
            PatchgramRuntime.recordCalls = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedRecordCalls(value) }).start()
        },
        openRecordingSettings: {
            pushControllerImpl?(patchgramCallRecordingSettingsController(context: context))
        },
        openRecordings: {
            pushControllerImpl?(patchgramCallRecordingsController(context: context))
        },
        updateCallConfirmation: { value in
            PatchgramRuntime.callConfirmation = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedCallConfirmation(value) }).start()
        },
        // Telegram's own experimental flag, already read by the call manager; this row only
        // surfaces it, so there is no PatchgramRuntime mirror to keep.
        updateForceVoipTcp: { value in
            let _ = updateExperimentalUISettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                var settings = settings
                settings.enableVoipTcp = value
                return settings
            }).start()
        },
        updateSoundpad: { value in
            PatchgramRuntime.soundpad = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedSoundpad(value) }).start()
        },
        openSoundpadSettings: {
            pushControllerImpl?(patchgramSoundpadController(context: context))
        }
    )

    let rowReveal = PatchgramRowRevealAnimation()
    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.patchgramSettings, ApplicationSpecificSharedDataKeys.experimentalUISettings]),
        PatchgramPremiumManager.shared.state
    )
    |> deliverOnMainQueue
    |> map { presentationData, sharedData, premiumState -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.patchgramSettings]?.get(PatchgramSettings.self) ?? PatchgramSettings.defaultSettings
        let experimentalSettings = sharedData.entries[ApplicationSpecificSharedDataKeys.experimentalUISettings]?.get(ExperimentalUISettings.self) ?? ExperimentalUISettings.defaultSettings
        var entries: [PatchgramCallsSettingsEntry] = []
        // Rows a free account is not entitled to never enter the list at all.
        if premiumState.active {
            entries.append(.recordCalls(settings.recordCalls))
            if settings.recordCalls {
                entries.append(.settingsRecord)
                entries.append(.recordings(PatchgramCallRecordingStore.list().count))
            }
        }
        entries.append(.callConfirmation(settings.callConfirmation))
        entries.append(.forceVoipTcp(experimentalSettings.enableVoipTcp))
        if premiumState.active {
            entries.append(.soundpad(settings.soundpad))
            if settings.soundpad {
                entries.append(.soundpadSettings)
            }
        }
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Calls")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        premiumFocus?.update(entries: entries) { entry in
            switch entry {
            case .recordCalls, .settingsRecord, .recordings, .soundpad, .soundpadSettings: return true
            default: return false
            }
        }
        let preparedEntries = patchgramPrepareDeepLinkEntries(patchgramLocalizedEntries(entries, language: settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode)), focus: deepLinkFocus)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: preparedEntries, style: .blocks, initialScrollToItem: deepLinkFocus?.initialScrollToItem() ?? premiumFocus?.initialScrollToItem(), animateChanges: rowReveal.shouldAnimate(preparedEntries))
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    deepLinkFocus?.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    premiumFocus?.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    pushControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    return controller
}

extension PatchgramCallsSettingsEntry: PatchgramDeepLinkEntry {
    var deepLinkEntryId: String {
        switch self {
        case .recordCalls: return "recordCalls"
        case .settingsRecord: return "settingsRecord"
        case .recordings: return "recordings"
        case .callConfirmation: return "callConfirmation"
        case .forceVoipTcp: return "forceVoipTcp"
        case .soundpad: return "soundpad"
        case .soundpadSettings: return "soundpadSettings"
        }
    }
}
