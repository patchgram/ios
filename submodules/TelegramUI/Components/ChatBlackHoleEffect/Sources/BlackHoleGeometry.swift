import Foundation
import CoreGraphics

/// Geometry in host-view points. The original layout is exact at zero; every vertex is inside the
/// hole by `pullEnd`.
///
/// Timeline (normalized): the hole grows out of its resting shape (the Dynamic Island) with a small
/// overshoot, the content first drifts up slowly while the hole bends it around its rim (lensing),
/// then falls in, accelerating and narrowing into a funnel, and finally the hole shrinks back into
/// the island.
struct BlackHoleGeometry {
    static let duration: Double = 1.9
    // Core Animation interpolates linearly between these, so ~25 ms apart is smooth at 120 Hz while
    // keeping the meshes prepared up front cheap.
    static let keyframeTimes: [CGFloat] = (0 ... 76).map { CGFloat($0) / 76.0 }

    static let openEnd: CGFloat = 0.17
    static let pullEnd: CGFloat = 0.84
    static let fadeStart: CGFloat = 0.79
    static let closeStart: CGFloat = 0.84
    static let closeEnd: CGFloat = 0.95

    let size: CGSize
    let center: CGPoint
    let radius: CGFloat
    /// The hole's shape before it opens and after it closes, centered on `center`.
    let restingSize: CGSize

    static func smooth(_ value: CGFloat) -> CGFloat {
        let t = max(0.0, min(1.0, value))
        return t * t * (3.0 - 2.0 * t)
    }

    private static func backOut(_ value: CGFloat) -> CGFloat {
        let t = max(0.0, min(1.0, value)) - 1.0
        let overshoot: CGFloat = 1.3
        return 1.0 + (overshoot + 1.0) * t * t * t + overshoot * t * t
    }

    /// 0 for the resting shape, 1 for the full circle (briefly above 1 while it overshoots).
    static func opening(_ progress: CGFloat) -> CGFloat {
        return backOut(progress / openEnd) * (1.0 - smooth((progress - closeStart) / (closeEnd - closeStart)))
    }

    /// Strength of the glow around the rim, with a flare as the last of the content falls in.
    static func glow(_ progress: CGFloat) -> CGFloat {
        return smooth(progress / 0.22) * (1.0 - smooth((progress - 0.85) / 0.11))
    }

    static func flare(_ progress: CGFloat) -> CGFloat {
        let x = (progress - 0.8) / 0.06
        return exp(-x * x)
    }

    static func contentOpacity(_ progress: CGFloat) -> CGFloat {
        return 1.0 - smooth((progress - fadeStart) / 0.06)
    }

    func holeSize(_ progress: CGFloat) -> CGSize {
        let k = BlackHoleGeometry.opening(progress)
        let diameter = self.radius * 2.0
        return CGSize(width: max(1.0, self.restingSize.width + (diameter - self.restingSize.width) * k), height: max(1.0, self.restingSize.height + (diameter - self.restingSize.height) * k))
    }

    private func pull(_ progress: CGFloat) -> CGFloat {
        return max(0.0, min(1.0, progress / BlackHoleGeometry.pullEnd))
    }

    /// Slow drift first, then an exponential fall. Together with the tidal pull it brings the bottom of
    /// the screen to the hole just as the pull ends, so the hole never waits empty.
    private func travel(_ u: CGFloat) -> CGFloat {
        let span = (self.size.height - self.center.y) / 1.22 + self.radius
        let k: CGFloat = 4.0
        return 50.0 * u + span * (exp(k * u) - 1.0) / (exp(k) - 1.0)
    }

    /// Einstein radius of the lens: grows with the hole and lets go during the fall so that content
    /// held at the rim can drop in.
    private func lensRadius(_ progress: CGFloat, release: Bool) -> CGFloat {
        var value = self.radius * 0.92 * min(1.0, max(0.0, BlackHoleGeometry.opening(progress)))
        if release {
            value *= 1.0 - BlackHoleGeometry.smooth((self.pull(progress) - 0.72) / 0.2)
        }
        return value
    }

