import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import ItemListUI
import SearchBarNode
import GlassBackgroundComponent
import ComponentFlow
import ComponentDisplayAdapters
import AppBundle
import PatchgramDesignCore

/// The Patchgram menu's search: the button on the right of its header opens a search field in the
/// navigation bar and the menu gives way to it: empty until a query is typed, then every matching
/// function (the published catalog, `patchgramSettingsSearchResults`). The field is the stock ItemList one — a
/// glass pill with a round close button, or 12.0's full-width field with Cancel in Old Design
/// (`GroupInfoSearchNavigationContentNode`).
final class PatchgramMenuSearch {
    struct State: Equatable {
        var query: String
        var isSearching: Bool
    }

    private let statePromise = ValuePromise<State>(State(query: "", isSearching: false), ignoreRepeated: true)
    private var stateValue = State(query: "", isSearching: false)
    private var pendingQuery: DispatchWorkItem?
    /// Called on the main queue whenever the field opens or closes.
    var isSearchingUpdated: ((Bool) -> Void)?

    deinit {
        self.pendingQuery?.cancel()
    }

    var state: Signal<State, NoError> {
        return self.statePromise.get()
    }

    var isSearching: Bool {
        return self.stateValue.isSearching
    }

    private func update(_ f: (inout State) -> Void) {
        let previous = self.stateValue
        f(&self.stateValue)
        self.statePromise.set(self.stateValue)
        if previous.isSearching != self.stateValue.isSearching {
            self.isSearchingUpdated?(self.stateValue.isSearching)
        }
    }

    func activate() {
        self.update { $0.isSearching = true }
    }

    fileprivate func setQuery(_ query: String) {
        self.pendingQuery?.cancel()
        if query.isEmpty {
            self.pendingQuery = nil
            self.update { $0.query = "" }
        } else {
            // One list update after a short pause in typing rather than one per keystroke.
            let work = DispatchWorkItem { [weak self] in
                self?.update { $0.query = query }
            }
            self.pendingQuery = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        }
    }

    fileprivate func cancel() {
        self.pendingQuery?.cancel()
        self.pendingQuery = nil
        self.update {
            $0.isSearching = false
            $0.query = ""
        }
    }

    func searchItem(presentationData: ItemListPresentationData, state: State) -> ItemListControllerSearch? {
        guard state.isSearching else {
            return nil
        }
        return PatchgramMenuSearchItem(search: self, theme: presentationData.theme, strings: presentationData.strings)
    }
}

private final class PatchgramMenuSearchItem: ItemListControllerSearch {
    let search: PatchgramMenuSearch
    private let theme: PresentationTheme
    private let strings: PresentationStrings

    init(search: PatchgramMenuSearch, theme: PresentationTheme, strings: PresentationStrings) {
        self.search = search
        self.theme = theme
        self.strings = strings
    }

    func isEqual(to: ItemListControllerSearch) -> Bool {
        if let to = to as? PatchgramMenuSearchItem {
            // An equal item keeps the field and its keyboard; only a theme change rebuilds it.
            return self.search === to.search && self.theme === to.theme
        }
        return false
    }

    func titleContentNode(current: (NavigationBarContentNode & ItemListControllerSearchNavigationContentNode)?) -> (NavigationBarContentNode & ItemListControllerSearchNavigationContentNode)? {
        if let current = current as? PatchgramMenuSearchNavigationContentNode {
            current.updateTheme(self.theme)
            return current
        }
        let search = self.search
        return PatchgramMenuSearchNavigationContentNode(theme: self.theme, strings: self.strings, cancel: {
            search.cancel()
        })
    }

    func node(current: ItemListControllerSearchNode?, titleContentNode: (NavigationBarContentNode & ItemListControllerSearchNavigationContentNode)?) -> ItemListControllerSearchNode {
        if let current = current as? PatchgramMenuSearchItemNode {
            return current
        }
        let search = self.search
        return PatchgramMenuSearchItemNode(setQuery: { query in
            search.setQuery(query)
        })
    }
}

/// Only routes the typed query: the results are the list's own rows underneath, so it takes no touches.
private final class PatchgramMenuSearchItemNode: ItemListControllerSearchNode {
    private let setQuery: (String) -> Void

    init(setQuery: @escaping (String) -> Void) {
        self.setQuery = setQuery
        super.init()
    }

    override func queryUpdated(_ query: String) {
        self.setQuery(query)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        return nil
    }
}

