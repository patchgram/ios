import AVFoundation
import Foundation
import UIKit
import Display
import AsyncDisplayKit
import ComponentFlow
import SliderComponent
import TabBarComponent
import HorizontalTabsComponent
import ChatListFilterTabContainerNode
import ComponentDisplayAdapters
import TabBarUI
import HeaderPanelContainerComponent
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import PatchgramPreferences
import PatchgramMediaOrigin
import PromptUI
import ImageCompression
import TelegramAudio
import ItemListUI
import PresentationDataUtils
import AccountContext
import PeerNameColorScreen
import PatchgramLegacyUI
import AppBundle
import ContextUI
import PatchgramCallRecording
import TextFormat
import AlertComponent
import AlertInputFieldComponent
import LocalAuth
import PatchgramGiftGuardUI
import SettingsUI
import QuickReactionSetupController
import PatchgramUsageExampleScreen

// Cache only the final row-sized icons, keyed by appearance rather than theme identity.
// A theme refresh must not retain another set of full-resolution tinted SVG rasters.
private final class PatchgramMenuIconCache {
    static let images: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 256
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()
}

// Anchors a Patchgram settings pull-down menu to the tapped row's label.
private final class PatchgramSettingsContextReferenceContentSource: ContextReferenceContentSource {
    private let sourceView: UIView
    private let alignToTrailingEdge: Bool
    private let alignToLeadingEdge: Bool
    init(sourceView: UIView, alignToTrailingEdge: Bool = false, alignToLeadingEdge: Bool = false) {
        self.sourceView = sourceView
        self.alignToTrailingEdge = alignToTrailingEdge
        self.alignToLeadingEdge = alignToLeadingEdge
    }
    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        let insets = self.alignToTrailingEdge
            ? UIEdgeInsets(top: -4.0, left: max(0.0, self.sourceView.bounds.width - 32.0), bottom: -4.0, right: 16.0)
            : (self.alignToLeadingEdge
                ? UIEdgeInsets(top: -4.0, left: 16.0, bottom: -4.0, right: max(0.0, self.sourceView.bounds.width - 32.0))
                : UIEdgeInsets(top: -4.0, left: 0.0, bottom: -4.0, right: 0.0))
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: UIScreen.main.bounds, insets: insets)
    }
}

// Patchgram single-select picker. With the new (Liquid Glass) design it renders as a native pull-down
// menu anchored to the tapped row, with a checkmark on the selected option. With Old Design enabled it
// falls back to the classic bottom action sheet. `options` are (title, isSelected, onSelect).
func patchgramPresentSelector(
    context: AccountContext,
    sourceNode: ItemListDisclosureItemNode?,
    sourceView: UIView? = nil,
    alignToTrailingEdge: Bool = false,
    alignToLeadingEdge: Bool = false,
    presentInGlobalOverlay: ((ViewController) -> Void)?,
    presentActionSheet: ((ViewController) -> Void)?,
    options: [(title: String, isSelected: Bool, action: () -> Void)],
    customItems: [ContextMenuItem] = [],
    extraOptions: [(title: String, iconName: String?, isDestructive: Bool, action: () -> Void)] = []
) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    // Either the row itself or a plain view to hang the menu on — a peer row is not a disclosure
    // row, and without this it fell back to the old action sheet.
    let menuSourceView: UIView? = (alignToTrailingEdge || alignToLeadingEdge) ? (sourceNode?.view ?? sourceView) : (sourceNode?.labelNode.view ?? sourceView)
    if !PatchgramDesign.isLegacyDesignEnabled, let menuSourceView {
        var items: [ContextMenuItem] = []
        for option in options {
            let isSelected = option.isSelected
            let selected = option.action
            items.append(.action(ContextMenuActionItem(text: option.title, icon: { theme in
                if isSelected {
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor)
                } else {
                    return UIImage()
                }
            }, action: { _, f in
                f(.default)
                selected()
            })))
        }
        if !customItems.isEmpty || !extraOptions.isEmpty {
            items.append(.separator)
        }
        items.append(contentsOf: customItems)
        for option in extraOptions {
            let selected = option.action
            let iconName = option.iconName
            items.append(.action(ContextMenuActionItem(text: option.title, textColor: option.isDestructive ? .destructive : .primary, icon: { theme in
                guard let iconName else {
                    return nil
                }
                return generateTintedImage(image: UIImage(bundleImageName: iconName), color: option.isDestructive ? theme.contextMenu.destructiveColor : theme.contextMenu.primaryColor)
            }, action: { _, f in
                f(.default)
                selected()
            })))
        }
        let contextController = makeContextController(
            presentationData: presentationData,
            source: .reference(PatchgramSettingsContextReferenceContentSource(sourceView: menuSourceView, alignToTrailingEdge: alignToTrailingEdge, alignToLeadingEdge: alignToLeadingEdge)),
            items: .single(ContextController.Items(content: .list(items))),
            gesture: nil
        )
        sourceNode?.updateHasContextMenu(hasContextMenu: true)
        contextController.dismissed = { [weak sourceNode] in
            sourceNode?.updateHasContextMenu(hasContextMenu: false)
        }
        presentInGlobalOverlay?(contextController)
    } else {
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var sheetItems: [ActionSheetItem] = []
        for option in options {
            let selected = option.action
            sheetItems.append(ActionSheetButtonItem(title: option.title, color: .accent, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                selected()
            }))
        }
        for option in extraOptions {
            let selected = option.action
            sheetItems.append(ActionSheetButtonItem(title: option.title, color: option.isDestructive ? .destructive : .accent, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                selected()
            }))
        }
        actionSheet.setItemGroups([
            ActionSheetItemGroup(items: sheetItems),
            ActionSheetItemGroup(items: [
                ActionSheetButtonItem(title: patchgramLocalized("Cancel"), color: .accent, font: .bold, action: { [weak actionSheet] in
                    actionSheet?.dismissAnimated()
                })
            ])
        ])
        presentActionSheet?(actionSheet)
    }
}

/// A settings footer whose `linkText` (a bot's @username, a service's domain) is drawn in the
/// theme's accent and carries a tappable URL attribute; the item's `linkAction` decides where it goes.
func patchgramFooterTextWithLink(_ string: String, linkText: String, presentationData: ItemListPresentationData) -> NSAttributedString {
    let text = NSMutableAttributedString(
        string: string,
        font: Font.regular(presentationData.fontSize.itemListBaseHeaderFontSize),
        textColor: presentationData.theme.list.freeTextColor
    )
    let range = (text.string as NSString).range(of: linkText)
    if range.location != NSNotFound {
        text.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.URL), value: linkText, range: range)
        text.addAttribute(.foregroundColor, value: presentationData.theme.list.itemAccentColor, range: range)
    }
    return text
}

private func patchgramMenuIcon(_ name: String, theme: PresentationTheme) -> UIImage? {
    return patchgramSettingsIcon(name, theme: theme, contentScale: 1.0)
}

/// The share of the 30pt cell an asset is fitted into, where its drawing is not the usual ~19.5pt glyph at 0.92. Kept by
/// name so every place that draws the row's icon (the row, Settings search, the profile import preview) agrees.
private func patchgramSettingsIconDefaultContentScale(_ name: String) -> CGFloat {
    switch name {
    case "PatchgramShow":
        // Its eye sits small in its canvas: this draws it as wide as the SF Symbol eye Exact View Counts used to show.
        return 1.2
    case "Chat/Context Menu/Stars", "Chat/Context Menu/Edit":
        // A context menu glyph fills its 24pt canvas.
        return 0.74
    default:
        return 0.92
    }
}

func patchgramSettingsIcon(_ name: String, theme: PresentationTheme, contentScale: CGFloat? = nil) -> UIImage? {
    return patchgramSettingsIcon(name, theme: theme, contentScale: contentScale ?? patchgramSettingsIconDefaultContentScale(name), image: { UIImage(bundleImageName: name) })
}

func patchgramSettingsIcon(systemName: String, theme: PresentationTheme) -> UIImage? {
    return patchgramSettingsIcon("system:\(systemName):24", theme: theme, contentScale: 0.92, image: {
        guard let image = UIImage(systemName: systemName, withConfiguration: UIImage.SymbolConfiguration(pointSize: 24.0, weight: .regular)) else {
            return nil
        }
        // SF Symbols need rasterization before entering the same cached sizing/tinting path.
        return UIGraphicsImageRenderer(size: image.size).image { _ in
            image.draw(at: .zero)
        }
    })
}

private func patchgramSettingsIcon(_ name: String, theme: PresentationTheme, contentScale: CGFloat, image: () -> UIImage?) -> UIImage? {
    let color = theme.list.itemPrimaryTextColor
    let key = "\(name)-\(color.argb)-\(contentScale)-\(UIScreen.main.scale)" as NSString
    if let cached = PatchgramMenuIconCache.images.object(forKey: key) {
        return cached
    }
    guard let image = image(), let cgImage = image.cgImage, image.size.width > 0.0, image.size.height > 0.0 else {
        return nil
    }
    let size = CGSize(width: 30.0, height: 30.0)
    let contentSize = CGSize(width: size.width * contentScale, height: size.height * contentScale)
    let scale = min(contentSize.width / image.size.width, contentSize.height / image.size.height)
    let fittedSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    let fittedRect = CGRect(
        x: floor((size.width - fittedSize.width) * 0.5),
        y: floor((size.height - fittedSize.height) * 0.5),
        width: fittedSize.width,
        height: fittedSize.height
    )
    // Resize before tinting: some bundled vector sources are hundreds of points wide.
    guard let resized = generateImage(size, contextGenerator: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        context.interpolationQuality = .high
        context.draw(cgImage, in: fittedRect)
    }, opaque: false), let tinted = generateTintedImage(image: resized, color: color) else {
        return nil
    }
    let cost = tinted.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
    PatchgramMenuIconCache.images.setObject(tinted, forKey: key, cost: cost)
    return tinted
}

// The selected spoof target, Unknown, or Off.
private func patchgramMediaOriginLabel(settings: PatchgramSettings) -> String {
    if settings.mediaOriginTargetId == PatchgramMediaOriginUnknownTargetId || settings.mediaOriginTargetId == "custom" {
        return patchgramLocalized("Unknown")
    }
    if let target = PatchgramMediaOrigin.target(id: settings.mediaOriginTargetId) {
        return target.client
    }
    return patchgramLocalized("Off")
}

private func patchgramVersionString() -> String {
    let shortVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
    let buildVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? ""
    if !shortVersion.isEmpty && !buildVersion.isEmpty {
        return "\(shortVersion) (\(buildVersion))"
    }
    return shortVersion.isEmpty ? buildVersion : shortVersion
}

// ItemList only refreshes rows whose entry value changed. Patchgram's language is
// intentionally independent from Telegram's PresentationStrings, so include it in
// entry equality while preserving each row's stable id and scroll position.
struct PatchgramLocalizedEntry<Entry: ItemListNodeEntry>: ItemListNodeEntry, PatchgramDeepLinkEntry {
    var deepLinkEntryId: String { patchgramDeepLinkEntryId(self.entry) }
    let entry: Entry
    let language: PatchgramMenuLanguage
    // Lowercase mode changes what a row reads without changing anything the row is built from, so
    // the list would find nothing to redraw and the screen would keep its old text until it was
    // left and opened again. Carried here for the same reason the language is.
    let isLowercase: Bool

    var stableId: Entry.T {
        return self.entry.stableId
    }

    var section: ItemListSectionId {
        return self.entry.section
    }

    var tag: ItemListItemTag? {
        return self.entry.tag
    }

    static func ==(lhs: PatchgramLocalizedEntry<Entry>, rhs: PatchgramLocalizedEntry<Entry>) -> Bool {
        return lhs.language == rhs.language && lhs.isLowercase == rhs.isLowercase && lhs.entry == rhs.entry
    }

    static func <(lhs: PatchgramLocalizedEntry<Entry>, rhs: PatchgramLocalizedEntry<Entry>) -> Bool {
        return lhs.entry < rhs.entry
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        return self.entry.item(presentationData: presentationData, arguments: arguments)
    }
}

func patchgramLocalizedEntries<Entry: ItemListNodeEntry>(
    _ entries: [Entry],
    language: PatchgramMenuLanguage
) -> [PatchgramLocalizedEntry<Entry>] {
    return entries.map { PatchgramLocalizedEntry(entry: $0, language: language, isLowercase: PatchgramRuntime.lowercaseInterface) }
}

/// Decides `ItemListNodeState.animateChanges` for a settings page whose switches reveal sub-options:
/// the list animates only when rows appear or disappear (a switch showing or hiding the rows under
/// it), never on an update that only changes values, such as a slider being dragged or a preview
/// redrawing. One instance per controller, fed every state the controller emits (including the ones
/// that will not animate, so the next comparison is against what is on screen).
final class PatchgramRowRevealAnimation {
    private var previousIds: [AnyHashable]?

    func shouldAnimate<Entry: ItemListNodeEntry>(_ entries: [Entry]) -> Bool {
        let ids = entries.map { $0.anyId }
        defer {
            self.previousIds = ids
        }
        guard let previousIds = self.previousIds else {
            return false
        }
        return previousIds != ids && !UIAccessibility.isReduceMotionEnabled
    }
}

// MARK: - Root Patchgram screen

private final class PatchgramSettingsControllerArguments {
    let openPremium: () -> Void
    let openAccounts: () -> Void
    let openMessages: () -> Void
    let openGifts: () -> Void
    let openAppearance: () -> Void
    let openMisc: () -> Void
    let openSettings: () -> Void
    let openChannel: () -> Void
    let openSourceCode: () -> Void
    let openSearchResult: (String) -> Void

    init(openPremium: @escaping () -> Void, openAccounts: @escaping () -> Void, openMessages: @escaping () -> Void, openGifts: @escaping () -> Void, openAppearance: @escaping () -> Void, openMisc: @escaping () -> Void, openSettings: @escaping () -> Void, openChannel: @escaping () -> Void, openSourceCode: @escaping () -> Void, openSearchResult: @escaping (String) -> Void) {
        self.openSearchResult = openSearchResult
        self.openPremium = openPremium
        self.openAccounts = openAccounts
        self.openMessages = openMessages
        self.openGifts = openGifts
        self.openAppearance = openAppearance
        self.openMisc = openMisc
        self.openSettings = openSettings
        self.openChannel = openChannel
        self.openSourceCode = openSourceCode
    }
}

private enum PatchgramSettingsSection: Int32 {
    case header
    case functions
    case about
}

private enum PatchgramSettingsEntry: ItemListNodeEntry {
    case logo(String)
    case functionsHeader
    case premium(Bool)
    case accounts
    case messages
    case gifts
    case appearance
    case misc
    case settings
    case aboutHeader
    case channel
    case sourceCode
    case searchResult(Int32, PatchgramSettingsSearchResult)
    case searchEmpty

    var section: ItemListSectionId {
        switch self {
        case .logo:
            return PatchgramSettingsSection.header.rawValue
        case .searchResult, .searchEmpty:
            return PatchgramSettingsSection.functions.rawValue
        case .functionsHeader, .premium, .accounts, .messages, .gifts, .appearance, .misc, .settings:
            return PatchgramSettingsSection.functions.rawValue
        case .aboutHeader, .channel, .sourceCode:
            return PatchgramSettingsSection.about.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .logo:
            return 0
        case .functionsHeader:
            return 2
        case .accounts:
            return 3
        case .messages:
            return 4
        case .gifts:
            return 5
        case .appearance:
            return 6
        case .misc:
            return 7
        case .settings:
            return 8
        case .premium:
            return 9
        case .aboutHeader:
            return 11
        case .channel:
            return 12
        case .sourceCode:
            return 13
        case .searchEmpty:
            return 99
        case let .searchResult(index, _):
            return 100 + index
        }
    }

    static func <(lhs: PatchgramSettingsEntry, rhs: PatchgramSettingsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramSettingsControllerArguments
        switch self {
        case let .logo(version):
            return PatchgramLogoItem(presentationData: presentationData, title: patchgramLocalized("Patchgram"), version: version, sectionId: self.section)
        case let .searchResult(_, result):
            // The function's own row icon (generated into the catalog), so a result reads like its row.
            let icon: UIImage?
            if result.icon.hasPrefix("system:") {
                icon = patchgramSettingsIcon(systemName: String(result.icon.dropFirst("system:".count)), theme: presentationData.theme)
            } else if result.icon.hasPrefix("PatchgramMenu") {
                icon = patchgramMenuIcon(result.icon, theme: presentationData.theme)
            } else {
                icon = patchgramSettingsIcon(result.icon, theme: presentationData.theme)
            }
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: icon, title: result.title, label: result.breadcrumbs.joined(separator: " › "), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.openSearchResult(result.url)
            })
        case .searchEmpty:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Nothing found")), sectionId: self.section)
        case .functionsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("FUNCTIONS"), sectionId: self.section)
        case .premium:
            // Patchgram: the row carries no status text and no chevron — the subscription state is
            // shown on the screen it opens, and repeating it here as "Active"/"Activate" only
            // competed with the title. The case keeps its Bool so the row still re-renders when the
            // subscription state changes.
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramLogo", theme: presentationData.theme, contentScale: 1.38), title: patchgramLocalized("Patchgram Premium"), label: "", sectionId: self.section, style: .blocks, disclosureStyle: .none, action: {
                arguments.openPremium()
            })
        case .accounts:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramMenuIcon("PatchgramMenuAccounts", theme: presentationData.theme), title: patchgramLocalized("Accounts"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openAccounts()
            })
        case .messages:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramMenuIcon("PatchgramMenuMessages", theme: presentationData.theme), title: patchgramLocalized("Messages"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openMessages()
            })
        case .gifts:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramGifts", theme: presentationData.theme), title: patchgramLocalized("Gifts"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openGifts()
            })
        case .appearance:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramMenuIcon("PatchgramMenuAppearance", theme: presentationData.theme), title: patchgramLocalized("Appearance"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openAppearance()
            })
        case .misc:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramMenuIcon("PatchgramMenuMisc", theme: presentationData.theme), title: patchgramLocalized("Misc"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openMisc()
            })
        case .settings:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMenuSettings", theme: presentationData.theme), title: patchgramLocalized("Settings"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openSettings()
            })
        case .aboutHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("ABOUT"), sectionId: self.section)
        case .channel:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramChannel", theme: presentationData.theme), title: patchgramLocalized("Channel"), label: "@patchgram", sectionId: self.section, style: .blocks, action: {
                arguments.openChannel()
            })
        case .sourceCode:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramGitHub", theme: presentationData.theme), title: patchgramLocalized("Source Code"), label: "GitHub", sectionId: self.section, style: .blocks, action: {
                arguments.openSourceCode()
            })
        }
    }
}

private func patchgramSettingsEntries(presentationData: PresentationData, premiumActive: Bool, search: PatchgramMenuSearch.State) -> [PatchgramSettingsEntry] {
    var entries: [PatchgramSettingsEntry] = []
    if search.isSearching {
        // Every page at once (the published function catalog): a switch can be found without knowing
        // which section holds it. The open field replaces the menu: nothing until a query is typed,
        // then the functions it finds.
        let query = search.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            return entries
        }
        let results = patchgramSettingsSearchResults(query: query)
        if results.isEmpty {
            entries.append(.searchEmpty)
        }
        for (index, result) in results.prefix(200).enumerated() {
            entries.append(.searchResult(Int32(index), result))
        }
        return entries
    }
    entries.append(.logo(patchgramVersionString()))
    entries.append(.functionsHeader)
    entries.append(.accounts)
    entries.append(.messages)
    entries.append(.gifts)
    entries.append(.appearance)
    entries.append(.misc)
    entries.append(.settings)
    // Always shown. It used to appear only for an account the backend already knew had bought
    // something, which kept the screen honest but also meant the one place that describes Premium,
    // says what it costs and sells it was invisible to exactly the people who had not bought it yet.
    entries.append(.premium(premiumActive))
    entries.append(.aboutHeader)
    entries.append(.channel)
    entries.append(.sourceCode)
    return entries
}

public func patchgramSettingsController(context: AccountContext) -> ViewController {
    var pushControllerImpl: ((ViewController) -> Void)?
    var getNavigationControllerImpl: (() -> NavigationController?)?
    var dismissInputImpl: (() -> Void)?

    // A Premium grant may happen while the app is already running. Refresh
    // before building the list so the Premium row appears without relaunching.
    PatchgramPremiumManager.shared.refreshNow()

    let arguments = PatchgramSettingsControllerArguments(
        openPremium: {
            pushControllerImpl?(patchgramPremiumController(context: context))
        },
        openAccounts: {
            pushControllerImpl?(patchgramAccountsController(context: context))
        },
        openMessages: {
            pushControllerImpl?(patchgramMessagesController(context: context))
        },
        openGifts: {
            pushControllerImpl?(patchgramGiftsController(context: context))
        },
        openAppearance: {
            pushControllerImpl?(patchgramAppearanceController(context: context))
        },
        openMisc: {
            pushControllerImpl?(patchgramMiscController(context: context))
        },
        openSettings: {
            pushControllerImpl?(patchgramSettingsPageController(context: context))
        },
        openChannel: {
            context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: "https://t.me/patchgram", forceExternal: false, presentationData: context.sharedContext.currentPresentationData.with { $0 }, navigationController: getNavigationControllerImpl?(), dismissInput: {})
        },
        openSourceCode: {
            context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: "https://github.com/patchgram/ios", forceExternal: true, presentationData: context.sharedContext.currentPresentationData.with { $0 }, navigationController: nil, dismissInput: {})
        },
        openSearchResult: { url in
            // The search stays open behind the pushed page, so Back returns to the results.
            dismissInputImpl?()
            context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: url, forceExternal: false, presentationData: context.sharedContext.currentPresentationData.with { $0 }, navigationController: getNavigationControllerImpl?(), dismissInput: {})
        }
    )

    let search = PatchgramMenuSearch()
    // The menu, the empty field and the results cross-fade into one another whenever the search
    // opens, closes or its query changes.
    var previousSearchState: PatchgramMenuSearch.State?
    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, PatchgramPremiumManager.shared.state, patchgramSettingsSignal(accountManager: context.sharedContext.accountManager), search.state)
    |> deliverOnMainQueue
    |> map { presentationData, premiumState, sharedData, searchState -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData
        patchgramSetMenuLanguage(settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode))
        // No title: the screen opens on the Patchgram logo item, and the bar repeating the name over
        // it said nothing twice.
        // Search on the right of the header with Settings' glyph (`.search`: the theme accent in Old
        // Design, the bar's control colour in the new one). It stays while the field is open: the
        // field replaces the bar's buttons and they fade out and back in with it.
        let rightNavigationButton = ItemListNavigationButton(content: .icon(.search), style: .regular, enabled: true, action: {
            search.activate()
        })
        let crossfade = previousSearchState != nil && previousSearchState != searchState
        previousSearchState = searchState
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(""), leftNavigationButton: nil, rightNavigationButton: rightNavigationButton, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let entries = patchgramSettingsEntries(presentationData: presentationData, premiumActive: premiumState.active, search: searchState)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: patchgramLocalizedEntries(entries, language: settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode)), style: .blocks, searchItem: search.searchItem(presentationData: ItemListPresentationData(presentationData), state: searchState), crossfadeState: crossfade, animateChanges: false)

        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    // A menu that fits on one screen should hold still; one that overflows must scroll. Plain
    // UIScrollView semantics — reachable by turning the list's forced bounce off.
    controller.listBouncesOnlyWhenContentOverflows = true
    patchgramInstallHeroNavigation(controller: controller)
    pushControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    getNavigationControllerImpl = { [weak controller] in
        return controller?.navigationController as? NavigationController
    }
    dismissInputImpl = { [weak controller] in
        controller?.view.endEditing(true)
    }
    controller.beganInteractiveDragging = { [weak controller] in
        controller?.view.endEditing(true)
    }
    // Old Design draws the bar's backdrop only once the logo has scrolled under it; the search field
    // sits in the bar, so the bar is opaque while it is open.
    search.isSearchingUpdated = { [weak controller] isSearching in
        if isSearching && PatchgramDesign.isLegacyDesignEnabled {
            controller?.navigationBar?.setBackdropAlpha(1.0, transition: .animated(duration: 0.18, curve: .easeInOut))
        }
    }

    return controller
}

// MARK: - Accounts

// Which of a stranger's details are covered, and how. "Disable" is the absence of the other two
// rather than a third state, so choosing it clears them and choosing either clears it — while
// spoiler and screen-sharing are independent and can be on together.
enum PatchgramOtherProfileField {
    case phone
    case id
    case usernames
}

private enum PatchgramAccountsEntryTag: ItemListItemTag, Equatable {
    case myProfilePhone
    case myProfileId
    case myProfileUsernames
    case otherProfilePhone
    case otherProfileId
    case otherProfileUsernames
    case nftCollectiblePricesCurrency

    func isEqual(to other: ItemListItemTag) -> Bool {
        return (other as? PatchgramAccountsEntryTag) == self
    }
}

func patchgramRecordingButtonLabel(voice: Bool, roundVideo: Bool) -> String {
    var parts: [String] = []
    if voice {
        parts.append(patchgramLocalized("Voice Recording"))
    }
    if roundVideo {
        parts.append(patchgramLocalized("Round Videos"))
    }
    if parts.isEmpty {
        return patchgramLocalized("Disable")
    }
    return parts.joined(separator: ", ")
}

/// "Full" is not one covering among others — it removes the row rather than covering it, so it is
/// shown on its own and the two coverings are not offered alongside it.
private func patchgramProfileHidingLabel(full: Bool, spoiler: Bool, onCapture: Bool) -> String {
    if full {
        return patchgramLocalized("Full")
    }
    return patchgramOtherProfileLabel(spoiler: spoiler, onCapture: onCapture)
}

private func patchgramOtherProfileLabel(spoiler: Bool, onCapture: Bool) -> String {
    var parts: [String] = []
    if spoiler {
        parts.append(patchgramLocalized("Spoiler"))
    }
    if onCapture {
        parts.append(patchgramLocalized("Screen sharing"))
    }
    if parts.isEmpty {
        return patchgramLocalized("Disable")
    }
    return parts.joined(separator: ", ")
}

/// "Tab Bar Notifications": the two tabs stack, so the label lists what is on; with both off the
/// row reads "Disable All", the menu option that produced that state.
private func patchgramTabBarNotificationsLabel(chats: Bool, settings: Bool) -> String {
    var parts: [String] = []
    if chats {
        parts.append(patchgramLocalized("Chats"))
    }
    if settings {
        parts.append(patchgramLocalized("Settings"))
    }
    if parts.isEmpty {
        return patchgramLocalized("Disable All")
    }
    return parts.joined(separator: ", ")
}

private final class PatchgramAccountsArguments {
    let context: AccountContext
    let openManageList: () -> Void
    let openSessionBackup: () -> Void
    let updateUnlimitedAccounts: (Bool) -> Void
    let updateHidePhone: (Bool) -> Void
    let updateShowProfileId: (Bool) -> Void
    let updateShowDataCenter: (Bool) -> Void
    let updateShowDataCenterWithId: (Bool) -> Void
    let updateShowMutualContact: (Bool) -> Void
    let updateShowChannelJoinedDate: (Bool) -> Void
    let updateShowRegistrationDate: (Bool) -> Void
    let updateNftPurchaseDatePrices: (Bool) -> Void
    let updateNftCollectiblePrices: (Bool) -> Void
    let presentNftCollectiblePricesCurrencyPicker: (PatchgramCollectiblePriceCurrency) -> Void
    let openDateRegBot: () -> Void
    let openAccountNotifications: () -> Void
    let presentOtherProfilePicker: (PatchgramOtherProfileField) -> Void
    let presentMyProfilePicker: (PatchgramOtherProfileField) -> Void
    let updateHideBlockedMessages: (Bool) -> Void
    let updateHideMyProfileVisualBalance: (Bool) -> Void
    let updateHideOtherProfilesVisualBalance: (Bool) -> Void

    init(context: AccountContext, openManageList: @escaping () -> Void, openSessionBackup: @escaping () -> Void, updateUnlimitedAccounts: @escaping (Bool) -> Void, updateHidePhone: @escaping (Bool) -> Void, updateShowProfileId: @escaping (Bool) -> Void, updateShowDataCenter: @escaping (Bool) -> Void, updateShowDataCenterWithId: @escaping (Bool) -> Void, updateShowMutualContact: @escaping (Bool) -> Void, updateShowChannelJoinedDate: @escaping (Bool) -> Void, updateShowRegistrationDate: @escaping (Bool) -> Void, updateNftPurchaseDatePrices: @escaping (Bool) -> Void, updateNftCollectiblePrices: @escaping (Bool) -> Void, presentNftCollectiblePricesCurrencyPicker: @escaping (PatchgramCollectiblePriceCurrency) -> Void, openDateRegBot: @escaping () -> Void, openAccountNotifications: @escaping () -> Void, presentOtherProfilePicker: @escaping (PatchgramOtherProfileField) -> Void, presentMyProfilePicker: @escaping (PatchgramOtherProfileField) -> Void, updateHideBlockedMessages: @escaping (Bool) -> Void, updateHideMyProfileVisualBalance: @escaping (Bool) -> Void, updateHideOtherProfilesVisualBalance: @escaping (Bool) -> Void) {
        self.context = context
        self.openManageList = openManageList
        self.openSessionBackup = openSessionBackup
        self.updateUnlimitedAccounts = updateUnlimitedAccounts
        self.updateHidePhone = updateHidePhone
        self.updateShowProfileId = updateShowProfileId
        self.updateShowDataCenter = updateShowDataCenter
        self.updateShowDataCenterWithId = updateShowDataCenterWithId
        self.updateShowMutualContact = updateShowMutualContact
        self.updateShowChannelJoinedDate = updateShowChannelJoinedDate
        self.updateShowRegistrationDate = updateShowRegistrationDate
        self.updateNftPurchaseDatePrices = updateNftPurchaseDatePrices
        self.updateNftCollectiblePrices = updateNftCollectiblePrices
        self.presentNftCollectiblePricesCurrencyPicker = presentNftCollectiblePricesCurrencyPicker
        self.openDateRegBot = openDateRegBot
        self.openAccountNotifications = openAccountNotifications
        self.presentOtherProfilePicker = presentOtherProfilePicker
        self.presentMyProfilePicker = presentMyProfilePicker
        self.updateHideBlockedMessages = updateHideBlockedMessages
        self.updateHideMyProfileVisualBalance = updateHideMyProfileVisualBalance
        self.updateHideOtherProfilesVisualBalance = updateHideOtherProfilesVisualBalance
    }
}

private enum PatchgramAccountsSection: Int32 {
    case manage
    case functions
    case profileInfo
    case nftInfo
    case myProfile
    case otherProfiles
}

private enum PatchgramAccountsEntry: ItemListNodeEntry {
    case manageList
    case sessionBackup
    case unlimitedAccounts(Bool)
    case hidePhone(Bool)
    case profileInfoHeader
    case showProfileId(Bool)
    case showDataCenter(Bool)
    case showDataCenterWithId(Bool)
    case showMutualContact(Bool)
    case showChannelJoinedDate(Bool)
    case showRegistrationDate(Bool)
    case profileInfoFooter
    case nftInfoHeader
    case nftPurchaseDatePrices(Bool)
    case nftCollectiblePrices(Bool)
    case nftCollectiblePricesCurrency(PatchgramCollectiblePriceCurrency)
    case myProfileHeader
    case myProfileHidePhone(Bool, Bool, Bool)
    case myProfileHideId(Bool, Bool)
    case myProfileHideUsernames(Bool, Bool)
    case myProfileHideVisualBalance(Bool, Bool)
    case myProfileFooter
    case accountNotifications
    case otherProfilesHeader
    case otherProfileHidePhone(Bool, Bool, Bool)
    case otherProfileHideId(Bool, Bool, Bool)
    case otherProfileHideUsernames(Bool, Bool, Bool)
    case otherProfileHideVisualBalance(Bool, Bool)
    case otherProfileHideBlockedMessages(Bool)
    // Carries whether the blocked-messages row is above it: the last paragraph explains that row,
    // and a footer case with no value would compare equal across a change of subscription and keep
    // whichever text it was first built with.
    case otherProfilesFooter(Bool)

    var section: ItemListSectionId {
        switch self {
        case .manageList, .sessionBackup, .accountNotifications:
            return PatchgramAccountsSection.manage.rawValue
        case .unlimitedAccounts, .hidePhone:
            return PatchgramAccountsSection.functions.rawValue
        case .profileInfoHeader, .showProfileId, .showDataCenter, .showDataCenterWithId, .showMutualContact, .showChannelJoinedDate, .showRegistrationDate, .profileInfoFooter:
            return PatchgramAccountsSection.profileInfo.rawValue
        case .nftInfoHeader, .nftPurchaseDatePrices, .nftCollectiblePrices, .nftCollectiblePricesCurrency:
            return PatchgramAccountsSection.nftInfo.rawValue
        case .myProfileHeader, .myProfileHidePhone, .myProfileHideId, .myProfileHideUsernames, .myProfileHideVisualBalance, .myProfileFooter:
            return PatchgramAccountsSection.myProfile.rawValue
        case .otherProfilesHeader, .otherProfileHidePhone, .otherProfileHideId, .otherProfileHideUsernames, .otherProfileHideVisualBalance, .otherProfileHideBlockedMessages, .otherProfilesFooter:
            return PatchgramAccountsSection.otherProfiles.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .manageList:
            return 0
        case .sessionBackup:
            return 1
        case .accountNotifications:
            return 2
        case .unlimitedAccounts:
            return 3
        case .hidePhone:
            return 5
        case .profileInfoHeader:
            return 6
        case .showProfileId:
            return 7
        case .showDataCenter:
            return 8
        case .showMutualContact:
            return 9
        case .showChannelJoinedDate:
            return 10
        case .showRegistrationDate:
            return 11
        case .profileInfoFooter:
            return 12
        case .nftInfoHeader:
            return 13
        case .nftPurchaseDatePrices:
            return 14
        case .myProfileHeader:
            return 16
        case .myProfileHidePhone:
            return 17
        case .myProfileHideId:
            return 18
        case .myProfileHideUsernames:
            return 19
        case .myProfileHideVisualBalance:
            return 20
        case .myProfileFooter:
            return 21
        case .otherProfilesHeader:
            return 22
        case .otherProfileHidePhone:
            return 23
        case .otherProfileHideId:
            return 24
        case .otherProfileHideUsernames:
            return 25
        case .otherProfileHideVisualBalance:
            return 26
        case .otherProfileHideBlockedMessages:
            return 27
        case .otherProfilesFooter:
            return 28
        case .showDataCenterWithId:
            return 29
        case .nftCollectiblePrices:
            return 30
        case .nftCollectiblePricesCurrency:
            return 31
        }
    }

    // Stable ids are append-only; the sub-option of "Show Data Center" sorts right after it.
    private var sortIndex: Int32 {
        if case .showDataCenterWithId = self { return 8 * 2 + 1 }
        if case .nftCollectiblePrices = self { return 14 * 2 + 1 }
        // Its currency right under it (15 is unused, so 30 is free).
        if case .nftCollectiblePricesCurrency = self { return 15 * 2 }
        return self.stableId * 2
    }

    static func <(lhs: PatchgramAccountsEntry, rhs: PatchgramAccountsEntry) -> Bool {
        return lhs.sortIndex < rhs.sortIndex
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramAccountsArguments
        switch self {
        case .manageList:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramMenuIcon("PatchgramMenuManageAccounts", theme: presentationData.theme), title: patchgramLocalized("Manage List Accounts"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openManageList()
            })
        case .sessionBackup:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramServer", theme: presentationData.theme), title: patchgramLocalized("Accounts Backup"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openSessionBackup()
            })
        case let .unlimitedAccounts(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramInfinity", theme: presentationData.theme), title: patchgramLocalized("Unlimited accounts"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateUnlimitedAccounts(value)
            })
        case let .hidePhone(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramStoryHide", theme: presentationData.theme), title: patchgramLocalized("Hide Phone"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateHidePhone(value)
            })
        case .profileInfoHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("PROFILE INFO"), sectionId: self.section)
        case let .showProfileId(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramID", theme: presentationData.theme), title: patchgramLocalized("Show Profile ID"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateShowProfileId(value)
            })
        case let .showDataCenter(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramServer", theme: presentationData.theme), title: patchgramLocalized("Show Data Center"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateShowDataCenter(value)
            })
        case let .showDataCenterWithId(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramServer", theme: presentationData.theme), title: patchgramLocalized("Data Center next to ID"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateShowDataCenterWithId(value)
            })
        case let .showMutualContact(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramAccounts", theme: presentationData.theme), title: patchgramLocalized("Show Mutual Contact"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateShowMutualContact(value)
            })
        case let .showChannelJoinedDate(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramClock", theme: presentationData.theme), title: patchgramLocalized("Show Joined Date"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateShowChannelJoinedDate(value)
            })
        case let .showRegistrationDate(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramClock", theme: presentationData.theme), title: patchgramLocalized("Show Registration Date"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateShowRegistrationDate(value)
            })
        case .profileInfoFooter:
            // Attribution for the registration-date data source, so the footer is only
            // appended alongside the (premium-only) "Show Registration Date" row.
            let text = patchgramFooterTextWithLink(patchgramLocalized("powered by @dateregbot"), linkText: "@dateregbot", presentationData: presentationData)
            return ItemListTextItem(presentationData: presentationData, text: .custom(context: arguments.context, string: text), sectionId: self.section, linkAction: { _ in
                arguments.openDateRegBot()
            })
        case .accountNotifications:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramNotification", theme: presentationData.theme), title: patchgramLocalized("Notifications"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openAccountNotifications()
            })
        case .nftInfoHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("NFT INFO"), sectionId: self.section)
        case let .nftPurchaseDatePrices(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramClock", theme: presentationData.theme), title: patchgramLocalized("Prices at Purchase Date"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateNftPurchaseDatePrices)
        case let .nftCollectiblePrices(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMoneyNotifications", theme: presentationData.theme), title: patchgramLocalized("Collectible Prices"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateNftCollectiblePrices)
        case let .nftCollectiblePricesCurrency(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMoneyNotifications", theme: presentationData.theme), title: patchgramLocalized("Currency"), label: patchgramCollectiblePriceCurrencyTitle(value), sectionId: self.section, style: .blocks, action: {
                arguments.presentNftCollectiblePricesCurrencyPicker(value)
            }, tag: PatchgramAccountsEntryTag.nftCollectiblePricesCurrency)
        case .myProfileHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("MY PROFILE"), sectionId: self.section)
        case let .myProfileHidePhone(full, spoiler, onCapture):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramPhone", theme: presentationData.theme), title: patchgramLocalized("Hide Phone"), label: patchgramProfileHidingLabel(full: full, spoiler: spoiler, onCapture: onCapture), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentMyProfilePicker(.phone)
            }, tag: PatchgramAccountsEntryTag.myProfilePhone)
        case let .myProfileHideId(spoiler, onCapture):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramID", theme: presentationData.theme), title: patchgramLocalized("Hide Profile ID"), label: patchgramOtherProfileLabel(spoiler: spoiler, onCapture: onCapture), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentMyProfilePicker(.id)
            }, tag: PatchgramAccountsEntryTag.myProfileId)
        case let .myProfileHideUsernames(spoiler, onCapture):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramText", theme: presentationData.theme), title: patchgramLocalized("Hide Usernames"), label: patchgramOtherProfileLabel(spoiler: spoiler, onCapture: onCapture), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentMyProfilePicker(.usernames)
            }, tag: PatchgramAccountsEntryTag.myProfileUsernames)
        case let .myProfileHideVisualBalance(value, enabled):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMoneyNotifications", theme: presentationData.theme), title: patchgramLocalized("Hide Visual Balance"), value: value, enabled: enabled, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateHideMyProfileVisualBalance)
        case .myProfileFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("The same covering, applied to your own profile. \"Full\" takes the phone row away altogether instead of covering it, so it does not combine with the rest.")), sectionId: self.section)
        case .otherProfilesHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("OTHER PROFILES"), sectionId: self.section)
        case let .otherProfileHidePhone(full, spoiler, onCapture):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramPhone", theme: presentationData.theme), title: patchgramLocalized("Hide Phone"), label: patchgramProfileHidingLabel(full: full, spoiler: spoiler, onCapture: onCapture), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentOtherProfilePicker(.phone)
            }, tag: PatchgramAccountsEntryTag.otherProfilePhone)
        case let .otherProfileHideId(full, spoiler, onCapture):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramID", theme: presentationData.theme), title: patchgramLocalized("Hide Profile ID"), label: patchgramProfileHidingLabel(full: full, spoiler: spoiler, onCapture: onCapture), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentOtherProfilePicker(.id)
            }, tag: PatchgramAccountsEntryTag.otherProfileId)
        case let .otherProfileHideUsernames(full, spoiler, onCapture):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramText", theme: presentationData.theme), title: patchgramLocalized("Hide Usernames"), label: patchgramProfileHidingLabel(full: full, spoiler: spoiler, onCapture: onCapture), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentOtherProfilePicker(.usernames)
            }, tag: PatchgramAccountsEntryTag.otherProfileUsernames)
        case let .otherProfileHideVisualBalance(value, enabled):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMoneyNotifications", theme: presentationData.theme), title: patchgramLocalized("Hide Visual Balance"), value: value, enabled: enabled, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateHideOtherProfilesVisualBalance)
        case let .otherProfileHideBlockedMessages(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramShield", theme: presentationData.theme), title: patchgramLocalized("Hide Message Blocked Users"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateHideBlockedMessages(value)
            })
        case let .otherProfilesFooter(includesBlockedMessages):
            let text: String
            if includesBlockedMessages {
                text = patchgramLocalized("Covers another person's details on their profile. \"Full\" takes the row away altogether, so it does not combine with the rest; \"Spoiler\" hides the value behind a tap to reveal and \"Screen sharing\" keeps it out of screenshots, and those two can be used together.\n\nHide Message Blocked Users leaves what a blocked person writes out of the chat, out of replies to it, and out of the chat list.")
            } else {
                text = patchgramLocalized("Covers another person's details on their profile. \"Full\" takes the row away altogether, so it does not combine with the rest; \"Spoiler\" hides the value behind a tap to reveal and \"Screen sharing\" keeps it out of screenshots, and those two can be used together.")
            }
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }

}

private func patchgramCollectiblePriceCurrencyTitle(_ currency: PatchgramCollectiblePriceCurrency) -> String {
    switch currency {
    case .gram:
        return "GRAM"
    case .usd:
        return "USD"
    }
}

private func patchgramAccountsController(context: AccountContext, premiumFocus: PatchgramSettingsFocus? = nil, deepLinkEntry: String? = nil) -> ViewController {
    let deepLinkFocus = deepLinkEntry.map { PatchgramSettingsFocus(targetEntry: $0) }
    var pushControllerImpl: ((ViewController) -> Void)?
    var getNavigationControllerImpl: (() -> NavigationController?)?
    var presentControllerImpl: ((ViewController) -> Void)?
    var presentInGlobalOverlayImpl: ((ViewController) -> Void)?
    var findOtherProfileNode: ((PatchgramAccountsEntryTag) -> ItemListDisclosureItemNode?)?
    // The selector is opened from a row and needs the values as they stand at that moment; the
    // entries are rebuilt from the shared data and cannot be read back from here.
    let latestSettingsValue = Atomic<PatchgramSettings>(value: PatchgramSettings.defaultSettings)

    let arguments = PatchgramAccountsArguments(
        context: context,
        openManageList: {
            guard PatchgramRuntime.hasPremiumFeature(.accounts) else { return }
            pushControllerImpl?(patchgramManageAccountsController(context: context))
        },
        openSessionBackup: {
            guard PatchgramRuntime.hasPremiumFeature(.accounts) else { return }
            pushControllerImpl?(patchgramSessionBackupController(context: context))
        },
        updateUnlimitedAccounts: { value in
            PatchgramRuntime.unlimitedAccounts = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedUnlimitedAccounts(value)
            }).start()
        },
        updateHidePhone: { value in
            PatchgramRuntime.hidePhone = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedHidePhone(value)
            }).start()
        },
        updateShowProfileId: { value in
            PatchgramRuntime.showProfileId = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedShowProfileId(value)
            }).start()
        },
        updateShowDataCenter: { value in
            PatchgramRuntime.showDataCenter = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedShowDataCenter(value)
            }).start()
        },
        updateShowDataCenterWithId: { value in
            PatchgramRuntime.showDataCenterWithId = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedShowDataCenterWithId(value)
            }).start()
        },
        updateShowMutualContact: { value in
            PatchgramRuntime.showMutualContact = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedShowMutualContact(value)
            }).start()
        },
        updateShowChannelJoinedDate: { value in
            PatchgramRuntime.showChannelJoinedDate = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedShowChannelJoinedDate(value)
            }).start()
        },
        updateShowRegistrationDate: { value in
            PatchgramRuntime.showRegistrationDate = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedShowRegistrationDate(value)
            }).start()
        },
        updateNftPurchaseDatePrices: { value in
            PatchgramRuntime.nftPurchaseDatePrices = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedNftPurchaseDatePrices(value) }).start()
        },
        updateNftCollectiblePrices: { value in
            PatchgramRuntime.nftCollectiblePrices = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedNftCollectiblePrices(value) }).start()
        },
        presentNftCollectiblePricesCurrencyPicker: { currentValue in
            let update: (PatchgramCollectiblePriceCurrency) -> Void = { currency in
                PatchgramRuntime.nftCollectiblePricesInUSD = currency == .usd
                let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                    var settings = settings
                    settings.nftCollectiblePricesCurrency = currency
                    return settings
                }).start()
            }
            patchgramPresentSelector(
                context: context,
                sourceNode: findOtherProfileNode?(.nftCollectiblePricesCurrency),
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: presentControllerImpl,
                options: PatchgramCollectiblePriceCurrency.allCases.map { currency in
                    (title: patchgramCollectiblePriceCurrencyTitle(currency), isSelected: currentValue == currency, action: { update(currency) })
                }
            )
        },
        openDateRegBot: {
            context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: "https://t.me/dateregbot", forceExternal: false, presentationData: context.sharedContext.currentPresentationData.with { $0 }, navigationController: getNavigationControllerImpl?(), dismissInput: {})
        },
        openAccountNotifications: {
            pushControllerImpl?(patchgramAccountNotificationsController(context: context))
        },
        presentOtherProfilePicker: { field in
            let settings = latestSettingsValue.with { $0 }
            let full: Bool
            let spoiler: Bool
            let onCapture: Bool
            let tag: PatchgramAccountsEntryTag
            switch field {
            case .phone:
                full = settings.otherProfileHidePhoneFull
                spoiler = settings.otherProfileHidePhone
                onCapture = settings.otherProfileHidePhoneOnCapture
                tag = .otherProfilePhone
            case .id:
                full = settings.otherProfileHideIdFull
                spoiler = settings.otherProfileHideId
                onCapture = settings.otherProfileHideIdOnCapture
                tag = .otherProfileId
            case .usernames:
                full = settings.otherProfileHideUsernamesFull
                spoiler = settings.otherProfileHideUsernames
                onCapture = settings.otherProfileHideUsernamesOnCapture
                tag = .otherProfileUsernames
            }

            let apply: (Bool, Bool, Bool) -> Void = { full, spoiler, onCapture in
                switch field {
                case .phone:
                    PatchgramRuntime.otherProfileHidePhoneFull = full
                    PatchgramRuntime.otherProfileHidePhone = spoiler
                    PatchgramRuntime.otherProfileHidePhoneOnCapture = onCapture
                case .id:
                    PatchgramRuntime.otherProfileHideIdFull = full
                    PatchgramRuntime.otherProfileHideId = spoiler
                    PatchgramRuntime.otherProfileHideIdOnCapture = onCapture
                case .usernames:
                    PatchgramRuntime.otherProfileHideUsernamesFull = full
                    PatchgramRuntime.otherProfileHideUsernames = spoiler
                    PatchgramRuntime.otherProfileHideUsernamesOnCapture = onCapture
                }
                let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                    var settings = settings
                    switch field {
                    case .phone:
                        settings.otherProfileHidePhoneFull = full
                        settings.otherProfileHidePhone = spoiler
                        settings.otherProfileHidePhoneOnCapture = onCapture
                    case .id:
                        settings.otherProfileHideIdFull = full
                        settings.otherProfileHideId = spoiler
                        settings.otherProfileHideIdOnCapture = onCapture
                    case .usernames:
                        settings.otherProfileHideUsernamesFull = full
                        settings.otherProfileHideUsernames = spoiler
                        settings.otherProfileHideUsernamesOnCapture = onCapture
                    }
                    return settings
                }).start()
            }

            patchgramPresentSelector(
                context: context,
                sourceNode: findOtherProfileNode?(tag),
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: presentControllerImpl,
                options: [
                    (title: patchgramLocalized("Disable"), isSelected: !full && !spoiler && !onCapture, action: {
                        apply(false, false, false)
                    }),
                    // Taking the row away and covering it are different answers to the same
                    // question, so "Full" clears the other two rather than adding to them.
                    (title: patchgramLocalized("Full"), isSelected: full, action: {
                        apply(!full, false, false)
                    }),
                    // The other two toggle on their own, so they can be held together; "Disable" is
                    // the absence of all three rather than a state beside them.
                    (title: patchgramLocalized("Spoiler"), isSelected: spoiler, action: {
                        apply(false, !spoiler, onCapture)
                    }),
                    (title: patchgramLocalized("Screen sharing"), isSelected: onCapture, action: {
                        apply(false, spoiler, !onCapture)
                    })
                ]
            )
        },
        presentMyProfilePicker: { field in
            let settings = latestSettingsValue.with { $0 }
            let spoiler: Bool
            let onCapture: Bool
            let tag: PatchgramAccountsEntryTag
            switch field {
            case .phone:
                spoiler = settings.myProfileHidePhone
                onCapture = settings.myProfileHidePhoneOnCapture
                tag = .myProfilePhone
            case .id:
                spoiler = settings.myProfileHideId
                onCapture = settings.myProfileHideIdOnCapture
                tag = .myProfileId
            case .usernames:
                spoiler = settings.myProfileHideUsernames
                onCapture = settings.myProfileHideUsernamesOnCapture
                tag = .myProfileUsernames
            }
            let isFull = field == .phone && settings.hidePhone

            let apply: (Bool, Bool, Bool) -> Void = { full, spoiler, onCapture in
                switch field {
                case .phone:
                    PatchgramRuntime.hidePhone = full
                    PatchgramRuntime.myProfileHidePhone = spoiler
                    PatchgramRuntime.myProfileHidePhoneOnCapture = onCapture
                case .id:
                    PatchgramRuntime.myProfileHideId = spoiler
                    PatchgramRuntime.myProfileHideIdOnCapture = onCapture
                case .usernames:
                    PatchgramRuntime.myProfileHideUsernames = spoiler
                    PatchgramRuntime.myProfileHideUsernamesOnCapture = onCapture
                }
                let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                    var settings = settings
                    switch field {
                    case .phone:
                        settings.hidePhone = full
                        settings.myProfileHidePhone = spoiler
                        settings.myProfileHidePhoneOnCapture = onCapture
                    case .id:
                        settings.myProfileHideId = spoiler
                        settings.myProfileHideIdOnCapture = onCapture
                    case .usernames:
                        settings.myProfileHideUsernames = spoiler
                        settings.myProfileHideUsernamesOnCapture = onCapture
                    }
                    return settings
                }).start()
            }

            var options: [(title: String, isSelected: Bool, action: () -> Void)] = []
            options.append((title: patchgramLocalized("Disable"), isSelected: !isFull && !spoiler && !onCapture, action: {
                apply(false, false, false)
            }))
            if field == .phone {
                // Taking the row away and covering it are different answers to the same question,
                // so choosing one clears the other rather than adding to it.
                options.append((title: patchgramLocalized("Full"), isSelected: isFull, action: {
                    apply(!isFull, false, false)
                }))
            }
            options.append((title: patchgramLocalized("Spoiler"), isSelected: spoiler, action: {
                apply(false, !spoiler, onCapture)
            }))
            options.append((title: patchgramLocalized("Screen sharing"), isSelected: onCapture, action: {
                apply(false, spoiler, !onCapture)
            }))

            patchgramPresentSelector(
                context: context,
                sourceNode: findOtherProfileNode?(tag),
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: presentControllerImpl,
                options: options
            )
        },
        updateHideBlockedMessages: { value in
            PatchgramRuntime.hideBlockedMessages = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedHideBlockedMessages(value)
            }).start()
        },
        updateHideMyProfileVisualBalance: { value in
            guard !PatchgramRuntime.disablePaidVisualsMoney else { return }
            PatchgramRuntime.hideMyProfileVisualBalance = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                guard !(settings.disableAllPaidVisuals && settings.disablePaidVisualsMoney) else { return settings }
                var settings = settings
                settings.hideMyProfileVisualBalance = value
                return settings
            }).start()
        },
        updateHideOtherProfilesVisualBalance: { value in
            guard !PatchgramRuntime.disablePaidVisualsMoney else { return }
            PatchgramRuntime.hideOtherProfilesVisualBalance = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                guard !(settings.disableAllPaidVisuals && settings.disablePaidVisualsMoney) else { return settings }
                var settings = settings
                settings.hideOtherProfilesVisualBalance = value
                return settings
            }).start()
        }
    )

    // Search inside this section. Premium-only rows never enter `entries` for an account without
    // them, so an empty query and a matching one are equally unable to surface a paid switch.
    let search = PatchgramSettingsSectionSearch()
    let rowReveal = PatchgramRowRevealAnimation()
    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager),
        PatchgramPremiumManager.shared.state,
        search.state
    )
    |> deliverOnMainQueue
    |> map { presentationData, sharedData, premiumState, searchState -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData
        let _ = latestSettingsValue.swap(settings)

        var entries: [PatchgramAccountsEntry] = []
        if premiumState.active {
            entries.append(.manageList)
            entries.append(.sessionBackup)
        }
        // Notifications is not a paid row: switching pushes off for an account you are signed into
        // is plain account management, and it was only inside the gate above by accident.
        entries.append(.accountNotifications)
        entries.append(.unlimitedAccounts(settings.unlimitedAccounts))
        entries.append(.profileInfoHeader)
        entries.append(.showProfileId(settings.showProfileId))
        // Sub-option: only shown while "Show Profile ID" is enabled.
        if settings.showProfileId {
            entries.append(.showDataCenter(settings.showDataCenter))
            if settings.showDataCenter {
                entries.append(.showDataCenterWithId(settings.showDataCenterWithId))
            }
        }
        entries.append(.showMutualContact(settings.showMutualContact))
        entries.append(.showChannelJoinedDate(settings.showChannelJoinedDate))
        // Premium-only: each uncached profile costs a paid backend lookup. The footer
        // credits that lookup's source, so it is absent along with the row.
        if premiumState.active {
            entries.append(.showRegistrationDate(settings.showRegistrationDate))
            entries.append(.profileInfoFooter)
        }

        entries.append(.nftInfoHeader)
        entries.append(.nftPurchaseDatePrices(settings.nftPurchaseDatePrices))
        entries.append(.nftCollectiblePrices(settings.nftCollectiblePrices))
        if settings.nftCollectiblePrices {
            entries.append(.nftCollectiblePricesCurrency(settings.nftCollectiblePricesCurrency))
        }

        entries.append(.myProfileHeader)
        entries.append(.myProfileHidePhone(settings.hidePhone, settings.myProfileHidePhone, settings.myProfileHidePhoneOnCapture))
        // Same rule as the section below: with "Show Profile ID" off there is no row to cover.
        if settings.showProfileId {
            entries.append(.myProfileHideId(settings.myProfileHideId, settings.myProfileHideIdOnCapture))
        }
        entries.append(.myProfileHideUsernames(settings.myProfileHideUsernames, settings.myProfileHideUsernamesOnCapture))
        entries.append(.myProfileHideVisualBalance(settings.hideMyProfileVisualBalance, !(settings.disableAllPaidVisuals && settings.disablePaidVisualsMoney)))
        entries.append(.myProfileFooter)
        entries.append(.otherProfilesHeader)
        entries.append(.otherProfileHidePhone(settings.otherProfileHidePhoneFull, settings.otherProfileHidePhone, settings.otherProfileHidePhoneOnCapture))
        // Nothing to hide while the id is not being shown in the first place: with "Show Profile ID"
        // off, no profile carries the row this covers.
        if settings.showProfileId {
            entries.append(.otherProfileHideId(settings.otherProfileHideIdFull, settings.otherProfileHideId, settings.otherProfileHideIdOnCapture))
        }
        entries.append(.otherProfileHideUsernames(settings.otherProfileHideUsernamesFull, settings.otherProfileHideUsernames, settings.otherProfileHideUsernamesOnCapture))
        entries.append(.otherProfileHideVisualBalance(settings.hideOtherProfilesVisualBalance, !(settings.disableAllPaidVisuals && settings.disablePaidVisualsMoney)))
        // Premium. Hidden rather than shown disabled, like every paid row here: one that never
        // enters `entries` is also one the settings search cannot surface.
        if premiumState.active {
            entries.append(.otherProfileHideBlockedMessages(settings.hideBlockedMessages))
        }
        entries.append(.otherProfilesFooter(premiumState.active))

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Accounts")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let displayedEntries = search.filterEntries(patchgramLocalizedEntries(entries, language: settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode)), query: searchState.query, presentationData: ItemListPresentationData(presentationData), arguments: arguments)
        premiumFocus?.update(entries: displayedEntries) { entry in
            switch entry.entry {
            case .manageList, .sessionBackup: return true
            default: return false
            }
        }
        let preparedEntries = patchgramPrepareDeepLinkEntries(displayedEntries, focus: deepLinkFocus)
        let animateRowReveal = rowReveal.shouldAnimate(preparedEntries)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: preparedEntries, style: .blocks, searchItem: search.searchItem(presentationData: ItemListPresentationData(presentationData), state: searchState), footerItem: search.footerItem(presentationData: ItemListPresentationData(presentationData), state: searchState), initialScrollToItem: deepLinkFocus?.initialScrollToItem() ?? premiumFocus?.initialScrollToItem() ?? search.initialScrollToItem(), animateChanges: animateRowReveal && searchState.query.isEmpty && !searchState.isSearching)

        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    deepLinkFocus?.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    search.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    premiumFocus?.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    pushControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    getNavigationControllerImpl = { [weak controller] in
        return controller?.navigationController as? NavigationController
    }
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    presentInGlobalOverlayImpl = { [weak controller] c in
        controller?.presentInGlobalOverlay(c, with: nil)
    }
    findOtherProfileNode = { [weak controller] tag in
        return controller?.itemNode(forTag: tag) as? ItemListDisclosureItemNode
    }

    return controller
}

// MARK: - Messages

private struct PatchgramRecordingInputDevice: Equatable {
    let id: String
    let name: String
}

private struct PatchgramRecordingInputOption {
    let input: MediaRecordingInput
    let deviceId: String?
    let deviceName: String?
    let title: String
}

private func patchgramAvailableRecordingInputDevices(audioSession: ManagedAudioSession) -> Signal<[PatchgramRecordingInputDevice], NoError> {
    return Signal { subscriber in
        let disposable = MetaDisposable()
        disposable.set(audioSession.push(audioSessionType: .record(speaker: false, video: false, withOthers: true), once: true, activate: { _ in
            var knownIds = Set<String>()
            let devices = (AVAudioSession.sharedInstance().availableInputs ?? []).compactMap { input -> PatchgramRecordingInputDevice? in
                guard input.portType != .builtInMic, knownIds.insert(input.uid).inserted else {
                    return nil
                }
                return PatchgramRecordingInputDevice(id: input.uid, name: input.portName)
            }.sorted(by: { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending })
            subscriber.putNext(devices)
            subscriber.putCompletion()
            Queue.mainQueue().async {
                disposable.dispose()
            }
        }, deactivate: { _ in
            return .single(Void())
        }))
        return disposable
    }
}

private func patchgramRecordingInputTitle(_ input: MediaRecordingInput, deviceName: String? = nil) -> String {
    switch input {
    case .automatic:
        return patchgramLocalized("Automatic")
    case .builtIn:
        return patchgramLocalized("Built-in microphone")
    case .external:
        return patchgramLocalized("Headset or external microphone")
    case .device:
        return deviceName ?? patchgramLocalized("Specific device")
    }
}

private func patchgramRecordingInputOptions(devices: [PatchgramRecordingInputDevice], currentInput: MediaRecordingInput, currentDeviceId: String?, currentDeviceName: String?) -> [PatchgramRecordingInputOption] {
    var options: [PatchgramRecordingInputOption] = [
        PatchgramRecordingInputOption(input: .automatic, deviceId: nil, deviceName: nil, title: patchgramRecordingInputTitle(.automatic)),
        PatchgramRecordingInputOption(input: .builtIn, deviceId: nil, deviceName: nil, title: patchgramRecordingInputTitle(.builtIn)),
        PatchgramRecordingInputOption(input: .external, deviceId: nil, deviceName: nil, title: patchgramRecordingInputTitle(.external))
    ]
    for device in devices {
        options.append(PatchgramRecordingInputOption(input: .device, deviceId: device.id, deviceName: device.name, title: device.name))
    }
    if currentInput == .device, let currentDeviceId, !devices.contains(where: { $0.id == currentDeviceId }) {
        let name = currentDeviceName ?? patchgramLocalized("Specific device")
        options.append(PatchgramRecordingInputOption(input: .device, deviceId: currentDeviceId, deviceName: currentDeviceName, title: "\(name) — \(patchgramLocalized("Unavailable"))"))
    }
    return options
}

enum PatchgramContextMenuSetting {
    case selectFromUser
    case saveToCloud
    case hideForwardName
    case restrict
    case report
    case reply
    case pin
    case saveMedia
    case messageReplies
    case embed
    case burn
    case patchgram
    case sendLogs
    case copyStickerId
    case editSticker
    case viewStickerSet
    case addToFavorites
    case saveForSoundpad
}

// Patchgram: writing one context-menu switch. It sits outside both screens because the switches
// live on their own screen now, while Messages carries only the row that opens it.
func patchgramUpdateContextMenuSetting(context: AccountContext, setting: PatchgramContextMenuSetting, value: Bool) {
    switch setting {
    case .selectFromUser:
        PatchgramRuntime.contextShowSelectFromUser = value
        _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedContextShowSelectFromUser(value) }).start()
    case .saveToCloud:
        PatchgramRuntime.contextShowSaveToCloud = value
        _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedContextShowSaveToCloud(value) }).start()
    case .hideForwardName:
        PatchgramRuntime.contextShowHideForwardName = value
        _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedContextShowHideForwardName(value) }).start()
    case .restrict:
        PatchgramRuntime.contextShowRestrict = value
        _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedContextShowRestrict(value) }).start()
    case .report:
        PatchgramRuntime.contextShowReport = value
        _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedContextShowReport(value) }).start()
    case .reply:
        PatchgramRuntime.contextShowReply = value
        _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedContextShowReply(value) }).start()
    case .pin:
        PatchgramRuntime.contextShowPin = value
        _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedContextShowPin(value) }).start()
    case .saveMedia:
        PatchgramRuntime.contextShowSaveMedia = value
        _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedContextShowSaveMedia(value) }).start()
    case .messageReplies:
        PatchgramRuntime.contextShowMessageReplies = value
        _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedContextShowMessageReplies(value) }).start()
    case .patchgram:
        PatchgramRuntime.contextShowPatchgram = value
        _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedContextShowPatchgram(value) }).start()
    case .sendLogs:
        PatchgramRuntime.contextShowSendLogs = value
        _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedContextShowSendLogs(value) }).start()
    case .copyStickerId:
        PatchgramRuntime.contextShowCopyStickerId = value
        _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedContextShowCopyStickerId(value) }).start()
    case .editSticker:
        PatchgramRuntime.contextShowEditSticker = value
        _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedContextShowEditSticker(value) }).start()
    case .viewStickerSet:
        PatchgramRuntime.contextShowViewStickerSet = value
        _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedContextShowViewStickerSet(value) }).start()
    case .addToFavorites:
        PatchgramRuntime.contextShowAddToFavorites = value
        _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedContextShowAddToFavorites(value) }).start()
    case .saveForSoundpad:
        PatchgramRuntime.contextShowSaveForSoundpad = value
        _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedContextShowSaveForSoundpad(value) }).start()
    case .embed:
        PatchgramRuntime.contextShowEmbed = value
        _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedContextShowEmbed(value) }).start()
    case .burn:
        guard PatchgramRuntime.premiumActive else { return }
        PatchgramRuntime.contextShowBurn = value
        _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedContextShowBurn(value) }).start()
    }
}

private final class PatchgramMessagesArguments {
    let openExtendedEssentials: () -> Void
    let openRecordingSettings: () -> Void
    let updateAlwaysOffline: (Bool) -> Void
    let updateDisableReadMessages: (Bool) -> Void
    let updateReadMessagesOnAction: (Bool) -> Void
    let updateDisableWritingStatus: (Bool) -> Void
    let updateLocalDrafts: (Bool) -> Void
    let updateSendMessagesWithDelay: (Bool) -> Void
    let updateSecondsInMessages: (Bool) -> Void
    let updateSecondsPlace: (TimestampSecondsPlace, Bool) -> Void
    let updateDisableTextSpoilers: (Bool) -> Void
    let updateDisableMediaSpoilers: (Bool) -> Void
    let updateSaveDeletedMessages: (Bool) -> Void
    let updateSaveDeletedFromBots: (Bool) -> Void
    let updateSaveEditHistory: (Bool) -> Void
    let openContextMenuSettings: () -> Void
    let updateDoubleTapToEditMessages: (Bool) -> Void
    let updateEditTextWhenForwarding: (Bool) -> Void
    let updateSendInlineResultsWithoutVia: (Bool) -> Void
    let updateRememberSendAsPeer: (Bool) -> Void
    let updateShowMediaOrigin: (Bool) -> Void
    let presentMediaOriginPicker: () -> Void
    let updateMessageDeletionEffects: (Bool) -> Void
    var updateHideNotifications: (Bool) -> Void = { _ in }
    var updateOpenMessageMenuOnTap: (Bool) -> Void = { _ in }
    var updateOpenVideoFilesInGallery: (Bool) -> Void = { _ in }
    var updateAlwaysOfflineSendWarning: (Bool) -> Void = { _ in }
    var openReadActions: () -> Void = {}
    var updateChatExport: (Bool) -> Void = { _ in }
    var openExportedChats: () -> Void = {}
    var toggleHiddenNotification: (Int) -> Void = { _ in }
    var toggleNotificationsExpansion: () -> Void = {}
    let updateHidePreviewLinks: (Bool) -> Void
    let updateDisableWidgets: (Bool) -> Void
    let updateWarnMisleadingLinks: (Bool) -> Void
    let updateSendMediaInHighQuality: (Bool) -> Void
    let openShot: () -> Void
    let updateForwardedOriginalDate: (Bool) -> Void
    let updateShowForwardCounts: (Bool) -> Void
    let updateExactViewCounts: (Bool) -> Void
    let presentRecordingInputPicker: (MediaRecordingInput, String?, String?) -> Void
    let openExtendedCustomize: () -> Void
    let openExtendedCache: () -> Void
    let openProtectedContent: () -> Void
    let openDisableReadMessagesExceptions: () -> Void
    let openDisableWritingStatusExceptions: () -> Void

    init(openExtendedEssentials: @escaping () -> Void, openRecordingSettings: @escaping () -> Void, updateAlwaysOffline: @escaping (Bool) -> Void, updateDisableReadMessages: @escaping (Bool) -> Void, updateReadMessagesOnAction: @escaping (Bool) -> Void, updateDisableWritingStatus: @escaping (Bool) -> Void, updateLocalDrafts: @escaping (Bool) -> Void, updateSendMessagesWithDelay: @escaping (Bool) -> Void, updateSecondsInMessages: @escaping (Bool) -> Void, updateSecondsPlace: @escaping (TimestampSecondsPlace, Bool) -> Void, updateDisableTextSpoilers: @escaping (Bool) -> Void, updateDisableMediaSpoilers: @escaping (Bool) -> Void, updateSaveDeletedMessages: @escaping (Bool) -> Void, updateSaveDeletedFromBots: @escaping (Bool) -> Void, updateSaveEditHistory: @escaping (Bool) -> Void, openContextMenuSettings: @escaping () -> Void, updateDoubleTapToEditMessages: @escaping (Bool) -> Void, updateEditTextWhenForwarding: @escaping (Bool) -> Void, updateSendInlineResultsWithoutVia: @escaping (Bool) -> Void, updateRememberSendAsPeer: @escaping (Bool) -> Void, updateShowMediaOrigin: @escaping (Bool) -> Void, presentMediaOriginPicker: @escaping () -> Void, updateMessageDeletionEffects: @escaping (Bool) -> Void, updateHidePreviewLinks: @escaping (Bool) -> Void, updateDisableWidgets: @escaping (Bool) -> Void, updateWarnMisleadingLinks: @escaping (Bool) -> Void, updateSendMediaInHighQuality: @escaping (Bool) -> Void, openShot: @escaping () -> Void, updateForwardedOriginalDate: @escaping (Bool) -> Void, updateShowForwardCounts: @escaping (Bool) -> Void, updateExactViewCounts: @escaping (Bool) -> Void, presentRecordingInputPicker: @escaping (MediaRecordingInput, String?, String?) -> Void, openExtendedCustomize: @escaping () -> Void, openExtendedCache: @escaping () -> Void, openProtectedContent: @escaping () -> Void, openDisableReadMessagesExceptions: @escaping () -> Void, openDisableWritingStatusExceptions: @escaping () -> Void) {
        self.openExtendedEssentials = openExtendedEssentials
        self.openRecordingSettings = openRecordingSettings
        self.updateAlwaysOffline = updateAlwaysOffline
        self.updateDisableReadMessages = updateDisableReadMessages
        self.updateReadMessagesOnAction = updateReadMessagesOnAction
        self.updateDisableWritingStatus = updateDisableWritingStatus
        self.updateLocalDrafts = updateLocalDrafts
        self.updateSendMessagesWithDelay = updateSendMessagesWithDelay
        self.updateSecondsInMessages = updateSecondsInMessages
        self.updateSecondsPlace = updateSecondsPlace
        self.updateDisableTextSpoilers = updateDisableTextSpoilers
        self.updateDisableMediaSpoilers = updateDisableMediaSpoilers
        self.updateSaveDeletedMessages = updateSaveDeletedMessages
        self.updateSaveDeletedFromBots = updateSaveDeletedFromBots
        self.updateSaveEditHistory = updateSaveEditHistory
        self.openContextMenuSettings = openContextMenuSettings
        self.updateDoubleTapToEditMessages = updateDoubleTapToEditMessages
        self.updateEditTextWhenForwarding = updateEditTextWhenForwarding
        self.updateSendInlineResultsWithoutVia = updateSendInlineResultsWithoutVia
        self.updateRememberSendAsPeer = updateRememberSendAsPeer
        self.updateShowMediaOrigin = updateShowMediaOrigin
        self.presentMediaOriginPicker = presentMediaOriginPicker
        self.updateMessageDeletionEffects = updateMessageDeletionEffects
        self.updateHidePreviewLinks = updateHidePreviewLinks
        self.updateDisableWidgets = updateDisableWidgets
        self.updateWarnMisleadingLinks = updateWarnMisleadingLinks
        self.updateSendMediaInHighQuality = updateSendMediaInHighQuality
        self.updateForwardedOriginalDate = updateForwardedOriginalDate
        self.updateShowForwardCounts = updateShowForwardCounts
        self.updateExactViewCounts = updateExactViewCounts
        self.openShot = openShot
        self.presentRecordingInputPicker = presentRecordingInputPicker
        self.openExtendedCustomize = openExtendedCustomize
        self.openExtendedCache = openExtendedCache
        self.openProtectedContent = openProtectedContent
        self.openDisableReadMessagesExceptions = openDisableReadMessagesExceptions
        self.openDisableWritingStatusExceptions = openDisableWritingStatusExceptions
    }
}

private enum PatchgramMessagesEntryTag: ItemListItemTag, Equatable {
    case recordingInput
    case mediaOrigin

    func isEqual(to other: ItemListItemTag) -> Bool {
        return (other as? PatchgramMessagesEntryTag) == self
    }
}

private enum PatchgramMessagesSection: Int32 {
    case extended
    case readStatus
    case writingStatus
    case draftsAndDelay
    case messageHistory
    case extendedTools
    case recording
    case contextMenu
    case media
    case display
    case spoilers
    case other
    case protected
    case chatExport
}

private enum PatchgramMessagesEntry: ItemListNodeEntry {
    case extendedEssentials
    case recordingHeader
    case recordingSettings
    case alwaysOffline(Bool)
    case alwaysOfflineSendWarning(Bool)
    case disableReadMessages(Bool)
    case readMessagesOnAction(Bool)
    case disableReadMessagesExceptions
    case disableWritingStatus(Bool)
    case disableWritingStatusExceptions
    case localDrafts(Bool)
    case sendMessagesWithDelay(Bool)
    case sendMessagesWithDelayFooter
    case extendedHeader
    case saveDeletedMessages(Bool)
    case saveDeletedFromBots(Bool)
    case saveEditHistory(Bool)
    case extendedCustomize
    case extendedCache
    case extendedFooter
    case contextMenuHeader
    case contextMenu
    case readActions
    case openMessageMenuOnTap(Bool)
    case openMessageMenuOnTapFooter
    case mediaHeader
    case showMediaOrigin(Bool)
    case mediaOrigin(String)
    case otherHeader
    case doubleTapToEditMessages(Bool)
    case editTextWhenForwarding(Bool)
    case sendInlineResultsWithoutVia(Bool)
    case sendInlineResultsWithoutViaFooter
    case messageDeletionEffects(Bool)
    case hideNotifications(Bool, Int32, Bool, Bool)
    case hidePreviewLinks(Bool)
    case disableWidgets(Bool)
    case warnMisleadingLinks(Bool)
    case warnMisleadingLinksFooter
    case sendMediaInHighQuality(Bool)
    case shot(Bool)
    case openVideoFilesInGallery(Bool)
    case openVideoFilesInGalleryFooter
    case forwardedOriginalDate(Bool)
    case showForwardCounts(Bool)
    case exactViewCounts(Bool)
    case rememberSendAsPeer(Bool)
    case recordingInput(MediaRecordingInput, String?, String?)
    case recordingInputFooter
    case disableTextSpoilers(Bool)
    case disableMediaSpoilers(Bool)
    case disableSpoilersFooter
    case secondsInMessages(Bool)
    case secondsInBubbles(Bool)
    case secondsInChatList(Bool)
    case secondsInLastSeen(Bool)
    case secondsInOtherPlaces(Bool)
    case secondsInMessagesFooter
    case protectedContent
    case chatExportHeader
    case chatExport(Bool)
    case exportedChats
    case chatExportFooter

    var section: ItemListSectionId {
        switch self {
        case .recordingHeader, .recordingSettings:
            return PatchgramMessagesSection.recording.rawValue
        case .extendedEssentials, .alwaysOffline, .alwaysOfflineSendWarning, .extendedHeader:
            return PatchgramMessagesSection.extended.rawValue
        case .disableReadMessages, .readMessagesOnAction, .disableReadMessagesExceptions:
            return PatchgramMessagesSection.readStatus.rawValue
        case .disableWritingStatus, .disableWritingStatusExceptions:
            return PatchgramMessagesSection.writingStatus.rawValue
        case .localDrafts, .sendMessagesWithDelay, .sendMessagesWithDelayFooter:
            return PatchgramMessagesSection.draftsAndDelay.rawValue
        case .saveDeletedMessages, .saveDeletedFromBots, .saveEditHistory:
            return PatchgramMessagesSection.messageHistory.rawValue
        case .extendedCustomize, .extendedCache, .extendedFooter:
            return PatchgramMessagesSection.extendedTools.rawValue
        case .contextMenuHeader, .contextMenu, .readActions, .openMessageMenuOnTap, .openMessageMenuOnTapFooter:
            return PatchgramMessagesSection.contextMenu.rawValue
        case .mediaHeader, .showMediaOrigin, .mediaOrigin, .sendMediaInHighQuality, .shot, .openVideoFilesInGallery, .openVideoFilesInGalleryFooter:
            return PatchgramMessagesSection.media.rawValue
        case .otherHeader, .doubleTapToEditMessages, .editTextWhenForwarding, .sendInlineResultsWithoutVia, .sendInlineResultsWithoutViaFooter, .hideNotifications, .hidePreviewLinks, .disableWidgets, .warnMisleadingLinks, .warnMisleadingLinksFooter, .rememberSendAsPeer, .recordingInput, .recordingInputFooter:
            return PatchgramMessagesSection.other.rawValue
        case .disableTextSpoilers, .disableMediaSpoilers, .disableSpoilersFooter:
            return PatchgramMessagesSection.spoilers.rawValue
        case .messageDeletionEffects, .forwardedOriginalDate, .showForwardCounts, .exactViewCounts, .secondsInMessages, .secondsInBubbles, .secondsInChatList, .secondsInLastSeen, .secondsInOtherPlaces, .secondsInMessagesFooter:
            return PatchgramMessagesSection.display.rawValue
        case .protectedContent:
            return PatchgramMessagesSection.protected.rawValue
        case .chatExportHeader, .chatExport, .exportedChats, .chatExportFooter:
            return PatchgramMessagesSection.chatExport.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .recordingHeader: return 2
        case .recordingSettings: return 3
        case .extendedEssentials:
            return 1
        case .alwaysOffline:
            return 5
        case .alwaysOfflineSendWarning:
            return 6
        case .disableReadMessages:
            return 10
        case .readMessagesOnAction:
            return 20
        case .disableWritingStatus:
            return 30
        case .localDrafts:
            return 40
        case .sendMessagesWithDelay:
            return 50
        case .sendMessagesWithDelayFooter:
            return 55
        case .extendedHeader:
            return 0
        case .saveDeletedMessages:
            return 60
        case .saveDeletedFromBots:
            return 65
        case .saveEditHistory:
            return 70
        case .extendedCustomize:
            return 80
        case .extendedCache:
            return 85
        case .disableReadMessagesExceptions:
            return 25
        case .disableWritingStatusExceptions:
            return 35
        case .extendedFooter:
            return 90
        case .contextMenuHeader:
            return 95
        case .contextMenu:
            return 100
        case .readActions:
            return 103
        case .openMessageMenuOnTap:
            return 101
        case .openMessageMenuOnTapFooter:
            return 102
        case .mediaHeader:
            return 291
        case .showMediaOrigin:
            return 292
        case .mediaOrigin:
            return 293
        case .sendMediaInHighQuality:
            return 294
        case .shot:
            return 295
        case .openVideoFilesInGallery:
            return 296
        case .openVideoFilesInGalleryFooter:
            return 297
        case .otherHeader:
            return 300
        case .doubleTapToEditMessages:
            return 310
        case .editTextWhenForwarding:
            return 315
        case .sendInlineResultsWithoutVia:
            return 316
        case .sendInlineResultsWithoutViaFooter:
            return 317
        case .messageDeletionEffects:
            return 330
        case .hideNotifications:
            return 380
        case .hidePreviewLinks:
            return 370
        case .disableWidgets:
            return 375
        case .warnMisleadingLinks:
            return 385
        case .warnMisleadingLinksFooter:
            return 386
        case .forwardedOriginalDate:
            return 390
        case .showForwardCounts:
            return 395
        case .exactViewCounts:
            return 396
        case .rememberSendAsPeer:
            return 405
        case .recordingInput:
            return 410
        case .recordingInputFooter:
            return 420
        case .disableTextSpoilers:
            return 430
        case .disableMediaSpoilers:
            return 440
        case .disableSpoilersFooter:
            return 450
        case .secondsInMessages:
            return 470
        case .secondsInBubbles:
            return 471
        case .secondsInChatList:
            return 472
        case .secondsInLastSeen:
            return 473
        case .secondsInOtherPlaces:
            return 474
        case .secondsInMessagesFooter:
            return 480
        case .protectedContent:
            return 570
        case .chatExportHeader:
            return 580
        case .chatExport:
            return 581
        case .exportedChats:
            return 582
        case .chatExportFooter:
            return 583
        }
    }

    private var sortIndex: Int32 {
        switch self {
        case .rememberSendAsPeer:
            return 322
        case .readActions:
            // Right under the section header, above Context Menu.
            return 97
        default:
            return self.stableId
        }
    }

    static func <(lhs: PatchgramMessagesEntry, rhs: PatchgramMessagesEntry) -> Bool {
        if lhs.section != rhs.section {
            return lhs.section < rhs.section
        }
        return lhs.sortIndex < rhs.sortIndex
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramMessagesArguments
        switch self {
        case let .alwaysOffline(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramOffline", theme: presentationData.theme), title: patchgramLocalized("Always offline"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateAlwaysOffline(value)
            })
        case let .alwaysOfflineSendWarning(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramNotify", theme: presentationData.theme), title: patchgramLocalized("Warn before sending"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateAlwaysOfflineSendWarning(value)
            })
        case let .disableReadMessages(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramStoryHide", theme: presentationData.theme), title: patchgramLocalized("Disable read messages"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateDisableReadMessages(value)
            })
        case let .readMessagesOnAction(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramShow", theme: presentationData.theme), title: patchgramLocalized("Read on action"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateReadMessagesOnAction(value)
            })
        case .disableReadMessagesExceptions:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramList", theme: presentationData.theme), title: patchgramLocalized("Exceptions"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openDisableReadMessagesExceptions()
            })
        case let .disableWritingStatus(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramStoryHide", theme: presentationData.theme), title: patchgramLocalized("Disable writing status"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateDisableWritingStatus(value)
            })
        case .disableWritingStatusExceptions:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramList", theme: presentationData.theme), title: patchgramLocalized("Exceptions"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openDisableWritingStatusExceptions()
            })
        case let .localDrafts(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramDrafts", theme: presentationData.theme), title: patchgramLocalized("Local drafts"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateLocalDrafts(value)
            })
        case let .sendMessagesWithDelay(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramClock", theme: presentationData.theme), title: patchgramLocalized("Send messages with delay"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateSendMessagesWithDelay(value)
            })
        case .sendMessagesWithDelayFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Sends messages with a random delay of 10–15 seconds. If you use Always Offline, enable this to stay offline when sending messages.")), sectionId: self.section)
        case .recordingHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("ROUND VIDEOS & VOICE MESSAGES"), sectionId: self.section)
        case .recordingSettings:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramSelectCamera", theme: presentationData.theme), title: patchgramLocalized("Round Videos & Voice Messages"), label: "", sectionId: self.section, style: .blocks, action: arguments.openRecordingSettings)
        case .extendedEssentials:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramShow", theme: presentationData.theme), title: patchgramLocalized("Extended Essentials"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openExtendedEssentials()
            })
        case .extendedHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("EXTENDED ESSENTIALS"), sectionId: self.section)
        case let .saveDeletedFromBots(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramBot", theme: presentationData.theme), title: patchgramLocalized("Save deleted from bots"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateSaveDeletedFromBots)
        case let .saveDeletedMessages(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramTrash", theme: presentationData.theme), title: patchgramLocalized("Save deleted messages"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateSaveDeletedMessages(value)
            })
        case let .saveEditHistory(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramPen", theme: presentationData.theme), title: patchgramLocalized("Save edit history"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateSaveEditHistory(value)
            })
        case .extendedCustomize:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramCustomize", theme: presentationData.theme), title: patchgramLocalized("Customize"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openExtendedCustomize()
            })
        case .extendedCache:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramStorage", theme: presentationData.theme), title: patchgramLocalized("Cache"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openExtendedCache()
            })
        case .extendedFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Control read receipts, typing status, local drafts, delayed sending, and message history.")), sectionId: self.section)
        case .contextMenuHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("CONTEXT MENU"), sectionId: self.section)
        case .contextMenu:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramContext", theme: presentationData.theme), title: patchgramLocalized("Context Menu"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openContextMenuSettings()
            })
        case .readActions:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("Chat/Context Menu/MarkAsRead", theme: presentationData.theme), title: patchgramLocalized("Read Actions"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openReadActions()
            })
        case .mediaHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("MEDIA"), sectionId: self.section)
        case let .showMediaOrigin(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramShow", theme: presentationData.theme), title: patchgramLocalized("Show media origin"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateShowMediaOrigin(value)
            })
        case let .mediaOrigin(label):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramCamera", theme: presentationData.theme), title: patchgramLocalized("Spoof media origin"), label: label, labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentMediaOriginPicker()
            }, tag: PatchgramMessagesEntryTag.mediaOrigin)
        case .otherHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("OTHER"), sectionId: self.section)
        case let .openMessageMenuOnTap(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon(systemName: "hand.tap", theme: presentationData.theme), title: patchgramLocalized("Open menu on tap"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateOpenMessageMenuOnTap(value)
            })
        case .openMessageMenuOnTapFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("A tap on a message opens its menu. Links, media, buttons and replies still open with a tap.")), sectionId: self.section)
        case let .doubleTapToEditMessages(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramPen", theme: presentationData.theme), title: patchgramLocalized("Double-tap to edit messages"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateDoubleTapToEditMessages(value)
            })
        case let .editTextWhenForwarding(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("Chat/Context Menu/Forward", theme: presentationData.theme), title: patchgramLocalized("Edit Text When Forwarding"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateEditTextWhenForwarding(value)
            })
        case let .sendInlineResultsWithoutVia(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon(systemName: "at", theme: presentationData.theme), title: patchgramLocalized("Send Without via @bot"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateSendInlineResultsWithoutVia(value)
            })
        case .sendInlineResultsWithoutViaFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("An inline bot's result is sent as your own message, without \"via @bot\". Its buttons are not sent, and the bot cannot change the message later. Games, invoices and widgets are still sent through the bot.")), sectionId: self.section)
        case let .messageDeletionEffects(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramTrash", theme: presentationData.theme), title: patchgramLocalized("Message Deletion Effects"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateMessageDeletionEffects(value)
            })
        case let .sendMediaInHighQuality(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramHD", theme: presentationData.theme), title: patchgramLocalized("Send media in HD"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateSendMediaInHighQuality(value)
            })
        case let .forwardedOriginalDate(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramClock", theme: presentationData.theme), title: patchgramLocalized("Original date of forwards"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateForwardedOriginalDate)
        case let .showForwardCounts(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("Chat/Context Menu/Forward", theme: presentationData.theme), title: patchgramLocalized("Forward counts"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateShowForwardCounts)
        case let .exactViewCounts(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramShow", theme: presentationData.theme), title: patchgramLocalized("Exact view counts"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateExactViewCounts)
        case let .openVideoFilesInGallery(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon(systemName: "play.rectangle", theme: presentationData.theme), title: patchgramLocalized("Video files in gallery"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateOpenVideoFilesInGallery(value)
            })
        case .openVideoFilesInGalleryFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Videos sent as files open in the app's player, where a swipe closes them. Off: the system viewer.")), sectionId: self.section)
        case let .shot(value):
            // A page of its own (`patchgramShotSettingsController`): the switch moved there, with
            // everything a shot can show.
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramShot", theme: presentationData.theme), title: patchgramLocalized("Shot"), label: patchgramLocalized(value ? "On" : "Off"), sectionId: self.section, style: .blocks, action: {
                arguments.openShot()
            })
        case let .hidePreviewLinks(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramLink", theme: presentationData.theme), title: patchgramLocalized("Hide Preview Links"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateHidePreviewLinks)
        case let .disableWidgets(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramShot", theme: presentationData.theme), title: patchgramLocalized("Disable Widgets"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateDisableWidgets)
        case let .warnMisleadingLinks(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramNotify", theme: presentationData.theme), title: patchgramLocalized("Warn about disguised links"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateWarnMisleadingLinks)
        case .warnMisleadingLinksFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("A link whose text shows one address but opens another gets a red icon, and opening it shows where it really goes. Nothing is sent anywhere to check.")), sectionId: self.section)
        case let .hideNotifications(value, mask, expanded, moneyEnabled):
            let categories = [
                ("Reaction", "Chat/NavigateToReactions"),
                ("Mention", "Chat/NavigateToMentions"),
                ("Money", "PatchgramMoneyNotifications")
            ]
            return ItemListExpandableSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramNotify", theme: presentationData.theme), title: patchgramLocalized("Hide Notifications"), value: value, isExpanded: expanded, subItems: categories.enumerated().map { index, category in
                ItemListExpandableSwitchItem.SubItem(id: index, title: patchgramLocalized(category.0), isSelected: mask & (1 << index) != 0, isEnabled: index != 2 || moneyEnabled, icon: patchgramSettingsIcon(category.1, theme: presentationData.theme))
            }, switchEnabled: mask != 0, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateHideNotifications, selectAction: arguments.toggleNotificationsExpansion, subAction: { subItem in
                guard let index = subItem.id.base as? Int else { return }
                arguments.toggleHiddenNotification(index)
            })
        case let .recordingInput(value, deviceId, deviceName):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMic", theme: presentationData.theme), title: patchgramLocalized("Recording microphone"), label: patchgramRecordingInputTitle(value, deviceName: deviceName), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentRecordingInputPicker(value, deviceId, deviceName)
            }, tag: PatchgramMessagesEntryTag.recordingInput)
        case .recordingInputFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Used for voice messages and round videos. A specific device is remembered; while it is unavailable, the system automatically uses another input.")), sectionId: self.section)
        case let .disableTextSpoilers(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramStoryHide", theme: presentationData.theme), title: patchgramLocalized("Disable spoilers for text"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateDisableTextSpoilers(value)
            })
        case let .disableMediaSpoilers(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramStoryHide", theme: presentationData.theme), title: patchgramLocalized("Disable spoilers for media"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateDisableMediaSpoilers(value)
            })
        case .disableSpoilersFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Show spoiler-hidden content immediately, without tapping to reveal.")), sectionId: self.section)
        case let .secondsInMessages(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramClock", theme: presentationData.theme), title: patchgramLocalized("Seconds in messages"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateSecondsInMessages(value)
            })
        case let .secondsInBubbles(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("In message bubbles"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateSecondsPlace(.bubbles, value)
            })
        case let .secondsInChatList(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("In the chat list"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateSecondsPlace(.chatList, value)
            })
        case let .secondsInLastSeen(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("In last seen"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateSecondsPlace(.lastSeen, value)
            })
        case let .secondsInOtherPlaces(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("In other places"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateSecondsPlace(.other, value)
            })
        case .secondsInMessagesFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Choose where times show seconds. Last seen with seconds is the exact time instead of “5 minutes ago”. Other places: message info, read and reaction times, media dates and logs.")), sectionId: self.section)
        case let .rememberSendAsPeer(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramChannel", theme: presentationData.theme), title: patchgramLocalized("Post as channel by default"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateRememberSendAsPeer(value)
            })
        case .protectedContent:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramShield", theme: presentationData.theme), title: patchgramLocalized("Protected content"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openProtectedContent()
            })
        case .chatExportHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("CHAT EXPORT"), sectionId: self.section)
        case let .chatExport(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramChatExport", theme: presentationData.theme), title: patchgramLocalized("Chat Export"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateChatExport(value)
            })
        case .exportedChats:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramList", theme: presentationData.theme), title: patchgramLocalized("Exported chats"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openExportedChats()
            })
        case .chatExportFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Adds an Export button to a chat's profile, under ⋯ More.")), sectionId: self.section)
        }
    }
}

/// `focusChatExport` narrows a Premium card's highlight to the Chat Export block of Extended Essentials.
private func patchgramMessagesController(context: AccountContext, extendedEssentials: Bool = false, premiumFocus: PatchgramSettingsFocus? = nil, focusChatExport: Bool = false, deepLinkEntry: String? = nil) -> ViewController {
    let deepLinkFocus = deepLinkEntry.map { PatchgramSettingsFocus(targetEntry: $0) }
    var pushControllerImpl: ((ViewController) -> Void)?
    var presentControllerImpl: ((ViewController) -> Void)?
    var presentInGlobalOverlayImpl: ((ViewController) -> Void)?
    var findRecordingInputNode: (() -> ItemListDisclosureItemNode?)?
    var findMediaOriginNode: (() -> ItemListDisclosureItemNode?)?
    let recordingInputDiscoveryDisposable = MetaDisposable()
    let notificationsExpandedValue = Atomic<Bool>(value: false)
    let notificationsExpandedPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    // The selector is opened from a row and needs the values as they stand at that moment; the
    // entries are rebuilt from the shared data and cannot be read back from here.
    let latestMessagesSettingsValue = Atomic<PatchgramSettings>(value: PatchgramSettings.defaultSettings)
    let arguments = PatchgramMessagesArguments(
        openExtendedEssentials: {
            pushControllerImpl?(patchgramMessagesController(context: context, extendedEssentials: true))
        },
        openRecordingSettings: {
            pushControllerImpl?(patchgramAppearanceController(context: context, recordingSettings: true))
        },
        updateAlwaysOffline: { value in
            PatchgramRuntime.alwaysOffline = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedAlwaysOffline(value)
            }).start()
        },
        updateDisableReadMessages: { value in
            PatchgramRuntime.disableReadMessages = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedDisableReadMessages(value)
            }).start()
        },
        updateReadMessagesOnAction: { value in
            PatchgramRuntime.readMessagesOnAction = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedReadMessagesOnAction(value)
            }).start()
        },
        updateDisableWritingStatus: { value in
            PatchgramRuntime.disableWritingStatus = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedDisableWritingStatus(value)
            }).start()
        },
        updateLocalDrafts: { value in
            PatchgramRuntime.localDrafts = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedLocalDrafts(value)
            }).start()
        },
        updateSendMessagesWithDelay: { value in
            PatchgramRuntime.sendMessagesWithDelay = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedSendMessagesWithDelay(value)
            }).start()
        },
        updateSecondsInMessages: { value in
            PatchgramRuntime.secondsInMessages = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedSecondsInMessages(value)
            }).start()
        },
        updateSecondsPlace: { place, value in
            switch place {
            case .bubbles:
                PatchgramRuntime.secondsInBubbles = value
            case .chatList:
                PatchgramRuntime.secondsInChatList = value
            case .lastSeen:
                PatchgramRuntime.secondsInLastSeen = value
            case .other:
                PatchgramRuntime.secondsInOtherPlaces = value
            }
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                var settings = settings
                switch place {
                case .bubbles:
                    settings.secondsInBubbles = value
                case .chatList:
                    settings.secondsInChatList = value
                case .lastSeen:
                    settings.secondsInLastSeen = value
                case .other:
                    settings.secondsInOtherPlaces = value
                }
                return settings
            }).start()
        },
        updateDisableTextSpoilers: { value in
            PatchgramRuntime.disableTextSpoilers = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedDisableTextSpoilers(value)
            }).start()
        },
        updateDisableMediaSpoilers: { value in
            PatchgramRuntime.disableMediaSpoilers = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedDisableMediaSpoilers(value)
            }).start()
        },
        updateSaveDeletedMessages: { value in
            PatchgramRuntime.saveDeletedMessages = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedSaveDeletedMessages(value)
            }).start()
        },
        updateSaveDeletedFromBots: { value in
            PatchgramRuntime.saveDeletedFromBots = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                var settings = settings
                settings.saveDeletedFromBots = value
                return settings
            }).start()
        },
        updateSaveEditHistory: { value in
            PatchgramRuntime.saveEditHistory = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedSaveEditHistory(value)
            }).start()
        },
        openContextMenuSettings: {
            pushControllerImpl?(patchgramContextMenuSettingsController(context: context))
        },
        updateDoubleTapToEditMessages: { value in
            PatchgramRuntime.doubleTapToEditMessages = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedDoubleTapToEditMessages(value) }).start()
        },
        updateEditTextWhenForwarding: { value in
            PatchgramRuntime.editTextWhenForwarding = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                var settings = settings
                settings.editTextWhenForwarding = value
                return settings
            }).start()
        },
        updateSendInlineResultsWithoutVia: { value in
            PatchgramRuntime.sendInlineResultsWithoutVia = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                var settings = settings
                settings.sendInlineResultsWithoutVia = value
                return settings
            }).start()
        },
        updateRememberSendAsPeer: { value in
            PatchgramRuntime.rememberSendAsPeer = value
            if !value {
                PatchgramRuntime.defaultSendAsPeerId = nil
            }
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedRememberSendAsPeer(value) }).start()
        },
        updateShowMediaOrigin: { value in
            PatchgramRuntime.showMediaOrigin = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedShowMediaOrigin(value) }).start()
        },
        presentMediaOriginPicker: {
            let settings = latestMessagesSettingsValue.with { $0 }
            let currentId = settings.mediaOriginTargetId

            let apply: (String) -> Void = { targetId in
                PatchgramRuntime.mediaOriginTargetId = targetId
                patchgramApplyMediaOrigin(targetId: targetId)
                let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, {
                    $0.withUpdatedMediaOrigin(targetId: targetId)
                }).start()
            }

            var options: [(title: String, isSelected: Bool, action: () -> Void)] = [
                (title: patchgramLocalized("Off"), isSelected: currentId.isEmpty, action: {
                    apply("")
                })
            ]
            // Only targets the encoder can actually produce. One that needs a profile the app does
            // not carry is absent rather than offered and broken.
            for target in PatchgramMediaOrigin.targets {
                options.append((title: target.client, isSelected: currentId == target.id, action: {
                    apply(target.id)
                }))
            }
            options.append((title: patchgramLocalized("Unknown"), isSelected: currentId == PatchgramMediaOriginUnknownTargetId || currentId == "custom", action: {
                apply(PatchgramMediaOriginUnknownTargetId)
            }))

            patchgramPresentSelector(
                context: context,
                sourceNode: findMediaOriginNode?(),
                alignToLeadingEdge: true,
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: presentControllerImpl,
                options: options
            )
        },
        updateMessageDeletionEffects: { value in
            PatchgramRuntime.messageDeletionEffects = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedMessageDeletionEffects(value) }).start()
        },
        updateHidePreviewLinks: { value in
            PatchgramRuntime.hidePreviewLinks = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                var updated = settings
                updated.hidePreviewLinks = value
                return updated
            }).start()
        },
        updateDisableWidgets: { value in
            PatchgramRuntime.disableWidgets = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                var updated = settings
                updated.disableWidgets = value
                return updated
            }).start()
        },
        updateWarnMisleadingLinks: { value in
            PatchgramRuntime.warnMisleadingLinks = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                var settings = settings
                settings.warnMisleadingLinks = value
                return settings
            }).start()
        },
        updateSendMediaInHighQuality: { value in
            PatchgramRuntime.sendMediaInHighQuality = value
            // The legacy pickers read this default directly (the camera among them), so it is
            // mirrored rather than consulted only from the Swift side.
            UserDefaults.standard.set(value, forKey: "TG_photoHighQuality_v0")
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedSendMediaInHighQuality(value) }).start()
        },
        openShot: {
            pushControllerImpl?(patchgramShotSettingsController(context: context))
        },
        updateForwardedOriginalDate: { value in
            PatchgramRuntime.forwardedOriginalDate = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedForwardedOriginalDate(value) }).start()
        },
        updateShowForwardCounts: { value in
            PatchgramRuntime.showForwardCounts = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                var settings = settings
                settings.showForwardCounts = value
                return settings
            }).start()
        },
        updateExactViewCounts: { value in
            PatchgramRuntime.exactViewCounts = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                var settings = settings
                settings.exactViewCounts = value
                return settings
            }).start()
        },
        presentRecordingInputPicker: { currentInput, currentDeviceId, currentDeviceName in
            recordingInputDiscoveryDisposable.set((patchgramAvailableRecordingInputDevices(audioSession: context.sharedContext.mediaManager.audioSession)
            |> timeout(1.0, queue: .mainQueue(), alternate: .single([]))
            |> deliverOnMainQueue).startStrict(next: { devices in
                let selectionOptions = patchgramRecordingInputOptions(devices: devices, currentInput: currentInput, currentDeviceId: currentDeviceId, currentDeviceName: currentDeviceName)
                patchgramPresentSelector(
                    context: context,
                    sourceNode: findRecordingInputNode?(),
                    presentInGlobalOverlay: presentInGlobalOverlayImpl,
                    presentActionSheet: presentControllerImpl,
                    options: selectionOptions.map { option in
                        let isSelected = currentInput == option.input && (option.input != .device || currentDeviceId == option.deviceId)
                        return (title: option.title, isSelected: isSelected, action: {
                            let _ = updateMediaInputSettingsInteractively(accountManager: context.sharedContext.accountManager, {
                                $0.withUpdatedRecordingInput(option.input, deviceId: option.deviceId, deviceName: option.deviceName)
                            }).start()
                        })
                    }
                )
            }))
        },
        openExtendedCustomize: {
            pushControllerImpl?(patchgramExtendedCustomizeController(context: context))
        },
        openExtendedCache: {
            pushControllerImpl?(patchgramExtendedCacheController(context: context))
        },
        openProtectedContent: {
            pushControllerImpl?(patchgramProtectedContentController(context: context))
        },
        openDisableReadMessagesExceptions: {
            pushControllerImpl?(patchgramSuppressionExceptionsController(context: context, kind: .readMessages))
        },
        openDisableWritingStatusExceptions: {
            pushControllerImpl?(patchgramSuppressionExceptionsController(context: context, kind: .writingStatus))
        }
    )

    arguments.toggleNotificationsExpansion = {
        notificationsExpandedPromise.set(notificationsExpandedValue.modify { !$0 })
    }
    arguments.updateChatExport = { value in
        PatchgramRuntime.chatExport = value
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
            var settings = settings
            settings.chatExport = value
            return settings
        }).start()
    }
    arguments.openExportedChats = {
        pushControllerImpl?(patchgramExportedChatsController(context: context))
    }
    arguments.updateOpenVideoFilesInGallery = { value in
        PatchgramRuntime.openVideoFilesInGallery = value
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedOpenVideoFilesInGallery(value) }).start()
    }
    arguments.openReadActions = {
        pushControllerImpl?(patchgramReadActionsSettingsController(context: context))
    }
    arguments.updateAlwaysOfflineSendWarning = { value in
        PatchgramRuntime.alwaysOfflineSendWarning = value
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedAlwaysOfflineSendWarning(value) }).start()
    }
    arguments.updateOpenMessageMenuOnTap = { value in
        PatchgramRuntime.openMessageMenuOnTap = value
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedOpenMessageMenuOnTap(value) }).start()
    }
    arguments.updateHideNotifications = { value in
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
            var updated = current
            updated.hideNotificationsEnabled = value && updated.hiddenNotificationSelection != 0
            return updated
        }).start()
    }
    arguments.toggleHiddenNotification = { index in
        guard (0 ... 2).contains(index) else { return }
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
            guard index != 2 || !(current.disableAllPaidVisuals && current.disablePaidVisualsMoney) else { return current }
            return current.withUpdatedHiddenNotificationSelection(current.hiddenNotificationSelection ^ (1 << index))
        }).start()
    }

    // Search inside this section. Premium-only rows never enter `entries` for an account without
    // them, so an empty query and a matching one are equally unable to surface a paid switch.
    let search = PatchgramSettingsSectionSearch()
    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.patchgramSettings, ApplicationSpecificSharedDataKeys.mediaInputSettings]),
        PatchgramPremiumManager.shared.state,
        notificationsExpandedPromise.get(),
        search.state
    )
    |> deliverOnMainQueue
    |> map { presentationData, sharedData, premiumState, notificationsExpanded, searchState -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.patchgramSettings]?.get(PatchgramSettings.self) ?? PatchgramSettings.defaultSettings
        let _ = latestMessagesSettingsValue.swap(settings)
        let mediaInputSettings = sharedData.entries[ApplicationSpecificSharedDataKeys.mediaInputSettings]?.get(MediaInputSettings.self) ?? .defaultSettings

        var entries: [PatchgramMessagesEntry] = []
        if premiumState.active && !extendedEssentials {
            entries.append(.extendedHeader)
            entries.append(.extendedEssentials)
        }
        if premiumState.active && extendedEssentials {
            entries.append(.alwaysOffline(settings.alwaysOffline))
            // Sub-option: only shown while "Always offline" is enabled.
            if settings.alwaysOffline {
                entries.append(.alwaysOfflineSendWarning(settings.alwaysOfflineSendWarning))
            }
            entries.append(.disableReadMessages(settings.disableReadMessages))
            // Sub-options: only shown while "disable read messages" is enabled.
            if settings.disableReadMessages {
                entries.append(.readMessagesOnAction(settings.readMessagesOnAction))
                entries.append(.disableReadMessagesExceptions)
            }
            entries.append(.disableWritingStatus(settings.disableWritingStatus))
            if settings.disableWritingStatus {
                entries.append(.disableWritingStatusExceptions)
            }
            entries.append(.localDrafts(settings.localDrafts))
            entries.append(.sendMessagesWithDelay(settings.sendMessagesWithDelay))
            entries.append(.sendMessagesWithDelayFooter)
            entries.append(.saveDeletedMessages(settings.saveDeletedMessages))
            if settings.saveDeletedMessages {
                entries.append(.saveDeletedFromBots(settings.saveDeletedFromBots))
            }
            entries.append(.saveEditHistory(settings.saveEditHistory))
            entries.append(.extendedCustomize)
            entries.append(.extendedCache)
            entries.append(.extendedFooter)
        }
        if !extendedEssentials {
            entries.append(.recordingHeader)
            entries.append(.recordingSettings)
            entries.append(.contextMenuHeader)
            entries.append(.readActions)
            entries.append(.contextMenu)
            entries.append(.openMessageMenuOnTap(settings.openMessageMenuOnTap))
            entries.append(.openMessageMenuOnTapFooter)
            entries.append(.mediaHeader)
            entries.append(.showMediaOrigin(settings.showMediaOrigin))
            entries.append(.mediaOrigin(patchgramMediaOriginLabel(settings: settings)))
            entries.append(.sendMediaInHighQuality(settings.sendMediaInHighQuality))
            entries.append(.shot(settings.shot))
            entries.append(.openVideoFilesInGallery(settings.openVideoFilesInGallery))
            entries.append(.openVideoFilesInGalleryFooter)
            entries.append(.messageDeletionEffects(settings.messageDeletionEffects))
            entries.append(.forwardedOriginalDate(settings.forwardedOriginalDate))
            entries.append(.showForwardCounts(settings.showForwardCounts))
            entries.append(.exactViewCounts(settings.exactViewCounts))
            entries.append(.secondsInMessages(settings.secondsInMessages))
            if settings.secondsInMessages {
                entries.append(.secondsInBubbles(settings.secondsInBubbles))
                entries.append(.secondsInChatList(settings.secondsInChatList))
                entries.append(.secondsInLastSeen(settings.secondsInLastSeen))
                entries.append(.secondsInOtherPlaces(settings.secondsInOtherPlaces))
                entries.append(.secondsInMessagesFooter)
            }
            entries.append(.disableTextSpoilers(settings.disableTextSpoilers))
            entries.append(.disableMediaSpoilers(settings.disableMediaSpoilers))
            entries.append(.disableSpoilersFooter)
            entries.append(.otherHeader)
            entries.append(.doubleTapToEditMessages(settings.doubleTapToEditMessages))
            entries.append(.editTextWhenForwarding(settings.editTextWhenForwarding))
            entries.append(.sendInlineResultsWithoutVia(settings.sendInlineResultsWithoutVia))
            entries.append(.sendInlineResultsWithoutViaFooter)
            entries.append(.rememberSendAsPeer(settings.rememberSendAsPeer))
            entries.append(.hidePreviewLinks(settings.hidePreviewLinks))
            entries.append(.disableWidgets(settings.disableWidgets))
            entries.append(.hideNotifications(settings.hideNotificationsEnabled, settings.hiddenNotificationSelection, notificationsExpanded || !searchState.query.isEmpty, !(settings.disableAllPaidVisuals && settings.disablePaidVisualsMoney)))
            entries.append(.warnMisleadingLinks(settings.warnMisleadingLinks))
            entries.append(.warnMisleadingLinksFooter)
        }
        if premiumState.active && extendedEssentials {
            entries.append(.protectedContent)
            entries.append(.chatExportHeader)
            entries.append(.chatExport(settings.chatExport))
            entries.append(.exportedChats)
            entries.append(.chatExportFooter)
        }

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized(extendedEssentials ? "Extended Essentials" : "Messages")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let displayedEntries = search.filterEntries(patchgramLocalizedEntries(entries, language: settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode)), query: searchState.query, presentationData: ItemListPresentationData(presentationData), arguments: arguments)
        premiumFocus?.update(entries: displayedEntries) { entry in
            if focusChatExport && entry.entry.section != PatchgramMessagesSection.chatExport.rawValue {
                return false
            }
            return extendedEssentials && patchgramSearchableTitle(of: entry.item(presentationData: ItemListPresentationData(presentationData), arguments: arguments)) != nil
        }
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: patchgramPrepareDeepLinkEntries(displayedEntries, focus: deepLinkFocus), style: .blocks, searchItem: search.searchItem(presentationData: ItemListPresentationData(presentationData), state: searchState), footerItem: search.footerItem(presentationData: ItemListPresentationData(presentationData), state: searchState), initialScrollToItem: deepLinkFocus?.initialScrollToItem() ?? premiumFocus?.initialScrollToItem() ?? search.initialScrollToItem(), animateChanges: searchState.query.isEmpty && !searchState.isSearching && !UIAccessibility.isReduceMotionEnabled)

        return (controllerState, (listState, arguments))
    }
    // The microphone picker's lookup is started with startStrict, which traps on dealloc unless the
    // disposable it hands back is disposed — and completing the signal is not disposing it. Nothing
    // else releases this one, so opening the picker and then leaving the screen was a guaranteed
    // crash. Tied to the state signal, which the controller disposes when it goes away.
    |> afterDisposed {
        recordingInputDiscoveryDisposable.dispose()
    }

    let controller = ItemListController(context: context, state: signal)
    deepLinkFocus?.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    search.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    premiumFocus?.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    pushControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    presentInGlobalOverlayImpl = { [weak controller] c in
        controller?.presentInGlobalOverlay(c, with: nil)
    }
    findRecordingInputNode = { [weak controller] in
        return controller?.itemNode(forTag: PatchgramMessagesEntryTag.recordingInput) as? ItemListDisclosureItemNode
    }
    findMediaOriginNode = { [weak controller] in
        return controller?.itemNode(forTag: PatchgramMessagesEntryTag.mediaOrigin) as? ItemListDisclosureItemNode
    }
    return controller
}

// MARK: - Protected content

private final class PatchgramProtectedContentArguments {
    let updateDisableTTL: (Bool) -> Void
    let updateEnableCopyProtectedContent: (Bool) -> Void

    init(updateDisableTTL: @escaping (Bool) -> Void, updateEnableCopyProtectedContent: @escaping (Bool) -> Void) {
        self.updateDisableTTL = updateDisableTTL
        self.updateEnableCopyProtectedContent = updateEnableCopyProtectedContent
    }
}

private enum PatchgramProtectedContentSection: Int32 {
    case ttl
    case copy
}

private enum PatchgramProtectedContentEntry: ItemListNodeEntry {
    case disableTTL(Bool)
    case disableTTLFooter
    case enableCopy(Bool)
    case enableCopyFooter

    var section: ItemListSectionId {
        switch self {
        case .disableTTL, .disableTTLFooter:
            return PatchgramProtectedContentSection.ttl.rawValue
        case .enableCopy, .enableCopyFooter:
            return PatchgramProtectedContentSection.copy.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .disableTTL:
            return 0
        case .disableTTLFooter:
            return 1
        case .enableCopy:
            return 2
        case .enableCopyFooter:
            return 3
        }
    }

    static func <(lhs: PatchgramProtectedContentEntry, rhs: PatchgramProtectedContentEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramProtectedContentArguments
        switch self {
        case let .disableTTL(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramTTL", theme: presentationData.theme), title: patchgramLocalized("Disable TTL"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateDisableTTL(value)
            })
        case .disableTTLFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Self-destruct and view-once messages stop disappearing, and the sender is never told they were viewed.")), sectionId: self.section)
        case let .enableCopy(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramClipboard", theme: presentationData.theme), title: patchgramLocalized("Copy/Save protected content"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateEnableCopyProtectedContent(value)
            })
        case .enableCopyFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Re-enable Copy / Save / Forward for copy-protected content and paid media. Forwarding protected or paid media re-sends it as your own upload.")), sectionId: self.section)
        }
    }
}

private func patchgramProtectedContentController(context: AccountContext) -> ViewController {
    let arguments = PatchgramProtectedContentArguments(
        updateDisableTTL: { value in
            PatchgramRuntime.disableTTL = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedDisableTTL(value)
            }).start()
        },
        updateEnableCopyProtectedContent: { value in
            PatchgramRuntime.enableCopyProtectedContent = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedEnableCopyProtectedContent(value)
            }).start()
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

        var entries: [PatchgramProtectedContentEntry] = []
        if premiumState.active {
            entries.append(.disableTTL(settings.disableTTL))
            entries.append(.disableTTLFooter)
            entries.append(.enableCopy(settings.enableCopyProtectedContent))
            entries.append(.enableCopyFooter)
        }

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Protected content")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: patchgramLocalizedEntries(entries, language: settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode)), style: .blocks, animateChanges: false)

        return (controllerState, (listState, arguments))
    }

    return ItemListController(context: context, state: signal)
}

private func patchgramAuthorizeGiftTwoStepSettings(
    context: AccountContext,
    controller: ViewController,
    setupTwoStepVerification: @escaping (TwoStepVerificationConfiguration) -> Void,
    completion: @escaping (Bool) -> Void
) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings

    if LocalAuth.isDeviceOwnerAuthenticationAvailable {
        let _ = (LocalAuth.deviceOwnerAuth(reason: patchgramLocalized("Authenticate to change gift protection settings."))
        |> deliverOnMainQueue).start(next: { authenticated in
            completion(authenticated)
        })
        return
    }

    let _ = (context.engine.auth.twoStepVerificationConfiguration()
    |> take(1)
    |> deliverOnMainQueue).start(next: { configuration in
        guard case .set = configuration else {
            let alertController = textAlertController(
                context: context,
                title: patchgramLocalized("Two-Step Verification Required"),
                text: patchgramLocalized("Set up 2FA before enabling or editing gift protection."),
                actions: [
                    TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {
                        completion(false)
                    }),
                    TextAlertAction(type: .defaultAction, title: patchgramLocalized("Setup 2FA"), action: {
                        completion(false)
                        setupTwoStepVerification(configuration)
                    })
                ],
                dismissOnOutsideTap: false
            )
            controller.present(alertController, in: .window(.root))
            return
        }

        let inputState = AlertInputFieldComponent.ExternalState()
        let doneIsEnabled = inputState.valueSignal
        |> map { !$0.isEmpty }
        let doneInProgress = ValuePromise<Bool>(false)

        var applyImpl: (() -> Void)?
        var dismissImpl: (() -> Void)?
        var isChecking = false
        let content: [AnyComponentWithIdentity<AlertComponentEnvironment>] = [
            AnyComponentWithIdentity(
                id: "title",
                component: AnyComponent(AlertTitleComponent(title: patchgramLocalized("Unlock Gift 2FA Settings")))
            ),
            AnyComponentWithIdentity(
                id: "text",
                component: AnyComponent(AlertTextComponent(content: .plain(patchgramLocalized("Enter this account's Two-Step Verification password."))))
            ),
            AnyComponentWithIdentity(
                id: "input",
                component: AnyComponent(AlertInputFieldComponent(
                    context: context,
                    placeholder: strings.Channel_OwnershipTransfer_PasswordPlaceholder,
                    isSecureTextEntry: true,
                    isInitiallyFocused: true,
                    externalState: inputState,
                    returnKeyAction: {
                        applyImpl?()
                    }
                ))
            )
        ]

        let alertController = AlertScreen(
            configuration: AlertScreen.Configuration(dismissOnOutsideTap: false, allowInputInset: true),
            content: content,
            actions: [
                .init(title: strings.Common_Cancel, action: {
                    completion(false)
                }),
                .init(
                    title: patchgramLocalized("Unlock"),
                    type: .default,
                    action: {
                        applyImpl?()
                    },
                    autoDismiss: false,
                    isEnabled: doneIsEnabled,
                    progress: doneInProgress.get()
                )
            ],
            updatedPresentationData: (presentationData, context.sharedContext.presentationData)
        )

        applyImpl = {
            guard !inputState.value.isEmpty, !isChecking else {
                return
            }
            isChecking = true
            doneInProgress.set(true)
            let _ = (context.engine.auth.requestTwoStepVerifiationSettings(password: inputState.value)
            |> deliverOnMainQueue).start(next: { _ in
                dismissImpl?()
                completion(true)
            }, error: { error in
                isChecking = false
                doneInProgress.set(false)
                switch error {
                case .invalidPassword:
                    inputState.animateError()
                case .limitExceeded:
                    dismissImpl?()
                    completion(false)
                    controller.present(textAlertController(
                        context: context,
                        title: nil,
                        text: strings.TwoStepAuth_FloodError,
                        actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})]
                    ), in: .window(.root))
                case .generic:
                    dismissImpl?()
                    completion(false)
                    controller.present(textAlertController(
                        context: context,
                        title: nil,
                        text: strings.Login_UnknownError,
                        actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})]
                    ), in: .window(.root))
                }
            })
        }
        dismissImpl = { [weak alertController] in
            alertController?.dismiss(completion: nil)
        }
        controller.present(alertController, in: .window(.root))
    })
}

// MARK: - Gifts

private final class PatchgramGiftsArguments {
    let updateMultiGiftSending: (Bool) -> Void
    let updateChooseGiftRecipients: (Bool) -> Void
    let updateDisableCustomGifts: (Bool) -> Void
    let updateShowGiftIds: (Bool) -> Void
    let updateGiftEmbed: (Bool) -> Void
    let updateSearchInGifts: (Bool) -> Void
    let updateGiftCart: (Bool) -> Void
    let updateGiftManager: (Bool) -> Void
    let updateSkipGiftUpgradeRolling: (Bool) -> Void
    let updateConfirmGiftActionsWithTwoStep: (Bool) -> Void
    let updateGiftTwoStepScope: (PatchgramGiftTwoStepScope, Bool) -> Void
    let updateGiftGridMode: (Bool) -> Void
    let openGiftTwoStepMethod: () -> Void
    let openGiftPasscodeSetup: () -> Void
    let resetGiftPasscode: () -> Void

    init(updateMultiGiftSending: @escaping (Bool) -> Void, updateGiftGridMode: @escaping (Bool) -> Void, updateChooseGiftRecipients: @escaping (Bool) -> Void, updateDisableCustomGifts: @escaping (Bool) -> Void, updateShowGiftIds: @escaping (Bool) -> Void, updateGiftEmbed: @escaping (Bool) -> Void, updateSearchInGifts: @escaping (Bool) -> Void, updateGiftCart: @escaping (Bool) -> Void, updateGiftManager: @escaping (Bool) -> Void, updateSkipGiftUpgradeRolling: @escaping (Bool) -> Void, updateConfirmGiftActionsWithTwoStep: @escaping (Bool) -> Void, updateGiftTwoStepScope: @escaping (PatchgramGiftTwoStepScope, Bool) -> Void, openGiftTwoStepMethod: @escaping () -> Void, openGiftPasscodeSetup: @escaping () -> Void, resetGiftPasscode: @escaping () -> Void) {
        self.updateMultiGiftSending = updateMultiGiftSending
        self.updateGiftGridMode = updateGiftGridMode
        self.updateChooseGiftRecipients = updateChooseGiftRecipients
        self.updateDisableCustomGifts = updateDisableCustomGifts
        self.updateShowGiftIds = updateShowGiftIds
        self.updateGiftEmbed = updateGiftEmbed
        self.updateSearchInGifts = updateSearchInGifts
        self.updateGiftCart = updateGiftCart
        self.updateGiftManager = updateGiftManager
        self.updateSkipGiftUpgradeRolling = updateSkipGiftUpgradeRolling
        self.updateConfirmGiftActionsWithTwoStep = updateConfirmGiftActionsWithTwoStep
        self.updateGiftTwoStepScope = updateGiftTwoStepScope
        self.openGiftTwoStepMethod = openGiftTwoStepMethod
        self.openGiftPasscodeSetup = openGiftPasscodeSetup
        self.resetGiftPasscode = resetGiftPasscode
    }
}

private enum PatchgramGiftsEntryTag: ItemListItemTag, Equatable {
    case confirmMethod

    func isEqual(to other: ItemListItemTag) -> Bool {
        return (other as? PatchgramGiftsEntryTag) == self
    }
}

private enum PatchgramGiftsSection: Int32 {
    case sending
    case hidden
    case security
}

private enum PatchgramGiftsEntry: ItemListNodeEntry {
    case multiGiftSending(Bool)
    case multiGiftSendingFooter
    case chooseGiftRecipients(Bool)
    case disableCustomGifts(Bool)
    case showGiftIds(Bool)
    case giftEmbed(Bool)
    case searchInGifts(Bool)
    case giftCart(Bool)
    case giftManager(Bool)
    case skipGiftUpgradeRolling(Bool)
    case confirmGiftActionsWithTwoStep(Bool, Int32)
    case confirmGiftPurchases(Bool, Int32)
    case confirmGiftSending(Bool, Int32)
    case confirmGiftTransfers(Bool, Int32)
    case confirmGiftSalesAndOffers(Bool, Int32)
    case confirmGiftUpgradesAndConversions(Bool, Int32)
    case confirmGiftAuctionsAndCrafting(Bool, Int32)
    case confirmGiftProfileChanges(Bool, Int32)
    case confirmGiftMethod(PatchgramGiftGuardMethod, Int32)
    case confirmGiftPasscode(Bool, Int32)
    case confirmGiftPasscodeReset(Int32)
    case confirmGiftMethodUnavailable(PatchgramGiftGuardMethod, Int32)
    case giftGridMode(Bool)
    case confirmGiftGridSending(Bool, Int32)
    case confirmGiftActionsWithTwoStepFooter

    var section: ItemListSectionId {
        switch self {
        case .multiGiftSending, .giftGridMode, .multiGiftSendingFooter, .chooseGiftRecipients, .searchInGifts, .giftCart, .giftManager, .skipGiftUpgradeRolling:
            return PatchgramGiftsSection.sending.rawValue
        case .disableCustomGifts, .showGiftIds, .giftEmbed:
            return PatchgramGiftsSection.hidden.rawValue
        case .confirmGiftActionsWithTwoStep, .confirmGiftGridSending, .confirmGiftPurchases, .confirmGiftSending, .confirmGiftTransfers, .confirmGiftSalesAndOffers, .confirmGiftUpgradesAndConversions, .confirmGiftAuctionsAndCrafting, .confirmGiftProfileChanges, .confirmGiftMethod, .confirmGiftPasscode, .confirmGiftPasscodeReset, .confirmGiftMethodUnavailable, .confirmGiftActionsWithTwoStepFooter:
            return PatchgramGiftsSection.security.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .multiGiftSending:
            return 0
        case .giftGridMode:
            return 1
        case .multiGiftSendingFooter:
            return 2
        case .chooseGiftRecipients:
            return 3
        case .searchInGifts:
            return 4
        case .disableCustomGifts:
            return 26
        case .showGiftIds:
            return 10
        case .giftEmbed:
            return 11
        case .giftCart:
            return 5
        case .giftManager:
            return 6
        case .skipGiftUpgradeRolling:
            return 7
        case .confirmGiftActionsWithTwoStep:
            return 12
        case .confirmGiftPurchases:
            return 13
        case .confirmGiftSending:
            return 14
        case .confirmGiftGridSending:
            return 15
        case .confirmGiftTransfers:
            return 16
        case .confirmGiftSalesAndOffers:
            return 17
        case .confirmGiftUpgradesAndConversions:
            return 18
        case .confirmGiftAuctionsAndCrafting:
            return 19
        case .confirmGiftProfileChanges:
            return 20
        case .confirmGiftMethod:
            return 21
        case .confirmGiftPasscode:
            return 22
        case .confirmGiftPasscodeReset:
            return 23
        case .confirmGiftMethodUnavailable:
            return 24
        case .confirmGiftActionsWithTwoStepFooter:
            return 25
        }
    }

    private var sortIndex: Int32 {
        switch self {
        case .multiGiftSendingFooter:
            return 1
        case .giftGridMode:
            return 2
        case .disableCustomGifts:
            return 12
        default:
            return self.section == PatchgramGiftsSection.security.rawValue ? self.stableId + 1 : self.stableId
        }
    }

    static func <(lhs: PatchgramGiftsEntry, rhs: PatchgramGiftsEntry) -> Bool {
        return lhs.sortIndex < rhs.sortIndex
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramGiftsArguments
        switch self {
        case let .multiGiftSending(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMultiply", theme: presentationData.theme, contentScale: 0.72), title: patchgramLocalized("Multiple gift sending"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateMultiGiftSending(value)
            })
        case .multiGiftSendingFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Show an Nx multiplier on the gift-send screen. Sending a regular gift with an Nx multiplier sends it N times.")), sectionId: self.section)
        case let .chooseGiftRecipients(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramMenuIcon("PatchgramMenuManageAccounts", theme: presentationData.theme), title: patchgramLocalized("Choose users"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateChooseGiftRecipients(value)
            })
        case let .disableCustomGifts(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramGifts", theme: presentationData.theme), title: patchgramLocalized("Disable Custom Gifts"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateDisableCustomGifts)
        case let .showGiftIds(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramGifts", theme: presentationData.theme), title: patchgramLocalized("Show ID Gifts"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateShowGiftIds(value)
            })
        case let .giftEmbed(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramEmbed", theme: presentationData.theme), title: patchgramLocalized("Embed"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateGiftEmbed(value)
            })
        case let .searchInGifts(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramSearch", theme: presentationData.theme, contentScale: 0.72), title: patchgramLocalized("Search gifts in send/profile"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateSearchInGifts(value)
            })
        case let .giftCart(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramGifts", theme: presentationData.theme), title: patchgramLocalized("Gift cart"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateGiftCart(value)
            })
        case let .giftManager(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramManagerGifts", theme: presentationData.theme), title: patchgramLocalized("Gift Manager"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateGiftManager(value)
            })
        case let .skipGiftUpgradeRolling(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramClock", theme: presentationData.theme), title: patchgramLocalized("Skip upgrade rolling"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateSkipGiftUpgradeRolling(value)
            })
        case let .confirmGiftActionsWithTwoStep(value, _):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramShield", theme: presentationData.theme), title: patchgramLocalized("Require 2FA for gift actions"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateConfirmGiftActionsWithTwoStep(value)
            })
        case let .giftGridMode(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramHiddenGift", theme: presentationData.theme), title: patchgramLocalized("Grid sending"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateGiftGridMode(value)
            })
        case let .confirmGiftGridSending(value, _):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Sending a grid"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { arguments.updateGiftTwoStepScope(.gridSending, $0) })
        case let .confirmGiftPurchases(value, _):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Purchases"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { arguments.updateGiftTwoStepScope(.purchases, $0) })
        case let .confirmGiftSending(value, _):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Sending gifts"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { arguments.updateGiftTwoStepScope(.sending, $0) })
        case let .confirmGiftTransfers(value, _):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Transfers"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { arguments.updateGiftTwoStepScope(.transfers, $0) })
        case let .confirmGiftSalesAndOffers(value, _):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Sales and offers"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { arguments.updateGiftTwoStepScope(.salesAndOffers, $0) })
        case let .confirmGiftUpgradesAndConversions(value, _):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Upgrades and conversions"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { arguments.updateGiftTwoStepScope(.upgradesAndConversions, $0) })
        case let .confirmGiftAuctionsAndCrafting(value, _):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Auctions and crafting"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { arguments.updateGiftTwoStepScope(.auctionsAndCrafting, $0) })
        case let .confirmGiftProfileChanges(value, _):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Profile changes"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { arguments.updateGiftTwoStepScope(.profileChanges, $0) })
        case let .confirmGiftMethod(method, _):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Confirm with"), label: patchgramGiftGuardMethodTitle(method), sectionId: self.section, style: .blocks, action: {
                arguments.openGiftTwoStepMethod()
            }, tag: PatchgramGiftsEntryTag.confirmMethod)
        case let .confirmGiftPasscode(isSet, _):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized(isSet ? "Change Local Password" : "Set Local Password"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.openGiftPasscodeSetup()
            })
        case .confirmGiftPasscodeReset:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Reset Local Password"), kind: .destructive, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.resetGiftPasscode()
            })
        case let .confirmGiftMethodUnavailable(method, _):
            // Saying nothing would leave somebody believing they are protected while the guard is
            // standing down. See `patchgramGiftGuardMethodIsAvailable`.
            let text: String
            switch method {
            case .passcode:
                text = patchgramLocalized("Gift confirmation is off until you set the local password.")
            default:
                text = patchgramLocalizedFormat("Gift confirmation is off: this device cannot use %@. Choose another method, or set it up in system settings.", patchgramGiftGuardBiometricName())
            }
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case .confirmGiftActionsWithTwoStepFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Choose which gift actions require device authentication.")), sectionId: self.section)
        }
    }
}

private func patchgramGiftsController(context: AccountContext, deepLinkEntry: String? = nil) -> ViewController {
    let deepLinkFocus = deepLinkEntry.map { PatchgramSettingsFocus(targetEntry: $0) }
    let isTwoStepSettingsAuthorized = Atomic<Bool>(value: false)
    let authorizationRevisionValue = Atomic<Int32>(value: 0)
    let authorizationRevisionPromise = ValuePromise<Int32>(0, ignoreRepeated: true)
    let refreshAuthorizationRows: () -> Void = {
        authorizationRevisionPromise.set(authorizationRevisionValue.modify { $0 + 1 })
    }
    weak var controllerImpl: ViewController?
    var isAuthorizationInProgress = false
    var presentControllerImpl: ((ViewController) -> Void)?
    var presentInGlobalOverlayImpl: ((ViewController) -> Void)?
    var findGiftConfirmMethodNode: (() -> ItemListDisclosureItemNode?)?

    let authorizeTwoStepSettings: (@escaping () -> Void) -> Void = { action in
        if isTwoStepSettingsAuthorized.with({ $0 }) {
            action()
            return
        }
        guard !isAuthorizationInProgress else {
            refreshAuthorizationRows()
            return
        }
        guard let controller = controllerImpl else {
            refreshAuthorizationRows()
            return
        }
        isAuthorizationInProgress = true
        patchgramAuthorizeGiftTwoStepSettings(
            context: context,
            controller: controller,
            setupTwoStepVerification: { configuration in
                let accessConfiguration = TwoStepVerificationAccessConfiguration(configuration: configuration, password: nil)
                let data: Signal<TwoStepVerificationUnlockSettingsControllerData, NoError> = .single(.access(configuration: accessConfiguration))
                var openSetupPasswordImmediately = false
                if case let .notSet(pendingEmail) = configuration {
                    openSetupPasswordImmediately = pendingEmail == nil
                }
                let privacyController = privacyAndSecurityController(context: context)
                let twoStepController = twoStepVerificationUnlockSettingsController(
                    context: context,
                    mode: .access(intro: false, data: data),
                    openSetupPasswordImmediately: openSetupPasswordImmediately
                )
                if let navigationController = controller.navigationController as? NavigationController {
                    var controllers = navigationController.viewControllers
                    controllers.append(privacyController)
                    controllers.append(twoStepController)
                    navigationController.setViewControllers(controllers, animated: true)
                } else {
                    controller.push(twoStepController)
                }
            },
            completion: { authorized in
                isAuthorizationInProgress = false
                if authorized {
                    let _ = isTwoStepSettingsAuthorized.modify { _ in true }
                    action()
                } else {
                    refreshAuthorizationRows()
                }
            }
        )
    }

    let arguments = PatchgramGiftsArguments(
        updateMultiGiftSending: { value in
            PatchgramRuntime.multiGiftSending = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedMultiGiftSending(value)
            }).start()
        },
        updateGiftGridMode: { value in
            PatchgramRuntime.giftGridMode = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedGiftGridMode(value)
            }).start()
        },
        updateChooseGiftRecipients: { value in
            PatchgramRuntime.chooseGiftRecipients = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedChooseGiftRecipients(value)
            }).start()
        },
        updateDisableCustomGifts: { value in
            PatchgramRuntime.disableCustomGifts = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedDisableCustomGifts(value) }).start()
        },
        updateShowGiftIds: { value in
            PatchgramRuntime.showGiftIds = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedShowGiftIds(value)
            }).start()
        },
        updateGiftEmbed: { value in
            PatchgramRuntime.giftEmbed = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedGiftEmbed(value)
            }).start()
        },
        updateSearchInGifts: { value in
            PatchgramRuntime.searchInGifts = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedSearchInGifts(value)
            }).start()
        },
        updateGiftCart: { value in
            PatchgramRuntime.giftCart = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedGiftCart(value)
            }).start()
        },
        updateGiftManager: { value in
            PatchgramRuntime.giftManager = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedGiftManager(value)
            }).start()
        },
        updateSkipGiftUpgradeRolling: { value in
            PatchgramRuntime.skipGiftUpgradeRolling = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedSkipGiftUpgradeRolling(value)
            }).start()
        },
        updateConfirmGiftActionsWithTwoStep: { value in
            authorizeTwoStepSettings {
                PatchgramRuntime.confirmGiftActionsWithTwoStep = value
                let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                    return settings.withUpdatedConfirmGiftActionsWithTwoStep(value)
                }).start()
            }
        },
        updateGiftTwoStepScope: { scope, value in
            authorizeTwoStepSettings {
                var runtimeScopes = PatchgramRuntime.giftTwoStepScopes
                if value {
                    runtimeScopes.insert(scope)
                } else {
                    runtimeScopes.remove(scope)
                }
                PatchgramRuntime.giftTwoStepScopes = runtimeScopes
                let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                    var scopes = settings.giftTwoStepScopes
                    if value {
                        scopes.insert(scope)
                    } else {
                        scopes.remove(scope)
                    }
                    return settings.withUpdatedGiftTwoStepScopes(scopes)
                }).start()
            }
        },
        openGiftTwoStepMethod: {
            authorizeTwoStepSettings {
                guard let controller = controllerImpl else {
                    return
                }
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                let apply: (PatchgramGiftGuardMethod) -> Void = { method in
                    PatchgramRuntime.giftTwoStepMethod = method
                    let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                        return settings.withUpdatedGiftTwoStepMethod(method)
                    }).start()
                }
                let currentMethod = PatchgramRuntime.giftTwoStepMethod

                patchgramPresentSelector(
                    context: context,
                    sourceNode: findGiftConfirmMethodNode?(),
                    presentInGlobalOverlay: presentInGlobalOverlayImpl,
                    presentActionSheet: presentControllerImpl,
                    options: [PatchgramGiftGuardMethod.twoStep, .biometrics, .passcode].map { method in
                        return (title: patchgramGiftGuardMethodTitle(method), isSelected: method == currentMethod, action: { [weak controller] in
                            switch method {
                            case .biometrics:
                                // Refuse a method the device cannot satisfy here, rather than letting
                                // the user discover it at the moment they confirm a transfer.
                                guard LocalAuth.isDeviceOwnerAuthenticationAvailable else {
                                    controller?.present(textAlertController(
                                        context: context,
                                        title: nil,
                                        text: patchgramLocalized("This device has no biometric authentication set up."),
                                        actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]
                                    ), in: .window(.root))
                                    return
                                }
                                apply(method)
                            case .passcode:
                                // The method only means anything once a passcode exists, so set one
                                // up first and adopt the method only if that succeeds.
                                if PatchgramGiftGuardPasscode.isSet {
                                    apply(method)
                                } else {
                                    guard let controller else {
                                        return
                                    }
                                    patchgramSetupGiftGuardPasscode(context: context, controller: controller, completion: {
                                        apply(method)
                                        refreshAuthorizationRows()
                                    })
                                }
                            case .twoStep:
                                apply(method)
                            }
                        })
                    }
                )
            }
        },
        openGiftPasscodeSetup: {
            authorizeTwoStepSettings {
                guard let controller = controllerImpl else {
                    return
                }
                // Changing an existing passcode requires proving the current one first, so a
                // momentarily unattended phone cannot be used to silently swap it.
                if PatchgramGiftGuardPasscode.isSet {
                    patchgramPresentGiftGuardPasscodePrompt(
                        context: context,
                        controller: controller,
                        title: patchgramLocalized("Current Local Password"),
                        text: patchgramLocalized("Enter your current local password."),
                        validate: { value in
                            return PatchgramGiftGuardPasscode.verify(value)
                        },
                        completion: { [weak controller] in
                            guard let controller else {
                                return
                            }
                            patchgramSetupGiftGuardPasscode(context: context, controller: controller, completion: {
                                refreshAuthorizationRows()
                            })
                        }
                    )
                } else {
                    patchgramSetupGiftGuardPasscode(context: context, controller: controller, completion: {
                        refreshAuthorizationRows()
                    })
                }
            }
        },
        resetGiftPasscode: {
            authorizeTwoStepSettings {
                guard let controller = controllerImpl else {
                    return
                }
                // The escape hatch for a forgotten passcode: prove the account's Two-Step password
                // instead. That is the one credential this feature cannot lose track of, and it is
                // verified by Telegram rather than by anything stored on the device.
                patchgramConfirmWithAccountTwoStep(
                    context: context,
                    controller: controller,
                    title: patchgramLocalized("Reset Local Password"),
                    text: patchgramLocalized("Enter your Two-Step Verification password to remove the local password."),
                    completion: {
                        PatchgramGiftGuardPasscode.remove()
                        // Nothing can satisfy the passcode method any more, so fall back to the
                        // account password rather than leaving the feature unusable.
                        PatchgramRuntime.giftTwoStepMethod = .twoStep
                        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                            return settings.withUpdatedGiftTwoStepMethod(.twoStep)
                        }).start()
                        refreshAuthorizationRows()
                    }
                )
            }
        }
    )

    // Search inside this section. Premium-only rows never enter `entries` for an account without
    // them, so an empty query and a matching one are equally unable to surface a paid switch.
    let search = PatchgramSettingsSectionSearch()
    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager),
        authorizationRevisionPromise.get(),
        search.state
    )
    |> deliverOnMainQueue
    |> map { presentationData, sharedData, authorizationRevision, searchState -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData

        var entries: [PatchgramGiftsEntry] = []
        entries.append(.multiGiftSending(settings.multiGiftSending))
        entries.append(.multiGiftSendingFooter)
        entries.append(.giftGridMode(settings.giftGridMode))
        entries.append(.chooseGiftRecipients(settings.chooseGiftRecipients))
        entries.append(.searchInGifts(settings.searchInGifts))
        entries.append(.giftCart(settings.giftCart))
        entries.append(.giftManager(settings.giftManager))
        entries.append(.skipGiftUpgradeRolling(settings.skipGiftUpgradeRolling))
        entries.append(.showGiftIds(settings.showGiftIds))
        entries.append(.giftEmbed(settings.giftEmbed))
        entries.append(.disableCustomGifts(settings.disableCustomGifts))
        entries.append(.confirmGiftActionsWithTwoStep(settings.confirmGiftActionsWithTwoStep, authorizationRevision))
        if settings.confirmGiftActionsWithTwoStep {
            let scopes = settings.giftTwoStepScopes
            entries.append(.confirmGiftPurchases(scopes.contains(.purchases), authorizationRevision))
            entries.append(.confirmGiftSending(scopes.contains(.sending), authorizationRevision))
            entries.append(.confirmGiftGridSending(scopes.contains(.gridSending), authorizationRevision))
            entries.append(.confirmGiftTransfers(scopes.contains(.transfers), authorizationRevision))
            entries.append(.confirmGiftSalesAndOffers(scopes.contains(.salesAndOffers), authorizationRevision))
            entries.append(.confirmGiftUpgradesAndConversions(scopes.contains(.upgradesAndConversions), authorizationRevision))
            entries.append(.confirmGiftAuctionsAndCrafting(scopes.contains(.auctionsAndCrafting), authorizationRevision))
            entries.append(.confirmGiftProfileChanges(scopes.contains(.profileChanges), authorizationRevision))
            entries.append(.confirmGiftMethod(settings.giftTwoStepMethod, authorizationRevision))
            if settings.giftTwoStepMethod == .passcode {
                entries.append(.confirmGiftPasscode(PatchgramGiftGuardPasscode.isSet, authorizationRevision))
                if PatchgramGiftGuardPasscode.isSet {
                    entries.append(.confirmGiftPasscodeReset(authorizationRevision))
                }
            }
            if !patchgramGiftGuardMethodIsAvailable(settings.giftTwoStepMethod) {
                entries.append(.confirmGiftMethodUnavailable(settings.giftTwoStepMethod, authorizationRevision))
            }
        }
        entries.append(.confirmGiftActionsWithTwoStepFooter)

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Gifts")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: patchgramPrepareDeepLinkEntries(search.filterEntries(patchgramLocalizedEntries(entries, language: settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode)), query: searchState.query, presentationData: ItemListPresentationData(presentationData), arguments: arguments), focus: deepLinkFocus), style: .blocks, searchItem: search.searchItem(presentationData: ItemListPresentationData(presentationData), state: searchState), footerItem: search.footerItem(presentationData: ItemListPresentationData(presentationData), state: searchState), initialScrollToItem: deepLinkFocus?.initialScrollToItem() ?? search.initialScrollToItem(), animateChanges: searchState.query.isEmpty && !searchState.isSearching)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    deepLinkFocus?.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    search.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    controllerImpl = controller
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    presentInGlobalOverlayImpl = { [weak controller] c in
        controller?.presentInGlobalOverlay(c, with: nil)
    }
    findGiftConfirmMethodNode = { [weak controller] in
        return controller?.itemNode(forTag: PatchgramGiftsEntryTag.confirmMethod) as? ItemListDisclosureItemNode
    }
    return controller
}

// MARK: - Appearance

private struct PatchgramTabsPreviewState: Equatable {
    let showContactsTab: Bool
    let showCallsTab: Bool
    let showNewsTab: Bool
    let showTabNames: Bool
    let wideTabBar: Bool
    let tabBarBadgeChats: Bool
    let tabBarBadgeSettings: Bool
    let tabIcons: PatchgramTabIcons
}

private final class PatchgramTabsPreviewItem: ListViewItem, ItemListItem {
    let context: AccountContext
    let presentationData: ItemListPresentationData
    let state: PatchgramTabsPreviewState
    let sectionId: ItemListSectionId
    let tag: ItemListItemTag? = nil

    init(context: AccountContext, presentationData: ItemListPresentationData, state: PatchgramTabsPreviewState, sectionId: ItemListSectionId) {
        self.context = context
        self.presentationData = presentationData
        self.state = state
        self.sectionId = sectionId
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = PatchgramTabsPreviewItemNode()
            let (layout, apply) = node.asyncLayout()(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
            node.contentSize = layout.contentSize
            node.insets = layout.insets
            Queue.mainQueue().async {
                completion(node, { return (nil, { _ in apply() }) })
            }
        }
    }

    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            guard let node = node() as? PatchgramTabsPreviewItemNode else { return }
            async {
                let (layout, apply) = node.asyncLayout()(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
                Queue.mainQueue().async { completion(layout, { _ in apply() }) }
            }
        }
    }
}

private final class PatchgramTabsPreviewItemNode: ListViewItemNode, ItemListItemNode {

    // A row shown or hidden under a switch fades like the stock ItemList rows. Without these the row stayed
    // opaque until the list removed it, while the rows below slid up over it.
    override func animateInsertion(_ currentTimestamp: Double, duration: Double, options: ListViewItemAnimationOptions) {
        self.layer.allowsGroupOpacity = true
        self.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.4, completion: { [weak self] _ in
            self?.layer.allowsGroupOpacity = false
        })
    }

    override func animateRemoved(_ currentTimestamp: Double, duration: Double) {
        self.layer.allowsGroupOpacity = true
        self.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false)
    }
    private let backgroundNode: ASDisplayNode
    private let maskNode: ASImageNode
    private let tabBar = ComponentView<Empty>()
    // Old Design shows the 12.0 bar itself rather than the glass component, for the same reason the folder
    // preview below shows the real folder strip: a preview that can disagree with the thing it previews is
    // worse than no preview.
    private var legacyTabBar: TabBarPreviewNode?
    // Which tab the preview shows as selected, by title. Both bars are told on every `update`, exactly as the root
    // controller tells the real one, so the choice has to outlive the re-layout every switch in the section causes.
    // Nil means Chats, the tab the chat list opens on.
    private var selectedTabTitle: String?
    private var visibleTabTitles: [String] = []
    private var currentItem: PatchgramTabsPreviewItem?
    private var currentParams: ListViewItemLayoutParams?
    // ListView builds item nodes on a background queue, and both a `UIView` and `ASDisplayNode.view`
    // are main-thread-only. The label is therefore made on first use (always main: `didLoad` or an
    // apply block) and attached in `didLoad` rather than in `init`.
    private lazy var previewLabel: UILabel = {
        let previewLabel = UILabel()
        previewLabel.text = patchgramLocalized("Preview")
        previewLabel.font = Font.regular(13.0)
        previewLabel.textAlignment = .center
        return previewLabel
    }()
    private var item: PatchgramTabsPreviewItem?

    var tag: ItemListItemTag? { return nil }

    init() {
        self.backgroundNode = ASDisplayNode()
        self.backgroundNode.isLayerBacked = true
        self.maskNode = ASImageNode()
        super.init(layerBacked: false)
    }

    override func didLoad() {
        super.didLoad()

        self.view.addSubview(self.previewLabel)
    }

    /// A tab tapped in the preview: it becomes the selected one, the selection moves there and its icon plays its
    /// animation, as on the real bar.
    private func selectTab(title: String) {
        guard self.selectedTabTitle ?? patchgramLocalized("Chats") != title else {
            return
        }
        self.selectedTabTitle = title
        if let currentItem = self.currentItem, let currentParams = self.currentParams {
            self.updateTabBar(item: currentItem, params: currentParams, transition: .spring(duration: 0.4))
        }
    }

    private func updateTabBar(item: PatchgramTabsPreviewItem, params: ListViewItemLayoutParams, transition: ComponentTransition) {
        self.currentItem = item
        self.currentParams = params

        let state = item.state
        // The tabs as the root controller builds them: the static icon, and the stock animation the real tab plays
        // when it is selected (none under Reduce Motion, as there).
        let tabs: [(title: String, imageName: String, animationName: String, animationOffset: CGPoint)] = [
            (patchgramLocalized("Contacts"), PatchgramTab.contacts.imageName(style: state.tabIcons.contacts), PatchgramTab.contacts.animationName(style: state.tabIcons.contacts), CGPoint()),
            (patchgramLocalized("Calls"), PatchgramTab.calls.imageName(style: state.tabIcons.calls), PatchgramTab.calls.animationName(style: state.tabIcons.calls), CGPoint()),
            (item.presentationData.strings.News_Title, PatchgramTab.news.imageName(style: state.tabIcons.news), PatchgramTab.news.animationName(style: state.tabIcons.news), CGPoint(x: 0.0, y: UIScreenPixel)),
            (patchgramLocalized("Chats"), PatchgramTab.chats.imageName(style: state.tabIcons.chats), PatchgramTab.chats.animationName(style: state.tabIcons.chats), CGPoint(x: 0.0, y: UIScreenPixel)),
            (patchgramLocalized("Settings"), PatchgramTab.settings.imageName(style: state.tabIcons.settings), PatchgramTab.settings.animationName(style: state.tabIcons.settings), CGPoint())
        ]
        let visibleTabs = tabs.filter { value in
            if value.title == patchgramLocalized("Contacts") { return state.showContactsTab }
            if value.title == patchgramLocalized("Calls") { return state.showCallsTab }
            if value.title == item.presentationData.strings.News_Title { return state.showNewsTab }
            return true
        }
        let reduceMotion = item.context.sharedContext.currentPresentationData.with { $0 }.reduceMotion
        self.visibleTabTitles = visibleTabs.map { $0.title }
        // A tab hidden by its switch takes the selection with it; the preview lands on Chats then.
        if let selectedTabTitle = self.selectedTabTitle, !self.visibleTabTitles.contains(selectedTabTitle) {
            self.selectedTabTitle = nil
        }
        let selectedTitle = self.selectedTabTitle ?? patchgramLocalized("Chats")
        // Mock notification badges, shown on the tabs the "Notifications Badge" setting
        // keeps them on: an unread count for Chats, the warning mark for Settings.
        let badgeForTab: (String) -> String? = { title in
            if title == patchgramLocalized("Chats") && state.tabBarBadgeChats {
                return "3"
            }
            if title == patchgramLocalized("Settings") && state.tabBarBadgeSettings {
                return "!"
            }
            return nil
        }
        let tabItems = visibleTabs.map { tab -> TabBarComponent.Item in
            let icon: TabBarComponent.Item.Content.CustomItem.Icon = reduceMotion ? .bundleIcon(name: tab.imageName) : .animation(name: tab.animationName, offset: tab.animationOffset)
            let customItem = TabBarComponent.Item.Content.CustomItem(id: AnyHashable(tab.title), title: tab.title, icon: icon, badge: badgeForTab(tab.title))
            let title = tab.title
            return TabBarComponent.Item(content: .customItem(customItem), action: { [weak self] _ in
                self?.selectTab(title: title)
            }, doubleTapAction: nil, contextAction: nil)
        }
        var layoutVersion = 0
        if state.showTabNames {
            layoutVersion |= 1
        }
        if state.showContactsTab {
            layoutVersion |= 4
        }
        if state.showCallsTab {
            layoutVersion |= 8
        }
        if state.showNewsTab {
            layoutVersion |= 256
        }
        if state.wideTabBar {
            layoutVersion |= 32
        }
        if state.tabBarBadgeChats {
            layoutVersion |= 64
        }
        if state.tabBarBadgeSettings {
            layoutVersion |= 128
        }
        if PatchgramDesign.isLegacyDesignEnabled {
            self.tabBar.view?.isHidden = true

            let legacyTabBar: TabBarPreviewNode
            var legacyTransition = transition
            if let current = self.legacyTabBar {
                legacyTabBar = current
            } else {
                legacyTransition = .immediate
                legacyTabBar = TabBarPreviewNode(theme: item.presentationData.theme)
                legacyTabBar.itemSelected = { [weak self] index in
                    guard let self, index >= 0, index < self.visibleTabTitles.count else {
                        return
                    }
                    self.selectTab(title: self.visibleTabTitles[index])
                }
                self.legacyTabBar = legacyTabBar
                self.addSubnode(legacyTabBar)
            }
            legacyTabBar.isHidden = false

            let availableWidth = params.width - params.leftInset - params.rightInset
            // 49pt is the bar's own height in the chat list; the safe-area padding under it is the
            // device's, not the bar's, so the preview leaves it out.
            let barSize = CGSize(width: availableWidth, height: 49.0)
            let selectedIndex = visibleTabs.firstIndex(where: { $0.title == selectedTitle }) ?? 0
            legacyTabBar.frame = CGRect(origin: CGPoint(x: params.leftInset, y: 18.0), size: barSize)
            legacyTabBar.update(
                theme: item.presentationData.theme,
                items: visibleTabs.map { TabBarPreviewNode.Item(title: $0.title, imageName: $0.imageName, badge: badgeForTab($0.title), animationName: reduceMotion ? nil : $0.animationName, animationOffset: $0.animationOffset) },
                selectedIndex: selectedIndex,
                size: barSize,
                transition: legacyTransition.containedViewLayoutTransition
            )
            legacyTabBar.alpha = 1.0
        } else {
            self.legacyTabBar?.isHidden = true
            self.tabBar.view?.isHidden = false

            let component = TabBarComponent(theme: item.presentationData.theme, strings: item.presentationData.strings, items: tabItems, search: nil, selectedId: AnyHashable(selectedTitle), outerInsets: UIEdgeInsets(top: 0.0, left: 8.0, bottom: 8.0, right: 8.0), layoutVersion: layoutVersion)
            let isFirstLayout = self.tabBar.view == nil
            let tabBarTransition: ComponentTransition = isFirstLayout ? .immediate : transition
            let size = self.tabBar.update(transition: tabBarTransition, component: AnyComponent(component), environment: {}, containerSize: CGSize(width: params.width - params.leftInset - params.rightInset - 16.0, height: 92.0))
            if let view = self.tabBar.view {
                if view.superview == nil { self.view.addSubview(view) }
                let availableWidth = params.width - params.leftInset - params.rightInset
                let originX = params.leftInset + floor((availableWidth - size.width) * 0.5)
                tabBarTransition.setFrame(view: view, frame: CGRect(origin: CGPoint(x: originX, y: 6.0), size: size))
                view.alpha = 1.0
            }
        }
    }

    func asyncLayout() -> (_ item: PatchgramTabsPreviewItem, _ params: ListViewItemLayoutParams, _ neighbors: ItemListNeighbors) -> (ListViewItemNodeLayout, () -> Void) {
        return { [weak self] item, params, neighbors in
            let contentHeight: CGFloat = 112.0
            let insets = itemListNeighborsGroupedInsets(neighbors, params)
            let layout = ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: contentHeight), insets: insets)
            return (layout, { [weak self] in
                guard let self else { return }
                // A switch flipped in the section animates the preview (tabs grow in and out, the rest make room);
                // the first layout and re-layouts with nothing changed are immediate.
                let previousState = self.item?.state
                self.item = item
                if self.backgroundNode.supernode == nil {
                    self.insertSubnode(self.backgroundNode, at: 0)
                    self.insertSubnode(self.maskNode, at: 1)
                }
                let hasCorners = itemListHasRoundedBlockLayout(params)
                self.backgroundNode.backgroundColor = item.presentationData.theme.list.itemBlocksBackgroundColor
                self.maskNode.image = hasCorners ? PresentationResourcesItemList.cornersImage(item.presentationData.theme, top: true, bottom: false, glass: true) : nil
                self.backgroundNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, UIScreenPixel)), size: CGSize(width: params.width, height: contentHeight + min(insets.top, UIScreenPixel) + min(insets.bottom, UIScreenPixel)))
                self.maskNode.frame = self.backgroundNode.frame.inset(by: UIEdgeInsets(top: 0.0, left: params.leftInset, bottom: 0.0, right: params.rightInset))

                let tabBarTransition: ComponentTransition
                if let previousState, previousState != item.state {
                    tabBarTransition = .spring(duration: 0.4)
                } else {
                    tabBarTransition = .immediate
                }
                self.updateTabBar(item: item, params: params, transition: tabBarTransition)

                self.previewLabel.textColor = item.presentationData.theme.list.itemSecondaryTextColor
                self.previewLabel.frame = CGRect(x: params.leftInset, y: contentHeight - 26.0, width: params.width - params.leftInset - params.rightInset, height: 20.0)
            })
        }
    }
}

private struct PatchgramFoldersPreviewState: Equatable {
    let foldersAtBottom: Bool
    let hideAllChats: Bool
    let smallerSpacing: Bool
    let allChatsTitle: PatchgramAllChatsTitle
    let folderBadge: Bool
}

private final class PatchgramFoldersPreviewItem: ListViewItem, ItemListItem {
    let context: AccountContext
    let presentationData: ItemListPresentationData
    let state: PatchgramFoldersPreviewState
    let sectionId: ItemListSectionId
    let tag: ItemListItemTag? = nil

    init(context: AccountContext, presentationData: ItemListPresentationData, state: PatchgramFoldersPreviewState, sectionId: ItemListSectionId) {
        self.context = context
        self.presentationData = presentationData
        self.state = state
        self.sectionId = sectionId
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = PatchgramFoldersPreviewItemNode()
            let (layout, apply) = node.asyncLayout()(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
            node.contentSize = layout.contentSize
            node.insets = layout.insets
            Queue.mainQueue().async {
                completion(node, { return (nil, { _ in apply() }) })
            }
        }
    }

    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            guard let node = node() as? PatchgramFoldersPreviewItemNode else {
                return
            }
            async {
                let (layout, apply) = node.asyncLayout()(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
                Queue.mainQueue().async {
                    completion(layout, { _ in apply() })
                }
            }
        }
    }
}

private final class PatchgramFoldersPreviewItemNode: ListViewItemNode, ItemListItemNode {

    // A row shown or hidden under a switch fades like the stock ItemList rows. Without these the row stayed
    // opaque until the list removed it, while the rows below slid up over it.
    override func animateInsertion(_ currentTimestamp: Double, duration: Double, options: ListViewItemAnimationOptions) {
        self.layer.allowsGroupOpacity = true
        self.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.4, completion: { [weak self] _ in
            self?.layer.allowsGroupOpacity = false
        })
    }

    override func animateRemoved(_ currentTimestamp: Double, duration: Double) {
        self.layer.allowsGroupOpacity = true
        self.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false)
    }
    private let backgroundNode = ASDisplayNode()
    private let maskNode = ASImageNode()
    private let folderTabsPanel = ComponentView<Empty>()
    // Made on first use and attached in `didLoad`, never in `init` — see the note on
    // `PatchgramTabsPreviewItemNode`: item nodes are built off the main thread.
    private lazy var arrowView: UIImageView = {
        let arrowView = UIImageView()
        arrowView.contentMode = .scaleAspectFit
        return arrowView
    }()
    private lazy var previewLabel: UILabel = {
        let previewLabel = UILabel()
        previewLabel.text = patchgramLocalized("Preview")
        previewLabel.font = Font.regular(13.0)
        previewLabel.textAlignment = .center
        return previewLabel
    }()
    private var selectedTabId: AnyHashable = AnyHashable("all")
    // Old Design draws its folder strip with the same node the chat list uses there, so the preview is the
    // real thing rather than a copy of it that can drift.
    private var legacyTabContainerNode: ChatListFilterTabContainerNode?
    private var selectedLegacyTabId: ChatListFilterTabEntryId = .all
    private var currentItem: PatchgramFoldersPreviewItem?
    private var currentParams: ListViewItemLayoutParams?

    var tag: ItemListItemTag? { return nil }

    init() {
        self.backgroundNode.isLayerBacked = true
        super.init(layerBacked: false)
    }

    override func didLoad() {
        super.didLoad()

        self.view.addSubview(self.arrowView)
        self.view.addSubview(self.previewLabel)
    }

    private func updateFolderTabs(item: PatchgramFoldersPreviewItem, params: ListViewItemLayoutParams, transition: ComponentTransition) {
        self.currentItem = item
        self.currentParams = params

        if PatchgramDesign.isLegacyDesignEnabled {
            self.folderTabsPanel.view?.isHidden = true
            self.updateLegacyFolderTabs(item: item, params: params, transition: transition)
            return
        }
        self.legacyTabContainerNode?.isHidden = true
        self.folderTabsPanel.view?.isHidden = false

        let allChatsText: String
        switch item.state.allChatsTitle {
        case .long:
            allChatsText = patchgramLocalized("All Chats")
        case .automatic, .short:
            allChatsText = patchgramLocalized("All")
        }

        // Mock unread badges, drawn only while the "Notifications Badge" switch keeps them on.
        let showBadges = item.state.folderBadge
        let tabValues: [(id: AnyHashable, title: String, badge: HorizontalTabsComponent.Tab.Badge?)] = [
            (AnyHashable("all"), allChatsText, nil),
            (AnyHashable("pm"), patchgramLocalized("PM"), showBadges ? HorizontalTabsComponent.Tab.Badge(title: "3", isAccent: true) : nil),
            (AnyHashable("channels"), patchgramLocalized("Channels"), nil),
            (AnyHashable("friends"), patchgramLocalized("Friends"), showBadges ? HorizontalTabsComponent.Tab.Badge(title: "7", isAccent: false) : nil),
            (AnyHashable("news"), patchgramLocalized("News"), nil)
        ].filter { value in
            return !item.state.hideAllChats || value.id != AnyHashable("all")
        }

        if !tabValues.contains(where: { $0.id == self.selectedTabId }), let firstTab = tabValues.first {
            self.selectedTabId = firstTab.id
        }

        let tabs = tabValues.map { [weak self] value in
            return HorizontalTabsComponent.Tab(
                id: value.id,
                content: .title(HorizontalTabsComponent.Tab.Title(text: value.title, entities: [], enableAnimations: false)),
                badge: value.badge,
                action: {
                    guard let self, self.selectedTabId != value.id else {
                        return
                    }
                    self.selectedTabId = value.id
                    if let currentItem = self.currentItem, let currentParams = self.currentParams {
                        self.updateFolderTabs(item: currentItem, params: currentParams, transition: .easeInOut(duration: 0.2))
                    }
                }
            )
        }

        let tabsComponent = HorizontalTabsComponent(
            context: nil,
            theme: item.presentationData.theme,
            tabs: tabs,
            selectedTab: self.selectedTabId,
            isEditing: false,
            layout: .fit,
            liftWhileSwitching: false,
            itemSideInset: item.state.smallerSpacing ? 8.0 : 16.0
        )
        let availableWidth = params.width - params.leftInset - params.rightInset
        let panelSize = self.folderTabsPanel.update(
            transition: transition,
            component: AnyComponent(HeaderPanelContainerComponent(
                theme: item.presentationData.theme,
                tabs: AnyComponent(tabsComponent),
                panels: []
            )),
            environment: {},
            containerSize: CGSize(width: availableWidth, height: 44.0)
        )
        if let view = self.folderTabsPanel.view {
            if view.superview == nil {
                self.view.addSubview(view)
            }
            transition.setFrame(
                view: view,
                frame: CGRect(
                    x: params.leftInset,
                    y: item.state.foldersAtBottom ? 31.0 : 15.0,
                    width: panelSize.width,
                    height: panelSize.height
                )
            )
        }
    }

    private func updateLegacyFolderTabs(item: PatchgramFoldersPreviewItem, params: ListViewItemLayoutParams, transition: ComponentTransition) {
        let tabContainerNode: ChatListFilterTabContainerNode
        if let current = self.legacyTabContainerNode {
            tabContainerNode = current
        } else {
            tabContainerNode = ChatListFilterTabContainerNode(context: item.context)
            tabContainerNode.tabSelected = { [weak self] id, _ in
                guard let self, self.selectedLegacyTabId != id else {
                    return
                }
                self.selectedLegacyTabId = id
                if let currentItem = self.currentItem, let currentParams = self.currentParams {
                    self.updateFolderTabs(item: currentItem, params: currentParams, transition: .easeInOut(duration: 0.2))
                }
            }
            self.legacyTabContainerNode = tabContainerNode
            self.addSubnode(tabContainerNode)
        }
        tabContainerNode.isHidden = false

        // Keep the same five sample folders and All Chats entry as the glass preview.
        func title(_ text: String) -> ChatFolderTitle {
            return ChatFolderTitle(text: text, entities: [], enableAnimations: false)
        }
        var filters: [ChatListFilterTabEntry] = []
        if !item.state.hideAllChats {
            filters.append(.all(unreadCount: 0))
        }
        // The same mock unread counts as the glass preview, and gone the same way when the
        // "Notifications Badge" switch is off.
        let showBadges = item.state.folderBadge
        filters.append(.filter(id: 1, text: title(patchgramLocalized("PM")), unread: ChatListFilterTabEntryUnreadCount(value: showBadges ? 3 : 0, hasUnmuted: true)))
        filters.append(.filter(id: 2, text: title(patchgramLocalized("Channels")), unread: ChatListFilterTabEntryUnreadCount(value: 0, hasUnmuted: false)))
        filters.append(.filter(id: 3, text: title(patchgramLocalized("Friends")), unread: ChatListFilterTabEntryUnreadCount(value: showBadges ? 7 : 0, hasUnmuted: false)))
        filters.append(.filter(id: 4, text: title(patchgramLocalized("News")), unread: ChatListFilterTabEntryUnreadCount(value: 0, hasUnmuted: false)))

        if !filters.contains(where: { $0.id == self.selectedLegacyTabId }), let first = filters.first {
            self.selectedLegacyTabId = first.id
        }

        tabContainerNode.patchgramUseSmallerSpacing = item.state.smallerSpacing
        // Match the glass preview's default short title. Production's automatic choice depends
        // on available width; applying it to these sample folders would change the title when
        // notification badges or spacing change, even though the title setting stayed the same.
        switch item.state.allChatsTitle {
        case .automatic, .short:
            tabContainerNode.patchgramAllChatsTitle = .short
        case .long:
            tabContainerNode.patchgramAllChatsTitle = .long
        }

        // The node wants a full `PresentationData`; the item only carries the list's slice of one. The
        // account's current data supplies the rest, with the list's theme kept on top so the preview
        // follows the screen it is on.
        let presentationData = item.context.sharedContext.currentPresentationData.with { $0 }.withUpdated(theme: item.presentationData.theme)

        let availableWidth = params.width - params.leftInset - params.rightInset
        // 46pt is the height the chat list gives this node.
        let tabsSize = CGSize(width: availableWidth, height: 46.0)
        let containedTransition = transition.containedViewLayoutTransition
        containedTransition.updateFrame(node: tabContainerNode, frame: CGRect(origin: CGPoint(x: params.leftInset, y: item.state.foldersAtBottom ? 31.0 : 15.0), size: tabsSize))
        tabContainerNode.update(size: tabsSize, sideInset: 0.0, filters: filters, selectedFilter: self.selectedLegacyTabId, isReordering: false, isEditing: false, canReorderAllChats: false, filtersLimit: nil, transitionFraction: 0.0, presentationData: presentationData, transition: containedTransition)
    }

    func asyncLayout() -> (_ item: PatchgramFoldersPreviewItem, _ params: ListViewItemLayoutParams, _ neighbors: ItemListNeighbors) -> (ListViewItemNodeLayout, () -> Void) {
        return { [weak self] item, params, neighbors in
            let contentHeight: CGFloat = 122.0
            let insets = itemListNeighborsGroupedInsets(neighbors, params)
            let layout = ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: contentHeight), insets: insets)
            return (layout, { [weak self] in
                guard let self else {
                    return
                }
                // A switch flipped in the section animates the preview: All Chats and the badges grow in and out,
                // the strip drops and rises with "Folders at Bottom", the spacing and the All Chats title change in
                // place. The first layout and re-layouts with nothing changed are immediate.
                let previousState = self.currentItem?.state
                let transition: ComponentTransition
                if let previousState, previousState != item.state {
                    transition = .spring(duration: 0.4)
                } else {
                    transition = .immediate
                }

                if self.backgroundNode.supernode == nil {
                    self.insertSubnode(self.backgroundNode, at: 0)
                    self.insertSubnode(self.maskNode, at: 1)
                }

                let hasCorners = itemListHasRoundedBlockLayout(params)
                self.backgroundNode.backgroundColor = item.presentationData.theme.list.itemBlocksBackgroundColor
                self.maskNode.image = hasCorners ? PresentationResourcesItemList.cornersImage(item.presentationData.theme, top: true, bottom: false, glass: true) : nil
                self.backgroundNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, UIScreenPixel)), size: CGSize(width: params.width, height: contentHeight + min(insets.top, UIScreenPixel) + min(insets.bottom, UIScreenPixel)))
                self.maskNode.frame = self.backgroundNode.frame.inset(by: UIEdgeInsets(top: 0.0, left: params.leftInset, bottom: 0.0, right: params.rightInset))

                self.updateFolderTabs(item: item, params: params, transition: transition)

                self.arrowView.image = generateTintedImage(image: UIImage(bundleImageName: "PatchgramArrowDown"), color: item.presentationData.theme.list.itemSecondaryTextColor)
                let arrowFrame = CGRect(x: floor((params.width - 18.0 + params.leftInset - params.rightInset) * 0.5), y: 7.0, width: 18.0, height: 18.0)
                if previousState?.foldersAtBottom != item.state.foldersAtBottom && !transition.animation.isImmediate {
                    // The arrow drops in with the strip and lifts out with it.
                    self.arrowView.frame = arrowFrame
                    let fromFrame = arrowFrame.offsetBy(dx: 0.0, dy: -8.0)
                    if item.state.foldersAtBottom {
                        self.arrowView.alpha = 0.0
                        transition.animatePosition(view: self.arrowView, from: CGPoint(x: fromFrame.midX, y: fromFrame.midY), to: CGPoint(x: arrowFrame.midX, y: arrowFrame.midY))
                    }
                    ComponentTransition.easeInOut(duration: 0.25).setAlpha(view: self.arrowView, alpha: item.state.foldersAtBottom ? 1.0 : 0.0)
                    if !item.state.foldersAtBottom {
                        // Faded out before the spring settles, so its snap back to the model position is unseen.
                        transition.animatePosition(view: self.arrowView, from: CGPoint(x: arrowFrame.midX, y: arrowFrame.midY), to: CGPoint(x: fromFrame.midX, y: fromFrame.midY))
                    }
                } else {
                    self.arrowView.frame = arrowFrame
                    self.arrowView.alpha = item.state.foldersAtBottom ? 1.0 : 0.0
                }
                self.arrowView.isHidden = false
                self.previewLabel.textColor = item.presentationData.theme.list.itemSecondaryTextColor
                self.previewLabel.frame = CGRect(x: params.leftInset, y: contentHeight - 26.0, width: params.width - params.leftInset - params.rightInset, height: 20.0)
            })
        }
    }
}

private enum PatchgramAutoTuneEntryTag: ItemListItemTag, Equatable {
    case scale

    func isEqual(to other: ItemListItemTag) -> Bool {
        return (other as? PatchgramAutoTuneEntryTag) == self
    }
}

private let patchgramAutoTuneKeyTitles = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
private let patchgramAutoTuneScaleTitles = ["Major", "Natural minor", "Chromatic"]

private struct PatchgramAutoTuneArguments {
    let updateEnabled: (Bool) -> Void
    let updateKey: (Int32) -> Void
    let presentScalePicker: (Int32) -> Void
    let updateStrength: (Int32) -> Void
}

private func patchgramAutoTuneArguments(
    context: AccountContext,
    isCall: Bool,
    sourceNode: @escaping (PatchgramAutoTuneEntryTag) -> ItemListDisclosureItemNode?,
    presentInGlobalOverlay: @escaping (ViewController) -> Void,
    presentActionSheet: @escaping (ViewController) -> Void
) -> PatchgramAutoTuneArguments {
    return PatchgramAutoTuneArguments(
        updateEnabled: { value in
            if isCall {
                PatchgramRuntime.callAutoTuneEnabled = value
            } else {
                PatchgramRuntime.voiceAutoTuneEnabled = value
            }
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, {
                isCall ? $0.withUpdatedCallAutoTuneEnabled(value) : $0.withUpdatedVoiceAutoTuneEnabled(value)
            }).start()
        },
        updateKey: { value in
            if isCall {
                PatchgramRuntime.callAutoTuneKey = value
            } else {
                PatchgramRuntime.voiceAutoTuneKey = value
            }
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, {
                isCall ? $0.withUpdatedCallAutoTuneKey(value) : $0.withUpdatedVoiceAutoTuneKey(value)
            }).start()
        },
        presentScalePicker: { currentValue in
            patchgramPresentSelector(context: context, sourceNode: sourceNode(.scale), alignToLeadingEdge: true, presentInGlobalOverlay: presentInGlobalOverlay, presentActionSheet: presentActionSheet, options: patchgramAutoTuneScaleTitles.enumerated().map { index, title in
                (title: patchgramLocalized(title), isSelected: currentValue == Int32(index), action: {
                    let value = Int32(index)
                    if isCall {
                        PatchgramRuntime.callAutoTuneScale = value
                    } else {
                        PatchgramRuntime.voiceAutoTuneScale = value
                    }
                    let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, {
                        isCall ? $0.withUpdatedCallAutoTuneScale(value) : $0.withUpdatedVoiceAutoTuneScale(value)
                    }).start()
                })
            })
        },
        updateStrength: { value in
            if isCall {
                PatchgramRuntime.callAutoTuneStrength = value
            } else {
                PatchgramRuntime.voiceAutoTuneStrength = value
            }
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, {
                isCall ? $0.withUpdatedCallAutoTuneStrength(value) : $0.withUpdatedVoiceAutoTuneStrength(value)
            }).start()
        }
    )
}

private final class PatchgramAppearanceArguments {
    let autoTune: PatchgramAutoTuneArguments
    var updateBadTripMode: (Bool) -> Void = { _ in }
    var updateShowVoiceOrigin: (Bool) -> Void = { _ in }
    var selectVoiceOrigin: (String) -> Void = { _ in }
    var selectRoundVideoOrigin: (String) -> Void = { _ in }
    var selectTripleTapReaction: () -> Void = {}
    let context: AccountContext
    let updateRecentChats: (Int, Int32) -> Void
    let toggleRecentExpansion: (Int32) -> Void
    let selectSuggestedReaction: (Int, UIView) -> Void
    let moveSuggestedReaction: (Int, Int) -> Void
    let updateHideSuggestedReactions: (Bool) -> Void
    let updateServerSuggestedReactions: (Bool) -> Void
    let updateUseOldDesign: (Bool) -> Void
    let updateShowContactsTab: (Bool) -> Void
    let updateShowCallsTab: (Bool) -> Void
    let updateShowTabNames: (Bool) -> Void
    let updateWideTabBar: (Bool) -> Void
    let presentTabBarNotificationsPicker: (Bool, Bool) -> Void
    var openStickersAndEmojis: () -> Void = {}
    var openChatsAndChannels: () -> Void = {}
    var openMultipanel: () -> Void = {}
    var openUsageExample: (PatchgramUsageExamples.Link) -> Void = { _ in }
    var updateVoiceSoundcheck: (Bool) -> Void = { _ in }
    let openNewDesign: () -> Void
    let updateFoldersAtBottom: (Bool) -> Void
    let updateHideAllChats: (Bool) -> Void
    let updateSmallerFolderSpacing: (Bool) -> Void
    let presentAllChatsTitlePicker: (PatchgramAllChatsTitle) -> Void
    let presentTabIconPicker: (PatchgramTab, PatchgramTabIconStyle, UIView?) -> Void
    let presentChatBackgroundEffectPicker: (PatchgramChatBackgroundEffect, UIView) -> Void
    let updateOpenLastFolder: (Bool) -> Void
    let updateFolderBadge: (Bool) -> Void
    let openSettingsMenu: () -> Void
    let openCustomizeMoney: () -> Void
    let updateStickerSize: (Int32) -> Void
    let updateStickerTimestamp: (Bool) -> Void
    let updateRoundVideoRearCamera: (Bool) -> Void
    let updateRoundVideoKeepMusic: (Bool) -> Void
    let presentRecordingInputPicker: (MediaRecordingInput, String?, String?) -> Void
    let updateRoundVideoSelectCamera: (Bool) -> Void
    let updateRoundVideoForce60FPS: (Bool) -> Void
    let updateRoundVideoHD: (Bool) -> Void
    let updateRememberVoicePlayback: (Bool) -> Void
    let updateRoundVideoForce05Zoom: (Bool) -> Void
    let updateCustomVoicePitchEnabled: (Bool) -> Void
    let updateVoicePitch: (Int32) -> Void
    let updateGalleryCamera: (Bool) -> Void
    let updateGalleryCameraPreview: (Bool) -> Void
    let updatePullToNextChannel: (Bool) -> Void
    let updatePullToNextTopic: (Bool) -> Void
    let updateDisableAds: (Bool) -> Void
    let updateDisableProxySponsor: (Bool) -> Void
    let updateFixInvisibleName: (Bool) -> Void
    let openRankColors: () -> Void
    let updatePaidVisualSelection: (Int32) -> Void
    let togglePaidVisualExpansion: () -> Void
    let updateDisableAllPaidVisuals: (Bool) -> Void
    let updateDisableVisualBadge: (Bool) -> Void
    let updateDisableBadgeEffect: (Bool) -> Void
    let openMyBadges: () -> Void
    let presentRecentChatsModePicker: (PatchgramRecentChatsMode) -> Void

    init(autoTune: PatchgramAutoTuneArguments, context: AccountContext, updateRecentChats: @escaping (Int, Int32) -> Void, toggleRecentExpansion: @escaping (Int32) -> Void, selectSuggestedReaction: @escaping (Int, UIView) -> Void, moveSuggestedReaction: @escaping (Int, Int) -> Void, updateHideSuggestedReactions: @escaping (Bool) -> Void, updateServerSuggestedReactions: @escaping (Bool) -> Void, updateUseOldDesign: @escaping (Bool) -> Void, updateShowContactsTab: @escaping (Bool) -> Void, updateShowCallsTab: @escaping (Bool) -> Void, updateShowTabNames: @escaping (Bool) -> Void, updateWideTabBar: @escaping (Bool) -> Void, presentTabBarNotificationsPicker: @escaping (Bool, Bool) -> Void, openNewDesign: @escaping () -> Void, updateFoldersAtBottom: @escaping (Bool) -> Void, updateHideAllChats: @escaping (Bool) -> Void, updateSmallerFolderSpacing: @escaping (Bool) -> Void, presentAllChatsTitlePicker: @escaping (PatchgramAllChatsTitle) -> Void, presentTabIconPicker: @escaping (PatchgramTab, PatchgramTabIconStyle, UIView?) -> Void, presentChatBackgroundEffectPicker: @escaping (PatchgramChatBackgroundEffect, UIView) -> Void, updateOpenLastFolder: @escaping (Bool) -> Void, updateFolderBadge: @escaping (Bool) -> Void, openCustomizeMoney: @escaping () -> Void, openSettingsMenu: @escaping () -> Void, updateStickerSize: @escaping (Int32) -> Void, updateStickerTimestamp: @escaping (Bool) -> Void, updateRoundVideoRearCamera: @escaping (Bool) -> Void, updateRoundVideoKeepMusic: @escaping (Bool) -> Void, presentRecordingInputPicker: @escaping (MediaRecordingInput, String?, String?) -> Void, updateRoundVideoSelectCamera: @escaping (Bool) -> Void, updateRoundVideoForce60FPS: @escaping (Bool) -> Void, updateRememberVoicePlayback: @escaping (Bool) -> Void, updateRoundVideoHD: @escaping (Bool) -> Void, updateRoundVideoForce05Zoom: @escaping (Bool) -> Void, updateCustomVoicePitchEnabled: @escaping (Bool) -> Void, updateVoicePitch: @escaping (Int32) -> Void, updateGalleryCamera: @escaping (Bool) -> Void, updateGalleryCameraPreview: @escaping (Bool) -> Void, updatePullToNextChannel: @escaping (Bool) -> Void, updatePullToNextTopic: @escaping (Bool) -> Void, updateDisableAds: @escaping (Bool) -> Void, updateDisableProxySponsor: @escaping (Bool) -> Void, updateFixInvisibleName: @escaping (Bool) -> Void, openRankColors: @escaping () -> Void, updatePaidVisualSelection: @escaping (Int32) -> Void, togglePaidVisualExpansion: @escaping () -> Void, updateDisableAllPaidVisuals: @escaping (Bool) -> Void, updateDisableVisualBadge: @escaping (Bool) -> Void, updateDisableBadgeEffect: @escaping (Bool) -> Void, openMyBadges: @escaping () -> Void, presentRecentChatsModePicker: @escaping (PatchgramRecentChatsMode) -> Void) {
        self.autoTune = autoTune
        self.context = context
        self.updateRecentChats = updateRecentChats
        self.toggleRecentExpansion = toggleRecentExpansion
        self.selectSuggestedReaction = selectSuggestedReaction
        self.moveSuggestedReaction = moveSuggestedReaction
        self.updateHideSuggestedReactions = updateHideSuggestedReactions
        self.updateServerSuggestedReactions = updateServerSuggestedReactions
        self.updateUseOldDesign = updateUseOldDesign
        self.updateShowContactsTab = updateShowContactsTab
        self.updateShowCallsTab = updateShowCallsTab
        self.updateShowTabNames = updateShowTabNames
        self.updateWideTabBar = updateWideTabBar
        self.presentTabBarNotificationsPicker = presentTabBarNotificationsPicker
        self.openNewDesign = openNewDesign
        self.updateFoldersAtBottom = updateFoldersAtBottom
        self.updateHideAllChats = updateHideAllChats
        self.updateSmallerFolderSpacing = updateSmallerFolderSpacing
        self.presentAllChatsTitlePicker = presentAllChatsTitlePicker
        self.presentTabIconPicker = presentTabIconPicker
        self.presentChatBackgroundEffectPicker = presentChatBackgroundEffectPicker
        self.updateOpenLastFolder = updateOpenLastFolder
        self.updateFolderBadge = updateFolderBadge
        self.openSettingsMenu = openSettingsMenu
        self.openCustomizeMoney = openCustomizeMoney
        self.updateStickerSize = updateStickerSize
        self.updateStickerTimestamp = updateStickerTimestamp
        self.updateRoundVideoRearCamera = updateRoundVideoRearCamera
        self.updateRoundVideoKeepMusic = updateRoundVideoKeepMusic
        self.presentRecordingInputPicker = presentRecordingInputPicker
        self.updateRoundVideoSelectCamera = updateRoundVideoSelectCamera
        self.updateRoundVideoForce60FPS = updateRoundVideoForce60FPS
        self.updateRoundVideoHD = updateRoundVideoHD
        self.updateRememberVoicePlayback = updateRememberVoicePlayback
        self.updateRoundVideoForce05Zoom = updateRoundVideoForce05Zoom
        self.updateCustomVoicePitchEnabled = updateCustomVoicePitchEnabled
        self.updateVoicePitch = updateVoicePitch
        self.updateGalleryCamera = updateGalleryCamera
        self.updateGalleryCameraPreview = updateGalleryCameraPreview
        self.updatePullToNextChannel = updatePullToNextChannel
        self.updatePullToNextTopic = updatePullToNextTopic
        self.updateDisableAds = updateDisableAds
        self.updateDisableProxySponsor = updateDisableProxySponsor
        self.updateFixInvisibleName = updateFixInvisibleName
        self.openRankColors = openRankColors
        self.updatePaidVisualSelection = updatePaidVisualSelection
        self.togglePaidVisualExpansion = togglePaidVisualExpansion
        self.updateDisableAllPaidVisuals = updateDisableAllPaidVisuals
        self.updateDisableVisualBadge = updateDisableVisualBadge
        self.updateDisableBadgeEffect = updateDisableBadgeEffect
        self.openMyBadges = openMyBadges
        self.presentRecentChatsModePicker = presentRecentChatsModePicker
    }
}

private func patchgramTabIconStyleTitle(_ style: PatchgramTabIconStyle) -> String {
    // Keys of their own: the label shares its row with a title and a switch, so Russian needs words shorter than
    // "Default"'s usual translation.
    switch style {
    case .standard:
        return patchgramLocalized("TabIcon_Default")
    case .holiday:
        return patchgramLocalized("TabIcon_Holiday")
    }
}

private func patchgramChatBackgroundEffectTitle(_ effect: PatchgramChatBackgroundEffect) -> String {
    switch effect {
    case .snow:
        return patchgramLocalized("Snow")
    case .rain:
        return patchgramLocalized("Rain")
    case .sakura:
        return patchgramLocalized("Sakura")
    case .leaves:
        return patchgramLocalized("Leaves")
    }
}

private enum PatchgramAppearanceEntryTag: ItemListItemTag, Equatable {
    case badTripMode
    case allChatsTitle
    case recentChatsMode
    case recordingInput
    case roundVideoHD
    case tabBarNotifications
    case chatsTabIcon
    case settingsTabIcon
    case voiceOrigin
    case roundVideoOrigin

    func isEqual(to other: ItemListItemTag) -> Bool {
        guard let other = other as? PatchgramAppearanceEntryTag else {
            return false
        }
        return self == other
    }
}

private enum PatchgramAppearanceSection: Int32 {
    case design
    case stickersAndEmojis
    case tabs
    case folders
    case recentChats
    case buttons
    case chatSwipes
    case channels
    case pullToNext
    case customBackground
    case suggestReaction
    case stickerSize
    case roundVideoCamera
    case roundVideos
    // Round Videos & Voice Messages compares rows by section first, so these stay in display order.
    case voiceEffects
    case autoTune
    case voiceSoundcheck
    case voiceOrigin
    case playback
    case gallery
    case ads
    case names
    case paidVisuals
    case patchgram
    case concepts
}

private enum PatchgramAppearanceEntry: ItemListNodeEntry {
    case oldDesign(Bool, Bool)
    case footer
    case stickersAndEmojisHeader
    case stickersAndEmojis
    case chatsAndChannels
    case customizeMoney
    case disableCustomBackground(Bool)
    case chatAvatarOnlineIndicator(Bool)
    case designsHeader
    case newProfileDesign
    case tabsHeader
    case tabsPreview(PatchgramTabsPreviewState)
    case showContactsTab(Bool, PatchgramTabIconStyle)
    case showCallsTab(Bool, PatchgramTabIconStyle)
    case showNewsTab(Bool, PatchgramTabIconStyle)
    case chatsTabIcon(PatchgramTabIconStyle)
    case settingsTabIcon(PatchgramTabIconStyle)
    case showTabNames(Bool)
    case wideTabBar(Bool)
    case tabBarNotifications(Bool, Bool)
    case duoChatListBesideChats(Bool)
    case foldersHeader
    case foldersPreview(PatchgramFoldersPreviewState)
    case foldersAtBottom(Bool)
    case hideAllChats(Bool)
    case smallerFolderSpacing(Bool)
    case allChatsTitle(PatchgramAllChatsTitle)
    case openLastFolder(Bool)
    case folderBadge(Bool)
    case recentChatsHeader
    case recentChatsPreview(PatchgramRecentChatsSettings)
    case recentChatsEnabled(Bool)
    case recentChatsMode(PatchgramRecentChatsMode)
    case recentChatsBottom(Bool)
    case recentChatsArchive(Bool)
    case recentChatsTypes(Int32, Bool)
    case recentChatsBadges(Int32, Bool)
    case chatSwipesHeader
    case compactChatList(Bool)
    case unlimitedPinnedChats(Bool)
    case unlimitedPinnedChatsInfo
    case chatLinksEnabled(Bool)
    case multipanel
    case chatListSwipeOptions(Bool)
    case swipeToDeleteChat(value: Bool, enabled: Bool)
    case suggestReactionHeader
    case hideReactions(Bool)
    case doubleTapReactions(Bool, enabled: Bool)
    case tripleTapReactions(Bool, enabled: Bool)
    case tripleTapReaction(MessageReaction.Reaction, AvailableReactions)
    case suggestReactionPreview(PresentationData, TelegramUser, [MessageReaction.Reaction], AvailableReactions?)
    case suggestReactionHide(Bool, Bool)
    case serverSuggestedReactions(Bool)
    case suggestReactionInfo
    case channelsHeader
    case disableWelcomeMessage(Bool)
    case disableChannelJoinedMessage(Bool)
    case disableSimilarChannels(Bool)
    case buttonsHeader
    case settingsMenu
    case stickerSizeHeader
    case stickerSize(PresentationTheme, Int32)
    case stickerTimestamp(Bool)
    case roundVideoSelectCamera(Bool)
    case roundVideoRearCamera(value: Bool, enabled: Bool)
    case roundVideoKeepMusic(Bool)
    case roundVideoRecordingInput(MediaRecordingInput, String?, String?)
    case roundVideoForce60FPS(Bool)
    case roundVideoHD(Bool)
    case rememberVoicePlayback(Bool)
    case rememberVoicePlaybackInfo
    case roundVideoForce05Zoom(Bool)
    case roundVideoCustomPitch(Bool)
    case roundVideoCustomPitchValue(PresentationTheme, Int32)
    case roundVideoPitchInfo
    case voiceEffectsHeader
    case voiceSoundcheck(Bool)
    case voiceSoundcheckInfo
    case autoTune(Bool)
    case autoTuneKey(Int32)
    case autoTuneScale(Int32)
    case autoTuneStrength(PresentationTheme, Int32)
    case autoTuneInfo
    case voiceOriginHeader
    case showVoiceOrigin(Bool)
    case spoofVoiceOrigin(String)
    case spoofRoundVideoOrigin(String)
    case galleryHeader
    case galleryCamera(Bool)
    case galleryCameraPreview(value: Bool, enabled: Bool)
    case pullToNextHeader
    case pullToNextChannel(Bool)
    case pullToNextTopic(Bool)
    case adsHeader
    case disableAds(Bool)
    case disableProxySponsor(Bool)
    case namesHeader
    case fixInvisibleName(Bool)
    case rankColors
    case paidVisualsHeader
    case disableAllPaidVisuals(Bool, Int32, Bool)
    case paidVisualsFooter
    case patchgramHeader
    case disableVisualBadge(Bool)
    case disableBadgeEffect(Bool)
    case myBadges
    case conceptsHeader
    case badTripMode(Bool)
    case redo3DEnabled(Bool, Bool)
    case blackHoleDeletion(Bool)
    case chatSnowfall(Bool, PatchgramChatBackgroundEffect)

    var section: ItemListSectionId {
        switch self {
        case .autoTune, .autoTuneKey, .autoTuneScale, .autoTuneStrength, .autoTuneInfo:
            return PatchgramAppearanceSection.autoTune.rawValue
        case .stickersAndEmojisHeader, .stickersAndEmojis, .settingsMenu, .chatsAndChannels, .customizeMoney:
            return PatchgramAppearanceSection.stickersAndEmojis.rawValue
        case .disableCustomBackground, .chatSnowfall, .chatAvatarOnlineIndicator, .chatLinksEnabled, .multipanel:
            return PatchgramAppearanceSection.customBackground.rawValue
        case .designsHeader, .newProfileDesign, .oldDesign, .footer:
            return PatchgramAppearanceSection.design.rawValue
        case .tabsHeader, .tabsPreview, .showContactsTab, .showCallsTab, .showNewsTab, .chatsTabIcon, .settingsTabIcon, .showTabNames, .wideTabBar, .tabBarNotifications:
            return PatchgramAppearanceSection.tabs.rawValue
        case .foldersHeader, .foldersPreview, .foldersAtBottom, .hideAllChats, .smallerFolderSpacing, .allChatsTitle, .openLastFolder, .folderBadge:
            return PatchgramAppearanceSection.folders.rawValue
        case .recentChatsHeader, .recentChatsPreview, .recentChatsEnabled, .recentChatsMode, .recentChatsBottom, .recentChatsArchive, .recentChatsTypes, .recentChatsBadges:
            return PatchgramAppearanceSection.recentChats.rawValue
        case .chatSwipesHeader, .compactChatList, .chatListSwipeOptions, .swipeToDeleteChat, .duoChatListBesideChats, .unlimitedPinnedChats, .unlimitedPinnedChatsInfo:
            return PatchgramAppearanceSection.chatSwipes.rawValue
        case .suggestReactionHeader, .hideReactions, .doubleTapReactions, .tripleTapReactions, .tripleTapReaction, .suggestReactionPreview, .suggestReactionHide, .serverSuggestedReactions, .suggestReactionInfo:
            return PatchgramAppearanceSection.suggestReaction.rawValue
        case .channelsHeader, .disableWelcomeMessage, .disableChannelJoinedMessage, .disableSimilarChannels:
            return PatchgramAppearanceSection.channels.rawValue
        case .buttonsHeader:
            return PatchgramAppearanceSection.buttons.rawValue
        case .stickerSizeHeader, .stickerSize, .stickerTimestamp:
            return PatchgramAppearanceSection.stickerSize.rawValue
        case .roundVideoSelectCamera, .roundVideoRearCamera, .roundVideoForce60FPS, .roundVideoHD, .roundVideoForce05Zoom:
            return PatchgramAppearanceSection.roundVideoCamera.rawValue
        case .voiceOriginHeader, .showVoiceOrigin, .spoofVoiceOrigin, .spoofRoundVideoOrigin:
            return PatchgramAppearanceSection.voiceOrigin.rawValue
        case .roundVideoKeepMusic, .roundVideoRecordingInput, .rememberVoicePlayback, .rememberVoicePlaybackInfo:
            return PatchgramAppearanceSection.roundVideos.rawValue
        case .voiceEffectsHeader, .roundVideoCustomPitch, .roundVideoCustomPitchValue, .roundVideoPitchInfo:
            return PatchgramAppearanceSection.voiceEffects.rawValue
        case .voiceSoundcheck, .voiceSoundcheckInfo:
            return PatchgramAppearanceSection.voiceSoundcheck.rawValue
        case .galleryHeader, .galleryCamera, .galleryCameraPreview:
            return PatchgramAppearanceSection.gallery.rawValue
        case .pullToNextHeader, .pullToNextChannel, .pullToNextTopic:
            return PatchgramAppearanceSection.pullToNext.rawValue
        case .adsHeader, .disableAds, .disableProxySponsor:
            return PatchgramAppearanceSection.ads.rawValue
        case .namesHeader, .fixInvisibleName, .rankColors:
            return PatchgramAppearanceSection.names.rawValue
        case .paidVisualsHeader, .disableAllPaidVisuals, .paidVisualsFooter:
            return PatchgramAppearanceSection.paidVisuals.rawValue
        case .conceptsHeader, .badTripMode, .redo3DEnabled, .blackHoleDeletion:
            return PatchgramAppearanceSection.concepts.rawValue
        case .patchgramHeader, .disableVisualBadge, .disableBadgeEffect, .myBadges:
            return PatchgramAppearanceSection.patchgram.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        // Round Videos & Voice Messages, in display order: camera 45-49, recording 50-53,
        // voice effects 69-82, hear yourself 87-88, voice origin 90-92.
        case .voiceEffectsHeader: return 69
        case .autoTune: return 73
        case .autoTuneKey: return 74
        case .autoTuneScale: return 75
        case .autoTuneStrength: return 81
        case .autoTuneInfo: return 82
        case .voiceSoundcheck: return 87
        case .voiceSoundcheckInfo: return 88
        case .stickersAndEmojisHeader: return 84
        case .stickersAndEmojis: return 85
        case .chatsAndChannels: return 93
        case .customizeMoney: return 95
        case .disableCustomBackground: return 94
        case .chatAvatarOnlineIndicator: return 120
        case .chatLinksEnabled: return 121
        case .multipanel: return 127
        case .chatsTabIcon: return 128
        case .settingsTabIcon: return 129
        case .oldDesign:
            return 0
        case .footer:
            return 1
        case .tabsHeader:
            return 2
        case .tabsPreview:
            return 3
        case .showContactsTab:
            return 5
        case .showCallsTab:
            return 6
        case .showNewsTab:
            return 7
        case .showTabNames:
            return 8
        case .wideTabBar:
            return 9
        case .tabBarNotifications:
            return 10
        case .duoChatListBesideChats: return 112
        case .foldersHeader:
            return 11
        case .foldersPreview:
            return 12
        case .foldersAtBottom:
            return 13
        case .hideAllChats:
            return 14
        case .smallerFolderSpacing:
            return 15
        case .allChatsTitle:
            return 16
        case .openLastFolder:
            return 17
        case .folderBadge:
            return 18
        case .recentChatsHeader: return 19
        case .recentChatsPreview: return 20
        case .recentChatsEnabled: return 21
        case .recentChatsBottom: return 22
        case .recentChatsArchive: return 23
        case .recentChatsTypes: return 24
        case .recentChatsBadges: return 25
        case .recentChatsMode: return 122
        case .chatSwipesHeader: return 26
        case .compactChatList: return 83
        case .unlimitedPinnedChats: return 123
        case .unlimitedPinnedChatsInfo: return 124
        case .chatListSwipeOptions: return 27
        case .swipeToDeleteChat: return 28
        case .suggestReactionHeader:
            return 29
        case .hideReactions:
            return 30
        case .doubleTapReactions:
            return 31
        case .tripleTapReactions: return 125
        case .tripleTapReaction: return 126
        case .suggestReactionPreview:
            return 32
        case .suggestReactionHide:
            return 33
        case .suggestReactionInfo:
            return 34
        case .channelsHeader:
            return 35
        case .disableWelcomeMessage:
            return 36
        case .disableChannelJoinedMessage:
            return 37
        case .disableSimilarChannels:
            return 38
        case .buttonsHeader:
            return 39
        case .settingsMenu:
            return 86
        case .stickerSizeHeader:
            return 41
        case .stickerSize:
            return 42
        case .stickerTimestamp:
            return 43
        case .roundVideoSelectCamera:
            return 45
        case .roundVideoRearCamera:
            return 46
        case .roundVideoHD:
            return 47
        case .roundVideoForce60FPS:
            return 48
        case .roundVideoForce05Zoom:
            return 49
        case .roundVideoKeepMusic:
            return 50
        case .roundVideoRecordingInput:
            return 51
        case .roundVideoCustomPitch:
            return 70
        case .roundVideoCustomPitchValue:
            return 71
        case .conceptsHeader: return 100
        case .badTripMode: return 101
        case .redo3DEnabled: return 102
        case .blackHoleDeletion: return 110
        case .chatSnowfall: return 114
        case .rememberVoicePlayback: return 52
        case .rememberVoicePlaybackInfo: return 53
        case .voiceOriginHeader: return 90
        case .showVoiceOrigin: return 91
        case .spoofVoiceOrigin: return 92
        case .spoofRoundVideoOrigin: return 93
        case .roundVideoPitchInfo:
            return 72
        case .galleryHeader:
            return 55
        case .galleryCamera:
            return 56
        case .galleryCameraPreview:
            return 57
        case .pullToNextHeader:
            return 58
        case .pullToNextChannel:
            return 59
        case .pullToNextTopic:
            return 60
        case .adsHeader:
            return 61
        case .disableAds:
            return 62
        case .disableProxySponsor:
            return 63
        case .namesHeader:
            return 64
        case .fixInvisibleName:
            return 65
        case .rankColors:
            return 66
        case .paidVisualsHeader:
            return 67
        case .disableAllPaidVisuals:
            return 68
        case .paidVisualsFooter:
            return 76
        case .patchgramHeader:
            return 77
        case .disableVisualBadge:
            return 78
        case .disableBadgeEffect:
            return 79
        case .myBadges:
            return 80
        case .serverSuggestedReactions:
            return 113
        case .designsHeader:
            return -2
        case .newProfileDesign:
            return -1
        }
    }

    // Stable ids are append-only; "Telegram's suggestions" sorts between "Hide Suggested" (33) and the
    // reorder hint (34), the triple-tap rows right under "Double-Tap Reactions" (31).
    private var sortIndex: Int32 {
        switch self {
        case .stickersAndEmojisHeader: return 0
        case .chatsAndChannels: return 1 * 4
        case .stickersAndEmojis: return 2 * 4
        case .customizeMoney: return 3 * 4
        case .settingsMenu: return 4 * 4
        case .serverSuggestedReactions: return 33 * 4 + 2
        case .tripleTapReactions: return 31 * 4 + 1
        case .tripleTapReaction: return 31 * 4 + 2
        // Right under the News Tab switch (7).
        case .chatsTabIcon: return 7 * 4 + 1
        case .settingsTabIcon: return 7 * 4 + 2
        // Right under the Recent Chats switch (21).
        case .recentChatsMode: return 21 * 4 + 2
        default: return self.stableId * 4
        }
    }

    static func <(lhs: PatchgramAppearanceEntry, rhs: PatchgramAppearanceEntry) -> Bool {
        if lhs.section != rhs.section {
            return lhs.section < rhs.section
        }
        return lhs.sortIndex < rhs.sortIndex
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramAppearanceArguments
        switch self {
        case let .autoTune(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramAutotune", theme: presentationData.theme), title: patchgramLocalized("Autotune"), value: value, sectionId: self.section, style: .blocks, updated: arguments.autoTune.updateEnabled)
        case let .autoTuneKey(value):
            return PatchgramValueSliderItem(theme: presentationData.theme, title: patchgramLocalized("Autotune key"), value: value, range: 0.0 ... 11.0, formatValue: { patchgramAutoTuneKeyTitles[Int(min(11, max(0, $0)))] }, discreteTitles: patchgramAutoTuneKeyTitles, sectionId: self.section, updated: arguments.autoTune.updateKey)
        case let .autoTuneScale(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Autotune scale"), label: patchgramLocalized(patchgramAutoTuneScaleTitles[Int(min(2, max(0, value)))]), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.autoTune.presentScalePicker(value)
            }, tag: PatchgramAutoTuneEntryTag.scale)
        case let .autoTuneStrength(theme, value):
            return PatchgramValueSliderItem(theme: theme, title: patchgramLocalized("Autotune strength"), value: value, range: 0.0 ... 100.0, formatValue: { "\($0)%" }, sectionId: self.section, updated: arguments.autoTune.updateStrength)
        case .autoTuneInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Tunes your voice to the selected key and scale after custom pitch. At 100%, notes snap fully to the scale.")), sectionId: self.section)
        case .stickersAndEmojisHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("OTHER"), sectionId: self.section)
        case .stickersAndEmojis:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramEmoji", theme: presentationData.theme), title: patchgramLocalized("Stickers & Emojis & Keyboard"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openStickersAndEmojis()
            })
        case .customizeMoney:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMoneyNotifications", theme: presentationData.theme), title: patchgramLocalized("Customize Money"), label: "", sectionId: self.section, style: .blocks, action: arguments.openCustomizeMoney)
        case .chatsAndChannels:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramMenuIcon("PatchgramMenuMessages", theme: presentationData.theme), title: patchgramLocalized("Chats & Channels"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openChatsAndChannels()
            })
        case let .disableCustomBackground(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramCustomBackground", theme: presentationData.theme, contentScale: 0.72), title: patchgramLocalized("Disable Custom Background"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                PatchgramRuntime.disableCustomBackground = value
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { $0.withUpdatedDisableCustomBackground(value) }).start()
            })
        case .multipanel:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("Chat/Context Menu/Customize", theme: presentationData.theme), title: patchgramLocalized("Multipanel"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openMultipanel()
            })
        case let .chatLinksEnabled(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramChatLink", theme: presentationData.theme), title: patchgramLocalized("Chat Links"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { settings in
                    var settings = settings
                    settings.chatLinksEnabled = value
                    return settings
                }).startStandalone()
            }, exampleAction: {
                arguments.openUsageExample(.chatLinks)
            }, exampleAccessibilityLabel: patchgramLocalized("Show example usage"))
        case let .chatAvatarOnlineIndicator(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon(systemName: "person.crop.circle.badge", theme: presentationData.theme), title: patchgramLocalized("Online Indicator on Avatars"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                PatchgramRuntime.chatAvatarOnlineIndicator = value
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { $0.withUpdatedChatAvatarOnlineIndicator(value) }).start()
            })
        case let .oldDesign(value, enabled):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: value ? .legacy : .glass, icon: patchgramSettingsIcon("PatchgramOldDesign", theme: presentationData.theme), title: patchgramLocalized("Old Design"), value: value, enabled: enabled, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateUseOldDesign(value)
            })
        case .footer:
            var footerText = patchgramLocalized("Replaces navigation bars, the main tab bar, buttons, sheets and glass controls with the Telegram 12.0 interface.")
            if !PatchgramDesign.isOldDesignAvailable {
                footerText += " " + patchgramLocalized("Not available on iPhone Duo.")
            }
            return ItemListTextItem(presentationData: presentationData, text: .plain(footerText), sectionId: self.section)
        case .designsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("DESIGNS"), sectionId: self.section)
        case .newProfileDesign:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramProfileDesign", theme: presentationData.theme), title: patchgramLocalized("New Design"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openNewDesign()
            })
        case .tabsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("TABS"), sectionId: self.section)
        case let .tabsPreview(state):
            return PatchgramTabsPreviewItem(context: arguments.context, presentationData: presentationData, state: state, sectionId: self.section)
        case let .showContactsTab(value, iconStyle):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramAccounts", theme: presentationData.theme), title: patchgramLocalized("Contacts Tab"), value: value, enabled: true, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateShowContactsTab(value)
            }, selectionLabel: patchgramTabIconStyleTitle(iconStyle), selectionAccessibilityLabel: patchgramLocalized("Tab Icon"), selectionAction: { sourceView in
                arguments.presentTabIconPicker(.contacts, iconStyle, sourceView)
            })
        case let .showCallsTab(value, iconStyle):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramPhone", theme: presentationData.theme), title: patchgramLocalized("Calls Tab"), value: value, enabled: true, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateShowCallsTab(value)
            }, selectionLabel: patchgramTabIconStyleTitle(iconStyle), selectionAccessibilityLabel: patchgramLocalized("Tab Icon"), selectionAction: { sourceView in
                arguments.presentTabIconPicker(.calls, iconStyle, sourceView)
            })
        case let .showNewsTab(value, iconStyle):
            // An outline of the News tab's own icon (the tab itself keeps the filled one).
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramNewsOutline", theme: presentationData.theme), title: patchgramLocalized("News Tab"), value: value, enabled: true, sectionId: self.section, style: .blocks, updated: { value in
                PatchgramTabBar.showNewsTab = value
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { $0.withUpdatedShowNewsTab(value) }).start()
            }, selectionLabel: patchgramTabIconStyleTitle(iconStyle), selectionAccessibilityLabel: patchgramLocalized("Tab Icon"), selectionAction: { sourceView in
                arguments.presentTabIconPicker(.news, iconStyle, sourceView)
            })
        case let .chatsTabIcon(iconStyle):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMessage", theme: presentationData.theme), title: patchgramLocalized("Chats Tab"), label: patchgramTabIconStyleTitle(iconStyle), sectionId: self.section, style: .blocks, action: {
                arguments.presentTabIconPicker(.chats, iconStyle, nil)
            }, tag: PatchgramAppearanceEntryTag.chatsTabIcon)
        case let .settingsTabIcon(iconStyle):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMenuSettings", theme: presentationData.theme), title: patchgramLocalized("Settings Tab"), label: patchgramTabIconStyleTitle(iconStyle), sectionId: self.section, style: .blocks, action: {
                arguments.presentTabIconPicker(.settings, iconStyle, nil)
            }, tag: PatchgramAppearanceEntryTag.settingsTabIcon)
        case let .showTabNames(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramText", theme: presentationData.theme), title: patchgramLocalized("Tab Names"), value: value, enabled: true, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateShowTabNames(value)
            })
        case let .wideTabBar(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramSpace", theme: presentationData.theme), title: patchgramLocalized("Wide Tab bar"), value: value, enabled: true, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateWideTabBar(value)
            })
        case let .tabBarNotifications(chats, settings):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramNotify", theme: presentationData.theme), title: patchgramLocalized("Notifications Badge"), label: patchgramTabBarNotificationsLabel(chats: chats, settings: settings), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentTabBarNotificationsPicker(chats, settings)
            }, tag: PatchgramAppearanceEntryTag.tabBarNotifications)
        case let .duoChatListBesideChats(value):
            let icon = UIImage(systemName: "sidebar.left").flatMap { generateTintedImage(image: $0, color: presentationData.theme.list.itemPrimaryTextColor) }
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: icon, title: patchgramLocalized("Chat List Beside Chats"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { $0.withUpdatedDuoChatListBesideChats(value) }).start()
            })
        case .foldersHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("CHAT FOLDERS"), sectionId: self.section)
        case let .foldersPreview(state):
            return PatchgramFoldersPreviewItem(context: arguments.context, presentationData: presentationData, state: state, sectionId: self.section)
        case let .foldersAtBottom(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramArrowDown", theme: presentationData.theme), title: patchgramLocalized("Folders at Bottom"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateFoldersAtBottom(value)
            })
        case let .hideAllChats(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramStoryHide", theme: presentationData.theme), title: patchgramLocalized("Hide \"All Chats\""), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateHideAllChats(value)
            })
        case let .smallerFolderSpacing(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramSpace", theme: presentationData.theme), title: patchgramLocalized("Smaller spacing"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateSmallerFolderSpacing(value)
            })
        case let .allChatsTitle(value):
            let label: String
            switch value {
            case .automatic:
                label = patchgramLocalized("Default")
            case .short:
                label = patchgramLocalized("All")
            case .long:
                label = patchgramLocalized("All Chats")
            }
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramText", theme: presentationData.theme), title: patchgramLocalized("\"All Chats\" title"), label: label, sectionId: self.section, style: .blocks, action: {
                arguments.presentAllChatsTitlePicker(value)
            }, tag: PatchgramAppearanceEntryTag.allChatsTitle)
        case let .openLastFolder(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramFolder", theme: presentationData.theme), title: patchgramLocalized("Open Last Folder"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateOpenLastFolder(value)
            })
        case let .folderBadge(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramNotify", theme: presentationData.theme), title: patchgramLocalized("Notifications Badge"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateFolderBadge(value)
            })
        case .recentChatsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("RECENT CHATS"), sectionId: self.section)
        case let .recentChatsPreview(settings):
            return PatchgramRecentChatsPreviewItem(context: arguments.context, presentationData: presentationData, settings: settings, sectionId: self.section)
        case let .recentChatsEnabled(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramClock", theme: presentationData.theme), title: patchgramLocalized("Recent Chats"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { arguments.updateRecentChats(0, $0 ? 1 : 0) })
        case let .recentChatsMode(value):
            let label: String
            switch value {
            case .visited:
                label = patchgramLocalized("Recently Opened")
            case .messages:
                label = patchgramLocalized("Recent Messages")
            }
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramRecentChatsMode", theme: presentationData.theme), title: patchgramLocalized("Mode"), label: label, sectionId: self.section, style: .blocks, action: {
                arguments.presentRecentChatsModePicker(value)
            }, tag: PatchgramAppearanceEntryTag.recentChatsMode)
        case let .recentChatsBottom(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramArrowDown", theme: presentationData.theme), title: patchgramLocalized("Chats at Bottom"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { arguments.updateRecentChats(1, $0 ? 1 : 0) })
        case let .recentChatsArchive(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramArchive", theme: presentationData.theme), title: patchgramLocalized("Include Archive"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { arguments.updateRecentChats(2, $0 ? 1 : 0) })
        case let .recentChatsTypes(mask, expanded), let .recentChatsBadges(mask, expanded):
            let isTypes: Bool
            if case .recentChatsTypes = self { isTypes = true } else { isTypes = false }
            let names = isTypes ? ["Personal Chats", "Groups", "Channels", "Bots", "Topics"] : ["New Messages", "Mentions", "Reactions", "Online", "Video Chats"]
            let field = isTypes ? 3 : 4
            return ItemListExpandableSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon(isTypes ? "PatchgramText" : "PatchgramNotify", theme: presentationData.theme), title: patchgramLocalized(isTypes ? "Types Chat" : "Tags and Reactions"), value: mask != 0, isExpanded: expanded, subItems: names.enumerated().map { index, name in
                ItemListExpandableSwitchItem.SubItem(id: index, title: patchgramLocalized(name), isSelected: mask & (1 << index) != 0, isEnabled: !isTypes || mask != (1 << index))
            }, enableInteractiveChanges: !isTypes, showsSwitch: !isTypes, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                guard !isTypes else { return }
                arguments.updateRecentChats(field, value ? 31 : 0)
            }, selectAction: { arguments.toggleRecentExpansion(isTypes ? 1 : 2) }, subAction: { subItem in
                guard let index = subItem.id.base as? Int else { return }
                let updatedMask = mask ^ (1 << index)
                guard !isTypes || updatedMask != 0 else { return }
                arguments.updateRecentChats(field, updatedMask)
            })
        case .chatSwipesHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("CHAT LIST"), sectionId: self.section)
        case let .compactChatList(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramCompact", theme: presentationData.theme), title: patchgramLocalized("Compact Chat List"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                PatchgramRuntime.compactChatList = value
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { settings in
                    var settings = settings
                    settings.compactChatList = value
                    return settings
                }).start()
            })
        case let .unlimitedPinnedChats(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("Chat/Context Menu/Pin", theme: presentationData.theme), title: patchgramLocalized("Unlimited Pinned Chats"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                PatchgramRuntime.unlimitedPinnedChats = value
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { settings in
                    var settings = settings
                    settings.unlimitedPinnedChats = value
                    return settings
                }).start()
            })
        case .unlimitedPinnedChatsInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Chats pinned beyond Telegram's limit stay pinned on this device only and are lost when you log out.")), sectionId: self.section)
        case let .chatListSwipeOptions(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("Chat/Context Menu/Reply", theme: presentationData.theme), title: patchgramLocalized("Chat List Swipe Options"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                PatchgramRuntime.chatListSwipeOptions = value
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { $0.withUpdatedChatListSwipeOptions(value) }).start()
            })
        case let .swipeToDeleteChat(value, enabled):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramTrash", theme: presentationData.theme), title: patchgramLocalized("Swipe to Delete Chat"), value: value, enabled: enabled, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                PatchgramRuntime.swipeToDeleteChat = value
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { $0.withUpdatedSwipeToDeleteChat(value) }).start()
            })
        case let .doubleTapReactions(value, enabled):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("Chat/NavigateToReactions", theme: presentationData.theme), title: patchgramLocalized("Double-Tap Reactions"), value: value, enabled: enabled, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                PatchgramRuntime.doubleTapReactions = value
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { $0.withUpdatedDoubleTapReactions(value) }).start()
            })
        case let .tripleTapReactions(value, enabled):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon(systemName: "hand.tap", theme: presentationData.theme), title: patchgramLocalized("Triple-Tap Reaction"), value: value, enabled: enabled, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                PatchgramRuntime.tripleTapReactions = value
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { $0.withUpdatedTripleTapReactions(value) }).start()
            })
        case let .tripleTapReaction(reaction, availableReactions):
            // Not the SF Symbol face.smiling: iOS 27 draws that one filled.
            return ItemListReactionItem(context: arguments.context, presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("RichText/ToolEmoji", theme: presentationData.theme), title: patchgramLocalized("Reaction for Triple Tap"), reaction: reaction, availableReactions: availableReactions, sectionId: self.section, style: .blocks, action: {
                arguments.selectTripleTapReaction()
            })
        case .suggestReactionHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("REACTIONS"), sectionId: self.section)
        case let .hideReactions(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramStoryHide", theme: presentationData.theme), title: patchgramLocalized("Hide Reactions"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                PatchgramRuntime.hideReactions = value
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { $0.withUpdatedHideReactions(value) }).start()
            })
        case .channelsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramApplyLowercaseMode(patchgramLocalized("Channels").uppercased()), sectionId: self.section)
        case let .disableWelcomeMessage(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramWelcome", theme: presentationData.theme), title: patchgramLocalized("Disable Welcome Message"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                PatchgramRuntime.disableWelcomeMessage = value
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { $0.withUpdatedDisableWelcomeMessage(value) }).start()
            })
        case let .disableChannelJoinedMessage(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramChannel", theme: presentationData.theme), title: patchgramLocalized("Disable Join Message"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                PatchgramRuntime.disableChannelJoinedMessage = value
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { $0.withUpdatedDisableChannelJoinedMessage(value) }).start()
            })
        case let .disableSimilarChannels(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramList", theme: presentationData.theme), title: patchgramLocalized("Disable Similar Channels"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                PatchgramRuntime.disableSimilarChannels = value
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { $0.withUpdatedDisableSimilarChannels(value) }).start()
            })
        case .buttonsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("BUTTONS"), sectionId: self.section)
        case .settingsMenu:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMenuSettings", theme: presentationData.theme), title: patchgramLocalized("Settings Menu"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openSettingsMenu()
            })
        case let .suggestReactionPreview(data, author, reactions, availableReactions):
            return PatchgramSuggestReactionPreviewItem(
                context: arguments.context,
                presentationData: presentationData,
                componentTheme: data.theme,
                wallpaper: data.chatWallpaper,
                chatFontSize: data.chatFontSize,
                chatBubbleCorners: data.chatBubbleCorners,
                dateTimeFormat: data.dateTimeFormat,
                nameDisplayOrder: data.nameDisplayOrder,
                strings: data.strings,
                author: author,
                reactions: reactions,
                availableReactions: availableReactions,
                selectReaction: { index, sourceView in
                    arguments.selectSuggestedReaction(index, sourceView)
                },
                moveReaction: { fromIndex, toIndex in
                    arguments.moveSuggestedReaction(fromIndex, toIndex)
                },
                sectionId: self.section
            )
        case let .suggestReactionHide(value, enabled):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramStoryHide", theme: presentationData.theme), title: patchgramLocalized("Hide Suggested"), value: value, enabled: enabled, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateHideSuggestedReactions(value)
            })
        case let .serverSuggestedReactions(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramServer", theme: presentationData.theme), title: patchgramLocalized("Telegram's suggestions"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateServerSuggestedReactions(value)
            })
        case .suggestReactionInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Tap to replace, hold to reorder.")), sectionId: self.section)
        case .stickerSizeHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("STICKERS AND EMOJI SIZE"), sectionId: self.section)
        case let .stickerSize(theme, value):
            return PatchgramValueSliderItem(theme: theme, title: patchgramLocalized("Size"), value: value, range: 0.0 ... 100.0, formatValue: { "\($0)%" }, sectionId: self.section, updated: arguments.updateStickerSize)
        case let .stickerTimestamp(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramClock", theme: presentationData.theme), title: patchgramLocalized("Show timestamp"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateStickerTimestamp(value)
            })
        case let .roundVideoSelectCamera(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramSelectCamera", theme: presentationData.theme), title: patchgramLocalized("Select Camera"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateRoundVideoSelectCamera(value)
            })
        case let .roundVideoRearCamera(value, enabled):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramCamera", theme: presentationData.theme), title: patchgramLocalized("Start with Rear Camera"), value: value, enabled: enabled, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateRoundVideoRearCamera(value)
            })
        case let .rememberVoicePlayback(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMic", theme: presentationData.theme), title: patchgramLocalized("Remember playback position"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateRememberVoicePlayback)
        case .rememberVoicePlaybackInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Resume voice messages and round videos where you left off. The saved position is cleared when the file is removed from the cache.")), sectionId: self.section)
        case let .roundVideoHD(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramHD", theme: presentationData.theme), title: patchgramLocalized("Round Video in HD"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateRoundVideoHD(value)
            }, tag: PatchgramAppearanceEntryTag.roundVideoHD)
        case let .roundVideoForce60FPS(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramCamera", theme: presentationData.theme), title: patchgramLocalized("Force 60 FPS"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateRoundVideoForce60FPS(value)
            })
        case let .roundVideoForce05Zoom(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramCamera", theme: presentationData.theme), title: patchgramLocalized("Force x0.5"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateRoundVideoForce05Zoom(value)
            })
        case let .roundVideoKeepMusic(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMusic", theme: presentationData.theme), title: patchgramLocalized("Keep music playing"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateRoundVideoKeepMusic(value)
            })
        case let .roundVideoRecordingInput(value, deviceId, deviceName):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMic", theme: presentationData.theme), title: patchgramLocalized("Recording microphone"), label: patchgramRecordingInputTitle(value, deviceName: deviceName), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentRecordingInputPicker(value, deviceId, deviceName)
            }, tag: PatchgramAppearanceEntryTag.recordingInput)
        case let .roundVideoCustomPitch(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramAutotune", theme: presentationData.theme), title: patchgramLocalized("Custom pitch"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateCustomVoicePitchEnabled)
        case let .roundVideoCustomPitchValue(theme, value):
            return PatchgramValueSliderItem(theme: theme, title: patchgramLocalized("Pitch"), value: value, range: -10.0 ... 10.0, formatValue: patchgramFormatPitchValue, sectionId: self.section, updated: { newValue in
                arguments.updateVoicePitch(newValue)
            })
        case .voiceOriginHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("VOICE ORIGIN"), sectionId: self.section)
        case .voiceEffectsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("VOICE EFFECTS"), sectionId: self.section)
        case let .voiceSoundcheck(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMic", theme: presentationData.theme), title: patchgramLocalized("Hear yourself"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateVoiceSoundcheck(value)
            })
        case .voiceSoundcheckInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Your voice with the effects, live. Best with headphones.")), sectionId: self.section)
        case let .showVoiceOrigin(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramShow", theme: presentationData.theme), title: patchgramLocalized("Show voice origin"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateShowVoiceOrigin)
        case let .spoofVoiceOrigin(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMic", theme: presentationData.theme), title: patchgramLocalized("Spoof voice origin"), label: patchgramLocalized((PatchgramVoiceOrigin(rawValue: value) ?? .off).title), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.selectVoiceOrigin(value)
            }, tag: PatchgramAppearanceEntryTag.voiceOrigin)
        case let .spoofRoundVideoOrigin(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramCamera", theme: presentationData.theme), title: patchgramLocalized("Spoof round video origin"), label: patchgramLocalized((PatchgramRoundVideoSpoof(rawValue: value) ?? .off).title), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.selectRoundVideoOrigin(value)
            }, tag: PatchgramAppearanceEntryTag.roundVideoOrigin)
        case .roundVideoPitchInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Changes your voice pitch in voice messages and round videos.")), sectionId: self.section)
        case .galleryHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("GALLERY"), sectionId: self.section)
        case let .galleryCamera(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramCamera", theme: presentationData.theme), title: patchgramLocalized("Camera in Gallery"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateGalleryCamera(value)
            })
        case let .galleryCameraPreview(value, enabled):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramShow", theme: presentationData.theme), title: patchgramLocalized("Camera Preview in Gallery"), value: value, enabled: enabled, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateGalleryCameraPreview(value)
            })
        case .pullToNextHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("PULL TO NEXT"), sectionId: self.section)
        case let .pullToNextChannel(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramArrowDown", theme: presentationData.theme), title: patchgramLocalized("Pull to Next Unread Channel"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updatePullToNextChannel(value)
            })
        case let .pullToNextTopic(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramList", theme: presentationData.theme), title: patchgramLocalized("Pull to Next Topic"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updatePullToNextTopic(value)
            })
        case .adsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("ADS"), sectionId: self.section)
        case let .disableAds(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramStoryHide", theme: presentationData.theme), title: patchgramLocalized("Disable ads"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateDisableAds(value)
            })
        case let .disableProxySponsor(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramStoryHide", theme: presentationData.theme), title: patchgramLocalized("Disable proxy sponsor"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateDisableProxySponsor(value)
            })
        case .namesHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("NAMES"), sectionId: self.section)
        case let .fixInvisibleName(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramText", theme: presentationData.theme), title: patchgramLocalized("Fix Invisible Name"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateFixInvisibleName(value)
            })
        case .rankColors:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramText", theme: presentationData.theme), title: patchgramLocalized("Rank Colors"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openRankColors()
            })
        case .paidVisualsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("PAID VISUALS"), sectionId: self.section)
        case let .disableAllPaidVisuals(value, mask, expanded):
            let categories = [
                ("Telegram Premium", "Chat/Context Menu/Stars"),
                ("Telegram Business", "PatchgramBusiness"),
                ("Stars and GRAM", "PatchgramMoney"),
                ("Gifts", "PatchgramGifts"),
                ("Rating", "PatchgramRating"),
                ("Custom Verification", "PatchgramCustomVF"),
                ("Money", "PatchgramMoneyNotifications")
            ]
            return ItemListExpandableSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramStoryHide", theme: presentationData.theme), title: patchgramLocalized("Disable Paid Visuals"), value: value, isExpanded: expanded, subItems: categories.enumerated().map { index, category in
                ItemListExpandableSwitchItem.SubItem(id: index, title: patchgramLocalized(category.0), isSelected: mask & (1 << index) != 0, isEnabled: true, icon: patchgramSettingsIcon(category.1, theme: presentationData.theme))
            }, switchEnabled: mask != 0, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateDisableAllPaidVisuals(value)
            }, selectAction: {
                arguments.togglePaidVisualExpansion()
            }, subAction: { subItem in
                guard let index = subItem.id.base as? Int else { return }
                arguments.updatePaidVisualSelection(mask ^ (1 << index))
            })
        case .paidVisualsFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Hides selected paid visuals. Your selection is kept when switched off.")), sectionId: self.section)
        case .conceptsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("OTHER"), sectionId: self.section)
        case let .badTripMode(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramTrip", theme: presentationData.theme), title: patchgramLocalized("Bad Trip Mode"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateBadTripMode, tag: PatchgramAppearanceEntryTag.badTripMode)
        case let .redo3DEnabled(value, available):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramRedo3D", theme: presentationData.theme, contentScale: 0.84), title: patchgramLocalized("3D Redo"), value: value && available, enabled: available, sectionId: self.section, style: .blocks, updated: { value in
                PatchgramRuntime.redo3DEnabled = value
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { $0.withUpdatedRedo3DEnabled(value) }).start()
            })
        case let .blackHoleDeletion(value):
            let icon = UIImage(systemName: "circle.circle.fill").flatMap { generateTintedImage(image: $0, color: presentationData.theme.list.itemPrimaryTextColor) }
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: icon, title: patchgramLocalized("Black Hole"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                PatchgramRuntime.blackHoleDeletion = value
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { $0.withUpdatedBlackHoleDeletion(value) }).start()
            })
        case let .chatSnowfall(value, effect):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramSnowflake", theme: presentationData.theme), title: patchgramLocalized("Background Effects"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { $0.withUpdatedChatSnowfall(value) }).start()
            }, selectionLabel: patchgramChatBackgroundEffectTitle(effect), selectionAccessibilityLabel: patchgramLocalized("Effect Type"), selectionAction: { sourceView in
                arguments.presentChatBackgroundEffectPicker(effect, sourceView)
            })
        case .patchgramHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("PATCHGRAM BADGE"), sectionId: self.section)
        case let .disableVisualBadge(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramVerificationBadge", theme: presentationData.theme), title: patchgramLocalized("Disable Visual Badge"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateDisableVisualBadge(value)
            })
        case let .disableBadgeEffect(value):
            let icon = UIImage(systemName: "sparkles").flatMap { generateTintedImage(image: $0, color: presentationData.theme.list.itemPrimaryTextColor) }
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: icon, title: patchgramLocalized("Disable Badge Effect"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateDisableBadgeEffect(value)
            })
        case .myBadges:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramVerificationBadge", theme: presentationData.theme), title: patchgramLocalized("My Badges"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openMyBadges()
            })

        }
    }
}

private func patchgramAppearanceController(context: AccountContext, recordingSettings: Bool = false, chatsAndChannelsSettings: Bool = false, premiumFocus: PatchgramSettingsFocus? = nil, deepLinkEntry: String? = nil) -> ViewController {
    let deepLinkFocus = deepLinkEntry.map { PatchgramSettingsFocus(targetEntry: $0) }
    var presentSuggestedReactionPickerImpl: ((Int, UIView) -> Void)?
    var pushAppearanceControllerImpl: ((ViewController) -> Void)?
    // "Hear yourself" lives only on the Round Videos & Voice Messages page and only while it is open.
    let voiceSoundcheck: PatchgramVoiceSoundcheck? = recordingSettings ? PatchgramVoiceSoundcheck(audioSession: context.sharedContext.mediaManager.audioSession, effects: PatchgramVoiceSoundcheck.Effects.voiceMessages) : nil
    let voiceSoundcheckActivePromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    // The session applies the "Recording microphone" choice when a recording holder activates, so a
    // change of choice while listening takes the session again to be heard.
    let voiceSoundcheckInputDisposable = MetaDisposable()
    var voiceSoundcheckInputValue: String?
    if let voiceSoundcheck {
        voiceSoundcheckInputDisposable.set((context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.mediaInputSettings])
        |> map { sharedData -> String in
            let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.mediaInputSettings]?.get(MediaInputSettings.self) ?? MediaInputSettings.defaultSettings
            return "\(settings.recordingInput)|\(settings.recordingInputDeviceId ?? "")"
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).startStrict(next: { value in
            // The first value is the choice the page opened with, not a change of it.
            let previous = voiceSoundcheckInputValue
            voiceSoundcheckInputValue = value
            guard previous != nil else {
                return
            }
            // MediaManager hands the new choice to the session from its own subscription to the same
            // value; let that land before the session is taken again.
            Queue.mainQueue().after(0.3) {
                voiceSoundcheck.restart()
            }
        }))
    }
    var getAppearanceNavigationControllerImpl: (() -> NavigationController?)?
    var presentControllerImpl: ((ViewController) -> Void)?
    var findAutoTuneNode: ((PatchgramAutoTuneEntryTag) -> ItemListDisclosureItemNode?)?
    var presentInGlobalOverlayImpl: ((ViewController) -> Void)?
    var findAllChatsTitleNode: (() -> ItemListDisclosureItemNode?)?
    var findRecentChatsModeNode: (() -> ItemListDisclosureItemNode?)?
    var findBadTripNode: (() -> ItemListSwitchItemNode?)?
    var findRecordingInputNodeImpl: (() -> ItemListDisclosureItemNode?)?
    var findTabBarNotificationsNode: (() -> ItemListDisclosureItemNode?)?
    var findTabIconNode: ((PatchgramTab) -> ItemListDisclosureItemNode?)?
    var revertRoundVideoHDSwitchImpl: (() -> Void)?
    var findVoiceOriginNode: (() -> ItemListDisclosureItemNode?)?
    var findRoundVideoOriginNode: (() -> ItemListDisclosureItemNode?)?
    let recordingInputDiscoveryDisposable = MetaDisposable()

    let updateAllChatsTitle: (PatchgramAllChatsTitle) -> Void = { value in
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedAllChatsTitle(value) }).start()
    }

    let paidVisualsExpandedValue = Atomic<Bool>(value: false)
    let paidVisualsExpandedPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    let recentExpanded = Atomic<Int32>(value: 0)
    let recentExpandedPromise = ValuePromise<Int32>(0, ignoreRepeated: true)
    var previousRecentExpansion: Int32?
    var previousPaidVisualsExpansion: Bool?
    let rowReveal = PatchgramRowRevealAnimation()
    let arguments = PatchgramAppearanceArguments(
        autoTune: patchgramAutoTuneArguments(context: context, isCall: false, sourceNode: { findAutoTuneNode?($0) }, presentInGlobalOverlay: { presentInGlobalOverlayImpl?($0) }, presentActionSheet: { presentControllerImpl?($0) }),
        context: context,
        updateRecentChats: { field, value in
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                var settings = settings
                switch field {
                case 0: settings.recentChats.enabled = value != 0
                case 1: settings.recentChats.atBottom = value != 0
                case 2: settings.recentChats.includeArchive = value != 0
                case 3: settings.recentChats.types = value & 31
                case 4: settings.recentChats.badges = value & 31
                default: break
                }
                return settings
            }).start()
        },
        toggleRecentExpansion: { bit in
            recentExpandedPromise.set(recentExpanded.modify { $0 ^ bit })
        },
        selectSuggestedReaction: { index, sourceView in
            presentSuggestedReactionPickerImpl?(index, sourceView)
        },
        moveSuggestedReaction: { fromIndex, toIndex in
            patchgramMoveSuggestedReaction(context: context, fromIndex: fromIndex, toIndex: toIndex)
        },
        updateHideSuggestedReactions: { value in
            PatchgramRuntime.hideSuggestedReactions = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedHideSuggestedReactions(value)
            }).start()
        },
        updateServerSuggestedReactions: { value in
            PatchgramRuntime.serverSuggestedReactions = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedServerSuggestedReactions(value)
            }).start()
        },
        updateUseOldDesign: { value in
            // Chrome picks its renderer when it is made, so the app rebuilds its interface for the
            // new design and comes back to this switch.
            PatchgramDesign.setUseOldDesign(value, reopenUrl: "pg://appearance/old-design")
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedUseOldDesign(value)
            }).startStandalone()
        },
        updateShowContactsTab: { value in
            let _ = updateCallListSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedShowContactsTab(value) }).start()
        },
        updateShowCallsTab: { value in
            let _ = updateCallListSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedShowTab(value) }).start()
        },
        updateShowTabNames: { value in
            PatchgramTabBar.showTabNames = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedShowTabNames(value) }).start()
        },
        updateWideTabBar: { value in
            PatchgramTabBar.wideTabBar = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedWideTabBar(value) }).start()
        },
        presentTabBarNotificationsPicker: { chats, settings in
            let apply: (Bool, Bool) -> Void = { chats, settings in
                PatchgramRuntime.tabBarBadgeChats = chats
                PatchgramRuntime.tabBarBadgeSettings = settings
                let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, {
                    $0.withUpdatedTabBarBadgeChats(chats).withUpdatedTabBarBadgeSettings(settings)
                }).start()
            }
            patchgramPresentSelector(
                context: context,
                sourceNode: findTabBarNotificationsNode?(),
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: presentControllerImpl,
                options: [
                    // Chats and Settings toggle on their own, so they can be held together;
                    // "Disable All" is the absence of both rather than a state beside them.
                    (title: patchgramLocalized("Disable All"), isSelected: !chats && !settings, action: {
                        apply(false, false)
                    }),
                    (title: patchgramLocalized("Chats"), isSelected: chats, action: {
                        apply(!chats, settings)
                    }),
                    (title: patchgramLocalized("Settings"), isSelected: settings, action: {
                        apply(chats, !settings)
                    })
                ]
            )
        },
        openNewDesign: {
            pushAppearanceControllerImpl?(patchgramNewDesignController(context: context))
        },
        updateFoldersAtBottom: { value in
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedFoldersAtBottom(value) }).start()
        },
        updateHideAllChats: { value in
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedHideAllChats(value) }).start()
        },
        updateSmallerFolderSpacing: { value in
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedSmallerFolderSpacing(value) }).start()
        },
        presentAllChatsTitlePicker: { currentValue in
            patchgramPresentSelector(
                context: context,
                sourceNode: findAllChatsTitleNode?(),
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: presentControllerImpl,
                options: [
                    (title: patchgramLocalized("Default"), isSelected: currentValue == .automatic, action: { updateAllChatsTitle(.automatic) }),
                    (title: patchgramLocalized("All"), isSelected: currentValue == .short, action: { updateAllChatsTitle(.short) }),
                    (title: patchgramLocalized("All Chats"), isSelected: currentValue == .long, action: { updateAllChatsTitle(.long) })
                ]
            )
        },
        presentTabIconPicker: { tab, currentValue, sourceView in
            patchgramPresentSelector(
                context: context,
                sourceNode: sourceView == nil ? findTabIconNode?(tab) : nil,
                sourceView: sourceView,
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: presentControllerImpl,
                options: PatchgramTabIconStyle.allCases.map { style in
                    (title: patchgramTabIconStyleTitle(style), isSelected: currentValue == style, action: {
                        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedTabIcon(tab, style) }).start()
                    })
                }
            )
        },
        presentChatBackgroundEffectPicker: { currentValue, sourceView in
            patchgramPresentSelector(
                context: context,
                sourceNode: nil,
                sourceView: sourceView,
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: presentControllerImpl,
                options: PatchgramChatBackgroundEffect.allCases.map { effect in
                    (title: patchgramChatBackgroundEffectTitle(effect), isSelected: currentValue == effect, action: {
                        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedChatBackgroundEffect(effect) }).start()
                    })
                }
            )
        },
        updateOpenLastFolder: { value in
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedOpenLastFolder(value) }).start()
        },
        updateFolderBadge: { value in
            PatchgramRuntime.folderBadge = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedFolderBadge(value) }).start()
        },
        openCustomizeMoney: {
            pushAppearanceControllerImpl?(CustomizeMoneyScreen(context: context))
        },
        openSettingsMenu: {
            pushAppearanceControllerImpl?(patchgramSettingsMenuController(context: context))
        },
        updateStickerSize: { value in
            PatchgramRuntime.stickerSize = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedStickerSize(value) }).start()
        },
        updateStickerTimestamp: { value in
            PatchgramRuntime.stickerTimestamp = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedStickerTimestamp(value) }).start()
        },
        updateRoundVideoRearCamera: { value in
            PatchgramRuntime.roundVideoRearCamera = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedRoundVideoRearCamera(value)
            }).start()
        },
        updateRoundVideoKeepMusic: { value in
            let _ = updateMediaInputSettingsInteractively(accountManager: context.sharedContext.accountManager, {
                $0.withUpdatedPauseMusicOnRecording(!value)
            }).start()
        },
        presentRecordingInputPicker: { currentInput, currentDeviceId, currentDeviceName in
            recordingInputDiscoveryDisposable.set((patchgramAvailableRecordingInputDevices(audioSession: context.sharedContext.mediaManager.audioSession)
            |> timeout(1.0, queue: .mainQueue(), alternate: .single([]))
            |> deliverOnMainQueue).startStrict(next: { devices in
                let selectionOptions = patchgramRecordingInputOptions(devices: devices, currentInput: currentInput, currentDeviceId: currentDeviceId, currentDeviceName: currentDeviceName)
                patchgramPresentSelector(
                    context: context,
                    sourceNode: findRecordingInputNodeImpl?(),
                    presentInGlobalOverlay: presentInGlobalOverlayImpl,
                    presentActionSheet: presentControllerImpl,
                    options: selectionOptions.map { option in
                        let isSelected = currentInput == option.input && (option.input != .device || currentDeviceId == option.deviceId)
                        return (title: option.title, isSelected: isSelected, action: {
                            let _ = updateMediaInputSettingsInteractively(accountManager: context.sharedContext.accountManager, {
                                $0.withUpdatedRecordingInput(option.input, deviceId: option.deviceId, deviceName: option.deviceName)
                            }).start()
                        })
                    }
                )
            }))
        },
        updateRoundVideoSelectCamera: { value in
            PatchgramRuntime.roundVideoSelectCamera = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedRoundVideoSelectCamera(value)
            }).start()
        },
        updateRoundVideoForce60FPS: { value in
            PatchgramRuntime.roundVideoForce60FPS = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedRoundVideoForce60FPS(value)
            }).start()
        },
        updateRememberVoicePlayback: { value in
            PatchgramRuntime.rememberVoicePlayback = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, {
                $0.withUpdatedRememberVoicePlayback(value)
            }).start()
        },
        updateRoundVideoHD: { value in
            let apply: () -> Void = {
                PatchgramRuntime.roundVideoHD = value
                let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                    return settings.withUpdatedRoundVideoHD(value)
                }).start()
            }
            guard value else {
                // Only the larger side carries the risk, so turning it back off asks nothing.
                apply()
                return
            }
            presentControllerImpl?(textAlertController(
                context: context,
                title: patchgramLocalized("Round Video in HD"),
                text: patchgramLocalized("A long recording may arrive as an ordinary video rather than a circle. That is a limit on the server's side, not a fault of the client."),
                actions: [
                    TextAlertAction(type: .genericAction, title: context.sharedContext.currentPresentationData.with({ $0 }).strings.Common_Cancel, action: {
                        revertRoundVideoHDSwitchImpl?()
                    }),
                    TextAlertAction(type: .defaultAction, title: patchgramLocalized("Turn On"), action: {
                        apply()
                    })
                ]
            ))
        },
        updateRoundVideoForce05Zoom: { value in
            PatchgramRuntime.roundVideoForce05Zoom = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedRoundVideoForce05Zoom(value)
            }).start()
        },
        updateCustomVoicePitchEnabled: { value in
            PatchgramRuntime.customVoicePitchEnabled = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedCustomVoicePitchEnabled(value) }).start()
        },
        updateVoicePitch: { value in
            PatchgramRuntime.voicePitch = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedVoicePitch(value) }).start()
        },
        updateGalleryCamera: { value in
            PatchgramRuntime.galleryCamera = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedGalleryCamera(value)
            }).start()
        },
        updateGalleryCameraPreview: { value in
            PatchgramRuntime.galleryCameraPreview = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedGalleryCameraPreview(value)
            }).start()
        },
        updatePullToNextChannel: { value in
            PatchgramRuntime.pullToNextChannel = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedPullToNextChannel(value)
            }).start()
        },
        updatePullToNextTopic: { value in
            PatchgramRuntime.pullToNextTopic = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedPullToNextTopic(value)
            }).start()
        },
        updateDisableAds: { value in
            PatchgramRuntime.disableAds = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedDisableAds(value)
            }).start()
        },
        updateDisableProxySponsor: { value in
            PatchgramRuntime.disableProxySponsor = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedDisableProxySponsor(value)
            }).start()
        },
        updateFixInvisibleName: { value in
            PatchgramRuntime.fixInvisibleName = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedFixInvisibleName(value)
            }).start()
        },
        openRankColors: {
            pushAppearanceControllerImpl?(patchgramRankColorsController(context: context))
        },
        updatePaidVisualSelection: { mask in
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, {
                $0.withUpdatedPaidVisualsSelection(mask)
            }).start()
        },
        togglePaidVisualExpansion: {
            let expanded = paidVisualsExpandedValue.modify { !$0 }
            paidVisualsExpandedPromise.set(expanded)
        },
        updateDisableAllPaidVisuals: { value in
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                var settings = settings
                settings.disableAllPaidVisuals = value && settings.paidVisualsSelection != 0
                return settings
            }).start()
        },
        updateDisableVisualBadge: { value in
            PatchgramRuntime.disableVisualBadge = value
            PatchgramRuntime.bumpInterfaceRefresh()
        },
        updateDisableBadgeEffect: { value in
            PatchgramRuntime.disableBadgeEffect = value
        },
        openMyBadges: {
            pushAppearanceControllerImpl?(patchgramMyBadgesController(context: context))
        },
        presentRecentChatsModePicker: { currentValue in
            let update: (PatchgramRecentChatsMode) -> Void = { mode in
                let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                    var settings = settings
                    settings.recentChats.mode = mode
                    return settings
                }).start()
            }
            patchgramPresentSelector(
                context: context,
                sourceNode: findRecentChatsModeNode?(),
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: presentControllerImpl,
                options: [
                    (title: patchgramLocalized("Recently Opened"), isSelected: currentValue == .visited, action: { update(.visited) }),
                    (title: patchgramLocalized("Recent Messages"), isSelected: currentValue == .messages, action: { update(.messages) })
                ]
            )
        }
    )

    // Search inside this section. Premium-only rows never enter `entries` for an account without
    // them, so an empty query and a matching one are equally unable to surface a paid switch.
    arguments.updateBadTripMode = { value in
        findBadTripNode?()?.revertSwitchToItemValue()
        if !value {
            PatchgramBadTripMode.shared.setEnabled(false)
            return
        }
        presentControllerImpl?(textAlertController(context: context, title: patchgramLocalized("Bad Trip Mode"), text: patchgramLocalized("Are you sure? The interface will move, change size and cycle through bright acid colors. The effect turns off when you leave the app."), actions: [
            TextAlertAction(type: .genericAction, title: patchgramLocalized("Cancel"), action: {}),
            TextAlertAction(type: .defaultAction, title: patchgramLocalized("Enable"), action: {
                guard UIApplication.shared.applicationState == .active else { return }
                PatchgramBadTripMode.shared.setEnabled(true)
            })
        ]))
    }
    arguments.updateShowVoiceOrigin = { value in
        PatchgramRuntime.showVoiceOrigin = value
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager) { settings in
            var settings = settings
            settings.showVoiceOrigin = value
            return settings
        }.start()
    }
    arguments.selectVoiceOrigin = { current in
        patchgramPresentSelector(context: context, sourceNode: findVoiceOriginNode?(), alignToLeadingEdge: true, presentInGlobalOverlay: presentInGlobalOverlayImpl, presentActionSheet: presentControllerImpl, options: PatchgramVoiceOrigin.allCases.map { origin in
            return (title: patchgramLocalized(origin.title), isSelected: origin.rawValue == current, action: {
                PatchgramRuntime.voiceOriginTargetId = origin.rawValue
                let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager) { settings in
                    var settings = settings
                    settings.voiceOriginTargetId = origin.rawValue
                    return settings
                }.start()
            })
        })
    }
    arguments.selectRoundVideoOrigin = { current in
        patchgramPresentSelector(context: context, sourceNode: findRoundVideoOriginNode?(), alignToLeadingEdge: true, presentInGlobalOverlay: presentInGlobalOverlayImpl, presentActionSheet: presentControllerImpl, options: PatchgramRoundVideoSpoof.allCases.map { origin in
            return (title: patchgramLocalized(origin.title), isSelected: origin.rawValue == current, action: {
                PatchgramRuntime.roundVideoOriginTargetId = origin.rawValue
                let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager) { settings in
                    var settings = settings
                    settings.roundVideoOriginTargetId = origin.rawValue
                    return settings
                }.start()
            })
        })
    }
    arguments.openStickersAndEmojis = {
        pushAppearanceControllerImpl?(patchgramStickersAndEmojisController(context: context))
    }
    arguments.openChatsAndChannels = {
        pushAppearanceControllerImpl?(patchgramAppearanceController(context: context, chatsAndChannelsSettings: true))
    }
    arguments.openMultipanel = {
        pushAppearanceControllerImpl?(patchgramMultipanelSettingsController(context: context))
    }
    arguments.updateVoiceSoundcheck = { value in
        guard let voiceSoundcheck else {
            return
        }
        if value {
            voiceSoundcheck.start()
        } else {
            voiceSoundcheck.stop()
        }
        voiceSoundcheckActivePromise.set(voiceSoundcheck.isActive)
    }
    arguments.openUsageExample = { link in
        patchgramOpenUsageExample(context: context, link: link, navigationController: getAppearanceNavigationControllerImpl?())
    }

    let search: PatchgramSettingsSectionSearch? = (recordingSettings || chatsAndChannelsSettings) ? nil : PatchgramSettingsSectionSearch()
    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager),
        context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.callListSettings]),
        context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.mediaInputSettings]),
        combineLatest(paidVisualsExpandedPromise.get(), recentExpandedPromise.get(), PatchgramBadTripMode.shared.signal, voiceSoundcheckActivePromise.get()),
        PatchgramPremiumManager.shared.state,
        search?.state ?? .single(PatchgramSettingsSectionSearch.State(query: "", isSearching: false)),
        combineLatest(
            context.engine.stickers.availableReactions(),
            context.engine.data.subscribe(TelegramEngine.EngineData.Item.OrderedLists.ListItems(collectionId: Namespaces.OrderedItemList.CloudTopReactions))
        ),
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
    )
    |> deliverOnMainQueue
    |> map { presentationData, sharedData, callListSharedData, mediaInputSharedData, expansionState, premiumState, searchState, reactionState, accountPeer -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let (availableReactions, topReactions) = reactionState
        let (paidVisualsExpanded, recentExpanded, badTripMode, voiceSoundcheckActive) = expansionState
        let animateRecentExpansion = previousRecentExpansion.map { $0 != recentExpanded } ?? false
        let animatePaidVisualsExpansion = previousPaidVisualsExpansion.map { $0 != paidVisualsExpanded } ?? false
        previousRecentExpansion = recentExpanded
        previousPaidVisualsExpansion = paidVisualsExpanded
        let settings = sharedData
        let callListSettings = callListSharedData.entries[ApplicationSpecificSharedDataKeys.callListSettings]?.get(CallListSettings.self) ?? CallListSettings.defaultSettings
        let mediaInputSettings = mediaInputSharedData.entries[ApplicationSpecificSharedDataKeys.mediaInputSettings]?.get(MediaInputSettings.self) ?? MediaInputSettings.defaultSettings

        var entries: [PatchgramAppearanceEntry] = []
        if chatsAndChannelsSettings {
            entries.append(.chatSwipesHeader)
            entries.append(.chatListSwipeOptions(settings.chatListSwipeOptions))
            entries.append(.swipeToDeleteChat(value: settings.swipeToDeleteChat, enabled: settings.chatListSwipeOptions))
            entries.append(.compactChatList(settings.compactChatList))
            // Only the unfolded iPhone Duo supports the chat-list column in landscape. The rows go in stable-id order
            // (the list asserts it), and before the pinned-chats footer, which closes the section.
            if DeviceMetrics.isIPhoneDuo {
                entries.append(.duoChatListBesideChats(settings.duoChatListBesideChats))
            }
            entries.append(.unlimitedPinnedChats(settings.unlimitedPinnedChats))
            entries.append(.unlimitedPinnedChatsInfo)
            entries.append(.channelsHeader)
            entries.append(.disableWelcomeMessage(settings.disableWelcomeMessage))
            entries.append(.disableChannelJoinedMessage(settings.disableChannelJoinedMessage))
            entries.append(.disableSimilarChannels(settings.disableSimilarChannels))
            entries.append(.pullToNextHeader)
            entries.append(.pullToNextChannel(settings.pullToNextChannel))
            entries.append(.pullToNextTopic(settings.pullToNextTopic))
            entries.append(.disableCustomBackground(settings.disableCustomBackground))
            entries.append(.chatSnowfall(settings.chatSnowfall, settings.chatBackgroundEffect))
            entries.append(.chatAvatarOnlineIndicator(settings.chatAvatarOnlineIndicator))
            entries.append(.chatLinksEnabled(settings.chatLinksEnabled))
            entries.append(.multipanel)
        } else if !recordingSettings {
            entries.append(.designsHeader)
            entries.append(.newProfileDesign)
            // The two design switches lock each other: one is disabled exactly when it is off and the
            // other is on. Written this way the switch that is on stays tappable, so the both-on state —
            // reachable through a settings profile, which carries the two flags separately — has a way
            // out instead of leaving both greyed.
            // On iPhone Duo Old Design is not available: the switch shows off and cannot be turned on.
            let useOldDesign = PatchgramDesign.effectiveUseOldDesign(settings.useOldDesign)
            entries.append(.oldDesign(useOldDesign, PatchgramDesign.isOldDesignAvailable && (useOldDesign || !settings.newProfileDesign)))
            entries.append(.footer)
            entries.append(.stickersAndEmojisHeader)
            entries.append(.chatsAndChannels)
            entries.append(.stickersAndEmojis)
            entries.append(.customizeMoney)
            entries.append(.settingsMenu)
            entries.append(.tabsHeader)
            entries.append(.tabsPreview(PatchgramTabsPreviewState(showContactsTab: callListSettings.showContactsTab, showCallsTab: callListSettings.showTab, showNewsTab: settings.showNewsTab && newsFeedApiIsAvailable, showTabNames: settings.showTabNames, wideTabBar: settings.wideTabBar, tabBarBadgeChats: settings.tabBarBadgeChats, tabBarBadgeSettings: settings.tabBarBadgeSettings, tabIcons: settings.tabIcons)))
            entries.append(.showContactsTab(callListSettings.showContactsTab, settings.tabIcons.contacts))
            entries.append(.showCallsTab(callListSettings.showTab, settings.tabIcons.calls))
            entries.append(.showNewsTab(settings.showNewsTab, settings.tabIcons.news))
            entries.append(.chatsTabIcon(settings.tabIcons.chats))
            entries.append(.settingsTabIcon(settings.tabIcons.settings))
            entries.append(.showTabNames(settings.showTabNames))
            // The wider layout belongs to the glass tab bar; the legacy bar has a fixed layout.
            if !PatchgramDesign.isLegacyDesignEnabled {
                entries.append(.wideTabBar(settings.wideTabBar))
            }
            entries.append(.tabBarNotifications(settings.tabBarBadgeChats, settings.tabBarBadgeSettings))
            entries.append(.foldersHeader)
            entries.append(.foldersPreview(PatchgramFoldersPreviewState(foldersAtBottom: settings.foldersAtBottom, hideAllChats: settings.hideAllChats, smallerSpacing: settings.smallerFolderSpacing, allChatsTitle: settings.allChatsTitle, folderBadge: settings.folderBadge)))
            entries.append(.foldersAtBottom(settings.foldersAtBottom))
            entries.append(.hideAllChats(settings.hideAllChats))
            entries.append(.smallerFolderSpacing(settings.smallerFolderSpacing))
            entries.append(.allChatsTitle(settings.allChatsTitle))
            entries.append(.openLastFolder(settings.openLastFolder))
            entries.append(.folderBadge(settings.folderBadge))
            entries.append(.recentChatsHeader)
            entries.append(.recentChatsPreview(settings.recentChats))
            entries.append(.recentChatsEnabled(settings.recentChats.enabled))
            entries.append(.recentChatsMode(settings.recentChats.mode))
            entries.append(.recentChatsBottom(settings.recentChats.atBottom))
            entries.append(.recentChatsArchive(settings.recentChats.includeArchive))
            entries.append(.recentChatsTypes(settings.recentChats.types, recentExpanded & 1 != 0 || !searchState.query.isEmpty))
            entries.append(.recentChatsBadges(settings.recentChats.badges, recentExpanded & 2 != 0 || !searchState.query.isEmpty))
            // A non-account author id so the bubble is drawn incoming -- with its name banner and avatar,
            // the shape the context menu shows -- while wearing the account user's name and colour.
            let suggestReactionAuthorId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(2))
            let suggestReactionAuthor: TelegramUser
            if let accountPeer, case let .user(user) = accountPeer {
                suggestReactionAuthor = TelegramUser(id: suggestReactionAuthorId, accessHash: user.accessHash, firstName: user.firstName ?? "User", lastName: user.lastName, username: nil, phone: nil, photo: user.photo, botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: user.nameColor ?? .preset(.blue), backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
            } else {
                suggestReactionAuthor = TelegramUser(id: suggestReactionAuthorId, accessHash: nil, firstName: "User", lastName: "", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: .preset(.blue), backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
            }
            let storedSuggestedReactions = settings.suggestReactions.compactMap(PatchgramRuntime.parseSuggestedReaction)
            let shownSuggestedReactions = storedSuggestedReactions.isEmpty ? patchgramDefaultSuggestedReactions(availableReactions: availableReactions, topReactions: topReactions) : storedSuggestedReactions
            entries.append(.suggestReactionHeader)
            entries.append(.hideReactions(settings.hideReactions))
            entries.append(.doubleTapReactions(settings.doubleTapReactions, enabled: !settings.hideReactions))
            entries.append(.tripleTapReactions(settings.tripleTapReactions, enabled: !settings.hideReactions))
            // The reaction to pick shows only while the triple tap is on.
            if !settings.hideReactions, settings.tripleTapReactions, let availableReactions, let tripleTapReaction = PatchgramRuntime.parseSuggestedReaction(settings.tripleTapReaction) {
                entries.append(.tripleTapReaction(tripleTapReaction, availableReactions))
            }
            // With Telegram's suggestions the bar is the server's, so there is nothing to choose or reorder.
            let editsSuggestedReactions = !settings.hideReactions && !settings.hideSuggestedReactions && !settings.serverSuggestedReactions && !shownSuggestedReactions.isEmpty
            if editsSuggestedReactions {
                entries.append(.suggestReactionPreview(presentationData, suggestReactionAuthor, shownSuggestedReactions, availableReactions))
            }
            entries.append(.suggestReactionHide(settings.hideSuggestedReactions, !settings.hideReactions))
            if !settings.hideReactions, !settings.hideSuggestedReactions {
                entries.append(.serverSuggestedReactions(settings.serverSuggestedReactions))
            }
            if editsSuggestedReactions {
                entries.append(.suggestReactionInfo)
            }

            entries.append(.galleryHeader)
            entries.append(.galleryCamera(settings.galleryCamera))
            // The preview has nothing to preview without the tile, so it follows it rather than sitting
            // there as a switch that does nothing.
            entries.append(.galleryCameraPreview(value: settings.galleryCameraPreview, enabled: settings.galleryCamera))
            if premiumState.active {
                entries.append(.adsHeader)
                entries.append(.disableAds(settings.disableAds))
                entries.append(.disableProxySponsor(settings.disableProxySponsor))
            }
            entries.append(.namesHeader)
            entries.append(.fixInvisibleName(settings.fixInvisibleName))
            entries.append(.rankColors)
            if premiumState.active {
                entries.append(.paidVisualsHeader)
                entries.append(.disableAllPaidVisuals(settings.disableAllPaidVisuals, settings.paidVisualsSelection, paidVisualsExpanded || !searchState.query.isEmpty))
                entries.append(.paidVisualsFooter)
            }
            entries.append(.patchgramHeader)
            // Both of these act on a badge of this account's own: one hides it, the other arranges the
            // set. Someone with no badge has nothing for either to do, so they are not offered — unlike
            // "Disable Badge Effect", which is about how everyone else's badges are drawn and stays.
            //
            // Arranging a badge set is a Premium feature, so that row waits for Premium as well: a badge
            // alone opens a screen where nothing can be changed.
            let hasPatchgramBadges = accountPeer?.patchgramVerification != nil
            if hasPatchgramBadges {
                entries.append(.disableVisualBadge(PatchgramRuntime.disableVisualBadge))
            }
            entries.append(.disableBadgeEffect(PatchgramRuntime.disableBadgeEffect))
            if hasPatchgramBadges && premiumState.active {
                entries.append(.myBadges)
            }
            entries.append(.conceptsHeader)
            entries.append(.badTripMode(badTripMode))
            entries.append(.redo3DEnabled(settings.redo3DEnabled, !settings.disableCustomGifts))
            entries.append(.blackHoleDeletion(settings.blackHoleDeletion))
        } else {
            entries.append(.roundVideoSelectCamera(settings.roundVideoSelectCamera))
            entries.append(.roundVideoRearCamera(value: settings.roundVideoRearCamera, enabled: !settings.roundVideoSelectCamera))
            entries.append(.roundVideoHD(settings.roundVideoHD))
            entries.append(.roundVideoForce60FPS(settings.roundVideoForce60FPS))
            if patchgramHasUltraWideCamera {
                entries.append(.roundVideoForce05Zoom(settings.roundVideoForce05Zoom))
            }
            // Shown inverted: Telegram stores "pause the music", the switch offers to leave it alone.
            // The same value both screens use, so the two never disagree.
            entries.append(.roundVideoKeepMusic(!mediaInputSettings.pauseMusicOnRecording))
            entries.append(.roundVideoRecordingInput(mediaInputSettings.recordingInput, mediaInputSettings.recordingInputDeviceId, mediaInputSettings.recordingInputDeviceName))
            entries.append(.rememberVoicePlayback(settings.rememberVoicePlayback))
            entries.append(.rememberVoicePlaybackInfo)
            entries.append(.voiceEffectsHeader)
            entries.append(.roundVideoCustomPitch(settings.customVoicePitchEnabled))
            // The slider drops in under the toggle, initially centered (0 = the untouched voice).
            if settings.customVoicePitchEnabled {
                entries.append(.roundVideoCustomPitchValue(presentationData.theme, settings.voicePitch))
            }
            entries.append(.roundVideoPitchInfo)
            entries.append(.autoTune(settings.voiceAutoTuneEnabled))
            if settings.voiceAutoTuneEnabled {
                if settings.voiceAutoTuneScale != 2 {
                    entries.append(.autoTuneKey(settings.voiceAutoTuneKey))
                }
                entries.append(.autoTuneScale(settings.voiceAutoTuneScale))
                entries.append(.autoTuneStrength(presentationData.theme, settings.voiceAutoTuneStrength))
                entries.append(.autoTuneInfo)
            }
            entries.append(.voiceSoundcheck(voiceSoundcheckActive))
            entries.append(.voiceSoundcheckInfo)
            entries.append(.voiceOriginHeader)
            entries.append(.showVoiceOrigin(settings.showVoiceOrigin))
            entries.append(.spoofVoiceOrigin(settings.voiceOriginTargetId))
            entries.append(.spoofRoundVideoOrigin(settings.roundVideoOriginTargetId))
        }


        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized(chatsAndChannelsSettings ? "Chats & Channels" : (recordingSettings ? "Round Videos & Voice Messages" : "Appearance"))), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let localizedEntries = patchgramLocalizedEntries(entries, language: settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode))
        let displayedEntries = search?.filterEntries(localizedEntries, query: searchState.query, presentationData: ItemListPresentationData(presentationData), arguments: arguments) ?? localizedEntries
        premiumFocus?.update(entries: displayedEntries) { entry in
            switch entry.entry {
            case .disableAds, .disableProxySponsor: return true
            default: return false
            }
        }
        let preparedEntries = patchgramPrepareDeepLinkEntries(displayedEntries, focus: deepLinkFocus)
        let animateRowReveal = rowReveal.shouldAnimate(preparedEntries)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: preparedEntries, style: .blocks, searchItem: search?.searchItem(presentationData: ItemListPresentationData(presentationData), state: searchState), footerItem: search?.footerItem(presentationData: ItemListPresentationData(presentationData), state: searchState), initialScrollToItem: deepLinkFocus?.initialScrollToItem() ?? premiumFocus?.initialScrollToItem() ?? search?.initialScrollToItem(), animateChanges: (animateRecentExpansion || animatePaidVisualsExpansion || animateRowReveal) && searchState.query.isEmpty && !searchState.isSearching && !UIAccessibility.isReduceMotionEnabled)

        return (controllerState, (listState, arguments))
    }
    // The microphone picker's lookup is started with startStrict, which traps on dealloc unless the
    // disposable it hands back is disposed. This used to be done from `didDisappear` with `dispose()`,
    // and a disposed MetaDisposable disposes everything it is handed from then on — so after the first
    // push out of this screen and back (the settings menu, rank colours, any sub-screen), a tap on the
    // row started the lookup and cancelled it in the same breath, and the picker never came. Tied to
    // the state signal instead, which the controller disposes only when it goes away — the same
    // arrangement the Messages section uses.
    |> afterDisposed {
        recordingInputDiscoveryDisposable.dispose()
        voiceSoundcheckInputDisposable.dispose()
        Queue.mainQueue().async {
            voiceSoundcheck?.stop()
        }
    }

    let controller = ItemListController(context: context, state: signal)
    deepLinkFocus?.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    findAutoTuneNode = { [weak controller] tag in
        return controller?.itemNode(forTag: tag) as? ItemListDisclosureItemNode
    }
    search?.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    premiumFocus?.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    presentInGlobalOverlayImpl = { [weak controller] c in
        controller?.presentInGlobalOverlay(c, with: nil)
    }
    findBadTripNode = { [weak controller] in
        return controller?.itemNode(forTag: PatchgramAppearanceEntryTag.badTripMode) as? ItemListSwitchItemNode
    }
    findAllChatsTitleNode = { [weak controller] in
        return controller?.itemNode(forTag: PatchgramAppearanceEntryTag.allChatsTitle) as? ItemListDisclosureItemNode
    }
    findRecentChatsModeNode = { [weak controller] in
        return controller?.itemNode(forTag: PatchgramAppearanceEntryTag.recentChatsMode) as? ItemListDisclosureItemNode
    }
    findRecordingInputNodeImpl = { [weak controller] in
        return controller?.itemNode(forTag: PatchgramAppearanceEntryTag.recordingInput) as? ItemListDisclosureItemNode
    }
    findTabBarNotificationsNode = { [weak controller] in
        return controller?.itemNode(forTag: PatchgramAppearanceEntryTag.tabBarNotifications) as? ItemListDisclosureItemNode
    }
    findTabIconNode = { [weak controller] tab in
        let tag: PatchgramAppearanceEntryTag
        switch tab {
        case .chats:
            tag = .chatsTabIcon
        case .settings:
            tag = .settingsTabIcon
        case .contacts, .calls, .news:
            return nil
        }
        return controller?.itemNode(forTag: tag) as? ItemListDisclosureItemNode
    }
    revertRoundVideoHDSwitchImpl = { [weak controller] in
        (controller?.itemNode(forTag: PatchgramAppearanceEntryTag.roundVideoHD) as? ItemListSwitchItemNode)?.revertSwitchToItemValue()
    }
    findVoiceOriginNode = { [weak controller] in
        return controller?.itemNode(forTag: PatchgramAppearanceEntryTag.voiceOrigin) as? ItemListDisclosureItemNode
    }
    findRoundVideoOriginNode = { [weak controller] in
        return controller?.itemNode(forTag: PatchgramAppearanceEntryTag.roundVideoOrigin) as? ItemListDisclosureItemNode
    }
    pushAppearanceControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    getAppearanceNavigationControllerImpl = { [weak controller] in
        return controller?.navigationController as? NavigationController
    }
    if let voiceSoundcheck {
        // Leaving the page switches "Hear yourself" off; it is never left running behind another screen.
        let previousDidDisappear = controller.didDisappear
        controller.didDisappear = { animated in
            previousDidDisappear?(animated)
            voiceSoundcheck.stop()
            voiceSoundcheckActivePromise.set(false)
        }
    }
    presentSuggestedReactionPickerImpl = { [weak controller] index, sourceView in
        guard let controller else {
            return
        }
        patchgramPresentSuggestedReactionPicker(context: context, controller: controller, index: index, sourceView: sourceView)
    }
    arguments.selectTripleTapReaction = { [weak controller] in
        guard let controller else {
            return
        }
        var sourceItemNode: ItemListReactionItemNode?
        controller.forEachItemNode { itemNode in
            if let itemNode = itemNode as? ItemListReactionItemNode {
                sourceItemNode = itemNode
            }
        }
        guard let sourceItemNode else {
            return
        }
        patchgramPresentTripleTapReactionPicker(context: context, controller: controller, sourceView: sourceItemNode.iconView)
    }
    return controller
}

// MARK: - Misc

private final class PatchgramMiscArguments {
    let context: AccountContext
    // The Downloader's option pickers (quality, sound, audio format): the row's tag anchors the menu.
    var presentOptionPicker: ((PatchgramMiscEntryTag, [(value: Int32, title: String)], Int32, @escaping (Int32) -> Void) -> Void)?
    let openStoriesSettings: () -> Void
    let updateDownloadTikTokFromLink: (Bool) -> Void
    let updateTikTokSourceLink: (Bool) -> Void
    let updateTikTokDescription: (Bool) -> Void
    let updateTikTokAuthor: (Bool) -> Void
    let updateTikTokRichMessage: (Bool) -> Void
    let presentTikTokDownloadTypePicker: (Int32) -> Void
    let updateInstantViewForXPost: (Bool) -> Void
    let updateWhois: (Bool) -> Void
    let updateCalcmulaSuggestions: (Bool) -> Void
    let updateWhisperMessages: (Bool) -> Void
    let openWhisperBot: () -> Void
    let openCalcmulaBot: () -> Void
    let openUsageExample: (PatchgramUsageExamples.Link) -> Void
    let updateUploadBoost: (Bool) -> Void
    let updateDownloadBoost: (Int32) -> Void
    let presentDownloadBoostPicker: (Int32) -> Void
    let updateTranslationService: (Int32) -> Void
    let updateQuickTranslateButton: (Bool) -> Void
    let updateTranscriptionService: (Int32) -> Void
    let updateHideTranscriptionButton: (Bool) -> Void
    let presentTranslationServicePicker: (Int32) -> Void
    let presentTranscriptionServicePicker: (Int32) -> Void
    let updateLoginCodeSpoiler: (Bool) -> Void
    let updateLoginCodeCaptureProtection: (Bool) -> Void
    let updateWalletSecretCaptureProtection: (Bool) -> Void
    let presentRatingDefaultViewPicker: (Int32) -> Void
    let openPage: (PatchgramMiscPage) -> Void
    let openCallsSettings: () -> Void
    let openDeviceName: () -> Void
    let updateGlobalDeviceName: (Bool) -> Void
    let editGlobalDeviceName: (String?) -> Void

    init(
        context: AccountContext,
        openStoriesSettings: @escaping () -> Void,
        updateDownloadTikTokFromLink: @escaping (Bool) -> Void,
        updateTikTokSourceLink: @escaping (Bool) -> Void,
        updateTikTokDescription: @escaping (Bool) -> Void,
        updateTikTokAuthor: @escaping (Bool) -> Void,
        updateTikTokRichMessage: @escaping (Bool) -> Void,
        presentTikTokDownloadTypePicker: @escaping (Int32) -> Void,
        updateInstantViewForXPost: @escaping (Bool) -> Void,
        updateWhois: @escaping (Bool) -> Void,
        updateCalcmulaSuggestions: @escaping (Bool) -> Void,
        updateWhisperMessages: @escaping (Bool) -> Void,
        openWhisperBot: @escaping () -> Void,
        openCalcmulaBot: @escaping () -> Void, openUsageExample: @escaping (PatchgramUsageExamples.Link) -> Void,
        updateUploadBoost: @escaping (Bool) -> Void,
        updateDownloadBoost: @escaping (Int32) -> Void,
        presentDownloadBoostPicker: @escaping (Int32) -> Void,
        updateTranslationService: @escaping (Int32) -> Void,
        updateQuickTranslateButton: @escaping (Bool) -> Void,
        updateTranscriptionService: @escaping (Int32) -> Void,
        updateHideTranscriptionButton: @escaping (Bool) -> Void,
        presentTranslationServicePicker: @escaping (Int32) -> Void,
        presentTranscriptionServicePicker: @escaping (Int32) -> Void,
        updateLoginCodeSpoiler: @escaping (Bool) -> Void,
        updateLoginCodeCaptureProtection: @escaping (Bool) -> Void,
        updateWalletSecretCaptureProtection: @escaping (Bool) -> Void,
        presentRatingDefaultViewPicker: @escaping (Int32) -> Void,
        openPage: @escaping (PatchgramMiscPage) -> Void,
        openCallsSettings: @escaping () -> Void,
        openDeviceName: @escaping () -> Void,
        updateGlobalDeviceName: @escaping (Bool) -> Void,
        editGlobalDeviceName: @escaping (String?) -> Void
    ) {
        self.context = context
        self.openStoriesSettings = openStoriesSettings
        self.updateDownloadTikTokFromLink = updateDownloadTikTokFromLink
        self.updateTikTokSourceLink = updateTikTokSourceLink
        self.updateTikTokDescription = updateTikTokDescription
        self.updateTikTokAuthor = updateTikTokAuthor
        self.updateTikTokRichMessage = updateTikTokRichMessage
        self.presentTikTokDownloadTypePicker = presentTikTokDownloadTypePicker
        self.updateInstantViewForXPost = updateInstantViewForXPost
        self.updateWhois = updateWhois
        self.updateCalcmulaSuggestions = updateCalcmulaSuggestions
        self.updateWhisperMessages = updateWhisperMessages
        self.openWhisperBot = openWhisperBot
        self.openCalcmulaBot = openCalcmulaBot
        self.openUsageExample = openUsageExample
        self.updateUploadBoost = updateUploadBoost
        self.updateDownloadBoost = updateDownloadBoost
        self.presentDownloadBoostPicker = presentDownloadBoostPicker
        self.updateTranslationService = updateTranslationService
        self.updateQuickTranslateButton = updateQuickTranslateButton
        self.updateTranscriptionService = updateTranscriptionService
        self.updateHideTranscriptionButton = updateHideTranscriptionButton
        self.presentTranslationServicePicker = presentTranslationServicePicker
        self.presentTranscriptionServicePicker = presentTranscriptionServicePicker
        self.updateLoginCodeSpoiler = updateLoginCodeSpoiler
        self.updateLoginCodeCaptureProtection = updateLoginCodeCaptureProtection
        self.updateWalletSecretCaptureProtection = updateWalletSecretCaptureProtection
        self.presentRatingDefaultViewPicker = presentRatingDefaultViewPicker
        self.openPage = openPage
        self.openCallsSettings = openCallsSettings
        self.openDeviceName = openDeviceName
        self.updateGlobalDeviceName = updateGlobalDeviceName
        self.editGlobalDeviceName = editGlobalDeviceName
    }
}

private enum PatchgramMiscEntryTag: ItemListItemTag, Equatable {
    case ratingDefaultView
    case tikTokDownloadType
    case linkDownloadVideoQuality
    case linkDownloadMode
    case linkDownloadAudioFormat
    case downloadBoost
    case translationService
    case transcriptionService

    func isEqual(to other: ItemListItemTag) -> Bool {
        if let other = other as? PatchgramMiscEntryTag {
            return self == other
        }
        return false
    }
}

// Patchgram: the Force x0.5 switch only means something on a phone that has an ultra-wide lens to
// reach. Anywhere else it would be a switch that changes nothing, so the row is not offered at all.
private let patchgramHasUltraWideCamera: Bool = {
    return !AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInUltraWideCamera], mediaType: .video, position: .back).devices.isEmpty
}()

private let patchgramCallVoiceCaptureTitles: [(value: Int32, title: String)] = [
    (PatchgramCallRecordingVoiceCapture.onlyMe.rawValue, PatchgramCallRecordingVoiceCapture.onlyMe.displayName),
    (PatchgramCallRecordingVoiceCapture.onlyInterlocutor.rawValue, PatchgramCallRecordingVoiceCapture.onlyInterlocutor.displayName),
    (PatchgramCallRecordingVoiceCapture.everyone.rawValue, PatchgramCallRecordingVoiceCapture.everyone.displayName)
]

private func patchgramCallVoiceCaptureTitle(_ value: Int32) -> String {
    return patchgramLocalized(patchgramCallVoiceCaptureTitles.first(where: { $0.value == value })?.title ?? patchgramCallVoiceCaptureTitles.last!.title)
}

private let patchgramCallRecordingFormatTitles: [(value: Int32, title: String)] = [
    (PatchgramCallRecordingFormat.m4a.rawValue, PatchgramCallRecordingFormat.m4a.displayName),
    (PatchgramCallRecordingFormat.wav.rawValue, PatchgramCallRecordingFormat.wav.displayName)
]

private func patchgramCallRecordingFormatTitle(_ value: Int32) -> String {
    return patchgramLocalized(patchgramCallRecordingFormatTitles.first(where: { $0.value == value })?.title ?? patchgramCallRecordingFormatTitles[0].title)
}

// TikTok download-type labels shown on the disclosure row and in the picker.
private let patchgramTikTokDownloadTypeTitles: [(value: Int32, title: String)] = [
    (0, "Download video"),
    (1, "Link preview")
]

private func patchgramTikTokDownloadTypeTitle(_ value: Int32) -> String {
    return patchgramLocalized(patchgramTikTokDownloadTypeTitles.first(where: { $0.value == value })?.title ?? patchgramTikTokDownloadTypeTitles[0].title)
}

// Downloader options (PatchgramSettings.linkDownload*). Pixel heights are not translated.
private let patchgramLinkDownloadQualityTitles: [(value: Int32, title: String)] = [
    (-1, "Auto"),
    (0, "Best"),
    (2160, "2160p"),
    (1440, "1440p"),
    (1080, "1080p"),
    (720, "720p"),
    (480, "480p"),
    (360, "360p")
]

private let patchgramLinkDownloadModeTitles: [(value: Int32, title: String)] = [
    (0, "With sound"),
    (1, "Audio only"),
    (2, "Without sound")
]

private let patchgramLinkDownloadAudioFormatTitles: [(value: Int32, title: String)] = [
    (0, "As on the site"),
    (1, "MP3"),
    (2, "Opus"),
    (3, "OGG"),
    (4, "WAV")
]

private func patchgramOptionTitle(_ options: [(value: Int32, title: String)], _ value: Int32) -> String {
    return patchgramLocalized(options.first(where: { $0.value == value })?.title ?? options[0].title)
}

private let patchgramTranslationServiceTitles: [(value: Int32, title: String)] = [
    (0, "Telegram"),
    (1, "GTranslate"),
    (2, "System")
]

private func patchgramTranslationServiceTitle(_ value: Int32) -> String {
    return patchgramLocalized(patchgramTranslationServiceTitles.first(where: { $0.value == value })?.title ?? patchgramTranslationServiceTitles[0].title)
}

private let patchgramTranscriptionServiceTitles: [(value: Int32, title: String)] = [
    (0, "Telegram"),
    (1, "Apple")
]

private func patchgramTranscriptionServiceTitle(_ value: Int32) -> String {
    return patchgramLocalized(patchgramTranscriptionServiceTitles.first(where: { $0.value == value })?.title ?? patchgramTranscriptionServiceTitles[0].title)
}

private let patchgramDownloadBoostTitles: [(value: Int32, title: String)] = [
    (0, "Disabled"),
    (1, "Medium"),
    (2, "Maximum")
]

private func patchgramDownloadBoostTitle(_ value: Int32) -> String {
    return patchgramLocalized(patchgramDownloadBoostTitles.first(where: { $0.value == value })?.title ?? patchgramDownloadBoostTitles[0].title)
}

private func patchgramAvailableTranslationServiceTitles() -> [(value: Int32, title: String)] {
    if #available(iOS 18.0, *) {
        return patchgramTranslationServiceTitles
    } else {
        return patchgramTranslationServiceTitles.filter { $0.value != 2 }
    }
}

private enum PatchgramMiscSection: Int32 {
    case stories
    case downloads
    case otherSites
    case downloadQuality
    case boosts
    case whois
    case calcmula
    case whisper
    case translation
    case voiceToText
    case telegramCodes
    case sessions
    case money
    case rating
}

private enum PatchgramMiscEntry: ItemListNodeEntry {
    case rating
    case ratingHeader
    case ratingDefaultView(Int32)
    case ratingShowRemaining(Bool)
    case stories
    case calls
    case boosts
    case translators
    case telegramCodes
    case downloadsHeader
    case downloadTikTokFromLink(Bool)
    case tikTokDownloadType(Int32)
    case tikTokSourceLink(Bool)
    case tikTokDescription(Bool)
    case tikTokAuthor(Bool)
    case tikTokRichMessage(Bool)
    case instantViewForXPost(Bool)
    case downloader
    case otherSitesHeader
    case linkDownloadOtherSites(Bool)
    case linkDownloadRichMessage(Bool)
    case linkDownloadSourceLink(Bool)
    case linkDownloadOtherSitesInfo
    case downloadQualityHeader
    case linkDownloadVideoQuality(Int32)
    case linkDownloadMode(Int32)
    case linkDownloadAudioFormat(Int32)
    case downloadQualityInfo
    case whoisHeader
    case whois(Bool)
    case whoisInfo
    case calcmulaHeader
    case calcmulaSuggestions(Bool)
    case calcmulaInfo
    case whisperHeader
    case whisperMessages(Bool)
    case whisperInfo
    case boostsHeader
    case uploadBoost(Bool)
    case downloadBoost(Int32)
    case translationHeader
    case translationService(Int32)
    case quickTranslateButton(Bool)
    case voiceToTextHeader
    case transcriptionService(Int32, Bool)
    case hideTranscriptionButton(Bool)
    case telegramCodesHeader
    case loginCodeSpoiler(Bool, Int32)
    case loginCodeCaptureProtection(Bool, Int32)
    case telegramCodesInfo
    case sessionsHeader
    case changeDeviceName
    case globalDeviceName(Bool, String?)
    case sessionsInfo
    case moneyHeader
    case walletSecretCaptureProtection(Bool, Int32)
    case moneyProtectionInfo

    var section: ItemListSectionId {
        switch self {
        case .stories, .calls, .boosts, .translators, .telegramCodes, .rating, .downloader:
            return PatchgramMiscSection.stories.rawValue
        case .downloadsHeader, .downloadTikTokFromLink, .tikTokDownloadType, .tikTokSourceLink, .tikTokDescription, .tikTokAuthor, .tikTokRichMessage, .instantViewForXPost:
            return PatchgramMiscSection.downloads.rawValue
        case .otherSitesHeader, .linkDownloadOtherSites, .linkDownloadRichMessage, .linkDownloadSourceLink, .linkDownloadOtherSitesInfo:
            return PatchgramMiscSection.otherSites.rawValue
        case .downloadQualityHeader, .linkDownloadVideoQuality, .linkDownloadMode, .linkDownloadAudioFormat, .downloadQualityInfo:
            return PatchgramMiscSection.downloadQuality.rawValue
        case .whoisHeader, .whois, .whoisInfo:
            return PatchgramMiscSection.whois.rawValue
        case .calcmulaHeader, .calcmulaSuggestions, .calcmulaInfo:
            return PatchgramMiscSection.calcmula.rawValue
        case .whisperHeader, .whisperMessages, .whisperInfo:
            return PatchgramMiscSection.whisper.rawValue
        case .boostsHeader, .uploadBoost, .downloadBoost:
            return PatchgramMiscSection.boosts.rawValue
        case .translationHeader, .translationService, .quickTranslateButton:
            return PatchgramMiscSection.translation.rawValue
        case .voiceToTextHeader, .transcriptionService, .hideTranscriptionButton:
            return PatchgramMiscSection.voiceToText.rawValue
        case .moneyHeader, .walletSecretCaptureProtection, .moneyProtectionInfo:
            return PatchgramMiscSection.money.rawValue
        case .telegramCodesHeader, .loginCodeSpoiler, .loginCodeCaptureProtection, .telegramCodesInfo:
            return PatchgramMiscSection.telegramCodes.rawValue
        case .sessionsHeader, .changeDeviceName, .globalDeviceName, .sessionsInfo:
            return PatchgramMiscSection.sessions.rawValue
        case .ratingHeader, .ratingDefaultView, .ratingShowRemaining:
            return PatchgramMiscSection.rating.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .rating: return 44
        case .ratingHeader: return 45
        case .ratingDefaultView: return 46
        case .ratingShowRemaining: return 47
        case .stories:
            return 0
        case .calls:
            return 1
        case .boosts:
            return 2
        case .translators:
            return 3
        case .telegramCodes:
            return 4
        case .downloadsHeader:
            return 5
        case .downloadTikTokFromLink:
            return 6
        case .tikTokDownloadType:
            return 7
        case .tikTokSourceLink:
            return 40
        case .tikTokDescription:
            return 41
        case .tikTokAuthor:
            return 42
        case .tikTokRichMessage:
            return 43
        case .instantViewForXPost:
            return 8
        case .downloader: return 48
        case .otherSitesHeader: return 49
        case .linkDownloadOtherSites: return 50
        case .linkDownloadOtherSitesInfo: return 51
        case .linkDownloadRichMessage: return 57
        case .linkDownloadSourceLink: return 58
        case .downloadQualityHeader: return 52
        case .linkDownloadVideoQuality: return 53
        case .linkDownloadMode: return 54
        case .linkDownloadAudioFormat: return 55
        case .downloadQualityInfo: return 56
        case .whoisHeader:
            return 9
        case .whois:
            return 10
        case .whoisInfo:
            return 11
        case .calcmulaHeader:
            return 12
        case .calcmulaSuggestions:
            return 13
        case .calcmulaInfo:
            return 15
        case .whisperHeader:
            return 16
        case .whisperMessages:
            return 17
        case .whisperInfo:
            return 19
        case .boostsHeader:
            return 20
        case .uploadBoost:
            return 21
        case .downloadBoost:
            return 22
        case .translationHeader:
            return 23
        case .translationService:
            return 24
        case .quickTranslateButton:
            return 25
        case .voiceToTextHeader:
            return 26
        case .transcriptionService:
            return 27
        case .hideTranscriptionButton:
            return 36
        case .telegramCodesHeader:
            return 28
        case .loginCodeSpoiler:
            return 29
        case .loginCodeCaptureProtection:
            return 30
        case .sessionsHeader: return 59
        case .changeDeviceName: return 60
        case .globalDeviceName: return 61
        case .sessionsInfo: return 62
        case .moneyHeader: return 37
        case .walletSecretCaptureProtection: return 38
        case .moneyProtectionInfo: return 39
        case .telegramCodesInfo:
            return 31
        }
    }

    // The TikTok caption options sit between "Download type" (7) and "Instant View for X post" (8).
    private var sortIndex: Int32 {
        switch self {
        case .rating: return 45
        // Between Security & Sessions (40) and Rating (45); sort keys must not repeat.
        case .downloader: return 4 * 10 + 3
        // Under "Download from other sites" (50), above its footer (51).
        case .linkDownloadRichMessage: return 50 * 10 + 1
        case .linkDownloadSourceLink: return 50 * 10 + 2
        case .tikTokRichMessage:
            return 7 * 10 + 1
        case .tikTokDescription:
            return 7 * 10 + 2
        case .tikTokAuthor:
            return 7 * 10 + 3
        case .tikTokSourceLink:
            return 7 * 10 + 4
        default:
            return self.stableId * 10
        }
    }

    static func <(lhs: PatchgramMiscEntry, rhs: PatchgramMiscEntry) -> Bool {
        if lhs.section != rhs.section {
            return lhs.section < rhs.section
        }
        return lhs.sortIndex < rhs.sortIndex
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramMiscArguments
        switch self {
        case .rating:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramRating", theme: presentationData.theme), title: patchgramLocalized("Rating"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openPage(.rating)
            })
        case .ratingHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("Rating"), sectionId: self.section)
        case let .ratingDefaultView(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramRating", theme: presentationData.theme), title: patchgramLocalized("Default rating view"), label: patchgramLocalized(value == 1 ? "Future" : "Current"), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentRatingDefaultViewPicker(value)
            }, tag: PatchgramMiscEntryTag.ratingDefaultView)
        case let .ratingShowRemaining(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("Chat/Context Menu/Stars", theme: presentationData.theme), title: patchgramLocalized("Show remaining to next level"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                PatchgramRuntime.ratingShowRemaining = value
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { settings in
                    var settings = settings
                    settings.ratingShowRemaining = value
                    return settings
                }).start()
            })
        case .stories:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramStories", theme: presentationData.theme), title: patchgramLocalized("Stories"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openStoriesSettings()
            })
        case .downloadsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("TIKTOK AND X"), sectionId: self.section)
        case let .downloadTikTokFromLink(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramTikTok", theme: presentationData.theme), title: patchgramLocalized("Download TikTok from link"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateDownloadTikTokFromLink)
        case let .tikTokDownloadType(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramDownload", theme: presentationData.theme), title: patchgramLocalized("Download type"), label: patchgramTikTokDownloadTypeTitle(value), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentTikTokDownloadTypePicker(value)
            }, tag: PatchgramMiscEntryTag.tikTokDownloadType)
        case let .tikTokSourceLink(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramLink", theme: presentationData.theme), title: patchgramLocalized("Source link"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateTikTokSourceLink)
        case let .tikTokDescription(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramText", theme: presentationData.theme), title: patchgramLocalized("Video description"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateTikTokDescription)
        case let .tikTokRichMessage(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMessage", theme: presentationData.theme), title: patchgramLocalized("Rich message with buttons"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateTikTokRichMessage)
        case let .tikTokAuthor(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramAccounts", theme: presentationData.theme), title: patchgramLocalized("Video author"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateTikTokAuthor)
        case let .instantViewForXPost(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramTwitter", theme: presentationData.theme, contentScale: 0.72), title: patchgramLocalized("Instant View for X post"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateInstantViewForXPost)
        case .downloader:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramDownload", theme: presentationData.theme), title: patchgramLocalized("Downloader"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openPage(.downloader)
            })
        case .otherSitesHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("OTHER SITES"), sectionId: self.section)
        case let .linkDownloadOtherSites(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramLink", theme: presentationData.theme), title: patchgramLocalized("Download from other sites"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                PatchgramRuntime.linkDownloadOtherSites = value
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { settings in
                    var settings = settings
                    settings.linkDownloadOtherSites = value
                    return settings
                }).start()
            })
        case let .linkDownloadRichMessage(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMessage", theme: presentationData.theme), title: patchgramLocalized("Rich message with buttons"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                PatchgramRuntime.linkDownloadRichMessage = value
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { settings in
                    var settings = settings
                    settings.linkDownloadRichMessage = value
                    return settings
                }).start()
            })
        case let .linkDownloadSourceLink(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramLink", theme: presentationData.theme), title: patchgramLocalized("Source link"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                PatchgramRuntime.linkDownloadSourceLink = value
                let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { settings in
                    var settings = settings
                    settings.linkDownloadSourceLink = value
                    return settings
                }).start()
            })
        case .linkDownloadOtherSitesInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Send a link on its own and its media comes instead, where the site allows it. If a site does not give the media, the link goes as it is.")), sectionId: self.section)
        case .downloadQualityHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("QUALITY"), sectionId: self.section)
        case let .linkDownloadVideoQuality(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramHD", theme: presentationData.theme), title: patchgramLocalized("Video quality"), label: patchgramOptionTitle(patchgramLinkDownloadQualityTitles, value), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentOptionPicker?(.linkDownloadVideoQuality, patchgramLinkDownloadQualityTitles, value, { value in
                    PatchgramRuntime.linkDownloadVideoQuality = value
                    let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { settings in
                        var settings = settings
                        settings.linkDownloadVideoQuality = value
                        return settings
                    }).start()
                })
            }, tag: PatchgramMiscEntryTag.linkDownloadVideoQuality)
        case let .linkDownloadMode(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMusic", theme: presentationData.theme), title: patchgramLocalized("Sound"), label: patchgramOptionTitle(patchgramLinkDownloadModeTitles, value), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentOptionPicker?(.linkDownloadMode, patchgramLinkDownloadModeTitles, value, { value in
                    PatchgramRuntime.linkDownloadMode = value
                    let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { settings in
                        var settings = settings
                        settings.linkDownloadMode = value
                        return settings
                    }).start()
                })
            }, tag: PatchgramMiscEntryTag.linkDownloadMode)
        case let .linkDownloadAudioFormat(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMic", theme: presentationData.theme), title: patchgramLocalized("Audio format"), label: patchgramOptionTitle(patchgramLinkDownloadAudioFormatTitles, value), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentOptionPicker?(.linkDownloadAudioFormat, patchgramLinkDownloadAudioFormatTitles, value, { value in
                    PatchgramRuntime.linkDownloadAudioFormat = value
                    let _ = updatePatchgramSettingsInteractively(accountManager: arguments.context.sharedContext.accountManager, { settings in
                        var settings = settings
                        settings.linkDownloadAudioFormat = value
                        return settings
                    }).start()
                })
            }, tag: PatchgramMiscEntryTag.linkDownloadAudioFormat)
        case .downloadQualityInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Auto takes the best quality that fits in 200 MB. If a video has no such quality, the closest one comes.")), sectionId: self.section)
        case .whoisHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("WHOIS"), sectionId: self.section)
        case let .whois(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramServer", theme: presentationData.theme), title: patchgramLocalized("Look up IP and domains"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateWhois)
        case .whoisInfo:
            let text = patchgramFooterTextWithLink(patchgramLocalized("Hold an IP address or a domain link in a chat to look it up. Lookups go to ip-api.com."), linkText: "ip-api.com", presentationData: presentationData)
            return ItemListTextItem(presentationData: presentationData, text: .custom(context: arguments.context, string: text), sectionId: self.section, linkAction: { _ in
                arguments.context.sharedContext.applicationBindings.openUrl("https://ip-api.com")
            })
        case .calcmulaHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("CALCMULA"), sectionId: self.section)
        case let .calcmulaSuggestions(value):
            // The Calcmula mark fills its own viewBox, while the rest of this set is drawn inside a
            // padded 512 box — at the shared 0.92 it would tower over its neighbours, so it is
            // scaled down to sit at about the same optical size.
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramCalc", theme: presentationData.theme, contentScale: 0.72), title: patchgramLocalized("Calculation suggestions"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateCalcmulaSuggestions, exampleAction: {
                arguments.openUsageExample(.calcmula)
            }, exampleAccessibilityLabel: patchgramLocalized("Show example usage"))
        case .calcmulaInfo:
            let text = patchgramFooterTextWithLink(patchgramLocalized("powered by @calcmulabot"), linkText: "@calcmulabot", presentationData: presentationData)
            return ItemListTextItem(presentationData: presentationData, text: .custom(context: arguments.context, string: text), sectionId: self.section, linkAction: { _ in
                arguments.openCalcmulaBot()
            })
        case .whisperHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("WHISPER"), sectionId: self.section)
        case let .whisperMessages(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramBot", theme: presentationData.theme), title: patchgramLocalized("Whisper messages"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateWhisperMessages, exampleAction: {
                arguments.openUsageExample(.whisper)
            }, exampleAccessibilityLabel: patchgramLocalized("Show example usage"))
        case .whisperInfo:
            let text = patchgramFooterTextWithLink(patchgramLocalized("powered by @sottovoxbot"), linkText: "@sottovoxbot", presentationData: presentationData)
            return ItemListTextItem(presentationData: presentationData, text: .custom(context: arguments.context, string: text), sectionId: self.section, linkAction: { _ in
                arguments.openWhisperBot()
            })
        case .boostsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("UPLOAD/DOWNLOAD BOOST"), sectionId: self.section)
        case let .uploadBoost(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramUpload", theme: presentationData.theme), title: patchgramLocalized("Upload Boost"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateUploadBoost)
        case let .downloadBoost(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramDownload", theme: presentationData.theme), title: patchgramLocalized("Download Boost"), label: patchgramDownloadBoostTitle(value), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentDownloadBoostPicker(value)
            }, tag: PatchgramMiscEntryTag.downloadBoost)
        case .translationHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("TRANSLATE MESSAGES"), sectionId: self.section)
        case let .translationService(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramTranslate", theme: presentationData.theme), title: patchgramLocalized("Service"), label: patchgramTranslationServiceTitle(value), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentTranslationServicePicker(value)
            }, tag: PatchgramMiscEntryTag.translationService)
        case let .quickTranslateButton(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramTranslate", theme: presentationData.theme), title: patchgramLocalized("Quick Translate button"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateQuickTranslateButton)
        case .voiceToTextHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("VOICE-TO-TEXT"), sectionId: self.section)
        case let .transcriptionService(value, enabled):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramVoiceToText", theme: presentationData.theme), title: patchgramLocalized("Service"), enabled: enabled, label: patchgramTranscriptionServiceTitle(value), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentTranscriptionServicePicker(value)
            }, tag: PatchgramMiscEntryTag.transcriptionService)
        case let .hideTranscriptionButton(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramVoiceToText", theme: presentationData.theme), title: patchgramLocalized("Hide transcription button"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateHideTranscriptionButton)
        case .telegramCodesHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("TELEGRAM CODES"), sectionId: self.section)
        case let .loginCodeSpoiler(value, _):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramText", theme: presentationData.theme), title: patchgramLocalized("Spoiler for codes"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateLoginCodeSpoiler)
        case let .loginCodeCaptureProtection(value, _):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramShield", theme: presentationData.theme), title: patchgramLocalized("Protect from screenshots"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateLoginCodeCaptureProtection)
        case .sessionsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("TELEGRAM SESSIONS"), sectionId: self.section)
        case .changeDeviceName:
            // The pencil of the current session's sheet, tinted like every other row icon here rather than with the
            // chat theme's accent.
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("Chat/Context Menu/Edit", theme: presentationData.theme), title: patchgramLocalized("Change Device Name"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openDeviceName()
            })
        case let .globalDeviceName(value, name):
            // One row, as New Design's Profile: the switch applies the name, the name is under the title, and a tap on
            // the row asks for it.
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramAccounts", theme: presentationData.theme), title: patchgramLocalized("Device Name for All Sessions"), text: name ?? PatchgramDeviceName.systemName, value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateGlobalDeviceName(value)
            }, action: {
                arguments.editGlobalDeviceName(name)
            })
        case .sessionsInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Every account signed in on this device shows this name in its list of devices, the ones you sign in to later too. A session renamed by hand keeps its name until this one changes.")), sectionId: self.section)
        case .moneyHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("Money"), sectionId: self.section)
        case let .walletSecretCaptureProtection(value, _):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramShield", theme: presentationData.theme), title: patchgramLocalized("Protect from screenshots"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: arguments.updateWalletSecretCaptureProtection)
        case .moneyProtectionInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Hide your seed phrase and private key in screenshots and screen recordings.")), sectionId: self.section)
        case .telegramCodesInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("The codes Telegram sends you are covered with a spoiler, and the chat with the service account is kept out of screenshots and screen recordings.")), sectionId: self.section)
        case .boosts:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramBoosts", theme: presentationData.theme), title: patchgramLocalized("Upload/Download Boost"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openPage(.boosts)
            })
        case .translators:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramTranslate", theme: presentationData.theme), title: patchgramLocalized("Translators"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openPage(.translators)
            })
        case .telegramCodes:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramShield", theme: presentationData.theme), title: patchgramLocalized("Security & Sessions"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openPage(.telegramCodes)
            })
        case .calls:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramPhone", theme: presentationData.theme), title: patchgramLocalized("Calls"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openCallsSettings()
            })
        }
    }
}

/// Change Device Name (Misc ▸ Security & Sessions, `pg://settings/device-name`): Devices, with the current session's
/// sheet opened over it and its rename button highlighted.
private func patchgramDeviceNameController(context: AccountContext) -> ViewController {
    return recentSessionsController(context: context, activeSessionsContext: context.engine.privacy.activeSessions(), webSessionsContext: context.engine.privacy.webSessions(), websitesOnly: false, focusOnItemTag: .currentSession, opensCurrentSessionDeviceName: true)
}

private enum PatchgramMiscPage {
    case main
    case downloader
    case boosts
    case translators
    case telegramCodes
    case rating

    var title: String {
        switch self {
        case .main: return "Misc"
        case .downloader: return "Downloader"
        case .boosts: return "Upload/Download Boost"
        case .translators: return "Translators"
        case .telegramCodes: return "Security & Sessions"
        case .rating: return "Rating"
        }
    }
}

private func patchgramMiscController(context: AccountContext, page: PatchgramMiscPage = .main, deepLinkEntry: String? = nil) -> ViewController {
    let deepLinkFocus = deepLinkEntry.map { PatchgramSettingsFocus(targetEntry: $0) }
    var presentControllerImpl: ((ViewController) -> Void)?
    var pushControllerImpl: ((ViewController) -> Void)?
    var presentInGlobalOverlayImpl: ((ViewController) -> Void)?
    var getNavigationControllerImpl: (() -> NavigationController?)?
    var findRatingDefaultViewNode: (() -> ItemListDisclosureItemNode?)?
    var findTikTokTypeNode: (() -> ItemListDisclosureItemNode?)?
    var findDownloadBoostNode: (() -> ItemListDisclosureItemNode?)?
    var findTranslationServiceNode: (() -> ItemListDisclosureItemNode?)?
    var findTranscriptionServiceNode: (() -> ItemListDisclosureItemNode?)?

    // The Telegram Codes switches flip in the UI before the setting is written, so a cancelled
    // confirmation has to put them back. Carrying the revision in the entry is what makes the row
    // rebuild: the stored value has not changed, so without it the list would diff to "no change"
    // and leave the switch sitting in the position the user just tapped.
    let protectionRevisionValue = Atomic<Int32>(value: 0)
    let protectionRevisionPromise = ValuePromise<Int32>(0, ignoreRepeated: true)
    let refreshProtectionRows: () -> Void = {
        protectionRevisionPromise.set(protectionRevisionValue.modify { $0 + 1 })
    }

    // Only turning protection off asks. Turning it back on needs no confirmation.
    let confirmDisablingProtection: (String, @escaping () -> Void) -> Void = { text, apply in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        presentControllerImpl?(textAlertController(
            context: context,
            title: patchgramLocalized("Turn off protection?"),
            text: text,
            actions: [
                TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {
                    refreshProtectionRows()
                }),
                TextAlertAction(type: .destructiveAction, title: patchgramLocalized("Turn Off"), action: {
                    apply()
                })
            ],
            dismissOnOutsideTap: false
        ))
    }

    let updateTikTokDownloadType: (Int32) -> Void = { value in
        PatchgramRuntime.tikTokDownloadType = value
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedTikTokDownloadType(value) }).start()
    }

    let updateDownloadBoost: (Int32) -> Void = { value in
        PatchgramRuntime.downloadBoost = value
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedDownloadBoost(value) }).start()
        let _ = updateNetworkSettingsInteractively(postbox: context.account.postbox, network: context.account.network, { settings in
            var settings = settings
            settings.useExperimentalDownload = value != 0
            return settings
        }).start()
    }

    let arguments = PatchgramMiscArguments(
        context: context,
        openStoriesSettings: {
            pushControllerImpl?(patchgramStoriesSettingsController(context: context))
        },
        updateDownloadTikTokFromLink: { value in
            PatchgramRuntime.downloadTikTokFromLink = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedDownloadTikTokFromLink(value) }).start()
        },
        updateTikTokSourceLink: { value in
            PatchgramRuntime.tikTokSourceLink = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedTikTokSourceLink(value) }).start()
        },
        updateTikTokDescription: { value in
            PatchgramRuntime.tikTokDescription = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedTikTokDescription(value) }).start()
        },
        updateTikTokAuthor: { value in
            PatchgramRuntime.tikTokAuthor = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedTikTokAuthor(value) }).start()
        },
        updateTikTokRichMessage: { value in
            PatchgramRuntime.tikTokRichMessage = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedTikTokRichMessage(value) }).start()
        },
        presentTikTokDownloadTypePicker: { currentType in
            patchgramPresentSelector(
                context: context,
                sourceNode: findTikTokTypeNode?(),
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: presentControllerImpl,
                options: patchgramTikTokDownloadTypeTitles.map { option in
                    (title: patchgramLocalized(option.title), isSelected: currentType == option.value, action: { updateTikTokDownloadType(option.value) })
                }
            )
        },
        updateInstantViewForXPost: { value in
            PatchgramRuntime.instantViewForXPost = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedInstantViewForXPost(value) }).start()
        },
        updateWhois: { value in
            PatchgramRuntime.whois = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedWhois(value) }).start()
        },
        updateCalcmulaSuggestions: { value in
            PatchgramRuntime.calcmulaSuggestions = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedCalcmulaSuggestions(value) }).start()
        },
        updateWhisperMessages: { value in
            PatchgramRuntime.whisperMessages = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedWhisperMessages(value) }).start()
        },
        openWhisperBot: {
            context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: "https://t.me/sottovoxbot", forceExternal: false, presentationData: context.sharedContext.currentPresentationData.with { $0 }, navigationController: getNavigationControllerImpl?(), dismissInput: {})
        },
        openCalcmulaBot: {
            context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: "https://t.me/calcmulabot", forceExternal: false, presentationData: context.sharedContext.currentPresentationData.with { $0 }, navigationController: getNavigationControllerImpl?(), dismissInput: {})
        },
        openUsageExample: { link in
            patchgramOpenUsageExample(context: context, link: link, navigationController: getNavigationControllerImpl?())
        },
        updateUploadBoost: { value in
            PatchgramRuntime.uploadBoost = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedUploadBoost(value) }).start()
        },
        updateDownloadBoost: updateDownloadBoost,
        presentDownloadBoostPicker: { currentBoost in
            patchgramPresentSelector(
                context: context,
                sourceNode: findDownloadBoostNode?(),
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: presentControllerImpl,
                options: patchgramDownloadBoostTitles.map { option in
                    (title: patchgramLocalized(option.title), isSelected: currentBoost == option.value, action: {
                        updateDownloadBoost(option.value)
                    })
                }
            )
        },
        updateTranslationService: { value in
            PatchgramRuntime.translationService = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedTranslationService(value) }).start()
        },
        updateQuickTranslateButton: { value in
            PatchgramRuntime.quickTranslateButton = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedQuickTranslateButton(value) }).start()
        },
        updateTranscriptionService: { value in
            guard !PatchgramRuntime.hideTranscriptionButton else { return }
            PatchgramRuntime.transcriptionService = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedTranscriptionService(value) }).start()
        },
        updateHideTranscriptionButton: { value in
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
                var updated = current
                updated.hideTranscriptionButton = value
                return updated
            }).start()
        },
        presentTranslationServicePicker: { currentService in
            patchgramPresentSelector(
                context: context,
                sourceNode: findTranslationServiceNode?(),
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: presentControllerImpl,
                options: patchgramAvailableTranslationServiceTitles().map { option in
                    (title: patchgramLocalized(option.title), isSelected: currentService == option.value, action: {
                        PatchgramRuntime.translationService = option.value
                        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedTranslationService(option.value) }).start()
                    })
                }
            )
        },
        presentTranscriptionServicePicker: { currentService in
            guard !PatchgramRuntime.hideTranscriptionButton else { return }
            patchgramPresentSelector(
                context: context,
                sourceNode: findTranscriptionServiceNode?(),
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: presentControllerImpl,
                options: patchgramTranscriptionServiceTitles.map { option in
                    (title: patchgramLocalized(option.title), isSelected: currentService == option.value, action: {
                        guard !PatchgramRuntime.hideTranscriptionButton else { return }
                        PatchgramRuntime.transcriptionService = option.value
                        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedTranscriptionService(option.value) }).start()
                    })
                }
            )
        },
        updateLoginCodeSpoiler: { value in
            let apply: () -> Void = {
                PatchgramRuntime.loginCodeSpoiler = value
                let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedLoginCodeSpoiler(value) }).start()
            }
            if value {
                apply()
            } else {
                confirmDisablingProtection(patchgramLocalized("Without the spoiler, a login code stays readable on screen — to anyone standing next to you, and in any screenshot of the chat. The code alone is enough to sign in to your account."), apply)
            }
        },
        updateLoginCodeCaptureProtection: { value in
            let apply: () -> Void = {
                PatchgramRuntime.loginCodeCaptureProtection = value
                let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedLoginCodeCaptureProtection(value) }).start()
            }
            if value {
                apply()
            } else {
                confirmDisablingProtection(patchgramLocalized("Screenshots and screen recordings of that chat will capture the code — including recordings made by another app or by a screen-sharing session you forgot was running."), apply)
            }
        },
        updateWalletSecretCaptureProtection: { value in
            let apply: () -> Void = {
                PatchgramRuntime.walletSecretCaptureProtection = value
                let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
                    var updated = current
                    updated.walletSecretCaptureProtection = value
                    return updated
                }).start()
            }
            if value {
                apply()
            } else {
                confirmDisablingProtection(patchgramLocalized("Your seed phrase and private key will be visible in screenshots and screen recordings. Anyone with them can access your funds."), apply)
            }
        },
        presentRatingDefaultViewPicker: { current in
            patchgramPresentSelector(
                context: context,
                sourceNode: findRatingDefaultViewNode?(),
                alignToLeadingEdge: true,
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: presentControllerImpl,
                options: ["Current", "Future"].enumerated().map { index, title in
                    (title: patchgramLocalized(title), isSelected: current == Int32(index), action: {
                        PatchgramRuntime.ratingDefaultView = Int32(index)
                        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                            var settings = settings
                            settings.ratingDefaultView = Int32(index)
                            return settings
                        }).start()
                    })
                }
            )
        },
        openPage: { page in
            pushControllerImpl?(patchgramMiscController(context: context, page: page))
        },
        openCallsSettings: {
            pushControllerImpl?(patchgramCallsSettingsController(context: context))
        },
        openDeviceName: {
            pushControllerImpl?(patchgramDeviceNameController(context: context))
        },
        updateGlobalDeviceName: { value in
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                var settings = settings
                if settings.globalDeviceName != value {
                    settings.globalDeviceName = value
                    // Switching on gives every account the name again, the ones renamed by hand too.
                    if value {
                        settings.globalDeviceNameRevision += 1
                    }
                }
                return settings
            }).start()
        },
        editGlobalDeviceName: { current in
            let currentName = current ?? PatchgramDeviceName.systemName
            presentControllerImpl?(promptController(
                context: context,
                text: patchgramLocalized("Device Name"),
                titleFont: .bold,
                subtitle: patchgramLocalized("Every account signed in on this device shows this name in its list of devices. Leave the field empty to restore the default one."),
                value: currentName,
                placeholder: PatchgramDeviceName.systemName,
                characterLimit: PatchgramDeviceName.maximumLength,
                apply: { value in
                    guard let value else {
                        return
                    }
                    let name = PatchgramDeviceName.normalized(value)
                    let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                        var settings = settings
                        if settings.globalDeviceNameValue != name {
                            settings.globalDeviceNameValue = name
                            // A new name reaches every account, the ones renamed by hand too.
                            if settings.globalDeviceName {
                                settings.globalDeviceNameRevision += 1
                            }
                        }
                        return settings
                    }).start()
                }
            ))
        }
    )

    // Search inside this section. Premium-only rows never enter `entries` for an account without
    // them, so an empty query and a matching one are equally unable to surface a paid switch.
    let search = PatchgramSettingsSectionSearch()
    let rowReveal = PatchgramRowRevealAnimation()
    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.patchgramSettings, ApplicationSpecificSharedDataKeys.experimentalUISettings]),
        PatchgramPremiumManager.shared.state,
        protectionRevisionPromise.get(),
        search.state
    )
    |> deliverOnMainQueue
    |> map { presentationData, sharedData, premiumState, protectionRevision, searchState -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.patchgramSettings]?.get(PatchgramSettings.self) ?? PatchgramSettings.defaultSettings
        var entries: [PatchgramMiscEntry] = [
            .stories,
            .calls,
            .boosts,
            .translators,
            .telegramCodes,
            .downloader,
            .rating
        ]
        entries.append(.downloadsHeader)
        entries.append(.downloadTikTokFromLink(settings.downloadTikTokFromLink))
        if settings.downloadTikTokFromLink {
            entries.append(.tikTokDownloadType(settings.tikTokDownloadType))
            // The caption options apply to downloaded videos only; a link preview carries TikTok's own.
            if settings.tikTokDownloadType == 0 {
                entries.append(.tikTokRichMessage(settings.tikTokRichMessage))
                entries.append(.tikTokDescription(settings.tikTokDescription))
                entries.append(.tikTokAuthor(settings.tikTokAuthor))
            }
            entries.append(.tikTokSourceLink(settings.tikTokSourceLink))
        }
        entries.append(.instantViewForXPost(settings.instantViewForXPost))
        entries.append(.otherSitesHeader)
        entries.append(.linkDownloadOtherSites(settings.linkDownloadOtherSites))
        if settings.linkDownloadOtherSites {
            entries.append(.linkDownloadRichMessage(settings.linkDownloadRichMessage))
            entries.append(.linkDownloadSourceLink(settings.linkDownloadSourceLink))
        }
        entries.append(.linkDownloadOtherSitesInfo)
        entries.append(.downloadQualityHeader)
        entries.append(.linkDownloadVideoQuality(settings.linkDownloadVideoQuality))
        entries.append(.linkDownloadMode(settings.linkDownloadMode))
        // The format matters only when the download carries sound.
        if settings.linkDownloadMode != 2 {
            entries.append(.linkDownloadAudioFormat(settings.linkDownloadAudioFormat))
        }
        entries.append(.downloadQualityInfo)
        entries.append(.boostsHeader)
        entries.append(.uploadBoost(settings.uploadBoost))
        entries.append(.downloadBoost(settings.downloadBoost))
        entries.append(.whoisHeader)
        entries.append(.whois(settings.whois))
        entries.append(.whoisInfo)
        entries.append(.calcmulaHeader)
        entries.append(.calcmulaSuggestions(settings.calcmulaSuggestions))
        entries.append(.calcmulaInfo)
        entries.append(.whisperHeader)
        entries.append(.whisperMessages(settings.whisperMessages))
        entries.append(.whisperInfo)
        entries.append(.translationHeader)
        entries.append(.translationService(settings.translationService))
        entries.append(.quickTranslateButton(settings.quickTranslateButton))
        entries.append(.voiceToTextHeader)
        entries.append(.transcriptionService(settings.transcriptionService, !settings.hideTranscriptionButton))
        entries.append(.hideTranscriptionButton(settings.hideTranscriptionButton))
        entries.append(.telegramCodesHeader)
        entries.append(.loginCodeSpoiler(settings.loginCodeSpoiler, protectionRevision))
        entries.append(.loginCodeCaptureProtection(settings.loginCodeCaptureProtection, protectionRevision))
        entries.append(.telegramCodesInfo)
        entries.append(.sessionsHeader)
        entries.append(.changeDeviceName)
        entries.append(.globalDeviceName(settings.globalDeviceName, settings.globalDeviceNameValue))
        entries.append(.sessionsInfo)
        entries.append(.moneyHeader)
        entries.append(.walletSecretCaptureProtection(settings.walletSecretCaptureProtection, protectionRevision))
        entries.append(.moneyProtectionInfo)
        entries.append(.ratingHeader)
        entries.append(.ratingDefaultView(settings.ratingDefaultView))
        entries.append(.ratingShowRemaining(settings.ratingShowRemaining))
        entries = entries.filter { entry in
            switch page {
            case .main:
                return ![PatchgramMiscSection.downloads.rawValue, PatchgramMiscSection.otherSites.rawValue, PatchgramMiscSection.downloadQuality.rawValue, PatchgramMiscSection.boosts.rawValue, PatchgramMiscSection.translation.rawValue, PatchgramMiscSection.voiceToText.rawValue, PatchgramMiscSection.telegramCodes.rawValue, PatchgramMiscSection.sessions.rawValue, PatchgramMiscSection.money.rawValue, PatchgramMiscSection.rating.rawValue].contains(entry.section)
            case .downloader:
                return entry.section == PatchgramMiscSection.downloads.rawValue || entry.section == PatchgramMiscSection.otherSites.rawValue || entry.section == PatchgramMiscSection.downloadQuality.rawValue
            case .boosts:
                return entry.section == PatchgramMiscSection.boosts.rawValue
            case .translators:
                return entry.section == PatchgramMiscSection.translation.rawValue || entry.section == PatchgramMiscSection.voiceToText.rawValue
            case .telegramCodes:
                return entry.section == PatchgramMiscSection.telegramCodes.rawValue || entry.section == PatchgramMiscSection.sessions.rawValue || entry.section == PatchgramMiscSection.money.rawValue
            case .rating:
                return entry.section == PatchgramMiscSection.rating.rawValue
            }
        }
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized(page.title)), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let localizedEntries = patchgramLocalizedEntries(entries, language: settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode))
        let displayedEntries = page == .main ? search.filterEntries(localizedEntries, query: searchState.query, presentationData: ItemListPresentationData(presentationData), arguments: arguments) : localizedEntries
        let preparedEntries = patchgramPrepareDeepLinkEntries(displayedEntries, focus: deepLinkFocus)
        let animateRowReveal = rowReveal.shouldAnimate(preparedEntries)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: preparedEntries, style: .blocks, searchItem: page == .main ? search.searchItem(presentationData: ItemListPresentationData(presentationData), state: searchState) : nil, footerItem: page == .main ? search.footerItem(presentationData: ItemListPresentationData(presentationData), state: searchState) : nil, initialScrollToItem: deepLinkFocus?.initialScrollToItem() ?? search.initialScrollToItem(), animateChanges: animateRowReveal && searchState.query.isEmpty && !searchState.isSearching)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    deepLinkFocus?.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    if page == .main {
        search.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    }
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    pushControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    getNavigationControllerImpl = { [weak controller] in
        return controller?.navigationController as? NavigationController
    }
    presentInGlobalOverlayImpl = { [weak controller] c in
        controller?.presentInGlobalOverlay(c, with: nil)
    }
    findRatingDefaultViewNode = { [weak controller] in
        return controller?.itemNode(forTag: PatchgramMiscEntryTag.ratingDefaultView) as? ItemListDisclosureItemNode
    }
    findTikTokTypeNode = { [weak controller] in
        return controller?.itemNode(forTag: PatchgramMiscEntryTag.tikTokDownloadType) as? ItemListDisclosureItemNode
    }
    arguments.presentOptionPicker = { [weak controller] tag, options, current, update in
        patchgramPresentSelector(
            context: context,
            sourceNode: controller?.itemNode(forTag: tag) as? ItemListDisclosureItemNode,
            presentInGlobalOverlay: presentInGlobalOverlayImpl,
            presentActionSheet: presentControllerImpl,
            options: options.map { option in
                (title: patchgramLocalized(option.title), isSelected: current == option.value, action: { update(option.value) })
            }
        )
    }
    findDownloadBoostNode = { [weak controller] in
        return controller?.itemNode(forTag: PatchgramMiscEntryTag.downloadBoost) as? ItemListDisclosureItemNode
    }
    findTranslationServiceNode = { [weak controller] in
        return controller?.itemNode(forTag: PatchgramMiscEntryTag.translationService) as? ItemListDisclosureItemNode
    }
    findTranscriptionServiceNode = { [weak controller] in
        return controller?.itemNode(forTag: PatchgramMiscEntryTag.transcriptionService) as? ItemListDisclosureItemNode
    }
    return controller
}

// MARK: - Custom pitch slider item (-10...10)

final class PatchgramValueSliderItem: ListViewItem, ItemListItem {
    let theme: PresentationTheme
    let systemStyle: ItemListSystemStyle
    let title: String
    let value: Int32
    let range: ClosedRange<CGFloat>
    let formatValue: (Int32) -> String
    let discreteTitles: [String]?
    let sectionId: ItemListSectionId
    let updated: (Int32) -> Void
    let tag: ItemListItemTag? = nil

    init(theme: PresentationTheme, systemStyle: ItemListSystemStyle = .glass, title: String, value: Int32, range: ClosedRange<CGFloat>, formatValue: @escaping (Int32) -> String, discreteTitles: [String]? = nil, sectionId: ItemListSectionId, updated: @escaping (Int32) -> Void) {
        self.theme = theme
        // Every list item resolves the style in its init, so that Old Design is answered for once, here,
        // rather than at each place that reads it.
        self.systemStyle = systemStyle.patchgramResolved
        self.title = title
        self.value = value
        self.range = range
        self.formatValue = formatValue
        self.discreteTitles = discreteTitles
        self.sectionId = sectionId
        self.updated = updated
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = PatchgramValueSliderItemNode(discreteTitles: self.discreteTitles)
            let (layout, apply) = node.asyncLayout()(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
            node.contentSize = layout.contentSize
            node.insets = layout.insets
            Queue.mainQueue().async {
                completion(node, {
                    return (nil, { _ in apply() })
                })
            }
        }
    }

    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            if let nodeValue = node() as? PatchgramValueSliderItemNode {
                let makeLayout = nodeValue.asyncLayout()
                async {
                    let (layout, apply) = makeLayout(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
                    Queue.mainQueue().async {
                        completion(layout, { _ in apply() })
                    }
                }
            }
        }
    }
}

private func patchgramFormatPitchValue(_ value: Int32) -> String {
    if value > 0 {
        return "+\(value)"
    }
    return "\(value)"
}

private final class PatchgramValueSliderItemNode: ListViewItemNode, ItemListItemNode, ItemListNavigationHighlightNode {

    // A row shown or hidden under a switch fades like the stock ItemList rows. Without these the row stayed
    // opaque until the list removed it, while the rows below slid up over it.
    override func animateInsertion(_ currentTimestamp: Double, duration: Double, options: ListViewItemAnimationOptions) {
        self.layer.allowsGroupOpacity = true
        self.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.4, completion: { [weak self] _ in
            self?.layer.allowsGroupOpacity = false
        })
    }

    override func animateRemoved(_ currentTimestamp: Double, duration: Double) {
        self.layer.allowsGroupOpacity = true
        self.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false)
    }
    private let backgroundNode: ASDisplayNode
    private let topStripeNode: ASDisplayNode
    private let bottomStripeNode: ASDisplayNode
    private let maskNode: ASImageNode
    private let titleNode: TextNode
    private let valueNode: TextNode
    private let tickNodes: [TextNode]
    private let slider = ComponentView<Empty>()

    private var item: PatchgramValueSliderItem?
    // Where the finger left the thumb, unrounded, and the whole value last handed to `updated`.
    //
    // A drag reports every point it passes. Each report used to go to `updated` — a settings write
    // and a rebuild of the whole list — and the rebuilt row then put the thumb back on the rounded
    // stored value, pulling it from under the finger: the slider stuttered and lagged behind. Now only
    // a change of the whole value is reported, and while the stored value is the one the finger
    // produced, the thumb stays where the finger put it.
    private var userSliderValue: CGFloat?
    private var lastReportedValue: Int32?
    // What the value label and tick labels were last laid out against, so a drag can redraw them at
    // once instead of when the settings write comes back as a rebuild a moment later.
    private var labelLayoutParams: ListViewItemLayoutParams?

    var navigationHighlightFrame: CGRect {
        return self.maskNode.supernode != nil && self.maskNode.image != nil ? self.maskNode.frame : self.backgroundNode.frame
    }

    var tag: ItemListItemTag? { return nil }

    init(discreteTitles: [String]?) {
        self.backgroundNode = ASDisplayNode()
        self.backgroundNode.isLayerBacked = true
        self.topStripeNode = ASDisplayNode()
        self.topStripeNode.isLayerBacked = true
        self.bottomStripeNode = ASDisplayNode()
        self.bottomStripeNode.isLayerBacked = true
        self.maskNode = ASImageNode()
        self.titleNode = TextNode()
        self.titleNode.isUserInteractionEnabled = false
        self.valueNode = TextNode()
        self.valueNode.isUserInteractionEnabled = false
        self.tickNodes = (discreteTitles ?? []).map { _ in
            let node = TextNode()
            node.isUserInteractionEnabled = false
            node.displaysAsynchronously = false
            return node
        }

        super.init(layerBacked: false)

        self.addSubnode(self.titleNode)
        self.addSubnode(self.valueNode)
        for node in self.tickNodes {
            self.addSubnode(node)
        }
    }

    // Lays the value label (and the discrete tick labels) out for `value` right away, on the main
    // thread, using the item and geometry of the last real layout.
    private func applyDisplayedValue(_ value: Int32) {
        guard let item = self.item, let params = self.labelLayoutParams else {
            return
        }
        let (valueLayout, valueApply) = TextNode.asyncLayout(self.valueNode)(TextNodeLayoutArguments(attributedString: NSAttributedString(string: item.formatValue(value), font: Font.regular(17.0), textColor: item.theme.list.itemSecondaryTextColor), backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: params.width, height: .greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
        let _ = valueApply()
        self.valueNode.frame = CGRect(origin: CGPoint(x: params.width - params.rightInset - 16.0 - valueLayout.size.width, y: 14.0), size: valueLayout.size)

        if let titles = item.discreteTitles, titles.count > 1, titles.count <= self.tickNodes.count {
            let selectedIndex = Int(value) - Int(item.range.lowerBound)
            let delta = (params.width - params.leftInset - params.rightInset - 25.0 * 2.0) / CGFloat(titles.count - 1)
            for i in 0 ..< titles.count {
                let isSelected = i == selectedIndex
                let attributed = NSAttributedString(string: titles[i], font: isSelected ? Font.semibold(13.0) : Font.regular(13.0), textColor: isSelected ? item.theme.list.itemPrimaryTextColor : item.theme.list.itemSecondaryTextColor)
                let (tickLayout, tickApply) = TextNode.asyncLayout(self.tickNodes[i])(TextNodeLayoutArguments(attributedString: attributed, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: params.width, height: .greatestFiniteMagnitude), alignment: .center, lineSpacing: 0.0, cutout: nil, insets: UIEdgeInsets()))
                let _ = tickApply()
                let leftEdge = params.leftInset + 12.0
                let rightEdge = params.width - params.rightInset - 12.0
                let position = params.leftInset + 25.0 + delta * CGFloat(i)
                let origin = max(leftEdge, min(rightEdge - tickLayout.size.width, position - tickLayout.size.width / 2.0))
                self.tickNodes[i].frame = CGRect(origin: CGPoint(x: origin, y: 90.0), size: tickLayout.size)
            }
        }
    }

    func asyncLayout() -> (_ item: PatchgramValueSliderItem, _ params: ListViewItemLayoutParams, _ neighbors: ItemListNeighbors) -> (ListViewItemNodeLayout, () -> Void) {
        let makeTitleLayout = TextNode.asyncLayout(self.titleNode)
        let makeValueLayout = TextNode.asyncLayout(self.valueNode)
        let makeTickLayouts = self.tickNodes.map { TextNode.asyncLayout($0) }

        return { item, params, neighbors in
            let leftInset: CGFloat = 16.0 + params.leftInset
            let value = max(Int32(item.range.lowerBound), min(Int32(item.range.upperBound), item.value))

            let (titleLayout, titleApply) = makeTitleLayout(TextNodeLayoutArguments(attributedString: NSAttributedString(string: item.title, font: Font.regular(17.0), textColor: item.theme.list.itemPrimaryTextColor), backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: params.width, height: .greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
            let (valueLayout, valueApply) = makeValueLayout(TextNodeLayoutArguments(attributedString: NSAttributedString(string: item.formatValue(value), font: Font.regular(17.0), textColor: item.theme.list.itemSecondaryTextColor), backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: params.width, height: .greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))

            // Match the debug click-count slider: fixed stops, labels below, selected label bold.
            var tickLayouts: [(TextNodeLayout, () -> TextNode)] = []
            if let titles = item.discreteTitles {
                let selectedIndex = Int(value) - Int(item.range.lowerBound)
                for i in 0 ..< titles.count {
                    let isSelected = i == selectedIndex
                    let attributed = NSAttributedString(string: titles[i], font: isSelected ? Font.semibold(13.0) : Font.regular(13.0), textColor: isSelected ? item.theme.list.itemPrimaryTextColor : item.theme.list.itemSecondaryTextColor)
                    tickLayouts.append(makeTickLayouts[i](TextNodeLayoutArguments(attributedString: attributed, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: params.width, height: .greatestFiniteMagnitude), alignment: .center, lineSpacing: 0.0, cutout: nil, insets: UIEdgeInsets())))
                }
            }

            let contentSize = CGSize(width: params.width, height: item.discreteTitles == nil ? 88.0 : 118.0)
            let insets = itemListNeighborsGroupedInsets(neighbors, params)
            let separatorHeight = UIScreenPixel
            let layout = ListViewItemNodeLayout(contentSize: contentSize, insets: insets)
            let layoutSize = layout.size

            return (layout, { [weak self] in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.item = item

                strongSelf.backgroundNode.backgroundColor = item.theme.list.itemBlocksBackgroundColor
                strongSelf.topStripeNode.backgroundColor = item.theme.list.itemBlocksSeparatorColor
                strongSelf.bottomStripeNode.backgroundColor = item.theme.list.itemBlocksSeparatorColor
                if strongSelf.backgroundNode.supernode == nil {
                    strongSelf.insertSubnode(strongSelf.backgroundNode, at: 0)
                }
                if strongSelf.topStripeNode.supernode == nil {
                    strongSelf.insertSubnode(strongSelf.topStripeNode, at: 1)
                }
                if strongSelf.bottomStripeNode.supernode == nil {
                    strongSelf.insertSubnode(strongSelf.bottomStripeNode, at: 2)
                }
                if strongSelf.maskNode.supernode == nil {
                    strongSelf.insertSubnode(strongSelf.maskNode, at: 3)
                }

                let hasCorners = itemListHasRoundedBlockLayout(params)
                var hasTopCorners = false
                var hasBottomCorners = false
                switch neighbors.top {
                case .sameSection(false):
                    strongSelf.topStripeNode.isHidden = true
                default:
                    hasTopCorners = true
                    strongSelf.topStripeNode.isHidden = hasCorners
                }
                switch neighbors.bottom {
                case .sameSection(false):
                    strongSelf.bottomStripeNode.isHidden = false
                default:
                    hasBottomCorners = true
                    strongSelf.bottomStripeNode.isHidden = hasCorners
                }
                strongSelf.maskNode.image = hasCorners ? PresentationResourcesItemList.cornersImage(item.theme, top: hasTopCorners, bottom: hasBottomCorners, glass: item.systemStyle == .glass) : nil
                strongSelf.backgroundNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: params.width, height: contentSize.height + min(insets.top, separatorHeight) + min(insets.bottom, separatorHeight)))
                strongSelf.maskNode.frame = strongSelf.backgroundNode.frame.inset(by: UIEdgeInsets(top: 0.0, left: params.leftInset, bottom: 0.0, right: params.rightInset))
                strongSelf.topStripeNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: layoutSize.width, height: separatorHeight))
                strongSelf.bottomStripeNode.frame = CGRect(origin: CGPoint(x: 0.0, y: contentSize.height), size: CGSize(width: layoutSize.width, height: separatorHeight))

                let _ = titleApply()
                let _ = valueApply()
                strongSelf.titleNode.frame = CGRect(origin: CGPoint(x: leftInset, y: 14.0), size: titleLayout.size)
                strongSelf.valueNode.frame = CGRect(origin: CGPoint(x: params.width - params.rightInset - 16.0 - valueLayout.size.width, y: 14.0), size: valueLayout.size)

                let sliderContent: SliderComponent.Content
                if let titles = item.discreteTitles {
                    sliderContent = .discrete(.init(
                        valueCount: titles.count,
                        value: Int(value) - Int(item.range.lowerBound),
                        markPositions: true,
                        valueUpdated: { [weak self] position in
                            guard let self, let item = self.item else { return }
                            let position = max(0, min(titles.count - 1, position))
                            let newValue = Int32(item.range.lowerBound) + Int32(position)
                            if newValue != (self.lastReportedValue ?? item.value) {
                                self.lastReportedValue = newValue
                                self.applyDisplayedValue(newValue)
                                item.updated(newValue)
                            }
                        }
                    ))
                } else {
                    // An outside change (another device, a profile) moves the thumb as before. While a
                    // reported value has not come back yet, a rebuild carrying an older value is not
                    // one: the list is just catching up with the finger.
                    let awaitsReportedValue = strongSelf.lastReportedValue != nil && strongSelf.lastReportedValue != value
                    if !awaitsReportedValue, let userSliderValue = strongSelf.userSliderValue, Int32(max(item.range.lowerBound, min(item.range.upperBound, userSliderValue.rounded()))) != value {
                        strongSelf.userSliderValue = nil
                    }
                    sliderContent = .continuous(.init(
                        value: strongSelf.userSliderValue ?? CGFloat(value),
                        range: item.range,
                        valueUpdated: { [weak self] newValue in
                            guard let self, let item = self.item else { return }
                            self.userSliderValue = newValue
                            let roundedValue = Int32(max(item.range.lowerBound, min(item.range.upperBound, newValue.rounded())))
                            if roundedValue != (self.lastReportedValue ?? item.value) {
                                self.lastReportedValue = roundedValue
                                self.applyDisplayedValue(roundedValue)
                                item.updated(roundedValue)
                            }
                        }
                    ))
                }
                if strongSelf.lastReportedValue == value {
                    strongSelf.lastReportedValue = nil
                }

                let sliderSize = strongSelf.slider.update(
                    transition: .immediate,
                    component: AnyComponent(
                        SliderComponent(
                            content: sliderContent,
                            useNative: true,
                            trackBackgroundColor: item.theme.list.itemSwitchColors.frameColor,
                            trackForegroundColor: item.theme.list.itemAccentColor
                        )
                    ),
                    environment: {},
                    containerSize: CGSize(width: params.width - params.leftInset - params.rightInset - 15.0 * 2.0, height: 44.0)
                )
                if let sliderView = strongSelf.slider.view {
                    if sliderView.superview == nil {
                        strongSelf.view.addSubview(sliderView)
                    }
                    sliderView.frame = CGRect(origin: CGPoint(x: params.leftInset + floorToScreenPixels((params.width - params.leftInset - params.rightInset - sliderSize.width) / 2.0), y: 44.0), size: sliderSize)
                }

                if tickLayouts.count > 1 {
                    let delta = (params.width - params.leftInset - params.rightInset - 25.0 * 2.0) / CGFloat(tickLayouts.count - 1)
                    for i in 0 ..< tickLayouts.count {
                        let (tickLayout, tickApply) = tickLayouts[i]
                        let _ = tickApply()
                        let leftEdge = params.leftInset + 12.0
                        let rightEdge = params.width - params.rightInset - 12.0
                        let position = params.leftInset + 25.0 + delta * CGFloat(i)
                        let origin = max(leftEdge, min(rightEdge - tickLayout.size.width, position - tickLayout.size.width / 2.0))
                        strongSelf.tickNodes[i].frame = CGRect(origin: CGPoint(x: origin, y: 90.0), size: tickLayout.size)
                    }
                }

                strongSelf.labelLayoutParams = params
                // A rebuild still carrying an older stored value must not pull the labels back from
                // the value the finger is on.
                if let lastReportedValue = strongSelf.lastReportedValue {
                    strongSelf.applyDisplayedValue(lastReportedValue)
                }
            })
        }
    }
}

// MARK: - Recording settings

private final class PatchgramRecordSettingsArguments {
    let autoTune: PatchgramAutoTuneArguments
    let presentFormatPicker: (Int32) -> Void
    let updateAutoRecord: (Bool) -> Void
    let presentVoiceCapturePicker: (Int32) -> Void
    let updateCustomPitchEnabled: (Bool) -> Void
    let updateCustomPitch: (Int32) -> Void
    var updateVoiceSoundcheck: (Bool) -> Void = { _ in }

    init(autoTune: PatchgramAutoTuneArguments, presentFormatPicker: @escaping (Int32) -> Void, updateAutoRecord: @escaping (Bool) -> Void, presentVoiceCapturePicker: @escaping (Int32) -> Void, updateCustomPitchEnabled: @escaping (Bool) -> Void, updateCustomPitch: @escaping (Int32) -> Void) {
        self.autoTune = autoTune
        self.presentFormatPicker = presentFormatPicker
        self.updateAutoRecord = updateAutoRecord
        self.presentVoiceCapturePicker = presentVoiceCapturePicker
        self.updateCustomPitchEnabled = updateCustomPitchEnabled
        self.updateCustomPitch = updateCustomPitch
    }
}

private enum PatchgramRecordSettingsSection: Int32 {
    case format
    case options
    case pitch
    case soundcheck
}

private enum PatchgramRecordSettingsEntryTag: ItemListItemTag, Equatable {
    case format
    case voiceCapture

    func isEqual(to other: ItemListItemTag) -> Bool {
        if let other = other as? PatchgramRecordSettingsEntryTag {
            return self == other
        }
        return false
    }
}

private enum PatchgramRecordSettingsEntry: ItemListNodeEntry {
    case format(Int32)
    case voiceCapture(Int32)
    case voiceCaptureFooter
    case autoRecord(Bool)
    case autoRecordFooter
    case customPitch(Bool)
    case customPitchValue(PresentationTheme, Int32)
    case customPitchFooter
    case autoTune(Bool)
    case autoTuneKey(Int32)
    case autoTuneScale(Int32)
    case autoTuneStrength(PresentationTheme, Int32)
    case autoTuneInfo
    case voiceSoundcheck(Bool)
    case voiceSoundcheckInfo

    var section: ItemListSectionId {
        switch self {
        case .voiceSoundcheck, .voiceSoundcheckInfo:
            return PatchgramRecordSettingsSection.soundcheck.rawValue
        case .autoTune, .autoTuneKey, .autoTuneScale, .autoTuneStrength, .autoTuneInfo:
            return PatchgramRecordSettingsSection.pitch.rawValue
        case .format, .voiceCapture, .voiceCaptureFooter:
            return PatchgramRecordSettingsSection.format.rawValue
        case .autoRecord, .autoRecordFooter:
            return PatchgramRecordSettingsSection.options.rawValue
        case .customPitch, .customPitchValue, .customPitchFooter:
            return PatchgramRecordSettingsSection.pitch.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .autoTune: return 8
        case .autoTuneKey: return 9
        case .autoTuneScale: return 10
        case .autoTuneStrength: return 11
        case .autoTuneInfo: return 12
        case .voiceSoundcheck: return 13
        case .voiceSoundcheckInfo: return 14
        case .format:
            return 0
        case .voiceCapture:
            return 1
        case .voiceCaptureFooter:
            return 2
        case .autoRecord:
            return 3
        case .autoRecordFooter:
            return 4
        case .customPitch:
            return 5
        case .customPitchValue:
            return 6
        case .customPitchFooter:
            return 7
        }
    }

    static func <(lhs: PatchgramRecordSettingsEntry, rhs: PatchgramRecordSettingsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramRecordSettingsArguments
        switch self {
        case let .autoTune(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramAutotune", theme: presentationData.theme), title: patchgramLocalized("Autotune"), value: value, sectionId: self.section, style: .blocks, updated: arguments.autoTune.updateEnabled)
        case let .autoTuneKey(value):
            return PatchgramValueSliderItem(theme: presentationData.theme, title: patchgramLocalized("Autotune key"), value: value, range: 0.0 ... 11.0, formatValue: { patchgramAutoTuneKeyTitles[Int(min(11, max(0, $0)))] }, discreteTitles: patchgramAutoTuneKeyTitles, sectionId: self.section, updated: arguments.autoTune.updateKey)
        case let .autoTuneScale(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Autotune scale"), label: patchgramLocalized(patchgramAutoTuneScaleTitles[Int(min(2, max(0, value)))]), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.autoTune.presentScalePicker(value)
            }, tag: PatchgramAutoTuneEntryTag.scale)
        case let .autoTuneStrength(theme, value):
            return PatchgramValueSliderItem(theme: theme, title: patchgramLocalized("Autotune strength"), value: value, range: 0.0 ... 100.0, formatValue: { "\($0)%" }, sectionId: self.section, updated: arguments.autoTune.updateStrength)
        case .autoTuneInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Tunes your voice to the selected key and scale after custom pitch. At 100%, notes snap fully to the scale.")), sectionId: self.section)
        case let .format(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Recording type"), label: patchgramCallRecordingFormatTitle(value), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentFormatPicker(value)
            }, tag: PatchgramRecordSettingsEntryTag.format)
        case let .voiceCapture(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Capture voice"), label: patchgramCallVoiceCaptureTitle(value), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentVoiceCapturePicker(value)
            }, tag: PatchgramRecordSettingsEntryTag.voiceCapture)
        case .voiceCaptureFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Which side(s) of the call to include in the saved recording.")), sectionId: self.section)
        case let .autoRecord(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Auto-record"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateAutoRecord)
        case .autoRecordFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Start recording automatically as soon as a call becomes active.")), sectionId: self.section)
        case let .customPitch(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramAutotune", theme: presentationData.theme), title: patchgramLocalized("Custom pitch"), value: value, sectionId: self.section, style: .blocks, updated: arguments.updateCustomPitchEnabled)
        case let .customPitchValue(theme, value):
            return PatchgramValueSliderItem(theme: theme, title: patchgramLocalized("Pitch"), value: value, range: -10.0 ... 10.0, formatValue: patchgramFormatPitchValue, sectionId: self.section, updated: { newValue in
                arguments.updateCustomPitch(newValue)
            })
        case .customPitchFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Changes your voice pitch during calls.")), sectionId: self.section)
        case let .voiceSoundcheck(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMic", theme: presentationData.theme), title: patchgramLocalized("Hear yourself"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateVoiceSoundcheck(value)
            })
        case .voiceSoundcheckInfo:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Your voice with the effects, live. Best with headphones.")), sectionId: self.section)
        }
    }
}

// Internal rather than private: the Calls screen lives in its own file and pushes this one.
func patchgramCallRecordingSettingsController(context: AccountContext, deepLinkEntry: String? = nil) -> ViewController {
    let deepLinkFocus = deepLinkEntry.map { PatchgramSettingsFocus(targetEntry: $0) }
    var presentControllerImpl: ((ViewController) -> Void)?
    var findAutoTuneNode: ((PatchgramAutoTuneEntryTag) -> ItemListDisclosureItemNode?)?
    var presentInGlobalOverlayImpl: ((ViewController) -> Void)?
    var findFormatNode: (() -> ItemListDisclosureItemNode?)?
    var findVoiceCaptureNode: (() -> ItemListDisclosureItemNode?)?

    let updateFormat: (Int32) -> Void = { value in
        PatchgramRuntime.callRecordingFormat = value
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedCallRecordingFormat(value) }).start()
    }
    let updateVoiceCapture: (Int32) -> Void = { value in
        PatchgramRuntime.callRecordingVoiceCapture = value
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedCallRecordingVoiceCapture(value) }).start()
    }

    let arguments = PatchgramRecordSettingsArguments(
        autoTune: patchgramAutoTuneArguments(context: context, isCall: true, sourceNode: { findAutoTuneNode?($0) }, presentInGlobalOverlay: { presentInGlobalOverlayImpl?($0) }, presentActionSheet: { presentControllerImpl?($0) }),
        presentFormatPicker: { currentFormat in
            patchgramPresentSelector(
                context: context,
                sourceNode: findFormatNode?(),
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: presentControllerImpl,
                options: patchgramCallRecordingFormatTitles.map { option in
                    (title: patchgramLocalized(option.title), isSelected: currentFormat == option.value, action: { updateFormat(option.value) })
                }
            )
        },
        updateAutoRecord: { value in
            PatchgramRuntime.autoRecordCalls = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedAutoRecordCalls(value) }).start()
        },
        presentVoiceCapturePicker: { currentCapture in
            patchgramPresentSelector(
                context: context,
                sourceNode: findVoiceCaptureNode?(),
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: presentControllerImpl,
                options: patchgramCallVoiceCaptureTitles.map { option in
                    (title: patchgramLocalized(option.title), isSelected: currentCapture == option.value, action: { updateVoiceCapture(option.value) })
                }
            )
        },
        updateCustomPitchEnabled: { value in
            PatchgramRuntime.customCallPitchEnabled = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedCustomCallPitchEnabled(value) }).start()
        },
        updateCustomPitch: { value in
            PatchgramRuntime.callPitch = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedCallPitch(value) }).start()
        }
    )

    // "Hear yourself" with the call's own pitch and autotune, for as long as this page is open.
    let voiceSoundcheck = PatchgramVoiceSoundcheck(audioSession: context.sharedContext.mediaManager.audioSession, effects: PatchgramVoiceSoundcheck.Effects.calls)
    let voiceSoundcheckActivePromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    arguments.updateVoiceSoundcheck = { value in
        if value {
            voiceSoundcheck.start()
        } else {
            voiceSoundcheck.stop()
        }
        voiceSoundcheckActivePromise.set(voiceSoundcheck.isActive)
    }

    let rowReveal = PatchgramRowRevealAnimation()
    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager),
        voiceSoundcheckActivePromise.get()
    )
    |> deliverOnMainQueue
    |> map { presentationData, sharedData, voiceSoundcheckActive -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData
        var entries: [PatchgramRecordSettingsEntry] = [
            .format(settings.callRecordingFormat),
            .voiceCapture(settings.callRecordingVoiceCapture),
            .voiceCaptureFooter,
            .autoRecord(settings.autoRecordCalls),
            .autoRecordFooter
        ]
        entries.append(.customPitch(settings.customCallPitchEnabled))
        // The slider drops in under the toggle, initially centered (0 = default voice).
        if settings.customCallPitchEnabled {
            entries.append(.customPitchValue(presentationData.theme, settings.callPitch))
        }
        entries.append(.customPitchFooter)
        entries.append(.autoTune(settings.callAutoTuneEnabled))
        if settings.callAutoTuneEnabled {
            if settings.callAutoTuneScale != 2 {
                entries.append(.autoTuneKey(settings.callAutoTuneKey))
            }
            entries.append(.autoTuneScale(settings.callAutoTuneScale))
            entries.append(.autoTuneStrength(presentationData.theme, settings.callAutoTuneStrength))
            entries.append(.autoTuneInfo)
        }
        entries.append(.voiceSoundcheck(voiceSoundcheckActive))
        entries.append(.voiceSoundcheckInfo)
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Settings recording")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let preparedEntries = patchgramPrepareDeepLinkEntries(patchgramLocalizedEntries(entries, language: settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode)), focus: deepLinkFocus)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: preparedEntries, style: .blocks, initialScrollToItem: deepLinkFocus?.initialScrollToItem(), animateChanges: rowReveal.shouldAnimate(preparedEntries))
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    deepLinkFocus?.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    findAutoTuneNode = { [weak controller] tag in
        return controller?.itemNode(forTag: tag) as? ItemListDisclosureItemNode
    }
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    presentInGlobalOverlayImpl = { [weak controller] c in
        controller?.presentInGlobalOverlay(c, with: nil)
    }
    findFormatNode = { [weak controller] in
        return controller?.itemNode(forTag: PatchgramRecordSettingsEntryTag.format) as? ItemListDisclosureItemNode
    }
    findVoiceCaptureNode = { [weak controller] in
        return controller?.itemNode(forTag: PatchgramRecordSettingsEntryTag.voiceCapture) as? ItemListDisclosureItemNode
    }
    // Leaving the page switches "Hear yourself" off.
    let previousDidDisappear = controller.didDisappear
    controller.didDisappear = { animated in
        previousDidDisappear?(animated)
        voiceSoundcheck.stop()
        voiceSoundcheckActivePromise.set(false)
    }
    return controller
}

// MARK: - Settings

private final class PatchgramSettingsPageArguments {
    let openProfiles: () -> Void
    let updateMenuLanguageAutomatic: (Bool) -> Void
    let updateLowercaseInterface: (Bool) -> Void
    var updateShowTouches: (Bool) -> Void = { _ in }
    let presentLanguagePicker: (PatchgramMenuLanguage) -> Void
    let presentProxyModePicker: (PatchgramProxyMode) -> Void
    let updateWsProxyPreferCloudflare: (Bool) -> Void
    let updateDebugClicks: (Int) -> Void
    let presentDebugTypePicker: (Bool) -> Void
    var openCrashLogs: () -> Void = {}
    var refreshBadges: () -> Void = {}
    var updateExperimentalLayer240: (Bool) -> Void = { _ in }
    var updateDiagnosticLogs: (Bool) -> Void = { _ in }
    var openDiagnosticLogs: () -> Void = {}
    let openOriginalDebug: () -> Void

    init(openProfiles: @escaping () -> Void, updateMenuLanguageAutomatic: @escaping (Bool) -> Void, updateLowercaseInterface: @escaping (Bool) -> Void, presentLanguagePicker: @escaping (PatchgramMenuLanguage) -> Void, presentProxyModePicker: @escaping (PatchgramProxyMode) -> Void, updateWsProxyPreferCloudflare: @escaping (Bool) -> Void, updateDebugClicks: @escaping (Int) -> Void, presentDebugTypePicker: @escaping (Bool) -> Void, openOriginalDebug: @escaping () -> Void) {
        self.openProfiles = openProfiles
        self.updateMenuLanguageAutomatic = updateMenuLanguageAutomatic
        self.updateLowercaseInterface = updateLowercaseInterface
        self.presentLanguagePicker = presentLanguagePicker
        self.presentProxyModePicker = presentProxyModePicker
        self.updateWsProxyPreferCloudflare = updateWsProxyPreferCloudflare
        self.updateDebugClicks = updateDebugClicks
        self.presentDebugTypePicker = presentDebugTypePicker
        self.openOriginalDebug = openOriginalDebug
    }
}

private enum PatchgramSettingsPageEntryTag: ItemListItemTag, Equatable {
    case language
    case proxyMode
    case debugType

    func isEqual(to other: ItemListItemTag) -> Bool {
        if let other = other as? PatchgramSettingsPageEntryTag {
            return self == other
        }
        return false
    }
}

private enum PatchgramSettingsPageSection: Int32 {
    case profiles
    case language
    case proxy
    case debugClicks
    case debugType
    case badges
    case apiLayer
    case diagnostics
}

private enum PatchgramSettingsPageEntry: ItemListNodeEntry {
    case profiles
    case profilesFooter
    case languageAutomatic(Bool)
    case language(PatchgramMenuLanguage)
    case lowercaseInterface(Bool)
    case showTouches(Bool)
    case languageFooter
    case proxyHeader
    case proxyMode(PatchgramProxyMode)
    case wsProxyPreferCloudflare(Bool)
    case wsProxyFooter
    case experimentalLayer240(Bool)
    case experimentalLayer240Footer
    case diagnosticLogs(Bool)
    case diagnosticLogsPage
    case diagnosticLogsFooter
    case debugClicksHeader
    case debugClicks(Int)
    case debugClicksFooter
    case debugType(Bool)
    case openOriginalDebug
    case crashLogs
    case refreshBadges

    var section: ItemListSectionId {
        switch self {
        case .profiles, .profilesFooter:
            return PatchgramSettingsPageSection.profiles.rawValue
        case .languageAutomatic, .language, .lowercaseInterface, .showTouches, .languageFooter:
            return PatchgramSettingsPageSection.language.rawValue
        case .proxyHeader, .proxyMode, .wsProxyPreferCloudflare, .wsProxyFooter:
            return PatchgramSettingsPageSection.proxy.rawValue
        case .experimentalLayer240, .experimentalLayer240Footer:
            return PatchgramSettingsPageSection.apiLayer.rawValue
        case .diagnosticLogs, .diagnosticLogsPage, .diagnosticLogsFooter:
            return PatchgramSettingsPageSection.diagnostics.rawValue
        case .debugClicksHeader, .debugClicks, .debugClicksFooter:
            return PatchgramSettingsPageSection.debugClicks.rawValue
        case .refreshBadges:
            return PatchgramSettingsPageSection.badges.rawValue
        case .debugType, .openOriginalDebug, .crashLogs:
            return PatchgramSettingsPageSection.debugType.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .profiles:
            return -2
        case .profilesFooter:
            return -1
        case .languageAutomatic:
            return 0
        case .language:
            return 1
        case .lowercaseInterface:
            return 2
        case .languageFooter:
            return 3
        case .proxyHeader:
            return 4
        case .proxyMode:
            return 5
        case .wsProxyPreferCloudflare:
            return 6
        case .wsProxyFooter:
            return 7
        case .debugClicksHeader:
            return 9
        case .debugClicks:
            return 10
        case .debugClicksFooter:
            return 11
        case .debugType:
            return 12
        case .refreshBadges:
            return 15
        case .crashLogs:
            return 14
        case .openOriginalDebug:
            return 13
        case .showTouches:
            return 17
        case .experimentalLayer240:
            return 18
        case .experimentalLayer240Footer:
            return 19
        case .diagnosticLogs:
            return 20
        case .diagnosticLogsPage:
            return 21
        case .diagnosticLogsFooter:
            return 22
        }
    }

    private var sortIndex: Int32 {
        switch self {
        case .languageFooter:
            return 20
        case .lowercaseInterface:
            return 30
        case .showTouches:
            return 40
        case .experimentalLayer240:
            // After the proxy section (wsProxyFooter is 80), before the debug one (100).
            return 85
        case .experimentalLayer240Footer:
            return 86
        case .diagnosticLogs:
            return 87
        case .diagnosticLogsPage:
            return 88
        case .diagnosticLogsFooter:
            return 89
        default:
            return (self.stableId >= 4 ? self.stableId + 1 : self.stableId) * 10
        }
    }

    static func <(lhs: PatchgramSettingsPageEntry, rhs: PatchgramSettingsPageEntry) -> Bool {
        return lhs.sortIndex < rhs.sortIndex
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramSettingsPageArguments
        switch self {
        case .profiles:
            // No count in the label on purpose: this list is rebuilt only when the settings record
            // or the theme changes, so a number here would sit stale after a profile is created and
            // the user comes back without touching anything else.
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: patchgramSettingsIcon("PatchgramMenuSettings", theme: presentationData.theme), title: patchgramLocalized("Profiles"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openProfiles()
            })
        case .profilesFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Save the Patchgram switches as a named profile, switch between profiles in one tap, and share one as a link.")), sectionId: self.section)
        case let .languageAutomatic(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Match app language"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateMenuLanguageAutomatic(value)
            })
        case let .lowercaseInterface(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Lowercase mode"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateLowercaseInterface(value)
            })
        case let .showTouches(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Show touches"), value: value, maximumNumberOfLines: 0, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateShowTouches(value)
            })
        case .languageFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Patchgram menus follow the language of the app: Russian, or anything based on it, gets the Russian menu. Turn this off to choose the menu language yourself.")), sectionId: self.section)
        case let .language(language):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Language"), label: patchgramMenuLanguageTitle(language), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentLanguagePicker(language)
            }, tag: PatchgramSettingsPageEntryTag.language)
        case .proxyHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("PROXY"), sectionId: self.section)
        case let .proxyMode(mode):
            let label: String
            switch mode {
            case .noProxy:
                label = patchgramLocalized("No proxy")
            case .webSocket:
                label = patchgramLocalized("WS proxy")
            }
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Proxy"), label: label, labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentProxyModePicker(mode)
            }, tag: PatchgramSettingsPageEntryTag.proxyMode)
        case let .wsProxyPreferCloudflare(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Prefer Cloudflare domains"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateWsProxyPreferCloudflare(value)
            })
        case .wsProxyFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Connect through Cloudflare-fronted domains first instead of Telegram's own WebSocket endpoints. Keep this on if your network blocks Telegram — it avoids stalling on the blocked endpoints before falling back.")), sectionId: self.section)
        case let .experimentalLayer240(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Experimental Layer 240"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateExperimentalLayer240(value)
            })
        case .experimentalLayer240Footer:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("API layer 240 instead of 236, for two-camera round videos. Reconnects every account.")), sectionId: self.section)
        case let .diagnosticLogs(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Diagnostic Logs"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.updateDiagnosticLogs(value)
            })
        case .diagnosticLogsPage:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Logs"), label: "", sectionId: self.section, style: .blocks, action: arguments.openDiagnosticLogs)
        case .diagnosticLogsFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Logs every request with its time and answer, and how long chats, search and pickers take to open. Turn on, repeat the problem, send the file from Logs.")), sectionId: self.section)
        case .debugClicksHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("DEBUG"), sectionId: self.section)
        case let .debugClicks(value):
            return PatchgramDebugClicksItem(theme: presentationData.theme, systemStyle: .glass, value: value, sectionId: self.section, updated: { newValue in
                arguments.updateDebugClicks(newValue)
            })
        case .debugClicksFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Number of taps on the Settings tab needed to open the debug menu.")), sectionId: self.section)
        case let .debugType(usePatchgram):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Debug Type"), label: patchgramLocalized(usePatchgram ? "Patchgram" : "Original"), labelStyle: .detailText, sectionId: self.section, style: .blocks, action: {
                arguments.presentDebugTypePicker(usePatchgram)
            }, tag: PatchgramSettingsPageEntryTag.debugType)
        case .refreshBadges:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Reset badge cache and refresh"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: arguments.refreshBadges)
        case .crashLogs:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Crash Logs"), label: "", sectionId: self.section, style: .blocks, action: arguments.openCrashLogs)
        case .openOriginalDebug:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: patchgramLocalized("Open original debug menu"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.openOriginalDebug()
            })

        }
    }
}

private func patchgramSettingsPageController(context: AccountContext, deepLinkEntry: String? = nil) -> ViewController {
    let deepLinkFocus = deepLinkEntry.map { PatchgramSettingsFocus(targetEntry: $0) }
    var pushControllerImpl: ((ViewController) -> Void)?
    var presentControllerImpl: ((ViewController) -> Void)?
    var presentInGlobalOverlayImpl: ((ViewController) -> Void)?
    var findProxyModeNode: (() -> ItemListDisclosureItemNode?)?
    var findDebugTypeNode: (() -> ItemListDisclosureItemNode?)?
    var findLanguageNode: (() -> ItemListDisclosureItemNode?)?

    let updateType: (Bool) -> Void = { usePatchgram in
        PatchgramDebug.setUsePatchgramMenu(usePatchgram)
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
            return settings.withUpdatedUsePatchgramDebugMenu(usePatchgram)
        }).start()
    }

    let updateProxyMode: (PatchgramProxyMode) -> Void = { mode in
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
            return settings.withUpdatedProxyMode(mode)
        }).start()
    }

    let arguments = PatchgramSettingsPageArguments(
        openProfiles: {
            pushControllerImpl?(patchgramSettingsProfilesController(context: context))
        },
        updateMenuLanguageAutomatic: { value in
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedMenuLanguageAutomatic(value) }).start()
        },
        updateLowercaseInterface: { value in
            PatchgramRuntime.lowercaseInterface = value
            patchgramSetLowercaseInterface(value)
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                var settings = settings
                settings.lowercaseInterface = value
                return settings
            }).start()
        },
        presentLanguagePicker: { currentLanguage in
            patchgramPresentSelector(
                context: context,
                sourceNode: findLanguageNode?(),
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: presentControllerImpl,
                options: PatchgramMenuLanguage.allCases.map { language in
                    (title: patchgramMenuLanguageTitle(language), isSelected: currentLanguage == language, action: {
                        patchgramSetMenuLanguage(language)
                        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { $0.withUpdatedMenuLanguage(language) }).start()
                    })
                }
            )
        },
        presentProxyModePicker: { currentMode in
            patchgramPresentSelector(
                context: context,
                sourceNode: findProxyModeNode?(),
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: presentControllerImpl,
                options: [
                    (title: patchgramLocalized("No proxy"), isSelected: currentMode == .noProxy, action: { updateProxyMode(.noProxy) }),
                    (title: patchgramLocalized("WS proxy"), isSelected: currentMode == .webSocket, action: { updateProxyMode(.webSocket) })
                ]
            )
        },
        updateWsProxyPreferCloudflare: { value in
            PatchgramRuntime.wsProxyPreferCloudflare = value
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedWsProxyPreferCloudflare(value)
            }).start()
        },
        updateDebugClicks: { value in
            PatchgramDebug.setActivationClicks(value)
            let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                return settings.withUpdatedDebugActivationClicks(Int32(value))
            }).start()
        },
        presentDebugTypePicker: { usePatchgram in
            patchgramPresentSelector(
                context: context,
                sourceNode: findDebugTypeNode?(),
                presentInGlobalOverlay: presentInGlobalOverlayImpl,
                presentActionSheet: presentControllerImpl,
                options: [
                    (title: patchgramLocalized("Original"), isSelected: !usePatchgram, action: { updateType(false) }),
                    (title: patchgramLocalized("Patchgram"), isSelected: usePatchgram, action: { updateType(true) })
                ]
            )
        },
        openOriginalDebug: {
            if let controller = context.sharedContext.makeDebugSettingsController(context: context) {
                pushControllerImpl?(controller)
            }
        }
    )

    arguments.openCrashLogs = {
        pushControllerImpl?(patchgramCrashLogsController(context: context))
    }

    // Kept on this device only: deliberately not a settings-profile field, so it never reaches the backend.
    arguments.updateShowTouches = { value in
        PatchgramTouchIndicators.isEnabled = value
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
            var settings = settings
            settings.showTouches = value
            return settings
        }).start()
    }

    arguments.refreshBadges = {
        context.resetPatchgramVerificationBadgeCache()
    }

    // Off (layer 236) by default, stored on this device (`PatchgramApiLayer`).
    arguments.updateExperimentalLayer240 = { value in
        PatchgramApiLayer.setExperimentalLayerEnabled(value)
    }

    // Off by default, stored on this device; it keeps Telegram's file log on while it runs (`PatchgramDiagnostics`).
    arguments.updateDiagnosticLogs = { value in
        PatchgramDiagnostics.setEnabled(value)
    }
    arguments.openDiagnosticLogs = {
        pushControllerImpl?(patchgramDiagnosticLogsController(context: context))
    }

    // Search inside this section. Premium-only rows never enter `entries` for an account without
    // them, so an empty query and a matching one are equally unable to surface a paid switch.
    let search = PatchgramSettingsSectionSearch()
    let rowReveal = PatchgramRowRevealAnimation()
    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager),
        search.state,
        PatchgramApiLayer.experimentalLayerEnabledSignal,
        PatchgramDiagnostics.enabledSignal
    )
    |> deliverOnMainQueue
    |> map { presentationData, sharedData, searchState, experimentalLayer240, diagnosticLogs -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData
        patchgramSetMenuLanguage(settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode))

        var entries: [PatchgramSettingsPageEntry] = []
        entries.append(.profiles)
        entries.append(.profilesFooter)
        entries.append(.languageAutomatic(settings.menuLanguageAutomatic))
        if !settings.menuLanguageAutomatic {
            entries.append(.language(settings.menuLanguage))
        }
        entries.append(.languageFooter)
        entries.append(.lowercaseInterface(settings.lowercaseInterface))
        entries.append(.showTouches(settings.showTouches))
        entries.append(.proxyHeader)
        entries.append(.proxyMode(settings.proxyMode))
        if settings.proxyMode == .webSocket {
            entries.append(.wsProxyPreferCloudflare(settings.wsProxyPreferCloudflare))
            entries.append(.wsProxyFooter)
        }
        entries.append(.experimentalLayer240(experimentalLayer240))
        entries.append(.experimentalLayer240Footer)
        entries.append(.diagnosticLogs(diagnosticLogs))
        entries.append(.diagnosticLogsPage)
        entries.append(.diagnosticLogsFooter)
        entries.append(.debugClicksHeader)
        entries.append(.debugClicks(Int(settings.debugActivationClicks)))
        entries.append(.debugClicksFooter)
        entries.append(.debugType(settings.usePatchgramDebugMenu))
        entries.append(.openOriginalDebug)
        entries.append(.crashLogs)
        entries.append(.refreshBadges)

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Settings")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let preparedEntries = patchgramPrepareDeepLinkEntries(search.filterEntries(patchgramLocalizedEntries(entries, language: settings.effectiveMenuLanguage(baseLanguageCode: presentationData.strings.baseLanguageCode)), query: searchState.query, presentationData: ItemListPresentationData(presentationData), arguments: arguments), focus: deepLinkFocus)
        let animateRowReveal = rowReveal.shouldAnimate(preparedEntries)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: preparedEntries, style: .blocks, searchItem: search.searchItem(presentationData: ItemListPresentationData(presentationData), state: searchState), footerItem: search.footerItem(presentationData: ItemListPresentationData(presentationData), state: searchState), initialScrollToItem: deepLinkFocus?.initialScrollToItem() ?? search.initialScrollToItem(), animateChanges: animateRowReveal && searchState.query.isEmpty && !searchState.isSearching)

        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    deepLinkFocus?.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    search.install(in: controller, theme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
    pushControllerImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    presentControllerImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    presentInGlobalOverlayImpl = { [weak controller] c in
        controller?.presentInGlobalOverlay(c, with: nil)
    }
    findProxyModeNode = { [weak controller] in
        return controller?.itemNode(forTag: PatchgramSettingsPageEntryTag.proxyMode) as? ItemListDisclosureItemNode
    }

    findDebugTypeNode = { [weak controller] in
        return controller?.itemNode(forTag: PatchgramSettingsPageEntryTag.debugType) as? ItemListDisclosureItemNode
    }
    findLanguageNode = { [weak controller] in
        return controller?.itemNode(forTag: PatchgramSettingsPageEntryTag.language) as? ItemListDisclosureItemNode
    }

    return controller
}

/// Entry points used by the Premium feature cards; normal settings navigation has no highlight.
func patchgramPremiumFeatureSettingsController(context: AccountContext, feature: PatchgramPremiumFeature) -> ViewController {
    let focus = PatchgramSettingsFocus()
    switch feature {
    case .extendedEssentials:
        return patchgramMessagesController(context: context, extendedEssentials: true, premiumFocus: focus)
    case .accounts:
        return patchgramAccountsController(context: context, premiumFocus: focus)
    case .calls:
        return patchgramCallsSettingsController(context: context, premiumFocus: focus)
    case .export:
        return patchgramMessagesController(context: context, extendedEssentials: true, premiumFocus: focus, focusChatExport: true)
    case .ads:
        return patchgramAppearanceController(context: context, premiumFocus: focus)
    }
}

/// Returns nil for unknown routes or unavailable Premium features.
public func patchgramSettingsDeepLinkController(context: AccountContext, link: PatchgramSettingsDeepLink) -> ViewController? {
    guard link.isAvailable else { return nil }
    switch link.page {
    case "accounts": return patchgramAccountsController(context: context, deepLinkEntry: link.entry)
    case "accounts/manage-list-accounts": return patchgramManageAccountsController(context: context, deepLinkEntry: link.entry)
    case "messages": return patchgramMessagesController(context: context, deepLinkEntry: link.entry)
    case "messages/extended-essentials": return patchgramMessagesController(context: context, extendedEssentials: true, deepLinkEntry: link.entry)
    case "messages/read-actions": return patchgramReadActionsSettingsController(context: context, deepLinkEntry: link.entry)
    case "messages/round-videos-voice-messages": return patchgramAppearanceController(context: context, recordingSettings: true, deepLinkEntry: link.entry)
    case "gifts": return patchgramGiftsController(context: context, deepLinkEntry: link.entry)
    case "appearance": return patchgramAppearanceController(context: context, deepLinkEntry: link.entry)
    case "appearance/chats-channels": return patchgramAppearanceController(context: context, chatsAndChannelsSettings: true, deepLinkEntry: link.entry)
    case "appearance/chats-channels/multipanel": return patchgramMultipanelSettingsController(context: context, deepLinkEntry: link.entry)
    case "misc": return patchgramMiscController(context: context, deepLinkEntry: link.entry)
    case "misc/downloader": return patchgramMiscController(context: context, page: .downloader, deepLinkEntry: link.entry)
    case "misc/upload-download-boost": return patchgramMiscController(context: context, page: .boosts, deepLinkEntry: link.entry)
    case "misc/translators": return patchgramMiscController(context: context, page: .translators, deepLinkEntry: link.entry)
    case "misc/security-sessions": return patchgramMiscController(context: context, page: .telegramCodes, deepLinkEntry: link.entry)
    case "misc/rating": return patchgramMiscController(context: context, page: .rating, deepLinkEntry: link.entry)
    case "settings": return patchgramSettingsPageController(context: context, deepLinkEntry: link.entry)
    case "settings/devices":
        return recentSessionsController(context: context, activeSessionsContext: context.engine.privacy.activeSessions(), webSessionsContext: context.engine.privacy.webSessions(), websitesOnly: false, focusOnItemTag: .currentSession)
    case "settings/device-name": return patchgramDeviceNameController(context: context)
    case "appearance/stickers-emojis-keyboard": return patchgramStickersAndEmojisController(context: context, deepLinkEntry: link.entry)
    case "appearance/new-design": return patchgramNewDesignController(context: context, deepLinkEntry: link.entry)
    case "misc/stories": return patchgramStoriesSettingsController(context: context, deepLinkEntry: link.entry)
    case "misc/calls": return patchgramCallsSettingsController(context: context, deepLinkEntry: link.entry)
    case "misc/calls/settings-recording": return patchgramCallRecordingSettingsController(context: context, deepLinkEntry: link.entry)
    default: return nil
    }
}

extension PatchgramSettingsEntry: PatchgramDeepLinkEntry {
    var deepLinkEntryId: String {
        switch self {
        case .logo: return "logo"
        case .functionsHeader: return "functionsHeader"
        case .premium: return "premium"
        case .accounts: return "accounts"
        case .messages: return "messages"
        case .gifts: return "gifts"
        case .appearance: return "appearance"
        case .misc: return "misc"
        case .settings: return "settings"
        case .aboutHeader: return "aboutHeader"
        case .channel: return "channel"
        case .sourceCode: return "sourceCode"
        case let .searchResult(index, _): return "searchResult\(index)"
        case .searchEmpty: return "searchEmpty"
        }
    }
}

extension PatchgramAccountsEntry: PatchgramDeepLinkEntry {
    var deepLinkEntryId: String {
        switch self {
        case .manageList: return "manageList"
        case .sessionBackup: return "sessionBackup"
        case .unlimitedAccounts: return "unlimitedAccounts"
        case .hidePhone: return "hidePhone"
        case .profileInfoHeader: return "profileInfoHeader"
        case .showProfileId: return "showProfileId"
        case .showDataCenter: return "showDataCenter"
        case .showDataCenterWithId: return "showDataCenterWithId"
        case .showMutualContact: return "showMutualContact"
        case .showChannelJoinedDate: return "showChannelJoinedDate"
        case .showRegistrationDate: return "showRegistrationDate"
        case .profileInfoFooter: return "profileInfoFooter"
        case .nftInfoHeader: return "nftInfoHeader"
        case .nftPurchaseDatePrices: return "nftPurchaseDatePrices"
        case .nftCollectiblePrices: return "nftCollectiblePrices"
        case .nftCollectiblePricesCurrency: return "nftCollectiblePricesCurrency"
        case .myProfileHeader: return "myProfileHeader"
        case .myProfileHidePhone: return "myProfileHidePhone"
        case .myProfileHideId: return "myProfileHideId"
        case .myProfileHideUsernames: return "myProfileHideUsernames"
        case .myProfileHideVisualBalance: return "myProfileHideVisualBalance"
        case .myProfileFooter: return "myProfileFooter"
        case .accountNotifications: return "accountNotifications"
        case .otherProfilesHeader: return "otherProfilesHeader"
        case .otherProfileHidePhone: return "otherProfileHidePhone"
        case .otherProfileHideId: return "otherProfileHideId"
        case .otherProfileHideUsernames: return "otherProfileHideUsernames"
        case .otherProfileHideVisualBalance: return "otherProfileHideVisualBalance"
        case .otherProfileHideBlockedMessages: return "otherProfileHideBlockedMessages"
        case .otherProfilesFooter: return "otherProfilesFooter"
        }
    }
}

extension PatchgramMessagesEntry: PatchgramDeepLinkEntry {
    var deepLinkEntryId: String {
        switch self {
        case .extendedEssentials: return "extendedEssentials"
        case .recordingHeader: return "recordingHeader"
        case .recordingSettings: return "recordingSettings"
        case .alwaysOffline: return "alwaysOffline"
        case .alwaysOfflineSendWarning: return "alwaysOfflineSendWarning"
        case .disableReadMessages: return "disableReadMessages"
        case .readMessagesOnAction: return "readMessagesOnAction"
        case .disableReadMessagesExceptions: return "disableReadMessagesExceptions"
        case .disableWritingStatus: return "disableWritingStatus"
        case .disableWritingStatusExceptions: return "disableWritingStatusExceptions"
        case .localDrafts: return "localDrafts"
        case .sendMessagesWithDelay: return "sendMessagesWithDelay"
        case .sendMessagesWithDelayFooter: return "sendMessagesWithDelayFooter"
        case .extendedHeader: return "extendedHeader"
        case .saveDeletedMessages: return "saveDeletedMessages"
        case .saveDeletedFromBots: return "saveDeletedFromBots"
        case .saveEditHistory: return "saveEditHistory"
        case .extendedCustomize: return "extendedCustomize"
        case .extendedCache: return "extendedCache"
        case .extendedFooter: return "extendedFooter"
        case .contextMenuHeader: return "contextMenuHeader"
        case .contextMenu: return "contextMenu"
        case .readActions: return "readActions"
        case .openMessageMenuOnTap: return "openMessageMenuOnTap"
        case .openMessageMenuOnTapFooter: return "openMessageMenuOnTapFooter"
        case .mediaHeader: return "mediaHeader"
        case .showMediaOrigin: return "showMediaOrigin"
        case .mediaOrigin: return "mediaOrigin"
        case .otherHeader: return "otherHeader"
        case .doubleTapToEditMessages: return "doubleTapToEditMessages"
        case .editTextWhenForwarding: return "editTextWhenForwarding"
        case .sendInlineResultsWithoutVia: return "sendInlineResultsWithoutVia"
        case .sendInlineResultsWithoutViaFooter: return "sendInlineResultsWithoutViaFooter"
        case .messageDeletionEffects: return "messageDeletionEffects"
        case .hideNotifications: return "hideNotifications"
        case .hidePreviewLinks: return "hidePreviewLinks"
        case .disableWidgets: return "disableWidgets"
        case .warnMisleadingLinks: return "warnMisleadingLinks"
        case .warnMisleadingLinksFooter: return "warnMisleadingLinksFooter"
        case .sendMediaInHighQuality: return "sendMediaInHighQuality"
        case .shot: return "shot"
        case .openVideoFilesInGallery: return "openVideoFilesInGallery"
        case .openVideoFilesInGalleryFooter: return "openVideoFilesInGalleryFooter"
        case .forwardedOriginalDate: return "forwardedOriginalDate"
        case .showForwardCounts: return "showForwardCounts"
        case .exactViewCounts: return "exactViewCounts"
        case .rememberSendAsPeer: return "rememberSendAsPeer"
        case .recordingInput: return "recordingInput"
        case .recordingInputFooter: return "recordingInputFooter"
        case .disableTextSpoilers: return "disableTextSpoilers"
        case .disableMediaSpoilers: return "disableMediaSpoilers"
        case .disableSpoilersFooter: return "disableSpoilersFooter"
        case .secondsInMessages: return "secondsInMessages"
        case .secondsInBubbles: return "secondsInBubbles"
        case .secondsInChatList: return "secondsInChatList"
        case .secondsInLastSeen: return "secondsInLastSeen"
        case .secondsInOtherPlaces: return "secondsInOtherPlaces"
        case .secondsInMessagesFooter: return "secondsInMessagesFooter"
        case .protectedContent: return "protectedContent"
        case .chatExportHeader: return "chatExportHeader"
        case .chatExport: return "chatExport"
        case .exportedChats: return "exportedChats"
        case .chatExportFooter: return "chatExportFooter"
        }
    }
}

extension PatchgramProtectedContentEntry: PatchgramDeepLinkEntry {
    var deepLinkEntryId: String {
        switch self {
        case .disableTTL: return "disableTTL"
        case .disableTTLFooter: return "disableTTLFooter"
        case .enableCopy: return "enableCopy"
        case .enableCopyFooter: return "enableCopyFooter"
        }
    }
}

extension PatchgramGiftsEntry: PatchgramDeepLinkEntry {
    var deepLinkEntryId: String {
        switch self {
        case .multiGiftSending: return "multiGiftSending"
        case .multiGiftSendingFooter: return "multiGiftSendingFooter"
        case .chooseGiftRecipients: return "chooseGiftRecipients"
        case .disableCustomGifts: return "disableCustomGifts"
        case .showGiftIds: return "showGiftIds"
        case .giftEmbed: return "giftEmbed"
        case .searchInGifts: return "searchInGifts"
        case .giftCart: return "giftCart"
        case .giftManager: return "giftManager"
        case .skipGiftUpgradeRolling: return "skipGiftUpgradeRolling"
        case .confirmGiftActionsWithTwoStep: return "confirmGiftActionsWithTwoStep"
        case .confirmGiftPurchases: return "confirmGiftPurchases"
        case .confirmGiftSending: return "confirmGiftSending"
        case .confirmGiftTransfers: return "confirmGiftTransfers"
        case .confirmGiftSalesAndOffers: return "confirmGiftSalesAndOffers"
        case .confirmGiftUpgradesAndConversions: return "confirmGiftUpgradesAndConversions"
        case .confirmGiftAuctionsAndCrafting: return "confirmGiftAuctionsAndCrafting"
        case .confirmGiftProfileChanges: return "confirmGiftProfileChanges"
        case .confirmGiftMethod: return "confirmGiftMethod"
        case .confirmGiftPasscode: return "confirmGiftPasscode"
        case .confirmGiftPasscodeReset: return "confirmGiftPasscodeReset"
        case .confirmGiftMethodUnavailable: return "confirmGiftMethodUnavailable"
        case .giftGridMode: return "giftGridMode"
        case .confirmGiftGridSending: return "confirmGiftGridSending"
        case .confirmGiftActionsWithTwoStepFooter: return "confirmGiftActionsWithTwoStepFooter"
        }
    }
}

extension PatchgramAppearanceEntry: PatchgramDeepLinkEntry {
    var deepLinkEntryId: String {
        switch self {
        case .oldDesign: return "oldDesign"
        case .footer: return "footer"
        case .stickersAndEmojisHeader: return "stickersAndEmojisHeader"
        case .stickersAndEmojis: return "stickersAndEmojis"
        case .chatsAndChannels: return "chatsAndChannels"
        case .customizeMoney: return "customizeMoney"
        case .disableCustomBackground: return "disableCustomBackground"
        case .chatAvatarOnlineIndicator: return "chatAvatarOnlineIndicator"
        case .chatLinksEnabled: return "chatLinksEnabled"
        case .multipanel: return "multipanel"
        case .voiceEffectsHeader: return "voiceEffectsHeader"
        case .voiceSoundcheck: return "voiceSoundcheck"
        case .voiceSoundcheckInfo: return "voiceSoundcheckInfo"
        case .designsHeader: return "designsHeader"
        case .newProfileDesign: return "newProfileDesign"
        case .tabsHeader: return "tabsHeader"
        case .tabsPreview: return "tabsPreview"
        case .showContactsTab: return "showContactsTab"
        case .showCallsTab: return "showCallsTab"
        case .showNewsTab: return "showNewsTab"
        case .chatsTabIcon: return "chatsTabIcon"
        case .settingsTabIcon: return "settingsTabIcon"
        case .showTabNames: return "showTabNames"
        case .wideTabBar: return "wideTabBar"
        case .tabBarNotifications: return "tabBarNotifications"
        case .duoChatListBesideChats: return "duoChatListBesideChats"
        case .foldersHeader: return "foldersHeader"
        case .foldersPreview: return "foldersPreview"
        case .foldersAtBottom: return "foldersAtBottom"
        case .hideAllChats: return "hideAllChats"
        case .smallerFolderSpacing: return "smallerFolderSpacing"
        case .allChatsTitle: return "allChatsTitle"
        case .openLastFolder: return "openLastFolder"
        case .folderBadge: return "folderBadge"
        case .recentChatsHeader: return "recentChatsHeader"
        case .recentChatsPreview: return "recentChatsPreview"
        case .recentChatsEnabled: return "recentChatsEnabled"
        case .recentChatsMode: return "recentChatsMode"
        case .recentChatsBottom: return "recentChatsBottom"
        case .recentChatsArchive: return "recentChatsArchive"
        case .recentChatsTypes: return "recentChatsTypes"
        case .recentChatsBadges: return "recentChatsBadges"
        case .chatSwipesHeader: return "chatSwipesHeader"
        case .compactChatList: return "compactChatList"
        case .unlimitedPinnedChats: return "unlimitedPinnedChats"
        case .unlimitedPinnedChatsInfo: return "unlimitedPinnedChatsInfo"
        case .chatListSwipeOptions: return "chatListSwipeOptions"
        case .swipeToDeleteChat: return "swipeToDeleteChat"
        case .suggestReactionHeader: return "suggestReactionHeader"
        case .hideReactions: return "hideReactions"
        case .doubleTapReactions: return "doubleTapReactions"
        case .tripleTapReactions: return "tripleTapReactions"
        case .tripleTapReaction: return "tripleTapReaction"
        case .suggestReactionPreview: return "suggestReactionPreview"
        case .suggestReactionHide: return "suggestReactionHide"
        case .serverSuggestedReactions: return "serverSuggestedReactions"
        case .suggestReactionInfo: return "suggestReactionInfo"
        case .channelsHeader: return "channelsHeader"
        case .disableWelcomeMessage: return "disableWelcomeMessage"
        case .disableChannelJoinedMessage: return "disableChannelJoinedMessage"
        case .disableSimilarChannels: return "disableSimilarChannels"
        case .buttonsHeader: return "buttonsHeader"
        case .settingsMenu: return "settingsMenu"
        case .stickerSizeHeader: return "stickerSizeHeader"
        case .stickerSize: return "stickerSize"
        case .stickerTimestamp: return "stickerTimestamp"
        case .roundVideoSelectCamera: return "roundVideoSelectCamera"
        case .roundVideoRearCamera: return "roundVideoRearCamera"
        case .roundVideoKeepMusic: return "roundVideoKeepMusic"
        case .roundVideoRecordingInput: return "roundVideoRecordingInput"
        case .roundVideoForce60FPS: return "roundVideoForce60FPS"
        case .roundVideoHD: return "roundVideoHD"
        case .rememberVoicePlayback: return "rememberVoicePlayback"
        case .rememberVoicePlaybackInfo: return "rememberVoicePlaybackInfo"
        case .roundVideoForce05Zoom: return "roundVideoForce05Zoom"
        case .roundVideoCustomPitch: return "roundVideoCustomPitch"
        case .roundVideoCustomPitchValue: return "roundVideoCustomPitchValue"
        case .roundVideoPitchInfo: return "roundVideoPitchInfo"
        case .autoTune: return "autoTune"
        case .autoTuneKey: return "autoTuneKey"
        case .autoTuneScale: return "autoTuneScale"
        case .autoTuneStrength: return "autoTuneStrength"
        case .autoTuneInfo: return "autoTuneInfo"
        case .voiceOriginHeader: return "voiceOriginHeader"
        case .showVoiceOrigin: return "showVoiceOrigin"
        case .spoofVoiceOrigin: return "spoofVoiceOrigin"
        case .spoofRoundVideoOrigin: return "spoofRoundVideoOrigin"
        case .galleryHeader: return "galleryHeader"
        case .galleryCamera: return "galleryCamera"
        case .galleryCameraPreview: return "galleryCameraPreview"
        case .pullToNextHeader: return "pullToNextHeader"
        case .pullToNextChannel: return "pullToNextChannel"
        case .pullToNextTopic: return "pullToNextTopic"
        case .adsHeader: return "adsHeader"
        case .disableAds: return "disableAds"
        case .disableProxySponsor: return "disableProxySponsor"
        case .namesHeader: return "namesHeader"
        case .fixInvisibleName: return "fixInvisibleName"
        case .rankColors: return "rankColors"
        case .paidVisualsHeader: return "paidVisualsHeader"
        case .disableAllPaidVisuals: return "disableAllPaidVisuals"
        case .paidVisualsFooter: return "paidVisualsFooter"
        case .patchgramHeader: return "patchgramHeader"
        case .disableVisualBadge: return "disableVisualBadge"
        case .disableBadgeEffect: return "disableBadgeEffect"
        case .myBadges: return "myBadges"
        case .conceptsHeader: return "conceptsHeader"
        case .badTripMode: return "badTripMode"
        case .redo3DEnabled: return "redo3DEnabled"
        case .blackHoleDeletion: return "blackHoleDeletion"
        case .chatSnowfall: return "chatSnowfall"
        }
    }
}

extension PatchgramMiscEntry: PatchgramDeepLinkEntry {
    var deepLinkEntryId: String {
        switch self {
        case .rating: return "rating"
        case .ratingHeader: return "ratingHeader"
        case .ratingDefaultView: return "ratingDefaultView"
        case .ratingShowRemaining: return "ratingShowRemaining"
        case .stories: return "stories"
        case .calls: return "calls"
        case .boosts: return "boosts"
        case .translators: return "translators"
        case .telegramCodes: return "telegramCodes"
        case .downloadsHeader: return "downloadsHeader"
        case .downloadTikTokFromLink: return "downloadTikTokFromLink"
        case .tikTokDownloadType: return "tikTokDownloadType"
        case .tikTokSourceLink: return "tikTokSourceLink"
        case .tikTokDescription: return "tikTokDescription"
        case .tikTokAuthor: return "tikTokAuthor"
        case .tikTokRichMessage: return "tikTokRichMessage"
        case .instantViewForXPost: return "instantViewForXPost"
        case .downloader: return "downloader"
        case .otherSitesHeader: return "otherSitesHeader"
        case .linkDownloadOtherSites: return "linkDownloadOtherSites"
        case .linkDownloadOtherSitesInfo: return "linkDownloadOtherSitesInfo"
        case .linkDownloadRichMessage: return "linkDownloadRichMessage"
        case .linkDownloadSourceLink: return "linkDownloadSourceLink"
        case .downloadQualityHeader: return "downloadQualityHeader"
        case .linkDownloadVideoQuality: return "linkDownloadVideoQuality"
        case .linkDownloadMode: return "linkDownloadMode"
        case .linkDownloadAudioFormat: return "linkDownloadAudioFormat"
        case .downloadQualityInfo: return "downloadQualityInfo"
        case .whoisHeader: return "whoisHeader"
        case .whois: return "whois"
        case .whoisInfo: return "whoisInfo"
        case .calcmulaHeader: return "calcmulaHeader"
        case .calcmulaSuggestions: return "calcmulaSuggestions"
        case .calcmulaInfo: return "calcmulaInfo"
        case .whisperHeader: return "whisperHeader"
        case .whisperMessages: return "whisperMessages"
        case .whisperInfo: return "whisperInfo"
        case .boostsHeader: return "boostsHeader"
        case .uploadBoost: return "uploadBoost"
        case .downloadBoost: return "downloadBoost"
        case .translationHeader: return "translationHeader"
        case .translationService: return "translationService"
        case .quickTranslateButton: return "quickTranslateButton"
        case .voiceToTextHeader: return "voiceToTextHeader"
        case .transcriptionService: return "transcriptionService"
        case .hideTranscriptionButton: return "hideTranscriptionButton"
        case .telegramCodesHeader: return "telegramCodesHeader"
        case .loginCodeSpoiler: return "loginCodeSpoiler"
        case .loginCodeCaptureProtection: return "loginCodeCaptureProtection"
        case .telegramCodesInfo: return "telegramCodesInfo"
        case .sessionsHeader: return "sessionsHeader"
        case .changeDeviceName: return "changeDeviceName"
        case .globalDeviceName: return "globalDeviceName"
        case .sessionsInfo: return "sessionsInfo"
        case .moneyHeader: return "moneyHeader"
        case .walletSecretCaptureProtection: return "walletSecretCaptureProtection"
        case .moneyProtectionInfo: return "moneyProtectionInfo"
        }
    }
}

extension PatchgramRecordSettingsEntry: PatchgramDeepLinkEntry {
    var deepLinkEntryId: String {
        switch self {
        case .format: return "format"
        case .voiceCapture: return "voiceCapture"
        case .voiceCaptureFooter: return "voiceCaptureFooter"
        case .autoRecord: return "autoRecord"
        case .autoRecordFooter: return "autoRecordFooter"
        case .customPitch: return "customPitch"
        case .customPitchValue: return "customPitchValue"
        case .customPitchFooter: return "customPitchFooter"
        case .autoTune: return "autoTune"
        case .autoTuneKey: return "autoTuneKey"
        case .autoTuneScale: return "autoTuneScale"
        case .autoTuneStrength: return "autoTuneStrength"
        case .autoTuneInfo: return "autoTuneInfo"
        case .voiceSoundcheck: return "voiceSoundcheck"
        case .voiceSoundcheckInfo: return "voiceSoundcheckInfo"
        }
    }
}

extension PatchgramSettingsPageEntry: PatchgramDeepLinkEntry {
    var deepLinkEntryId: String {
        switch self {
        case .profiles: return "profiles"
        case .profilesFooter: return "profilesFooter"
        case .languageAutomatic: return "languageAutomatic"
        case .language: return "language"
        case .lowercaseInterface: return "lowercaseInterface"
        case .showTouches: return "showTouches"
        case .languageFooter: return "languageFooter"
        case .proxyHeader: return "proxyHeader"
        case .proxyMode: return "proxyMode"
        case .wsProxyPreferCloudflare: return "wsProxyPreferCloudflare"
        case .experimentalLayer240: return "experimentalLayer240"
        case .experimentalLayer240Footer: return "experimentalLayer240Footer"
        case .diagnosticLogs: return "diagnosticLogs"
        case .diagnosticLogsPage: return "diagnosticLogsPage"
        case .diagnosticLogsFooter: return "diagnosticLogsFooter"
        case .wsProxyFooter: return "wsProxyFooter"
        case .debugClicksHeader: return "debugClicksHeader"
        case .debugClicks: return "debugClicks"
        case .debugClicksFooter: return "debugClicksFooter"
        case .debugType: return "debugType"
        case .openOriginalDebug: return "openOriginalDebug"
        case .crashLogs: return "crashLogs"
        case .refreshBadges: return "refreshBadges"
        }
    }
}

/// The name and description a usage example sheet shows. The description is the client's own, translated; only
/// the video comes from the tips post. Nil for a link that is not a feature's example.
/// A feature's example: its name, its description, and the part of the phone its video shows. Features used from
/// the message field and the panels under it show the bottom of the screen; the video must be recorded to match
/// (docs/patchgram-usage-example-videos.md).
private func patchgramUsageExampleContent(_ link: PatchgramUsageExamples.Link) -> (title: String, text: String, phoneArea: PatchgramUsageExampleScreen.PhoneArea)? {
    switch link {
    case .calcmula:
        return (patchgramLocalized("Calculation suggestions"), patchgramLocalized("End a math expression with “=” in the message field, and its result appears above it. Tap the result to send the expression with its answer."), .bottom)
    case .whisper:
        return (patchgramLocalized("Whisper messages"), patchgramLocalized("Start a message with “w @username” and your text to send a whisper that only this person can open. No need to type the bot's name."), .bottom)
    case .captionTemplate:
        return (patchgramLocalized("Add Caption for Sticker"), patchgramLocalized("Hold a sticker in the sticker panel and choose “Add caption” to send it with a text of your own."), .bottom)
    case .chatLinks:
        return (patchgramLocalized("Chat Links"), patchgramLocalized("Show a chat of another signed-in account in this account's list, pin it and add it to folders. Messages you send there go from the account the chat belongs to."), .top)
    case .featuresChannel:
        return nil
    }
}

/// Opens a feature's "Show example usage": a sheet with the example post's video and the feature's description,
/// with a link to the post itself.
func patchgramOpenUsageExample(context: AccountContext, link: PatchgramUsageExamples.Link, navigationController: NavigationController?) {
    let postUrl = PatchgramUsageExamples.shared.link(link)
    guard let content = patchgramUsageExampleContent(link) else {
        patchgramOpenTipsPost(context: context, url: postUrl, navigationController: navigationController)
        return
    }
    let screen = PatchgramUsageExampleScreen(
        context: context,
        title: content.title,
        text: content.text,
        postUrl: postUrl,
        phoneArea: content.phoneArea,
        strings: PatchgramUsageExampleScreenStrings(
            understood: patchgramLocalized("Got It"),
            openPost: patchgramLocalized("Open Post in Channel")
        ),
        openPost: { [weak navigationController] in
            patchgramOpenTipsPost(context: context, url: postUrl, navigationController: navigationController)
        }
    )
    navigationController?.pushViewController(screen)
}

/// Opens a usage example, a post in the tips channel, over the settings page it was asked from, so a swipe back
/// returns to that page. A t.me link resolves in the app (not forced out to the browser), so the post opens as the
/// channel message it is. Opened as an ordinary link, a chat in a two-column layout (an iPad, unfolded iPhone Duo)
/// replaced the pages above the settings list, and back led to the settings list instead.
func patchgramOpenTipsPost(context: AccountContext, url: String, navigationController: NavigationController?) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let _ = (context.sharedContext.resolveUrl(context: context, peerId: nil, url: url, skipUrlAuth: true)
    |> take(1)
    |> deliverOnMainQueue).startStandalone(next: { resolved in
        guard let navigationController else {
            return
        }
        if case let .channelMessage(peer, messageId, timecode) = resolved {
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(EnginePeer(peer)), subject: .message(id: .id(messageId), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: timecode, setupReply: false), keepStack: .always))
        } else {
            context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: url, forceExternal: false, presentationData: presentationData, navigationController: navigationController, dismissInput: {})
        }
    })
}