    /// Gravitational lens: a point at distance b is seen at b + E·(1 − e^(−b/σ)), so whatever passes
    /// near the hole is pushed out to its rim and stretched along it into arcs, while the center stays
    /// put. Unlike the textbook (b + √(b² + 4E²)) / 2 it has no singular point: that one tears the plane
    /// open at the center, and the mesh faces across the tear turn over. The deflection tapers off
    /// between `taper` distances so the far field stays put, and a swirl that is strongest near the
    /// hole drags the light around it. The distance map is monotonic for these parameters, so the
    /// result never folds.
    private func lensed(_ point: CGPoint, lens: CGFloat, taper: ClosedRange<CGFloat>, swirl: CGFloat) -> CGPoint {
        guard lens > 0.01 else { return point }
        let vx = point.x - self.center.x
        let vy = point.y - self.center.y
        let b = sqrt(vx * vx + vy * vy)
        guard b > 0.001 else { return point }
        let fade = 1.0 - BlackHoleGeometry.smooth((b - taper.lowerBound) / (taper.upperBound - taper.lowerBound))
        let seen = b + lens * (1.0 - exp(-b / (self.radius * 0.23))) * fade
        let angle = atan2(vy, vx) + swirl * lens * lens / (b * b + lens * lens) * fade
        return CGPoint(x: self.center.x + cos(angle) * seen, y: self.center.y + sin(angle) * seen)
    }

    private func swirl(_ progress: CGFloat) -> CGFloat {
        return 0.35 + 0.9 * BlackHoleGeometry.smooth((progress - 0.3) / 0.5)
    }

    /// The map must stay free of folds and of zero-area faces everywhere, even under the hole: Core
    /// Animation draws a mesh face that collapses or turns over by stretching one texel of the content
    /// over the whole screen. So every step is monotonic: the fall moves rows without crossing them,
    /// the funnel only scales distances to the center line, and the lens is a radial map of one
    /// strength across the mesh. Nothing is collapsed onto the center; what passes it keeps going
    /// up behind the hole and out past the top of the screen.
    func point(_ point: CGPoint, progress: CGFloat) -> CGPoint {
        let u = self.pull(progress)
        if u >= 1.0 {
            // A small copy under the hole rather than a single point, for the same reason.
            return CGPoint(x: self.center.x + (point.x - self.center.x) * 0.1, y: self.center.y + (point.y - self.center.y) * 0.1)
        }
        let travel = self.travel(u)
        // Tidal stretch: whatever is nearer the hole is pulled harder, so content lengthens as it falls.
        // Monotonic in `point.y`, so rows never cross.
        let ahead = max(0.0, point.y - travel - self.center.y)
        let y = point.y - travel * (1.0 + 0.3 * exp(-ahead / (self.radius * 6.0)))
        let d = y - self.center.y

        // The stream narrows toward the mouth: always right at the hole and above it, so that what
        // passes the center stays behind the disc, and over a longer reach once the fall is under way.
        let near = (1.0 - BlackHoleGeometry.smooth(d / (self.radius * 1.4))) * BlackHoleGeometry.smooth(u / 0.1)
        let reach = BlackHoleGeometry.smooth((u - 0.3) / 0.5) * (1.0 - BlackHoleGeometry.smooth(d / (self.radius * 3.5)))
        let funnel = max(near, reach)
        let mouth = min(1.0, self.radius * 0.25 / max(1.0, self.size.width * 0.5))
        let x = self.center.x + (point.x - self.center.x) * (1.0 - (1.0 - mouth) * funnel)

        return self.lensed(CGPoint(x: x, y: y), lens: self.lensRadius(progress, release: true), taper: (self.radius * 2.5) ... (self.radius * 6.0), swirl: self.swirl(progress) * 0.5)
    }

    /// The frozen surroundings of the hole (wallpaper, bars) are only bent, never consumed. The lens
    /// fades out well inside `backdropExtent`, where the backdrop's own mask hands over to the live UI.
    func backdropPoint(_ point: CGPoint, progress: CGFloat) -> CGPoint {
        return self.lensed(point, lens: self.lensRadius(progress, release: false), taper: (self.radius * 1.2) ... (self.backdropExtent * 0.95), swirl: self.swirl(progress))
    }

    /// Radius around the center covered by the lensed backdrop.
    var backdropExtent: CGFloat {
        return self.radius * 3.2
    }

    /// Fallback without mesh transforms: the same timing applied to the whole canvas.
    func fallbackProgress(_ progress: CGFloat) -> CGFloat {
        let u = self.pull(progress)
        return self.travel(u) / self.travel(1.0)
    }
}
