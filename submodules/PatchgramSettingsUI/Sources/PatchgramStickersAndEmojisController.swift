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
import PatchgramStickerExport

private enum PatchgramKeyboardButton: Int32, CaseIterable {
    case attach
    case commands
    case ttl
    case emoji
    case gift
    case aiEditor
    case article
    case sendAs

    var title: String {
        switch self {
        case .attach: return "Attach"
        case .commands: return "Commands"
        case .ttl: return "TTL"
        case .emoji: return "Emoji"
        case .gift: return "Gift"
        case .aiEditor: return "AI Editor"
        case .article: return "Article"
        case .sendAs: return "Send As"
        }
    }
    var iconName: String {
        switch self {
        case .attach: return "Chat/Input/Text/IconAttachment"
        case .commands: return "Chat/Input/Text/AccessoryIconCommands"
        case .ttl: return "Chat/Input/Text/AccessoryIconTimer"
        case .emoji: return "Chat/Input/Text/AccessoryIconStickers"
        case .gift: return "Chat/Input/Text/AccessoryIconGift"
        case .aiEditor: return "Chat/Input/Text/InputAIIcon"
        case .article: return "Chat/Context Menu/Expand"
        case .sendAs: return "PatchgramChannel"
        }
    }
    func icon(theme: PresentationTheme) -> UIImage? {
        if self == .attach, PatchgramProfileDesign.isEnabled(.chatAttachButton) {
            return patchgramSettingsIcon(systemName: "plus", theme: theme)
        }
        return patchgramSettingsIcon(self.iconName, theme: theme)
    }

    var settingsKeyPath: WritableKeyPath<PatchgramSettings, Bool> {
        switch self {
        case .attach: return \.keyboardAttachButton
        case .commands: return \.keyboardCommandsButton
        case .ttl: return \.keyboardTTLButton
        case .emoji: return \.keyboardEmojiButton
        case .gift: return \.keyboardGiftButton
        case .aiEditor: return \.keyboardAIEditorButton
        case .article: return \.hideExpandInputButton
        case .sendAs: return \.hideSendAsButton
        }
    }
    // Keep old profile keys and their meaning for older clients.
    var isInverted: Bool { self == .article || self == .sendAs }
    // AI Editor stays switchable under Old Design: it has no composer AI button there, but the switch also hides
    // dictation's Enhance and the Article editor's AI button, which Old Design shows.
    var isEnabled: Bool { !PatchgramDesign.isLegacyDesignEnabled || self != .article }
    func updateRuntime(_ value: Bool) {
        switch self {
        case .attach: PatchgramRuntime.keyboardAttachButton = value
        case .commands: PatchgramRuntime.keyboardCommandsButton = value
        case .ttl: PatchgramRuntime.keyboardTTLButton = value
        case .emoji: PatchgramRuntime.keyboardEmojiButton = value
        case .gift: PatchgramRuntime.keyboardGiftButton = value
        case .aiEditor: PatchgramRuntime.keyboardAIEditorButton = value
        case .article: PatchgramRuntime.hideExpandInputButton = value
        case .sendAs: PatchgramRuntime.hideSendAsButton = value
        }
    }
}

private enum PatchgramKeyboardEntryTag: ItemListItemTag, Equatable {
    case recording
    func isEqual(to other: ItemListItemTag) -> Bool {
        return (other as? PatchgramKeyboardEntryTag) == self
    }
}

private struct PatchgramStickerKeyboardArguments {
    let updateButton: (PatchgramKeyboardButton, Bool) -> Void
    let presentRecordingButtonPicker: () -> Void
    let updateFormattingToolbar: (Bool) -> Void
    let updateConfirmation: (Int, Bool) -> Void
    let toggleConfirmationExpansion: () -> Void
    let updateSize: (Int32) -> Void
    let updateTimestamp: (Bool) -> Void
    let updateCaption: (Bool) -> Void
    let openCaptionExample: () -> Void
    let updateEmojiTabFirst: (Bool) -> Void
    let updateStandardEmojisFirst: (Bool) -> Void
    let updateStickerDownloads: (Bool) -> Void
    let openStickerDownloads: () -> Void
}

private enum PatchgramStickerKeyboardEntry: ItemListNodeEntry {
    case sizeHeader
    case size(Int32)
    case timestamp(Bool)
    case caption(Bool)
    case keyboardHeader
    case button(PatchgramKeyboardButton, Bool)
    case recording(Bool, Bool)
    case formattingToolbar(Bool)
    case formattingToolbarInfo
    case confirmBeforeSending([Bool], Bool)
    case emojiTabFirst(Bool)
    case standardEmojisFirst(Bool)
    case downloadStickers(Bool)
    case stickerDownloads(String)
    case downloadStickersInfo

