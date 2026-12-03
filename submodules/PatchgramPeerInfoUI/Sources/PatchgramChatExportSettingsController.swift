import AccountContext
import PatchgramDesignCore
import ChatTimerScreen
import Display
import Foundation
import ItemListPeerItem
import ItemListUI
import PresentationDataUtils
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import PatchgramPreferences
import UIKit

// Scope stock controls (date-wheel locale, Cancel and size units) to the menu language.
// The application's PresentationData and selected Telegram language stay unchanged.
private func patchgramExportPresentationData(_ presentationData: PresentationData, language: PatchgramMenuLanguage) -> PresentationData {
    let languageCode = language == .russian ? "ru" : "en"
    var dictionary = patchgramBundledEnglishStrings
    for (stockKey, menuKey) in [
        "Common.Cancel": "Cancel", "Common.Back": "Back", "Common.Done": "Done",
        "FileSize.B": "%@ B", "FileSize.KB": "%@ KB", "FileSize.MB": "%@ MB", "FileSize.GB": "%@ GB"
    ] {
        dictionary[stockKey] = patchgramLocalized(menuKey, languageCode: languageCode)
    }
    // VoiceOver labels for the three time wheels use the stock pluralized formatter.
    if language == .russian {
        for (unit, forms) in [
            "Seconds": ["секунда", "секунды", "секунд"],
            "Minutes": ["минута", "минуты", "минут"],
            "Hours": ["час", "часа", "часов"]
        ] {
            for suffix in ["0", "1", "2", "3_10", "many", "any"] {
                let form = suffix == "1" ? forms[0] : (["2", "3_10"].contains(suffix) ? forms[1] : forms[2])
                dictionary["MessageTimer.\(unit)_\(suffix)"] = "%@ \(form)"
            }
        }
    }
    let strings = PresentationStrings(primaryComponent: PresentationStrings.Component(languageCode: languageCode, localizedName: languageCode, pluralizationRulesCode: nil, dict: dictionary), secondaryComponent: nil, groupingSeparator: presentationData.dateTimeFormat.groupingSeparator)
    return presentationData.withStrings(strings)
}

private enum PatchgramChatExportMediaCategory: Int32 {
    case photos
    case videos
    case voiceMessages
    case videoMessages
    case stickers
    case gifs
    case files
}

private final class PatchgramChatExportSettingsArguments {
    let context: AccountContext
    let updateMedia: (PatchgramChatExportMediaCategory, Bool) -> Void
    let updateMediaSize: (Int64) -> Void
    let selectDate: (Bool) -> Void
    let toggleAllTopics: () -> Void
    let toggleTopic: (Int64) -> Void

    init(
        context: AccountContext,
        updateMedia: @escaping (PatchgramChatExportMediaCategory, Bool) -> Void,
        updateMediaSize: @escaping (Int64) -> Void,
        selectDate: @escaping (Bool) -> Void,
        toggleAllTopics: @escaping () -> Void,
        toggleTopic: @escaping (Int64) -> Void
    ) {
        self.context = context
        self.updateMedia = updateMedia
        self.updateMediaSize = updateMediaSize
        self.selectDate = selectDate
        self.toggleAllTopics = toggleAllTopics
        self.toggleTopic = toggleTopic
    }
}

private enum PatchgramChatExportSettingsSection: Int32 {
    case topics
    case media
    case size
    case dates
}

private enum PatchgramChatExportSettingsEntry: ItemListNodeEntry {
    case topicsHeader(String, String?)
    case topic(index: Int32, peer: EnginePeer, topic: PatchgramChatExportTopic, checked: Bool)
    case topicsLoading(String)
    case topicsFooter(String)
    case mediaHeader
    case media(PatchgramChatExportMediaCategory, String, Bool)
    case sizeHeader
    case size(Int64)
    case sizeFooter
    case datesHeader(String)
    case date(Bool, String, String)

    var section: ItemListSectionId {
        switch self {
        case .topicsHeader, .topic, .topicsLoading, .topicsFooter:
            return PatchgramChatExportSettingsSection.topics.rawValue
        case .mediaHeader, .media:
            return PatchgramChatExportSettingsSection.media.rawValue
        case .sizeHeader, .size, .sizeFooter:
            return PatchgramChatExportSettingsSection.size.rawValue
        case .datesHeader, .date:
            return PatchgramChatExportSettingsSection.dates.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .topicsHeader:
            return -100_000
        case .topicsLoading:
            return -99_998
        case let .topic(index, _, _, _):
            return -99_000 + index
        case .topicsFooter:
            return -1
        case .mediaHeader:
            return 0
        case let .media(category, _, _):
            return 1 + category.rawValue
        case .sizeHeader:
            return 20
        case .size:
            return 21
        case .sizeFooter:
            return 22
        case .datesHeader:
            return 30
        case let .date(isFrom, _, _):
            return isFrom ? 31 : 32
        }
    }

