import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramPresentationData
import TelegramUIPreferences
import PatchgramPreferences
import ItemListUI
import ItemListPeerItem
import ItemListPeerActionItem
import PresentationDataUtils
import AccountContext
import ChatListUI
import ContextUI
import StorageUsageScreen
import PatchgramDesignCore

// Patchgram "Extended essentials — Cache": what the feature is holding on to, and how to get rid of it.
//
// The saved material has no store of its own — a deleted message stays where it was and an edit
// history rides on the live message — so both the sizes and the clearing come from a walk of the
// history in TelegramCore. The walk is not instant, which is why the screen shows what it has and
// says so while it is still counting.

// Smallest first, "no limit" at the far end — the same reading order the storage screens use.
private let patchgramExtendedCacheLimitOptions: [Int32] = [100, 500, 1024, 5 * 1024, 0]
// In hours, listed the way the storage menu lists them: never at the top, then down to an hour.
private let patchgramExtendedCacheAutoRemoveOptions: [Int32] = [0, 24 * 30, 24 * 7, 24, 1]

private func patchgramExtendedCacheAutoRemoveHours(_ settings: PatchgramSettings, _ category: PatchgramExtendedCachePeerCategory) -> Int32 {
    switch category {
    case .privateChats:
        return settings.extendedCacheAutoRemovePrivateHours
    case .groups:
        return settings.extendedCacheAutoRemoveGroupHours
    case .channels:
        return settings.extendedCacheAutoRemoveChannelHours
    }
}

private func patchgramExtendedCachePeerCategoryTitle(_ category: PatchgramExtendedCachePeerCategory) -> String {
    switch category {
    case .privateChats:
        return patchgramLocalized("Private Chats")
    case .groups:
        return patchgramLocalized("Group Chats")
    case .channels:
        return patchgramLocalized("Channels")
    }
}

private func patchgramExtendedCachePeerCategoryIcon(_ category: PatchgramExtendedCachePeerCategory) -> UIImage? {
    // The storage screen's own glyphs, so the two sections read as the same thing said twice.
    switch category {
    case .privateChats:
        return PresentationResourcesSettings.privateChats
    case .groups:
        return PresentationResourcesSettings.groups
    case .channels:
        return PresentationResourcesSettings.channels
    }
}

/// Which section a stored exception belongs to, from the id alone. A supergroup and a channel share
/// an id namespace, so this is the screen's best answer without the chat itself; the peers are
/// resolved on the exceptions screen, which sorts them properly there.
private func patchgramExtendedCachePeerCategory(ofPeerId peerId: Int64) -> PatchgramExtendedCachePeerCategory {
    let namespace = EnginePeer.Id(peerId).namespace
    if namespace == Namespaces.Peer.CloudGroup {
        return .groups
    }
    if namespace == Namespaces.Peer.CloudChannel {
        return .channels
    }
    return .privateChats
}

private func patchgramExtendedCachePeerCategory(ofPeer peer: EnginePeer) -> PatchgramExtendedCachePeerCategory {
    switch peer {
    case .legacyGroup:
        return .groups
    case let .channel(channel):
        if case .broadcast = channel.info {
            return .channels
        }
        return .groups
    default:
        return .privateChats
    }
}

private func patchgramExtendedCacheExceptionCountText(_ count: Int) -> String {
    return count == 1 ? patchgramLocalized("1 exception") : patchgramLocalizedFormat("%d exceptions", count)
}

private func patchgramExtendedCacheAutoRemoveTitle(_ hours: Int32) -> String {
    switch hours {
    case 1:
        return patchgramLocalized("1 Hour")
    case 24:
        return patchgramLocalized("1 Day")
    case 24 * 7:
        return patchgramLocalized("1 Week")
    case 24 * 30:
        return patchgramLocalized("1 Month")
    default:
        return patchgramLocalized("Never")
    }
}

private func patchgramExtendedCacheLimitTitle(_ megabytes: Int32) -> String {
    if megabytes <= 0 {
        return patchgramLocalized("No Limit")
    }
    if megabytes >= 1024 && megabytes % 1024 == 0 {
        return "\(megabytes / 1024) GB"
    }
    return "\(megabytes) MB"
}

