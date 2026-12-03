import Foundation
import UIKit
import Display

/// Pure geometry for one badge strip: which icon size makes the set fit, how many badges are
/// drawn, how wide the run is and how wide the window onto it is.
///
/// There are two ways a strip copes with more badges than there is room for:
///
/// - **Scrolling** (`allowsScrolling`): the badges keep their full size and the strip becomes a
///   window the user can pan. The profile does not use it — there the *whole title row* scrolls,
///   name included, and a strip scrolling inside it would fight that drag.
/// - **Shrinking**, everywhere else: the icons scale down uniformly until the set fits, and only
///   once they would go below `minimumIconScale` — where they stop being recognisable — does the
///   tail collapse into a trailing `+N` counter. List rows cannot scroll, because a horizontal
///   pan there belongs to the row's own swipe actions.
public struct PatchgramBadgeStripLayout: Equatable {
    /// Size each badge is actually drawn at, at or below the requested size.
    public let iconSize: CGSize
    public let spacing: CGFloat
    public let visibleCount: Int
    public let overflowCount: Int
    public let overflowWidth: CGFloat
    /// Height of the trailing counter. Its own, because a surface can keep its badges at full size
    /// and still want the counter to read as a small chip beside them rather than a fourth badge.
    public let overflowHeight: CGFloat
    /// How the undrawn tail is marked.
    public let overflowStyle: PatchgramBadgeOverflowStyle
    /// The window: what the strip occupies in its caller's layout.
    public let size: CGSize
    /// The full run of badges. Wider than `size` exactly when the strip scrolls.
    public let contentWidth: CGFloat

    public var scrolls: Bool {
        return self.contentWidth > self.size.width + 0.5
    }

    private init(iconSize: CGSize, spacing: CGFloat, visibleCount: Int, overflowCount: Int, overflowWidth: CGFloat, overflowHeight: CGFloat? = nil, size: CGSize, contentWidth: CGFloat? = nil, overflowStyle: PatchgramBadgeOverflowStyle = .count) {
        self.overflowStyle = overflowStyle
        self.iconSize = iconSize
        self.spacing = spacing
        self.visibleCount = visibleCount
        self.overflowCount = overflowCount
        self.overflowWidth = overflowWidth
        self.overflowHeight = overflowHeight ?? iconSize.height
        self.size = size
        self.contentWidth = contentWidth ?? size.width
    }

    /// - Parameter minimumIconScale: how far the icons may be scaled down before the strip stops
    ///   shrinking and starts counting. `1.0` disables shrinking entirely.
    /// - Parameter allowsScrolling: keep the badges at full size and let the strip scroll instead.
    /// - Parameter overflowScale: the counter's height as a fraction of the drawn badge height.
    ///   `1.0` makes it as tall as a badge; smaller keeps it a chip when the badges stay full size.
    public init(
        itemCount: Int,
        iconSize: CGSize,
        spacing: CGFloat,
        availableWidth: CGFloat,
        minimumIconScale: CGFloat = 0.62,
        allowsScrolling: Bool = false,
        overflowStyle: PatchgramBadgeOverflowStyle = .count,
        overflowScale: CGFloat = 1.0
    ) {
        guard itemCount > 0, iconSize.width > 0.0, availableWidth > 0.0 else {
            self.init(iconSize: iconSize, spacing: spacing, visibleCount: 0, overflowCount: 0, overflowWidth: 0.0, size: CGSize(), overflowStyle: overflowStyle)
            return
        }

        func runWidth(_ count: Int, _ width: CGFloat, _ gap: CGFloat) -> CGFloat {
            guard count > 0 else {
                return 0.0
            }
            return CGFloat(count) * width + CGFloat(count - 1) * gap
        }

        // 1. Everything at full size.
        if runWidth(itemCount, iconSize.width, spacing) <= availableWidth {
            self.init(
                iconSize: iconSize,
                spacing: spacing,
                visibleCount: itemCount,
                overflowCount: 0,
                overflowWidth: 0.0,
                size: CGSize(width: runWidth(itemCount, iconSize.width, spacing), height: iconSize.height),
                overflowStyle: overflowStyle
            )
            return
        }

        // 2. On a surface that can scroll, keep full size and hand back a narrower window.
        if allowsScrolling {
            self.init(
                iconSize: iconSize,
                spacing: spacing,
                visibleCount: itemCount,
                overflowCount: 0,
                overflowWidth: 0.0,
                size: CGSize(width: availableWidth, height: iconSize.height),
                contentWidth: runWidth(itemCount, iconSize.width, spacing),
                overflowStyle: overflowStyle
            )
            return
        }

        // 3. Shrink to fit. The gap shrinks with the icons so a dense strip does not end up
        //    mostly whitespace, and the width is floored to a whole point to avoid a sub-pixel
        //    overhang on the last badge.
        let minimumIconWidth = max(8.0, floor(iconSize.width * max(0.0, min(1.0, minimumIconScale))))
        let scaledSpacing = max(1.0, floor(spacing * 0.5))
        let fittedWidth = floor((availableWidth - CGFloat(itemCount - 1) * scaledSpacing) / CGFloat(itemCount))
        if fittedWidth >= minimumIconWidth {
            let scaledIconSize = CGSize(width: fittedWidth, height: floor(iconSize.height * fittedWidth / iconSize.width))
            self.init(
                iconSize: scaledIconSize,
                spacing: scaledSpacing,
                visibleCount: itemCount,
                overflowCount: 0,
                overflowWidth: 0.0,
                size: CGSize(width: runWidth(itemCount, scaledIconSize.width, scaledSpacing), height: scaledIconSize.height),
                overflowStyle: overflowStyle
            )
            return
        }

        // 4. Too many to stay legible: draw as many as fit at the smallest allowed size and
        //    count the rest.
        let countedIconSize = CGSize(width: minimumIconWidth, height: floor(iconSize.height * minimumIconWidth / iconSize.width))
        let counterHeight = max(8.0, floor(countedIconSize.height * max(0.0, min(1.0, overflowScale))))
        var candidate = itemCount - 1
        while candidate >= 0 {
            let hidden = itemCount - candidate
            let counterWidth = PatchgramBadgeOverflowView.width(count: hidden, height: counterHeight, style: overflowStyle)
            let total = runWidth(candidate, countedIconSize.width, scaledSpacing) + (candidate > 0 ? scaledSpacing : 0.0) + counterWidth
            if total <= availableWidth {
                self.init(
                    iconSize: countedIconSize,
                    spacing: scaledSpacing,
                    visibleCount: candidate,
                    overflowCount: hidden,
                    overflowWidth: counterWidth,
                    overflowHeight: counterHeight,
                    size: CGSize(width: total, height: countedIconSize.height),
                    overflowStyle: overflowStyle
                )
                return
            }
            candidate -= 1
        }

        // Not even a bare counter fits — draw nothing rather than overflow the row.
        self.init(iconSize: iconSize, spacing: spacing, visibleCount: 0, overflowCount: 0, overflowWidth: 0.0, size: CGSize(), overflowStyle: overflowStyle)
    }
}