    static func <(lhs: PatchgramChatExportSettingsEntry, rhs: PatchgramChatExportSettingsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramChatExportSettingsArguments
        switch self {
        case let .topicsHeader(text, actionText):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, actionText: actionText, action: actionText == nil ? nil : {
                arguments.toggleAllTopics()
            }, sectionId: self.section)
        case let .topic(_, peer, topic, checked):
            // The forum's own topic row: draws the topic's real icon (custom emoji or the coloured
            // bubble) and puts the check on the left, clear of it.
            return ItemListPeerItem(
                presentationData: presentationData,
                systemStyle: .glass,
                dateTimeFormat: PresentationDateTimeFormat(),
                nameDisplayOrder: presentationData.nameDisplayOrder,
                context: arguments.context,
                peer: peer,
                threadInfo: EngineMessageHistoryThread.Info(title: topic.title, icon: topic.iconFileId, iconColor: topic.iconColor),
                height: .generic,
                presence: nil,
                text: .none,
                label: .none,
                editing: ItemListPeerItemEditing(editable: false, editing: false, revealed: false),
                switchValue: ItemListPeerItemSwitch(value: checked, style: .leftCheck),
                enabled: true,
                selectable: true,
                highlightable: false,
                sectionId: self.section,
                action: {
                    arguments.toggleTopic(topic.id)
                },
                setPeerIdWithRevealedOptions: { _, _ in
                },
                removePeer: { _ in
                }
            )
        case let .topicsLoading(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .topicsFooter(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case .mediaHeader:
            return ItemListSectionHeaderItem(
                presentationData: presentationData,
                text: patchgramLocalized("MEDIA"),
                sectionId: self.section
            )
        case let .media(category, title, value):
            return ItemListSwitchItem(
                presentationData: presentationData,
                systemStyle: .glass,
                title: title,
                value: value,
                sectionId: self.section,
                style: .blocks,
                updated: { value in
                    arguments.updateMedia(category, value)
                }
            )
        case .sizeHeader:
            return ItemListSectionHeaderItem(
                presentationData: presentationData,
                text: patchgramLocalized("TOTAL EXPORT LIMIT"),
                sectionId: self.section
            )
        case let .size(value):
            return PatchgramChatExportSizeLimitItem(
                theme: presentationData.theme,
                strings: presentationData.strings,
                systemStyle: .glass,
                decimalSeparator: presentationData.dateTimeFormat.decimalSeparator,
                value: value,
                sectionId: self.section,
                updated: { value in
                    arguments.updateMediaSize(value)
                }
            )
        case let .datesHeader(title):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: title, sectionId: self.section)
        case let .date(isFrom, title, label):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: label, sectionId: self.section, style: .blocks, action: {
                arguments.selectDate(isFrom)
            })
        case .sizeFooter:
            return ItemListTextItem(
                presentationData: presentationData,
                text: .plain(patchgramLocalized("The limit applies to the export as a whole. Media is added smallest first until the limit is reached — anything that no longer fits is left out of the archive.")),
                sectionId: self.section
            )
        }
    }
}