/// A copy of the stock `GroupInfoSearchNavigationContentNode` (PeerInfoUI, not public) without its
/// members-search modes and activity spinner.
private final class PatchgramMenuSearchNavigationContentNode: NavigationBarContentNode, ItemListControllerSearchNavigationContentNode {
    private struct Params: Equatable {
        let size: CGSize
        let leftInset: CGFloat
        let rightInset: CGFloat
    }

    private var theme: PresentationTheme
    private let strings: PresentationStrings
    private let cancel: () -> Void

    private let isLegacyDesign: Bool
    private let backgroundContainer: GlassBackgroundContainerView
    private let backgroundView: GlassBackgroundView
    private let iconView: UIImageView
    private let searchBar: SearchBarNode
    private let close: (background: GlassBackgroundView, icon: UIImageView)

    private var params: Params?
    private var queryUpdated: ((String) -> Void)?

    init(theme: PresentationTheme, strings: PresentationStrings, cancel: @escaping () -> Void) {
        self.theme = theme
        self.strings = strings
        self.cancel = cancel

        let isLegacyDesign = PatchgramDesign.isLegacyDesignEnabled
        self.isLegacyDesign = isLegacyDesign

        self.backgroundContainer = GlassBackgroundContainerView()
        self.backgroundView = GlassBackgroundView()
        self.iconView = UIImageView()
        self.close = (GlassBackgroundView(), UIImageView())

        if isLegacyDesign {
            self.searchBar = SearchBarNode(theme: SearchBarNodeTheme(theme: theme, hasSeparator: false), presentationTheme: theme, strings: strings, fieldStyle: .modern, displayBackground: false)
        } else {
            self.backgroundContainer.contentView.addSubview(self.backgroundView)
            self.backgroundView.contentView.addSubview(self.iconView)
            self.close.background.contentView.addSubview(self.close.icon)

            self.searchBar = SearchBarNode(
                theme: SearchBarNodeTheme(
                    background: .clear,
                    separator: .clear,
                    inputFill: .clear,
                    primaryText: theme.chat.inputPanel.panelControlColor,
                    placeholder: theme.chat.inputPanel.inputPlaceholderColor,
                    inputIcon: theme.chat.inputPanel.inputControlColor,
                    inputClear: theme.chat.inputPanel.panelControlColor,
                    accent: theme.chat.inputPanel.panelControlAccentColor,
                    keyboard: theme.rootController.keyboardColor
                ),
                presentationTheme: theme,
                strings: strings,
                fieldStyle: .inlineNavigation,
                forceSeparator: false,
                displayBackground: false,
                cancelText: nil
            )
        }

        super.init()

        if isLegacyDesign {
            self.addSubnode(self.searchBar)
        } else {
            self.view.addSubview(self.backgroundContainer)
            self.backgroundView.contentView.addSubview(self.searchBar.view)

            self.backgroundContainer.contentView.addSubview(self.close.background)
            self.close.background.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.onCloseTapGesture(_:))))
        }

        self.searchBar.cancel = { [weak self] in
            self?.searchBar.deactivate(clear: false)
            self?.cancel()
        }
        self.searchBar.textUpdated = { [weak self] query, _ in
            self?.queryUpdated?(query)
        }

        self.updatePlaceholder()
    }

    @objc private func onCloseTapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            self.searchBar.cancel?()
        }
    }

    func setQueryUpdated(_ f: @escaping (String) -> Void) {
        self.queryUpdated = f
    }

    func updateTheme(_ theme: PresentationTheme) {
        guard self.theme !== theme else {
            return
        }
        self.theme = theme
        if self.isLegacyDesign {
            self.searchBar.updateThemeAndStrings(theme: SearchBarNodeTheme(theme: self.theme, hasSeparator: false), presentationTheme: self.theme, strings: self.strings)
        } else if let params = self.params {
            let _ = self.updateLayout(size: params.size, leftInset: params.leftInset, rightInset: params.rightInset, transition: .immediate)
        }
        self.updatePlaceholder()
    }

    private func updatePlaceholder() {
        self.searchBar.placeholderString = NSAttributedString(string: patchgramLocalized("Search Patchgram settings"), font: Font.regular(17.0), textColor: self.theme.rootController.navigationSearchBar.inputPlaceholderTextColor)
    }

    override var nominalHeight: CGFloat {
        return self.isLegacyDesign ? 54.0 : 60.0
    }

    override func updateLayout(size: CGSize, leftInset: CGFloat, rightInset: CGFloat, transition: ContainedViewLayoutTransition) -> CGSize {
        self.params = Params(size: size, leftInset: leftInset, rightInset: rightInset)

        if self.isLegacyDesign {
            let searchBarFrame = CGRect(origin: CGPoint(x: 0.0, y: size.height - self.nominalHeight), size: CGSize(width: size.width, height: 54.0))
            self.searchBar.frame = searchBarFrame
            self.searchBar.updateLayout(boundingSize: searchBarFrame.size, leftInset: leftInset, rightInset: rightInset, transition: transition)
            return size
        }

        let transition = ComponentTransition(transition)

        let backgroundFrame = CGRect(origin: CGPoint(x: leftInset + 16.0, y: 6.0), size: CGSize(width: size.width - 16.0 * 2.0 - leftInset - rightInset - 44.0 - 8.0, height: 44.0))
        let closeFrame = CGRect(origin: CGPoint(x: size.width - 16.0 - rightInset - 44.0, y: backgroundFrame.minY), size: CGSize(width: 44.0, height: 44.0))

        transition.setFrame(view: self.backgroundContainer, frame: CGRect(origin: CGPoint(), size: size))
        self.backgroundContainer.update(size: size, isDark: self.theme.overallDarkAppearance, transition: transition)

        transition.setFrame(view: self.backgroundView, frame: backgroundFrame)
        self.backgroundView.update(size: backgroundFrame.size, cornerRadius: backgroundFrame.height * 0.5, isDark: self.theme.overallDarkAppearance, tintColor: .init(kind: .panel), isInteractive: true, transition: transition)

        if self.iconView.image == nil {
            self.iconView.image = UIImage(bundleImageName: "Navigation/Search")?.withRenderingMode(.alwaysTemplate)
        }
        transition.setTintColor(view: self.iconView, color: self.theme.rootController.navigationSearchBar.inputIconColor)
        if let image = self.iconView.image {
            let iconFraction: CGFloat = 0.8
            let imageSize = CGSize(width: image.size.width * iconFraction, height: image.size.height * iconFraction)
            let iconFrame = CGRect(origin: CGPoint(x: 12.0, y: floor((backgroundFrame.height - imageSize.height) * 0.5)), size: imageSize)
            transition.setPosition(view: self.iconView, position: iconFrame.center)
            transition.setBounds(view: self.iconView, bounds: CGRect(origin: CGPoint(), size: iconFrame.size))
        }

        let searchBarFrame = CGRect(origin: CGPoint(x: 36.0, y: 0.0), size: CGSize(width: backgroundFrame.width - 36.0 - 4.0, height: 44.0))
        transition.setFrame(view: self.searchBar.view, frame: searchBarFrame)
        self.searchBar.updateLayout(boundingSize: searchBarFrame.size, leftInset: 0.0, rightInset: 0.0, transition: transition.containedViewLayoutTransition)

        if self.close.icon.image == nil {
            self.close.icon.image = generateImage(CGSize(width: 40.0, height: 40.0), contextGenerator: { size, context in
                context.clear(CGRect(origin: CGPoint(), size: size))
                context.setLineWidth(2.0)
                context.setLineCap(.round)
                context.setStrokeColor(UIColor.white.cgColor)
                context.beginPath()
                context.move(to: CGPoint(x: 12.0, y: 12.0))
                context.addLine(to: CGPoint(x: size.width - 12.0, y: size.height - 12.0))
                context.move(to: CGPoint(x: size.width - 12.0, y: 12.0))
                context.addLine(to: CGPoint(x: 12.0, y: size.height - 12.0))
                context.strokePath()
            })?.withRenderingMode(.alwaysTemplate)
        }
        if let image = self.close.icon.image {
            self.close.icon.frame = image.size.centered(in: CGRect(origin: CGPoint(), size: closeFrame.size))
        }
        self.close.icon.tintColor = self.theme.chat.inputPanel.panelControlColor

        transition.setFrame(view: self.close.background, frame: closeFrame)
        self.close.background.update(size: closeFrame.size, cornerRadius: closeFrame.height * 0.5, isDark: self.theme.overallDarkAppearance, tintColor: .init(kind: .panel), isInteractive: true, transition: transition)

        return size
    }

    func activate() {
        self.searchBar.activate()
    }

    func deactivate() {
        self.searchBar.deactivate(clear: false)
    }
}
