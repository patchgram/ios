import Foundation
import UIKit
import AsyncDisplayKit
import Display
import AppBundle
import ContextUI
import ComponentFlow
import RasterizedCompositionComponent
import BadgeComponent

// Patchgram Old Design: 12.0 keeps the video player's speed/quality control as a gear in the
// navigation bar, with the current speed and quality shown as two small badges on it. The Liquid
// Glass design moved that control into the footer's glass button panel and deleted this class; Old
// Design restores it verbatim, so the button is only ever built when that design is active.
final class SettingsHeaderButton: HighlightableButtonNode {
    let referenceNode: ContextReferenceContentNode
    let containerNode: ContextControllerSourceNode
    
    private let iconLayer: RasterizedCompositionMonochromeLayer
    
    private let gearsLayer: RasterizedCompositionImageLayer
    private let dotLayer: RasterizedCompositionImageLayer
    
    private var speedBadge: ComponentView<Empty>?
    private var qualityBadge: ComponentView<Empty>?
    
    private var speedBadgeText: String?
    private var qualityBadgeText: String?
    
    private let badgeFont: UIFont
    
    private var isMenuOpen: Bool = false

    var contextAction: ((ASDisplayNode, ContextGesture?) -> Void)?

    private let wide: Bool

    init(wide: Bool = false) {
        self.wide = wide

        self.referenceNode = ContextReferenceContentNode()
        self.containerNode = ContextControllerSourceNode()
        self.containerNode.animateScale = false
        
        self.iconLayer = RasterizedCompositionMonochromeLayer()
        //self.iconLayer.backgroundColor = UIColor.green.cgColor
        
        self.gearsLayer = RasterizedCompositionImageLayer()
        self.gearsLayer.image = generateTintedImage(image: UIImage(bundleImageName: "Media Gallery/NavigationSettingsNoDot"), color: .white)
        
        self.dotLayer = RasterizedCompositionImageLayer()
        self.dotLayer.image = generateFilledCircleImage(diameter: 4.0, color: .white)
        
        self.iconLayer.contentsLayer.addSublayer(self.gearsLayer)
        self.iconLayer.contentsLayer.addSublayer(self.dotLayer)
        
        self.badgeFont = Font.with(size: 8.0, design: .round, weight: .bold)

        super.init()

        self.containerNode.addSubnode(self.referenceNode)
        self.referenceNode.layer.addSublayer(self.iconLayer)
        self.addSubnode(self.containerNode)

        self.containerNode.shouldBegin = { [weak self] location in
            guard let strongSelf = self, let _ = strongSelf.contextAction else {
                return false
            }
            return true
        }
        self.containerNode.activated = { [weak self] gesture, _ in
            guard let strongSelf = self else {
                return
            }
            strongSelf.contextAction?(strongSelf.containerNode, gesture)
        }

        self.containerNode.frame = CGRect(origin: CGPoint(), size: CGSize(width: 26.0, height: 44.0))
        self.referenceNode.frame = self.containerNode.bounds

        self.hitTestSlop = UIEdgeInsets(top: 0.0, left: -4.0, bottom: 0.0, right: -4.0)
        
        if let image = self.gearsLayer.image {
            let iconInnerInsets = UIEdgeInsets(top: 4.0, left: 8.0, bottom: 4.0, right: 6.0)
            let iconSize = CGSize(width: image.size.width + iconInnerInsets.left + iconInnerInsets.right, height: image.size.height + iconInnerInsets.top + iconInnerInsets.bottom)
            let iconFrame = CGRect(origin: CGPoint(x: floor((self.containerNode.bounds.width - iconSize.width) / 2.0), y: floor((self.containerNode.bounds.height - iconSize.height) / 2.0)), size: iconSize)
            self.iconLayer.position = iconFrame.center
            self.iconLayer.bounds = CGRect(origin: CGPoint(), size: iconFrame.size)
            
            self.iconLayer.contentsLayer.position = CGRect(origin: CGPoint(), size: iconFrame.size).center
            self.iconLayer.contentsLayer.bounds = CGRect(origin: CGPoint(), size: iconFrame.size)
            
            self.iconLayer.maskedLayer.position = CGRect(origin: CGPoint(), size: iconFrame.size).center
            self.iconLayer.maskedLayer.bounds = CGRect(origin: CGPoint(), size: iconFrame.size)
            self.iconLayer.maskedLayer.backgroundColor = UIColor.white.cgColor
            
            let gearsFrame = CGRect(origin: CGPoint(x: floor((iconSize.width - image.size.width) * 0.5), y: floor((iconSize.height - image.size.height) * 0.5)), size: image.size)
            self.gearsLayer.position = gearsFrame.center
            self.gearsLayer.bounds = CGRect(origin: CGPoint(), size: gearsFrame.size)
            
            if let dotImage = self.dotLayer.image {
                let dotFrame = CGRect(origin: CGPoint(x: gearsFrame.minX + floorToScreenPixels((gearsFrame.width - dotImage.size.width) * 0.5), y: gearsFrame.minY + floorToScreenPixels((gearsFrame.height - dotImage.size.height) * 0.5)), size: dotImage.size)
                self.dotLayer.position = dotFrame.center
                self.dotLayer.bounds = CGRect(origin: CGPoint(), size: dotFrame.size)
            }
        }
    }

    override func didLoad() {
        super.didLoad()
        self.view.isOpaque = false
    }

    override func calculateSizeThatFits(_ constrainedSize: CGSize) -> CGSize {
        return CGSize(width: wide ? 32.0 : 22.0, height: 44.0)
    }

