import Foundation
import PhotoResources
import TelegramCore

/// Camera geometry in units of the bubble's side. Sample it on the media clock so pauses, rate
/// changes and seeks do not leave independent layer animations running.
struct DualRoundVideoMotion {
    struct Layout: Equatable {
        var mainCenter = CGPoint(x: 0.5, y: 0.5)
        var mainScale: CGFloat = 1.0
        var shapeFraction: CGFloat = 1.0
        var pipCenter: CGPoint
        var pipScale: CGFloat = 1.0
        var showsPreviousMain = false
    }

    static let diameter: CGFloat = 0.362162162
    private static let radius = diameter * 0.5

    private struct Keyframe {
        var center: CGPoint
        var snap: (time: Double, from: CGPoint)?
        var swap: (start: Double, handoff: Double)?
        var visibilityTime: Double?
    }

    private let timeline: DualRoundVideoTimeline
    private let frames: [Keyframe]

    init(timeline: DualRoundVideoTimeline) {
        self.timeline = timeline
        var previous = timeline.initialState
        var frame = Keyframe(center: Self.center(previous))
        var frames = [frame]
        for (index, step) in timeline.steps.enumerated() {
            let state = step.state
            switch step.data {
            case .pipMove:
                frame.center = Self.center(state)
                frame.snap = nil
            case .pipCorner:
                let from = frame.center
                frame.center = Self.center(state)
                frame.snap = step.isInstant || !state.pip ? nil : (step.time, from)
            case .layout:
                if previous.swapped != state.swapped || previous.pip != state.pip {
                    frame.swap = nil
                    if previous.pip && state.pip && !step.isInstant {
                        // Hand the masks over on the actual atlas switch. Even a one-frame
                        // difference would zoom the player into the small slot and back.
                        var handoff = step.time + 0.17
                        for next in timeline.steps.dropFirst(index + 1) {
                            if next.time > step.time + 0.24 || next.state.swapped != state.swapped {
                                break
                            }
                            if case .trackMap = next.data, next.time >= step.time + 0.10, next.state.mainRect == previous.mainRect {
                                handoff = next.time
                                break
                            }
                        }
                        frame.swap = (step.time, handoff)
                    }
                    frame.visibilityTime = previous.pip != state.pip && previous.swapped == state.swapped && !step.isInstant ? step.time : nil
                }
            default:
                break
            }
            previous = state
            frames.append(frame)
        }
        self.frames = frames
    }

    private static func center(_ state: DualRoundVideoDisplayState) -> CGPoint {
        switch state.pipPosition {
        case let .corner(left, bottom):
            return CGPoint(x: left ? radius : 1 - radius, y: bottom ? 1 - radius : radius)
        case let .point(x, y):
            // A pipMove is a center in the atlas, in the same tenths of a pixel as trackMap.
            // Use the large slot even between layout.swapped and the subsequent trackMap.
            var slot = state.primary ?? .zero
            if let secondary = state.secondary, secondary.width > slot.width {
                slot = secondary
            }
            guard slot.width > 0, slot.height > 0 else {
                return CGPoint(x: 1 - radius, y: radius)
            }
            let u = (CGFloat(x) / 10 - slot.minX) / slot.width
            let v = (CGFloat(y) / 10 - slot.minY) / slot.height
            return CGPoint(x: min(1 - radius, max(radius, u)), y: min(1 - radius, max(radius, v)))
        }
    }

