import Foundation
import UIKit
import AsyncDisplayKit
import Display
import AppBundle
import TelegramCore

/// Patchgram "Background Effects": snow, rain, sakura petals or autumn leaves falling over the chat wallpaper, below the
/// messages.
///
/// Every particle is its own layer with endless Core Animation animations: a fall from above the top edge to below the
/// bottom one, a sideways sway, a slow turn, and for petals and leaves a flutter. The render server runs them, so nothing
/// happens on the main thread per frame, scrolling the chat is not slowed down, and the motion follows the display's
/// refresh rate. Each particle starts somewhere along its fall, so a chat opens with the screen already full.
///
/// (An emitter layer was tried first: its emission angle sent the flakes up, out of the screen, and only a few came back
/// down near the top. Explicit animations leave no such ambiguity.)
///
/// Off with Reduce Motion; half as dense in Low Power Mode. The number of particles follows the area, so a large screen is
/// as full as a phone. The shapes are vector paths (`ChatFallingEffectImages`), rendered once each; only the snowflake is
/// an asset.
final class ChatFallingEffectNode: ASDisplayNode {
    private struct Particle {
        var image: CGImage
        var size: CGSize
        var opacity: Float
        /// Points per second.
        var speed: CGFloat
        /// How far to each side it swings while it falls; 0 for a straight fall.
        var swayAmplitude: ClosedRange<CGFloat>?
        var spins: Bool = false
        /// Turns over in depth, as a petal or a leaf does in the air.
        var flutters: Bool = false
        /// The fall's angle from the vertical, to the left.
        var slant: CGFloat = 0.0
    }

    private static let referenceArea: CGFloat = 390.0 * 844.0

    let effect: PatchgramChatBackgroundEffect

    private let containerLayer: CALayer
    private var currentSize: CGSize?
    private var currentIsDark: Bool?
    private var currentReduced: Bool?

    init(effect: PatchgramChatBackgroundEffect) {
        self.effect = effect
        self.containerLayer = CALayer()

        super.init()

        self.isLayerBacked = true
        self.isUserInteractionEnabled = false
        self.layer.addSublayer(self.containerLayer)
    }

    func update(size: CGSize, isDark: Bool) {
        self.containerLayer.frame = CGRect(origin: CGPoint(), size: size)

        let isReduced = UIAccessibility.isReduceMotionEnabled
        let sizeChanged = self.currentSize.map { abs($0.width - size.width) > 1.0 || abs($0.height - size.height) > 1.0 } ?? true
        if !sizeChanged && self.currentIsDark == isDark && self.currentReduced == isReduced {
            return
        }
        self.currentSize = size
        self.currentIsDark = isDark
        self.currentReduced = isReduced

        self.containerLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
        if isReduced || size.width <= 0.0 || size.height <= 0.0 {
            return
        }

        var density = max(0.5, min(2.5, size.width * size.height / ChatFallingEffectNode.referenceArea))
        if ProcessInfo.processInfo.isLowPowerModeEnabled {
            density *= 0.5
        }

        let particles: [Particle]
        switch self.effect {
        case .snow:
            particles = ChatFallingEffectNode.snowParticles(density: density, isDark: isDark)
        case .rain:
            particles = ChatFallingEffectNode.rainParticles(density: density, isDark: isDark)
        case .sakura:
            particles = ChatFallingEffectNode.sakuraParticles(density: density)
        case .leaves:
            particles = ChatFallingEffectNode.leafParticles(density: density)
        }

        let now = CACurrentMediaTime()
        for particle in particles {
            self.addParticle(particle, size: size, now: now)
        }
    }

    // MARK: Effects. Larger particles are nearer: they fall faster and are brighter.

