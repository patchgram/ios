import Foundation
import UIKit
import Display
import AsyncDisplayKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import TelegramUIPreferences
import SearchBarNode
import ComponentFlow
import GlassBackgroundComponent
import AvatarNode
import PatchgramDesignCore

private let searchBarFont = Font.regular(17.0)

/// The search field of the deleted-messages viewer, in the navigation bar's place: the chat's own
/// search field (`ChatSearchNavigationContentNode`), with the same two looks, without the chat's
/// interface state behind it. Searching by member shows "from: " before the typed name, and a picked
/// member as "from: Name"; backspace in the empty field drops either, as in a chat.
final class PatchgramHistoryViewerSearchNavigationContentNode: NavigationBarContentNode {
    private let theme: PresentationTheme
    private let strings: PresentationStrings

    private let backgroundContainer: GlassBackgroundContainerView
    private let backgroundView: GlassBackgroundView
    private let iconView: UIImageView
    private let searchBar: SearchBarNode
    private let close: (background: GlassBackgroundView, icon: UIImageView)

    var textUpdated: ((String) -> Void)?
    var prefixCleared: (() -> Void)?
    var cancel: (() -> Void)?

    private var params: (size: CGSize, leftInset: CGFloat, rightInset: CGFloat)?

    init(theme: PresentationTheme, strings: PresentationStrings) {
        self.theme = theme
        self.strings = strings

        self.backgroundContainer = GlassBackgroundContainerView()
        self.backgroundView = GlassBackgroundView()
        self.backgroundContainer.contentView.addSubview(self.backgroundView)
        self.iconView = UIImageView()
        self.backgroundView.contentView.addSubview(self.iconView)

        self.close = (GlassBackgroundView(), UIImageView())
        self.close.background.contentView.addSubview(self.close.icon)

        if PatchgramDesign.isLegacyDesignEnabled {
            self.searchBar = SearchBarNode(
                theme: SearchBarNodeTheme(theme: theme, hasBackground: false, hasSeparator: false),
                presentationTheme: theme,
                strings: strings,
                fieldStyle: .modern
            )
        } else {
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

        self.setMemberMode(.none)

        if PatchgramDesign.isLegacyDesignEnabled {
            self.addSubnode(self.searchBar)
        } else {
            self.view.addSubview(self.backgroundContainer)
            self.backgroundView.contentView.addSubview(self.searchBar.view)

            self.backgroundContainer.contentView.addSubview(self.close.background)
            self.close.background.contentView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.onCloseTapGesture(_:))))
        }

        self.searchBar.cancel = { [weak self] in
            self?.searchBar.deactivate(clear: false)
            self?.cancel?()
        }
        self.searchBar.textUpdated = { [weak self] query, _ in
            self?.textUpdated?(query)
        }
        self.searchBar.clearPrefix = { [weak self] in
            self?.prefixCleared?()
        }
    }

    override var nominalHeight: CGFloat {
        return PatchgramDesign.isLegacyDesignEnabled ? 54.0 : 60.0
    }

    enum MemberMode {
        case none
        /// Typing a member's name.
        case searching
        case picked(EnginePeer)
    }

    func setMemberMode(_ mode: MemberMode) {
        let textColor = PatchgramDesign.isLegacyDesignEnabled ? self.theme.rootController.navigationSearchBar.inputTextColor : self.theme.chat.inputPanel.inputTextColor
        switch mode {
        case .none:
            self.searchBar.prefixString = nil
            self.searchBar.placeholderString = NSAttributedString(string: self.strings.Conversation_SearchPlaceholder, font: searchBarFont, textColor: PatchgramDesign.isLegacyDesignEnabled ? self.theme.rootController.navigationSearchBar.inputPlaceholderTextColor : self.theme.chat.inputPanel.inputPlaceholderColor)
        case .searching:
            self.searchBar.prefixString = NSAttributedString(string: self.strings.Conversation_SearchByName_Prefix, font: searchBarFont, textColor: textColor)
            self.searchBar.placeholderString = nil
        case let .picked(peer):
            // Not a token: `SearchBarNode` places a token 8pt left of its clipping box and counts on the
            // field editor's scroll offset to bring it back, which it did not here, so the token's left
            // edge and icon were cut off.
            let accentColor = PatchgramDesign.isLegacyDesignEnabled ? self.theme.rootController.navigationSearchBar.accentColor : self.theme.chat.inputPanel.panelControlAccentColor
            let prefix = NSMutableAttributedString(attributedString: NSAttributedString(string: self.strings.Conversation_SearchByName_Prefix, font: searchBarFont, textColor: textColor))
            prefix.append(NSAttributedString(string: peer.compactDisplayTitle + " ", font: searchBarFont, textColor: accentColor))
            self.searchBar.prefixString = prefix
            self.searchBar.placeholderString = nil
        }
    }

    func clearText() {
        if !self.searchBar.text.isEmpty {
            self.searchBar.text = ""
        }
    }

    func activate() {
        self.searchBar.activate()
    }

    func deactivate() {
        self.searchBar.deactivate(clear: false)
    }

    @objc private func onCloseTapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            self.searchBar.cancel?()
        }
    }

    override func updateLayout(size: CGSize, leftInset: CGFloat, rightInset: CGFloat, transition: ContainedViewLayoutTransition) -> CGSize {
        self.params = (size, leftInset, rightInset)

        if PatchgramDesign.isLegacyDesignEnabled {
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
            let imageSize = CGSize(width: image.size.width * 0.8, height: image.size.height * 0.8)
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
}

/// An author with saved deleted messages in the chat, and how many.
struct PatchgramHistoryViewerAuthor {
    let peer: EnginePeer
    let count: Int
}

/// The member list a chat's search by member shows, limited to the authors whose deleted messages
/// were saved, narrowed by the typed name; a tap picks one.
final class PatchgramHistoryViewerAuthorsNode: ASDisplayNode {
    private final class RowNode: ASDisplayNode {
        let author: PatchgramHistoryViewerAuthor
        let title: String
        let avatarNode: AvatarNode
        let titleNode: ImmediateTextNode
        let countNode: ImmediateTextNode
        let separatorNode: ASDisplayNode
        let highlightNode: ASDisplayNode

        init(context: AccountContext, theme: PresentationTheme, strings: PresentationStrings, nameOrder: PresentationPersonNameOrder, author: PatchgramHistoryViewerAuthor) {
            self.author = author
            self.title = author.peer.displayTitle(strings: strings, displayOrder: nameOrder)
            self.avatarNode = AvatarNode(font: avatarPlaceholderFont(size: 16.0))
            self.titleNode = ImmediateTextNode()
            self.titleNode.maximumNumberOfLines = 1
            self.titleNode.attributedText = NSAttributedString(string: self.title, font: Font.medium(16.0), textColor: theme.list.itemPrimaryTextColor)
            self.countNode = ImmediateTextNode()
            self.countNode.attributedText = NSAttributedString(string: "\(author.count)", font: Font.regular(15.0), textColor: theme.list.itemSecondaryTextColor)
            self.separatorNode = ASDisplayNode()
            self.separatorNode.backgroundColor = theme.list.itemPlainSeparatorColor
            self.highlightNode = ASDisplayNode()
            self.highlightNode.backgroundColor = theme.list.itemHighlightedBackgroundColor
            self.highlightNode.alpha = 0.0

            super.init()

            self.addSubnode(self.highlightNode)
            self.addSubnode(self.avatarNode)
            self.addSubnode(self.titleNode)
            self.addSubnode(self.countNode)
            self.addSubnode(self.separatorNode)

            self.avatarNode.setPeer(context: context, theme: theme, peer: author.peer, displayDimensions: CGSize(width: 40.0, height: 40.0))
        }

        func matches(_ query: String) -> Bool {
            if query.isEmpty {
                return true
            }
            let lowercased = query.lowercased()
            if self.title.lowercased().contains(lowercased) {
                return true
            }
            if let addressName = self.author.peer.addressName, addressName.lowercased().contains(lowercased) {
                return true
            }
            return false
        }

        func layout(width: CGFloat, leftInset: CGFloat, rightInset: CGFloat) -> CGFloat {
            let height: CGFloat = 56.0
            self.highlightNode.frame = CGRect(origin: CGPoint(), size: CGSize(width: width, height: height))
            self.avatarNode.frame = CGRect(origin: CGPoint(x: leftInset + 14.0, y: 8.0), size: CGSize(width: 40.0, height: 40.0))
            let countSize = self.countNode.updateLayout(CGSize(width: 80.0, height: height))
            self.countNode.frame = CGRect(origin: CGPoint(x: width - rightInset - 16.0 - countSize.width, y: floor((height - countSize.height) / 2.0)), size: countSize)
            let titleX = leftInset + 14.0 + 40.0 + 12.0
            let titleSize = self.titleNode.updateLayout(CGSize(width: max(1.0, self.countNode.frame.minX - 12.0 - titleX), height: height))
            self.titleNode.frame = CGRect(origin: CGPoint(x: titleX, y: floor((height - titleSize.height) / 2.0)), size: titleSize)
            self.separatorNode.frame = CGRect(origin: CGPoint(x: titleX, y: height - UIScreenPixel), size: CGSize(width: width - titleX, height: UIScreenPixel))
            return height
        }
    }

    private let scrollNode: ASScrollNode
    private var rowNodes: [RowNode] = []
    private var query: String = ""
    private var lastLayout: (size: CGSize, topInset: CGFloat, bottomInset: CGFloat, leftInset: CGFloat, rightInset: CGFloat)?
    var selectAuthor: ((EnginePeer) -> Void)?

    init(context: AccountContext, presentationData: PresentationData, authors: [PatchgramHistoryViewerAuthor]) {
        self.scrollNode = ASScrollNode()
        super.init()

        self.backgroundColor = presentationData.theme.list.plainBackgroundColor
        self.addSubnode(self.scrollNode)
        for author in authors {
            let rowNode = RowNode(context: context, theme: presentationData.theme, strings: presentationData.strings, nameOrder: presentationData.nameDisplayOrder, author: author)
            self.rowNodes.append(rowNode)
            self.scrollNode.addSubnode(rowNode)
        }
    }

    override func didLoad() {
        super.didLoad()

        self.scrollNode.view.alwaysBounceVertical = true
        self.scrollNode.view.keyboardDismissMode = .onDrag
        self.view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:))))
    }

    func updateQuery(_ query: String) {
        if self.query == query {
            return
        }
        self.query = query
        if let lastLayout = self.lastLayout {
            self.updateLayout(size: lastLayout.size, topInset: lastLayout.topInset, bottomInset: lastLayout.bottomInset, leftInset: lastLayout.leftInset, rightInset: lastLayout.rightInset)
        }
    }

    @objc private func tapGesture(_ recognizer: UITapGestureRecognizer) {
        guard case .ended = recognizer.state else {
            return
        }
        let point = recognizer.location(in: self.scrollNode.view)
        if let rowNode = self.rowNodes.first(where: { !$0.isHidden && $0.frame.contains(point) }) {
            rowNode.highlightNode.alpha = 1.0
            rowNode.highlightNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, completion: { [weak rowNode] _ in
                rowNode?.highlightNode.alpha = 0.0
            })
            self.selectAuthor?(rowNode.author.peer)
        }
    }

    func updateLayout(size: CGSize, topInset: CGFloat, bottomInset: CGFloat, leftInset: CGFloat, rightInset: CGFloat) {
        self.lastLayout = (size, topInset, bottomInset, leftInset, rightInset)
        self.scrollNode.frame = CGRect(origin: CGPoint(), size: size)
        var y: CGFloat = topInset
        for rowNode in self.rowNodes {
            let isVisible = rowNode.matches(self.query)
            rowNode.isHidden = !isVisible
            if !isVisible {
                continue
            }
            let height = rowNode.layout(width: size.width, leftInset: leftInset, rightInset: rightInset)
            rowNode.frame = CGRect(origin: CGPoint(x: 0.0, y: y), size: CGSize(width: size.width, height: height))
            y += height
        }
        self.scrollNode.view.contentSize = CGSize(width: size.width, height: y + bottomInset)
    }
}

