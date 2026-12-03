import Foundation
import UIKit
import AsyncDisplayKit

final class AlertControllerNode: ASDisplayNode {
    var existingAlertControllerNode: AlertControllerNode?
    
    private let dimContainerView: UIView
    private let centerDimView: UIImageView
    private let topDimView: UIView
    private let bottomDimView: UIView
    private let leftDimView: UIView
    private let rightDimView: UIView
    
    private let containerNode: ASDisplayNode
//    private let effectNode: ASDisplayNode
    private let effectView: UIVisualEffectView
    // The app's own glass when it has supplied one; the effect view above is the fallback.
    private let glassBackgroundView: AlertGlassBackgroundView?
    private let backgroundNode: ASDisplayNode
    private let contentNode: AlertContentNode
    private let allowInputInset: Bool
    // Named apart from ASDisplayNode's own `style`, which is its layout element style.
    private let alertStyle: AlertControllerStyle

    private var containerCornerRadius: CGFloat {
        return self.alertStyle.usesGlass ? 26.0 : 14.0
    }

    private var isDarkTheme: Bool = false
    
    private var containerLayout: ContainerViewLayout?
    
    var dismiss: (() -> Void)?
    
    init(contentNode: AlertContentNode, theme: AlertControllerTheme, allowInputInset: Bool, style: AlertControllerStyle) {
        self.allowInputInset = allowInputInset
        self.alertStyle = style
        self.isDarkTheme = theme.backgroundType == .dark
        
        let dimColor = UIColor(white: 0.0, alpha: 0.5)
        
        self.dimContainerView = UIView()
        
        self.centerDimView = UIImageView()
        self.centerDimView.backgroundColor = dimColor
        // The dimming around the alert's rounded corners: decoration.
        self.centerDimView.accessibilityElementsHidden = true
        
        self.topDimView = UIView()
        self.topDimView.backgroundColor = dimColor
        
        self.bottomDimView = UIView()
        self.bottomDimView.backgroundColor = dimColor
        
        self.leftDimView = UIView()
        self.leftDimView.backgroundColor = dimColor
        
        self.rightDimView = UIView()
        self.rightDimView.backgroundColor = dimColor
        
        self.containerNode = ASDisplayNode()
        // Patchgram: the glass alert is the same material and the same branches the context menus use
        // (ContextControllerActionsStackNode), with a radius to match it.
        self.containerNode.layer.cornerRadius = style.usesGlass ? 26.0 : 14.0

        self.containerNode.layer.masksToBounds = true
        
        self.backgroundNode = ASDisplayNode()
        // An opaque fill behind glass would defeat it; the material is the background.
        self.backgroundNode.backgroundColor = style.usesGlass ? .clear : theme.backgroundColor
        
//        self.effectNode = ASDisplayNode(viewBlock: {
//            return UIVisualEffectView(effect: UIBlurEffect(style: theme.backgroundType == .light ? .light : .dark))
//        })
        
        if style.usesGlass, let provider = alertGlassBackgroundProvider {
            self.glassBackgroundView = provider()
            self.effectView = UIVisualEffectView(effect: nil)
        } else {
            self.glassBackgroundView = nil
            if style.usesGlass, #available(iOS 26.0, *) {
                self.effectView = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
            } else {
                self.effectView = UIVisualEffectView(effect: UIBlurEffect(style: theme.backgroundType == .light ? .light : .dark))
            }
        }
        
        self.contentNode = contentNode
        
        super.init()
        
        self.view.addSubview(self.dimContainerView)
        self.dimContainerView.addSubview(self.centerDimView)
        self.dimContainerView.addSubview(self.topDimView)
        self.dimContainerView.addSubview(self.bottomDimView)
        self.dimContainerView.addSubview(self.leftDimView)
        self.dimContainerView.addSubview(self.rightDimView)
        
        if let glassBackgroundView = self.glassBackgroundView {
            self.containerNode.view.addSubview(glassBackgroundView)
        } else {
            self.containerNode.view.addSubview(self.effectView)
        }
//        self.containerNode.addSubnode(self.effectNode)
        self.containerNode.addSubnode(self.backgroundNode)
        self.containerNode.addSubnode(self.contentNode)
        self.addSubnode(self.containerNode)
        