    func onLayout() {
    }
    
    func setIsMenuOpen(isMenuOpen: Bool) {
        if self.isMenuOpen == isMenuOpen {
            return
        }
        self.isMenuOpen = isMenuOpen
        
        let rotationTransition: ContainedViewLayoutTransition = .animated(duration: 0.35, curve: .spring)
        rotationTransition.updateTransform(layer: self.gearsLayer, transform: CGAffineTransformMakeRotation(isMenuOpen ? (CGFloat.pi * 2.0 / 6.0) : 0.0))
        self.gearsLayer.animateScale(from: 1.0, to: 1.07, duration: 0.1, removeOnCompletion: false, completion: { [weak self] finished in
            guard let self, finished else {
                return
            }
            self.gearsLayer.animateScale(from: 1.07, to: 1.0, duration: 0.1, removeOnCompletion: true)
        })
        
        self.dotLayer.animateScale(from: 1.0, to: 0.8, duration: 0.1, removeOnCompletion: false, completion: { [weak self] finished in
            guard let self, finished else {
                return
            }
            self.dotLayer.animateScale(from: 0.8, to: 1.0, duration: 0.1, removeOnCompletion: true)
        })
    }
    
    func setBadges(speed: String?, quality: String?, transition: ComponentTransition) {
        if self.speedBadgeText == speed && self.qualityBadgeText == quality {
            return
        }
        self.speedBadgeText = speed
        self.qualityBadgeText = quality
        
        if let badgeText = speed {
            var badgeTransition = transition
            let speedBadge: ComponentView<Empty>
            if let current = self.speedBadge {
                speedBadge = current
            } else {
                speedBadge = ComponentView()
                self.speedBadge = speedBadge
                badgeTransition = badgeTransition.withAnimation(.none)
            }
            let badgeSize = speedBadge.update(
                transition: badgeTransition,
                component: AnyComponent(BadgeComponent(
                    text: badgeText,
                    font: self.badgeFont,
                    cornerRadius: .custom(3.0),
                    insets: UIEdgeInsets(top: 1.33, left: 1.66, bottom: 1.33, right: 1.66),
                    outerInsets: UIEdgeInsets(top: 1.0, left: 1.0, bottom: 1.0, right: 1.0)
                )),
                environment: {},
                containerSize: CGSize(width: 100.0, height: 100.0)
            )
            if let speedBadgeView = speedBadge.view {
                if speedBadgeView.layer.superlayer == nil {
                    self.iconLayer.contentsLayer.addSublayer(speedBadgeView.layer)
                    
                    transition.animateAlpha(layer: speedBadgeView.layer, from: 0.0, to: 1.0)
                    transition.animateScale(layer: speedBadgeView.layer, from: 0.001, to: 1.0)
                }
                badgeTransition.setFrame(layer: speedBadgeView.layer, frame: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: badgeSize))
            }
        } else if let speedBadge = self.speedBadge {
            self.speedBadge = nil
            if let speedBadgeView = speedBadge.view {
                let speedBadgeLayer = speedBadgeView.layer
                transition.setAlpha(layer: speedBadgeLayer, alpha: 0.0, completion: { [weak speedBadgeLayer] _ in
                    speedBadgeLayer?.removeFromSuperlayer()
                })
                transition.setScale(layer: speedBadgeLayer, scale: 0.001)
            }
        }
        
        if let badgeText = quality {
            var badgeTransition = transition
            let qualityBadge: ComponentView<Empty>
            if let current = self.qualityBadge {
                qualityBadge = current
            } else {
                qualityBadge = ComponentView()
                self.qualityBadge = qualityBadge
                badgeTransition = badgeTransition.withAnimation(.none)
            }
            let badgeSize = qualityBadge.update(
                transition: badgeTransition,
                component: AnyComponent(BadgeComponent(
                    text: badgeText,
                    font: self.badgeFont,
                    cornerRadius: .custom(3.0),
                    insets: UIEdgeInsets(top: 1.33, left: 1.66, bottom: 1.33, right: 1.66),
                    outerInsets: UIEdgeInsets(top: 1.0, left: 1.0, bottom: 1.0, right: 1.0)
                )),
                environment: {},
                containerSize: CGSize(width: 100.0, height: 100.0)
            )
            if let qualityBadgeView = qualityBadge.view {
                if qualityBadgeView.layer.superlayer == nil {
                    self.iconLayer.contentsLayer.addSublayer(qualityBadgeView.layer)
                    
                    transition.animateAlpha(layer: qualityBadgeView.layer, from: 0.0, to: 1.0)
                    transition.animateScale(layer: qualityBadgeView.layer, from: 0.001, to: 1.0)
                }
                badgeTransition.setFrame(layer: qualityBadgeView.layer, frame: CGRect(origin: CGPoint(x: self.iconLayer.bounds.width - badgeSize.width, y: self.iconLayer.bounds.height - badgeSize.height), size: badgeSize))
            }
        } else if let qualityBadge = self.qualityBadge {
            self.qualityBadge = nil
            if let qualityBadgeView = qualityBadge.view {
                let qualityBadgeLayer = qualityBadgeView.layer
                transition.setAlpha(layer: qualityBadgeLayer, alpha: 0.0, completion: { [weak qualityBadgeLayer] _ in
                    qualityBadgeLayer?.removeFromSuperlayer()
                })
                transition.setScale(layer: qualityBadgeLayer, scale: 0.001)
            }
        }
    }
}
