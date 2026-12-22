import PhotoResources
import TelegramCore
@testable import TelegramUniversalVideoContent
import XCTest

final class DualRoundVideoMotionTests: XCTestCase {
    private typealias Metadata = TelegramMediaVideoDisplayMetadata
    private let large = Metadata.Rect(x: 480, y: 480, w: 4800, h: 4800)
    private let small = Metadata.Rect(x: 5987, y: 227, w: 2267, h: 2267)

    private func event(_ pts: Int64, _ data: Metadata.Data, instant: Bool = false) -> Metadata.Event {
        return Metadata.Event(pts: pts, isInstant: instant, data: data)
    }

    private func motion(_ events: [Metadata.Event]) -> DualRoundVideoMotion {
        let initial = self.event(0, .trackMap(primary: self.large, secondary: self.small), instant: true)
        let metadata = Metadata(events: [initial] + events)
        return DualRoundVideoMotion(timeline: DualRoundVideoTimeline(metadata: metadata, duration: 15.583))
    }

    func testRevealUsesMediaTimeAndWaitsForCamera() {
        let motion = self.motion([
            self.event(1255, .layout(swapped: false, pip: true)),
            self.event(1800, .layout(swapped: false, pip: false))
        ])
        XCTAssertNil(motion.sample(at: 2.08) { _ in true }.state.pipRect)
        XCTAssertNil(motion.sample(at: 2.24) { _ in false }.state.pipRect)
        let sample = motion.sample(at: 2.24) { _ in true }
        XCTAssertEqual(sample.state.pipRect?.width, 226.7)
        XCTAssertGreaterThan(sample.layout.pipScale, 0)
        XCTAssertLessThan(sample.layout.pipScale, 1)
        XCTAssertEqual(motion.sample(at: 2.5) { _ in true }.layout.pipScale, 1)
        XCTAssertNotNil(motion.sample(at: 3.15) { _ in true }.state.pipRect)
        XCTAssertNil(motion.sample(at: 3.15) { _ in false }.state.pipRect)
        XCTAssertNil(motion.sample(at: 3.35) { _ in true }.state.pipRect)
    }

    func testDragAndReleaseAtSameTimestamp() {
        let motion = self.motion([
            self.event(0, .layout(swapped: false, pip: true)),
            self.event(2255, .pipMove(x: 4411, y: 1349)),
            self.event(2260, .pipMove(x: 4411, y: 1349)),
            self.event(2280, .pipMove(x: 4430, y: 1635)),
            self.event(2300, .pipMove(x: 4430, y: 1894)),
            self.event(2410, .pipMove(x: 4385, y: 2309)),
            self.event(2430, .pipMove(x: 4385, y: 2379)),
            self.event(2430, .pipCorner(left: false, bottom: false))
        ])
        func center(_ time: Double) -> CGPoint {
            return motion.sample(at: time) { _ in true }.layout.pipCenter
        }
        XCTAssertEqual(center(3.76).x, 0.819, accuracy: 0.001)
        XCTAssertEqual(center(3.76).y, 0.181, accuracy: 0.001)
        XCTAssertEqual(center(3.816667).y, 0.2676, accuracy: 0.001)
        XCTAssertEqual(center(4.05).y, 0.395625, accuracy: 0.001)
        XCTAssertGreaterThan(center(4.12).y, 0.182)
        XCTAssertLessThan(center(4.12).y, center(4.05).y)
        XCTAssertEqual(center(4.5).y, 0.181, accuracy: 0.001)
    }

    func testBothDirectionsKeepTheirCropsAcrossTheAtlasSwitch() {
        let motion = self.motion([
            self.event(0, .layout(swapped: false, pip: true)),
            self.event(0, .shape(.heart)),
            self.event(4761, .layout(swapped: true, pip: true)),
            self.event(4856, .trackMap(primary: self.small, secondary: self.large), instant: true),
            self.event(5356, .layout(swapped: false, pip: true)),
            self.event(5461, .trackMap(primary: self.large, secondary: self.small), instant: true)
        ])
        // Seek directly to each side of the handoff. The two maps arrive at different delays.
        for time in [8.093, 8.094, 9.101, 9.102] {
            let sample = motion.sample(at: time) { _ in true }
            XCTAssertEqual(sample.state.mainRect?.width, 480)
            XCTAssertEqual(sample.state.pipRect?.width, 226.7)
            let layout = sample.layout
            XCTAssertLessThan(layout.shapeFraction, 0.01)
            let distance = hypot(layout.mainCenter.x - layout.pipCenter.x, layout.mainCenter.y - layout.pipCenter.y)
            XCTAssertGreaterThan(distance, (layout.mainScale + layout.pipScale * DualRoundVideoMotion.diameter) / 2)
        }
        XCTAssertLessThan(motion.sample(at: 8.0) { _ in true }.layout.mainCenter.x, 0.45)
        XCTAssertGreaterThan(motion.sample(at: 8.2) { _ in true }.layout.mainCenter.y, 0.55)
        XCTAssertEqual(motion.sample(at: 8.4) { _ in true }.layout.shapeFraction, 1)
    }

    func testInstantSwapAndCornerSkipMotion() {
        let motion = self.motion([
            self.event(0, .layout(swapped: false, pip: true)),
            self.event(600, .layout(swapped: true, pip: true), instant: true),
            self.event(600, .pipCorner(left: true, bottom: true), instant: true)
        ])
        let sample = motion.sample(at: 1) { _ in true }
        XCTAssertEqual(sample.state.mainRect?.width, 226.7)
        XCTAssertEqual(sample.layout.mainScale, 1)
        XCTAssertEqual(sample.layout.pipCenter.x, 0.181, accuracy: 0.001)
        XCTAssertEqual(sample.layout.pipCenter.y, 0.819, accuracy: 0.001)
    }
}
