import UIKit

struct WalletGiftGlassGeometry {
    let frame: CGRect
    let path: CGPath
    let cornerRadius: CGFloat
}

/// Samples the rounded perimeter in card coordinates before perspective projection. A rectangular
/// projected frame alone loses the chip's rounded corners when the card tips toward the viewer.
func walletGiftGlassGeometry(frame: CGRect, cornerRadius: CGFloat, project: (CGPoint) -> CGPoint) -> WalletGiftGlassGeometry {
    let radius = min(cornerRadius, min(frame.width, frame.height) * 0.5)
    let centers = [
        CGPoint(x: frame.maxX - radius, y: frame.minY + radius),
        CGPoint(x: frame.maxX - radius, y: frame.maxY - radius),
        CGPoint(x: frame.minX + radius, y: frame.maxY - radius),
        CGPoint(x: frame.minX + radius, y: frame.minY + radius)
    ]
    var points: [CGPoint] = []
    for (index, center) in centers.enumerated() {
        for step in 0 ... 12 {
            let angle = CGFloat(index - 1) * .pi * 0.5 + CGFloat(step) / 12.0 * .pi * 0.5
            points.append(project(CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)))
        }
    }
    let minX = points.map(\.x).min() ?? 0.0
    let minY = points.map(\.y).min() ?? 0.0
    let maxX = points.map(\.x).max() ?? 0.0
    let maxY = points.map(\.y).max() ?? 0.0
    let bounds = CGRect(x: minX, y: minY, width: max(0.0, maxX - minX), height: max(0.0, maxY - minY))
    let path = CGMutablePath()
    for (index, point) in points.enumerated() {
        let local = CGPoint(x: point.x - minX, y: point.y - minY)
        if index == 0 { path.move(to: local) } else { path.addLine(to: local) }
    }
    path.closeSubpath()
    let scale = min(bounds.width / max(1.0, frame.width), bounds.height / max(1.0, frame.height))
    return WalletGiftGlassGeometry(frame: bounds, path: path, cornerRadius: radius * scale)
}

/// Keeps each projected card face on its explicit sibling depth plane. Perspective x/y/w stay
/// unchanged; local tilt depth must not cross the upright native material between the faces.
func walletGiftGlassOrderedProjection(_ transform: CATransform3D) -> CATransform3D {
    var result = transform
    result.m13 = 0.0
    result.m23 = 0.0
    result.m33 = 1.0
    result.m43 = 0.0
    return result
}

/// Keeps UIKit's backdrop capture in an untransformed 2D hierarchy. The card's live gift model
/// stays in its perspective-transformed foreground; only the glass silhouette is projected here.
final class WalletGiftChipGlassView: UIView {
    private let effectView: UIVisualEffectView
    private let shapeMask = CAShapeLayer()

    override init(frame: CGRect) {
        let effect: UIVisualEffect
        if #available(iOS 26.0, *) {
            let glass = UIGlassEffect(style: .regular)
            glass.isInteractive = false
            effect = glass
        } else {
            effect = UIBlurEffect(style: .systemMaterialLight)
        }
        self.effectView = UIVisualEffectView(effect: effect)
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.effectView.isUserInteractionEnabled = false
        self.effectView.layer.cornerCurve = .continuous
        self.effectView.clipsToBounds = true
        self.layer.mask = self.shapeMask
        self.addSubview(self.effectView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(frame: CGRect, cornerRadius: CGFloat, project: (CGPoint) -> CGPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let geometry = walletGiftGlassGeometry(frame: frame, cornerRadius: cornerRadius, project: project)
        self.frame = geometry.frame
        self.effectView.frame = self.bounds
        // UIKit uses its own radius to shape the refractive edge; the outer mask alone only clips pixels.
        self.effectView.layer.cornerRadius = geometry.cornerRadius
        self.shapeMask.frame = self.bounds
        self.shapeMask.path = geometry.path
    }
}
