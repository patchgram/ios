import Foundation
import UIKit
import UIKitRuntimeUtils
import ComponentFlow
import Display
import MultilineTextComponent

/// Configure before presenting a share screen; only its collectible username is protected.
public protocol ShareCollectibleUsernameCaptureProtection: AnyObject {
    var protectCollectibleUsernameOnCapture: Bool { get set }
}

/// Draws protected ranges in a separate secure layer, preserving the rest of the text in captures.
public final class CaptureProtectedShareTextComponent: Component {
    public let text: MultilineTextComponent
    public let protectedRanges: [NSRange]

    public init(text: MultilineTextComponent, protectedRanges: [NSRange]) {
        self.text = text
        self.protectedRanges = protectedRanges
    }

    public static func ==(lhs: CaptureProtectedShareTextComponent, rhs: CaptureProtectedShareTextComponent) -> Bool {
        return lhs.text == rhs.text && lhs.protectedRanges == rhs.protectedRanges
    }

    public final class View: UIView {
        private let publicText = MultilineTextComponent.View()
        private let protectedText = MultilineTextComponent.View()
        private let publicMask = CAShapeLayer()
        private let protectedMask = CAShapeLayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.addSubview(self.publicText)
            self.addSubview(self.protectedText)
            self.protectedText.isUserInteractionEnabled = false
            self.protectedText.accessibilityElementsHidden = true
            setLayerDisableScreenshots(self.protectedText.layer, true)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func update(component: CaptureProtectedShareTextComponent, availableSize: CGSize) -> CGSize {
            let size = self.publicText.update(component: component.text, availableSize: availableSize, transition: .immediate)
            let bounds = CGRect(origin: .zero, size: size)
            self.publicText.frame = bounds
            if component.protectedRanges.isEmpty {
                self.publicText.isHidden = false
                self.publicText.layer.mask = nil
                self.protectedText.isHidden = true
                return size
            }

            let _ = self.protectedText.update(component: component.text, availableSize: availableSize, transition: .immediate)
            self.protectedText.frame = bounds
            self.protectedText.isHidden = false
            var rects: [CGRect] = []
            for range in component.protectedRanges {
                if let rangeRects = self.publicText.rangeRects(in: range)?.rects {
                    // Include horizontal glyph overhang without joining adjacent text lines.
                    rects.append(contentsOf: rangeRects.compactMap {
                        let rect = $0.insetBy(dx: -1.0, dy: 0.0).intersection(bounds)
                        return rect.isNull || rect.isEmpty ? nil : rect
                    })
                }
            }
            guard !rects.isEmpty else {
                // A missing text layout must not expose the protected username.
                self.publicText.isHidden = true
                self.protectedText.layer.mask = nil
                return size
            }
            self.publicText.isHidden = false
            let publicPath = CGMutablePath()
            publicPath.addRect(bounds)
            let protectedPath = CGMutablePath()
            for rect in rects where !rect.isNull && !rect.isEmpty {
                publicPath.addRect(rect)
                protectedPath.addRect(rect)
            }
            self.publicMask.frame = bounds
            self.publicMask.fillRule = .evenOdd
            self.publicMask.path = publicPath
            self.publicText.layer.mask = self.publicMask
            self.protectedMask.frame = bounds
            self.protectedMask.path = protectedPath
            self.protectedText.layer.mask = self.protectedMask
            return size
        }
    }

    public func makeView() -> View {
        return View(frame: .zero)
    }

    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize)
    }
}
