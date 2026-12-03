import Foundation
import UIKit
import Display
import TelegramPresentationData
import ComponentFlow
import ComponentDisplayAdapters
import AppBundle
import MultilineTextComponent
import EmojiStatusComponent
import PatchgramBadgeStrip
import TelegramCore
import AccountContext

public final class PeerNameTextComponent: Component {
    public enum TextContent: Equatable {
        case name
        case custom(String)
    }

    public let context: AccountContext
    public let peer: EnginePeer?
    public let text: TextContent
    public let font: UIFont
    public let textColor: UIColor
    public let iconBackgroundColor: UIColor
    public let iconForegroundColor: UIColor
    public let particleColor: UIColor
    public let strings: PresentationStrings
    
    public init(
        context: AccountContext,
        peer: EnginePeer?,
        text: TextContent,
        font: UIFont,
        textColor: UIColor,
        iconBackgroundColor: UIColor,
        iconForegroundColor: UIColor,
        particleColor: UIColor,
        strings: PresentationStrings
    ) {
        self.context = context
        self.peer = peer
        self.text = text
        self.font = font
        self.textColor = textColor
        self.iconBackgroundColor = iconBackgroundColor
        self.iconForegroundColor = iconForegroundColor
        self.particleColor = particleColor
        self.strings = strings
    }
    
    public static func ==(lhs: PeerNameTextComponent, rhs: PeerNameTextComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.peer != rhs.peer {
            return false
        }
        if lhs.text != rhs.text {
            return false
        }
        if lhs.font != rhs.font {
            return false
        }
        if lhs.textColor != rhs.textColor {
            return false
        }
        if lhs.iconBackgroundColor != rhs.iconBackgroundColor {
            return false
        }
        if lhs.iconForegroundColor != rhs.iconForegroundColor {
            return false
        }
        if lhs.particleColor != rhs.particleColor {
            return false
        }
        if lhs.strings !== rhs.strings {
            return false
        }
        return true
    }
    
    public final class View: HighlightTrackingButton {
        private static let badgeIconSize = CGSize(width: 16.0, height: 16.0)

        private let title = ComponentView<Empty>()
        private var icon: ComponentView<Empty>?
        private var verifiedIcon: ComponentView<Empty>?
        private var leftBadges: ComponentView<Empty>?
        private var rightBadges: ComponentView<Empty>?

        private var component: PeerNameTextComponent?
        
        public override init(frame: CGRect) {
            super.init(frame: frame)
        }
        
