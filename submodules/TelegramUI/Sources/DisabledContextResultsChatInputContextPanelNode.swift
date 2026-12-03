import Foundation
import UIKit
import TelegramCore
import AsyncDisplayKit
import Display
import TelegramPresentationData
import TelegramStringFormatting
import TelegramUIPreferences
import AccountContext
import ChatPresentationInterfaceState
import ChatControllerInteraction
import ChatInputContextPanelNode
import ComponentFlow
import GlassBackgroundComponent
import PatchgramDesignCore

final class DisabledContextResultsChatInputContextPanelNode: ChatInputContextPanelNode {
    private let backgroundView: GlassBackgroundView?
    private let containerNode: ASDisplayNode
    private let separatorNode: ASDisplayNode
    private let textNode: ImmediateTextNode
    
    private var validLayout: (CGSize, CGFloat, CGFloat, CGFloat)?
    
    override init(context: AccountContext, theme: PresentationTheme, strings: PresentationStrings, fontSize: PresentationFontSize, chatPresentationContext: ChatPresentationContext) {
        self.backgroundView = PatchgramDesign.isLegacyDesignEnabled ? nil : GlassBackgroundView()
        self.containerNode = ASDisplayNode()
        self.separatorNode = ASDisplayNode()
        self.textNode = ImmediateTextNode()
        self.textNode.maximumNumberOfLines = 0
        self.textNode.textAlignment = .center
        
        super.init(context: context, theme: theme, strings: strings, fontSize: fontSize, chatPresentationContext: chatPresentationContext)
        
        self.isOpaque = false
        self.clipsToBounds = true
        
        if let backgroundView = self.backgroundView {
            backgroundView.isUserInteractionEnabled = false
            self.containerNode.view.addSubview(backgroundView)
        }
        self.containerNode.addSubnode(self.textNode)
        self.containerNode.addSubnode(self.separatorNode)
        self.addSubnode(self.containerNode)
    }
    
    override func updateLayout(size: CGSize, leftInset: CGFloat, rightInset: CGFloat, bottomInset: CGFloat, transition: ContainedViewLayoutTransition, interfaceState: ChatPresentationInterfaceState) {
        let firstLayout = self.validLayout == nil
        
        self.validLayout = (size, leftInset, rightInset, bottomInset)
        
        let isLegacyDesign = self.backgroundView == nil
        self.containerNode.backgroundColor = isLegacyDesign ? interfaceState.theme.list.plainBackgroundColor : .clear
        self.separatorNode.backgroundColor = interfaceState.theme.list.itemPlainSeparatorColor
        self.separatorNode.isHidden = !isLegacyDesign
        
        let canBypass = canBypassRestrictions(chatPresentationInterfaceState: interfaceState)
        let untilDate: Int32
        let personal: Bool
        if let channel = interfaceState.renderedPeer?.peer as? TelegramChannel, let restriction = channel.hasBannedPermission(.banSendInline, ignoreDefault: canBypass) {
            (untilDate, personal) = restriction
        } else if let group = interfaceState.renderedPeer?.peer as? TelegramGroup, group.hasBannedPermission(.banSendInline) {
            untilDate = 0
            personal = false
        } else {
            return
        }
        let banDescription: String
        if untilDate != 0 && untilDate != Int32.max {
            banDescription = interfaceState.strings.Conversation_RestrictedInlineTimed(stringForFullDate(timestamp: untilDate, strings: interfaceState.strings, dateTimeFormat: interfaceState.dateTimeFormat)).string
        } else if personal {
            banDescription = interfaceState.strings.Conversation_RestrictedInline
        } else {
            banDescription = interfaceState.strings.Conversation_DefaultRestrictedInline
        }
        
        self.textNode.attributedText = NSAttributedString(string: banDescription, font: Font.regular(13.0), textColor: interfaceState.theme.chat.inputPanel.secondaryTextColor)
        
        let verticalInset: CGFloat = isLegacyDesign ? 8.0 : 12.0
        let sideInset: CGFloat = isLegacyDesign ? 0.0 : 10.0
        let containerLeftInset: CGFloat = isLegacyDesign ? 0.0 : leftInset + sideInset
        let containerRightInset: CGFloat = isLegacyDesign ? 0.0 : rightInset + sideInset
        let containerWidth = max(0.0, size.width - containerLeftInset - containerRightInset)
        let textLeftInset: CGFloat = isLegacyDesign ? leftInset + 8.0 : 12.0
        let textRightInset: CGFloat = isLegacyDesign ? rightInset + 8.0 : 12.0
        let textSize = self.textNode.updateLayout(CGSize(width: max(0.0, containerWidth - textLeftInset - textRightInset), height: CGFloat.greatestFiniteMagnitude))

        self.textNode.frame = CGRect(origin: CGPoint(x: textLeftInset + floor((containerWidth - textLeftInset - textRightInset - textSize.width) / 2.0), y: verticalInset), size: textSize)

        let containerHeight = textSize.height + verticalInset * 2.0
        // The controller's glass layout spans the screen; bottomInset reserves the
        // keyboard and composer. Keep the banner above them, with a floating gap.
        let bottomSpacing: CGFloat = isLegacyDesign ? 0.0 : 8.0
        let containerFrame = CGRect(origin: CGPoint(x: containerLeftInset, y: size.height - bottomInset - bottomSpacing - containerHeight), size: CGSize(width: containerWidth, height: containerHeight))
        transition.updateFrame(node: self.containerNode, frame: containerFrame)
        transition.updateFrame(node: self.separatorNode, frame: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: containerWidth, height: UIScreenPixel)))
        if let backgroundView = self.backgroundView {
            transition.updateFrame(view: backgroundView, frame: CGRect(origin: .zero, size: containerFrame.size))
            backgroundView.update(size: containerFrame.size, cornerRadius: 20.0, isDark: interfaceState.theme.overallDarkAppearance, tintColor: .init(kind: .panel), transition: ComponentTransition(transition))
        }

        if firstLayout {
            self.animateIn()
        }
    }
    
    func animateIn() {
        let position = self.containerNode.layer.position
        self.containerNode.position = CGPoint(x: position.x, y: position.y + (self.containerNode.bounds.height))
        ContainedViewLayoutTransition.animated(duration: 0.3, curve: .spring).animateView {
            self.containerNode.position = position
        }
    }
    
    override func animateOut(completion: @escaping () -> Void) {
        let position = self.containerNode.layer.position
        self.containerNode.layer.animatePosition(from: position, to: CGPoint(x: position.x, y: position.y + (self.containerNode.bounds.height)), duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring, removeOnCompletion: false, completion: { _ in
            completion()
        })
    }
    
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let containerFrame = self.containerNode.frame
        return self.containerNode.hitTest(CGPoint(x: point.x - containerFrame.minX, y: point.y - containerFrame.minY), with: event)
    }
}
