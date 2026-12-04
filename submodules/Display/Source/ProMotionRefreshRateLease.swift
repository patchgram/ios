import Foundation
import UIKit

/// Holds a ProMotion screen at its maximum refresh rate for the length of one interaction: a finger
/// drag, a pan, or a bounded animation that follows one (a spring back, a menu opening).
///
/// Without it, iOS judges the needed rate from what it sees changing, and app-driven motion that is
/// not a `UIScrollView` deceleration or a pinned Core Animation animation drops to 60–90 Hz while the
/// finger moves: a folder swipe, swipe to reply, a context menu's press and its transitions.
///
/// Ported from Swiftgram's ProMotion fix, https://github.com/Swiftgram/Telegram-iOS/pull/225 (always on
/// here, with no setting; built on the shared driver instead of a display link per lease).
///
/// A lease rides `SharedDisplayLinkDriver`'s `requiresMaximumFrameRate`, the same hint the lists'
/// drags already use, so it adds no display link of its own. It never outlives its interaction: it
/// ends when `end()` is called, when its owner goes away, when its view leaves the window or hides,
/// when the scroll view it follows stops moving, when the gesture it follows ends, or at the deadline
/// `hold(in:for:)` set. It does nothing on screens of 60 Hz and below and in Low Power Mode (which it
/// also checks on every frame, so turning Low Power Mode on ends a running lease).
public final class ProMotionRefreshRateLease {
    /// The pinned range for the main screen, or nil where pinning must not happen: a screen of 60 Hz or
    /// less, iOS before 15, or Low Power Mode.
    public static func pinnedFrameRateRange(screen: UIScreen? = nil) -> CAFrameRateRange? {
        guard #available(iOS 15.0, iOSApplicationExtension 15.0, *) else {
            return nil
        }
        if ProcessInfo.processInfo.isLowPowerModeEnabled {
            return nil
        }
        let maxFps = Float((screen ?? UIScreen.main).maximumFramesPerSecond)
        guard maxFps > 61.0 else {
            return nil
        }
        return CAFrameRateRange(minimum: maxFps, maximum: maxFps, preferred: maxFps)
    }

    private var link: SharedDisplayLinkDriver.Link?
    private weak var view: UIView?
    private weak var scrollView: UIScrollView?
    private weak var gesture: UIGestureRecognizer?
    private var deadline: CFTimeInterval?

    public init() {
    }

    deinit {
        self.link?.invalidate()
    }

    /// Holds the rate while `scrollView` is tracking, dragging or decelerating, or while `gesture` is
    /// `.began`/`.changed`; with neither, until `end()`.
    public func begin(in view: UIView?, scrollView: UIScrollView? = nil, gesture: UIGestureRecognizer? = nil) {
        self.view = view
        self.scrollView = scrollView
        self.gesture = gesture
        self.deadline = nil
        self.start()
    }

    /// Holds the rate for a bounded animation, at most `duration` seconds.
    public func hold(in view: UIView?, for duration: TimeInterval) {
        guard duration > 0.0 else {
            self.end()
            return
        }
        self.view = view
        self.scrollView = nil
        self.gesture = nil
        self.deadline = CACurrentMediaTime() + duration
        self.start()
    }

    public func end() {
        self.link?.invalidate()
        self.link = nil
        self.view = nil
        self.scrollView = nil
        self.gesture = nil
        self.deadline = nil
    }

    private func start() {
        guard let view = self.view, let window = view.window, !view.isHidden else {
            self.end()
            return
        }
        guard Self.pinnedFrameRateRange(screen: window.screen) != nil else {
            self.end()
            return
        }
        if self.link == nil {
            self.link = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, requiresMaximumFrameRate: true, { [weak self] _ in
                self?.validate()
            })
        }
    }

    private func validate() {
        guard let view = self.view, view.window != nil, !view.isHidden, view.alpha > 0.01 else {
            self.end()
            return
        }
        if ProcessInfo.processInfo.isLowPowerModeEnabled {
            self.end()
            return
        }
        if let deadline = self.deadline {
            if CACurrentMediaTime() >= deadline {
                self.end()
            }
            return
        }
        if let scrollView = self.scrollView, !scrollView.isTracking, !scrollView.isDragging, !scrollView.isDecelerating {
            self.end()
            return
        }
        if let gesture = self.gesture, gesture.state != .began, gesture.state != .changed {
            self.end()
            return
        }
    }
}
