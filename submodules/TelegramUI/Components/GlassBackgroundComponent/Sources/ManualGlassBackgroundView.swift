import UIKit
import SwiftUI
import UIKitRuntimeUtils

@available(iOS 26.0, *)
private struct ManualGlassContent: View {
    let size: CGSize
    let corners: GlassBackgroundView.CornerRadii
    let isDark: Bool
    let tint: GlassBackgroundView.TintColor
    let level: CGFloat
    let isInteractive: Bool

    private var material: Glass {
        switch tint.kind {
        case .panel:
            return .regular.tint(Color(UIColor(white: 1.0, alpha: isDark ? 0.025 : 0.1)))
        case .untinted:
            return .regular
        case .clear:
            return .clear.tint(isDark ? Color(UIColor(white: 0.0, alpha: 0.28)) : nil)
        case let .custom(style, color):
            switch style {
            case .default:
                return .regular.tint(Color(color))
            case .clear:
                return .clear.tint(Color(color))
            }
        }
    }

    var body: some View {
        Color.clear
            .frame(width: size.width, height: size.height)
            .glassEffect(material.interactive(isInteractive), in: UnevenRoundedRectangle(
                topLeadingRadius: corners.topLeft,
                bottomLeadingRadius: corners.bottomLeft,
                bottomTrailingRadius: corners.bottomRight,
                topTrailingRadius: corners.topRight
            ))
            .transformEnvironment(\.self) { environment in
                // This mutates only the render's own EnvironmentValues. UIKit's
                // UIGlassEffect ignores diffusion; SwiftUI's native material uses it.
                withUnsafeMutablePointer(to: &environment) { pointer in
                    _ = PatchgramSetGlassDiffusion(pointer, Float(level))
                }
            }
            .environment(\.colorScheme, isDark ? .dark : .light)
            .environment(\.layoutDirection, .leftToRight)
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}

@available(iOS 26.0, *)
private final class ManualGlassHostingView: _UIHostingView<ManualGlassContent> {
    override var safeAreaInsets: UIEdgeInsets { .zero }
}

/// A background only: existing UIKit labels, buttons and gradients keep their original
/// hierarchy and opacity. A hosting view is used directly, without a child controller.
final class ManualGlassBackgroundView: UIView {
    private var hostingView: UIView?
    private var configuration: Configuration?

    private struct Configuration: Equatable {
        let size: CGSize
        let corners: GlassBackgroundView.CornerRadii
        let isDark: Bool
        let tint: GlassBackgroundView.TintColor
        let level: CGFloat
        let isInteractive: Bool
    }

    func update(size: CGSize, corners: GlassBackgroundView.CornerRadii, isDark: Bool, tint: GlassBackgroundView.TintColor, level: CGFloat, isInteractive: Bool) {
        guard #available(iOS 26.0, *) else { return }
        let configuration = Configuration(size: size, corners: corners, isDark: isDark, tint: tint, level: level, isInteractive: isInteractive)
        guard self.configuration != configuration else { return }
        self.configuration = configuration
        let content = ManualGlassContent(size: size, corners: corners, isDark: isDark, tint: tint, level: level, isInteractive: isInteractive)
        let host: ManualGlassHostingView
        if let current = self.hostingView as? ManualGlassHostingView {
            host = current
            host.rootView = content
        } else {
            host = ManualGlassHostingView(rootView: content)
            host.backgroundColor = .clear
            host.isOpaque = false
            host.isUserInteractionEnabled = false
            host.accessibilityElementsHidden = true
            host.clipsToBounds = false
            self.hostingView = host
            self.addSubview(host)
        }
        host.frame = CGRect(origin: .zero, size: size)
    }
}
