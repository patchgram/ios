import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramPresentationData
import WallpaperBackgroundNode
import AnimatedCountLabelNode
import GlassBackgroundComponent
import PatchgramDesignCore
import ComponentFlow
import ComponentDisplayAdapters

private let badgeFont = Font.with(size: 13.0, traits: [.monospacedNumbers])

enum ChatHistoryNavigationButtonType {
    case down
    case up
    case mentions
    case reactions
    case pollVotes
}

class ChatHistoryNavigationButtonNode: ContextControllerSourceNode {
    // 12.0's button is a 38pt circle; the glass one is 40pt.
    static func buttonDiameter() -> CGFloat {
        return PatchgramDesign.isLegacyDesignEnabled ? 38.0 : 40.0
    }

    let containerNode: ContextExtractedContentContainingNode
    private let backgroundView: GlassBackgroundView
    let imageView: GlassBackgroundView.ContentImageView
    private let badgeBackgroundView: GlassBackgroundView
    private let badgeTextNode: ImmediateAnimatedCountLabelNode
    private var tapRecognizer: UITapGestureRecognizer?

    // Old Design (12.0): a blurred panel-coloured disc with a hairline ring, a plain button node on
    // top and an image-backed badge. The glass views above are still built — the image view is the
    // shared one either way, and the badge glass simply stays empty — but nothing glass is drawn.
    private let isLegacyDesign: Bool
    private let legacyButtonNode: HighlightTrackingButtonNode?
    private let legacyBackgroundNode: NavigationBackgroundNode?
    private let legacyRingNode: ASImageNode?
    private var legacyWallpaperBackgroundNode: WallpaperBubbleBackgroundNode?
    private let legacyBadgeBackgroundNode: ASImageNode?

