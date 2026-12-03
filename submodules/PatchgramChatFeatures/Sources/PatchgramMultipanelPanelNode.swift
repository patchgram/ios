import Foundation
import UIKit
import Display
import AsyncDisplayKit
import AppBundle
import TelegramPresentationData
import TelegramUIPreferences
import PatchgramPreferences
import ChatPresentationInterfaceState
import LegacyChatHeaderPanelComponent
import PatchgramDesignCore

/// One button of the multipanel as it is drawn. `isOn` is the button's state where it has one (the chat is
/// muted, for Notifications).
public struct PatchgramMultipanelItem: Equatable {
    public let button: PatchgramMultipanelButton
    public let isOn: Bool

    public init(button: PatchgramMultipanelButton, isOn: Bool) {
        self.button = button
        self.isOn = isOn
    }
}

/// Patchgram multipanel: a row of quick-action icons under the chat's title. It is one panel of the
/// chat's header-panel stack (`HeaderPanelContainerComponent`), so the stack draws its background — a glass
/// capsule in the new design, the navigation bar's own background stretched down over it in Old Design —
/// and the history's top inset grows by its height. The node draws only the icons.
public final class PatchgramMultipanelPanelNode: ChatTitleAccessoryPanelNode {
    public static let panelHeight: CGFloat = 40.0

    private let action: (PatchgramMultipanelButton, ASDisplayNode) -> Void
    private var buttonNodes: [PatchgramMultipanelButton: HighlightableButtonNode] = [:]

    private(set) var items: [PatchgramMultipanelItem] = []
    private var theme: PresentationTheme?
    private var validLayout: (width: CGFloat, leftInset: CGFloat, rightInset: CGFloat)?

    public init(action: @escaping (PatchgramMultipanelButton, ASDisplayNode) -> Void) {
        self.action = action

        super.init()
    }

    /// Updates the buttons in place; the panel's height never changes, so no chat layout is needed.
    public func updateItems(_ items: [PatchgramMultipanelItem]) {
        if self.items == items {
            return
        }
        self.items = items
        if let theme = self.theme {
            self.applyItems(theme: theme, themeUpdated: false)
        }
    }

