import Foundation
import UIKit
import ComponentFlow
import GlassBackgroundComponent

/// The New Design glass behind the profile header's music and balance pills: the same material
/// as the round header buttons (`patchgramProfileButtonGlassTint`). Unlike
/// `GlassBackgroundComponent`, which needs its size up front, it fills the size it is given, so it
/// can be a `PlainButtonComponent` background, which is laid out only once the content is measured.
final class PeerInfoHeaderGlassPillBackground: Component {
    let isDark: Bool

    init(isDark: Bool) {
        self.isDark = isDark
    }

    static func ==(lhs: PeerInfoHeaderGlassPillBackground, rhs: PeerInfoHeaderGlassPillBackground) -> Bool {
        return lhs.isDark == rhs.isDark
    }

    final class View: UIView {
        private let glassView: GlassBackgroundView

        override init(frame: CGRect) {
            self.glassView = GlassBackgroundView()
            self.glassView.isUserInteractionEnabled = false

            super.init(frame: frame)

            self.isUserInteractionEnabled = false
            self.addSubview(self.glassView)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func update(component: PeerInfoHeaderGlassPillBackground, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            // The glass renderer needs a non-degenerate size.
            let size = CGSize(width: max(1.0, availableSize.width), height: max(1.0, availableSize.height))
            transition.setFrame(view: self.glassView, frame: CGRect(origin: CGPoint(), size: size))
            self.glassView.update(size: size, cornerRadius: size.height * 0.5, isDark: component.isDark, tintColor: patchgramProfileButtonGlassTint(isDark: component.isDark), isInteractive: false, transition: transition)
            return availableSize
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}
