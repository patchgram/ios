import QuartzCore

/// A visibility lease independent of the source's layout/removal opacity animations.
/// Restore only our own mask; a new mask installed by the source always wins.
final class BlackHoleSourceMask {
    private weak var layer: CALayer?
    private let originalMask: CALayer?
    private let concealment = CALayer()

    init(layer: CALayer) {
        self.layer = layer
        self.originalMask = layer.mask
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // An empty mask is transparent everywhere and cannot be overridden by opacity animations.
        layer.mask = self.concealment
        CATransaction.commit()
    }

    func restore() {
        guard let layer = self.layer, layer.mask === self.concealment else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.mask = self.originalMask
        CATransaction.commit()
    }

    deinit { self.restore() }
}
