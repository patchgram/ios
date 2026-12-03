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

// Patchgram: the STORIES group of Misc, lifted onto a screen of its own. Misc keeps one row that
// pushes this one. No section header — the navigation title already names the group — and no
// search pill: the list is nine rows long at most.
private final class PatchgramStoriesSettingsArguments {
    let updateHideStories: (Bool) -> Void
    let updateDisableSwipeToRecordStory: (Bool) -> Void
    let updateWarnBeforeViewingStories: (Bool) -> Void
    let updateShowRepostToStory: (Bool) -> Void
    let updateHideMyStoryView: (Bool) -> Void
    let updateEnableProtectedStories: (Bool) -> Void
    let updateStoryPoster: (Bool) -> Void

    init(
        updateHideStories: @escaping (Bool) -> Void,
        updateDisableSwipeToRecordStory: @escaping (Bool) -> Void,
        updateWarnBeforeViewingStories: @escaping (Bool) -> Void,
        updateShowRepostToStory: @escaping (Bool) -> Void,
        updateHideMyStoryView: @escaping (Bool) -> Void,
        updateEnableProtectedStories: @escaping (Bool) -> Void,
        updateStoryPoster: @escaping (Bool) -> Void
    ) {
        self.updateHideStories = updateHideStories
        self.updateDisableSwipeToRecordStory = updateDisableSwipeToRecordStory
        self.updateWarnBeforeViewingStories = updateWarnBeforeViewingStories
        self.updateShowRepostToStory = updateShowRepostToStory
        self.updateHideMyStoryView = updateHideMyStoryView
        self.updateEnableProtectedStories = updateEnableProtectedStories
        self.updateStoryPoster = updateStoryPoster
    }
}

private enum PatchgramStoriesSettingsSection: Int32 {
    case stories
    case creation
}

private enum PatchgramStoriesSettingsEntry: ItemListNodeEntry {
    case hideStories(Bool)
    case disableSwipeToRecordStory(Bool)
    case warnBeforeViewingStories(Bool)
    case showRepostToStory(Bool)
    case hideMyStoryView(Bool)
    case enableProtectedStories(Bool)
    case enableProtectedStoriesInfo
    case storyPoster(Bool)
    case storyPosterInfo

    var section: ItemListSectionId {
        switch self {
        case .disableSwipeToRecordStory, .showRepostToStory, .storyPoster, .storyPosterInfo:
            return PatchgramStoriesSettingsSection.creation.rawValue
        default:
            return PatchgramStoriesSettingsSection.stories.rawValue
        }
    }

    // Keep identity stable; the comparator groups viewing and creation settings.
    var stableId: Int32 {
        switch self {
        case .hideStories:
            return 0
        case .disableSwipeToRecordStory:
            return 1
        case .warnBeforeViewingStories:
            return 2
        case .showRepostToStory:
            return 3
        case .hideMyStoryView:
            return 4
        case .enableProtectedStories:
            return 5
        case .enableProtectedStoriesInfo:
            return 6
        case .storyPoster:
            return 7
        case .storyPosterInfo:
            return 8
        }
    }

