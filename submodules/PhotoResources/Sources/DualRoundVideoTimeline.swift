import Foundation
import UIKit
import TelegramCore

/// The state of a two-camera round video at one moment, read off its display events
/// (`TelegramMediaVideoDisplayMetadata`, layer 240).
public struct DualRoundVideoDisplayState: Equatable {
    public enum PipPosition: Equatable {
        case corner(left: Bool, bottom: Bool)
        /// A free position the sender dragged the picture-in-picture to, in the units of the event.
        case point(x: Int32, y: Int32)
    }

    /// The two camera pictures inside a decoded frame, in the frame's pixels. The events carry tenths of a pixel: a
    /// frame is an atlas, the large camera in a big square and the other in a small one beside it, each surrounded by
    /// a band of its own edge pixels (48 px around the large one), so sampling never bleeds into the other.
    public var primary: CGRect?
    public var secondary: CGRect?
    /// The secondary camera is the large one.
    public var swapped: Bool
    /// Both cameras are shown, the small one as a picture-in-picture.
    public var pip: Bool
    public var shape: TelegramMediaVideoDisplayMetadata.Shape
    public var pipPosition: PipPosition

    public static let initial = DualRoundVideoDisplayState(primary: nil, secondary: nil, swapped: false, pip: false, shape: .circle, pipPosition: .corner(left: false, bottom: false))

    /// The rectangle of the frame shown large.
    public var mainRect: CGRect? {
        if self.swapped, let secondary = self.secondary {
            return secondary
        }
        return self.primary
    }

    /// The rectangle of the frame shown as the picture-in-picture, if one is shown.
    public var pipRect: CGRect? {
        guard self.pip else {
            return nil
        }
        return self.swapped ? self.primary : self.secondary
    }
}

/// Replays a video's display events against its playback position.
public final class DualRoundVideoTimeline {
    public struct Step {
        public let time: Double
        public let isInstant: Bool
        public let state: DualRoundVideoDisplayState
    }

    public let steps: [Step]
    public let initialState: DualRoundVideoDisplayState

    /// Whether the metadata describes anything a plain round video would not show.
    public let isDual: Bool

    public init(metadata: TelegramMediaVideoDisplayMetadata, duration: Double) {
        let events = metadata.events.sorted(by: { $0.pts < $1.pts })
        let scale = DualRoundVideoTimeline.ptsScale(events: events, duration: duration)

        var state = DualRoundVideoDisplayState.initial
        var steps: [Step] = []
        var initialState = state
        var isDual = false
        for event in events {
            switch event.data {
            case let .trackMap(primary, secondary):
                state.primary = DualRoundVideoTimeline.pixelRect(primary)
                state.secondary = secondary.flatMap(DualRoundVideoTimeline.pixelRect)
                if secondary != nil {
                    isDual = true
                }
            case let .layout(swapped, pip):
                state.swapped = swapped
                state.pip = pip
            case let .shape(shape):
                state.shape = shape
                if shape != .circle {
                    isDual = true
                }
            case let .pipMove(x, y):
                state.pipPosition = .point(x: x, y: y)
            case let .pipCorner(left, bottom):
                state.pipPosition = .corner(left: left, bottom: bottom)
            }
            let time = Double(event.pts) * scale
            if time <= 0.0001 && steps.isEmpty {
                initialState = state
            } else if let last = steps.last, abs(last.time - time) < 0.0001 {
                steps[steps.count - 1] = Step(time: time, isInstant: last.isInstant && event.isInstant, state: state)
            } else {
                steps.append(Step(time: time, isInstant: event.isInstant, state: state))
            }
        }
        if steps.isEmpty {
            initialState = state
        }
        self.initialState = initialState
        self.steps = steps
        self.isDual = isDual
    }

    private static func pixelRect(_ rect: TelegramMediaVideoDisplayMetadata.Rect) -> CGRect {
        return CGRect(x: CGFloat(rect.x) / 10.0, y: CGFloat(rect.y) / 10.0, width: CGFloat(rect.w) / 10.0, height: CGFloat(rect.h) / 10.0)
    }

    /// Seconds per pts unit: milliseconds in the videos seen so far; another unit is picked only if the last event
    /// would otherwise fall past the end.
    private static func ptsScale(events: [TelegramMediaVideoDisplayMetadata.Event], duration: Double) -> Double {
        guard let maxPts = events.map({ $0.pts }).max(), maxPts > 0, duration > 0.0 else {
            return 1.0 / 1000.0
        }
        let limit = duration * 1.05 + 0.05
        for candidate in [1.0 / 1000.0, 1.0 / 1_000_000.0, 1.0 / 90_000.0] where Double(maxPts) * candidate <= limit {
            return candidate
        }
        return 1.0 / 1_000_000.0
    }

