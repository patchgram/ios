import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import ItemListUI
import TelegramPresentationData
import PatchgramDesignCore
import ComponentFlow
import GlassBackgroundComponent
import SearchBarNode
import SearchUI

// Patchgram: a search field for each settings section, filtering that section's own rows. It rides
// at the bottom of the screen as a floating glass pill, the way the system apps do it on iOS 26,
// rather than as the first row of the list. The list keeps a bottom inset the height of the pill, so
// scrolling to the very end leaves the last switch and its footer clear of the bar.
//
// The filter reads the title off the item an entry produces rather than asking every entry enum to
// describe itself: the titles already exist, already carry the menu language, and a screen that
// gains a row gets it in search without anyone remembering to register it.
//
// Rows a person is not entitled to never reach here — the premium-only ones are added inside the
// premium branch of each screen's entry list, so an empty search over a free account cannot surface
// them.
func patchgramSearchableTitle(of item: ListViewItem) -> String? {
    if let item = item as? ItemListExpandableSwitchItem {
        return item.searchableText
    }
    if let item = item as? ItemListSwitchItem {
        return item.title
    }
    if let item = item as? ItemListDisclosureItem {
        return item.title
    }
    if let item = item as? ItemListActionItem {
        return item.title
    }
    if let item = item as? PatchgramValueSliderItem {
        return item.title
    }
    return nil
}

/// The floating search bar, pinned to the bottom of a settings section as an `ItemListController`
/// footer. The footer's reported height becomes the list's bottom inset, which is what keeps the
/// last row from ending up underneath the bar.
final class PatchgramSearchFooterItem: ItemListControllerFooterItem {
    let theme: PresentationTheme
    let placeholder: String
    let query: String
    let updated: (String) -> Void

    init(theme: PresentationTheme, placeholder: String, query: String, updated: @escaping (String) -> Void) {
        self.theme = theme
        self.placeholder = placeholder
        self.query = query
        self.updated = updated
    }

    func isEqual(to: ItemListControllerFooterItem) -> Bool {
        if let other = to as? PatchgramSearchFooterItem {
            // Deliberately not comparing `query` or `updated`: the text field owns the query while
            // the user types, and rebuilding the footer on each keystroke would drop the keyboard.
            // Only a theme or placeholder change needs to re-render the bar.
            return self.theme === other.theme && self.placeholder == other.placeholder
        }
        return false
    }

    func node(current: ItemListControllerFooterItemNode?) -> ItemListControllerFooterItemNode {
        if let current = current as? PatchgramSearchFooterItemNode {
            current.item = self
            return current
        } else {
            return PatchgramSearchFooterItemNode(item: self)
        }
    }
}

final class PatchgramSearchFooterItemNode: ItemListControllerFooterItemNode, UITextFieldDelegate {
    private let backgroundView: GlassBackgroundView
    private let iconNode: ASImageNode
    private let textField: UITextField

    private var pillFrame: CGRect = .zero
    private var validLayout: ContainerViewLayout?

    var item: PatchgramSearchFooterItem {
        didSet {
            self.updateItem()
            if let layout = self.validLayout {
                let _ = self.updateLayout(layout: layout, transition: .immediate)
            }
        }
    }