    var section: ItemListSectionId {
        switch self {
        case .sizeHeader, .size, .timestamp: return 0
        case .caption: return 1
        case .keyboardHeader, .button, .recording, .formattingToolbar, .formattingToolbarInfo: return 2
        case .confirmBeforeSending: return 3
        case .emojiTabFirst, .standardEmojisFirst: return 4
        case .downloadStickers, .stickerDownloads, .downloadStickersInfo: return 5
        }
    }
    var stableId: Int32 {
        switch self {
        case .sizeHeader: return 0
        case .size: return 1
        case .timestamp: return 2
        case .caption: return 3
        case .keyboardHeader: return 5
        case let .button(button, _): return 6 + button.rawValue
        case .recording: return 14
        case .formattingToolbar: return 15
        case .formattingToolbarInfo: return 16
        case .confirmBeforeSending: return 17
        case .emojiTabFirst: return 18
        case .standardEmojisFirst: return 19
        case .downloadStickers: return 20
        case .stickerDownloads: return 21
        case .downloadStickersInfo: return 22
        }
    }
    static func <(lhs: Self, rhs: Self) -> Bool { lhs.stableId < rhs.stableId }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramStickerKeyboardArguments
        switch self {
        case .sizeHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("STICKERS AND EMOJI SIZE"), sectionId: self.section)
        case let .size(value):
            return PatchgramValueSliderItem(theme: presentationData.theme, title: patchgramLocalized("Size"), value: value, range: 0.0 ... 100.0, formatValue: { "\($0)%" }, sectionId: self.section, updated: arguments.updateSize)
        case let .timestamp(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramClock", theme: presentationData.theme), title: patchgramLocalized("Show timestamp"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateTimestamp)
        case let .caption(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("Chat/Context Menu/Add", theme: presentationData.theme), title: patchgramLocalized("Add Caption for Sticker"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateCaption, exampleAction: arguments.openCaptionExample, exampleAccessibilityLabel: patchgramLocalized("Show example usage"))
        case .keyboardHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("KEYBOARD"), sectionId: self.section)
        case let .button(button, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: button.icon(theme: presentationData.theme), title: patchgramLocalized(button.title), value: value, enabled: button.isEnabled, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateButton(button, value)
            })
        case let .recording(voice, roundVideo):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("Chat/Input/Text/IconMicrophone", theme: presentationData.theme), title: patchgramLocalized("Recording Button"), label: patchgramRecordingButtonLabel(voice: voice, roundVideo: roundVideo), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: arguments.presentRecordingButtonPicker, tag: PatchgramKeyboardEntryTag.recording)
        case let .formattingToolbar(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon(systemName: "bold.italic.underline", theme: presentationData.theme), title: patchgramLocalized("Formatting Toolbar"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateFormattingToolbar)
        case .formattingToolbarInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Shows formatting buttons above the keyboard in chats. With nothing selected, they format the word before the cursor.")), sectionId: self.section)
        case let .confirmBeforeSending(values, expanded):
            let names = ["Stickers", "GIF", "Voice & Round Messages"]
            let icons = ["Chat/Input/Text/AccessoryIconStickers", "PatchgramGIF", "Chat/Input/Text/IconMicrophone"]
            return ItemListExpandableSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramNotify", theme: presentationData.theme), title: patchgramLocalized("Confirm Before Sending"), value: values.contains(true), isExpanded: expanded, subItems: names.enumerated().map { index, name in
                ItemListExpandableSwitchItem.SubItem(id: index, title: patchgramLocalized(name), isSelected: values[index], isEnabled: true, icon: patchgramSettingsIcon(icons[index], theme: presentationData.theme))
            }, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateConfirmation(-1, value)
            }, selectAction: arguments.toggleConfirmationExpansion, subAction: { item in
                guard let index = item.id.base as? Int else { return }
                arguments.updateConfirmation(index, !values[index])
            })
        case let .emojiTabFirst(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramEmoji", theme: presentationData.theme), title: patchgramLocalized("Emoji tab first"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateEmojiTabFirst)
        case let .standardEmojisFirst(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramEmoji", theme: presentationData.theme), title: patchgramLocalized("Standard emojis first"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateStandardEmojisFirst)
        case let .downloadStickers(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("Chat/Context Menu/Download", theme: presentationData.theme), title: patchgramLocalized("Download Stickers"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateStickerDownloads)
        case let .stickerDownloads(label):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("Chat/Context Menu/Sticker", theme: presentationData.theme), title: patchgramLocalized("Sticker Downloads"), label: label, sectionId: self.section, style: .blocks, action: arguments.openStickerDownloads)
        case .downloadStickersInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Adds Download to sticker, emoji and pack menus: the original file, its first frame as PNG, or an animated GIF. A pack is saved as one ZIP.")), sectionId: self.section)
        }
    }
}

