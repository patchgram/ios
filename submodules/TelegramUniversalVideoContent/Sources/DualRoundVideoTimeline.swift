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

/// The shapes as radius profiles around the center, like the official client's `DualRoundVideoShapeProfile`: every
/// shape is the same number of points, so a change of shape morphs point by point, and the playback progress runs
/// along the same outline, from the top, clockwise.
public enum DualRoundVideoShapePath {
    public static let sampleCount = 180

    private static let circleRadii = makeRadii(shape: .circle)
    private static let squircleRadii = makeRadii(shape: .squircle)
    private static let hexagonRadii = makeRadii(shape: .hexagon)
    private static let heartShapeRadii = makeRadii(shape: .heart)

    /// The radius at each sample angle, as a fraction of half the side; the shape fits the square exactly.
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

    private static func makeRadii(shape: TelegramMediaVideoDisplayMetadata.Shape) -> [CGFloat] {
        let n = sampleCount
        var radii: [CGFloat]
        switch shape {
        case .circle:
            radii = Array(repeating: 1.0, count: n)
        case .squircle:
            radii = (0 ..< n).map { i in
                let a = angle(i)
                let p: CGFloat = 4.2
                let c = pow(abs(cos(a)), p)
                let s = pow(abs(sin(a)), p)
                return pow(c + s, -1.0 / p)
            }
        case .hexagon:
            // Pointy top: a vertex straight up, the edges' normals 30° off the vertices.
            let apothem = cos(CGFloat.pi / 6.0)
            radii = (0 ..< n).map { i in
                let a = angle(i) + CGFloat.pi / 2.0
                let sector = CGFloat.pi / 3.0
                var local = a.truncatingRemainder(dividingBy: sector)
                if local < 0.0 {
                    local += sector
                }
                return apothem / cos(local - sector / 2.0)
            }
            radii = smooth(radii, passes: 3, radius: 3)
        case .heart:
            radii = heartRadii()
            radii = smooth(radii, passes: 1, radius: 1)
        }
        return fitToSquare(radii)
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

    private static func smooth(_ values: [CGFloat], passes: Int, radius: Int) -> [CGFloat] {
        var result = values
        let n = values.count
        for _ in 0 ..< passes {
            var next = result
            for i in 0 ..< n {
                var sum: CGFloat = 0.0
                for k in -radius ... radius {
                    sum += result[(i + k + n) % n]
                }
                next[i] = sum / CGFloat(2 * radius + 1)
            }
            result = next
        }
        return result
    }

    /// Scales the profile so its outline touches the square's sides.
    private static func fitToSquare(_ radii: [CGFloat]) -> [CGFloat] {
        var maxX: CGFloat = 0.0
        var maxY: CGFloat = 0.0
        for i in 0 ..< radii.count {
            let a = angle(i)
            maxX = max(maxX, abs(cos(a) * radii[i]))
            maxY = max(maxY, abs(sin(a) * radii[i]))
        }
        let scale = 1.0 / max(maxX, maxY, 0.0001)
        return radii.map { $0 * scale }
    }

    private static func heartRadii() -> [CGFloat] {
        // The classic parametric heart, centered on its bounding box, read as the farthest point in each direction.
        var points: [CGPoint] = []
        let steps = 4000
        for j in 0 ..< steps {
            let t = CGFloat(j) / CGFloat(steps) * 2.0 * CGFloat.pi
            let x = 16.0 * pow(sin(t), 3.0)
            let y = 13.0 * cos(t) - 5.0 * cos(2.0 * t) - 2.0 * cos(3.0 * t) - cos(4.0 * t)
            points.append(CGPoint(x: x, y: -y))
        }
        let minX = points.map(\.x).min() ?? 0.0
        let maxX = points.map(\.x).max() ?? 0.0
        let minY = points.map(\.y).min() ?? 0.0
        let maxY = points.map(\.y).max() ?? 0.0
        let center = CGPoint(x: (minX + maxX) / 2.0, y: (minY + maxY) / 2.0 + (maxY - minY) * 0.04)
        let n = sampleCount
        var radii = Array(repeating: CGFloat(-1.0), count: n)
        for point in points {
            let dx = point.x - center.x
            let dy = point.y - center.y
            var a = atan2(dy, dx) + CGFloat.pi / 2.0
            if a < 0.0 {
                a += 2.0 * CGFloat.pi
            }
            let index = Int((a / (2.0 * CGFloat.pi) * CGFloat(n)).rounded()) % n
            radii[index] = max(radii[index], sqrt(dx * dx + dy * dy))
        }
        // Fill any empty direction from its neighbours.
        for i in 0 ..< n where radii[i] < 0.0 {
            var left = (i + n - 1) % n
            while radii[left] < 0.0 { left = (left + n - 1) % n }
            var right = (i + 1) % n
            while radii[right] < 0.0 { right = (right + 1) % n }
            radii[i] = (radii[left] + radii[right]) / 2.0
        }
        return radii
    }
}