private func patchgramExtendedCacheKindTitle(_ kind: PatchgramExtendedCacheKind) -> String {
    switch kind {
    case .messages:
        return patchgramLocalized("Messages")
    case .photos:
        return patchgramLocalized("Photos")
    case .videos:
        return patchgramLocalized("Videos")
    case .stickers:
        return patchgramLocalized("Stickers")
    case .files:
        return patchgramLocalized("Files")
    case .voiceMessages:
        return patchgramLocalized("Voice Messages")
    case .roundVideos:
        return patchgramLocalized("Round Videos")
    }
}

private func patchgramExtendedCacheKindIcon(_ kind: PatchgramExtendedCacheKind, theme: PresentationTheme) -> UIImage? {
    let name: String
    switch kind {
    case .messages:
        name = "PatchgramText"
    case .photos:
        name = "PatchgramPhoto"
    case .videos:
        name = "Chat/Attach Menu/Video"
    case .stickers:
        name = "PatchgramEmoji"
    case .files:
        name = "Chat/Context Menu/File"
    case .voiceMessages:
        name = "PatchgramMic"
    case .roundVideos:
        name = "Chat/Input/Text/IconVideo"
    }
    return patchgramSettingsIcon(name, theme: theme)
}

private enum PatchgramExtendedCacheEntryTag: ItemListItemTag {
    case autoRemoveCategory(PatchgramExtendedCachePeerCategory)

    func isEqual(to other: ItemListItemTag) -> Bool {
        if case let .autoRemoveCategory(category) = self, case let .autoRemoveCategory(otherCategory) = other as? PatchgramExtendedCacheEntryTag {
            return category == otherCategory
        }
        return false
    }
}

private final class PatchgramExtendedCacheArguments {
    let clearKind: (PatchgramExtendedCacheKind) -> Void
    let clearAll: () -> Void
    let updateLimit: (Int32) -> Void
    let presentAutoRemovePicker: (PatchgramExtendedCachePeerCategory) -> Void
    let openExceptions: () -> Void

    init(clearKind: @escaping (PatchgramExtendedCacheKind) -> Void, clearAll: @escaping () -> Void, updateLimit: @escaping (Int32) -> Void, presentAutoRemovePicker: @escaping (PatchgramExtendedCachePeerCategory) -> Void, openExceptions: @escaping () -> Void) {
        self.clearKind = clearKind
        self.clearAll = clearAll
        self.updateLimit = updateLimit
        self.presentAutoRemovePicker = presentAutoRemovePicker
        self.openExceptions = openExceptions
    }
}

private enum PatchgramExtendedCacheSection: Int32 {
    case kinds
    case limit
    case autoRemove
}

private enum PatchgramExtendedCacheEntry: ItemListNodeEntry {
    case kindsHeader(String)
    case kind(PatchgramExtendedCacheKind, String, Bool)
    case kindsFooter
    case limitHeader
    case limit(PresentationTheme, Int32)
    case limitFooter
    case autoRemoveHeader
    case autoRemoveCategory(PatchgramExtendedCachePeerCategory, Int32, Int)
    case autoRemoveExceptions(Int)
    case autoRemoveFooter

    var section: ItemListSectionId {
        switch self {
        case .kindsHeader, .kind, .kindsFooter:
            return PatchgramExtendedCacheSection.kinds.rawValue
        case .limitHeader, .limit, .limitFooter:
            return PatchgramExtendedCacheSection.limit.rawValue
        case .autoRemoveHeader, .autoRemoveCategory, .autoRemoveExceptions, .autoRemoveFooter:
            return PatchgramExtendedCacheSection.autoRemove.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .kindsHeader:
            return 0
        case let .kind(kind, _, _):
            return 10 + kind.rawValue
        case .kindsFooter:
            return 30
        case .limitHeader:
            return 31
        case .limit:
            return 32
        case .limitFooter:
            return 33
        case .autoRemoveHeader:
            return 34
        case let .autoRemoveCategory(category, _, _):
            return 40 + category.rawValue
        case .autoRemoveExceptions:
            return 50
        case .autoRemoveFooter:
            return 51
        }
    }

