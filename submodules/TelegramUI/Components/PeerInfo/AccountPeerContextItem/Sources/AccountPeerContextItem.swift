import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import PresentationDataUtils
import ContextUI
import AvatarNode
import EmojiStatusComponent
import AccountContext
import PatchgramDesignCore

public final class AccountPeerContextItem: ContextMenuCustomItem {
    let context: AccountContext
    let account: Account
    let peer: EnginePeer
    let namePrefix: String?
    let unreadCount: Int32
    let action: (ContextControllerProtocol, @escaping (ContextMenuActionResult) -> Void) -> Void
    
    public init(context: AccountContext, account: Account, peer: EnginePeer, namePrefix: String? = nil, unreadCount: Int32 = 0, action: @escaping (ContextControllerProtocol, @escaping (ContextMenuActionResult) -> Void) -> Void) {
        self.context = context
        self.account = account
        self.peer = peer
        self.namePrefix = namePrefix
        self.unreadCount = unreadCount
        self.action = action
    }
    
    public func node(presentationData: PresentationData, getController: @escaping () -> ContextControllerProtocol?, actionSelected: @escaping (ContextMenuActionResult) -> Void) -> ContextMenuCustomNode {
        return AccountPeerContextItemNode(presentationData: presentationData, item: self, getController: getController, actionSelected: actionSelected)
    }
}

/// The unread count on an accent pill, as the menu's own action rows draw their badge.
private func generateCountImage(count: Int32, presentationData: PresentationData) -> UIImage? {
    let colors = presentationData.theme.list.itemCheckColors
    let string = NSAttributedString(
        string: compactNumericCountString(Int(count), decimalSeparator: presentationData.dateTimeFormat.decimalSeparator),
        font: Font.regular(13.0),
        textColor: colors.foregroundColor
    )
    let textBounds = string.boundingRect(with: CGSize(width: 100.0, height: 100.0), options: [.usesLineFragmentOrigin], context: nil)
    let height = ceil(textBounds.height) + 2.0
    let size = CGSize(width: max(height, ceil(textBounds.width) + 10.0), height: height)
    return generateImage(size, rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        context.setFillColor(colors.fillColor.cgColor)
        context.addPath(UIBezierPath(roundedRect: CGRect(origin: CGPoint(), size: size), cornerRadius: size.height * 0.5).cgPath)
        context.fillPath()
        
        UIGraphicsPushContext(context)
        string.draw(at: CGPoint(x: textBounds.minX + floor((size.width - textBounds.width) * 0.5), y: textBounds.minY + 1.0))
        UIGraphicsPopContext()
    })
}

private final class AccountPeerContextItemNode: ASDisplayNode, ContextMenuCustomNode {
    private let item: AccountPeerContextItem
    private let presentationData: PresentationData
    private let getController: () -> ContextControllerProtocol?
    private let actionSelected: (ContextMenuActionResult) -> Void
    
    /// The glass menu highlights rows with the stack's shared pill, which the legacy menu turns
    /// off — so under Old Design the row fills itself, like every legacy action row does.
    private let highlightedBackgroundNode: ASDisplayNode?
    private let buttonNode: HighlightTrackingButtonNode
    private let textClippingNode: ASDisplayNode
    private let textFadeMaskLayer: SimpleGradientLayer
    private let textNode: ImmediateTextNode
    private let avatarNode: AvatarNode
    private let emojiStatusView: ComponentView<Empty>
    /// The account's unread count, at the end of the row's content; nil when there is nothing unread.
    private let countNode: ASImageNode?

