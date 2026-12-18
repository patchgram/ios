import Foundation
import UIKit
import ComponentFlow
import AppBundle

/// The close button of a minimized app's header (the collapsed mini app or browser above the tab bar), for the design
/// that is on when it is laid out.
///
/// The minimized container outlives an Old Design switch: the app rebuilds its root controller and hands the same
/// container to the new one, and before that the old root restyles itself in place. So one header is laid out in both
/// designs, and its `ComponentView`s keep the view they made first. A `ComponentView` never replaces that view when the
/// component's type changes, it force-casts it (`Component._update`), so the content must be the same component type in
/// both designs, or the first layout after the switch traps. Both designs therefore draw an `Image`: Old Design the
/// 12.0 close icon at its own size, the glass design the 14 pt cross the header draws itself.
struct MinimizedHeaderCloseButton {
    let content: AnyComponent<Empty>
    let side: CGFloat

    // Made once, so an unchanged layout finds the same image and skips the button's update.
    private static let legacyIcon: UIImage? = UIImage(bundleImageName: "Instant View/Close")?.withRenderingMode(.alwaysTemplate)

    init(isLegacyDesign: Bool, glassIcon: UIImage?, tintColor: UIColor) {
        if isLegacyDesign {
            let icon = MinimizedHeaderCloseButton.legacyIcon
            self.content = AnyComponent(Image(image: icon, tintColor: tintColor, size: icon?.size ?? CGSize(width: 24.0, height: 24.0)))
            self.side = 44.0
        } else {
            self.content = AnyComponent(Image(image: glassIcon, tintColor: tintColor, size: CGSize(width: 14.0, height: 14.0)))
            self.side = 56.0
        }
    }
}