    init(item: PatchgramSearchFooterItem) {
        self.item = item

        // Same glass material as the rows above it — a flat filled field would read as a leftover
        // from the pre-glass settings screens.
        self.backgroundView = GlassBackgroundView()

        self.iconNode = ASImageNode()
        self.iconNode.displaysAsynchronously = false
        self.iconNode.displayWithoutProcessing = true

        self.textField = UITextField()
        self.textField.font = Font.regular(17.0)
        self.textField.returnKeyType = .search
        self.textField.clearButtonMode = .whileEditing
        self.textField.autocorrectionType = .no
        self.textField.autocapitalizationType = .none

        super.init()

        self.view.addSubview(self.backgroundView)
        self.addSubnode(self.iconNode)
        self.view.addSubview(self.textField)

        self.textField.delegate = self
        self.textField.addTarget(self, action: #selector(self.textChanged), for: .editingChanged)

        self.updateItem()
    }

    @objc private func textChanged() {
        self.item.updated(self.textField.text ?? "")
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return false
    }

    func textFieldShouldClear(_ textField: UITextField) -> Bool {
        self.item.updated("")
        return true
    }

    private func updateItem() {
        let theme = self.item.theme
        self.textField.textColor = theme.list.itemPrimaryTextColor
        self.textField.keyboardAppearance = theme.rootController.keyboardColor.keyboardAppearance
        self.textField.attributedPlaceholder = NSAttributedString(string: self.item.placeholder, font: Font.regular(17.0), textColor: theme.list.itemPlaceholderTextColor)
        self.iconNode.image = generateTintedImage(image: UIImage(bundleImageName: "Components/Search Bar/Loupe"), color: theme.list.itemPlaceholderTextColor)
        // The field text is only pushed from the item when the user is not typing, so a programmatic
        // clear reflects while a keystroke never fights the caret.
        if self.textField.text != self.item.query && !self.textField.isFirstResponder {
            self.textField.text = self.item.query
        }
    }

    override func updateLayout(layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) -> CGFloat {
        self.validLayout = layout

        let theme = self.item.theme
        // Align the pill with the content blocks: the list caps its width at 674pt and centres it, so
        // the bar follows the same side inset.
        let sideInset = max(16.0, floor((layout.size.width - 674.0) / 2.0))
        let leftInset = sideInset + layout.safeInsets.left
        let rightInset = sideInset + layout.safeInsets.right

        let pillHeight: CGFloat = 44.0
        let topInset: CGFloat = 8.0
        let bottomInset: CGFloat = 10.0

        let insets = layout.insets(options: [.input])

        var panelHeight = topInset + pillHeight + bottomInset
        let totalPanelHeight: CGFloat
        if let inputHeight = layout.inputHeight, inputHeight > 0.0 {
            // Keyboard up: sit directly above it (`insets.bottom` already carries the keyboard).
            totalPanelHeight = panelHeight + insets.bottom
        } else {
            // At rest: fold the home-indicator safe area into the reserved height, so the list inset
            // clears both the bar and the safe area.
            panelHeight += insets.bottom
            totalPanelHeight = panelHeight
        }

        let panelMinY = layout.size.height - totalPanelHeight
        let pillFrame = CGRect(x: leftInset, y: panelMinY + topInset, width: max(0.0, layout.size.width - leftInset - rightInset), height: pillHeight)
        self.pillFrame = pillFrame

        transition.updateFrame(view: self.backgroundView, frame: pillFrame)
        self.backgroundView.update(
            size: pillFrame.size,
            cornerRadius: pillFrame.height * 0.5,
            isDark: theme.overallDarkAppearance,
            tintColor: GlassBackgroundView.TintColor(kind: .panel),
            isInteractive: false,
            transition: .immediate
        )

        if let icon = self.iconNode.image {
            let iconOrigin = CGPoint(x: pillFrame.minX + 12.0, y: pillFrame.minY + floor((pillFrame.height - icon.size.height) / 2.0))
            transition.updateFrame(node: self.iconNode, frame: CGRect(origin: iconOrigin, size: icon.size))
        }

        let textLeftInset = pillFrame.minX + 12.0 + (self.iconNode.image?.size.width ?? 0.0) + 6.0
        transition.updateFrame(view: self.textField, frame: CGRect(x: textLeftInset, y: pillFrame.minY, width: max(0.0, pillFrame.maxX - textLeftInset - 12.0), height: pillFrame.height))

        // The list's bottom inset is the larger of this and the keyboard, so with the keyboard up the height
        // reported must include it, or the pill riding above the keyboard covers the list's last rows. At rest
        // the two are the same.
        return totalPanelHeight
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // Only the pill captures touches; the transparent margins on either side pass through to the
        // list, so the content stays scrollable right up to the bar.
        return self.pillFrame.contains(point)
    }
}

/// Builds the floating bottom search bar for a settings section. Pair it with
/// `filterEntries` on the same query.
func patchgramSearchFooterItem(presentationData: ItemListPresentationData, query: String, updated: @escaping (String) -> Void) -> PatchgramSearchFooterItem {
    return PatchgramSearchFooterItem(theme: presentationData.theme, placeholder: patchgramLocalized("Search"), query: query, updated: updated)
}

// MARK: - Old Design: navigation-bar search, the chat-list way

/// One section's search state plus the two presentations of it. Glass keeps the floating bottom
/// pill; Old Design reproduces the chat list's arrangement instead: a pull-to-reveal
/// `NavigationBarSearchContentNode` riding in the navigation bar, whose tap swaps the bar content
/// for 12.0's full-width search field with Cancel. The section keeps filtering its own rows in
/// place underneath in both designs — the "results" are the list itself, which is why the active
/// search overlay node passes every touch through.
final class PatchgramSettingsSectionSearch {
    struct State: Equatable {
        var query: String
        var isSearching: Bool
    }