    init(presentationData: PresentationData, item: AccountPeerContextItem, getController: @escaping () -> ContextControllerProtocol?, actionSelected: @escaping (ContextMenuActionResult) -> Void) {
        self.item = item
        self.presentationData = presentationData
        self.getController = getController
        self.actionSelected = actionSelected

        let textFont = Font.regular(presentationData.listsFontSize.baseDisplaySize * 17.0 / 17.0)

        if PatchgramDesign.isLegacyDesignEnabled {
            let highlightedBackgroundNode = ASDisplayNode()
            highlightedBackgroundNode.isAccessibilityElement = false
            highlightedBackgroundNode.isUserInteractionEnabled = false
            highlightedBackgroundNode.backgroundColor = presentationData.theme.contextMenu.itemHighlightedBackgroundColor
            highlightedBackgroundNode.alpha = 0.0
            self.highlightedBackgroundNode = highlightedBackgroundNode
        } else {
            self.highlightedBackgroundNode = nil
        }

        self.textNode = ImmediateTextNode()
        self.textNode.isAccessibilityElement = false
        self.textNode.isUserInteractionEnabled = false
        self.textNode.displaysAsynchronously = false
        let peerTitle = item.peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
        let displayTitle = (item.namePrefix ?? "") + peerTitle
        self.textNode.attributedText = NSAttributedString(string: displayTitle, font: textFont, textColor: presentationData.theme.contextMenu.primaryColor)
        self.textNode.maximumNumberOfLines = 1
        
        self.textClippingNode = ASDisplayNode()
        self.textClippingNode.isUserInteractionEnabled = false
        self.textClippingNode.clipsToBounds = true
        
        self.textFadeMaskLayer = SimpleGradientLayer()
        self.textFadeMaskLayer.colors = AccountPeerContextItemTitleLayout.fadeAlphas.map { UIColor(white: 0.0, alpha: $0).cgColor }
        self.textFadeMaskLayer.locations = AccountPeerContextItemTitleLayout.fadeLocations.map { NSNumber(value: Double($0)) }
        
        self.avatarNode = AvatarNode(font: avatarPlaceholderFont(size: 14.0))
        
        self.emojiStatusView = ComponentView<Empty>()
        
        if item.unreadCount > 0 {
            let countNode = ASImageNode()
            countNode.isAccessibilityElement = false
            countNode.isUserInteractionEnabled = false
            countNode.displaysAsynchronously = false
            countNode.image = generateCountImage(count: item.unreadCount, presentationData: presentationData)
            self.countNode = countNode
        } else {
            self.countNode = nil
        }
        
        self.buttonNode = HighlightTrackingButtonNode()
        self.buttonNode.isAccessibilityElement = true
        self.buttonNode.accessibilityLabel = displayTitle
        if item.unreadCount > 0 {
            self.buttonNode.accessibilityValue = presentationData.strings.VoiceOver_Chat_UnreadMessages(item.unreadCount)
        }
        
        super.init()

        self.highlightedBackgroundNode.flatMap(self.addSubnode)
        self.textClippingNode.addSubnode(self.textNode)
        self.addSubnode(self.textClippingNode)
        self.addSubnode(self.avatarNode)
        self.countNode.flatMap(self.addSubnode)
        self.addSubnode(self.buttonNode)

        if self.highlightedBackgroundNode != nil {
            self.buttonNode.highligthedChanged = { [weak self] highlighted in
                guard let strongSelf = self, let highlightedBackgroundNode = strongSelf.highlightedBackgroundNode else {
                    return
                }
                if highlighted {
                    highlightedBackgroundNode.alpha = 1.0
                } else {
                    highlightedBackgroundNode.alpha = 0.0
                    highlightedBackgroundNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3)
                }
            }
        }
        self.buttonNode.addTarget(self, action: #selector(self.buttonPressed), forControlEvents: .touchUpInside)
    }

