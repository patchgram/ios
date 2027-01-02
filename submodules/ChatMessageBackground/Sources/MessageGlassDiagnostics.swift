import Foundation
import UIKit
import PatchgramDesignCore
import TelegramCore
import GlassBackgroundComponent

/// Writes to the diagnostic log (`bubble.glass`, only while Patchgram ▸ Settings ▸ "Diagnostic Logs" is on) which glass
/// the bubbles are drawn with and whether the app shows it: every half second the bubbles on screen are checked, and a
/// line is written when the result changed. A screenshot, and the start and end of a screen recording, write every bubble
/// on screen, so the moment somebody sees a bubble missing can be marked.
///
/// This is the app's side only: a bubble the log calls shown and the screen does not show is lost by the system's
/// renderer. Main thread only.
enum MessageGlassDiagnostics {
    private static let interval: TimeInterval = 0.5
    /// A line names at most this many bubbles.
    private static let maximumListedBubbles = 30

    private static var timer: Timer?
    private static var observers: [NSObjectProtocol] = []
    private static var lastSettings: NSDictionary?
    private static var lastVisible: NSDictionary?

    private struct Bubble {
        let message: String
        let outgoing: Bool
        let frame: CGRect
        let kind: String
        /// Why the app does not show the glass; empty when it does.
        let problems: [String]
        /// What makes the layers above render the glass offscreen, where it cannot sample its backdrop.
        let offscreen: [String]
        let alpha: Double
        let order: CGFloat

        var fields: [String: Any] {
            var fields: [String: Any] = [
                "msg": self.message,
                "out": self.outgoing,
                "frame": [self.frame.minX, self.frame.minY, self.frame.width, self.frame.height].map { Int($0.rounded()) },
                "kind": self.kind,
                "shown": self.problems.isEmpty,
                "alpha": self.alpha
            ]
            if !self.problems.isEmpty {
                fields["why"] = self.problems
            }
            if !self.offscreen.isEmpty {
                fields["offscreen"] = self.offscreen
            }
            return fields
        }
    }

    /// Called when a bubble's glass enters a window. Off, it costs one flag read.
    static func startIfNeeded() {
        guard self.timer == nil, PatchgramDiagnostics.isEnabled else {
            return
        }
        let timer = Timer(timeInterval: self.interval, repeats: true, block: { _ in
            self.check()
        })
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        let center = NotificationCenter.default
        self.observers = [
            center.addObserver(forName: UIApplication.userDidTakeScreenshotNotification, object: nil, queue: .main, using: { _ in
                self.logSnapshot(reason: "screenshot")
            }),
            center.addObserver(forName: UIScreen.capturedDidChangeNotification, object: nil, queue: .main, using: { _ in
                self.logSnapshot(reason: "capture")
            })
        ]
    }

    private static func stop() {
        self.timer?.invalidate()
        self.timer = nil
        for observer in self.observers {
            NotificationCenter.default.removeObserver(observer)
        }
        self.observers = []
        self.lastSettings = nil
        self.lastVisible = nil
    }

    private static func check() {
        let views = MessageGlassSuspension.views.allObjects
        // Starts again with the next bubble that enters a window.
        guard PatchgramDiagnostics.isEnabled, views.contains(where: { $0.window != nil }) else {
            self.stop()
            return
        }

        self.logSettingsIfChanged()

        let bubbles = self.visibleBubbles(views)
        let missing = bubbles.filter { !$0.problems.isEmpty }
        let counts = self.counts(bubbles)
        // Frames and passing opacities change while scrolling and animating: they do not make a new line.
        var key = counts
        key["missing"] = missing.map { "\($0.message) \($0.problems)" }
        guard self.lastVisible != key as NSDictionary else {
            return
        }
        self.lastVisible = key as NSDictionary

        var fields = counts
        if !missing.isEmpty {
            fields["missing"] = missing.prefix(self.maximumListedBubbles).map { $0.fields }
        }
        PatchgramDiagnostics.log("bubble.glass", "visible", fields)
    }

    private static func logSnapshot(reason: String) {
        guard PatchgramDiagnostics.isEnabled else {
            return
        }
        let bubbles = self.visibleBubbles(MessageGlassSuspension.views.allObjects)
        var fields = self.counts(bubbles)
        fields["reason"] = reason
        fields["settings"] = self.settings()
        fields["bubbles"] = bubbles.prefix(self.maximumListedBubbles).map { $0.fields }
        PatchgramDiagnostics.log("bubble.glass", "snapshot", fields)
    }