    var tapped: (() -> Void)? {
        didSet {
            if let legacyButtonNode = self.legacyButtonNode {
                if (oldValue != nil) != (self.tapped != nil) {
                    if self.tapped != nil {
                        legacyButtonNode.addTarget(self, action: #selector(self.onTap), forControlEvents: .touchUpInside)
                    } else {
                        legacyButtonNode.removeTarget(self, action: #selector(self.onTap), forControlEvents: .touchUpInside)
                    }
                }
            }
            self.tapRecognizer?.isEnabled = self.tapped != nil && self.isEnabled
        }
    }

    var isEnabled: Bool = true {
        didSet {
            self.legacyButtonNode?.isEnabled = self.isEnabled
            self.tapRecognizer?.isEnabled = self.tapped != nil && self.isEnabled
            self.accessibilityTraits = self.isEnabled ? .button : [.button, .notEnabled]
        }
    }

    var badge: String = "" {
        didSet {
            if self.badge != oldValue {
                self.layoutBadge()
            }
        }
    }

    private var theme: PresentationTheme
    private var preferClearGlass: Bool
    private let type: ChatHistoryNavigationButtonType

    init(theme: PresentationTheme, preferClearGlass: Bool, backgroundNode: WallpaperBackgroundNode, type: ChatHistoryNavigationButtonType) {
        self.theme = theme
        self.preferClearGlass = preferClearGlass
        self.type = type

        let isLegacyDesign = PatchgramDesign.isLegacyDesignEnabled
        self.isLegacyDesign = isLegacyDesign

        self.containerNode = ContextExtractedContentContainingNode()

        self.backgroundView = GlassBackgroundView()

        self.imageView = GlassBackgroundView.ContentImageView()

        self.badgeBackgroundView = GlassBackgroundView()
        self.badgeBackgroundView.isUserInteractionEnabled = false
        self.badgeBackgroundView.alpha = 0.0

        self.badgeTextNode = ImmediateAnimatedCountLabelNode()
        self.badgeTextNode.isUserInteractionEnabled = false
        self.badgeTextNode.displaysAsynchronously = false
        self.badgeTextNode.reverseAnimationDirection = true

        if isLegacyDesign {
            self.legacyButtonNode = HighlightTrackingButtonNode()
            self.legacyBackgroundNode = NavigationBackgroundNode(color: theme.chat.inputPanel.panelBackgroundColor)

            let legacyRingNode = ASImageNode()
            legacyRingNode.isLayerBacked = true
            legacyRingNode.displayWithoutProcessing = true
            self.legacyRingNode = legacyRingNode

            let legacyBadgeBackgroundNode = ASImageNode()
            legacyBadgeBackgroundNode.displayWithoutProcessing = true
            legacyBadgeBackgroundNode.displaysAsynchronously = false
            legacyBadgeBackgroundNode.alpha = 0.0
            self.legacyBadgeBackgroundNode = legacyBadgeBackgroundNode
        } else {
            self.legacyButtonNode = nil
            self.legacyBackgroundNode = nil
            self.legacyRingNode = nil
            self.legacyBadgeBackgroundNode = nil
        }

        super.init()

        self.updateIconImage(theme: theme)

        self.addSubnode(self.containerNode)

        let size = CGSize(width: ChatHistoryNavigationButtonNode.buttonDiameter(), height: ChatHistoryNavigationButtonNode.buttonDiameter())

        self.containerNode.contentNode.frame = CGRect(origin: CGPoint(), size: size)
        self.containerNode.contentRect = CGRect(origin: CGPoint(), size: size)

        if let legacyButtonNode = self.legacyButtonNode, let legacyBackgroundNode = self.legacyBackgroundNode, let legacyRingNode = self.legacyRingNode, let legacyBadgeBackgroundNode = self.legacyBadgeBackgroundNode {
            self.targetNodeForActivationProgress = legacyButtonNode

            legacyButtonNode.frame = CGRect(origin: CGPoint(), size: size)
            self.containerNode.contentNode.addSubnode(legacyButtonNode)

            legacyButtonNode.addSubnode(legacyBackgroundNode)
            legacyBackgroundNode.frame = CGRect(origin: CGPoint(), size: size)
            legacyBackgroundNode.update(size: size, cornerRadius: size.width / 2.0, transition: .immediate)

            legacyRingNode.image = PresentationResourcesChat.chatHistoryNavigationButtonBackground(theme)
            legacyRingNode.frame = CGRect(origin: CGPoint(), size: size)
            legacyButtonNode.addSubnode(legacyRingNode)

            self.imageView.tintColor = theme.rootController.navigationBar.accentTextColor
            self.imageView.frame = CGRect(origin: CGPoint(), size: size)
            legacyButtonNode.view.addSubview(self.imageView)

            legacyBadgeBackgroundNode.image = PresentationResourcesChat.chatHistoryNavigationButtonBadgeImage(theme)
            legacyButtonNode.addSubnode(legacyBadgeBackgroundNode)
            legacyBadgeBackgroundNode.addSubnode(self.badgeTextNode)

            self.updateLegacyWallpaperBackground(backgroundNode: backgroundNode)
        } else {
            let tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(self.onTapGesture(_:)))
            self.tapRecognizer = tapRecognizer
            self.backgroundView.contentView.addGestureRecognizer(tapRecognizer)
            tapRecognizer.isEnabled = false

            self.containerNode.contentNode.view.addSubview(self.backgroundView)

            self.backgroundView.frame = CGRect(origin: CGPoint(), size: size)
            self.backgroundView.update(size: size, cornerRadius: size.height * 0.5, isDark: theme.overallDarkAppearance, tintColor: .init(kind: self.preferClearGlass ? .clear : .panel), isInteractive: true, transition: .immediate)
            self.imageView.tintColor = theme.chat.inputPanel.panelControlColor

            self.backgroundView.contentView.addSubview(self.imageView)
            self.imageView.frame = CGRect(origin: CGPoint(), size: size)

            self.containerNode.contentNode.view.addSubview(self.badgeBackgroundView)
            self.badgeBackgroundView.contentView.addSubview(self.badgeTextNode.view)
        }

        self.frame = CGRect(origin: CGPoint(), size: size)
        
        // One element: the label, and the badge as the value, come from `ChatHistoryNavigationButtons`.
        self.isAccessibilityElement = true
        self.accessibilityTraits = .button
    }

    private func updateIconImage(theme: PresentationTheme) {
        switch self.type {
        case .down:
            self.imageView.image = PresentationResourcesChat.chatHistoryNavigationButtonImage(theme)
        case .up:
            self.imageView.image = PresentationResourcesChat.chatHistoryNavigationUpButtonImage(theme)
        case .mentions:
            self.imageView.image = PresentationResourcesChat.chatHistoryMentionsButtonImage(theme)
        case .reactions:
            self.imageView.image = PresentationResourcesChat.chatHistoryReactionsButtonImage(theme)
        case .pollVotes:
            self.imageView.image = PresentationResourcesChat.chatHistoryPollVotesButtonImage(theme)
        }
    }
    
    override func accessibilityActivate() -> Bool {
        guard self.isEnabled, let tapped = self.tapped else {
            return false
        }
        tapped()
        return true
    }

    /// 12.0 tinted the disc with the wallpaper's own bubble backdrop where the wallpaper provides
    /// one, at a tenth of the strength a bubble uses.
    private func updateLegacyWallpaperBackground(backgroundNode: WallpaperBackgroundNode) {
        guard let legacyButtonNode = self.legacyButtonNode, let legacyBackgroundNode = self.legacyBackgroundNode else {
            return
        }
        if backgroundNode.hasExtraBubbleBackground() {
            if self.legacyWallpaperBackgroundNode == nil {
                if let backgroundContent = backgroundNode.makeBubbleBackground(for: .free) {
                    backgroundContent.allowsGroupOpacity = true
                    backgroundContent.clipsToBounds = true
                    backgroundContent.alpha = 0.3
                    backgroundContent.cornerRadius = 19.0
                    backgroundContent.frame = legacyBackgroundNode.frame
                    legacyButtonNode.insertSubnode(backgroundContent, aboveSubnode: legacyBackgroundNode)
                    self.legacyWallpaperBackgroundNode = backgroundContent
                }
            }
        } else {
            self.legacyWallpaperBackgroundNode?.removeFromSupernode()
            self.legacyWallpaperBackgroundNode = nil
        }

    }

    func updateTheme(theme: PresentationTheme, preferClearGlass: Bool, backgroundNode: WallpaperBackgroundNode) {
        if self.theme !== theme || self.preferClearGlass != preferClearGlass {
            self.theme = theme
            self.preferClearGlass = preferClearGlass

            if self.isLegacyDesign {
                self.legacyBackgroundNode?.updateColor(color: theme.chat.inputPanel.panelBackgroundColor, transition: .immediate)
                self.legacyRingNode?.image = PresentationResourcesChat.chatHistoryNavigationButtonBackground(theme)
                self.legacyBadgeBackgroundNode?.image = PresentationResourcesChat.chatHistoryNavigationButtonBadgeImage(theme)
                self.imageView.tintColor = theme.rootController.navigationBar.accentTextColor
            } else {
                self.backgroundView.update(size: self.backgroundView.bounds.size, cornerRadius: self.backgroundView.bounds.size.height * 0.5, isDark: theme.overallDarkAppearance, tintColor: .init(kind: self.preferClearGlass ? .clear : .panel), transition: .immediate)
                self.imageView.tintColor = theme.chat.inputPanel.panelControlColor
                self.badgeBackgroundView.update(size: self.badgeBackgroundView.bounds.size, cornerRadius: self.badgeBackgroundView.bounds.height * 0.5, isDark: theme.overallDarkAppearance, tintColor: .init(kind: .custom(style: .default, color: theme.chat.inputPanel.actionControlFillColor)), transition: .immediate)
            }

            self.updateIconImage(theme: theme)

            var segments: [AnimatedCountLabelNode.Segment] = []
            if let value = Int(self.badge) {
                self.currentValue = value
                segments.append(.number(value, NSAttributedString(string: self.badge, font: badgeFont, textColor: self.theme.chat.historyNavigation.badgeTextColor)))
            } else {
                self.currentValue = 0
                segments.append(.text(100, NSAttributedString(string: self.badge, font: badgeFont, textColor: self.theme.chat.historyNavigation.badgeTextColor)))
            }
            self.badgeTextNode.segments = segments
        }

        if self.isLegacyDesign {
            self.updateLegacyWallpaperBackground(backgroundNode: backgroundNode)
        }
    }

    @objc private func onTap() {
        if let tapped = self.tapped {
            tapped()
        }
    }

    @objc private func onTapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            if let tapped = self.tapped {
                tapped()
            }
        }
    }

    private var currentValue: Int = 0
    private func layoutBadge() {
        if self.isLegacyDesign {
            self.layoutLegacyBadge()
            return
        }
        if !self.badge.isEmpty {
            let previousValue = self.currentValue
            var segments: [AnimatedCountLabelNode.Segment] = []
            if let value = Int(self.badge) {
                self.currentValue = value
                segments.append(.number(value, NSAttributedString(string: self.badge, font: badgeFont, textColor: self.theme.chat.historyNavigation.badgeTextColor)))
            } else {
                self.currentValue = 0
                segments.append(.text(100, NSAttributedString(string: self.badge, font: badgeFont, textColor: self.theme.chat.historyNavigation.badgeTextColor)))
            }
            self.badgeTextNode.segments = segments

            let badgeSize = self.badgeTextNode.updateLayout(size: CGSize(width: 200.0, height: 100.0), animated: true)
            let backgroundSize = CGSize(width: self.badge.count == 1 ? 20.0 : max(20.0, badgeSize.width + 10.0 + 1.0), height: 20.0)
            let backgroundFrame = CGRect(origin: CGPoint(x: floor((40.0 - backgroundSize.width) / 2.0), y: -7.0), size: backgroundSize)
            if backgroundFrame.width < self.badgeBackgroundView.frame.width {
                self.badgeBackgroundView.layer.animateFrame(from: self.badgeBackgroundView.frame, to: backgroundFrame, duration: 0.2)
                self.badgeBackgroundView.frame = backgroundFrame
            } else {
                self.badgeBackgroundView.frame = backgroundFrame
            }

            let transition: ContainedViewLayoutTransition = .animated(duration: 0.2, curve: .easeInOut)
            self.badgeBackgroundView.update(size: backgroundFrame.size, cornerRadius: backgroundFrame.height * 0.5, isDark: theme.overallDarkAppearance, tintColor: .init(kind: .custom(style: .default, color: self.theme.chat.inputPanel.actionControlFillColor)), transition: ComponentTransition(transition))

            self.badgeTextNode.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((backgroundFrame.width - badgeSize.width) / 2.0), y: 2.0), size: badgeSize)

            if self.badgeBackgroundView.alpha < 1.0 {
                self.badgeBackgroundView.alpha = 1.0

                self.badgeBackgroundView.layer.animateScale(from: 0.01, to: 1.2, duration: 0.2, removeOnCompletion: false, completion: { [weak self] _ in
                    if let strongSelf = self {
                        strongSelf.badgeBackgroundView.layer.animateScale(from: 1.15, to: 1.0, duration: 0.12, removeOnCompletion: false, completion: { _ in
                            strongSelf.badgeBackgroundView.layer.removeAllAnimations()
                        })
                    }
                })
                self.badgeBackgroundView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
            } else if previousValue < self.currentValue {
                self.badgeBackgroundView.layer.animateScale(from: 1.0, to: 1.2, duration: 0.12, removeOnCompletion: false, completion: { [weak self] finished in
                    if let strongSelf = self {
                        strongSelf.badgeBackgroundView.layer.animateScale(from: 1.2, to: 1.0, duration: 0.12, removeOnCompletion: false, completion: { _ in
                            strongSelf.badgeBackgroundView.layer.removeAllAnimations()
                        })
                    }
                })
            }
        } else {
            self.currentValue = 0
            if self.badgeBackgroundView.alpha > 0.0 {
                self.badgeBackgroundView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2)
                self.badgeBackgroundView.layer.animateScale(from: 1.0, to: 0.01, duration: 0.2)
            }
            self.badgeBackgroundView.alpha = 0.0
        }
    }

    /// 12.0's badge: an 18pt stretchable circle image hanging 9pt above the button's top edge.
    private func layoutLegacyBadge() {
        guard let badgeBackgroundNode = self.legacyBadgeBackgroundNode else {
            return
        }
        if !self.badge.isEmpty {
            let previousValue = self.currentValue
            var segments: [AnimatedCountLabelNode.Segment] = []
            if let value = Int(self.badge) {
                self.currentValue = value
                segments.append(.number(value, NSAttributedString(string: self.badge, font: badgeFont, textColor: self.theme.chat.historyNavigation.badgeTextColor)))
            } else {
                self.currentValue = 0
                segments.append(.text(100, NSAttributedString(string: self.badge, font: badgeFont, textColor: self.theme.chat.historyNavigation.badgeTextColor)))
            }
            self.badgeTextNode.segments = segments

            let badgeSize = self.badgeTextNode.updateLayout(size: CGSize(width: 200.0, height: 100.0), animated: true)
            let backgroundSize = CGSize(width: self.badge.count == 1 ? 18.0 : max(18.0, badgeSize.width + 10.0 + 1.0), height: 18.0)
            let backgroundFrame = CGRect(origin: CGPoint(x: floor((38.0 - backgroundSize.width) / 2.0), y: -9.0), size: backgroundSize)
            if backgroundFrame.width < badgeBackgroundNode.frame.width {
                badgeBackgroundNode.layer.animateFrame(from: badgeBackgroundNode.frame, to: backgroundFrame, duration: 0.2)
                badgeBackgroundNode.frame = backgroundFrame
            } else {
                badgeBackgroundNode.frame = backgroundFrame
            }
            self.badgeTextNode.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((backgroundFrame.width - badgeSize.width) / 2.0), y: 1.0), size: badgeSize)

            if badgeBackgroundNode.alpha < 1.0 {
                badgeBackgroundNode.alpha = 1.0

                badgeBackgroundNode.layer.animateScale(from: 0.01, to: 1.2, duration: 0.2, removeOnCompletion: false, completion: { [weak badgeBackgroundNode] _ in
                    if let badgeBackgroundNode {
                        badgeBackgroundNode.layer.animateScale(from: 1.15, to: 1.0, duration: 0.12, removeOnCompletion: false, completion: { [weak badgeBackgroundNode] _ in
                            badgeBackgroundNode?.layer.removeAllAnimations()
                        })
                    }
                })
                badgeBackgroundNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
            } else if previousValue < self.currentValue {
                badgeBackgroundNode.layer.animateScale(from: 1.0, to: 1.2, duration: 0.12, removeOnCompletion: false, completion: { [weak badgeBackgroundNode] _ in
                    if let badgeBackgroundNode {
                        badgeBackgroundNode.layer.animateScale(from: 1.2, to: 1.0, duration: 0.12, removeOnCompletion: false, completion: { [weak badgeBackgroundNode] _ in
                            badgeBackgroundNode?.layer.removeAllAnimations()
                        })
                    }
                })
            }
        } else {
            self.currentValue = 0
            if badgeBackgroundNode.alpha > 0.0 {
                badgeBackgroundNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2)
                badgeBackgroundNode.layer.animateScale(from: 1.0, to: 0.01, duration: 0.2)
            }
            badgeBackgroundNode.alpha = 0.0
        }
    }
}