    static func <(lhs: PatchgramExtendedCacheEntry, rhs: PatchgramExtendedCacheEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramExtendedCacheArguments
        switch self {
        case .limitHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("MAXIMUM SIZE"), sectionId: self.section)
        case let .limit(theme, megabytes):
            let index = patchgramExtendedCacheLimitOptions.firstIndex(of: megabytes) ?? patchgramExtendedCacheLimitOptions.count - 1
            return PatchgramDiscreteSliderItem(theme: theme, titles: patchgramExtendedCacheLimitOptions.map(patchgramExtendedCacheLimitTitle), index: index, sectionId: self.section, updated: { index in
                arguments.updateLimit(patchgramExtendedCacheLimitOptions[max(0, min(patchgramExtendedCacheLimitOptions.count - 1, index))])
            })
        case .limitFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Once what is kept goes past this, the oldest of it is dropped. Checked once per launch, because finding the saved material means going through the history.")), sectionId: self.section)
        case .autoRemoveHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("AUTO-REMOVE SAVED"), sectionId: self.section)
        case let .autoRemoveCategory(category, days, exceptionCount):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramExtendedCachePeerCategoryIcon(category), title: patchgramExtendedCachePeerCategoryTitle(category), label: patchgramExtendedCacheAutoRemoveTitle(days), additionalDetailLabel: exceptionCount == 0 ? nil : patchgramExtendedCacheExceptionCountText(exceptionCount), sectionId: self.section, style: .blocks, disclosureStyle: .optionArrows, action: {
                arguments.presentAutoRemovePicker(category)
            }, tag: PatchgramExtendedCacheEntryTag.autoRemoveCategory(category))
        case let .autoRemoveExceptions(count):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramShield", theme: presentationData.theme), title: patchgramLocalized("Exceptions"), label: count == 0 ? patchgramLocalized("None") : "\(count)", labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.openExceptions()
            })
        case .autoRemoveFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Saved material older than this is dropped on its own. Exceptions are left alone by both automatic cleanups — clearing by hand still takes them.")), sectionId: self.section)
        case let .kindsHeader(total):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: total, sectionId: self.section)
        case let .kind(kind, label, enabled):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramExtendedCacheKindIcon(kind, theme: presentationData.theme), title: patchgramExtendedCacheKindTitle(kind), enabled: enabled, label: label, labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.clearKind(kind)
            })
        case .kindsFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Clearing a kind drops the deleted messages of that kind and the copies kept beside burned ones. A message that is still in the chat stays there — only its saved edit history goes.")), sectionId: self.section)
        }
    }
}

