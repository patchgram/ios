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

// Patchgram → Messages → Shot: everything a picture of messages can show. Which of those switches the
// Shot sheet itself offers is picked on a page of its own ("In the Shot sheet"): listed inline, the same
// options appeared twice on one page, once as switches and once as checkmarks.

private final class PatchgramShotSettingsArguments {
    let updateEnabled: (Bool) -> Void
    let update: (@escaping (PatchgramShotSettings) -> PatchgramShotSettings) -> Void
    let presentThemePicker: () -> Void
    let presentQualityPicker: () -> Void
    let openQuickAccess: () -> Void

    init(updateEnabled: @escaping (Bool) -> Void, update: @escaping (@escaping (PatchgramShotSettings) -> PatchgramShotSettings) -> Void, presentThemePicker: @escaping () -> Void, presentQualityPicker: @escaping () -> Void, openQuickAccess: @escaping () -> Void) {
        self.updateEnabled = updateEnabled
        self.update = update
        self.presentThemePicker = presentThemePicker
        self.presentQualityPicker = presentQualityPicker
        self.openQuickAccess = openQuickAccess
    }
}

private enum PatchgramShotSettingsSection: Int32 {
    case enabled
    case look
    case show
    case quickAccess
}

private enum PatchgramShotSettingsEntryTag: ItemListItemTag, Equatable {
    case theme
    case quality

    func isEqual(to other: ItemListItemTag) -> Bool {
        return (other as? PatchgramShotSettingsEntryTag) == self
    }
}

/// The options under "Show", in the order they are listed.
private let patchgramShotShowOptions: [PatchgramShotSettings.Option] = [.names, .userpics, .replies, .forwards, .via, .linkPreviews, .spoilers, .buttons, .reactions, .comments, .views, .time, .incoming]

private enum PatchgramShotSettingsEntry: ItemListNodeEntry {
    case enabled(Bool)
    case enabledFooter
    case lookHeader
    case theme(String)
    case quality(Int32)
    case background(Bool)
    case frame(Bool)
    case showHeader
    case option(index: Int, option: PatchgramShotSettings.Option, value: Bool)
    case showFooter
    case quickAccessLink(Int)
    case quickAccessHeader
    case quickAccess(index: Int, option: PatchgramShotSettings.Option, value: Bool)
    case quickAccessFooter

    var section: ItemListSectionId {
        switch self {
        case .enabled, .enabledFooter:
            return PatchgramShotSettingsSection.enabled.rawValue
        case .lookHeader, .theme, .quality, .background, .frame:
            return PatchgramShotSettingsSection.look.rawValue
        case .showHeader, .option, .showFooter:
            return PatchgramShotSettingsSection.show.rawValue
        case .quickAccessLink, .quickAccessHeader, .quickAccess, .quickAccessFooter:
            return PatchgramShotSettingsSection.quickAccess.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .enabled:
            return 0
        case .enabledFooter:
            return 1
        case .lookHeader:
            return 100
        case .theme:
            return 101
        case .quality:
            return 102
        case .background:
            return 103
        case .frame:
            return 104
        case .showHeader:
            return 200
        case let .option(index, _, _):
            return 201 + Int32(index)
        case .showFooter:
            return 299
        case .quickAccessLink:
            return 300
        case .quickAccessHeader:
            return 301
        case let .quickAccess(index, _, _):
            return 302 + Int32(index)
        case .quickAccessFooter:
            return 399
        }
    }

