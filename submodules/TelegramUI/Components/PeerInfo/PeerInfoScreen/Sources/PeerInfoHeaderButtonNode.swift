import Foundation
import UIKit
import AsyncDisplayKit
import ContextUI
import AnimationUI
import Display
import TelegramPresentationData
import ComponentFlow
import LottieComponent
import PatchgramDesignCore
import GlassBackgroundComponent
import PeerInfoData

func patchgramProfileButtonGlassTint(isDark: Bool) -> GlassBackgroundView.TintColor {
    // The Telegram glass (`GlassBackgroundView.useCustomGlassImpl`) is the legacy renderer even on
    // iOS 26: its backdrop ignores `isDark`, so the light-content case needs the opaque legacy fill
    // below. With the native tint white glyphs sat on a near-white circle over a light theme.
    if GlassBackgroundView.isNativeGlassAvailable {
        // Profile controls sit over the avatar itself. A panel material becomes a bright opaque
        // disk on light avatars, while the concept design uses a translucent control with a
        // visible backdrop.
        //
        // `isDark` means "use the dark material", so the light case has to tint towards white —
        // tinting black in both branches darkened the circle under glyphs the theme had already
        // coloured dark.
        let color = isDark ? UIColor(white: 0.0, alpha: 0.26) : UIColor(white: 1.0, alpha: 0.3)
        return GlassBackgroundView.TintColor(kind: .custom(style: .default, color: color))
    } else {
        // Legacy glass does not adapt its material to the content underneath. Give it an explicit
        // translucent surface so light profile backgrounds get light controls with dark glyphs,
        // while dark backgrounds get dark controls with light glyphs.
        let color = isDark ? UIColor(white: 0.0, alpha: 0.46) : UIColor(white: 1.0, alpha: 0.58)
        return GlassBackgroundView.TintColor(kind: .custom(style: .default, color: color))
    }
}

enum PeerInfoHeaderButtonIcon {
    case message
    case call
    case videoCall
    case voiceChat
    case mute
    case unmute
    case more
    case addMember
    case search
    case leave
    case stop
}

final class PeerInfoHeaderButtonNode: HighlightableButtonNode {
    // Diameter of the icon-only circle drawn in the Liquid Glass concept design.
    static let conceptDiameter: CGFloat = 64.0

    let key: PeerInfoHeaderButtonKey
    private let action: (PeerInfoHeaderButtonNode, ContextGesture?) -> Void
    let referenceNode: ContextReferenceContentNode
    let containerNode: ContextControllerSourceNode
    private let contentNode: ASDisplayNode
    private let iconNode: ASImageNode
    private let textNode: ImmediateTextNode
    private var animatedIcon: ComponentView<Empty>?
    
    private var theme: PresentationTheme?
    private var icon: PeerInfoHeaderButtonIcon?
    private var isActive: Bool?
    private var contextMenuActivated = false
    weak var contextMenuSourceContainer: UIView?
    private weak var contextMenuBackgroundNode: NavigationBackgroundNode?
    private var contextMenuBackgroundColor: UIColor = .clear
    
    let backgroundContainerView: UIView
    let backgroundView: UIView

    // Patchgram Liquid Glass concept: a real glass circle (same material as the nav-bar buttons and
    // the pane-tabs pill) rendered by the button itself; the stock path instead contributes a white
    // circle to the shared blurred sheet via `backgroundView`.
    //
    // Deliberately NOT wrapped in a `GlassBackgroundContainerView`: a container effect is a separate
    // grouped offscreen pass and only pays for itself when several glass shapes inside it merge.
    // One container per single circle multiplied the profile header's effect passes for no visual
    // gain, and each of the four/five buttons paid it independently.
    private var conceptGlassView: GlassBackgroundView?
    private var conceptGlassDiameter: CGFloat?
    private var glassPressGesture: GlassHighlightGestureRecognizer?
    private var glassPressHighlightView: UIView?
    
