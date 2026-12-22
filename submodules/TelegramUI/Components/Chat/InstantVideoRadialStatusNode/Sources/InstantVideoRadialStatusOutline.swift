import Foundation
import CoreGraphics

/// The shape a playback ring follows instead of a circle (a two-camera round video's).
public struct InstantVideoRadialStatusOutline: Equatable {
    /// The radius at evenly spaced angles, the first straight up, then clockwise, as a fraction of half the side.
    public let radii: [CGFloat]
    /// How far the video's edge lies outside the ring's bounds.
    public let contentOutset: CGFloat
    /// How much larger than the ring's bounds its node is on every side, for a shape reaching past the video's square.
    public let drawingOutset: CGFloat

    public init(radii: [CGFloat], contentOutset: CGFloat, drawingOutset: CGFloat) {
        self.radii = radii
        self.contentOutset = contentOutset
        self.drawingOutset = drawingOutset
    }

    /// The filled shape: what the dimming of a paused video is clipped to.
    func path(in bounds: CGRect) -> CGPath {
        let rect = bounds.insetBy(dx: 0.5 - self.contentOutset, dy: 0.5 - self.contentOutset)
        let path = CGMutablePath()
        path.addLines(between: InstantVideoRadialStatusLine(radii: self.radii, bounds: rect, inset: 0.0).points)
        path.closeSubpath()
        return path
    }
}

/// The ring's full line: `segmentCount` segments evenly spaced by angle, from straight up, clockwise.
///
/// The geometry is the official 13.5.2 client's: the shape moved inwards along its normals by `inset`, its profile
/// blurred first where it bends tighter than the inset, so a corner does not fold over itself.
struct InstantVideoRadialStatusLine {
    static let segmentCount = 720

    let points: [CGPoint]
    /// The share of the line's length up to each point. Progress goes by angle, a layer's stroke by length.
    let lengthFractions: [CGFloat]

    var path: CGPath {
        let path = CGMutablePath()
        path.addLines(between: self.points)
        return path
    }

    /// `radii` empty: a circle.
    init(radii: [CGFloat], bounds: CGRect, inset: CGFloat) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = max(0.5, bounds.width * 0.5)
        let offset = min(inset, radius - 0.5)

        var radii = radii
        if offset > 0.0, let bendRadius = InstantVideoRadialStatusLine.minimumConvexRadius(radii) {
            let excess = offset / radius * 1.25 / bendRadius - 1.0
            if excess > 0.0 {
                radii = InstantVideoRadialStatusLine.blurred(radii, sigma: min(0.5, excess) * 0.2)
            }
        }