    static func <(lhs: PatchgramShotSettingsEntry, rhs: PatchgramShotSettingsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    static func ==(lhs: PatchgramShotSettingsEntry, rhs: PatchgramShotSettingsEntry) -> Bool {
        switch (lhs, rhs) {
        case let (.enabled(lhsValue), .enabled(rhsValue)):
            return lhsValue == rhsValue
        case (.enabledFooter, .enabledFooter), (.lookHeader, .lookHeader), (.showHeader, .showHeader), (.showFooter, .showFooter), (.quickAccessHeader, .quickAccessHeader), (.quickAccessFooter, .quickAccessFooter):
            return true
        case let (.theme(lhsValue), .theme(rhsValue)):
            return lhsValue == rhsValue
        case let (.quality(lhsValue), .quality(rhsValue)):
            return lhsValue == rhsValue
        case let (.quickAccessLink(lhsValue), .quickAccessLink(rhsValue)):
            return lhsValue == rhsValue
        case let (.background(lhsValue), .background(rhsValue)):
            return lhsValue == rhsValue
        case let (.frame(lhsValue), .frame(rhsValue)):
            return lhsValue == rhsValue
        case let (.option(lhsIndex, lhsOption, lhsValue), .option(rhsIndex, rhsOption, rhsValue)):
            return lhsIndex == rhsIndex && lhsOption == rhsOption && lhsValue == rhsValue
        case let (.quickAccess(lhsIndex, lhsOption, lhsValue), .quickAccess(rhsIndex, rhsOption, rhsValue)):
            return lhsIndex == rhsIndex && lhsOption == rhsOption && lhsValue == rhsValue
        default:
            return false
        }
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramShotSettingsArguments
        switch self {
        case let .enabled(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramShot", theme: presentationData.theme), title: patchgramLocalized("Shot"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateEnabled(value)
            })
        case .enabledFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Turns selected messages, or one message from its menu, into a picture to share or save.")), sectionId: self.section)
        case .lookHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("LOOK"), sectionId: self.section)
        case let .theme(title):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Theme"), label: title, sectionId: self.section, style: .blocks, action: {
                arguments.presentThemePicker()
            }, tag: PatchgramShotSettingsEntryTag.theme)
        case let .quality(size):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Message size"), label: patchgramLocalized(PatchgramShotSettings.messageSizeTitleKey(size)), sectionId: self.section, style: .blocks, action: {
                arguments.presentQualityPicker()
            }, tag: PatchgramShotSettingsEntryTag.quality)
        case let .background(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Show background"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.update { $0.withOption(.background, on: value) }
            })
        case let .frame(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Golden frame"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.update { $0.withOption(.frame, on: value) }
            })
        case .showHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("SHOW"), sectionId: self.section)
        case let .option(_, option, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized(option.titleKey), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.update { $0.withOption(option, on: value) }
            })
        case .showFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Views and edit marks sit next to the time and show with it. Comments are the button under a channel post.")), sectionId: self.section)
        case let .quickAccessLink(count):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("In the Shot sheet"), label: "\(count)", sectionId: self.section, style: .blocks, action: {
                arguments.openQuickAccess()
            })
        case .quickAccessHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("IN THE SHOT SHEET"), sectionId: self.section)
        case let .quickAccess(_, option, value):
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized(option.titleKey), style: .left, checked: value, zeroSeparatorInsets: false, sectionId: self.section, action: {
                arguments.update { $0.withQuickAccess(option, included: !value) }
            })
        case .quickAccessFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("The switches the Shot sheet offers under the message size. Changing one there changes it here too.")), sectionId: self.section)
        }
    }
}

func patchgramShotThemeTitle(_ theme: PatchgramShotSettings.Theme, strings: PresentationStrings) -> String {
    switch theme {
    case .current:
        return patchgramLocalized("Default")
    case .dayClassic:
        return strings.Appearance_ThemeCarouselClassic
    case .day:
        return strings.Appearance_ThemeCarouselDay
    case .nightAccent:
        return strings.Appearance_ThemeCarouselTintedNight
    case .night:
        return strings.Appearance_ThemeCarouselNight
    }
}

/// The options the Shot sheet can offer. The message size is always in the sheet, so it is not one of the choices.
private let patchgramShotQuickAccessOptions: [PatchgramShotSettings.Option] = PatchgramShotSettings.Option.allCases.filter({ $0 != .quality })

private func patchgramShotQuickAccessEntries(settings: PatchgramSettings) -> [PatchgramShotSettingsEntry] {
    let shot = settings.shotSettings
    var entries: [PatchgramShotSettingsEntry] = []
    entries.append(.quickAccessHeader)
    for (index, option) in patchgramShotQuickAccessOptions.enumerated() {
        entries.append(.quickAccess(index: index, option: option, value: shot.quickAccess.contains(option)))
    }
    entries.append(.quickAccessFooter)
    return entries
}

