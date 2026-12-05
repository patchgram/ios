import UIKit
import UIKit.UIGestureRecognizerSubclass

/// A pan recognizer that also reports raw touch-down / touch-up. A scroll view uses these to "catch"
/// moving content the instant a finger lands — the pan itself only begins after the ~10px hysteresis,
/// so it can't do this — and to resume a bounce when a tap lifts without a drag. Pan behaviour is
/// otherwise unchanged (we always call `super`).
///
/// Indirect scroll (trackpad two-finger, mouse wheel) sends no `UITouch`, so the touch-down catch above
/// doesn't fire for it; the scroll view catches at the start of an indirect scroll via the public
/// `UIGestureRecognizerDelegate` `gestureRecognizer(_:shouldReceive:)` (UIEvent) callback instead.
final class PhysicsPanGestureRecognizer: UIPanGestureRecognizer {
    /// Fired the instant a finger lands (before the pan recognizes a drag), carrying the touch
    /// event's timestamp — the analogue of `-[UIScrollView _beginTrackingWithEvent:]` reading
    /// `event.timestamp`, which shares `CACurrentMediaTime`'s timebase.
    var onTouchDown: ((TimeInterval) -> Void)?
    /// Fired when a finger lifts / the touch is cancelled.
    var onTouchUp: (() -> Void)?

    /// `true` while the current gesture has delivered no `UITouch` — i.e. an indirect scroll, trackpad
    /// or mouse wheel (which fires no `touchesBegan`). The scroll view uses it to pick the looser
    /// trackpad overscroll rubber-band coefficient. Assumed `true` at gesture start and cleared by the
    /// first real touch; `reset()` restores it between gestures.
    private(set) var isIndirectScroll = true

    /// A touch went down and its lift has not been reported yet.
    private var touchIsDown = false

    /// Fingers currently on the recognizer. The engine's touch-down and touch-up describe the FIRST finger landing and
    /// the LAST one lifting: a second finger joining a drag, or one of two lifting while the other keeps dragging, is
    /// neither. Reporting each finger made a two-finger drag look like a fresh tap to the engine (`noteTouchDown`
    /// clears `sawDrag`), so the next lift of either finger resumed the edge bounce in the middle of the drag, and the
    /// bounce's driver and the still-moving drag wrote the offset in turn: a two-finger scroll at an edge jerked back
    /// and forth.
    private var activeTouchCount = 0

    /// When this returns `true`, the recognizer recognizes immediately on touch-down (no ~10px
    /// hysteresis) — the scroll view/engine sets it while content is MOVING, so a finger landing on
    /// moving content grabs the scroll at once (UIScrollView's no-deadzone behaviour). The forced
    /// `.began` is also what lets a stopping tap be absorbed: the engine grants no gesture
    /// simultaneity, so UIKit's plain exclusion fails the content recognizer the moment this pan
    /// begins. A `nil`/`false` closure leaves the normal pan hysteresis intact, so taps with the
    /// content at rest pass through.
    var shouldBeginImmediately: (() -> Bool)?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        if #available(iOS 13.4, *) {
            // Indirect scroll: trackpad two-finger (.continuous) and mouse wheel (.discrete). Without
            // .discrete a wheel never reaches the pan, and the chat history does not scroll on iPad.
            allowedScrollTypesMask = .all
        }
    }

    override func reset() {
        super.reset()
        isIndirectScroll = true                // next gesture is indirect until a touch proves otherwise
        activeTouchCount = 0
        // A pan that failed (another recognizer won the touch: a row's swipe, a pager, swipe to reply) receives no
        // `touchesEnded`, so the engine would never hear the finger lift and content it caught overscrolled at
        // touch-down would stay off its edge. The reset is the failed pan's last notice of the touch: report the lift.
        if touchIsDown {
            noteTouchUp()
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        isIndirectScroll = false               // a real touch landed → this is a direct (finger) gesture
        guard noteTouchesBegan(count: touches.count, timestamp: event.timestamp) else {
            return                             // a finger joining one already down: not a new touch-down
        }
        // Grab moving content the instant the finger lands (no hysteresis). Evaluated AFTER onTouchDown
        // so onTouchDown must not have already stopped the motion — the engine no longer catches there.
        if shouldBeginImmediately?() == true { state = .began }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        noteTouchesLifted(count: touches.count)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        noteTouchesLifted(count: touches.count)
    }

    /// `count` fingers landed. Reports the touch-down only for the first of them; returns whether it did.
    @discardableResult
    func noteTouchesBegan(count: Int, timestamp: TimeInterval) -> Bool {
        let wasDown = activeTouchCount > 0
        activeTouchCount += count
        guard !wasDown else { return false }
        noteTouchDown(timestamp: timestamp)
        return true
    }

    /// `count` fingers lifted. Reports the touch-up only once the last one has.
    func noteTouchesLifted(count: Int) {
        activeTouchCount = max(0, activeTouchCount - count)
        if activeTouchCount == 0, touchIsDown {
            noteTouchUp()
        }
    }

    /// Touch delivery, separate from the touch handlers so tests can drive it (they cannot make a `UITouch`).
    func noteTouchDown(timestamp: TimeInterval) {
        touchIsDown = true
        onTouchDown?(timestamp)
    }

    func noteTouchUp() {
        touchIsDown = false
        onTouchUp?()
    }
}
