import Foundation
import UIKit
import Display
import AsyncDisplayKit
import TelegramPresentationData
import ItemListUI
import PatchgramDesignCore
import ComponentFlow
import GlassBackgroundComponent

// A destructive action pinned to the bottom of a settings section as a floating glass pill, the way
// the search bar in the other sections is. Same geometry, so the two read as the same element of the
// screen rather than two takes on it.

final class PatchgramActionFooterItem: ItemListControllerFooterItem {
    let theme: PresentationTheme
    let title: String
    let isEnabled: Bool
    let followsKeyboard: Bool
    /// How tall the pill stands. The default is what the clear-cache button was drawn at; a screen
    /// whose button is the point of the screen asks for the taller one the fork uses elsewhere.
    let pillHeight: CGFloat
    /// The pill's fill. Defaults to the destructive colour the clear-cache button was written for;
    /// an affirmative button passes its own.
    let fillColor: UIColor?
    /// An optional line under the pill, drawn in the accent colour and tappable on its own. The
    /// clear-cache screen passes nil and is unchanged.
    let caption: String?
    let action: () -> Void
    let captionAction: (() -> Void)?

    init(theme: PresentationTheme, title: String, isEnabled: Bool, followsKeyboard: Bool = true, pillHeight: CGFloat = 44.0, fillColor: UIColor? = nil, caption: String? = nil, action: @escaping () -> Void, captionAction: (() -> Void)? = nil) {
        self.theme = theme
        self.title = title
        self.isEnabled = isEnabled
        self.followsKeyboard = followsKeyboard
        self.pillHeight = pillHeight
        self.fillColor = fillColor
        self.caption = caption
        self.action = action
        self.captionAction = captionAction
    }

    func isEqual(to: ItemListControllerFooterItem) -> Bool {
        if let other = to as? PatchgramActionFooterItem {
            return self.theme === other.theme && self.title == other.title && self.isEnabled == other.isEnabled && self.followsKeyboard == other.followsKeyboard && self.pillHeight == other.pillHeight && self.fillColor == other.fillColor && self.caption == other.caption
        }
        return false
    }

    func node(current: ItemListControllerFooterItemNode?) -> ItemListControllerFooterItemNode {
        if let current = current as? PatchgramActionFooterItemNode {
            current.item = self
            return current
        } else {
            return PatchgramActionFooterItemNode(item: self)
        }
    }
}

final class PatchgramActionFooterItemNode: ItemListControllerFooterItemNode {
    // There is no panel. A bar drawn under the button is a slab with an edge no matter what
    // material it is made of, and the edge is the ugly part — it cuts the list in a straight line
    // across the screen. Instead the content dissolves into the background as it passes behind the
    // button: a vertical gradient from clear to the screen's own colour, so there is nothing to see
    // a boundary of. The button keeps its glass and floats over the result.
    private let fadeLayer: CAGradientLayer
    /// Old Design draws 12.0's footer instead: an opaque panel with a hairline along its top edge, and a
    /// flat 11pt-radius button on it. The fade and the glass rim below belong to the floating pill.
    private let panelBackgroundNode: NavigationBackgroundNode
    private let panelSeparatorNode: ASDisplayNode
    private let backgroundView: GlassBackgroundView
    private let fillView: UIView
    private let titleNode: ImmediateTextNode
    private let button: HighlightTrackingButton
    private let captionNode: ImmediateTextNode
    private let captionButton: HighlightTrackingButton

    private var pillFrame: CGRect = .zero
    private var captionFrame: CGRect = .zero
    private var panelFrame: CGRect = .zero
    private var validLayout: ContainerViewLayout?

    var item: PatchgramActionFooterItem {
        didSet {
            self.updateItem()
            if let layout = self.validLayout {
                let _ = self.updateLayout(layout: layout, transition: .immediate)
            }
        }
    }