private func patchgramShotSettingsEntries(presentationData: PresentationData, settings: PatchgramSettings) -> [PatchgramShotSettingsEntry] {
    let shot = settings.shotSettings
    var entries: [PatchgramShotSettingsEntry] = []
    entries.append(.enabled(settings.shot))
    entries.append(.enabledFooter)

    entries.append(.lookHeader)
    entries.append(.theme(patchgramShotThemeTitle(shot.theme, strings: presentationData.strings)))
    entries.append(.quality(shot.messageSize))
    entries.append(.background(shot.showBackground))
    entries.append(.frame(shot.goldenFrame))

    entries.append(.showHeader)
    for (index, option) in patchgramShotShowOptions.enumerated() {
        entries.append(.option(index: index, option: option, value: shot.isOn(option) ?? false))
    }
    entries.append(.showFooter)

    entries.append(.quickAccessLink(patchgramShotQuickAccessOptions.filter { shot.quickAccess.contains($0) }.count))
    return entries
}

public func patchgramShotSettingsController(context: AccountContext) -> ViewController {
    return patchgramShotSettingsController(context: context, quickAccessPage: false)
}

private func patchgramShotSettingsController(context: AccountContext, quickAccessPage: Bool) -> ViewController {
    var pushControllerImpl: ((ViewController) -> Void)?
    var presentControllerImpl: ((ViewController) -> Void)?
    var presentInGlobalOverlayImpl: ((ViewController) -> Void)?
    var findNode: ((PatchgramShotSettingsEntryTag) -> ItemListDisclosureItemNode?)?

    let update: (@escaping (PatchgramShotSettings) -> PatchgramShotSettings) -> Void = { f in
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
            var settings = settings
            settings.shotSettings = f(settings.shotSettings)
            return settings
        }).start()
    }
    let currentShotSettings: () -> Signal<PatchgramShotSettings, NoError> = {
        return patchgramSettingsSignal(accountManager: context.sharedContext.accountManager)
        |> take(1)
        |> map { sharedData -> PatchgramShotSettings in
            return (sharedData).shotSettings
        }
        |> deliverOnMainQueue
    }

    let arguments = PatchgramShotSettingsArguments(
        updateEnabled: { value in
            PatchgramRuntime.shot = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedShot(value) }).start()
        },
        update: update,
        presentThemePicker: {
            let _ = currentShotSettings().start(next: { shot in
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                patchgramPresentSelector(
                    context: context,
                    sourceNode: findNode?(.theme),
                    presentInGlobalOverlay: presentInGlobalOverlayImpl,
                    presentActionSheet: presentControllerImpl,
                    options: PatchgramShotSettings.Theme.allCases.map { theme in
                        return (title: patchgramShotThemeTitle(theme, strings: presentationData.strings), isSelected: theme == shot.theme, action: {
                            update { settings in
                                var settings = settings
                                settings.theme = theme
                                return settings
                            }
                        })
                    }
                )
            })
        },
        presentQualityPicker: {
            let _ = currentShotSettings().start(next: { shot in
                patchgramPresentSelector(
                    context: context,
                    sourceNode: findNode?(.quality),
                    presentInGlobalOverlay: presentInGlobalOverlayImpl,
                    presentActionSheet: presentControllerImpl,
                    options: PatchgramShotSettings.messageSizeRange.map { size in
                        return (title: patchgramLocalized(PatchgramShotSettings.messageSizeTitleKey(size)), isSelected: size == shot.messageSize, action: {
                            update { settings in
                                var settings = settings
                                settings.messageSize = size
                                return settings
                            }
                        })
                    }
                )
            })
        },
        openQuickAccess: {
            pushControllerImpl?(patchgramShotSettingsController(context: context, quickAccessPage: true))
        }
    )

    let signal = combineLatest(
        context.sharedContext.presentationData,
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager)
    )
    |> deliverOnMainQueue
    |> map { presentationData, sharedData -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized(quickAccessPage ? "In the Shot sheet" : "Shot")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: patchgramLocalizedEntries(quickAccessPage ? patchgramShotQuickAccessEntries(settings: settings) : patchgramShotSettingsEntries(presentationData: presentationData, settings: settings), language: settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode)), style: .blocks, animateChanges: false)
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
    findNode = { [weak controller] tag in
        return controller?.itemNode(forTag: tag) as? ItemListDisclosureItemNode
    }
    return controller
}
