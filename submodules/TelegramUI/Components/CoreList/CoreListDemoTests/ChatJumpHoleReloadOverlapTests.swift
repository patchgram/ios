import XCTest
import UIKit
@testable import CoreListDemo

/// The chat's jump to the newest messages from deep in the history, when the newest messages are not
/// loaded yet (a chat opened at its first unread message, right after switching accounts). The jump
/// lands on the few messages the chat list already knew, and the history fills the hole behind them
/// a moment later — while the carousel is still travelling. The chat sends that fill as a reload with
/// no scroll target and a stationary range (`ChatHistoryViewTransitionReason.HoleReload`, mapped to
/// `.preserveVisibleContent`). The window the jump left must not be drawn over the live rows.
final class ChatJumpHoleReloadOverlapTests: XCTestCase {
    private final class Item: CoreListItem {
        let id: Int

        var identity: AnyHashable { id }

        init(id: Int) { self.id = id }

        func view() -> UIView & CoreListItemView { FixedHeightItemView(height: 50) }

        func isEqual(to other: CoreListItem) -> Bool { (other as? Item)?.id == id }
    }

    private func makeFixture() -> VirtualListFixture {
        VirtualListFixture(viewport: CGSize(width: 390, height: 800),
                           items: (0..<400).map { Item(id: $0) },
                           preloadMargin: 200)
    }

    /// Total height, within the viewport, where a departed row is drawn on top of a live row.
    private func visibleStaleOverlap(_ fixture: VirtualListFixture) -> CGFloat {
        let height = fixture.listView.logicalSize.height
        func clipped(_ lower: CGFloat, _ upper: CGFloat) -> ClosedRange<CGFloat>? {
            let low = max(0, lower), high = min(height, upper)
            return low < high ? low...high : nil
        }
        let ghosts = fixture.ghostMemberViews.compactMap { view -> ClosedRange<CGFloat>? in
            guard let y = fixture.driver.exitScreenY(view: view) else { return nil }
            return clipped(y, y + view.bounds.height)
        }
        let lives = fixture.activeWindow.items.compactMap { item -> ClosedRange<CGFloat>? in
            guard let frame = fixture.screenFrame(forIndex: item.index) else { return nil }
            return clipped(frame.minY, frame.maxY)
        }
        var total: CGFloat = 0
        for ghost in ghosts {
            for live in lives {
                total += max(0, min(ghost.upperBound, live.upperBound)
                    - max(ghost.lowerBound, live.lowerBound))
            }
        }
        return total
    }

    /// Jumps from the middle of the history to the newest `known` messages, fills the hole behind them
    /// `fillAfter` into the travel, and returns the worst stale-over-live overlap seen afterwards.
    private func peakOverlap(known: Int,
                             filled: Int,
                             duration: TimeInterval,
                             fillAfter: TimeInterval,
                             fillTransition: CoreListTransition) -> (peak: CGFloat, ghostFrames: Int) {
        let fixture = makeFixture()
        // At the first unread message, deep in the history (chat index 0 is the newest message).
        fixture.listView.applyChanges(scrollTo: .init(index: 250, pointOffset: 0),
                                      transition: .easeInOut(duration: 0))

        // Scroll to bottom: a new history whose loaded part is only the newest messages.
        let newest = (0..<known).map { Item(id: 10_000 + $0) }
        fixture.listView.applyChanges(
            items: newest,
            scrollTo: .init(index: 0, direction: .backward, resolve: { _, _ in 0 }),
            transition: .easeInOut(duration: duration)
        )

        var peak: CGFloat = 0
        var ghostFrames = 0
        var elapsed: TimeInterval = 0
        var filledHole = false
        while elapsed < duration + 1.0 {
            if !filledHole && elapsed >= fillAfter {
                filledHole = true
                // The hole behind them fills: the same newest messages, older ones after them.
                fixture.listView.applyChanges(
                    items: (0..<filled).map { Item(id: 10_000 + $0) },
                    anchorMode: .preserveVisibleContent,
                    transition: fillTransition
                )
            }
            if !fixture.ghostMemberViews.isEmpty { ghostFrames += 1 }
            peak = max(peak, visibleStaleOverlap(fixture))
            fixture.tick(dt: 1.0 / 60)
            elapsed += 1.0 / 60
        }
        return (peak, ghostFrames)
    }

    private func assertNoOverlap(known: Int,
                                 filled: Int,
                                 duration: TimeInterval,
                                 fillAfter: TimeInterval,
                                 fillTransition: CoreListTransition,
                                 file: StaticString = #filePath,
                                 line: UInt = #line) {
        let result = peakOverlap(known: known, filled: filled, duration: duration, fillAfter: fillAfter, fillTransition: fillTransition)
        XCTAssertGreaterThan(result.ghostFrames, 3,
                             "the jump was never observed with the departed window on screen",
                             file: file, line: line)
        XCTAssertLessThanOrEqual(result.peak, 1e-6,
                                 "the departed window drawn over live rows (peak \(result.peak))",
                                 file: file, line: line)
    }

    func testHoleFillsImmediatelyMidFlight() {
        assertNoOverlap(known: 3, filled: 40, duration: 0.5, fillAfter: 0.15, fillTransition: .easeInOut(duration: 0))
    }

    func testHoleFillsAnimatedMidFlight() {
        assertNoOverlap(known: 3, filled: 40, duration: 0.5, fillAfter: 0.15, fillTransition: .easeInOut(duration: 0.3))
    }

    func testHoleFillsEarlyInALongFlight() {
        assertNoOverlap(known: 3, filled: 40, duration: 1.15, fillAfter: 0.05, fillTransition: .easeInOut(duration: 0))
    }

    func testHoleFillsLateInTheFlight() {
        assertNoOverlap(known: 3, filled: 40, duration: 0.5, fillAfter: 0.45, fillTransition: .easeInOut(duration: 0))
    }

    /// Control: the fill lands after the travel has settled.
    func testHoleFillsAfterTheFlight() {
        let result = peakOverlap(known: 3, filled: 40, duration: 0.5, fillAfter: 0.8, fillTransition: .easeInOut(duration: 0))
        XCTAssertLessThanOrEqual(result.peak, 1e-6, "peak \(result.peak)")
    }
}