public func patchgramExtendedCacheController(context: AccountContext) -> ViewController {
    var presentControllerImpl: ((ViewController, Any?) -> Void)?
    var presentInGlobalOverlayImpl: ((ViewController) -> Void)?
    var pushControllerImpl: ((ViewController) -> Void)?
    var findCategoryNodeImpl: ((PatchgramExtendedCachePeerCategory) -> ItemListDisclosureItemNode?)?
    // The exceptions entry at the foot of each menu: who they are, drawn the way the storage screen
    // draws it. Empty when that kind of chat has none, and then an "add" entry stands there instead.
    var patchgramExtendedCacheExceptionsMenuItem: ((PatchgramExtendedCachePeerCategory) -> [ContextMenuItem])?
    var patchgramExtendedCacheHasExceptions: ((PatchgramExtendedCachePeerCategory) -> Bool)?
    let latestExceptionPeers = Atomic<[EnginePeer]>(value: [])
    let latestSettingsValue = Atomic<PatchgramSettings>(value: PatchgramSettings.defaultSettings)
    var hasLoadedSettings = false

    let statsPromise = Promise<PatchgramExtendedCacheStats?>(nil)
    let reload: () -> Void = {
        statsPromise.set(.single(nil)
        |> then(patchgramExtendedCacheStats(account: context.account)
        |> map(Optional.init)))
    }
    reload()

    let clearingPromise = ValuePromise<Bool>(false, ignoreRepeated: true)

    let performClear: (Set<PatchgramExtendedCacheKind>) -> Void = { kinds in
        clearingPromise.set(true)
        let _ = (patchgramClearExtendedCache(account: context.account, kinds: kinds)
        |> deliverOnMainQueue).start(completed: {
            clearingPromise.set(false)
            reload()
        })
    }

    let confirmClear: (String, Set<PatchgramExtendedCacheKind>) -> Void = { text, kinds in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        presentControllerImpl?(textAlertController(context: context, title: nil, text: text, actions: [
            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
            TextAlertAction(type: .destructiveAction, title: patchgramLocalized("Clear"), action: {
                performClear(kinds)
            })
        ]), nil)
    }

    // Applying a new ceiling means walking the whole history, and the slider hands over a value on
    // every position it passes. So the work waits for the hand to settle: each change replaces the
    // pending one, and only the value it comes to rest on is ever enforced.
    let enforceDisposable = MetaDisposable()
    let enforceSoon: () -> Void = {
        enforceDisposable.set((Signal<Void, NoError>.complete()
        |> delay(1.5, queue: Queue.mainQueue())
        |> deliverOnMainQueue).start(completed: {
            let settings = latestSettingsValue.with { $0 }
            // Deletes kept material, so it needs the lease at the moment it runs — not only when
            // the row that led here was visible.
            guard PatchgramRuntime.extendedCachePolicyActive else {
                return
            }
            let maximumAgeHours: [PatchgramExtendedCachePeerCategory: Int32] = [
                .privateChats: settings.extendedCacheAutoRemovePrivateHours,
                .groups: settings.extendedCacheAutoRemoveGroupHours,
                .channels: settings.extendedCacheAutoRemoveChannelHours
            ]
            guard settings.extendedCacheLimitMegabytes > 0 || maximumAgeHours.values.contains(where: { $0 > 0 }) || settings.extendedCachePeerExceptions.values.contains(where: { $0 > 0 }) else {
                return
            }
            let excludedKinds = Set(settings.extendedCacheAutoRemoveExcludedKinds.compactMap(PatchgramExtendedCacheKind.init(rawValue:)))
            let _ = (patchgramEnforceExtendedCacheLimit(
                account: context.account,
                limitBytes: Int64(settings.extendedCacheLimitMegabytes) * 1024 * 1024,
                maximumAgeHours: maximumAgeHours,
                excludedKinds: excludedKinds,
                peerExceptions: settings.extendedCachePeerExceptions,
                referenceTimestamp: Int32(Date().timeIntervalSince1970)
            )
            |> deliverOnMainQueue).start(completed: {
                reload()
            })
        }))
    }

    let arguments = PatchgramExtendedCacheArguments(
        clearKind: { kind in
            confirmClear(patchgramLocalized("Clear what was saved of this kind? This cannot be undone."), [kind])
        },
        clearAll: {
            confirmClear(patchgramLocalized("Clear everything Extended Essentials has saved? This cannot be undone."), Set(PatchgramExtendedCacheKind.allCases))
        },
        updateLimit: { megabytes in
            PatchgramRuntime.extendedCacheLimitMegabytes = megabytes
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                var settings = settings
                settings.extendedCacheLimitMegabytes = megabytes
                return settings
            }).start()
        },
        presentAutoRemovePicker: { category in
            let current = patchgramExtendedCacheAutoRemoveHours(latestSettingsValue.with { $0 }, category)
            patchgramPresentSelector(
                context: context,
                sourceNode: findCategoryNodeImpl?(category),
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: { c in
                    presentControllerImpl?(c, nil)
                },
                options: patchgramExtendedCacheAutoRemoveOptions.map { hours in
                    return (title: patchgramExtendedCacheAutoRemoveTitle(hours), isSelected: hours == current, action: {
                        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                            var settings = settings
                            switch category {
                            case .privateChats:
                                settings.extendedCacheAutoRemovePrivateHours = hours
                                PatchgramRuntime.extendedCacheAutoRemovePrivateHours = hours
                            case .groups:
                                settings.extendedCacheAutoRemoveGroupHours = hours
                                PatchgramRuntime.extendedCacheAutoRemoveGroupHours = hours
                            case .channels:
                                settings.extendedCacheAutoRemoveChannelHours = hours
                                PatchgramRuntime.extendedCacheAutoRemoveChannelHours = hours
                            }
                            return settings
                        }).start()
                    })
                },
                // Below a separator, the way the storage screen ends the same menu: the exceptions
                // for this kind of chat, showing who they are.
                customItems: patchgramExtendedCacheExceptionsMenuItem?(category) ?? [],
                extraOptions: patchgramExtendedCacheHasExceptions?(category) == true ? [] : [
                    (title: patchgramLocalized("Add Exception"), iconName: category == .privateChats ? "Chat/Context Menu/AddUser" : "Location/CreateGroupIcon", isDestructive: false, action: {
                        pushControllerImpl?(patchgramExtendedCacheCategoryExceptionsController(context: context, category: category))
                    })
                ]
            )
        },
        openExceptions: {
            pushControllerImpl?(patchgramExtendedCacheExceptionsController(context: context))
        }
    )

    // Resolving the exception chats goes through the same queue the counting walk holds, so it is
    // kept out of the way of the first draw: the screen opens on what it already knows and the
    // chats arrive when they arrive.
    let exceptionPeersSignal: Signal<[EnginePeer], NoError> = patchgramSettingsSignal(accountManager: context.sharedContext.accountManager)
    |> map { sharedData -> [Int64] in
        let settings = sharedData
        return settings.extendedCachePeerExceptions.keys.sorted()
    }
    |> distinctUntilChanged
    |> mapToSignal { peerIds -> Signal<[EnginePeer], NoError> in
        guard !peerIds.isEmpty else {
            return .single([])
        }
        return .single([])
        |> then(context.engine.data.subscribe(EngineDataMap(peerIds.map { TelegramEngine.EngineData.Item.Peer.Peer(id: EnginePeer.Id($0)) }))
        |> map { peers in
            return peers.values.compactMap { $0 }
        })
    }

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager),
        statsPromise.get(),
        clearingPromise.get(),
        exceptionPeersSignal
    )
    |> deliverOnMainQueue
    |> map { presentationData, sharedData, stats, isClearing, exceptionPeers -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData
        let previousSettings = latestSettingsValue.swap(settings)
        if hasLoadedSettings && (previousSettings.extendedCacheLimitMegabytes != settings.extendedCacheLimitMegabytes
            || previousSettings.extendedCacheAutoRemovePrivateHours != settings.extendedCacheAutoRemovePrivateHours
            || previousSettings.extendedCacheAutoRemoveGroupHours != settings.extendedCacheAutoRemoveGroupHours
            || previousSettings.extendedCacheAutoRemoveChannelHours != settings.extendedCacheAutoRemoveChannelHours
            || previousSettings.extendedCacheAutoRemoveExcludedKinds != settings.extendedCacheAutoRemoveExcludedKinds
            || previousSettings.extendedCachePeerExceptions != settings.extendedCachePeerExceptions) {
            enforceSoon()
        }
        hasLoadedSettings = true
        let _ = latestExceptionPeers.swap(exceptionPeers)

        var entries: [PatchgramExtendedCacheEntry] = []

        let header: String
        if let stats {
            header = patchgramLocalized("SAVED") + " — " + dataSizeString(Int(stats.totalSize), formatting: DataSizeStringFormatting(presentationData: presentationData))
        } else {
            header = patchgramLocalized("SAVED") + " — " + patchgramLocalized("Counting…")
        }
        entries.append(.kindsHeader(header))
        for kind in PatchgramExtendedCacheKind.allCases {
            let label: String
            var enabled = false
            if let stats {
                let kindStats = stats.stats(for: kind)
                if kindStats.count == 0 {
                    label = patchgramLocalized("Empty")
                } else {
                    label = dataSizeString(Int(kindStats.size), formatting: DataSizeStringFormatting(presentationData: presentationData))
                    enabled = !isClearing
                }
            } else {
                label = ""
            }
            entries.append(.kind(kind, label, enabled))
        }
        entries.append(.kindsFooter)

        entries.append(.limitHeader)
        entries.append(.limit(presentationData.theme, settings.extendedCacheLimitMegabytes))
        entries.append(.limitFooter)

        entries.append(.autoRemoveHeader)
        for category in PatchgramExtendedCachePeerCategory.allCases {
            let exceptionCount = exceptionPeers.filter { patchgramExtendedCachePeerCategory(ofPeer: $0) == category }.count
            entries.append(.autoRemoveCategory(category, patchgramExtendedCacheAutoRemoveHours(settings, category), exceptionCount))
        }
        entries.append(.autoRemoveFooter)

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Cache")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        // "Clear All" rides at the bottom of the screen as a floating pill rather than as the last
        // row, so it stays reachable while the list is scrolled.
        let footerItem = PatchgramActionFooterItem(theme: presentationData.theme, title: patchgramLocalized("Clear All"), isEnabled: !isClearing && (stats?.totalCount ?? 0) > 0, action: {
            arguments.clearAll()
        })
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, footerItem: footerItem, animateChanges: false)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    presentControllerImpl = { [weak controller] c, a in
        controller?.present(c, in: .window(.root), with: a)
    }
    presentInGlobalOverlayImpl = { [weak controller] c in
        controller?.presentInGlobalOverlay(c)
    }
    pushControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    let categoryExceptionPeers: (PatchgramExtendedCachePeerCategory) -> [EnginePeer] = { category in
        return latestExceptionPeers.with { $0 }.filter { patchgramExtendedCachePeerCategory(ofPeer: $0) == category }
    }
    patchgramExtendedCacheHasExceptions = { category in
        return !categoryExceptionPeers(category).isEmpty
    }
    patchgramExtendedCacheExceptionsMenuItem = { category in
        let peers = categoryExceptionPeers(category)
        guard !peers.isEmpty else {
            return []
        }
        return [.custom(MultiplePeerAvatarsContextItem(context: context, peers: Array(peers.prefix(3)), totalCount: peers.count, action: { c, _ in
            c.dismiss(completion: {})
            pushControllerImpl?(patchgramExtendedCacheCategoryExceptionsController(context: context, category: category))
        }), false)]
    }
    findCategoryNodeImpl = { [weak controller] category in
        // By tag rather than by position: the rows above these come and go with the counting, and
        // an anchor picked by index lands on whatever happens to be there — which is how the menu
        // ended up opening against the top of the screen.
        return controller?.itemNode(forTag: PatchgramExtendedCacheEntryTag.autoRemoveCategory(category)) as? ItemListDisclosureItemNode
    }
    controller.didDisappear = { _ in
        // Disappearance also happens when opening Exceptions. Keep the reusable disposable alive
        // so changes on that screen and later slider changes can still schedule cleanup.
        enforceDisposable.set(nil)
    }
    return controller
}