        required public init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        func update(component: PeerNameTextComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            var iconContent: EmojiStatusComponent.Content?
            var verifiedIconContent: EmojiStatusComponent.Content?
            // Patchgram badges now render as their own strips, so the credibility icon keeps
            // Telegram's own marks only — a peer can carry the scam/fake tag or the Telegram
            // verified check *and* a set of Patchgram badges at the same time.
            var leftBadgeItems: [PatchgramBadgeItem] = []
            var rightBadgeItems: [PatchgramBadgeItem] = []
            if let peer = component.peer {
                if peer.isScam {
                    iconContent = .text(color: UIColor(rgb: 0xeb5545), string: component.strings.Message_ScamAccount.uppercased())
                } else if peer.isFake {
                    iconContent = .text(color: UIColor(rgb: 0xeb5545), string: component.strings.Message_FakeAccount.uppercased())
                } else if let emojiStatus = peer.emojiStatus, !PatchgramRuntime.disablePaidVisualsPremium {
                    iconContent = .animation(content: .customEmoji(fileId: emojiStatus.fileId), size: View.badgeIconSize, placeholderColor: component.iconBackgroundColor, themeColor: component.iconForegroundColor, loopMode: .count(2))
                } else if peer.isPremium {
                    iconContent = .premium(color: component.iconForegroundColor)
                }

                if peer.isVerified && !peer.isScam && !peer.isFake {
                    verifiedIconContent = .verified(fillColor: component.iconBackgroundColor, foregroundColor: component.iconForegroundColor, sizeType: .compact)
                }
                if !peer.isScam && !peer.isFake, let patchgramVerification = peer.patchgramVerification {
                    leftBadgeItems = patchgramVerification.leftItems
                    rightBadgeItems = patchgramVerification.rightItems
                }
            }
            let badgeParticleColor: UIColor? = PatchgramRuntime.disableBadgeEffect ? nil : component.particleColor

            let titleText: String
            switch component.text {
            case .name:
                if let peer = component.peer {
                    titleText = peer.displayTitle(strings: component.strings, displayOrder: .firstLast)
                } else {
                    titleText = " "
                }
            case let .custom(value):
                titleText = value
            }
            let titleAttributedText = NSAttributedString(string: titleText, font: component.font, textColor: .white)

            // The credibility icon and the badge strips are all priced before the name is laid
            // out, so the name can only ever occupy what is genuinely left over.
            var iconWidth: CGFloat = 0.0
            var iconMeasuredSize = CGSize()
            if let iconContent {
                let icon: ComponentView<Empty>
                if let current = self.icon {
                    icon = current
                } else {
                    icon = ComponentView<Empty>()
                    self.icon = icon
                }
                iconMeasuredSize = icon.update(
                    transition: .immediate,
                    component: AnyComponent(EmojiStatusComponent(
                        context: component.context,
                        animationCache: component.context.animationCache,
                        animationRenderer: component.context.animationRenderer,
                        content: iconContent,
                        particleColor: nil,
                        isVisibleForAnimations: true,
                        action: nil
                    )),
                    environment: {},
                    containerSize: View.badgeIconSize
                )
                iconWidth = iconMeasuredSize.width + 3.0
            } else if let icon = self.icon {
                self.icon = nil
                icon.view?.removeFromSuperview()
            }

            var verifiedIconWidth: CGFloat = 0.0
            var verifiedIconMeasuredSize = CGSize()
            if let verifiedIconContent {
                let icon: ComponentView<Empty>
                if let current = self.verifiedIcon {
                    icon = current
                } else {
                    icon = ComponentView<Empty>()
                    self.verifiedIcon = icon
                }
                verifiedIconMeasuredSize = icon.update(
                    transition: .immediate,
                    component: AnyComponent(EmojiStatusComponent(
                        context: component.context,
                        animationCache: component.context.animationCache,
                        animationRenderer: component.context.animationRenderer,
                        content: verifiedIconContent,
                        particleColor: nil,
                        isVisibleForAnimations: true,
                        action: nil
                    )),
                    environment: {},
                    containerSize: View.badgeIconSize
                )
                verifiedIconWidth = verifiedIconMeasuredSize.width + 3.0
            } else if let icon = self.verifiedIcon {
                self.verifiedIcon = nil
                icon.view?.removeFromSuperview()
            }

            let naturalTitleWidth = titleAttributedText.boundingRect(
                with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin],
                context: nil
            ).width
            let allocation = PatchgramBadgeStripAllocation.make(
                availableWidth: max(0.0, availableSize.width - iconWidth - verifiedIconWidth),
                naturalTitleWidth: ceil(naturalTitleWidth),
                leftItemCount: leftBadgeItems.count,
                rightItemCount: rightBadgeItems.count,
                iconSize: View.badgeIconSize
            )