    init(key: PeerInfoHeaderButtonKey, action: @escaping (PeerInfoHeaderButtonNode, ContextGesture?) -> Void) {
        self.key = key
        self.action = action
        
        self.referenceNode = ContextReferenceContentNode()
        self.containerNode = ContextControllerSourceNode()
        self.containerNode.animateScale = false
        
        self.backgroundContainerView = UIView()
        self.backgroundView = UIView()
        self.backgroundView.backgroundColor = .white
        self.backgroundContainerView.addSubview(self.backgroundView)
        self.referenceNode.additionalContextMenuSourceViews = [self.backgroundView]
        
        /*self.backgroundNode = NavigationBackgroundNode(color: UIColor(white: 1.0, alpha: 0.2), enableBlur: true, enableSaturation: false)
        self.backgroundNode.isUserInteractionEnabled = false*/
        
        self.contentNode = ASDisplayNode()
        self.contentNode.isUserInteractionEnabled = false
        
        self.iconNode = ASImageNode()
        self.iconNode.displaysAsynchronously = false
        self.iconNode.displayWithoutProcessing = true
        self.iconNode.isUserInteractionEnabled = false
        
        self.textNode = ImmediateTextNode()
        self.textNode.displaysAsynchronously = false
        self.textNode.isUserInteractionEnabled = false
        
        super.init()
        
        self.accessibilityTraits = .button
        
        self.containerNode.addSubnode(self.referenceNode)
        //self.referenceNode.addSubnode(self.backgroundNode)
        self.referenceNode.addSubnode(self.contentNode)
        self.contentNode.addSubnode(self.iconNode)
        self.addSubnode(self.containerNode)
        self.contentNode.addSubnode(self.textNode)
        
        self.highligthedChanged = { [weak self] highlighted in
            if let strongSelf = self {
                if strongSelf.glassPressGesture?.isEnabled == true {
                    strongSelf.alpha = 1.0
                    strongSelf.layer.removeAnimation(forKey: "opacity")
                    return
                }
                if highlighted {
                    strongSelf.contextMenuActivated = false
                    strongSelf.layer.removeAnimation(forKey: "opacity")
                    strongSelf.alpha = 0.4
                } else {
                    strongSelf.alpha = 1.0
                    if !strongSelf.contextMenuActivated {
                        strongSelf.layer.animateAlpha(from: 0.4, to: 1.0, duration: 0.2)
                    }
                }
            }
        }
        
        self.referenceNode.makeContextMenuSourceContent = { [weak self] in
            guard let self, let container = self.contextMenuSourceContainer else { return nil }
            self.prepareForContextMenu()
            let background = NavigationBackgroundNode(color: self.contextMenuBackgroundColor, enableBlur: true, enableSaturation: false)
            background.isUserInteractionEnabled = false
            self.contextMenuBackgroundNode = background
            self.updateContextMenuBackground()
            return ContextMenuSourceContent(source: self.referenceNode.view, foreground: self.contentNode.view, background: background.view, container: container, onRestore: { [background] in
                // Retain the ASDisplayNode while its view is used by the transition.
                withExtendedLifetime(background) {}
            })
        }

        self.containerNode.activated = { [weak self] gesture, _ in
            if let strongSelf = self {
                strongSelf.prepareForContextMenu()
                strongSelf.action(strongSelf, gesture)
            }
        }
        
        self.addTarget(self, action: #selector(self.buttonPressed), forControlEvents: .touchUpInside)
    }
    
    private func prepareForContextMenu() {
        // Only a source that morphs into its menu needs full opacity when the menu opens.
        // Profile action buttons do not opt in to the morph for now, so they keep the
        // normal release fade.
        guard #available(iOS 26.0, *), self.key == .more || self.key == .mute, self.referenceNode.view.morphsIntoContextMenu else { return }
        self.contextMenuActivated = true
        self.alpha = 1.0
        self.layer.removeAnimation(forKey: "opacity")
    }

    private func updateContextMenuBackground() {
        guard let background = self.contextMenuBackgroundNode else { return }
        background.frame = self.backgroundView.frame
        background.update(size: self.backgroundView.bounds.size, cornerRadius: self.backgroundView.layer.cornerRadius, transition: .immediate)
        background.updateColor(color: self.contextMenuBackgroundColor, transition: .immediate)
        background.alpha = isReduceTransparencyEnabled() ? 0.1 : 1.0
    }

    @objc private func buttonPressed() {
        self.prepareForContextMenu()
        switch self.icon {
        case .voiceChat, .more, .leave:
            if let animatedIconView = self.animatedIcon?.view as? LottieComponent.View {
                animatedIconView.playOnce()
            }
        default:
            break
        }
        self.action(self, nil)
    }
    
    func update(size: CGSize, text: String, icon: PeerInfoHeaderButtonIcon, isActive: Bool, presentationData: PresentationData, backgroundColor: UIColor, foregroundColor: UIColor, fraction: CGFloat, usesProfileDesign: Bool, glassIsDark explicitGlassIsDark: Bool? = nil, transition: ContainedViewLayoutTransition) {
        self.contextMenuBackgroundColor = backgroundColor
        let previousIcon = self.icon
        let themeUpdated = self.theme != presentationData.theme
        let iconUpdated = self.icon != icon
        let isActiveUpdated = self.isActive != isActive
        self.isActive = isActive
        
        let iconSize = CGSize(width: 40.0, height: 40.0)
        
        if themeUpdated || iconUpdated {
            self.theme = presentationData.theme
            self.icon = icon
            
            var isGestureEnabled = false
            if [.mute, .voiceChat].contains(icon) {
                isGestureEnabled = true
            }
            self.containerNode.isGestureEnabled = isGestureEnabled
            
            let iconColor = UIColor.white
            self.iconNode.image = generateImage(iconSize, contextGenerator: { size, context in
                context.clear(CGRect(origin: CGPoint(), size: size))
                context.setBlendMode(.normal)
                context.setFillColor(iconColor.cgColor)
                let imageName: String?
                switch icon {
                case .message:
                    imageName = "Peer Info/ButtonMessage"
                case .call:
                    imageName = "Peer Info/ButtonCall"
                case .videoCall:
                    imageName = "Peer Info/ButtonVideo"
                case .voiceChat:
                    imageName = nil
                case .mute:
                    imageName = nil
                case .unmute:
                    imageName = nil
                case .more:
                    imageName = nil
                case .addMember:
                    imageName = "Peer Info/ButtonAddMember"
                case .search:
                    imageName = "Peer Info/ButtonSearch"
                case .leave:
                    imageName = nil
                case .stop:
                    imageName = "Peer Info/ButtonStop"
                }
                if let imageName = imageName, let image = generateTintedImage(image: UIImage(bundleImageName: imageName), color: .white) {
                    let imageRect = CGRect(origin: CGPoint(x: floor((size.width - image.size.width) / 2.0), y: floor((size.height - image.size.height) / 2.0)), size: image.size)
                    context.clip(to: imageRect, mask: image.cgImage!)
                    context.fill(imageRect)
                }
            })
        }
        
        let animationName: String?
        var playOnce = false
        var seekToEnd = false
        switch icon {
        case .voiceChat:
            animationName = "anim_profilevc"
        case .mute:
            animationName = "anim_profileunmute"
            if previousIcon == .unmute {
                playOnce = true
            } else {
                seekToEnd = true
            }
        case .unmute:
            animationName = "anim_profilemute"
            if previousIcon == .mute {
                playOnce = true
            } else {
                seekToEnd = true
            }
        case .more:
            animationName = "anim_profilemore"
        case .leave:
            animationName = "anim_profileleave"
        default:
            animationName = nil
        }
        
        if let animationName = animationName {
            let animatedIcon: ComponentView<Empty>
            if let current = self.animatedIcon {
                animatedIcon = current
            } else {
                animatedIcon = ComponentView()
                self.animatedIcon = animatedIcon
            }
            let _ = animatedIcon.update(
                transition: .immediate,
                component: AnyComponent(LottieComponent(
                    content: LottieComponent.AppBundleContent(name: animationName),
                    color: foregroundColor,
                    startingPosition: seekToEnd ? .end : .begin
                )),
                environment: {},
                containerSize: iconSize
            )
        } else if let animatedIcon = self.animatedIcon {
            self.animatedIcon = nil
            animatedIcon.view?.removeFromSuperview()
        }
        
        if let animatedIconView = self.animatedIcon?.view as? LottieComponent.View {
            if animatedIconView.superview == nil {
                self.contentNode.view.addSubview(animatedIconView)
            }
            if playOnce {
                animatedIconView.playOnce()
            }
        }
        
        transition.updateTintColor(layer: self.iconNode.layer, color: foregroundColor)
        transition.updateTintColor(layer: self.titleNode.layer, color: foregroundColor)
        transition.updateTintColor(layer: self.textNode.layer, color: foregroundColor)
        
        if isActiveUpdated {
            let alphaTransition = ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeInOut)
            alphaTransition.updateAlpha(node: self.iconNode, alpha: isActive ? 1.0 : 0.3)
            if let animatedIconView = self.animatedIcon?.view {
                alphaTransition.updateAlpha(layer: animatedIconView.layer, alpha: isActive ? 1.0 : 0.3)
            }
            alphaTransition.updateAlpha(node: self.textNode, alpha: isActive ? 1.0 : 0.3)
        }
        
        // Patchgram Liquid Glass concept: the labelled pill becomes an icon-only circle, centred in the
        // slot the regular layout already reserved for it (so the header height stays untouched). The
        // header decides whether this screen wears the concept at all.
        let isConcept = usesProfileDesign

        self.textNode.attributedText = NSAttributedString(string: text.lowercased(), font: Font.regular(11.0), textColor: .white)
        self.accessibilityLabel = text
        let titleSize = self.textNode.updateLayout(CGSize(width: 120.0, height: .greatestFiniteMagnitude))
        self.textNode.isHidden = isConcept
        // The stock look draws the button shape by masking a shared blurred sheet; the concept circle
        // is a self-contained glass element instead, so its mask contribution must stay out.
        self.backgroundView.isHidden = isConcept

        transition.updateFrame(node: self.containerNode, frame: CGRect(origin: CGPoint(), size: size))
        transition.updateFrame(node: self.contentNode, frame: CGRect(origin: CGPoint(x: 0.0, y: isConcept ? 0.0 : size.height * 0.5 * (1.0 - fraction)), size: size))
        transition.updateAlpha(node: self.contentNode, alpha: fraction)

        let backgroundFrame: CGRect
        let backgroundCornerRadius: CGFloat
        let conceptDiameter = min(PeerInfoHeaderButtonNode.conceptDiameter, min(size.width, size.height))
        if isConcept {
            // Shrink the circle towards its own centre as the header collapses, so it stays a circle
            // for the whole transition instead of deforming into a pill.
            // Never collapse to zero — the glass renderer needs a non-degenerate size.
            let scaledDiameter = max(1.0, conceptDiameter * fraction)
            backgroundFrame = CGRect(
                origin: CGPoint(x: floor((size.width - scaledDiameter) / 2.0), y: floor((size.height - scaledDiameter) / 2.0)),
                size: CGSize(width: scaledDiameter, height: scaledDiameter)
            )
            backgroundCornerRadius = scaledDiameter * 0.5
        } else {
            let backgroundY: CGFloat = size.height * (1.0 - fraction)
            backgroundFrame = CGRect(origin: CGPoint(x: 0.0, y: backgroundY), size: CGSize(width: size.width, height: max(0.0, size.height - backgroundY)))
            backgroundCornerRadius = min(PatchgramDesign.isLegacyDesignEnabled ? 11.0 : 16.0, backgroundFrame.height * 0.5)
        }
        //transition.updateFrame(node: self.backgroundNode, frame: backgroundFrame)
        transition.updateFrame(view: self.backgroundView, frame: backgroundFrame)

        if isConcept {
            if self.glassPressGesture == nil {
                // Track on the button so the glass, glyph, and Lottie content stretch together.
                // This recognizer coexists with the tap and context-menu gestures.
                let gesture = GlassHighlightGestureRecognizer(target: nil, action: nil)
                gesture.pressedScale = 1.1
                self.view.addGestureRecognizer(gesture)
                self.glassPressGesture = gesture
            }
            self.glassPressGesture?.isEnabled = true
            let glassView: GlassBackgroundView
            if let currentView = self.conceptGlassView {
                glassView = currentView
            } else {
                glassView = GlassBackgroundView()
                glassView.isUserInteractionEnabled = false
                self.view.insertSubview(glassView, at: 0)
                self.conceptGlassView = glassView
            }
            let highlightView: UIView
            if let current = self.glassPressHighlightView {
                highlightView = current
            } else {
                highlightView = UIView()
                highlightView.isUserInteractionEnabled = false
                highlightView.clipsToBounds = true
                glassView.contentView.addSubview(highlightView)
                self.glassPressHighlightView = highlightView
                self.glassPressGesture?.highlightContainerView = highlightView
            }
            highlightView.frame = CGRect(origin: .zero, size: CGSize(width: conceptDiameter, height: conceptDiameter))
            highlightView.layer.cornerRadius = conceptDiameter * 0.5
            // Follow the glyphs: light glyphs need the dark material, dark glyphs the light one.
            // Over the expanded avatar the concept design forces white glyphs, so this still lands
            // on the dark material the reference uses — but a collapsed header over a light cover
            // now gets a light circle instead of dark glyphs on dark glass. A themed accent glyph
            // says nothing about the backdrop (a violet accent sits just under 0.5 and put light
            // discs on a dark page), so the header passes the backdrop's verdict for those.
            let glassIsDark = explicitGlassIsDark ?? (foregroundColor.lightness > 0.5)

            // The header collapse drives `fraction` continuously while the user scrolls. Re-laying
            // out the glass at a new size on every one of those frames makes the material re-render
            // each time (the dominant cost of these buttons); keep the view at its full diameter and
            // express the collapse as a transform, which the compositor handles for free.
            let fullDiameterFrame = CGRect(
                origin: CGPoint(x: floor((size.width - conceptDiameter) / 2.0), y: floor((size.height - conceptDiameter) / 2.0)),
                size: CGSize(width: conceptDiameter, height: conceptDiameter)
            )
            let glassTransition: ContainedViewLayoutTransition = self.conceptGlassDiameter == conceptDiameter ? transition : .immediate
            self.conceptGlassDiameter = conceptDiameter
            // The layer carries a scale transform, so drive geometry through bounds/position — a
            // `frame` assignment would be interpreted through that transform.
            glassTransition.updateBounds(layer: glassView.layer, bounds: CGRect(origin: CGPoint(), size: fullDiameterFrame.size))
            transition.updatePosition(layer: glassView.layer, position: CGPoint(x: fullDiameterFrame.midX, y: fullDiameterFrame.midY))
            glassView.update(size: fullDiameterFrame.size, cornerRadius: conceptDiameter * 0.5, isDark: glassIsDark, tintColor: patchgramProfileButtonGlassTint(isDark: glassIsDark), isInteractive: true, transition: ComponentTransition(glassTransition))
            transition.updateTransformScale(layer: glassView.layer, scale: max(0.001, fraction))
        } else if let glassView = self.conceptGlassView {
            self.glassPressGesture?.isEnabled = false
            self.glassPressGesture?.highlightContainerView = nil
            self.glassPressHighlightView?.removeFromSuperview()
            self.glassPressHighlightView = nil
            self.layer.removeAnimation(forKey: "sublayerTransform")
            self.layer.sublayerTransform = CATransform3DIdentity
            self.conceptGlassView = nil
            self.conceptGlassDiameter = nil
            glassView.removeFromSuperview()
        }

        transition.updateSublayerTransformScale(node: self.contentNode, scale: 1.0 * fraction + 0.001 * (1.0 - fraction))

        transition.updateCornerRadius(layer: self.backgroundView.layer, cornerRadius: backgroundCornerRadius)
        self.referenceNode.contextMenuSourcePath = UIBezierPath(roundedRect: backgroundFrame, cornerRadius: backgroundCornerRadius)
        //self.backgroundNode.update(size: backgroundFrame.size, cornerRadius: min(11.0, backgroundFrame.height * 0.5), transition: transition)
        //self.backgroundNode.updateColor(color: backgroundColor, transition: transition)
        let iconY: CGFloat = isConcept ? floor((size.height - iconSize.height) / 2.0) : 1.0
        transition.updateFrame(node: self.iconNode, frame: CGRect(origin: CGPoint(x: floor((size.width - iconSize.width) / 2.0), y: iconY), size: iconSize))
        if let animatedIconView = self.animatedIcon?.view {
            transition.updateFrame(view: animatedIconView, frame: CGRect(origin: CGPoint(x: floor((size.width - iconSize.width) / 2.0), y: iconY), size: iconSize))
        }
        transition.updateFrameAdditiveToCenter(node: self.textNode, frame: CGRect(origin: CGPoint(x: floor((size.width - titleSize.width) / 2.0), y: size.height - titleSize.height - 9.0), size: titleSize))

        self.referenceNode.frame = self.containerNode.bounds
        self.updateContextMenuBackground()
    }
}