    /// Returns the crops for the current video frame and the geometry of the two masks.
    func sample(at time: Double, pipAvailable: (DualRoundVideoDisplayState) -> Bool) -> (state: DualRoundVideoDisplayState, index: Int, layout: Layout) {
        var (state, index) = self.timeline.state(at: time)
        let frame = self.frames[index + 1]
        var scale: CGFloat = state.pip ? 1 : 0
        if let start = frame.visibilityTime, time < start + 0.32 {
            let t = CGFloat((time - start) / 0.32)
            let progress = Self.smoothStep(t)
            scale = state.pip ? progress : 1 - progress
            // A closing camera may stop producing frames before the animation finishes.
            state.pip = scale > 0
        }
        guard state.pipRect != nil, pipAvailable(state) else {
            state.pip = false
            return (state, index, Layout(pipCenter: .zero))
        }
        var layout = self.layout(at: time, index: index)
        if scale < 1 {
            layout.pipScale *= scale
            layout.pipCenter.x += (layout.pipCenter.x - 0.5) * 0.25 * (1 - scale)
            layout.pipCenter.y += (layout.pipCenter.y - 0.5) * 0.25 * (1 - scale)
        }
        if layout.showsPreviousMain {
            // Keep the outgoing camera in the large mask until the two circles have parted.
            // Read the track map from this frame, even when seeking into a swap.
            state.swapped.toggle()
        }
        return (state, index, layout)
    }

    private func layout(at time: Double, index: Int) -> Layout {
        let frame = self.frames[index + 1]
        var center = frame.center
        if let snap = frame.snap, time < snap.time + 0.3 {
            let remaining = pow(1 - CGFloat((time - snap.time) / 0.3), 3)
            center.x += (snap.from.x - center.x) * remaining
            center.y += (snap.from.y - center.y) * remaining
        } else if index >= 0, index + 1 < self.timeline.steps.count {
            let step = self.timeline.steps[index]
            let next = self.timeline.steps[index + 1]
            if case .pipMove = step.data, case .pipMove = next.data, !next.isInstant, next.time > step.time {
                let fraction = CGFloat((time - step.time) / (next.time - step.time))
                let target = self.frames[index + 2].center
                center.x += (target.x - center.x) * fraction
                center.y += (target.y - center.y) * fraction
            }
        }
        if let swap = frame.swap, time < swap.start + 0.34 {
            let first = time < swap.handoff
            let end = swap.start + 0.34
            let t = first ? (time - swap.start) / (swap.handoff - swap.start) : (end - time) / (end - swap.handoff)
            return Self.swap(center: center, first: first, t: Self.smoothStep(CGFloat(t)))
        }
        return Layout(pipCenter: center)
    }

    private static func smoothStep(_ t: CGFloat) -> CGFloat {
        return t * t * (3 - 2 * t)
    }

    /// The two halves mirror each other. At the handoff the two circles are separated,
    /// so changing which camera is drawn above the other does not change any overlap.
    private static func swap(center: CGPoint, first: Bool, t: CGFloat) -> Layout {
        let u = 1 - t
        let dx: CGFloat = center.x < 0.5 ? -1 : 1
        let dy: CGFloat = center.y < 0.5 ? -1 : 1
        let sign: CGFloat = first ? 1 : -1
        let split: CGFloat = 0.17
        let middleDiameter: CGFloat = 0.42

        // For a top-right PiP, the outgoing picture moves up and left, then crosses the
        // top, while the incoming picture arcs down the right edge and grows from below.
        let main = CGPoint(
            x: 0.5 - dx * sign * (split * t * t + 0.32 * u * t),
            y: 0.5 + dy * sign * (split * t * t + 0.32 * u * t)
        )
        let pip = CGPoint(
            x: u * u * center.x + 2 * u * t * (0.5 + dx * (first ? 0.35 : -0.13)) + t * t * (0.5 + sign * dx * split),
            y: u * u * center.y + 2 * u * t * (0.5 + dy * (first ? -0.13 : 0.35)) + t * t * (0.5 - sign * dy * split)
        )
        return Layout(
            mainCenter: main,
            mainScale: middleDiameter + (1 - middleDiameter) * u * u,
            shapeFraction: u * u,
            pipCenter: pip,
            pipScale: 1 + (middleDiameter / diameter - 1) * t * t,
            showsPreviousMain: first
        )
    }
}
