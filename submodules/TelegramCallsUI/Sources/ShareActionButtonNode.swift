import Foundation
import UIKit
import AsyncDisplayKit
import Display
import ContextUI

public final class ShareActionButtonNode: HighlightTrackingButtonNode {
    private let referenceNode: ContextReferenceContentNode
    private let containerNode: ContextControllerSourceNode
    
    private let badgeLabel: TextNode
    private var badgeText: NSAttributedString?
    private let badgeBackground: ASImageNode
    private let capsuleTitleNode = ImmediateTextNode()
    var capsuleTitle: NSAttributedString? {
        didSet {
            self.capsuleTitleNode.attributedText = self.capsuleTitle
            if let capsuleTitle = self.capsuleTitle {
                // ASButtonNode keeps separate normal and highlighted labels. Clear both so a
                // long press cannot reveal its centered title underneath our title and count.
                self.setAttributedTitle(NSAttributedString(string: ""), for: .normal)
                self.setAttributedTitle(NSAttributedString(string: ""), for: .disabled)
                self.accessibilityLabel = capsuleTitle.string
            }
            self.setNeedsLayout()
        }
    }
    
    public var badgeBackgroundColor: UIColor {
        didSet {
            self.badgeBackground.image = generateStretchableFilledCircleImage(diameter: 22.0, color: self.badgeBackgroundColor)
        }
    }
    
    public var badgeTextColor: UIColor {
        didSet {
            self.setNeedsLayout()
        }
    }
    
    public var badge: String? {
        didSet {
            if self.badge != oldValue {
                if let badge = self.badge {
                    self.badgeText = NSAttributedString(string: badge, font: Font.regular(14.0), textColor: self.badgeTextColor, paragraphAlignment: .center)
                    self.badgeLabel.isHidden = false
                    self.badgeBackground.isHidden = false
                } else {
                    self.badgeText = nil
                    self.badgeLabel.isHidden = true
                    self.badgeBackground.isHidden = true
                }
                
                self.setNeedsLayout()
            }
        }
    }
    
    var shouldBegin: (() -> Bool)?
    var contextAction: ((ASDisplayNode, ContextGesture?) -> Void)?
    
    public init(badgeBackgroundColor: UIColor, badgeTextColor: UIColor) {
        self.referenceNode = ContextReferenceContentNode()
        self.containerNode = ContextControllerSourceNode()
        self.containerNode.animateScale = false
        
        self.badgeBackgroundColor = badgeBackgroundColor
        self.badgeTextColor = badgeTextColor
        
        self.badgeLabel = TextNode()
        self.badgeLabel.isHidden = true
        self.badgeLabel.isUserInteractionEnabled = false
        self.badgeLabel.displaysAsynchronously = false
        
        self.badgeBackground = ASImageNode()
        self.badgeBackground.isHidden = true
        self.badgeBackground.isLayerBacked = true
        self.badgeBackground.displaysAsynchronously = false
        self.badgeBackground.displayWithoutProcessing = true
        
        self.badgeBackground.image = generateStretchableFilledCircleImage(diameter: 22.0, color: badgeBackgroundColor)
        
        super.init()
        
        self.containerNode.addSubnode(self.referenceNode)
        self.addSubnode(self.containerNode)
        
        self.addSubnode(self.badgeBackground)
        self.addSubnode(self.badgeLabel)
        self.capsuleTitleNode.isUserInteractionEnabled = false
        self.addSubnode(self.capsuleTitleNode)
        
        self.containerNode.shouldBegin = { [weak self] location in
            guard let strongSelf = self, let _ = strongSelf.contextAction else {
                return false
            }
            if let shouldBegin = strongSelf.shouldBegin {
                return shouldBegin()
            }
            return true
        }
        self.containerNode.activated = { [weak self] gesture, _ in
            guard let strongSelf = self else {
                return
            }
            strongSelf.contextAction?(strongSelf.referenceNode, gesture)
        }
    }
    
    override public func layout() {
        super.layout()
        self.containerNode.frame = self.bounds
        self.referenceNode.frame = self.bounds

        if self.capsuleTitle != nil {
            let titleSize = self.capsuleTitleNode.updateLayout(self.bounds.size)
            let (badgeLayout, badgeApply) = TextNode.asyncLayout(self.badgeLabel)(TextNodeLayoutArguments(attributedString: self.badgeText, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: 100.0, height: 100.0), alignment: .left, lineSpacing: 0.0, cutout: nil, insets: UIEdgeInsets()))
            let _ = badgeApply()
            let badgeWidth = self.badge == nil ? 0.0 : max(22.0, badgeLayout.size.width + 11.0)
            let leadingWidth = badgeWidth == 0.0 ? 0.0 : badgeWidth + 6.0
            let originX = floorToScreenPixels((self.bounds.width - titleSize.width - leadingWidth) / 2.0)
            self.capsuleTitleNode.frame = CGRect(x: originX + leadingWidth, y: floorToScreenPixels((self.bounds.height - titleSize.height) / 2.0), width: titleSize.width, height: titleSize.height)
            let badgeFrame = CGRect(x: originX, y: floorToScreenPixels((self.bounds.height - 22.0) / 2.0), width: badgeWidth, height: 22.0)
            self.badgeBackground.frame = badgeFrame
            self.badgeLabel.frame = CGRect(x: floorToScreenPixels(badgeFrame.midX - badgeLayout.size.width / 2.0), y: badgeFrame.minY + 3.0, width: badgeLayout.size.width, height: badgeLayout.size.height)
            return
        }
        
        if !self.badgeLabel.isHidden {
            let (badgeLayout, badgeApply) = TextNode.asyncLayout(self.badgeLabel)(TextNodeLayoutArguments(attributedString: self.badgeText, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: 100.0, height: 100.0), alignment: .left, lineSpacing: 0.0, cutout: nil, insets: UIEdgeInsets()))
            let _ = badgeApply()
            
            let backgroundSize = CGSize(width: max(22.0, badgeLayout.size.width + 10.0 + 1.0), height: 22.0)
            let backgroundFrame = CGRect(origin: CGPoint(x: self.titleNode.frame.maxX + 6.0, y: self.bounds.size.height - 39.0), size: backgroundSize)
            
            self.badgeBackground.frame = backgroundFrame
            self.badgeLabel.frame = CGRect(origin: CGPoint(x: floorToScreenPixels(backgroundFrame.midX - badgeLayout.size.width / 2.0), y: backgroundFrame.minY + 3.0), size: badgeLayout.size)
        }
        
        self.containerNode.frame = self.bounds
        self.referenceNode.frame = self.bounds
    }
}