    private let queryPromise = ValuePromise<String>("", ignoreRepeated: true)
    private let isSearchingPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    private var searchContentNode: NavigationBarSearchContentNode?
    private let titleIndex = PatchgramSettingsSearchIndex()
    private var indexPresentationData: ItemListPresentationData?
    private var pendingQuery: DispatchWorkItem?

    deinit {
        self.pendingQuery?.cancel()
    }

    func filterEntries<Entry: ItemListNodeEntry>(_ entries: [Entry], query: String, presentationData: ItemListPresentationData, arguments: Any) -> [Entry] {
        if self.indexPresentationData != presentationData {
            self.indexPresentationData = presentationData
            self.titleIndex.invalidate()
        }
        return self.titleIndex.filter(entries: entries, query: query, id: { $0.anyId }, section: { $0.section }, content: { entry in
            let item = entry.item(presentationData: presentationData, arguments: arguments)
            if let header = item as? ItemListSectionHeaderItem {
                return .sectionHeader(header.searchableText)
            }
            return patchgramSearchableTitle(of: item).map { .row($0) }
        })
    }

    var state: Signal<State, NoError> {
        return combineLatest(self.queryPromise.get(), self.isSearchingPromise.get())
        |> map { query, isSearching in
            return State(query: query, isSearching: isSearching)
        }
    }

    fileprivate func setQuery(_ query: String) {
        self.pendingQuery?.cancel()
        if query.isEmpty {
            self.pendingQuery = nil
            self.queryPromise.set("")
        } else {
            // Do not build list transitions inside the text field's editingChanged callback.
            // Coalesce rapid input so one list update follows a short pause in typing.
            let work = DispatchWorkItem { [weak self] in
                self?.queryPromise.set(query)
            }
            self.pendingQuery = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        }
    }

    fileprivate func cancelSearch() {
        self.pendingQuery?.cancel()
        self.pendingQuery = nil
        self.isSearchingPromise.set(false)
        self.queryPromise.set("")
    }

    /// The bottom pill — glass only. Old Design gets nothing at the bottom.
    func footerItem(presentationData: ItemListPresentationData, state: State) -> ItemListControllerFooterItem? {
        if PatchgramDesign.isLegacyDesignEnabled {
            return nil
        }
        return patchgramSearchFooterItem(presentationData: presentationData, query: state.query, updated: { [weak self] query in
            self?.setQuery(query)
        })
    }

    /// The navigation-bar search field — Old Design only, and only while active. Runs on every
    /// state emission (main queue), which is also where the resting placeholder picks up theme and
    /// menu-language changes without a subscription of its own.
    func searchItem(presentationData: ItemListPresentationData, state: State) -> ItemListControllerSearch? {
        guard PatchgramDesign.isLegacyDesignEnabled else {
            return nil
        }
        self.searchContentNode?.updateThemeAndPlaceholder(theme: presentationData.theme, placeholder: patchgramLocalized("Search"))
        guard state.isSearching else {
            return nil
        }
        return PatchgramLegacySettingsSearchItem(search: self, theme: presentationData.theme, strings: presentationData.strings)
    }