/// The chat's bottom search panel, without the chat behind it: the calendar (jump to a date), the
/// member search while nothing is typed, the result position ("2 of 5") and the arrows that step
/// through the results, older up and newer down.
final class PatchgramHistoryViewerSearchPanelNode: ASDisplayNode {
    struct State: Equatable {
        var displaysMembersButton: Bool
        /// Zero-based position in the results and their count; nil while there is nothing to search for.
        var results: (index: Int, count: Int)?

        static func ==(lhs: State, rhs: State) -> Bool {
            return lhs.displaysMembersButton == rhs.displaysMembersButton && lhs.results?.index == rhs.results?.index && lhs.results?.count == rhs.results?.count
        }
    }

    private let theme: PresentationTheme
    private let strings: PresentationStrings

    private let backgroundNode: ASDisplayNode
    private let separatorNode: ASDisplayNode
    private let glassContainer: GlassBackgroundContainerView?
    private let glassView: GlassBackgroundView?
    private let contentNode: ASDisplayNode

    private let calendarButton: HighlightableButtonNode
    private let membersButton: HighlightableButtonNode
    private let upButton: HighlightableButtonNode
    private let downButton: HighlightableButtonNode
    private let resultsTextNode: ImmediateTextNode

    var openCalendar: (() -> Void)?
    var openMembers: (() -> Void)?
    var navigateUp: (() -> Void)?
    var navigateDown: (() -> Void)?