    /// The state in effect at `time`, and the index of the step it comes from (-1 for the initial one).
    public func state(at time: Double) -> (state: DualRoundVideoDisplayState, index: Int) {
        var result = self.initialState
        var index = -1
        for i in 0 ..< self.steps.count {
            if self.steps[i].time <= time {
                result = self.steps[i].state
                index = i
            } else {
                break
            }
        }
        return (result, index)
    }
}

/// The shapes' outlines, built as the official 13.5.2 client builds its `DualRoundVideoShapeProfile`s.
///
/// Each covers about as much as the circle inscribed in the bubble rather than fitting its square, so a shape may reach
/// a little past the square, where the frame's band of edge pixels fills it.
public enum DualRoundVideoShapePath {
    public static let sampleCount = 512

    private static let circleRadii = Array(repeating: CGFloat(1.0), count: sampleCount)
    private static let squircleRadii = normalized((0 ..< sampleCount).map { i in
        let a = angle(i)
        return pow(pow(abs(cos(a)), 3.5) + pow(abs(sin(a)), 3.5), -1.0 / 3.5)
    })
    private static let hexagonRadii = normalized(symmetrized(blurred(roundedHexagonRadii(cornerRadius: 0.3), sigma: 0.04)))
    private static let heartShapeRadii = normalized(symmetrized(blurred(softenedHeartRadii(), sigma: 0.12)))

    /// The radius at each sample angle, as a fraction of half the side.
    public static func radii(shape: TelegramMediaVideoDisplayMetadata.Shape) -> [CGFloat] {
        switch shape {
        case .circle:
            return circleRadii
        case .squircle:
            return squircleRadii
        case .hexagon:
            return hexagonRadii
        case .heart:
            return heartShapeRadii
        }
    }

    /// The scale that keeps the shape inside its square, for a picture that cannot reach past its bounds.
    public static func fittingScale(shape: TelegramMediaVideoDisplayMetadata.Shape) -> CGFloat {
        let (x, y) = extents(radii(shape: shape))
        return 1.0 / max(1.0, x, y)
    }

    /// How far the shapes reach above and below their square, as fractions of its side.
    public static func verticalOverflow(shapes: [TelegramMediaVideoDisplayMetadata.Shape]) -> (top: CGFloat, bottom: CGFloat) {
        var top: CGFloat = 1.0
        var bottom: CGFloat = 1.0
        for shape in shapes {
            let radii = radii(shape: shape)
            for i in 0 ..< radii.count {
                let y = sin(angle(i)) * radii[i]
                top = max(top, -y)
                bottom = max(bottom, y)
            }
        }
        return ((top - 1.0) * 0.5, (bottom - 1.0) * 0.5)
    }

    /// The lowest center on the shape's vertical axis in `rect` for a round badge, so that every part of the outline is
    /// at least `clearance` away from it.
    public static func badgeCenterY(shape: TelegramMediaVideoDisplayMetadata.Shape, in rect: CGRect, clearance: CGFloat) -> CGFloat {
        let half = min(rect.width, rect.height) * 0.5
        let radii = radii(shape: shape)
        // The shape is symmetric: its lower right quarter is enough.
        let points = (sampleCount / 4 ... sampleCount / 2).map { i in
            return CGPoint(x: cos(angle(i)) * radii[i] * half, y: rect.midY + sin(angle(i)) * radii[i] * half)
        }
        var y = (points.map(\.y).max() ?? rect.maxY) - clearance
        // The tolerance keeps a circle's badge exactly where it was.
        while y > rect.midY, points.contains(where: { hypot($0.x, $0.y - y) < clearance - 0.05 }) {
            y -= 0.5
        }
        return y
    }