    /// Most flakes are soft dots; about one in five uses the snowflake icon.
    private static func snowParticles(density: CGFloat, isDark: Bool) -> [Particle] {
        // Tinted once per theme: a mask per flake would render every one of them offscreen.
        let color: UIColor = isDark ? UIColor(white: 1.0, alpha: 1.0) : UIColor(rgb: 0xa9c8ea)
        var result: [Particle] = []
        if let image = ChatFallingEffectImages.snowDot.flatMap({ generateTintedImage(image: $0, color: color)?.cgImage }) {
            for _ in 0 ..< Int(70.0 * density) {
                let side = CGFloat.random(in: 3.0 ... 9.0)
                let nearness = (side - 3.0) / 6.0
                result.append(Particle(image: image, size: CGSize(width: side, height: side), opacity: Float(0.45 + 0.5 * nearness), speed: 28.0 + 40.0 * nearness, swayAmplitude: 6.0 ... 18.0))
            }
        }
        if let image = ChatFallingEffectImages.snowflake.flatMap({ generateTintedImage(image: $0, color: color)?.cgImage }) {
            for _ in 0 ..< Int(16.0 * density) {
                let side = CGFloat.random(in: 11.0 ... 22.0)
                let nearness = (side - 11.0) / 11.0
                result.append(Particle(image: image, size: CGSize(width: side, height: side), opacity: Float(0.6 + 0.35 * nearness), speed: 30.0 + 30.0 * nearness, swayAmplitude: 6.0 ... 18.0, spins: true))
            }
        }
        return result
    }

    private static func rainParticles(density: CGFloat, isDark: Bool) -> [Particle] {
        guard let image = (isDark ? ChatFallingEffectImages.raindropDark : ChatFallingEffectImages.raindropLight)?.cgImage else {
            return []
        }
        return (0 ..< Int(90.0 * density)).map { _ in
            let nearness = CGFloat.random(in: 0.0 ... 1.0)
            return Particle(image: image, size: CGSize(width: 1.0 + 0.8 * nearness, height: 14.0 + 16.0 * nearness), opacity: Float(0.3 + 0.45 * nearness), speed: 420.0 + 330.0 * nearness, slant: 0.12)
        }
    }

    /// Mostly single petals, with a few whole blossoms among them.
    private static func sakuraParticles(density: CGFloat) -> [Particle] {
        var result: [Particle] = []
        if let image = ChatFallingEffectImages.sakuraPetal?.cgImage {
            for _ in 0 ..< Int(34.0 * density) {
                let side = CGFloat.random(in: 8.0 ... 15.0)
                let nearness = (side - 8.0) / 7.0
                result.append(Particle(image: image, size: CGSize(width: side, height: side), opacity: Float(0.65 + 0.35 * nearness), speed: 26.0 + 26.0 * nearness, swayAmplitude: 14.0 ... 34.0, spins: true, flutters: true))
            }
        }
        if let image = ChatFallingEffectImages.sakuraBlossom?.cgImage {
            for _ in 0 ..< Int(8.0 * density) {
                let side = CGFloat.random(in: 15.0 ... 24.0)
                let nearness = (side - 15.0) / 9.0
                result.append(Particle(image: image, size: CGSize(width: side, height: side), opacity: Float(0.8 + 0.2 * nearness), speed: 30.0 + 22.0 * nearness, swayAmplitude: 10.0 ... 24.0, spins: true))
            }
        }
        return result
    }

    private static func leafParticles(density: CGFloat) -> [Particle] {
        let images = ChatFallingEffectImages.mapleLeaves.compactMap { $0.cgImage }
        if images.isEmpty {
            return []
        }
        return (0 ..< Int(26.0 * density)).map { index in
            let side = CGFloat.random(in: 15.0 ... 28.0)
            let nearness = (side - 15.0) / 13.0
            return Particle(image: images[index % images.count], size: CGSize(width: side, height: side), opacity: Float(0.75 + 0.25 * nearness), speed: 32.0 + 30.0 * nearness, swayAmplitude: 18.0 ... 42.0, spins: true, flutters: true)
        }
    }

    // MARK: Animation

