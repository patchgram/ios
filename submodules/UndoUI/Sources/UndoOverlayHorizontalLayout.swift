import Foundation
import UIKit
import Display

/// The horizontal metrics of an undo overlay's panel: `panelX` in the container, the rest in the panel.
struct UndoOverlayHorizontalLayout: Equatable {
    /// Added on each side of the band between the safe insets; also the extra gap the text keeps before the button.
    var sideMargin: CGFloat
    var panelX: CGFloat
    var panelWidth: CGFloat
    /// The width the panel's trailing content (the undo button) is laid out against, from the panel's leading edge:
    /// the panel's, except a narrow panel's, which keeps the band's.
    var contentWidth: CGFloat
    /// The title's and text's maximum width, starting at `leadingInset`.
    var textMaxWidth: CGFloat
}

func undoOverlayHorizontalLayout(width: CGFloat, safeInsets: UIEdgeInsets, intrinsicInsets: UIEdgeInsets, metrics: LayoutMetrics, margin: CGFloat, leadingInset: CGFloat, trailingInset: CGFloat, buttonWidth: CGFloat?, isNarrow: Bool) -> UndoOverlayHorizontalLayout {
    // The presenting context's left inset widens the margin on both sides, less iPhone Duo's side strip (the
    // difference of the side safe insets). A chat hands its children its history list's side insets, which hold the
    // safe insets with left and right swapped, so its left inset is the strip, which `safeInsets` already keep clear
    // of; counting it again left no width for the text. With equal side insets this is `margin + intrinsicInsets.left`.
    let strip = abs(safeInsets.right - safeInsets.left)
    // Patchgram: beside a side strip the context's left inset is not counted at all. Our chat hands its
    // presentation context a left inset larger than the strip on the Duo, which still narrowed the panel and, with
    // the band-derived text width, wrapped "Stickers removed" one letter per line. The safe insets already keep the
    // panel clear of the strip, which is what the Duo cases expect (`panelX == safeInsets.left + margin`).
    let sideMargin = strip > 0.0 ? margin : margin + max(0.0, intrinsicInsets.left)

    let buttonMinX: CGFloat
    if let buttonWidth {
        buttonMinX = width - safeInsets.right - trailingInset - buttonWidth - sideMargin * 2.0
    } else {
        buttonMinX = width - safeInsets.right - trailingInset
    }
    var textMaxWidth = buttonMinX - 8.0 - leadingInset - safeInsets.left - sideMargin

    let bandWidth = width - sideMargin * 2.0 - safeInsets.left - safeInsets.right
    if isNarrow {
        let panelWidth: CGFloat = 210.0
        // Centered in the band between the side safe insets (iPhone Duo's side strip); with equal insets this is
        // the full width's center.
        let panelX = floorToScreenPixels(safeInsets.left + (width - safeInsets.left - safeInsets.right - panelWidth) / 2.0)
        textMaxWidth = undoOverlayPanelTextMaxWidth(panelWidth: panelWidth, margin: margin, leadingInset: leadingInset, trailingInset: trailingInset, buttonWidth: buttonWidth)
        return UndoOverlayHorizontalLayout(sideMargin: sideMargin, panelX: panelX, panelWidth: panelWidth, contentWidth: bandWidth, textMaxWidth: textMaxWidth)
    }

    // Narrower on a regular-width layout, centred on the band; the text gives up what the panel did.
    let panelFrame = toastFrame(CGRect(x: safeInsets.left + sideMargin, y: 0.0, width: bandWidth, height: 0.0), metrics: metrics)
    textMaxWidth -= bandWidth - panelFrame.width
    // Patchgram: measured against the panel itself. Derived from the band, the text width also lost (or, with no
    // button, gained) the context's side margin, which on iPhone Duo includes the chat side list's column: the text
    // overflowed a capped panel, and beside the undo button it was left one letter wide.
    textMaxWidth = undoOverlayPanelTextMaxWidth(panelWidth: panelFrame.width, margin: margin, leadingInset: leadingInset, trailingInset: trailingInset, buttonWidth: buttonWidth)

    return UndoOverlayHorizontalLayout(sideMargin: sideMargin, panelX: panelFrame.minX, panelWidth: panelFrame.width, contentWidth: panelFrame.width, textMaxWidth: textMaxWidth)
}


/// The text's maximum width inside a panel `panelWidth` wide: it ends `margin` short of the panel's trailing edge, or,
/// beside the undo button, 8pt plus `margin` short of the button.
func undoOverlayPanelTextMaxWidth(panelWidth: CGFloat, margin: CGFloat, leadingInset: CGFloat, trailingInset: CGFloat, buttonWidth: CGFloat?) -> CGFloat {
    if let buttonWidth {
        return max(0.0, panelWidth - leadingInset - trailingInset - buttonWidth - 8.0 - margin)
    } else {
        return max(0.0, panelWidth - leadingInset - margin)
    }
}