private func patchgramChatExportSettingsEntries(
    configuration: PatchgramChatExportConfiguration,
    presentationData: PresentationData,
    forumPeer: EnginePeer?,
    isForum: Bool,
    topics: [PatchgramChatExportTopic]?
) -> [PatchgramChatExportSettingsEntry] {
    let languageCode = presentationData.strings.baseLanguageCode
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: languageCode)
    formatter.dateStyle = .medium
    formatter.timeStyle = .medium
    var entries: [PatchgramChatExportSettingsEntry] = []
    if isForum {
        let actionText: String?
        if let topics, !topics.isEmpty {
            actionText = patchgramLocalized(configuration.topicIds == nil ? "Deselect All" : "Select All")
        } else {
            actionText = nil
        }
        entries.append(.topicsHeader(patchgramLocalized("TOPICS"), actionText))
        if let topics, let forumPeer {
            for (index, topic) in topics.prefix(900).enumerated() {
                let checked = configuration.topicIds?.contains(topic.id) ?? true
                entries.append(.topic(index: Int32(index), peer: forumPeer, topic: topic, checked: checked))
            }
        } else {
            entries.append(.topicsLoading(patchgramLocalized("Loading topics…")))
        }
        entries.append(.topicsFooter(patchgramLocalized("The export opens on a list of the selected topics; each topic shows its own messages.")))
    }
    return entries + [
        .mediaHeader,
        .media(.photos, patchgramLocalized("Photos"), configuration.includePhotos),
        .media(.videos, patchgramLocalized("Videos"), configuration.includeVideos),
        .media(.voiceMessages, patchgramLocalized("Voice messages"), configuration.includeVoiceMessages),
        .media(.videoMessages, patchgramLocalized("Video messages"), configuration.includeVideoMessages),
        .media(.stickers, patchgramLocalized("Stickers"), configuration.includeStickers),
        .media(.gifs, patchgramLocalized("GIFs"), configuration.includeGifs),
        .media(.files, patchgramLocalized("Files"), configuration.includeFiles),
        .sizeHeader,
        .size(configuration.mediaSizeLimit),
        .sizeFooter,
        .datesHeader(patchgramLocalized("Export dates")),
        .date(true, patchgramLocalized("From date"), configuration.fromDate.map { formatter.string(from: $0) } ?? patchgramLocalized("Beginning")),
        .date(false, patchgramLocalized("To date"), configuration.toDate.map { formatter.string(from: $0) } ?? patchgramLocalized("Now"))
    ]
}

