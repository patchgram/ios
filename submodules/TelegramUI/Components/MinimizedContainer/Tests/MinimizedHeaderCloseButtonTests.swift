import XCTest
import UIKit
import ComponentFlow
import PlainButtonComponent
@testable import MinimizedContainer

/// A minimized app's header outlives an Old Design switch and is laid out in both designs by the same
/// `ComponentView`s, which force-cast the view they made first (`Component._update`). Build 118 crashed there: the close
/// button's content was a `BundleIconComponent` in Old Design and an `Image` in the glass design.
final class MinimizedHeaderCloseButtonTests: XCTestCase {
    private let glassIcon = UIGraphicsImageRenderer(size: CGSize(width: 14.0, height: 14.0)).image { _ in }

    private func closeButton(isLegacyDesign: Bool) -> MinimizedHeaderCloseButton {
        return MinimizedHeaderCloseButton(isLegacyDesign: isLegacyDesign, glassIcon: self.glassIcon, tintColor: .white)
    }

    func testContentIsTheSameComponentTypeInBothDesigns() {
        let legacy = self.closeButton(isLegacyDesign: true).content.wrapped
        let glass = self.closeButton(isLegacyDesign: false).content.wrapped
        XCTAssertEqual(ObjectIdentifier(type(of: legacy)), ObjectIdentifier(type(of: glass)), "\(type(of: legacy)) vs \(type(of: glass))")
    }

    func testButtonSurvivesSwitchingDesignBackAndForth() {
        let button = ComponentView<Empty>()
        for isLegacyDesign in [false, true, false, true] {
            let spec = self.closeButton(isLegacyDesign: isLegacyDesign)
            let size = button.update(
                transition: .immediate,
                component: AnyComponent(
                    PlainButtonComponent(
                        content: spec.content,
                        effectAlignment: .center,
                        minSize: CGSize(width: spec.side, height: spec.side),
                        action: {},
                        animateScale: false
                    )
                ),
                environment: {},
                containerSize: CGSize(width: spec.side, height: spec.side)
            )
            XCTAssertEqual(size, CGSize(width: spec.side, height: spec.side))
        }
    }
}
