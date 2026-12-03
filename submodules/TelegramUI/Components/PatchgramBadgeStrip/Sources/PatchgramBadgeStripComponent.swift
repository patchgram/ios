import Foundation
import UIKit
import Display
import ComponentFlow
import AppBundle
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences
import AccountContext
import AnimationCache
import MultiAnimationRenderer
import EmojiStatusComponent

/// Everything the strip needs to draw a custom emoji.
///
/// This mirrors `EmojiStatusComponent`'s designated initializer rather than taking an
/// `AccountContext`, because some list items (`ItemListPeerItem`, for one) are driven by their
/// own narrower context type and never have an `AccountContext` to hand.
public struct PatchgramBadgeStripSource {
    public let postbox: Postbox
    public let energyUsageSettings: EnergyUsageSettings
    public let resolveInlineStickers: ([Int64]) -> Signal<[Int64: TelegramMediaFile], NoError>
    public let animationCache: AnimationCache
    public let animationRenderer: MultiAnimationRenderer

    public init(
        postbox: Postbox,
        energyUsageSettings: EnergyUsageSettings,
        resolveInlineStickers: @escaping ([Int64]) -> Signal<[Int64: TelegramMediaFile], NoError>,
        animationCache: AnimationCache,
        animationRenderer: MultiAnimationRenderer
    ) {
        self.postbox = postbox
        self.energyUsageSettings = energyUsageSettings
        self.resolveInlineStickers = resolveInlineStickers
        self.animationCache = animationCache
        self.animationRenderer = animationRenderer
    }

    public init(context: AccountContext) {
        self.init(
            postbox: context.account.postbox,
            energyUsageSettings: context.sharedContext.energyUsageSettings,
            resolveInlineStickers: { fileIds in
                return context.engine.stickers.resolveInlineStickers(fileIds: fileIds)
            },
            animationCache: context.animationCache,
            animationRenderer: context.animationRenderer
        )
    }

    /// Identity comparison — the closure cannot be compared, and in practice a surface never
    /// swaps one account's rendering stack for another's without also rebuilding the view.
    public func isEquivalent(to other: PatchgramBadgeStripSource) -> Bool {
        return self.postbox === other.postbox && self.animationCache === other.animationCache && self.animationRenderer === other.animationRenderer
    }
}

/// Tinting the built-in supporter mark allocates a fresh bitmap, and a name row can lay out
/// dozens of times a second while scrolling. Keep one image per colour and brand instead.
private final class PatchgramStaticBadgeImageCache {
    static let shared = PatchgramStaticBadgeImageCache()

    private let lock = NSLock()
    private struct Key: Hashable {
        let color: UInt32
        let imageName: String
    }
    private var images: [Key: UIImage] = [:]

    func image(color: UIColor, imageName: String) -> UIImage? {
        let key = Key(color: color.argb, imageName: imageName)
        self.lock.lock()
        if let image = self.images[key] {
            self.lock.unlock()
            return image
        }
        self.lock.unlock()

        guard let image = generateTintedImage(image: UIImage(bundleImageName: imageName), color: color) else {
            return nil
        }
        self.lock.lock()
        self.images[key] = image
        self.lock.unlock()
        return image
    }
}

/// Lays out a peer's Patchgram badges as a single horizontal run.
///
/// The strip never grows past the width its `layout` was measured against: the layout shrinks
/// the icons to fit, and only counts the tail off when they would stop being legible. Callers
/// must subtract `layout.size.width` from the name's own budget *before* measuring the name —
/// that is what keeps a long badge set from overlapping the title or pushing it off screen.
public final class PatchgramBadgeStripComponent: Component {
    public typealias EnvironmentType = Empty

    public let source: PatchgramBadgeStripSource
    public let items: [PatchgramBadgeItem]
    private let badgeImageName: String
    /// Geometry for this strip. The icon size here is the one the layout settled on, which may
    /// be smaller than the size the caller asked for.
    public let layout: PatchgramBadgeStripLayout
    /// Tint for the built-in supporter mark and for the overflow counter.
    public let tintColor: UIColor
    public let placeholderColor: UIColor
    /// `nil` disables the sparkle effect (the "disable badge effect" setting).
    public let particleColor: UIColor?
    public let isVisibleForAnimations: Bool
    /// Receives the tapped badge **and its own view**, so a caller anchoring a tooltip points at
    /// the badge the user actually hit rather than at the strip as a whole.
    public let action: ((PatchgramBadgeItem, UIView) -> Void)?
    /// Invoked when the user taps the `+N` counter, so callers can open the full badge list.
    public let overflowAction: (() -> Void)?

    public init(
        source: PatchgramBadgeStripSource,
        items: [PatchgramBadgeItem],
        layout: PatchgramBadgeStripLayout,
        tintColor: UIColor,
        placeholderColor: UIColor,
        particleColor: UIColor?,
        isVisibleForAnimations: Bool,
        action: ((PatchgramBadgeItem, UIView) -> Void)? = nil,
        overflowAction: (() -> Void)? = nil
    ) {
        self.source = source
        self.items = items
        self.badgeImageName = "PatchgramVerificationBadge"
        self.layout = layout
        self.tintColor = tintColor
        self.placeholderColor = placeholderColor
        self.particleColor = particleColor
        self.isVisibleForAnimations = isVisibleForAnimations
        self.action = action
        self.overflowAction = overflowAction
    }

