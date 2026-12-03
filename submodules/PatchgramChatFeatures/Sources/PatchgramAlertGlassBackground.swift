import Foundation
import UIKit
import Display
import ComponentFlow
import GlassBackgroundComponent

// Patchgram: hands the app's glass down to the alert stack.
//
// `Display` draws the alerts and cannot import `GlassBackgroundComponent`, which is built on top of
// it. So the app registers its implementation once at startup and every alert asking for glass gets
// the same surface as the rest of the interface — the system's material from iOS 26, and the app's
// own drawing below it, which is the whole point of going through here rather than asking UIKit.
private final class PatchgramAlertGlassBackgroundView: UIView, AlertGlassBackgroundView {
    private let glassView = GlassBackgroundView()

    override init(frame: CGRect) {
        super.init(frame: frame)

        self.isUserInteractionEnabled = false
        self.addSubview(self.glassView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateAlertGlassBackground(size: CGSize, cornerRadius: CGFloat, isDark: Bool, transition: ContainedViewLayoutTransition) {
        self.glassView.frame = CGRect(origin: CGPoint(), size: size)
        self.glassView.update(size: size, cornerRadius: cornerRadius, isDark: isDark, tintColor: .init(kind: .panel), isInteractive: false, transition: ComponentTransition(transition))
    }
}

public func patchgramSetupAlertGlassBackground() {
    alertGlassBackgroundProvider = {
        return PatchgramAlertGlassBackgroundView(frame: CGRect())
    }
}