    /// The outline for `radii` inside `rect`, as straight segments between the samples.
    public static func path(radii: [CGFloat], in rect: CGRect, inset: CGFloat = 0.0) -> CGPath {
        let path = CGMutablePath()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let half = max(0.0, min(rect.width, rect.height) / 2.0 - inset)
        for i in 0 ..< radii.count {
            let a = angle(i)
            let point = CGPoint(x: center.x + cos(a) * radii[i] * half, y: center.y + sin(a) * radii[i] * half)
            if i == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        path.closeSubpath()
        return path
    }

    public static func path(shape: TelegramMediaVideoDisplayMetadata.Shape, in rect: CGRect, inset: CGFloat = 0.0) -> CGPath {
        return path(radii: radii(shape: shape), in: rect, inset: inset)
    }

    /// Sample `i`'s angle: the first straight up, then clockwise on screen.
    private static func angle(_ i: Int) -> CGFloat {
        return -CGFloat.pi / 2.0 + CGFloat(i) * 2.0 * CGFloat.pi / CGFloat(sampleCount)
    }

    /// Pointy top, the vertices one unit from the center before their rounding.
    private static func roundedHexagonRadii(cornerRadius: CGFloat) -> [CGFloat] {
        let sector = CGFloat.pi / 3.0
        let cornerDistance = 1.0 - cornerRadius / cos(sector / 2.0)
        let cornerEnd = atan2(cornerRadius * sin(sector / 2.0), cornerDistance + cornerRadius * cos(sector / 2.0))
        return (0 ..< sampleCount).map { i in
            let turn = CGFloat(i) * 2.0 * CGFloat.pi / CGFloat(sampleCount)
            let offVertex = abs(turn - (turn / sector).rounded() * sector)
            if offVertex < cornerEnd {
                let side = cornerDistance * sin(offVertex)
                return cornerDistance * cos(offVertex) + sqrt(cornerRadius * cornerRadius - side * side)
            } else {
                return cos(sector / 2.0) / cos(sector / 2.0 - offVertex)
            }
        }
    }

    /// The classic parametric heart around its center of mass, drawn halfway to a circle.
    private static func softenedHeartRadii() -> [CGFloat] {
        let count = 2000
        var points: [CGPoint] = (0 ..< count).map { i in
            let t = CGFloat(i) * 2.0 * CGFloat.pi / CGFloat(count)
            let x = 16.0 * pow(sin(t), 3.0)
            let y = 13.0 * cos(t) - 5.0 * cos(2.0 * t) - 2.0 * cos(3.0 * t) - cos(4.0 * t)
            return CGPoint(x: x, y: -y)
        }
        var doubleArea: CGFloat = 0.0
        var sum = CGPoint()
        for i in 0 ..< count {
            let from = points[i]
            let to = points[(i + 1) % count]
            let cross = from.x * to.y - to.x * from.y
            doubleArea += cross
            sum.x += (from.x + to.x) * cross
            sum.y += (from.y + to.y) * cross
        }
        let center = CGPoint(x: sum.x / (3.0 * doubleArea), y: sum.y / (3.0 * doubleArea))
        points = points.map { CGPoint(x: $0.x - center.x, y: $0.y - center.y) }

        // Where the ray at each sample's angle leaves the heart.
        let step = 2.0 * CGFloat.pi / CGFloat(sampleCount)
        var radii = Array(repeating: CGFloat(0.0), count: sampleCount)
        for i in 0 ..< count {
            let from = points[i]
            let to = points[(i + 1) % count]
            let start = atan2(from.y, from.x) + CGFloat.pi / 2.0
            var delta = atan2(to.y, to.x) + CGFloat.pi / 2.0 - start
            if delta > CGFloat.pi {
                delta -= 2.0 * CGFloat.pi
            } else if delta < -CGFloat.pi {
                delta += 2.0 * CGFloat.pi
            }
            let first = Int((min(start, start + delta) / step).rounded(.up))
            let last = Int((max(start, start + delta) / step).rounded(.down))
            guard first <= last else {
                continue
            }
            for j in first ... last {
                let index = ((j % sampleCount) + sampleCount) % sampleCount
                let a = angle(index)
                let direction = CGPoint(x: to.x - from.x, y: to.y - from.y)
                let denominator = direction.y * cos(a) - direction.x * sin(a)
                guard abs(denominator) > 1.0e-12 else {
                    continue
                }
                let share = max(0.0, min(1.0, (from.x * sin(a) - from.y * cos(a)) / denominator))
                radii[index] = max(radii[index], cos(a) * (from.x + direction.x * share) + sin(a) * (from.y + direction.y * share))
            }
        }
        let maximum = radii.max() ?? 1.0
        return radii.map { $0 / maximum * 0.52 + 0.48 }
    }

    /// A periodic Gaussian blur, `sigma` in radians.
    private static func blurred(_ radii: [CGFloat], sigma: CGFloat) -> [CGFloat] {
        let count = radii.count
        let step = 2.0 * CGFloat.pi / CGFloat(count)
        let reach = Int((3.0 * sigma / step).rounded(.up))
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

    private static func symmetrized(_ radii: [CGFloat]) -> [CGFloat] {
        return (0 ..< radii.count).map { (radii[$0] + radii[(radii.count - $0) % radii.count]) * 0.5 }
    }

    /// Scales the profile to the unit circle's area, but no wider than 1.06 and no taller than 1.15.
    private static func normalized(_ radii: [CGFloat]) -> [CGFloat] {
        let meanSquare = radii.reduce(0.0, { $0 + $1 * $1 }) / CGFloat(radii.count)
        let (x, y) = extents(radii)
        let scale = min(1.0 / sqrt(meanSquare), 1.06 / x, 1.15 / y)
        return radii.map { $0 * scale }
    }

    private static func extents(_ radii: [CGFloat]) -> (x: CGFloat, y: CGFloat) {
        var maxX: CGFloat = 0.0
        var maxY: CGFloat = 0.0
        for i in 0 ..< radii.count {
            let a = angle(i)
            maxX = max(maxX, abs(cos(a) * radii[i]))
            maxY = max(maxY, abs(sin(a) * radii[i]))
        }
        return (maxX, maxY)
    }
}