    private func addParticle(_ particle: Particle, size: CGSize, now: CFTimeInterval) {
        let overhang = max(particle.size.width, particle.size.height)
        let travel = size.height + overhang * 2.0
        let drift = tan(particle.slant) * travel
        // A slanted fall starts past the right edge too, so the bottom right corner is not left empty.
        let startX = CGFloat.random(in: 0.0 ... size.width + drift)

        let layer = CALayer()
        layer.bounds = CGRect(origin: CGPoint(), size: particle.size)
        layer.position = CGPoint(x: startX, y: -overhang)
        layer.opacity = particle.opacity
        if !particle.slant.isZero {
            layer.transform = CATransform3DMakeRotation(particle.slant, 0.0, 0.0, 1.0)
        }

        let fallDuration = Double(travel / particle.speed)
        let fall = CABasicAnimation(keyPath: "position")
        fall.fromValue = NSValue(cgPoint: CGPoint(x: startX, y: -overhang))
        fall.toValue = NSValue(cgPoint: CGPoint(x: startX - drift, y: size.height + overhang))
        fall.duration = fallDuration
        fall.timingFunction = CAMediaTimingFunction(name: .linear)
        // Already partway down at the start, so the screen opens full.
        fall.beginTime = now - Double.random(in: 0.0 ... fallDuration)
        ChatFallingEffectNode.add(fall, to: layer, key: "fall")

        if let swayAmplitude = particle.swayAmplitude {
            let amplitude = CGFloat.random(in: swayAmplitude)
            let sway = CAKeyframeAnimation(keyPath: "position.x")
            sway.values = [0.0, amplitude, 0.0, -amplitude, 0.0]
            sway.isAdditive = true
            sway.duration = Double.random(in: 3.5 ... 7.0)
            sway.calculationMode = .cubic
            sway.beginTime = now - Double.random(in: 0.0 ... sway.duration)
            ChatFallingEffectNode.add(sway, to: layer, key: "sway")
        }

        if particle.spins {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            let direction: Double = Bool.random() ? 1.0 : -1.0
            spin.fromValue = 0.0
            spin.toValue = direction * Double.pi * 2.0
            spin.duration = Double.random(in: 6.0 ... 14.0)
            spin.timingFunction = CAMediaTimingFunction(name: .linear)
            spin.beginTime = now - Double.random(in: 0.0 ... spin.duration)
            ChatFallingEffectNode.add(spin, to: layer, key: "spin")
        }

        if particle.flutters {
            // On a layer of its own: two rotations of one transform would have to be taken apart again every frame.
            let imageLayer = CALayer()
            imageLayer.contents = particle.image
            imageLayer.frame = layer.bounds
            layer.addSublayer(imageLayer)

            let angle = Double.random(in: 0.9 ... 1.3)
            let flutter = CAKeyframeAnimation(keyPath: "transform.rotation.x")
            flutter.values = [-angle, angle, -angle]
            flutter.duration = Double.random(in: 2.5 ... 5.0)
            flutter.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
            flutter.beginTime = now - Double.random(in: 0.0 ... flutter.duration)
            ChatFallingEffectNode.add(flutter, to: imageLayer, key: "flutter")
        } else {
            layer.contents = particle.image
        }

        self.containerLayer.addSublayer(layer)
    }

    private static func add(_ animation: CAAnimation, to layer: CALayer, key: String) {
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        // These effects look the same at 60 Hz: without a cap a ProMotion screen would stay at 120 Hz while they fall.
        if #available(iOS 15.0, *) {
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 30.0, maximum: 60.0, preferred: 60.0)
        }
        layer.add(animation, forKey: key)
    }
}

/// The particles' pictures, rendered on first use at the largest size they are shown at.
private enum ChatFallingEffectImages {
    static let snowflake: UIImage? = UIImage(bundleImageName: "PatchgramSnowflake")

