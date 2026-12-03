import UIKit

/// Fine, uneven light bands around the aperture, drawn once and rotated by Core Animation.
final class BlackHoleAccretionLayer: CALayer {
    init(radius: CGFloat, center: CGPoint) {
        super.init()
        let outerRadius = radius + 30
        let size = CGSize(width: outerRadius * 2, height: outerRadius * 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(3, UIScreen.main.scale)
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: size, format: format).image { output in
            let context = output.cgContext
            context.setLineCap(.round)
            for band in 0 ..< 30 {
                let offset = CGFloat(band) * 0.85
                let phase = CGFloat(band) * 2.39996
                let alpha = (1 - offset / 30) * (band % 3 == 0 ? 0.30 : 0.17)
                let color = band < 8 ? UIColor(white: 1, alpha: alpha) : UIColor(red: 1, green: 0.91, blue: 0.47, alpha: alpha)
                context.setStrokeColor(color.cgColor)
                context.setLineWidth(band % 4 == 0 ? 1.15 : 0.55)
                let start = phase.truncatingRemainder(dividingBy: .pi * 2)
                let length = CGFloat.pi * (0.7 + CGFloat(band % 5) * 0.23)
                for index in 0 ... 120 {
                    let angle = start + length * CGFloat(index) / 120
                    let ripple = sin(angle * 3 + phase) * 1.2 + sin(angle * 11 - phase) * 0.35
                    let r = radius + 1.5 + offset + ripple
                    let point = CGPoint(x: outerRadius + cos(angle) * r, y: outerRadius + sin(angle) * r)
                    if index == 0 { context.move(to: point) } else { context.addLine(to: point) }
                }
                context.strokePath()
            }
        }
        self.contents = image.cgImage
        self.contentsScale = image.scale
        self.frame = CGRect(x: center.x - outerRadius, y: center.y - outerRadius, width: size.width, height: size.height)
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