    static func <(lhs: PatchgramStoriesSettingsEntry, rhs: PatchgramStoriesSettingsEntry) -> Bool {
        if lhs.section != rhs.section {
            return lhs.section < rhs.section
        }
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramStoriesSettingsArguments
        switch self {
        case let .hideStories(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramStoryHide", theme: presentationData.theme), title: patchgramLocalized("Hide Stories"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateHideStories)
        case let .disableSwipeToRecordStory(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramStorySwipe", theme: presentationData.theme), title: patchgramLocalized("Disable Swipe to Record Story"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateDisableSwipeToRecordStory)
        case let .warnBeforeViewingStories(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramStoryWarn", theme: presentationData.theme), title: patchgramLocalized("Warn before View"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateWarnBeforeViewingStories)
        case let .showRepostToStory(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramStoryRepost", theme: presentationData.theme), title: patchgramLocalized("Repost to Story"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateShowRepostToStory)
        case let .hideMyStoryView(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramStoryHide", theme: presentationData.theme), title: patchgramLocalized("Hide my view"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateHideMyStoryView)
        case let .enableProtectedStories(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramDownload", theme: presentationData.theme), title: patchgramLocalized("Save protected stories"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateEnableProtectedStories)
        case .enableProtectedStoriesInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Take screenshots of, save and share stories posted with content protection. Sharing re-sends the story as your own upload, so reposting to your own story stays unavailable.")), sectionId: self.section)
        case let .storyPoster(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramPhoto", theme: presentationData.theme), title: patchgramLocalized("Story Poster"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateStoryPoster)
        case .storyPosterInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Hold the story button on your profile or in the chat list to slice one photo into a grid of stories that shows as a single image in your Posts.")), sectionId: self.section)
        }
    }
}

func patchgramStoriesSettingsController(context: AccountContext, deepLinkEntry: String? = nil) -> ViewController {
    let deepLinkFocus = deepLinkEntry.map { PatchgramSettingsFocus(targetEntry: $0) }
    // Each switch writes the runtime mirror first — hot paths read it without touching the account
    // manager — and then persists.
    let arguments = PatchgramStoriesSettingsArguments(
        updateHideStories: { value in
            PatchgramRuntime.hideStories = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedHideStories(value) }).start()
        },
        updateDisableSwipeToRecordStory: { value in
            PatchgramRuntime.disableSwipeToRecordStory = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedDisableSwipeToRecordStory(value) }).start()
        },
        updateWarnBeforeViewingStories: { value in
            PatchgramRuntime.warnBeforeViewingStories = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedWarnBeforeViewingStories(value) }).start()
        },
        updateShowRepostToStory: { value in
            PatchgramRuntime.showRepostToStory = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedShowRepostToStory(value) }).start()
        },
        updateHideMyStoryView: { value in
            PatchgramRuntime.hideMyStoryView = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedHideMyStoryView(value) }).start()
        },
        updateEnableProtectedStories: { value in
            PatchgramRuntime.enableProtectedStories = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedEnableProtectedStories(value) }).start()
        },
        updateStoryPoster: { value in
            PatchgramRuntime.storyPoster = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedStoryPoster(value) }).start()
        }
    )

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager),
        PatchgramPremiumManager.shared.state
    )
    |> deliverOnMainQueue
    |> map { presentationData, sharedData, premiumState -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData
        var entries: [PatchgramStoriesSettingsEntry] = [
            .hideStories(settings.hideStories),
            .warnBeforeViewingStories(settings.warnBeforeViewingStories)
        ]
        // Rows a free account is not entitled to never enter the list at all.
        if premiumState.active {
            entries.append(.hideMyStoryView(settings.hideMyStoryView))
            entries.append(.enableProtectedStories(settings.enableProtectedStories))
            entries.append(.enableProtectedStoriesInfo)
        }
        entries.append(.disableSwipeToRecordStory(settings.disableSwipeToRecordStory))
        entries.append(.showRepostToStory(settings.showRepostToStory))
        entries.append(.storyPoster(settings.storyPoster))
        entries.append(.storyPosterInfo)
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Stories")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: patchgramPrepareDeepLinkEntries(patchgramLocalizedEntries(entries, language: settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode)), focus: deepLinkFocus), style: .blocks, initialScrollToItem: deepLinkFocus?.initialScrollToItem(), animateChanges: false)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    deepLinkFocus?.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    return controller
}

extension PatchgramStoriesSettingsEntry: PatchgramDeepLinkEntry {
    var deepLinkEntryId: String {
        switch self {
        case .hideStories: return "hideStories"
        case .disableSwipeToRecordStory: return "disableSwipeToRecordStory"
        case .warnBeforeViewingStories: return "warnBeforeViewingStories"
        case .showRepostToStory: return "showRepostToStory"
        case .hideMyStoryView: return "hideMyStoryView"
        case .enableProtectedStories: return "enableProtectedStories"
        case .enableProtectedStoriesInfo: return "enableProtectedStoriesInfo"
        case .storyPoster: return "storyPoster"
        case .storyPosterInfo: return "storyPosterInfo"
        }
    }
}
