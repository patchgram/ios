import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import BundleIconComponent
import MultilineTextComponent
import GlassBarButtonComponent
import PatchgramDesignCore

/// The invite link sheets (`InviteLinkInviteController`, `InviteLinkViewController`) are node-based
/// sheets that predate `SheetComponent`. Under Liquid Glass they take its `.glass` shape: floating
/// 6pt off the sides and the bottom in portrait, 38pt top corners, bottom corners following the
/// screen's. Old Design keeps their original full-width sheet untouched.
struct InviteLinkGlassSheet {
    static let topCornerRadius: CGFloat = 38.0
    static let buttonSize: CGFloat = 44.0
    static let buttonInset: CGFloat = 16.0

    static var isEnabled: Bool {
        return !PatchgramDesign.isLegacyDesignEnabled
    }

    /// The sheet's frame in the controller node; the content is clipped to it.
    static func frame(layout: ContainerViewLayout) -> CGRect {
        let inset: CGFloat = layout.size.width < layout.size.height ? 6.0 : 0.0
        return CGRect(x: inset, y: 0.0, width: layout.size.width - inset * 2.0, height: layout.size.height - inset)
    }

    static func bottomCornerRadius(layout: ContainerViewLayout) -> CGFloat {
        return max(24.0, layout.deviceMetrics.screenCornerRadius) - 2.0
    }

    static func closeButton(theme: PresentationTheme, action: @escaping () -> Void) -> GlassBarButtonComponent {
        return GlassBarButtonComponent(
            size: CGSize(width: InviteLinkGlassSheet.buttonSize, height: InviteLinkGlassSheet.buttonSize),
            backgroundColor: nil,
            isDark: theme.overallDarkAppearance,
            state: .glass,
            component: AnyComponentWithIdentity(id: "close", component: AnyComponent(
                BundleIconComponent(
                    name: "Navigation/Close",
                    tintColor: theme.chat.inputPanel.panelControlColor
                )
            )),
            action: { _ in
                action()
            }
        )
    }

    static func textButton(theme: PresentationTheme, title: String, action: @escaping () -> Void) -> GlassBarButtonComponent {
        return GlassBarButtonComponent(
            size: nil,
            backgroundColor: nil,
            isDark: theme.overallDarkAppearance,
            state: .glass,
            component: AnyComponentWithIdentity(id: "label", component: AnyComponent(MultilineTextComponent(
                text: .plain(NSAttributedString(string: title, font: Font.regular(17.0), textColor: theme.chat.inputPanel.panelControlColor))
            ))),
            action: { _ in
                action()
            }
        )
    }
}

extension ComponentView where EnvironmentType == Empty {
    /// Lays a glass bar button out at `origin` (or, with `trailingX`, ending there) inside `parent`.
    @discardableResult
    func updateInviteLinkGlassButton(_ component: GlassBarButtonComponent, in parent: UIView, origin: CGPoint, trailingX: CGFloat? = nil, transition: ContainedViewLayoutTransition) -> CGRect {
        let size = self.update(
            transition: .immediate,
            component: AnyComponent(component),
            environment: {},
            containerSize: CGSize(width: 200.0, height: InviteLinkGlassSheet.buttonSize)
        )
        var frame = CGRect(origin: origin, size: size)
        if let trailingX {
            frame.origin.x = trailingX - size.width
        }
        if let view = self.view {
            if view.superview == nil {
                parent.addSubview(view)
            }
            transition.updateFrame(view: view, frame: frame)
        }
        return frame
    }
}