/// The kinds the automatic cleanups leave alone.
private func patchgramExtendedCacheExceptionsController(context: AccountContext) -> ViewController {
    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager)
    )
    |> deliverOnMainQueue
    |> map { presentationData, sharedData -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData

        var entries: [PatchgramExtendedCacheExceptionEntry] = []
        entries.append(.header)
        for kind in PatchgramExtendedCacheKind.allCases {
            entries.append(.kind(kind, settings.extendedCacheAutoRemoveExcludedKinds.contains(kind.rawValue)))
        }
        entries.append(.footer)

        let arguments = PatchgramExtendedCacheExceptionsArguments(updateKind: { kind, excluded in
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                var settings = settings
                if excluded {
                    settings.extendedCacheAutoRemoveExcludedKinds.insert(kind.rawValue)
                } else {
                    settings.extendedCacheAutoRemoveExcludedKinds.remove(kind.rawValue)
                }
                PatchgramRuntime.extendedCacheAutoRemoveExcludedKinds = settings.extendedCacheAutoRemoveExcludedKinds
                return settings
            }).start()
        })

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Exceptions")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: false)
        return (controllerState, (listState, arguments))
    }

    return ItemListController(context: context, state: signal)
}

private final class PatchgramExtendedCacheExceptionsArguments {
    let updateKind: (PatchgramExtendedCacheKind, Bool) -> Void