            let titleSize = self.title.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(titleAttributedText),
                    truncationType: .end,
                    maximumNumberOfLines: 1
                )),
                environment: {},
                containerSize: CGSize(width: allocation.titleWidth, height: availableSize.height)
            )
            let lineHeight = max(titleSize.height, View.badgeIconSize.height)

            var nextX: CGFloat = 0.0

            nextX += self.updateBadgeStrip(
                storage: &self.leftBadges,
                component: component,
                items: leftBadgeItems,
                layout: allocation.left,
                particleColor: badgeParticleColor,
                originX: nextX,
                gapBefore: 0.0,
                gapAfter: 3.0,
                lineHeight: lineHeight,
                transition: transition
            )

            let titleFrame = CGRect(origin: CGPoint(x: nextX, y: floorToScreenPixels((lineHeight - titleSize.height) * 0.5)), size: titleSize)
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    titleView.layer.anchorPoint = CGPoint()
                    self.addSubview(titleView)
                }
                transition.setPosition(view: titleView, position: titleFrame.origin)
                titleView.bounds = CGRect(origin: CGPoint(), size: titleFrame.size)
            }
            nextX = titleFrame.maxX

            // VoiceOver: the name and the badge after it (verified, scam, fake) are one piece of text, which an
            // enclosing button reads as part of its label.
            var accessibilityLabel = titleText
            if let peer = component.peer {
                if peer.isScam {
                    accessibilityLabel += ", " + component.strings.Message_ScamAccount
                } else if peer.isFake {
                    accessibilityLabel += ", " + component.strings.Message_FakeAccount
                } else if peer.isVerified {
                    accessibilityLabel += ", " + component.strings.VoiceOver_Common_Verified
                }
            }
            self.isAccessibilityElement = true
            self.accessibilityLabel = accessibilityLabel
            self.accessibilityTraits = .staticText

            if iconContent != nil, let icon = self.icon {
                nextX += 3.0
                let iconFrame = CGRect(origin: CGPoint(x: nextX, y: floorToScreenPixels((lineHeight - iconMeasuredSize.height) * 0.5)), size: iconMeasuredSize)
                if let iconView = icon.view {
                    if iconView.superview == nil {
                        self.addSubview(iconView)
                        iconView.frame = iconFrame
                    } else {
                        transition.setFrame(view: iconView, frame: iconFrame)
                    }
                }
                nextX += iconMeasuredSize.width
            }

            if verifiedIconContent != nil, let icon = self.verifiedIcon {
                nextX += 3.0
                let iconFrame = CGRect(origin: CGPoint(x: nextX, y: floorToScreenPixels((lineHeight - verifiedIconMeasuredSize.height) * 0.5)), size: verifiedIconMeasuredSize)
                if let iconView = icon.view {
                    if iconView.superview == nil {
                        self.addSubview(iconView)
                        iconView.frame = iconFrame
                    } else {
                        transition.setFrame(view: iconView, frame: iconFrame)
                    }
                }
                nextX += verifiedIconMeasuredSize.width
            }

            nextX += self.updateBadgeStrip(
                storage: &self.rightBadges,
                component: component,
                items: rightBadgeItems,
                layout: allocation.right,
                particleColor: badgeParticleColor,
                originX: nextX,
                gapBefore: 3.0,
                gapAfter: 0.0,
                lineHeight: lineHeight,
                transition: transition
            )

            return CGSize(width: nextX, height: lineHeight)
        }

        /// Places one strip at `originX` and returns how much horizontal room it consumed,
        /// including its gap to the name. Zero when the strip has nothing to draw.
        private func updateBadgeStrip(
            storage: inout ComponentView<Empty>?,
            component: PeerNameTextComponent,
            items: [PatchgramBadgeItem],
            layout: PatchgramBadgeStripLayout,
            particleColor: UIColor?,
            originX: CGFloat,
            gapBefore: CGFloat,
            gapAfter: CGFloat,
            lineHeight: CGFloat,
            transition: ComponentTransition
        ) -> CGFloat {
            guard !items.isEmpty, layout.size.width > 0.0 else {
                if let current = storage {
                    storage = nil
                    current.view?.removeFromSuperview()
                }
                return 0.0
            }

            let strip: ComponentView<Empty>
            if let current = storage {
                strip = current
            } else {
                strip = ComponentView<Empty>()
                storage = strip
            }

            let stripSize = strip.update(
                transition: .immediate,
                component: AnyComponent(PatchgramBadgeStripComponent(
                    source: PatchgramBadgeStripSource(context: component.context),
                    items: items,
                    layout: layout,
                    tintColor: component.iconForegroundColor,
                    placeholderColor: component.iconBackgroundColor,
                    particleColor: particleColor,
                    isVisibleForAnimations: true
                )),
                environment: {},
                containerSize: layout.size
            )
            let stripFrame = CGRect(
                origin: CGPoint(x: originX + gapBefore, y: floorToScreenPixels((lineHeight - stripSize.height) * 0.5)),
                size: stripSize
            )
            if let stripView = strip.view {
                if stripView.superview == nil {
                    self.addSubview(stripView)
                    stripView.frame = stripFrame
                } else {
                    transition.setFrame(view: stripView, frame: stripFrame)
                }
            }
            return gapBefore + stripSize.width + gapAfter
        }
    }
    
    public func makeView() -> View {
        return View(frame: CGRect())
    }
    
    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}