    func updateLayout(constrainedWidth: CGFloat, constrainedHeight: CGFloat) -> (CGSize, (CGSize, ContainedViewLayoutTransition) -> Void) {
        let isLegacyMenu = PatchgramDesign.isLegacyDesignEnabled
        let sideInset: CGFloat = isLegacyMenu ? 16.0 : 18.0
        let iconSideInset: CGFloat = isLegacyMenu ? 12.0 : 20.0
        let verticalInset: CGFloat = isLegacyMenu ? 12.0 : 11.0

        let iconSize = CGSize(width: 28.0, height: 28.0)
        
        let standardIconWidth: CGFloat = 32.0
        var rightTextInset: CGFloat = sideInset
        if !iconSize.width.isZero {
            rightTextInset = max(iconSize.width, standardIconWidth) + iconSideInset + sideInset - 12.0
        }
        
        // Where the name and everything after it must end.
        let contentTrailingInset = rightTextInset
        let countSize = self.countNode?.image?.size
        rightTextInset += AccountPeerContextItemTitleLayout.countReservedWidth(countSize: countSize)
        
        self.avatarNode.setPeer(context: self.item.context, account: self.item.account, theme: self.presentationData.theme, peer: self.item.peer)
        
        var iconContent: EmojiStatusComponent.Content?
        if case let .user(user) = self.item.peer {
            if let emojiStatus = user.emojiStatus {
                iconContent = .animation(content: .customEmoji(fileId: emojiStatus.fileId), size: CGSize(width: 28.0, height: 28.0), placeholderColor: self.presentationData.theme.list.mediaPlaceholderColor, themeColor: self.presentationData.theme.list.itemAccentColor, loopMode: .forever)
            } else if user.isPremium {
                iconContent = .premium(color: self.presentationData.theme.list.itemAccentColor)
            }
        } else if case let .channel(channel) = self.item.peer {
            if let emojiStatus = channel.emojiStatus {
                iconContent = .animation(content: .customEmoji(fileId: emojiStatus.fileId), size: CGSize(width: 28.0, height: 28.0), placeholderColor: self.presentationData.theme.list.mediaPlaceholderColor, themeColor: self.presentationData.theme.list.itemAccentColor, loopMode: .forever)
            }
        }
        // The badge (emoji status or Premium star) follows the name, so its width is kept out of the name's.
        if iconContent != nil {
            rightTextInset += 32.0
        }
        
        // A name that does not fit is not truncated: it is laid out in full and fades out (AccountPeerContextItemTitleLayout).
        let textLayout = self.textNode.updateLayoutFullInfo(CGSize(width: 10000.0, height: .greatestFiniteMagnitude))
        let textSize = textLayout.size
        let textIsRTL = textLayout.trailingLineIsRTL
        let textWidth = min(textSize.width, constrainedWidth - sideInset - rightTextInset)
        
        return (CGSize(width: textWidth + sideInset + rightTextInset, height: verticalInset * 2.0 + textSize.height), { size, transition in
            var emojiStatusSize: CGSize?
            if let iconContent {
                emojiStatusSize = self.emojiStatusView.update(
                    transition: .immediate,
                    component: AnyComponent(EmojiStatusComponent(
                        context: self.item.context,
                        animationCache: self.item.context.animationCache,
                        animationRenderer: self.item.context.animationRenderer,
                        content: iconContent,
                        isVisibleForAnimations: true,
                        action: nil
                    )),
                    environment: {},
                    containerSize: CGSize(width: 24.0, height: 24.0)
                )
            }
            
            let verticalOrigin = floor((size.height - textSize.height) / 2.0)
            // The legacy row leads with the title and trails with the avatar; the glass row is the
            // mirror image, avatar first.
            let textOrigin = CGPoint(x: isLegacyMenu ? sideInset : (iconSideInset + 40.0), y: verticalOrigin)
            let titleLayout = AccountPeerContextItemTitleLayout(
                textOrigin: textOrigin,
                availableWidth: size.width - sideInset - rightTextInset,
                textSize: textSize,
                isRTL: textIsRTL,
                badgeSize: emojiStatusSize
            )
            transition.updateFrameAdditive(node: self.textClippingNode, frame: titleLayout.clipFrame)
            transition.updateFrameAdditive(node: self.textNode, frame: titleLayout.textFrame)
            
            if let fade = titleLayout.fade {
                let clipBounds = CGRect(origin: CGPoint(), size: titleLayout.clipFrame.size)
                self.textFadeMaskLayer.startPoint = CGPoint(x: fade.startX / clipBounds.width, y: 0.5)
                self.textFadeMaskLayer.endPoint = CGPoint(x: fade.endX / clipBounds.width, y: 0.5)
                if self.textClippingNode.layer.mask !== self.textFadeMaskLayer {
                    self.textFadeMaskLayer.frame = clipBounds
                    self.textClippingNode.layer.mask = self.textFadeMaskLayer
                } else {
                    transition.updateFrame(layer: self.textFadeMaskLayer, frame: clipBounds)
                }
            } else if self.textClippingNode.layer.mask != nil {
                self.textClippingNode.layer.mask = nil
            }
            
            if let badgeFrame = titleLayout.badgeFrame {
                if let view = self.emojiStatusView.view {
                    if view.superview == nil {
                        self.view.addSubview(view)
                    }
                    transition.updateFrame(view: view, frame: badgeFrame)
                }
            }
            
            if let countNode = self.countNode, let countSize {
                transition.updateFrame(node: countNode, frame: AccountPeerContextItemTitleLayout.countFrame(
                    countSize: countSize,
                    contentMaxX: textOrigin.x + size.width - sideInset - contentTrailingInset,
                    textOriginY: verticalOrigin,
                    textHeight: textSize.height
                ))
            }
            
            let avatarOriginX: CGFloat
            if isLegacyMenu {
                avatarOriginX = size.width - standardIconWidth - iconSideInset + floor((standardIconWidth - iconSize.width) / 2.0)
            } else {
                avatarOriginX = iconSideInset + floor((standardIconWidth - iconSize.width) / 2.0)
            }
            transition.updateFrame(node: self.avatarNode, frame: CGRect(origin: CGPoint(x: avatarOriginX, y: floor((size.height - iconSize.height) / 2.0)), size: iconSize))

            if let highlightedBackgroundNode = self.highlightedBackgroundNode {
                transition.updateFrame(node: highlightedBackgroundNode, frame: CGRect(origin: CGPoint(), size: size))
            }
            transition.updateFrame(node: self.buttonNode, frame: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: size.width, height: size.height)))
        })
    }

    func updateTheme(presentationData: PresentationData) {
        self.highlightedBackgroundNode?.backgroundColor = presentationData.theme.contextMenu.itemHighlightedBackgroundColor
        if let attributedText = self.textNode.attributedText {
            let updatedAttributedText = NSMutableAttributedString(attributedString: attributedText)
            updatedAttributedText.addAttribute(.foregroundColor, value: presentationData.theme.contextMenu.primaryColor.cgColor, range: NSRange(location: 0, length: updatedAttributedText.length))
            self.textNode.attributedText = updatedAttributedText
        }
        self.countNode?.image = generateCountImage(count: self.item.unreadCount, presentationData: presentationData)
    }
    
    @objc private func buttonPressed() {
        self.performAction()
    }
    
    func canBeHighlighted() -> Bool {
        return true
    }
    
    func setIsHighlighted(_ value: Bool) {
        self.highlightedBackgroundNode?.alpha = value ? 1.0 : 0.0
    }
    
    func updateIsHighlighted(isHighlighted: Bool) {
        self.setIsHighlighted(isHighlighted)
    }
    
    func performAction() {
        guard let controller = self.getController() else {
            return
        }
        self.item.action(controller, { [weak self] result in
            self?.actionSelected(result)
        })
    }
}