    /// Old Design only: puts the pull-to-reveal placeholder into the controller's navigation bar
    /// and wires the chat-list scroll behaviour (collapse with the list, snap open or shut on
    /// release). No-op on the glass path.
    func install(in controller: ItemListController, theme: PresentationTheme) {
        guard PatchgramDesign.isLegacyDesignEnabled else {
            return
        }
        let searchContentNode = NavigationBarSearchContentNode(theme: theme, placeholder: patchgramLocalized("Search"), activate: { [weak self] in
            self?.isSearchingPromise.set(true)
        })
        // Collapsed from the start: the list opens scrolled one search-height in (see
        // `initialScrollToItem()`), so the field is pull-to-reveal like the chat list's, not
        // expanded at rest. The node's default progress is 1.0, which would flash the field open
        // during the push transition before the first real offset arrives.
        searchContentNode.updateExpansionProgress(0.0)
        self.searchContentNode = searchContentNode
        controller.navigationBar?.setContentNode(searchContentNode, animated: false)
        controller.contentOffsetChanged = { [weak searchContentNode] offset, _ in
            searchContentNode?.updateListVisibleContentOffset(offset)
        }
        controller.contentScrollingEnded = { [weak searchContentNode] listNode in
            guard let searchContentNode else {
                return false
            }
            // Snap only while the list is genuinely inside the reveal band. The stock check on
            // `expansionProgress` alone can go stale — the content node is swapped out of the bar
            // around search activation and keeps its last progress — and a stale mid-band value
            // would yank a list scrolled pages deep back to item 0.
            if case let .known(offset) = listNode.visibleContentOffset(), offset < navigationBarSearchContentHeight {
                return fixNavigationSearchableListNodeScrolling(listNode, searchNode: searchContentNode)
            }
            return false
        }
        // The search machinery clears the bar's content node when the active search item goes
        // away; hand the placeholder back so the field survives Cancel.
        controller.patchgramNavigationContentNodeOnSearchDeactivation = { [weak searchContentNode] in
            return searchContentNode
        }
    }

    /// Old Design only: the first list transition scrolls one search-height in, hiding the field
    /// (12.0's `OldChannelsController` arrangement) — pass it as the screen's
    /// `ItemListNodeState.initialScrollToItem`. Resting at offset 0 instead would leave the field
    /// expanded and every scroll starting inside `fixNavigationSearchableListNodeScrolling`'s
    /// release-snap band, where a drag ending in the first ~54pt is snapped back to the top.
    func initialScrollToItem() -> ListViewScrollToItem? {
        guard PatchgramDesign.isLegacyDesignEnabled else {
            return nil
        }
        return ListViewScrollToItem(index: 0, position: .top(-navigationBarSearchContentHeight), animated: false, curve: .Default(duration: 0.0), directionHint: .Up)
    }
}

/// 12.0's ItemList search arrangement (the members-search one): the bar content is replaced by a
/// full-width `.modern` search field with its own Cancel while an invisible overlay routes the
/// typed query back to the section.
private final class PatchgramLegacySettingsSearchItem: ItemListControllerSearch {
    fileprivate let search: PatchgramSettingsSectionSearch
    private let theme: PresentationTheme
    private let strings: PresentationStrings

    init(search: PatchgramSettingsSectionSearch, theme: PresentationTheme, strings: PresentationStrings) {
        self.search = search
        self.theme = theme
        self.strings = strings
    }

    func isEqual(to: ItemListControllerSearch) -> Bool {
        if let to = to as? PatchgramLegacySettingsSearchItem {
            // Equal items keep the existing field (and its keyboard); a rebuild is only worth it
            // for a theme change.
            return self.search === to.search && self.theme === to.theme
        }
        return false
    }