    private static func logSettingsIfChanged() {
        let settings = self.settings()
        guard self.lastSettings != settings as NSDictionary else {
            return
        }
        self.lastSettings = settings as NSDictionary
        PatchgramDiagnostics.log("bubble.glass", "settings", settings)
    }

    private static func counts(_ bubbles: [Bubble]) -> [String: Any] {
        var offscreen: [String: Int] = [:]
        for bubble in bubbles {
            for reason in bubble.offscreen {
                offscreen[reason, default: 0] += 1
            }
        }
        var counts: [String: Any] = [
            "visible": bubbles.count,
            "shown": bubbles.filter { $0.problems.isEmpty }.count,
            "kinds": Set(bubbles.map { $0.kind }).sorted()
        ]
        if !offscreen.isEmpty {
            counts["offscreen"] = offscreen
        }
        return counts
    }

    /// What decides how the glass looks, the app's settings and the system's.
    private static func settings() -> [String: Any] {
        let kind: GlassBackgroundView.DiagnosticState.Kind
        if PatchgramDesign.isLegacyDesignEnabled {
            kind = .flat
        } else if GlassBackgroundView.useCustomGlassImpl {
            kind = .telegram
        } else if PatchgramProfileDesign.isEnabled && !PatchgramLiquidGlass.syncWithSystem && GlassBackgroundView.supportsManualGlassLevel {
            kind = .systemLevel
        } else {
            kind = .system
        }
        var settings: [String: Any] = [
            "kind": kind.rawValue,
            "message": PatchgramProfileDesign.isEnabled(.message),
            "suspended": MessageGlassSuspension.isSuspended,
            "captured": UIScreen.main.isCaptured,
            "reduceTransparency": UIAccessibility.isReduceTransparencyEnabled,
            "lowPower": ProcessInfo.processInfo.isLowPowerModeEnabled,
            "thermal": ProcessInfo.processInfo.thermalState.rawValue
        ]
        if kind == .systemLevel {
            settings["level"] = self.rounded(PatchgramLiquidGlass.level)
        }
        return settings
    }

    /// The bubbles in the window's bounds, top to bottom; one entry for each glass panel.
    private static func visibleBubbles(_ views: [MessageGlassView]) -> [Bubble] {
        var bubbles: [Bubble] = []
        for view in views {
            guard let window = view.window, view.convert(view.bounds, to: window).intersects(window.bounds) else {
                continue
            }
            let message = view.messageId.map { "\($0.peerId.toInt64()):\($0.namespace):\($0.id)" } ?? "?"
            let panels = view.glassPanels
            if panels.isEmpty {
                let frame = view.convert(view.bounds, to: window)
                bubbles.append(Bubble(message: message, outgoing: view.isOutgoing, frame: frame, kind: "none", problems: ["noPanel"], offscreen: [], alpha: 0.0, order: frame.minY))
                continue
            }
            for panel in panels {
                let frame = panel.convert(panel.bounds, to: window)
                guard frame.isEmpty || frame.intersects(window.bounds) else {
                    continue
                }
                let state = panel.diagnosticState
                var problems: [String] = []
                if view.drawsFlatStandIn {
                    problems.append("suspended")
                }
                if let problem = state.problem {
                    problems.append(problem)
                }
                let layers = self.layerState(panel.layer)
                if layers.isHidden && !view.drawsFlatStandIn {
                    problems.append("hidden")
                }
                if layers.opacity < 0.01 {
                    problems.append("transparent")
                }
                bubbles.append(Bubble(message: message, outgoing: view.isOutgoing, frame: frame, kind: state.kind.rawValue, problems: problems, offscreen: layers.offscreen, alpha: self.rounded(layers.opacity), order: frame.minY))
            }
        }
        return bubbles.sorted(by: { $0.order < $1.order })
    }

    /// The layer and everything above it, as on screen now (the presentation layers, so a running fade counts).
    private static func layerState(_ layer: CALayer) -> (isHidden: Bool, opacity: Double, offscreen: [String]) {
        var isHidden = false
        var opacity = 1.0
        var offscreen = Set<String>()
        var current: CALayer? = layer
        while let model = current {
            let shown = model.presentation() ?? model
            if model.isHidden {
                isHidden = true
            }
            opacity *= Double(shown.opacity)
            if shown.opacity < 1.0 && model.allowsGroupOpacity {
                offscreen.insert("opacity")
            }
            if model.shouldRasterize {
                offscreen.insert("rasterize")
            }
            if model.mask != nil {
                offscreen.insert("mask")
            }
            current = model.superlayer
        }
        return (isHidden, opacity, offscreen.sorted())
    }

    private static func rounded(_ value: Double) -> Double {
        return (value * 100.0).rounded() / 100.0
    }
}