    public func withVisibleForAnimations(_ isVisibleForAnimations: Bool) -> PatchgramBadgeStripComponent {
        return PatchgramBadgeStripComponent(
            source: self.source,
            items: self.items,
            layout: self.layout,
            tintColor: self.tintColor,
            placeholderColor: self.placeholderColor,
            particleColor: self.particleColor,
            isVisibleForAnimations: isVisibleForAnimations,
            action: self.action,
            overflowAction: self.overflowAction
        )
    }

    public static func ==(lhs: PatchgramBadgeStripComponent, rhs: PatchgramBadgeStripComponent) -> Bool {
        if !lhs.source.isEquivalent(to: rhs.source) {
            return false
        }
        if lhs.badgeImageName != rhs.badgeImageName {
            return false
        }
        if lhs.items != rhs.items {
            return false
        }
        if lhs.layout != rhs.layout {
            return false
        }
        if !lhs.tintColor.isEqual(rhs.tintColor) {
            return false
        }
        if !lhs.placeholderColor.isEqual(rhs.placeholderColor) {
            return false
        }
        if let lhsParticleColor = lhs.particleColor, let rhsParticleColor = rhs.particleColor {
            if !lhsParticleColor.isEqual(rhsParticleColor) {
                return false
            }
        } else if (lhs.particleColor == nil) != (rhs.particleColor == nil) {
            return false
        }
        if lhs.isVisibleForAnimations != rhs.isVisibleForAnimations {
            return false
        }
        return true
    }

    public final class View: UIView {
        private let scrollView: UIScrollView
        private var iconViews: [String: ComponentView<Empty>] = [:]
        private var overflowView: PatchgramBadgeOverflowView?

        private var component: PatchgramBadgeStripComponent?

        public override init(frame: CGRect) {
            self.scrollView = UIScrollView()
            self.scrollView.showsHorizontalScrollIndicator = false
            self.scrollView.showsVerticalScrollIndicator = false
            self.scrollView.alwaysBounceHorizontal = false
            self.scrollView.alwaysBounceVertical = false
            self.scrollView.isScrollEnabled = false
            self.scrollView.clipsToBounds = true
            if #available(iOS 11.0, *) {
                self.scrollView.contentInsetAdjustmentBehavior = .never
            }

            super.init(frame: frame)

            self.addSubview(self.scrollView)
            self.isUserInteractionEnabled = false
        }

        required public init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func update(component: PatchgramBadgeStripComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            self.component = component

            let layout = component.layout

            // A tap target only exists when a call site asked for one, and a pan target only when
            // the strip actually scrolls; otherwise the strip stays transparent to touches so it
            // never steals the row's own tap or its swipe actions.
            self.isUserInteractionEnabled = component.action != nil || component.overflowAction != nil || layout.scrolls
            self.scrollView.isScrollEnabled = layout.scrolls

            let visibleItems = Array(component.items.prefix(layout.visibleCount))
            var validIds = Set<String>()
            var nextX: CGFloat = 0.0

            for item in visibleItems {
                validIds.insert(item.id)
                let iconView: ComponentView<Empty>
                if let current = self.iconViews[item.id] {
                    iconView = current
                } else {
                    iconView = ComponentView<Empty>()
                    self.iconViews[item.id] = iconView
                }

                let content: EmojiStatusComponent.Content
                if let customEmojiFileId = item.customEmojiFileId {
                    content = .animation(
                        content: .customEmoji(fileId: customEmojiFileId),
                        size: CGSize(width: 32.0, height: 32.0),
                        placeholderColor: component.placeholderColor,
                        themeColor: component.tintColor,
                        loopMode: .count(2)
                    )
                } else {
                    content = .image(image: PatchgramStaticBadgeImageCache.shared.image(color: component.tintColor, imageName: component.badgeImageName), tintColor: nil)
                }

                let action = component.action
                // The closure reads the view lazily: at this point the hosted view may not exist
                // yet, and the caller wants the view that was actually tapped.
                let iconSize = iconView.update(
                    transition: .immediate,
                    component: AnyComponent(EmojiStatusComponent(
                        postbox: component.source.postbox,
                        energyUsageSettings: component.source.energyUsageSettings,
                        resolveInlineStickers: component.source.resolveInlineStickers,
                        animationCache: component.source.animationCache,
                        animationRenderer: component.source.animationRenderer,
                        content: content,
                        particleColor: component.particleColor,
                        isVisibleForAnimations: component.isVisibleForAnimations,
                        action: action.map { action in
                            return { [weak iconView] in
                                guard let anchorView = iconView?.view else {
                                    return
                                }
                                action(item, anchorView)
                            }
                        }
                    )),
                    environment: {},
                    containerSize: layout.iconSize
                )

                let iconFrame = CGRect(
                    origin: CGPoint(x: nextX, y: floorToScreenPixels((layout.iconSize.height - iconSize.height) * 0.5)),
                    size: iconSize
                )
                if let view = iconView.view {
                    if view.superview == nil {
                        self.scrollView.addSubview(view)
                        view.frame = iconFrame
                    } else {
                        transition.setFrame(view: view, frame: iconFrame)
                    }
                }
                nextX += layout.iconSize.width + layout.spacing
            }

            for (id, iconView) in self.iconViews {
                if !validIds.contains(id) {
                    iconView.view?.removeFromSuperview()
                    self.iconViews.removeValue(forKey: id)
                }
            }

            if layout.overflowCount > 0 {
                let overflowView: PatchgramBadgeOverflowView
                if let current = self.overflowView {
                    overflowView = current
                } else {
                    overflowView = PatchgramBadgeOverflowView()
                    self.overflowView = overflowView
                    self.scrollView.addSubview(overflowView)
                }
                overflowView.update(count: layout.overflowCount, height: layout.overflowHeight, color: component.tintColor, style: layout.overflowStyle)
                overflowView.action = component.overflowAction
                // Centred on the badge row: the counter may be shorter than the badges beside it.
                let overflowFrame = CGRect(origin: CGPoint(x: nextX, y: floor((layout.iconSize.height - layout.overflowHeight) * 0.5)), size: CGSize(width: layout.overflowWidth, height: layout.overflowHeight))
                if overflowView.frame.isEmpty {
                    overflowView.frame = overflowFrame
                } else {
                    transition.setFrame(view: overflowView, frame: overflowFrame)
                }
            } else if let overflowView = self.overflowView {
                self.overflowView = nil
                overflowView.removeFromSuperview()
            }

            let contentWidth = max(layout.size.width, layout.contentWidth)
            self.scrollView.frame = CGRect(origin: CGPoint(), size: layout.size)
            self.scrollView.contentSize = CGSize(width: contentWidth, height: layout.size.height)
            if !layout.scrolls {
                self.scrollView.contentOffset = CGPoint()
            }

            return layout.size
        }
    }

    public func makeView() -> View {
        return View(frame: CGRect())
    }

    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}