    init(updateKind: @escaping (PatchgramExtendedCacheKind, Bool) -> Void) {
        self.updateKind = updateKind
    }
}

private enum PatchgramExtendedCacheExceptionEntry: ItemListNodeEntry {
    case header
    case kind(PatchgramExtendedCacheKind, Bool)
    case footer

    var section: ItemListSectionId {
        return 0
    }

    var stableId: Int32 {
        switch self {
        case .header:
            return 0
        case let .kind(kind, _):
            return 10 + kind.rawValue
        case .footer:
            return 30
        }
    }

    static func <(lhs: PatchgramExtendedCacheExceptionEntry, rhs: PatchgramExtendedCacheExceptionEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramExtendedCacheExceptionsArguments
        switch self {
        case .header:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("NEVER REMOVED AUTOMATICALLY"), sectionId: self.section)
        case let .kind(kind, excluded):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramExtendedCacheKindIcon(kind, theme: presentationData.theme), title: patchgramExtendedCacheKindTitle(kind), value: excluded, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateKind(kind, value)
            })
        case .footer:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Neither the ceiling nor the keep-for above touches what is switched on here. Clearing by hand still takes it.")), sectionId: self.section)
        }
    }
}

// MARK: - Per-chat exceptions

/// The exceptions for one kind of chat, laid out the way the storage screen lays out its own: a row
/// to add one at the top, then the chats that have an answer of their own, each showing it.
private struct PatchgramExtendedCacheExceptionTag: ItemListItemTag {
    let peerId: Int64

    func isEqual(to other: ItemListItemTag) -> Bool {
        if let other = other as? PatchgramExtendedCacheExceptionTag {
            return self.peerId == other.peerId
        }
        return false
    }
}