    /// A soft round flake: opaque in the middle, fading out at the edge.
    static let snowDot: UIImage? = generateImage(CGSize(width: 12.0, height: 12.0), rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        guard let gradient = makeGradient([UIColor(white: 1.0, alpha: 1.0), UIColor(white: 1.0, alpha: 0.7), UIColor(white: 1.0, alpha: 0.0)], locations: [0.0, 0.5, 1.0]) else {
            return
        }
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        context.drawRadialGradient(gradient, startCenter: center, startRadius: 0.0, endCenter: center, endRadius: size.width * 0.5, options: [])
    })

    static let raindropLight: UIImage? = raindrop(color: UIColor(rgb: 0x5f8fbf))
    static let raindropDark: UIImage? = raindrop(color: UIColor(rgb: 0xbfdcf5))

    static let sakuraPetal: UIImage? = generateImage(CGSize(width: 15.0, height: 15.0), rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        context.translateBy(x: size.width * 0.5, y: size.height)
        drawSakuraPetal(context, length: size.height, base: UIColor(rgb: 0xf48fb3), edge: UIColor(rgb: 0xffd3e2))
    })

    static let sakuraBlossom: UIImage? = generateImage(CGSize(width: 24.0, height: 24.0), rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        let side = size.width
        context.translateBy(x: side * 0.5, y: side * 0.5)

        for i in 0 ..< 5 {
            context.saveGState()
            context.rotate(by: CGFloat(i) * CGFloat.pi * 2.0 / 5.0)
            drawSakuraPetal(context, length: side * 0.48, base: UIColor(rgb: 0xf27ba5), edge: UIColor(rgb: 0xffc9dc))
            context.restoreGState()
        }

        context.setStrokeColor(UIColor(rgb: 0xd94f83).cgColor)
        context.setFillColor(UIColor(rgb: 0xffd766).cgColor)
        context.setLineWidth(side * 0.018)
        context.setLineCap(.round)
        for i in 0 ..< 10 {
            let angle = CGFloat(i) * CGFloat.pi / 5.0 + 0.3
            let radius = side * (i % 2 == 0 ? 0.17 : 0.12)
            let tip = CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
            context.move(to: CGPoint())
            context.addLine(to: tip)
            context.strokePath()
            context.fillEllipse(in: CGRect(x: tip.x - side * 0.022, y: tip.y - side * 0.022, width: side * 0.044, height: side * 0.044))
        }
    })

    /// Red, orange, golden and brown.
    static let mapleLeaves: [UIImage] = [
        mapleLeaf(top: 0xe8512f, bottom: 0xb3261e, vein: 0x7e1a14),
        mapleLeaf(top: 0xf59a2e, bottom: 0xdb5a1c, vein: 0x9a3a10),
        mapleLeaf(top: 0xf7c63c, bottom: 0xe58a1f, vein: 0xa85c12),
        mapleLeaf(top: 0xc9762f, bottom: 0x8f4a1d, vein: 0x5f2f10)
    ].compactMap { $0 }

    private static func makeGradient(_ colors: [UIColor], locations: [CGFloat]) -> CGGradient? {
        return CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map { $0.cgColor } as CFArray, locations: locations)
    }

    /// A streak that fades out towards its top.
    private static func raindrop(color: UIColor) -> UIImage? {
        return generateImage(CGSize(width: 2.0, height: 30.0), rotatedContext: { size, context in
            let bounds = CGRect(origin: CGPoint(), size: size)
            context.clear(bounds)
            context.addPath(CGPath(roundedRect: bounds, cornerWidth: size.width * 0.5, cornerHeight: size.width * 0.5, transform: nil))
            context.clip()
            guard let gradient = makeGradient([color.withAlphaComponent(0.0), color], locations: [0.0, 1.0]) else {
                return
            }
            context.drawLinearGradient(gradient, start: CGPoint(), end: CGPoint(x: 0.0, y: size.height), options: [])
        })
    }

    /// A petal with a notched tip, growing up from the origin.
    private static func drawSakuraPetal(_ context: CGContext, length: CGFloat, base: UIColor, edge: UIColor) {
        let path = CGMutablePath()
        path.move(to: CGPoint())
        path.addCurve(to: CGPoint(x: -0.15 * length, y: -length), control1: CGPoint(x: -0.30 * length, y: -0.22 * length), control2: CGPoint(x: -0.52 * length, y: -0.74 * length))
        path.addLine(to: CGPoint(x: 0.0, y: -0.84 * length))
        path.addLine(to: CGPoint(x: 0.15 * length, y: -length))
        path.addCurve(to: CGPoint(), control1: CGPoint(x: 0.52 * length, y: -0.74 * length), control2: CGPoint(x: 0.30 * length, y: -0.22 * length))
        path.closeSubpath()

        context.saveGState()
        context.addPath(path)
        context.clip()
        if let gradient = makeGradient([base, edge], locations: [0.0, 0.75]) {
            context.drawLinearGradient(gradient, start: CGPoint(), end: CGPoint(x: 0.0, y: -length), options: [.drawsAfterEndLocation])
        }
        context.restoreGState()
    }

    /// The right half of the leaf's outline from its tip to its stem, in a 4200-unit square centred on the origin.
    private static let mapleLeafHalf: [CGPoint] = [
        CGPoint(x: 0.0, y: -2000.0), CGPoint(x: 332.0, y: -1348.0), CGPoint(x: 423.0, y: -1321.0), CGPoint(x: 750.0, y: -1510.0),
        CGPoint(x: 546.0, y: -458.0), CGPoint(x: 657.0, y: -401.0), CGPoint(x: 1080.0, y: -855.0), CGPoint(x: 1185.0, y: -608.0),
        CGPoint(x: 1258.0, y: -570.0), CGPoint(x: 1800.0, y: -685.0), CGPoint(x: 1614.0, y: -113.0), CGPoint(x: 1648.0, y: -34.0),
        CGPoint(x: 1860.0, y: 65.0), CGPoint(x: 919.0, y: 827.0), CGPoint(x: 899.0, y: 900.0), CGPoint(x: 1015.0, y: 1220.0),
        CGPoint(x: 156.0, y: 1069.0)
    ]

    private static func mapleLeaf(top: UInt32, bottom: UInt32, vein: UInt32) -> UIImage? {
        return generateImage(CGSize(width: 28.0, height: 28.0), rotatedContext: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            context.translateBy(x: size.width * 0.5, y: size.height * 0.5)
            context.scaleBy(x: size.width / 4200.0, y: size.height / 4200.0)
            context.setLineCap(.round)

            let stemBase = CGPoint(x: 0.0, y: 1000.0)
            context.setStrokeColor(UIColor(rgb: vein).cgColor)
            context.setLineWidth(120.0)
            context.move(to: stemBase)
            context.addQuadCurve(to: CGPoint(x: 160.0, y: 2030.0), control: CGPoint(x: 0.0, y: 1600.0))
            context.strokePath()

            let outline = CGMutablePath()
            outline.addLines(between: mapleLeafHalf + mapleLeafHalf.dropFirst().reversed().map { CGPoint(x: -$0.x, y: $0.y) })
            outline.closeSubpath()
            context.saveGState()
            context.addPath(outline)
            context.clip()
            if let gradient = makeGradient([UIColor(rgb: top), UIColor(rgb: bottom)], locations: [0.0, 1.0]) {
                context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: -2000.0), end: CGPoint(x: 0.0, y: 1200.0), options: [.drawsAfterEndLocation])
            }
            context.restoreGState()

            context.setStrokeColor(UIColor(rgb: vein).withAlphaComponent(0.6).cgColor)
            context.setLineWidth(70.0)
            for tip in [CGPoint(x: 0.0, y: -1500.0), CGPoint(x: 900.0, y: -560.0), CGPoint(x: -900.0, y: -560.0), CGPoint(x: 1350.0, y: 20.0), CGPoint(x: -1350.0, y: 20.0)] {
                context.move(to: stemBase)
                context.addLine(to: tip)
                context.strokePath()
            }
        })
    }
}