    private func applyItems(theme: PresentationTheme, themeUpdated: Bool) {
        let color: UIColor
        if PatchgramDesign.isLegacyDesignEnabled {
            // 12.0's accessory bars draw their controls in the navigation bar's accent.
            color = theme.rootController.navigationBar.accentTextColor
        } else {
            // The glass header panels draw theirs in the panel control colour (the pinned list button).
            color = theme.chat.inputPanel.panelControlColor
        }

        var validButtons = Set<PatchgramMultipanelButton>()
        for item in self.items {
            validButtons.insert(item.button)
            let buttonNode: HighlightableButtonNode
            if let current = self.buttonNodes[item.button] {
                buttonNode = current
            } else {
                buttonNode = HighlightableButtonNode()
                buttonNode.accessibilityLabel = patchgramMultipanelAccessibilityLabel(item.button)
                buttonNode.addTarget(self, action: #selector(self.buttonPressed(_:)), forControlEvents: .touchUpInside)
                self.buttonNodes[item.button] = buttonNode
                self.addSubnode(buttonNode)
            }
            buttonNode.setImage(patchgramMultipanelIcon(item, color: color), for: [])
            if item.button == .notifications {
                buttonNode.accessibilityValue = item.isOn ? patchgramLocalized("Off") : patchgramLocalized("On")
            }
        }
        for (button, buttonNode) in self.buttonNodes where !validButtons.contains(button) {
            buttonNode.removeFromSupernode()
            self.buttonNodes.removeValue(forKey: button)
        }

        self.layoutButtons()
    }

    private func layoutButtons() {
        guard let (width, leftInset, rightInset) = self.validLayout, !self.items.isEmpty else {
            return
        }
        let height = PatchgramMultipanelPanelNode.panelHeight
        let sideInset: CGFloat = 8.0
        let availableWidth = max(1.0, width - leftInset - rightInset - sideInset * 2.0)
        // Spread across the bar like the reference, but a wide bar (iPad, landscape) keeps the icons in a
        // compact centred group rather than scattering four of them over a whole screen.
        let slotWidth = floor(min(96.0, availableWidth / CGFloat(self.items.count)))
        let rowWidth = slotWidth * CGFloat(self.items.count)
        var x = leftInset + sideInset + floor((availableWidth - rowWidth) * 0.5)
        for item in self.items {
            guard let buttonNode = self.buttonNodes[item.button] else {
                continue
            }
            buttonNode.frame = CGRect(origin: CGPoint(x: x, y: 0.0), size: CGSize(width: slotWidth, height: height))
            x += slotWidth
        }
    }

    // ASControlNode hands the node itself to the selector.
    @objc private func buttonPressed(_ sender: ASDisplayNode) {
        guard let (button, buttonNode) = self.buttonNodes.first(where: { $0.value === sender }) else {
            return
        }
        self.action(button, buttonNode)
    }

    public override func updateLayout(width: CGFloat, leftInset: CGFloat, rightInset: CGFloat, transition: ContainedViewLayoutTransition, interfaceState: ChatPresentationInterfaceState) -> LayoutResult {
        let themeUpdated = self.theme !== interfaceState.theme
        self.theme = interfaceState.theme
        self.validLayout = (width, leftInset, rightInset)
        self.applyItems(theme: interfaceState.theme, themeUpdated: themeUpdated)

        let height = PatchgramMultipanelPanelNode.panelHeight
        return LayoutResult(backgroundHeight: height, insetHeight: height, hitTestSlop: 0.0)
    }
}

private func patchgramMultipanelAccessibilityLabel(_ button: PatchgramMultipanelButton) -> String {
    switch button {
    case .pinned:
        return patchgramLocalized("Pinned Messages")
    case .scrollToTop:
        return patchgramLocalized("Scroll to Top")
    case .notifications:
        return patchgramLocalized("Notifications")
    case .media:
        return patchgramLocalized("Media")
    case .clearCache:
        return patchgramLocalized("Clear Cache")
    case .search:
        return patchgramLocalized("Search")
    case .call:
        return patchgramLocalized("Call")
    case .recentActions:
        return patchgramLocalized("Recent Actions")
    }
}

private var patchgramMultipanelIconCache: [String: UIImage] = [:]

/// A 24pt glyph in `color`: the bundled context-menu icons as they are, the large vector ones
/// (Patchgram's shield and storage, drawn on a 512pt canvas) fitted into the same box, and the
/// scroll-to-top arrow, which has no bundled icon, drawn here.
private func patchgramMultipanelIcon(_ item: PatchgramMultipanelItem, color: UIColor) -> UIImage? {
    let name: String
    var contentScale: CGFloat = 1.0
    switch item.button {
    case .pinned:
        name = "Chat/Context Menu/Pin"
    case .scrollToTop:
        name = ""
    case .notifications:
        name = item.isOn ? "Chat/Context Menu/Muted" : "Chat/Context Menu/Unmute"
    case .media:
        name = "Chat/Context Menu/Image"
    case .clearCache:
        name = "PatchgramStorage"
        contentScale = 0.86
    case .search:
        name = "Chat/Context Menu/Search"
    case .call:
        name = "Chat/Context Menu/Call"
    case .recentActions:
        name = "PatchgramShield"
        contentScale = 0.86
    }

    let key = "\(item.button.rawValue)-\(name)-\(color.argb)"
    if let cached = patchgramMultipanelIconCache[key] {
        return cached
    }

    let size = CGSize(width: 24.0, height: 24.0)
    let result: UIImage?
    if item.button == .scrollToTop {
        result = generateImage(size, rotatedContext: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(1.66)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            // The bar the arrow points at: the start of the chat.
            context.move(to: CGPoint(x: 5.0, y: 4.5))
            context.addLine(to: CGPoint(x: 19.0, y: 4.5))
            context.strokePath()
            context.move(to: CGPoint(x: 12.0, y: 20.0))
            context.addLine(to: CGPoint(x: 12.0, y: 9.0))
            context.strokePath()
            context.move(to: CGPoint(x: 7.0, y: 14.0))
            context.addLine(to: CGPoint(x: 12.0, y: 9.0))
            context.addLine(to: CGPoint(x: 17.0, y: 14.0))
            context.strokePath()
        })
    } else if let image = UIImage(bundleImageName: name), image.size.width > 0.0, image.size.height > 0.0 {
        let boxSize = CGSize(width: size.width * contentScale, height: size.height * contentScale)
        let scale = min(1.0, min(boxSize.width / image.size.width, boxSize.height / image.size.height))
        let fittedSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let fittedRect = CGRect(x: (size.width - fittedSize.width) * 0.5, y: (size.height - fittedSize.height) * 0.5, width: fittedSize.width, height: fittedSize.height)
        // The rotated context is top-down, as UIKit draws.
        result = generateImage(size, rotatedContext: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            UIGraphicsPushContext(context)
            image.draw(in: fittedRect)
            UIGraphicsPopContext()
            context.setBlendMode(.sourceIn)
            context.setFillColor(color.cgColor)
            context.fill(CGRect(origin: CGPoint(), size: size))
        })
    } else {
        result = nil
    }
    if let result {
        patchgramMultipanelIconCache[key] = result
    }
    return result
}