private final class PatchgramExtendedCacheCategoryExceptionsArguments {
    let context: AccountContext
    let addException: () -> Void
    let openException: (EnginePeer) -> Void

    init(context: AccountContext, addException: @escaping () -> Void, openException: @escaping (EnginePeer) -> Void) {
        self.context = context
        self.addException = addException
        self.openException = openException
    }
}

private enum PatchgramExtendedCacheCategoryExceptionEntry: ItemListNodeEntry {
    case add
    case header(Int)
    case peer(index: Int, peer: EnginePeer, days: Int32)

    var section: ItemListSectionId {
        switch self {
        case .add:
            return 0
        case .header, .peer:
            return 1
        }
    }

    var stableId: Int64 {
        switch self {
        case .add:
            return 0
        case .header:
            return 1
        case let .peer(_, peer, _):
            return 100 + peer.id.toInt64()
        }
    }

    static func <(lhs: PatchgramExtendedCacheCategoryExceptionEntry, rhs: PatchgramExtendedCacheCategoryExceptionEntry) -> Bool {
        switch (lhs, rhs) {
        case let (.peer(lhsIndex, _, _), .peer(rhsIndex, _, _)):
            return lhsIndex < rhsIndex
        default:
            return lhs.stableId < rhs.stableId
        }
    }

    static func ==(lhs: PatchgramExtendedCacheCategoryExceptionEntry, rhs: PatchgramExtendedCacheCategoryExceptionEntry) -> Bool {
        switch (lhs, rhs) {
        case (.add, .add):
            return true
        case let (.header(lhsCount), .header(rhsCount)):
            return lhsCount == rhsCount
        case let (.peer(lhsIndex, lhsPeer, lhsDays), .peer(rhsIndex, rhsPeer, rhsDays)):
            return lhsIndex == rhsIndex && lhsPeer == rhsPeer && lhsDays == rhsDays
        default:
            return false
        }
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramExtendedCacheCategoryExceptionsArguments
        switch self {
        case .add:
            // The very icon the storage screen's own add-exception row uses.
            return ItemListPeerActionItem(presentationData: presentationData, systemStyle: .glass, icon: PresentationResourcesItemList.createGroupIcon(presentationData.theme), title: patchgramLocalized("Add Exception"), alwaysPlain: false, sectionId: self.section, editing: false, action: {
                arguments.addException()
            })
        case let .header(count):
            let text = count == 1 ? patchgramLocalized("1 exception") : patchgramLocalizedFormat("%d exceptions", count)
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text.uppercased(), sectionId: self.section)
        case let .peer(_, peer, days):
            return ItemListPeerItem(presentationData: presentationData, systemStyle: .glass, dateTimeFormat: PresentationDateTimeFormat(), nameDisplayOrder: .firstLast, context: arguments.context, peer: peer, height: .peerList, aliasHandling: .standard, nameColor: .primary, presence: nil, text: .none, label: .disclosure(patchgramExtendedCacheAutoRemoveTitle(days)), editing: ItemListPeerItemEditing(editable: false, editing: false, revealed: false), switchValue: nil, enabled: true, selectable: true, sectionId: self.section, action: {
                arguments.openException(peer)
            }, setPeerIdWithRevealedOptions: { _, _ in }, removePeer: { _ in }, tag: PatchgramExtendedCacheExceptionTag(peerId: peer.id.toInt64()))
        }
    }
}