/// `forumPeerId` turns on the topic picker; the topics are loaded from the server.
public func patchgramChatExportSettingsController(
    context: AccountContext,
    forumPeerId: EnginePeer.Id? = nil,
    initialConfiguration: PatchgramChatExportConfiguration = PatchgramChatExportConfiguration(),
    completion: @escaping (PatchgramChatExportConfiguration) -> Void
) -> ViewController {
    let forumPeerPromise = Promise<EnginePeer?>(nil)
    if let forumPeerId {
        forumPeerPromise.set(context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: forumPeerId)))
    }
    // The menu-language strings are rebuilt from the app's presentation data; reuse the result while
    // that input is unchanged. ItemListController compares strings by identity, and a fresh copy on
    // every state update made it rebuild (and flash) the Cancel and Export buttons on each tap.
    let localizedPresentationData = Atomic<(source: PresentationData, language: PatchgramMenuLanguage, value: PresentationData)?>(value: nil)
    let topicsPromise = Promise<[PatchgramChatExportTopic]?>(nil)
    let topicsValue = Atomic<[PatchgramChatExportTopic]?>(value: nil)
    if let forumPeerId {
        topicsPromise.set(context.engine.messages.patchgramChatExportForumTopics(peerId: forumPeerId)
        |> map { topics -> [PatchgramChatExportTopic]? in
            let value = topics ?? []
            let _ = topicsValue.swap(value)
            return value
        })
    }
    let stateValue = Atomic<PatchgramChatExportConfiguration>(value: initialConfiguration)
    let statePromise = ValuePromise<PatchgramChatExportConfiguration>(initialConfiguration, ignoreRepeated: true)

    let updateState: ((PatchgramChatExportConfiguration) -> PatchgramChatExportConfiguration) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }

    var dismissImpl: ((() -> Void)?) -> Void = { completion in completion?() }
    var presentDateImpl: ((Bool) -> Void)?
    let arguments = PatchgramChatExportSettingsArguments(
        context: context,
        updateMedia: { category, value in
            updateState { current in
                var current = current
                switch category {
                case .photos:
                    current.includePhotos = value
                case .videos:
                    current.includeVideos = value
                case .voiceMessages:
                    current.includeVoiceMessages = value
                case .videoMessages:
                    current.includeVideoMessages = value
                case .stickers:
                    current.includeStickers = value
                case .gifs:
                    current.includeGifs = value
                case .files:
                    current.includeFiles = value
                }
                return current
            }
        },
        updateMediaSize: { value in
            updateState { current in
                var current = current
                current.mediaSizeLimit = value
                return current
            }
        },
        selectDate: { isFrom in
            presentDateImpl?(isFrom)
        },
        toggleAllTopics: {
            updateState { current in
                var current = current
                // "Select All" selects every topic; with everything selected it reads "Deselect All".
                current.topicIds = current.topicIds == nil ? Set() : nil
                return current
            }
        },
        toggleTopic: { topicId in
            let allIds = Set((topicsValue.with { $0 } ?? []).map(\.id))
            updateState { current in
                var current = current
                var selected = current.topicIds ?? allIds
                if selected.contains(topicId) {
                    selected.remove(topicId)
                } else {
                    selected.insert(topicId)
                }
                current.topicIds = (!allIds.isEmpty && selected == allIds) ? nil : selected
                return current
            }
        }
    )

    let signal = combineLatest(
        queue: .mainQueue(),
        context.sharedContext.presentationData,
        statePromise.get(),
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager),
        topicsPromise.get(),
        forumPeerPromise.get()
    )
    |> map { presentationData, configuration, sharedData, topics, forumPeer -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData
        let language = settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode)
        patchgramSetMenuLanguage(language)
        let sourcePresentationData = presentationData
        let presentationData = localizedPresentationData.modify { current in
            if let current, current.source === sourcePresentationData, current.language == language {
                return current
            }
            return (sourcePresentationData, language, patchgramExportPresentationData(sourcePresentationData, language: language))
        }!.value
        let leftButton = ItemListNavigationButton(
            content: .text(presentationData.strings.Common_Cancel),
            style: .regular,
            enabled: true,
            action: {
                dismissImpl(nil)
            }
        )
        let rightButton = ItemListNavigationButton(
            content: .text(patchgramLocalized("Export")),
            style: .bold,
            enabled: forumPeerId == nil || configuration.topicIds?.isEmpty != true,
            action: {
                var configuration = stateValue.with { $0 }
                if forumPeerId == nil {
                    configuration.topicIds = nil
                }
                dismissImpl { completion(configuration) }
            }
        )
        let controllerState = ItemListControllerState(
            presentationData: ItemListPresentationData(presentationData),
            title: .text(patchgramLocalized("Chat export")),
            leftNavigationButton: leftButton,
            rightNavigationButton: rightButton,
            backNavigationButton: nil,
            animateChanges: true
        )
        let listState = ItemListNodeState(
            presentationData: ItemListPresentationData(presentationData),
            entries: patchgramChatExportSettingsEntries(configuration: configuration, presentationData: presentationData, forumPeer: forumPeer, isForum: forumPeerId != nil, topics: topics),
            style: .blocks,
            animateChanges: true
        )
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    controller.navigationPresentation = .modal
    var dismissing = false
    dismissImpl = { [weak controller] completion in
        guard let controller, !dismissing else { return }
        dismissing = true
        if controller.navigationController is NavigationController {
            // modalSheet presentation pushes a modal navigation entry. Remove that entry,
            // so the navigation container also restores the underlying screen's geometry.
            controller.dismiss(completion: completion)
        } else if let node = controller.displayNode as? ItemListControllerNode {
            node.animateOut(completion: completion)
        } else {
            controller.dismiss(completion: completion)
        }
    }
    presentDateImpl = { [weak controller] isFrom in
        guard let controller else { return }
        let configuration = stateValue.with { $0 }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let beginning = Date(timeIntervalSince1970: 1376438400)
        let today = Date()
        let language = patchgramCurrentMenuLanguage()
        let localPresentationData = patchgramExportPresentationData(presentationData, language: language)
        let updateDate: (Date?) -> Void = { date in
            updateState { current in
                var current = current
                if isFrom { current.fromDate = date } else { current.toDate = date }
                return current
            }
        }
        let picker = ChatTimerScreen(
            context: context,
            updatedPresentationData: (
                initial: localPresentationData,
                signal: context.sharedContext.presentationData |> map { patchgramExportPresentationData($0, language: language) }
            ),
            configuration: ChatTimerScreen.Configuration(
                style: .default,
                title: { _ in patchgramLocalized(isFrom ? "From date" : "To date") },
                picker: .dateTimeSeconds,
                currentValue: Int32(clamping: Int64(((isFrom ? configuration.fromDate : configuration.toDate) ?? today).timeIntervalSince1970)),
                minimumDate: isFrom ? beginning : (configuration.fromDate ?? beginning),
                maximumDate: isFrom ? (configuration.toDate ?? today) : today,
                pickerValueMapping: .rawTimestamp,
                primaryActionTitle: { _, _, _ in patchgramLocalized("Done") },
                secondaryAction: ChatTimerScreen.Configuration.SecondaryAction(
                    title: { _ in patchgramLocalized("All dates") },
                    style: .accent,
                    value: { nil }
                )
            ),
            completion: { value in
                updateDate(value.map { Date(timeIntervalSince1970: Double($0)) })
            }
        )
        controller.present(picker, in: .window(.root))
    }
    return controller
}
