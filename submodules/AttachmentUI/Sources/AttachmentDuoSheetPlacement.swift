import Foundation
import UIKit
import Display

/// Where the attachment sheet stands on iPhone Duo and how its top corners are shaped, so they follow the display's
/// own corners. The sheet's edges run to the screen's edges as on any phone; only its top corners change.
///
/// - Folded portrait: the cover screen's corners differ, nearly square on the hinge side and large outside. Each top
///   corner follows its own display corner (`attachmentSheetCornerRadius`): small on the hinge side, a large curve
///   inside the outer display corner on the other, so it stays on screen.
/// - Unfolded landscape: a phone's landscape sheet starts at the screen's top with square corners, which the display's
///   55pt corners cut off. The sheet starts `topGap` below the top instead, its top corners inside the display's.
///
/// Nil on every other device and posture, where the sheet lays out as before.
struct AttachmentDuoSheetPlacement: Equatable {
    /// How far below the screen's top the unfolded landscape sheet starts.
    static let topGap: CGFloat = 10.0

    /// The sheet's distance from each screen edge.
    var insets: UIEdgeInsets
    /// The sheet's corner radii.
    var cornerRadii: CornerRadii
}

/// The radius of a sheet corner `gap` below a display corner of `displayRadius`, its side flush with the display's
/// edge (`displayFollowingSheetCornerRadius`).
func attachmentSheetCornerRadius(displayRadius: CGFloat, gap: CGFloat) -> CGFloat {
    return displayFollowingSheetCornerRadius(displayRadius: displayRadius, gap: gap)
}

/// `sheetTopGap` is how far below the screen's top the sheet's top edge sits in portrait (the container's top inset,
/// plus the 2pt it is drawn in by).
func attachmentDuoSheetPlacement(size: CGSize, deviceMetrics: DeviceMetrics, screenCornerRadii: CornerRadii, sheetTopGap: CGFloat) -> AttachmentDuoSheetPlacement? {
    guard case .iPhoneDuo = deviceMetrics else {
        return nil
    }
    let isLandscape = size.width > size.height
    if isLandscape {
        guard deviceMetrics.isIPhoneDuoInnerScreen(size: size) else {
            return nil
        }
        let topGap = AttachmentDuoSheetPlacement.topGap
        let cornerRadii = CornerRadii(
            topLeft: attachmentSheetCornerRadius(displayRadius: screenCornerRadii.topLeft, gap: topGap),
            topRight: attachmentSheetCornerRadius(displayRadius: screenCornerRadii.topRight, gap: topGap),
            bottomLeft: max(0.0, screenCornerRadii.bottomLeft - 2.0),
            bottomRight: max(0.0, screenCornerRadii.bottomRight - 2.0)
        )
        return AttachmentDuoSheetPlacement(insets: UIEdgeInsets(top: topGap, left: 0.0, bottom: 0.0, right: 0.0), cornerRadii: cornerRadii)
    }
    if screenCornerRadii.isUniform {
        return nil
    }
    let cornerRadii = CornerRadii(
        topLeft: attachmentSheetCornerRadius(displayRadius: screenCornerRadii.topLeft, gap: sheetTopGap),
        topRight: attachmentSheetCornerRadius(displayRadius: screenCornerRadii.topRight, gap: sheetTopGap),
        bottomLeft: max(0.0, screenCornerRadii.bottomLeft - 2.0),
        bottomRight: max(0.0, screenCornerRadii.bottomRight - 2.0)
    )
    return AttachmentDuoSheetPlacement(insets: .zero, cornerRadii: cornerRadii)
}

/// `layout` for the sheet standing `insets` inside it: the size, the insets and the reserved corners in the sheet's
/// coordinates (a corner block keeps the part that reaches into the sheet).
func attachmentLayout(_ layout: ContainerViewLayout, insideSheetInsets insets: UIEdgeInsets) -> ContainerViewLayout {
    if insets == .zero {
        return layout
    }
    func reduced(_ value: UIEdgeInsets) -> UIEdgeInsets {
        return UIEdgeInsets(top: max(0.0, value.top - insets.top), left: max(0.0, value.left - insets.left), bottom: max(0.0, value.bottom - insets.bottom), right: max(0.0, value.right - insets.right))
    }
    func block(_ size: CGSize?, horizontal: CGFloat, vertical: CGFloat) -> CGSize? {
        guard let size else {
            return nil
        }
        let result = CGSize(width: size.width - horizontal, height: size.height - vertical)
        return result.width > 0.0 && result.height > 0.0 ? result : nil
    }
    var result = layout
    result.size = CGSize(width: max(0.0, layout.size.width - insets.left - insets.right), height: max(0.0, layout.size.height - insets.top - insets.bottom))
    result.safeInsets = reduced(layout.safeInsets)
    result.intrinsicInsets = reduced(layout.intrinsicInsets)
    result.reservedCorners = ContainerViewLayoutCorners(
        topLeft: block(layout.reservedCorners.topLeft, horizontal: insets.left, vertical: insets.top),
        topRight: block(layout.reservedCorners.topRight, horizontal: insets.right, vertical: insets.top),
        bottomLeft: block(layout.reservedCorners.bottomLeft, horizontal: insets.left, vertical: insets.bottom),
        bottomRight: block(layout.reservedCorners.bottomRight, horizontal: insets.right, vertical: insets.bottom)
    )
    result.division = layout.division?.offsetBy(dx: -insets.left, dy: -insets.top)
    result.statusBarHeight = layout.statusBarHeight.flatMap { $0 > insets.top ? $0 - insets.top : nil }
    result.inputHeight = layout.inputHeight.map { max(0.0, $0 - insets.bottom) }
    return result
}