private func patchgramExtendedCacheCategoryExceptionsController(context: AccountContext, category: PatchgramExtendedCachePeerCategory) -> ViewController {
    var presentControllerImpl: ((ViewController, Any?) -> Void)?
    var presentInGlobalOverlayImpl: ((ViewController) -> Void)?
    var pushControllerImpl: ((ViewController) -> Void)?
    var findPeerNodeImpl: ((Int64) -> UIView?)?
    // The menu is opened from a row and needs the value as it stands at that moment; the entries
    // are rebuilt from the shared data and cannot be read back from here.
    let latestExceptionsValue = Atomic<[Int64: Int32]>(value: [:])

    let updateException: (Int64, Int32?) -> Void = { peerId, days in
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
            var settings = settings
            if let days {
                settings.extendedCachePeerExceptions[peerId] = days
            } else {
                settings.extendedCachePeerExceptions.removeValue(forKey: peerId)
            }
            PatchgramRuntime.extendedCachePeerExceptions = settings.extendedCachePeerExceptions
            return settings
        }).start()
    }

    let arguments = PatchgramExtendedCacheCategoryExceptionsArguments(
        context: context,
        addException: {
            var filter: ChatListNodePeersFilter = [.excludeSecretChats, .removeSearchHeader]
            switch category {
            case .privateChats:
                filter.insert(.onlyPrivateChats)
            case .groups:
                filter.insert(.onlyGroups)
            case .channels:
                filter.insert(.onlyChannels)
            }
            let selectionController = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: filter, hasContactSelector: false, title: patchgramLocalized("Add Exception")))
            selectionController.peerSelected = { [weak selectionController] peer, _ in
                // A new exception starts at "never", which is the answer somebody reaches for an
                // exception to give.
                // The whole id, namespace and all: the inner number alone cannot be turned back
                // into a peer, which is why a chosen chat never appeared in the list.
                updateException(peer.id.toInt64(), 0)
                selectionController?.dismiss()
            }
            pushControllerImpl?(selectionController)
        },
        openException: { peer in
            let peerId = peer.id.toInt64()
            let current = latestExceptionsValue.with { $0 }[peerId]
            patchgramPresentSelector(
                context: context,
                sourceNode: nil,
                sourceView: findPeerNodeImpl?(peerId),
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: { c in
                    presentControllerImpl?(c, nil)
                },
                options: patchgramExtendedCacheAutoRemoveOptions.map { days in
                    return (title: patchgramExtendedCacheAutoRemoveTitle(days), isSelected: days == current, action: {
                        updateException(peerId, days)
                    })
                },
                extraOptions: [
                    (title: patchgramLocalized("Delete"), iconName: "Chat/Context Menu/Delete", isDestructive: true, action: {
                        updateException(peerId, nil)
                    })
                ]
            )
        }
    )

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager)
    )
    |> mapToSignal { presentationData, sharedData -> Signal<(PresentationData, PatchgramSettings, [EnginePeer.Id: EnginePeer?]), NoError> in
        let settings = sharedData
        let peerIds = settings.extendedCachePeerExceptions.keys.map { EnginePeer.Id($0) }
        guard !peerIds.isEmpty else {
            return .single((presentationData, settings, [:]))
        }
        return context.engine.data.subscribe(EngineDataMap(peerIds.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) }))
        |> map { peers in
            return (presentationData, settings, peers)
        }
    }
    |> deliverOnMainQueue
    |> map { presentationData, settings, peers -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let _ = latestExceptionsValue.swap(settings.extendedCachePeerExceptions)

        var entries: [PatchgramExtendedCacheCategoryExceptionEntry] = []
        entries.append(.add)

        // Only the chats of this kind: the screen was opened from one of them, and an exception
        // added elsewhere has nothing to say here.
        var categoryPeers: [(peer: EnginePeer, days: Int32)] = []
        for (peerId, days) in settings.extendedCachePeerExceptions {
            guard let peer = peers[EnginePeer.Id(peerId)] ?? nil else {
                continue
            }
            let peerCategory: PatchgramExtendedCachePeerCategory
            switch peer {
            case .legacyGroup:
                peerCategory = .groups
            case let .channel(channel):
                if case .broadcast = channel.info {
                    peerCategory = .channels
                } else {
                    peerCategory = .groups
                }
            default:
                peerCategory = .privateChats
            }
            if peerCategory == category {
                categoryPeers.append((peer, days))
            }
        }
        categoryPeers.sort(by: { $0.peer.debugDisplayTitle < $1.peer.debugDisplayTitle })

        if !categoryPeers.isEmpty {
            entries.append(.header(categoryPeers.count))
            var index = 100
            for item in categoryPeers {
                entries.append(.peer(index: index, peer: item.peer, days: item.days))
                index += 1
            }
        }

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Exceptions")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: true)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    presentControllerImpl = { [weak controller] c, a in
        controller?.present(c, in: .window(.root), with: a)
    }
    presentInGlobalOverlayImpl = { [weak controller] c in
        controller?.presentInGlobalOverlay(c)
    }
    pushControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    findPeerNodeImpl = { [weak controller] peerId in
        let node = controller?.itemNode(forTag: PatchgramExtendedCacheExceptionTag(peerId: peerId))
        return (node as? ItemListPeerItemNode)?.labelSourceView ?? (node as? ListViewItemNode)?.view
    }
    return controller
}