/// The "+N" pill shown in place of the badges that did not fit.
/// How a strip marks the badges it could not draw.
public enum PatchgramBadgeOverflowStyle: Equatable {
    /// `+N` — says how many are missing. Wants room for two or three characters.
    case count
    /// A bare ellipsis. Narrower, and the right choice where the badges keep their full size and
    /// the strip simply runs out of row.
    case ellipsis
}

public final class PatchgramBadgeOverflowView: UIView {
    private let backgroundView: UIView
    private let label: UILabel

    var action: (() -> Void)?

    private var currentCount: Int?
    private var currentHeight: CGFloat?
    private var currentColor: UIColor?
    private var currentStyle: PatchgramBadgeOverflowStyle?

    public override init(frame: CGRect) {
        self.backgroundView = UIView()
        self.backgroundView.isUserInteractionEnabled = false
        self.label = UILabel()
        self.label.isUserInteractionEnabled = false
        self.label.textAlignment = .center

        super.init(frame: frame)

        self.addSubview(self.backgroundView)
        self.addSubview(self.label)
        self.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:))))
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func tapGesture(_ recognizer: UITapGestureRecognizer) {
        guard case .ended = recognizer.state else {
            return
        }
        self.action?()
    }

    private static func font(height: CGFloat) -> UIFont {
        return Font.semibold(max(8.0, floor(height * 0.62)))
    }

    public static func width(count: Int, height: CGFloat, style: PatchgramBadgeOverflowStyle = .count) -> CGFloat {
        let text = self.text(count: count, style: style)
        let textWidth = (text as NSString).size(withAttributes: [.font: PatchgramBadgeOverflowView.font(height: height)]).width
        return ceil(textWidth) + floor(height * 0.5)
    }

    private static func text(count: Int, style: PatchgramBadgeOverflowStyle) -> String {
        switch style {
        case .count:
            return "+\(count)"
        case .ellipsis:
            return "…"
        }
    }

    func update(count: Int, height: CGFloat, color: UIColor, style: PatchgramBadgeOverflowStyle = .count) {
        if self.currentCount == count, self.currentHeight == height, self.currentStyle == style, let currentColor = self.currentColor, currentColor.isEqual(color) {
            self.setNeedsLayout()
            return
        }
        self.currentCount = count
        self.currentHeight = height
        self.currentColor = color
        self.currentStyle = style

        self.label.attributedText = NSAttributedString(
            string: PatchgramBadgeOverflowView.text(count: count, style: style),
            attributes: [
                .font: PatchgramBadgeOverflowView.font(height: height),
                .foregroundColor: color
            ]
        )
        self.backgroundView.backgroundColor = color.withMultipliedAlpha(0.12)
        self.setNeedsLayout()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()

        self.backgroundView.frame = self.bounds
        self.backgroundView.layer.cornerRadius = self.bounds.height * 0.5
        self.label.frame = self.bounds
    }
}