        self.contentNode.requestLayout = { [weak self] transition in
            if let strongSelf = self, let containerLayout = self?.containerLayout {
                strongSelf.containerLayoutUpdated(containerLayout, transition: transition)
            }
        }
    }
    
    override func didLoad() {
        super.didLoad()
        
        self.topDimView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.dimmingNodeTapGesture(_:))))
        self.bottomDimView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.dimmingNodeTapGesture(_:))))
        self.leftDimView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.dimmingNodeTapGesture(_:))))
        self.rightDimView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.dimmingNodeTapGesture(_:))))
    }
    
    func performHighlightedAction() {
        self.contentNode.performHighlightedAction()
    }
    
    func decreaseHighlightedIndex() {
        self.contentNode.decreaseHighlightedIndex()
    }
    
    func increaseHighlightedIndex() {
        self.contentNode.increaseHighlightedIndex()
    }
    
    func updateTheme(_ theme: AlertControllerTheme) {
        self.isDarkTheme = theme.backgroundType == .dark
        if self.glassBackgroundView != nil {
            self.backgroundNode.backgroundColor = .clear
            self.contentNode.updateTheme(theme)
            if let containerLayout = self.containerLayout {
                self.containerLayoutUpdated(containerLayout, transition: .immediate)
            }
            return
        }
        if self.alertStyle.usesGlass, #available(iOS 26.0, *) {
            self.effectView.effect = UIGlassEffect(style: .regular)
            self.backgroundNode.backgroundColor = .clear
        } else {
            self.effectView.effect = UIBlurEffect(style: theme.backgroundType == .light ? .light : .dark)
            self.backgroundNode.backgroundColor = theme.backgroundColor
        }
        self.contentNode.updateTheme(theme)
    }
    
    func animateIn() {
        if let previousNode = self.existingAlertControllerNode {
            let transition =  ContainedViewLayoutTransition.animated(duration: 0.3, curve: .spring)
            
            previousNode.position = previousNode.position.offsetBy(dx: -previousNode.frame.width, dy: 0.0)
            self.addSubnode(previousNode)
        
            let position = self.position
            self.position = position.offsetBy(dx: self.frame.width, dy: 0.0)
            transition.animateView {
                self.position = position
            } completion: { _ in
                previousNode.removeFromSupernode()
            }

            self.existingAlertControllerNode = nil
        } else {
            self.centerDimView.backgroundColor = nil
            // This sits exactly on the container and has to be at least as round as it is, or its
            // corners show past the alert's own — the dark shoulders a glass alert grew when the
            // container's radius went up and this one stayed at the old value.
            self.centerDimView.image = generateStretchableFilledCircleImage(radius: self.containerCornerRadius + 2.0, color: nil, backgroundColor: UIColor(white: 0.0, alpha: 0.5))
            self.centerDimView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
            
            self.topDimView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
            self.bottomDimView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
            self.leftDimView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
            self.rightDimView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
            self.containerNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.25)/*, completion: { [weak self] finished in
                if finished {
                    self?.centerDimView.backgroundColor = nil
                    self?.centerDimView.image = generateStretchableFilledCircleImage(radius: (self?.containerCornerRadius ?? 14.0) + 2.0, color: nil, backgroundColor: UIColor(white: 0.0, alpha: 0.5))
                }
            })*/
            self.containerNode.layer.animateSpring(from: 0.8 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.5, initialVelocity: 0.0, removeOnCompletion: true, additive: false, completion: nil)
            self.dimContainerView.layer.animateSpring(from: 0.8 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.5, initialVelocity: 0.0, removeOnCompletion: true, additive: false, completion: nil)
        }
    }
    
    func animateOut(completion: @escaping () -> Void) {
        self.containerNode.layer.removeAllAnimations()
        //self.centerDimView.backgroundColor = UIColor(white: 0.0, alpha: 0.5)
        //self.centerDimView.image = nil
        
        self.centerDimView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
        self.topDimView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
        self.bottomDimView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
        self.leftDimView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
        self.rightDimView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
        self.containerNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
        self.containerNode.layer.animateScale(from: 1.0, to: 0.8, duration: 0.4, removeOnCompletion: false, completion: { _ in
            completion()
        })
        self.dimContainerView.layer.animateScale(from: 1.0, to: 0.8, duration: 0.4, removeOnCompletion: false)
    }
    
    func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        self.containerLayout = layout
        
        var insetOptions: ContainerViewLayoutInsetOptions = [.statusBar]
        if self.allowInputInset {
            insetOptions.insert(.input)
        }
        var insets = layout.insets(options: insetOptions)
        // The content node clamps itself to 270 already; the legacy container is narrower than its
        // content and has always been the thing deciding the width.
        let maxWidth = min(self.alertStyle.usesGlass ? 270.0 : 240.0, layout.size.width - 70.0)
        insets.left = floor((layout.size.width - maxWidth) / 2.0)
        insets.right = floor((layout.size.width - maxWidth) / 2.0)
        let contentAvailableFrame = CGRect(origin: CGPoint(x: insets.left, y: insets.top), size: CGSize(width: layout.size.width - insets.right, height: layout.size.height - insets.top - insets.bottom))
        let contentSize = self.contentNode.updateLayout(size: contentAvailableFrame.size, transition: transition)
        let containerSize = CGSize(width: contentSize.width, height: contentSize.height)
        let containerY = contentAvailableFrame.minY + floor((contentAvailableFrame.size.height - containerSize.height) / 2.0)
        // Beside iPhone Duo's side strip (`centeredAlertSideInsets`): the screen's center in portrait unless the alert
        // reaches a corner block, the band's in landscape, as the sheets; with equal insets the full width's center.
        let sideInsets = centeredAlertSideInsets(alertWidth: containerSize.width, alertMinY: containerY, alertMaxY: containerY + containerSize.height, containerSize: layout.size, safeInsets: layout.safeInsets, reservedCorners: layout.reservedCorners)
        let containerFrame = CGRect(origin: CGPoint(x: sideInsets.left + floor((layout.size.width - sideInsets.left - sideInsets.right - containerSize.width) / 2.0), y: containerY), size: containerSize)
        
        let outerEdge: CGFloat = 100.0
        
        transition.updateFrame(view: self.dimContainerView, frame: CGRect(origin: .zero, size: layout.size))
        transition.updateFrame(view: self.centerDimView, frame: containerFrame)
        transition.updateFrame(view: self.topDimView, frame: CGRect(origin: CGPoint(x: -outerEdge, y: -outerEdge), size: CGSize(width: layout.size.width + outerEdge * 2.0, height: containerFrame.minY + outerEdge)))
        transition.updateFrame(view: self.bottomDimView, frame: CGRect(origin: CGPoint(x: -outerEdge, y: containerFrame.maxY), size: CGSize(width: layout.size.width + outerEdge * 2.0, height: layout.size.height - containerFrame.maxY + outerEdge)))
        transition.updateFrame(view: self.leftDimView, frame: CGRect(origin: CGPoint(x: -outerEdge, y: containerFrame.minY), size: CGSize(width: containerFrame.minX + outerEdge, height: containerFrame.height)))
        transition.updateFrame(view: self.rightDimView, frame: CGRect(origin: CGPoint(x: containerFrame.maxX, y: containerFrame.minY), size: CGSize(width: layout.size.width - containerFrame.maxX + outerEdge, height: containerFrame.height)))
        
        transition.updateFrame(node: self.containerNode, frame: containerFrame)
        if let glassBackgroundView = self.glassBackgroundView {
            transition.updateFrame(view: glassBackgroundView, frame: CGRect(origin: CGPoint(), size: containerFrame.size))
            // The container clips to the same radius, so the two agree on the shape.
            glassBackgroundView.updateAlertGlassBackground(size: containerFrame.size, cornerRadius: self.containerCornerRadius, isDark: self.isDarkTheme, transition: transition)
        } else {
            transition.animateView {
                self.effectView.frame = CGRect(origin: CGPoint(), size: containerFrame.size)
            }
        }
//        transition.updateFrame(view: self.effectView, frame: CGRect(origin: CGPoint(), size: containerFrame.size))
        transition.updateFrame(node: self.backgroundNode, frame: CGRect(origin: CGPoint(), size: containerFrame.size))
        transition.updateFrame(node: self.contentNode, frame: CGRect(origin: CGPoint(), size: containerFrame.size))
    }
    
    @objc func dimmingNodeTapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            self.dismiss?()
        }
    }
    
    /// VoiceOver escape: a tap outside the alert. An alert that does not dismiss on outside taps still consumes the
    /// escape (returns true without dismissing), so it does not reach the navigation controller and pop the screen under it.
    var dismissesOnEscape: (() -> Bool)?
    
    override func accessibilityPerformEscape() -> Bool {
        if let dismissesOnEscape = self.dismissesOnEscape, dismissesOnEscape() {
            self.dismiss?()
        }
        return true
    }
}