    func titleContentNode(current: (NavigationBarContentNode & ItemListControllerSearchNavigationContentNode)?) -> (NavigationBarContentNode & ItemListControllerSearchNavigationContentNode)? {
        if let current = current as? PatchgramLegacySettingsSearchNavigationContentNode {
            current.updateTheme(self.theme, strings: self.strings)
            return current
        }
        let search = self.search
        return PatchgramLegacySettingsSearchNavigationContentNode(theme: self.theme, strings: self.strings, cancel: {
            search.cancelSearch()
        })
    }

    func node(current: ItemListControllerSearchNode?, titleContentNode: (NavigationBarContentNode & ItemListControllerSearchNavigationContentNode)?) -> ItemListControllerSearchNode {
        if let current = current as? PatchgramLegacySettingsSearchItemNode {
            return current
        }
        let search = self.search
        return PatchgramLegacySettingsSearchItemNode(setQuery: { query in
            search.setQuery(query)
        })
    }
}

private final class PatchgramLegacySettingsSearchNavigationContentNode: NavigationBarContentNode, ItemListControllerSearchNavigationContentNode {
    private let searchBar: SearchBarNode
    private var queryUpdated: ((String) -> Void)?

    init(theme: PresentationTheme, strings: PresentationStrings, cancel: @escaping () -> Void) {
        // `hasSeparator: false` matches 12.0: the bar's own stripe already rules the field off.
        self.searchBar = SearchBarNode(theme: SearchBarNodeTheme(theme: theme, hasSeparator: false), presentationTheme: theme, strings: strings, fieldStyle: .modern, displayBackground: false)

        super.init()

        self.addSubnode(self.searchBar)

        self.searchBar.textUpdated = { [weak self] query, _ in
            self?.queryUpdated?(query)
        }
        self.searchBar.cancel = { [weak self] in
            self?.searchBar.deactivate(clear: false)
            cancel()
        }
        self.searchBar.placeholderString = NSAttributedString(string: patchgramLocalized("Search"), font: Font.regular(17.0), textColor: theme.rootController.navigationSearchBar.inputPlaceholderTextColor)
    }

    func setQueryUpdated(_ f: @escaping (String) -> Void) {
        self.queryUpdated = f
    }

    func updateTheme(_ theme: PresentationTheme, strings: PresentationStrings) {
        self.searchBar.updateThemeAndStrings(theme: SearchBarNodeTheme(theme: theme, hasSeparator: false), presentationTheme: theme, strings: strings)
        self.searchBar.placeholderString = NSAttributedString(string: patchgramLocalized("Search"), font: Font.regular(17.0), textColor: theme.rootController.navigationSearchBar.inputPlaceholderTextColor)
    }

    override var nominalHeight: CGFloat {
        return 54.0
    }

    override func updateLayout(size: CGSize, leftInset: CGFloat, rightInset: CGFloat, transition: ContainedViewLayoutTransition) -> CGSize {
        let searchBarFrame = CGRect(origin: CGPoint(x: 0.0, y: size.height - self.nominalHeight), size: CGSize(width: size.width, height: 54.0))
        self.searchBar.frame = searchBarFrame
        self.searchBar.updateLayout(boundingSize: searchBarFrame.size, leftInset: leftInset, rightInset: rightInset, transition: transition)
        return size
    }

    func activate() {
        self.searchBar.activate()
    }

    func deactivate() {
        self.searchBar.deactivate(clear: false)
    }
}

private final class PatchgramLegacySettingsSearchItemNode: ItemListControllerSearchNode {
    private let setQuery: (String) -> Void

    init(setQuery: @escaping (String) -> Void) {
        self.setQuery = setQuery

        super.init()
    }

    override func queryUpdated(_ query: String) {
        self.setQuery(query)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // The filtered list below IS the search result surface — this node only routes the query,
        // so it must not swallow the list's touches.
        return nil
    }
}
