import Foundation
import UIKit
import Display
import ComponentFlow
import AccountContext
import TelegramCore

/// How a name row's width is split between the badges on either side of the name and the name
/// itself.
///
/// The name is the priority: badges are only ever given the width left over once the name has
/// its natural width, and when they cannot all fit, the strips collapse to a `+N` counter
/// rather than the name being squeezed below `minimumTitleWidth`.
public struct PatchgramBadgeStripAllocation {
    public let left: PatchgramBadgeStripLayout
    public let right: PatchgramBadgeStripLayout
    /// Width the caller should measure the name against.
    public let titleWidth: CGFloat
    /// Horizontal room the left strip occupies including its gap to the name — i.e. how far
    /// the name must be pushed right. Zero when there are no left badges.
    public let leftInset: CGFloat
    /// Same for the trailing side.
    public let rightInset: CGFloat

    public static func make(
        availableWidth: CGFloat,
        naturalTitleWidth: CGFloat,
        leftItemCount: Int,
        rightItemCount: Int,
        iconSize: CGSize,
        spacing: CGFloat = 2.0,
        padding: CGFloat = 3.0,
        minimumTitleWidth: CGFloat = 40.0,
        minimumIconScale: CGFloat = 0.62
    ) -> PatchgramBadgeStripAllocation {
        let fullWidth = max(0.0, availableWidth)

        func layout(_ count: Int, _ width: CGFloat) -> PatchgramBadgeStripLayout {
            return PatchgramBadgeStripLayout(itemCount: count, iconSize: iconSize, spacing: spacing, availableWidth: max(0.0, width), minimumIconScale: minimumIconScale)
        }
        func inset(_ value: PatchgramBadgeStripLayout) -> CGFloat {
            return value.size.width > 0.0 ? value.size.width + padding : 0.0
        }

        var leftLayout = layout(leftItemCount, fullWidth)
        var rightLayout = layout(rightItemCount, fullWidth)

        if inset(leftLayout) + inset(rightLayout) + naturalTitleWidth <= fullWidth {
            return PatchgramBadgeStripAllocation(
                left: leftLayout,
                right: rightLayout,
                titleWidth: max(0.0, fullWidth - inset(leftLayout) - inset(rightLayout)),
                leftInset: inset(leftLayout),
                rightInset: inset(rightLayout)
            )
        }

        // The badges do not all fit. Hand them whatever is left once the name is guaranteed
        // either its natural width, 45% of the row, or `minimumTitleWidth` — whichever applies.
        let reservedTitleWidth = max(minimumTitleWidth, min(naturalTitleWidth, fullWidth * 0.45))
        let badgeBudget = max(0.0, fullWidth - reservedTitleWidth)
        let naturalTotal = inset(leftLayout) + inset(rightLayout)
        let leftBudget: CGFloat
        if naturalTotal > 0.0 {
            leftBudget = floor(badgeBudget * inset(leftLayout) / naturalTotal)
        } else {
            leftBudget = 0.0
        }
        let rightBudget = badgeBudget - leftBudget

        leftLayout = layout(leftItemCount, leftBudget - padding)
        rightLayout = layout(rightItemCount, rightBudget - padding)

        return PatchgramBadgeStripAllocation(
            left: leftLayout,
            right: rightLayout,
            titleWidth: max(0.0, fullWidth - inset(leftLayout) - inset(rightLayout)),
            leftInset: inset(leftLayout),
            rightInset: inset(rightLayout)
        )
    }
}

/// Owns one badge strip on behalf of a name-rendering surface.
///
/// Every such surface does the same four things — reuse the hosted view, update it, vertically
/// centre it on the name's baseline box, and drop it when the peer has no badges on that side —
/// so they all hold one of these instead of hand-rolling it. The last component is retained so
/// list nodes can refresh only `isVisibleForAnimations` when a row scrolls in or out of view.
public final class PatchgramBadgeStripHolder {
    private var view: ComponentView<Empty>?
    private var component: PatchgramBadgeStripComponent?

    public init() {
    }

    /// The hosted view, for surfaces that reposition their icon run outside a layout pass
    /// (a swipe-to-reveal offset, for one).
    public var hostView: UIView? {
        return self.view?.view
    }

    /// Lays the strip out at `originX`, vertically centred on `centerY`. Returns the drawn
    /// width, or `0` when the strip has nothing to show (in which case its view is released).
    @discardableResult
    public func update(
        parent: UIView,
        source: PatchgramBadgeStripSource,
        items: [PatchgramBadgeItem],
        layout: PatchgramBadgeStripLayout,
        tintColor: UIColor,
        placeholderColor: UIColor,
        particleColor: UIColor?,
        isVisibleForAnimations: Bool,
        originX: CGFloat,
        centerY: CGFloat,
        action: ((PatchgramBadgeItem, UIView) -> Void)? = nil,
        transition: ComponentTransition
    ) -> CGFloat {
        guard !items.isEmpty, layout.size.width > 0.0 else {
            self.view?.view?.removeFromSuperview()
            self.view = nil
            self.component = nil
            return 0.0
        }

        let strip: ComponentView<Empty>
        var isNew = false
        if let current = self.view {
            strip = current
        } else {
            strip = ComponentView<Empty>()
            self.view = strip
            isNew = true
        }

        let component = PatchgramBadgeStripComponent(
            source: source,
            items: items,
            layout: layout,
            tintColor: tintColor,
            placeholderColor: placeholderColor,
            particleColor: particleColor,
            isVisibleForAnimations: isVisibleForAnimations,
            action: action
        )
        self.component = component

        let stripSize = strip.update(
            transition: .immediate,
            component: AnyComponent(component),
            environment: {},
            containerSize: layout.size
        )
        let stripFrame = CGRect(
            origin: CGPoint(x: originX, y: floorToScreenPixels(centerY - stripSize.height * 0.5)),
            size: stripSize
        )
        if let stripView = strip.view {
            if stripView.superview == nil {
                parent.addSubview(stripView)
            }
            if isNew {
                stripView.frame = stripFrame
            } else {
                transition.setFrame(view: stripView, frame: stripFrame)
            }
        }
        return stripSize.width
    }

    /// Drops the strip's view. Same effect as an update with no items, without needing a source
    /// or colours to hand.
    public func clear() {
        self.view?.view?.removeFromSuperview()
        self.view = nil
        self.component = nil
    }

    /// Re-runs the last layout with a new animation-visibility flag, leaving geometry alone.
    public func updateVisibleForAnimations(_ isVisibleForAnimations: Bool) {
        guard let strip = self.view, let component = self.component, let stripView = strip.view else {
            return
        }
        let updated = component.withVisibleForAnimations(isVisibleForAnimations)
        self.component = updated
        let _ = strip.update(
            transition: .immediate,
            component: AnyComponent(updated),
            environment: {},
            containerSize: stripView.bounds.size
        )
    }
}

public extension PatchgramVerification {
    /// Badges for one side, or an empty array when the local "hide my badge" setting applies.
    func badgeItems(placement: PatchgramBadgePlacement, isHidden: Bool = false) -> [PatchgramBadgeItem] {
        guard !isHidden else {
            return []
        }
        return self.items.filter { $0.placement == placement }
    }
}
