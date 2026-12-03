import UIKit

/// Glowing streaks that spiral into the hole while it is open. Every path is computed up front and
/// handed to Core Animation, so the particles cost nothing on the main thread once they start.
final class BlackHoleParticlesLayer: CALayer {
    private struct Generator {
        var state: UInt64

        mutating func next() -> CGFloat {
            self.state = self.state &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((self.state >> 33) & 0xffffff) / CGFloat(0xffffff)
        }

        mutating func next(_ range: ClosedRange<CGFloat>) -> CGFloat {
            return range.lowerBound + (range.upperBound - range.lowerBound) * self.next()
        }
    }

    private static let count = 90
    private static let streakSize = CGSize(width: 30.0, height: 12.0)
    private static let samples = 24

    private let streak: CGImage?

    init(frame: CGRect) {
        // A soft comet: gold tail on the left, white-hot head on the right. `rotationMode` turns +x
        // along the direction of travel, so the head always leads.
        let size = BlackHoleParticlesLayer.streakSize
        let core = CGRect(x: 6.0, y: (size.height - 3.5) * 0.5, width: size.width - 12.0, height: 3.5)
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(3, UIScreen.main.scale)
        format.preferredRange = .standard
        self.streak = UIGraphicsImageRenderer(size: size, format: format).image { output in
            let context = output.cgContext
            let colors = [
                UIColor(red: 1.0, green: 0.82, blue: 0.4, alpha: 0.0).cgColor,
                UIColor(red: 1.0, green: 0.84, blue: 0.45, alpha: 0.55).cgColor,
                UIColor(red: 1.0, green: 0.97, blue: 0.86, alpha: 1.0).cgColor
            ] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 0.6, 1.0]) else { return }
            // Soft gold glow around the streak, baked in so no layer needs a live shadow.
            context.setShadow(offset: .zero, blur: 5.0, color: UIColor(red: 1.0, green: 0.8, blue: 0.35, alpha: 0.9).cgColor)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.addPath(UIBezierPath(roundedRect: core, cornerRadius: core.height * 0.5).cgPath)
            context.clip()
            context.drawLinearGradient(gradient, start: CGPoint(x: core.minX, y: 0.0), end: CGPoint(x: core.maxX, y: 0.0), options: [])
            context.endTransparencyLayer()
        }.cgImage
        super.init()
        self.frame = frame
    }

    override init(layer: Any) {
        self.streak = nil
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// `start`/`end` bound the particles' lives in the effect's normalized time; each one dies at
    /// the rim, under the glow, so none is left outside when the hole closes.
    func animate(center: CGPoint, radius: CGFloat, beginTime: CFTimeInterval, duration: Double, start: CGFloat, end: CGFloat, configure: (CAAnimation) -> Void) {
        guard let streak = self.streak else { return }
        var random = Generator(state: 0x5eed_b1ac_401e)
        let maxRadius = max(self.bounds.width, self.bounds.height - center.y)
        for _ in 0 ..< BlackHoleParticlesLayer.count {
            let life = random.next(0.18 ... 0.34)
            let birth = random.next(start ... max(start, end - life))
            let startRadius = random.next((radius * 1.5) ... min(maxRadius, radius * 4.6))
            // The screen is below the hole: most matter comes from the lower half.
            let startAngle = random.next(-0.15 ... (.pi + 0.15))
            let spin = random.next(1.3 ... 2.6)
            let endRadius = radius * 0.9

            let path = CGMutablePath()
            var keyTimes: [NSNumber] = []
            for index in 0 ... BlackHoleParticlesLayer.samples {
                let s = CGFloat(index) / CGFloat(BlackHoleParticlesLayer.samples)
                // Accelerating fall with an ever tighter orbit.
                let r = endRadius + (startRadius - endRadius) * pow(1.0 - s, 1.7)
                let angle = startAngle + spin * pow(s, 1.4)
                let point = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                keyTimes.append(NSNumber(value: Double(s)))
            }

            let particle = CALayer()
            particle.contents = streak
            particle.contentsScale = min(3, UIScreen.main.scale)
            let scale = random.next(0.6 ... 1.3)
            particle.bounds = CGRect(origin: .zero, size: CGSize(width: BlackHoleParticlesLayer.streakSize.width * scale, height: BlackHoleParticlesLayer.streakSize.height * scale))
            particle.opacity = 0.0
            self.addSublayer(particle)

            let localBegin = beginTime + Double(birth) * duration
            let localDuration = Double(life) * duration

            let position = CAKeyframeAnimation(keyPath: "position")
            position.path = path
            position.keyTimes = keyTimes
            position.calculationMode = .linear
            position.rotationMode = .rotateAuto
            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, random.next(0.75 ... 1.0), 1.0, 0.0]
            opacity.keyTimes = [0.0, 0.2, 0.85, 1.0]
            // Stretch with speed as it nears the hole.
            let stretch = CAKeyframeAnimation(keyPath: "transform.scale.x")
            stretch.values = [0.6, 1.0, 2.2]
            stretch.keyTimes = [0.0, 0.5, 1.0]
            for animation in [position, opacity, stretch] as [CAKeyframeAnimation] {
                animation.beginTime = localBegin
                animation.duration = localDuration
                animation.fillMode = .both
                configure(animation)
                particle.add(animation, forKey: "blackHole." + (animation.keyPath ?? ""))
            }
        }
    }
}
