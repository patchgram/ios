import Foundation
import UIKit
import Display
import TelegramCore
import TelegramPresentationData
import AccountContext
import AsyncDisplayKit
import ComponentFlow
import ContextUI
import GiftItemComponent
import BundleIconComponent
import PatchgramLegacyUI

// Patchgram "Grid sending": the three-column board both the grid and the gift picker are drawn on.
//
// The two screens differ only in what a square means — a slot to fill, or a gift to choose — so the
// measuring, the column arithmetic and the reuse of tile views live here once. Written against a
// plain scroll view rather than a list: the board is a fixed three columns whose height is known
// from the item count, which is exactly the case a list view's recycling buys nothing for.
final class PatchgramGiftBoard {
    static let columnCount: Int = 3
    static let sideInset: CGFloat = 16.0
    static let spacing: CGFloat = 10.0

    // The height the store uses for its own gift tiles. Derived from nothing — it is simply the
    // number the gift screen lays its grid out with, and a square here has to match one there or the
    // empty and filled squares end up different shapes.
    static let tileHeight: CGFloat = 154.0

    static func tileSize(width: CGFloat) -> CGSize {
        let available = width - sideInset * 2.0 - spacing * CGFloat(columnCount - 1)
        let side = floor(available / CGFloat(columnCount))
        return CGSize(width: side, height: tileHeight)
    }

    static func tileFrame(index: Int, width: CGFloat, topInset: CGFloat) -> CGRect {
        let size = self.tileSize(width: width)
        let column = index % columnCount
        let row = index / columnCount
        return CGRect(
            origin: CGPoint(
                x: sideInset + CGFloat(column) * (size.width + spacing),
                y: topInset + CGFloat(row) * (size.height + spacing)
            ),
            size: size
        )
    }

    static func contentHeight(itemCount: Int, width: CGFloat, topInset: CGFloat, bottomInset: CGFloat) -> CGFloat {
        let rows = (itemCount + columnCount - 1) / columnCount
        if rows == 0 {
            return topInset + bottomInset
        }
        let size = self.tileSize(width: width)
        return topInset + CGFloat(rows) * size.height + CGFloat(rows - 1) * spacing + bottomInset
    }
}

/// An empty square: the shape of a gift tile with nothing in it, so the board reads as a set of
/// places rather than a set of things.
final class PatchgramGiftEmptyTileView: HighlightTrackingButton {
    private let backgroundView: UIView
    private let plusLabel: UILabel

    override init(frame: CGRect) {
        self.backgroundView = UIView()
        self.backgroundView.isUserInteractionEnabled = false
        self.plusLabel = UILabel()
        self.plusLabel.text = "+"
        self.plusLabel.textAlignment = .center
        self.plusLabel.isUserInteractionEnabled = false

        super.init(frame: frame)

        self.addSubview(self.backgroundView)
        self.addSubview(self.plusLabel)

        self.highligthedChanged = { [weak self] highlighted in
            guard let self else {
                return
            }
            if highlighted {
                self.backgroundView.layer.removeAnimation(forKey: "opacity")
                self.backgroundView.alpha = 0.6
            } else {
                self.backgroundView.alpha = 1.0
                self.backgroundView.layer.animateAlpha(from: 0.6, to: 1.0, duration: 0.2)
            }
        }
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    func update(theme: PresentationTheme, size: CGSize) {
        self.backgroundView.backgroundColor = theme.list.itemBlocksBackgroundColor.withMultipliedBrightnessBy(theme.overallDarkAppearance ? 1.25 : 0.97)
        self.backgroundView.layer.cornerRadius = 10.0
        self.plusLabel.font = Font.regular(34.0)
        self.plusLabel.textColor = theme.list.itemSecondaryTextColor.withAlphaComponent(0.6)

        self.backgroundView.frame = CGRect(origin: .zero, size: size)
        self.plusLabel.frame = CGRect(origin: .zero, size: size)
    }
}

/// A filled square. The gift itself is drawn by the shared gift tile, so a square in the grid looks
/// like a gift anywhere else in the app.
final class PatchgramGiftFilledTileView: UIView {
    private let componentView = ComponentView<Empty>()
    var action: (() -> Void)?
    var contextAction: ((UIView, ContextGesture) -> Void)?