    private var state = State(displaysMembersButton: true, results: nil)

    init(theme: PresentationTheme, strings: PresentationStrings) {
        self.theme = theme
        self.strings = strings

        self.backgroundNode = ASDisplayNode()
        self.backgroundNode.backgroundColor = theme.chat.inputPanel.panelBackgroundColor
        self.separatorNode = ASDisplayNode()
        self.separatorNode.backgroundColor = theme.chat.inputPanel.panelSeparatorColor
        if PatchgramDesign.isLegacyDesignEnabled {
            self.glassContainer = nil
            self.glassView = nil
        } else {
            let glassContainer = GlassBackgroundContainerView()
            let glassView = GlassBackgroundView()
            glassContainer.contentView.addSubview(glassView)
            self.glassContainer = glassContainer
            self.glassView = glassView
        }
        self.contentNode = ASDisplayNode()

        self.calendarButton = HighlightableButtonNode()
        self.calendarButton.setImage(PresentationResourcesChat.chatInputSearchPanelCalendarImage(theme), for: [])
        self.membersButton = HighlightableButtonNode()
        self.membersButton.setImage(PresentationResourcesChat.chatInputSearchPanelMembersImage(theme), for: [])
        self.upButton = HighlightableButtonNode()
        self.upButton.setImage(PresentationResourcesChat.chatInputSearchPanelUpImage(theme), for: [])
        self.upButton.setImage(PresentationResourcesChat.chatInputSearchPanelUpDisabledImage(theme), for: [.disabled])
        self.downButton = HighlightableButtonNode()
        self.downButton.setImage(PresentationResourcesChat.chatInputSearchPanelDownImage(theme), for: [])
        self.downButton.setImage(PresentationResourcesChat.chatInputSearchPanelDownDisabledImage(theme), for: [.disabled])
        self.resultsTextNode = ImmediateTextNode()
        self.resultsTextNode.maximumNumberOfLines = 1

        super.init()

        if let glassContainer = self.glassContainer {
            self.view.addSubview(glassContainer)
        } else {
            self.addSubnode(self.backgroundNode)
            self.addSubnode(self.separatorNode)
        }
        self.addSubnode(self.contentNode)
        self.contentNode.addSubnode(self.calendarButton)
        self.contentNode.addSubnode(self.membersButton)
        self.contentNode.addSubnode(self.resultsTextNode)
        self.contentNode.addSubnode(self.upButton)
        self.contentNode.addSubnode(self.downButton)

        self.calendarButton.addTarget(self, action: #selector(self.calendarPressed), forControlEvents: .touchUpInside)
        self.membersButton.addTarget(self, action: #selector(self.membersPressed), forControlEvents: .touchUpInside)
        self.upButton.addTarget(self, action: #selector(self.upPressed), forControlEvents: .touchUpInside)
        self.downButton.addTarget(self, action: #selector(self.downPressed), forControlEvents: .touchUpInside)
    }

    @objc private func calendarPressed() {
        self.openCalendar?()
    }

    @objc private func membersPressed() {
        self.openMembers?()
    }

    @objc private func upPressed() {
        self.navigateUp?()
    }

    @objc private func downPressed() {
        self.navigateDown?()
    }

    func update(state: State) {
        self.state = state
    }

    /// Lays the panel out across `width`, its bar 40pt tall above `bottomInset`; returns the panel's
    /// whole height.
    func updateLayout(width: CGFloat, leftInset: CGFloat, rightInset: CGFloat, bottomInset: CGFloat, transition: ContainedViewLayoutTransition) -> CGFloat {
        let barHeight: CGFloat = 40.0
        let isGlass = self.glassView != nil
        let barFrame: CGRect
        let totalHeight: CGFloat
        if isGlass {
            barFrame = CGRect(origin: CGPoint(x: leftInset + 16.0, y: 0.0), size: CGSize(width: width - leftInset - rightInset - 32.0, height: barHeight + 8.0))
            totalHeight = barFrame.height + max(bottomInset, 8.0) + 6.0
        } else {
            barFrame = CGRect(origin: CGPoint(x: leftInset, y: 0.0), size: CGSize(width: width - leftInset - rightInset, height: barHeight + 5.0))
            totalHeight = barFrame.height + bottomInset
        }

        if let glassContainer = self.glassContainer, let glassView = self.glassView {
            let componentTransition = ComponentTransition(transition)
            componentTransition.setFrame(view: glassContainer, frame: CGRect(origin: CGPoint(), size: CGSize(width: width, height: totalHeight)))
            glassContainer.update(size: CGSize(width: width, height: totalHeight), isDark: self.theme.overallDarkAppearance, transition: componentTransition)
            componentTransition.setFrame(view: glassView, frame: barFrame)
            glassView.update(size: barFrame.size, cornerRadius: barFrame.height * 0.5, isDark: self.theme.overallDarkAppearance, tintColor: .init(kind: .panel), isInteractive: true, transition: componentTransition)
        } else {
            transition.updateFrame(node: self.backgroundNode, frame: CGRect(origin: CGPoint(), size: CGSize(width: width, height: totalHeight)))
            transition.updateFrame(node: self.separatorNode, frame: CGRect(origin: CGPoint(), size: CGSize(width: width, height: UIScreenPixel)))
        }
        transition.updateFrame(node: self.contentNode, frame: barFrame)

        let buttonSize = CGSize(width: 44.0, height: barFrame.height)
        var nextLeftX: CGFloat = isGlass ? 4.0 : 4.0
        self.calendarButton.frame = CGRect(origin: CGPoint(x: nextLeftX, y: 0.0), size: buttonSize)
        nextLeftX += buttonSize.width
        self.membersButton.isHidden = !self.state.displaysMembersButton
        if self.state.displaysMembersButton {
            self.membersButton.frame = CGRect(origin: CGPoint(x: nextLeftX, y: 0.0), size: buttonSize)
            nextLeftX += buttonSize.width
        }

        let downFrame = CGRect(origin: CGPoint(x: barFrame.width - (isGlass ? 4.0 : 4.0) - buttonSize.width, y: 0.0), size: buttonSize)
        let upFrame = downFrame.offsetBy(dx: -buttonSize.width, dy: 0.0)
        self.upButton.frame = upFrame
        self.downButton.frame = downFrame

        if let results = self.state.results {
            self.upButton.isHidden = false
            self.downButton.isHidden = false
            // Results run newest first: "up" is older, "down" newer, as in a chat.
            self.upButton.isEnabled = results.index + 1 < results.count
            self.downButton.isEnabled = results.index > 0
            let text: String
            if results.count == 0 {
                text = self.strings.Conversation_SearchNoResults
            } else {
                text = self.strings.Items_NOfM("\(results.index + 1)", "\(results.count)").string
            }
            self.resultsTextNode.attributedText = NSAttributedString(string: text, font: Font.regular(15.0), textColor: self.theme.chat.inputPanel.primaryTextColor)
        } else {
            self.upButton.isHidden = true
            self.downButton.isHidden = true
            self.resultsTextNode.attributedText = nil
        }
        let textSize = self.resultsTextNode.updateLayout(CGSize(width: max(1.0, upFrame.minX - nextLeftX - 8.0), height: barFrame.height))
        self.resultsTextNode.frame = CGRect(origin: CGPoint(x: nextLeftX + 6.0, y: floor((barFrame.height - textSize.height) / 2.0)), size: textSize)

        return totalHeight
    }
}
