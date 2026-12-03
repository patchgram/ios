import Foundation

/// Bounds raster allocation for formulas obtained from untrusted message content.
enum MTMathRenderBounds {
    static func size(width: CGFloat, ascent: CGFloat, descent: CGFloat, scale: CGFloat) -> CGSize? {
        guard width.isFinite, ascent.isFinite, descent.isFinite,
              scale.isFinite, scale > 0.0, width >= 0.0 else {
            return nil
        }
        let height = ascent + descent
        guard height.isFinite, height >= 0.0 else { return nil }
        let size = CGSize(width: max(1.0, ceil(width)), height: max(1.0, ceil(height)))
        guard size.width <= 8192.0, size.height <= 8192.0 else { return nil }
        let pixelWidth = ceil(size.width * scale)
        let pixelHeight = ceil(size.height * scale)
        guard pixelWidth.isFinite, pixelHeight.isFinite,
              pixelWidth <= 8192.0, pixelHeight <= 8192.0,
              pixelWidth * pixelHeight <= 4.0 * 1024.0 * 1024.0 else {
            return nil
        }
        return size
    }
}