    func update(context: AccountContext, theme: PresentationTheme, strings: PresentationStrings, gift: StarGift.Gift, size: CGSize) {
        // The same marks the store puts on a gift, so a square says the same thing about it as the
        // place it was chosen from: a band for a limited gift, and for one that asks for Premium the
        // orange band and outline that set it apart there.
        var ribbon: GiftItemComponent.Ribbon?
        var outline: GiftItemComponent.Outline?
        if gift.availability != nil {
            let text: String
            if let perUserLimit = gift.perUserLimit {
                text = strings.Gift_Options_Gift_Limited_Left(perUserLimit.remains)
            } else {
                text = strings.Gift_Options_Gift_Limited
            }
            ribbon = GiftItemComponent.Ribbon(text: text, color: .blue)
        }
        if gift.flags.contains(.requiresPremium) {
            let text: String
            if let perUserLimit = gift.perUserLimit {
                text = strings.Gift_Options_Gift_Premium_Left(perUserLimit.remains)
            } else {
                text = strings.Gift_Options_Gift_Premium
            }
            ribbon = GiftItemComponent.Ribbon(text: text, color: .orange)
            outline = .orange
        }

        let _ = self.componentView.update(
            transition: .immediate,
            component: AnyComponent(GiftItemComponent(
                context: context,
                style: .glass,
                theme: theme,
                strings: strings,
                subject: .starGift(gift: gift, price: "# \(gift.price)"),
                ribbon: ribbon,
                outline: outline,
                isLoading: false,
                action: { [weak self] in
                    self?.action?()
                },
                // Handed over only when there is something to handle it. Passing a closure that
                // does nothing still installs the long-press gesture, and while the board is being
                // rearranged that press is how a gift is picked up.
                contextAction: self.contextAction == nil ? nil : { [weak self] view, gesture in
                    self?.contextAction?(view, gesture)
                }
            )),
            environment: {},
            containerSize: size
        )
        if let view = self.componentView.view {
            if view.superview == nil {
                self.addSubview(view)
            }
            view.frame = CGRect(origin: .zero, size: size)
        }
    }
}

/// A plain text control for the navigation bar, made a node rather than a system bar button so the
/// menu it opens has something real to anchor to. A system bar button exposes no view, and a menu
/// anchored to the bar itself opens from the middle of the screen instead of from the control.
final class PatchgramNavigationTextButtonNode: ASDisplayNode {
    private let textNode: ImmediateTextNode
    private let pressed: () -> Void

    init(title: String, color: UIColor, pressed: @escaping () -> Void) {
        self.textNode = ImmediateTextNode()
        self.textNode.attributedText = NSAttributedString(string: title, font: Font.regular(17.0), textColor: color)
        self.pressed = pressed

        super.init()

        self.addSubnode(self.textNode)
    }

    // The navigation bar asks for the size rather than reading the frame; without answering, the
    // control is handed the whole bar and stretches across it.
    override func calculateSizeThatFits(_ constrainedSize: CGSize) -> CGSize {
        let textSize = self.textNode.updateLayout(constrainedSize)
        let size = CGSize(width: textSize.width + 10.0 * 2.0, height: 44.0)
        self.textNode.frame = CGRect(origin: CGPoint(x: 10.0, y: floorToScreenPixels((size.height - textSize.height) / 2.0)), size: textSize)
        return size
    }

    override func didLoad() {
        super.didLoad()

        self.view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapped)))
    }

    @objc private func tapped() {
        self.pressed()
    }
}

/// The picker's filter control outside Old Design: the profile's gift filter button (its sort icon,
/// a press that opens the menu out of the bar's glass button, a long press that opens it as the
/// press goes on). The text node above is not hit under the glass bar, which takes the touch for its
/// own button and only forwards it to a control.
final class PatchgramGiftFilterHeaderButton: HighlightableButtonNode {
    let referenceNode: ContextReferenceContentNode
    let containerNode: ContextControllerSourceNode
    private let icon = ComponentView<Empty>()

    var contextAction: ((ASDisplayNode, ContextGesture?) -> Void)?

    init(theme: PresentationTheme) {
        self.referenceNode = ContextReferenceContentNode()
        self.containerNode = ContextControllerSourceNode()
        self.containerNode.animateScale = false

        super.init()

        self.containerNode.addSubnode(self.referenceNode)
        self.addSubnode(self.containerNode)

        self.containerNode.shouldBegin = { [weak self] _ in
            return self?.contextAction != nil
        }
        self.containerNode.activated = { [weak self] gesture, _ in
            guard let self else {
                return
            }
            self.contextAction?(self.containerNode, gesture)
        }

        let iconSize = self.icon.update(
            transition: .immediate,
            component: AnyComponent(BundleIconComponent(
                name: "Peer Info/SortIcon",
                tintColor: theme.chat.inputPanel.panelControlColor
            )),
            environment: {},
            containerSize: CGSize(width: 44.0, height: 44.0)
        )
        if let view = self.icon.view {
            view.isUserInteractionEnabled = false
            self.referenceNode.view.addSubview(view)
            view.frame = CGRect(origin: CGPoint(x: 7.0, y: 7.0), size: iconSize)
        }
        self.containerNode.frame = CGRect(origin: CGPoint(), size: CGSize(width: 44.0, height: 44.0))
        self.referenceNode.frame = self.containerNode.bounds
        self.accessibilityLabel = patchgramLocalized("Filter")
        self.accessibilityTraits = .button
    }

    override func calculateSizeThatFits(_ constrainedSize: CGSize) -> CGSize {
        return CGSize(width: 44.0, height: 44.0)
    }
}

/// Calls off any context gesture inside a view.
///
/// A press that turns into a drag has already started the gesture that opens the menu; toggling the
/// recognizer off and on is what makes it forget, since cancelling alone leaves it armed.
func patchgramCancelContextGestures(in view: UIView) {
    for recognizer in view.gestureRecognizers ?? [] {
        if let recognizer = recognizer as? ContextGesture {
            recognizer.cancel()
            recognizer.isEnabled = false
            recognizer.isEnabled = true
        }
    }
    for subview in view.subviews {
        patchgramCancelContextGestures(in: subview)
    }
}