    init(item: PatchgramActionFooterItem) {
        self.item = item

        self.fadeLayer = CAGradientLayer()
        self.fadeLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        self.fadeLayer.endPoint = CGPoint(x: 0.5, y: 1.0)

        self.panelBackgroundNode = NavigationBackgroundNode(color: item.theme.rootController.tabBar.backgroundColor)
        self.panelSeparatorNode = ASDisplayNode()
        self.panelSeparatorNode.isLayerBacked = true
        self.panelSeparatorNode.backgroundColor = item.theme.rootController.tabBar.separatorColor

        self.backgroundView = GlassBackgroundView()

        self.fillView = UIView()
        self.fillView.isUserInteractionEnabled = false
        self.fillView.clipsToBounds = true
        if #available(iOS 13.0, *) {
            self.fillView.layer.cornerCurve = .circular
        }

        self.titleNode = ImmediateTextNode()
        self.titleNode.displaysAsynchronously = false
        self.titleNode.isUserInteractionEnabled = false

        self.button = HighlightTrackingButton()

        self.captionNode = ImmediateTextNode()
        self.captionNode.displaysAsynchronously = false
        self.captionNode.isUserInteractionEnabled = false
        self.captionNode.maximumNumberOfLines = 2
        self.captionNode.textAlignment = .center

        self.captionButton = HighlightTrackingButton()

        super.init()

        if PatchgramDesign.isLegacyDesignEnabled {
            self.addSubnode(self.panelBackgroundNode)
            self.addSubnode(self.panelSeparatorNode)
        } else {
            self.layer.addSublayer(self.fadeLayer)
        }
        self.view.addSubview(self.backgroundView)
        self.view.addSubview(self.fillView)
        self.addSubnode(self.titleNode)
        self.view.addSubview(self.button)
        self.addSubnode(self.captionNode)
        self.view.addSubview(self.captionButton)