func patchgramStickersAndEmojisController(context: AccountContext, deepLinkEntry: String? = nil) -> ViewController {
    let deepLinkFocus = deepLinkEntry.map { PatchgramSettingsFocus(targetEntry: $0) }
    let confirmationExpanded = ValuePromise(false, ignoreRepeated: true)
    let isConfirmationExpanded = Atomic(value: false)
    let latestSettings = Atomic<PatchgramSettings>(value: .defaultSettings)
    var presentController: ((ViewController) -> Void)?
    var presentOverlay: ((ViewController) -> Void)?
    var pushController: ((ViewController) -> Void)?
    var openCaptionExample: (() -> Void)?
    var findRecordingNode: (() -> ItemListDisclosureItemNode?)?
    let arguments = PatchgramStickerKeyboardArguments(updateButton: { button, value in
        guard button.isEnabled else { return }
        let storedValue = button.isInverted ? !value : value
        button.updateRuntime(storedValue)
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
            var updated = current
            updated[keyPath: button.settingsKeyPath] = storedValue
            return updated
        }).start()
    }, presentRecordingButtonPicker: {
        let settings = latestSettings.with { $0 }
        let voice = settings.voiceRecordingButton
        let roundVideo = settings.roundVideoRecordingButton
        let apply: (Bool, Bool) -> Void = { voice, roundVideo in
            PatchgramRuntime.voiceRecordingButton = voice
            PatchgramRuntime.roundVideoRecordingButton = roundVideo
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, {
                $0.withUpdatedVoiceRecordingButton(voice).withUpdatedRoundVideoRecordingButton(roundVideo)
            }).start()
        }
        patchgramPresentSelector(context: context, sourceNode: findRecordingNode?(), presentInGlobalOverlay: presentOverlay, presentActionSheet: presentController, options: [
            (title: patchgramLocalized("Disable"), isSelected: !voice && !roundVideo, action: { apply(false, false) }),
            (title: patchgramLocalized("Voice Recording"), isSelected: voice, action: { apply(!voice, roundVideo) }),
            (title: patchgramLocalized("Round Videos"), isSelected: roundVideo, action: { apply(voice, !roundVideo) })
        ])
    }, updateFormattingToolbar: { value in
        PatchgramRuntime.formattingToolbar = value
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
            var updated = current
            updated.formattingToolbar = value
            return updated
        }).start()
    }, updateConfirmation: { index, value in
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
            var updated = current
            if index == -1 || index == 0 { updated.confirmBeforeSendingStickers = value }
            if index == -1 || index == 1 { updated.confirmBeforeSendingGIFs = value }
            if index == -1 || index == 2 { updated.confirmBeforeSendingVoiceAndRoundMessages = value }
            PatchgramRuntime.confirmBeforeSendingStickers = updated.confirmBeforeSendingStickers
            PatchgramRuntime.confirmBeforeSendingGIFs = updated.confirmBeforeSendingGIFs
            PatchgramRuntime.confirmBeforeSendingVoiceAndRoundMessages = updated.confirmBeforeSendingVoiceAndRoundMessages
            return updated
        }).start()
    }, toggleConfirmationExpansion: {
        confirmationExpanded.set(isConfirmationExpanded.modify { !$0 })
    }, updateSize: { value in
        PatchgramRuntime.stickerSize = value
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedStickerSize(value) }).start()
    }, updateTimestamp: { value in
        PatchgramRuntime.stickerTimestamp = value
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedStickerTimestamp(value) }).start()
    }, updateCaption: { value in
        PatchgramRuntime.addCaptionForSticker = value
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
            var updated = current
            updated.addCaptionForSticker = value
            return updated
        }).start()
    }, openCaptionExample: {
        openCaptionExample?()
    }, updateEmojiTabFirst: { value in
        PatchgramRuntime.emojiTabFirst = value
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
            var updated = current
            updated.emojiTabFirst = value
            return updated
        }).start()
    }, updateStandardEmojisFirst: { value in
        PatchgramRuntime.standardEmojisFirst = value
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
            var updated = current
            updated.standardEmojisFirst = value
            return updated
        }).start()
    }, updateStickerDownloads: { value in
        PatchgramRuntime.stickerDownloads = value
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
            var updated = current
            updated.stickerDownloads = value
            return updated
        }).start()
    }, openStickerDownloads: {
        pushController?(patchgramStickerDownloadsController(context: context))
    })
    // The row's label: how many downloads are running, or how many are kept.
    let stickerDownloadsLabel = combineLatest(PatchgramStickerExportManager.shared.jobs, PatchgramStickerExportStore.shared.entries)
    |> map { jobs, entries -> String in
        if !jobs.isEmpty {
            return patchgramLocalizedFormat("%@ in progress", "\(jobs.count)")
        }
        return entries.isEmpty ? "" : "\(entries.count)"
    }
    |> distinctUntilChanged
    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, patchgramSettingsSignal(accountManager: context.sharedContext.accountManager), confirmationExpanded.get(), stickerDownloadsLabel)
    |> map { presentationData, sharedData, expanded, stickerDownloadsLabel -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData
        let _ = latestSettings.swap(settings)
        let language = settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode)
        patchgramSetMenuLanguage(language)
        var entries: [PatchgramStickerKeyboardEntry] = [.sizeHeader, .size(settings.stickerSize), .timestamp(settings.stickerTimestamp), .caption(settings.addCaptionForSticker), .keyboardHeader]
        for button in PatchgramKeyboardButton.allCases {
            let storedValue = settings[keyPath: button.settingsKeyPath]
            entries.append(.button(button, button.isInverted ? !storedValue : storedValue))
        }
        entries.append(.recording(settings.voiceRecordingButton, settings.roundVideoRecordingButton))
        entries.append(.formattingToolbar(settings.formattingToolbar))
        entries.append(.formattingToolbarInfo)
        entries.append(.confirmBeforeSending([settings.confirmBeforeSendingStickers, settings.confirmBeforeSendingGIFs, settings.confirmBeforeSendingVoiceAndRoundMessages], expanded))
        entries.append(.emojiTabFirst(settings.emojiTabFirst))
        entries.append(.standardEmojisFirst(settings.standardEmojisFirst))
        entries.append(.downloadStickers(settings.stickerDownloads))
        // The list stays reachable after the switch is turned off, while it still holds something.
        if settings.stickerDownloads || !stickerDownloadsLabel.isEmpty {
            entries.append(.stickerDownloads(stickerDownloadsLabel))
        }
        entries.append(.downloadStickersInfo)
        let state = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Stickers & Emojis & Keyboard")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        return (state, (ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: patchgramPrepareDeepLinkEntries(patchgramLocalizedEntries(entries, language: language), focus: deepLinkFocus), style: .blocks, initialScrollToItem: deepLinkFocus?.initialScrollToItem(), animateChanges: true), arguments))
    }
    let controller = ItemListController(context: context, state: signal)
    deepLinkFocus?.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    presentController = { [weak controller] c in controller?.present(c, in: .window(.root)) }
    presentOverlay = { [weak controller] c in controller?.presentInGlobalOverlay(c, with: nil) }
    pushController = { [weak controller] c in controller?.push(c) }
    findRecordingNode = { [weak controller] in controller?.itemNode(forTag: PatchgramKeyboardEntryTag.recording) as? ItemListDisclosureItemNode }
    openCaptionExample = { [weak controller] in
        patchgramOpenUsageExample(context: context, link: .captionTemplate, navigationController: controller?.navigationController as? NavigationController)
    }
    return controller
}

extension PatchgramStickerKeyboardEntry: PatchgramDeepLinkEntry {
    var deepLinkEntryId: String {
        switch self {
        case .sizeHeader: return "sizeHeader"
        case .size: return "size"
        case .timestamp: return "timestamp"
        case .caption: return "caption"
        case .keyboardHeader: return "keyboardHeader"
        case .button: return "button"
        case .recording: return "recording"
        case .formattingToolbar: return "formattingToolbar"
        case .formattingToolbarInfo: return "formattingToolbarInfo"
        case .confirmBeforeSending: return "confirmBeforeSending"
        case .emojiTabFirst: return "emojiTabFirst"
        case .standardEmojisFirst: return "standardEmojisFirst"
        case .downloadStickers: return "downloadStickers"
        case .stickerDownloads: return "stickerDownloads"
        case .downloadStickersInfo: return "downloadStickersInfo"
        }
    }
}