        let count = InstantVideoRadialStatusLine.segmentCount
        var points: [CGPoint] = []
        points.reserveCapacity(count + 1)
        var lengths: [CGFloat] = []
        lengths.reserveCapacity(count + 1)
        var length: CGFloat = 0.0
        for i in 0 ... count {
            let turn = CGFloat(i % count) / CGFloat(count)
            let angle = turn * 2.0 * CGFloat.pi - CGFloat.pi * 0.5
            let (value, slope) = InstantVideoRadialStatusLine.sample(radii, turn: turn)
            let cosine = cos(angle)
            let sine = sin(angle)
            let normalX = cosine * value + sine * slope
            let normalY = sine * value - cosine * slope
            let normalLength = max(0.000000001, hypot(normalX, normalY))
            let point = CGPoint(
                x: center.x + cosine * value * radius - offset * normalX / normalLength,
                y: center.y + sine * value * radius - offset * normalY / normalLength
            )
            if let previous = points.last {
                length += hypot(point.x - previous.x, point.y - previous.y)
            }
            points.append(point)
            lengths.append(length)
        }
        self.points = points
        self.lengthFractions = lengths.map { $0 / max(0.0001, length) }
    }

    func lengthFraction(progress: CGFloat) -> CGFloat {
        let (index, fraction) = InstantVideoRadialStatusLine.position(progress: progress)
        return self.lengthFractions[index] * (1.0 - fraction) + self.lengthFractions[index + 1] * fraction
    }

    func point(progress: CGFloat) -> CGPoint {
        let (index, fraction) = InstantVideoRadialStatusLine.position(progress: progress)
        let from = self.points[index]
        let to = self.points[index + 1]
        return CGPoint(x: from.x + (to.x - from.x) * fraction, y: from.y + (to.y - from.y) * fraction)
    }

    /// The progress whose point lies in `location`'s direction from the center of `bounds`.
    func progress(at location: CGPoint, in bounds: CGRect) -> CGFloat {
        let target = atan2(location.y - bounds.midY, location.x - bounds.midX)
        var result = 0
        var minimumDistance = CGFloat.greatestFiniteMagnitude
        for i in 0 ..< self.points.count {
            var distance = abs(atan2(self.points[i].y - bounds.midY, self.points[i].x - bounds.midX) - target)
            if distance > CGFloat.pi {
                distance = 2.0 * CGFloat.pi - distance
            }
            if distance < minimumDistance {
                minimumDistance = distance
                result = i
            }
        }
        return CGFloat(result) / CGFloat(InstantVideoRadialStatusLine.segmentCount)
    }

    private static func position(progress: CGFloat) -> (index: Int, fraction: CGFloat) {
        let value = max(0.0, min(1.0, progress)) * CGFloat(self.segmentCount)
        let index = min(self.segmentCount - 1, Int(value))
        return (index, value - CGFloat(index))
    }

    /// The radius `turn` of the way around and its derivative by angle: a cubic B-spline over the samples.
    private static func sample(_ radii: [CGFloat], turn: CGFloat) -> (value: CGFloat, slope: CGFloat) {
        let count = radii.count
        guard count > 0 else {
            return (1.0, 0.0)
        }
        let position = turn * CGFloat(count)
        let index = Int(position)
        let t = position - CGFloat(index)
        let p0 = radii[(index + count - 1) % count]
        let p1 = radii[index % count]
        let p2 = radii[(index + 1) % count]
        let p3 = radii[(index + 2) % count]
        let s = 1.0 - t
        let w0 = s * s * s
        let w1 = 3.0 * t * t * t - 6.0 * t * t + 4.0
        let w2 = 3.0 * s * s * s - 6.0 * s * s + 4.0
        let w3 = t * t * t
        let value = (p0 * w0 + p1 * w1 + p2 * w2 + p3 * w3) / 6.0
        let slope = (s * s * (p1 - p0) + 2.0 * s * t * (p2 - p1) + t * t * (p3 - p2) + (p2 - p1)) * 0.5
        return (value, slope * CGFloat(count) / (2.0 * CGFloat.pi))
    }

    /// The tightest outward bend's radius, as a fraction of half the side; nil when nothing bends outwards.
    private static func minimumConvexRadius(_ radii: [CGFloat]) -> CGFloat? {
        let count = radii.count
        let scale = CGFloat(count) / (2.0 * CGFloat.pi)
        var result: CGFloat?
        for i in 0 ..< count {
            let current = radii[i]
            let previous = radii[(i + count - 1) % count]
            let next = radii[(i + 1) % count]
            let value = (current * 4.0 + previous + next) / 6.0
            let slope = scale * (next - previous) * 0.5
            let bend = scale * scale * (previous - 2.0 * current + next)
            let curvature = (value * value + 2.0 * slope * slope - value * bend) / pow(value * value + slope * slope, 1.5)
            if curvature > 0.0 {
                result = min(result ?? CGFloat.greatestFiniteMagnitude, 1.0 / curvature)
            }
        }
        return result
    }

    /// A periodic Gaussian blur, `sigma` in radians.
    private static func blurred(_ radii: [CGFloat], sigma: CGFloat) -> [CGFloat] {
        let count = radii.count
        let step = 2.0 * CGFloat.pi / CGFloat(count)
        let reach = min(count / 2, Int((3.0 * sigma / step).rounded(.up)))
        guard reach > 0 else {
            return radii
        }
        let weights = (-reach ... reach).map { exp(-pow(CGFloat($0) * step, 2.0) / (2.0 * sigma * sigma)) }
        let total = weights.reduce(0.0, +)
        return (0 ..< count).map { i in
            var sum: CGFloat = 0.0
            for k in -reach ... reach {
                sum += radii[(i + k + count) % count] * weights[k + reach]
            }
            return sum / total
        }
    }
}