        self.button.addTarget(self, action: #selector(self.pressed), for: .touchUpInside)
        self.button.highligthedChanged = { [weak self] highlighted in
            guard let self, self.item.isEnabled else {
                return
            }
            if highlighted {
                self.fillView.layer.removeAnimation(forKey: "opacity")
                self.fillView.alpha = 0.7
                self.titleNode.layer.removeAnimation(forKey: "opacity")
                self.titleNode.alpha = 0.7
            } else {
                self.fillView.alpha = 1.0
                self.fillView.layer.animateAlpha(from: 0.7, to: 1.0, duration: 0.2)
                self.titleNode.alpha = 1.0
                self.titleNode.layer.animateAlpha(from: 0.7, to: 1.0, duration: 0.2)
            }
        }

        self.captionButton.addTarget(self, action: #selector(self.captionPressed), for: .touchUpInside)
        self.captionButton.highligthedChanged = { [weak self] highlighted in
            guard let self, self.item.caption != nil else {
                return
            }
            if highlighted {
                self.captionNode.layer.removeAnimation(forKey: "opacity")
                self.captionNode.alpha = 0.6
            } else {
                self.captionNode.alpha = 1.0
                self.captionNode.layer.animateAlpha(from: 0.6, to: 1.0, duration: 0.2)
            }
        }

        self.updateItem()
    }

    @objc private func pressed() {
        guard self.item.isEnabled else {
            return
        }
        self.item.action()
    }

    @objc private func captionPressed() {
        self.item.captionAction?()
    }

    private func updateItem() {
        let theme = self.item.theme
        // Filled rather than tinted, so it is not mistaken for the search bar it sits in place of.
        // The colour is the caller's: destructive where the button throws things away, the accent
        // where it offers something. The label takes the colour the theme uses for text on top of a
        // filled control either way.
        let isLegacyDesign = PatchgramDesign.isLegacyDesignEnabled
        if isLegacyDesign {
            self.panelBackgroundNode.updateColor(color: theme.rootController.tabBar.backgroundColor, transition: .immediate)
            self.panelSeparatorNode.backgroundColor = theme.rootController.tabBar.separatorColor
        }
        // 12.0 writes on a filled primary control in the colour the theme keeps for exactly that.
        let textColor: UIColor = isLegacyDesign ? theme.list.itemCheckColors.foregroundColor : (theme.overallDarkAppearance ? .white : .black)
        self.titleNode.attributedText = NSAttributedString(string: self.item.title, font: Font.semibold(17.0), textColor: self.item.isEnabled ? textColor : textColor.withAlphaComponent(0.4))
        self.updateFadeColors(theme: theme)
        let fill = self.item.fillColor ?? theme.list.itemDestructiveColor
        self.fillView.backgroundColor = fill.withAlphaComponent(self.item.isEnabled ? 1.0 : 0.5)
        self.button.isEnabled = self.item.isEnabled

        if let caption = self.item.caption {
            self.captionNode.attributedText = NSAttributedString(string: caption, font: Font.regular(isLegacyDesign ? 17.0 : 14.0), textColor: theme.list.itemAccentColor)
            self.captionNode.isHidden = false
            self.captionButton.isHidden = false
        } else {
            self.captionNode.attributedText = nil
            self.captionNode.isHidden = true
            self.captionButton.isHidden = true
        }
    }

    // Nothing to fade. The stock behaviour dissolves the panel over the last 30pt of the list so
    // the button stops looking like it sits on a bar — but there is no bar here, and the gradient
    // has to keep working at the bottom of the list, where content is still passing behind the
    // button.
    override func updateBackgroundAlpha(_ alpha: CGFloat, transition: ContainedViewLayoutTransition) {
        guard PatchgramDesign.isLegacyDesignEnabled else {
            return
        }
        // 12.0's panel fades in as content arrives under it, and out when the list ends there.
        transition.updateAlpha(node: self.panelBackgroundNode, alpha: alpha)
        transition.updateAlpha(node: self.panelSeparatorNode, alpha: alpha)
    }

    override func updateLayout(layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) -> CGFloat {
        self.validLayout = layout

        let theme = self.item.theme
        // The list caps its content at 674pt and centres it; the pill follows the same inset so it
        // lines up with the blocks above it.
        let sideInset = max(16.0, floor((layout.size.width - 674.0) / 2.0))
        let leftInset = sideInset + layout.safeInsets.left
        let rightInset = sideInset + layout.safeInsets.right

        let isLegacyDesign = PatchgramDesign.isLegacyDesignEnabled
        let pillHeight = self.item.pillHeight
        // 12.0's own action footer: 9pt above the button, and a wider gap to a secondary line under it.
        let topInset: CGFloat = isLegacyDesign ? 9.0 : 8.0
        let legacyGap: CGFloat = layout.size.width > 320.0 ? 23.0 : 16.0
        let bottomInset: CGFloat = isLegacyDesign ? legacyGap : 10.0
        let captionSpacing: CGFloat = isLegacyDesign ? legacyGap : 8.0

        // Screens without text input must not reuse the keyboard inset left by the
        // previous screen when an asynchronous item update relays out this footer.
        let insets = layout.insets(options: self.item.followsKeyboard ? [.input] : [])

        // The caption is measured before the panel height is decided, because the panel has to be
        // tall enough to hold it — the list's bottom inset comes from this number, and a caption
        // measured afterwards would be drawn over the last row.
        var captionSize = CGSize()
        if self.item.caption != nil {
            let captionWidth = max(0.0, layout.size.width - leftInset - rightInset)
            captionSize = self.captionNode.updateLayout(CGSize(width: captionWidth, height: 100.0))
        }

        var panelHeight = topInset + pillHeight + bottomInset
        if captionSize.height > 0.0 {
            panelHeight += captionSpacing + captionSize.height
        }
        let totalPanelHeight: CGFloat
        if self.item.followsKeyboard, let inputHeight = layout.inputHeight, inputHeight > 0.0 {
            totalPanelHeight = panelHeight + insets.bottom
        } else {
            panelHeight += insets.bottom
            totalPanelHeight = panelHeight
        }

        let panelMinY = layout.size.height - totalPanelHeight
        let pillFrame = CGRect(x: leftInset, y: panelMinY + topInset, width: max(0.0, layout.size.width - leftInset - rightInset), height: pillHeight)
        self.pillFrame = pillFrame

        // The panel spans the full width, ignoring the pill's own inset: it is the floor the list
        // scrolls behind, and a floor with margins would show the content sliding past beside it.
        let panelFrame = CGRect(origin: CGPoint(x: 0.0, y: panelMinY), size: CGSize(width: layout.size.width, height: totalPanelHeight))
        self.panelFrame = panelFrame
        // Taller than the button so the fade has room to be gradual — a short gradient reads as a
        // hard edge again. CATransaction disables the implicit animation the layer would otherwise
        // run on every scroll-driven relayout.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.fadeLayer.frame = CGRect(
            origin: CGPoint(x: 0.0, y: panelFrame.minY - 24.0),
            size: CGSize(width: panelFrame.width, height: panelFrame.height + 24.0)
        )
        CATransaction.commit()
        if isLegacyDesign {
            // The panel is the floor the list scrolls behind, with the hairline along its top edge.
            let panelBackgroundFrame = CGRect(origin: panelFrame.origin, size: CGSize(width: panelFrame.width, height: panelHeight))
            transition.updateFrame(node: self.panelBackgroundNode, frame: panelBackgroundFrame)
            self.panelBackgroundNode.update(size: panelBackgroundFrame.size, transition: transition)
            transition.updateFrame(node: self.panelSeparatorNode, frame: CGRect(origin: panelFrame.origin, size: CGSize(width: panelFrame.width, height: UIScreenPixel)))
        } else {
            self.updateFadeColors(theme: theme)
        }

        transition.updateFrame(view: self.fillView, frame: pillFrame)
        self.fillView.layer.cornerRadius = isLegacyDesign ? 11.0 : pillFrame.height * 0.5

        self.backgroundView.isHidden = isLegacyDesign
        if !isLegacyDesign {
            transition.updateFrame(view: self.backgroundView, frame: pillFrame)
            self.backgroundView.update(
                size: pillFrame.size,
                cornerRadius: pillFrame.height * 0.5,
                isDark: theme.overallDarkAppearance,
                tintColor: GlassBackgroundView.TintColor(kind: .panel),
                isInteractive: false,
                transition: .immediate
            )
        }

        let titleSize = self.titleNode.updateLayout(CGSize(width: max(0.0, pillFrame.width - 24.0), height: pillFrame.height))
        transition.updateFrame(node: self.titleNode, frame: CGRect(
            origin: CGPoint(x: pillFrame.minX + floor((pillFrame.width - titleSize.width) / 2.0), y: pillFrame.minY + floor((pillFrame.height - titleSize.height) / 2.0)),
            size: titleSize
        ))
        transition.updateFrame(view: self.button, frame: pillFrame)

        if captionSize.height > 0.0 {
            let captionFrame = CGRect(
                origin: CGPoint(x: floor((layout.size.width - captionSize.width) / 2.0), y: pillFrame.maxY + captionSpacing),
                size: captionSize
            )
            self.captionFrame = captionFrame
            transition.updateFrame(node: self.captionNode, frame: captionFrame)
            transition.updateFrame(view: self.captionButton, frame: captionFrame.insetBy(dx: -8.0, dy: -6.0))
        } else {
            self.captionFrame = .zero
        }

        return panelHeight
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if PatchgramDesign.isLegacyDesignEnabled {
            // The panel is opaque, so it takes the touches that land on it, as 12.0's does.
            return self.panelFrame.contains(point)
        }
        // Only the controls. Everything around them is see-through now, so a touch there belongs to
        // the list underneath — swallowing it would make the bottom of the screen refuse to scroll
        // for no reason the reader can see. The list keeps a bottom inset the height of this footer,
        // so at rest nothing tappable ever comes to rest under the button.
        return self.pillFrame.contains(point) || (self.captionFrame.height > 0.0 && self.captionFrame.insetBy(dx: -8.0, dy: -6.0).contains(point))
    }

    private func updateFadeColors(theme: PresentationTheme) {
        let color = theme.list.blocksBackgroundColor
        // Three stops rather than two: a straight linear ramp still shows a faint band where it
        // starts, and holding the last third opaque keeps the button on a settled ground.
        self.fadeLayer.colors = [
            color.withAlphaComponent(0.0).cgColor,
            color.withAlphaComponent(0.85).cgColor,
            color.cgColor
        ]
        self.fadeLayer.locations = [0.0, 0.55, 1.0]
    }
}
