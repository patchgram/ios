import Foundation

public struct CAFrameRateRange: Equatable {
    public var minimum: Float
    public var maximum: Float
    public var preferred: Float
    public static let `default` = CAFrameRateRange(minimum: 0, maximum: 0, preferred: 0)
}
final class UIScreen {
    static let main = UIScreen()
    var maximumFramesPerSecond = 120
}
final class UIApplication {
    enum State { case active, background }
    static let shared = UIApplication()
    var applicationState = State.active
    static let willEnterForegroundNotification = Notification.Name("foreground")
    static let didEnterBackgroundNotification = Notification.Name("background")
}
@objc final class CADisplayLink: NSObject {
    static var latest: CADisplayLink!
    let target: AnyObject
    let selector: Selector
    var preferredFrameRateRange = CAFrameRateRange.default
    var isPaused = true
    var invalidated = false
    var timestamp = 1.0
    var targetTimestamp = 1.0 + 1.0 / 120.0
    init(target: AnyObject, selector: Selector) {
        self.target = target
        self.selector = selector
        super.init()
        Self.latest = self
    }
    func add(to: RunLoop, forMode: RunLoop.Mode) {}
    func invalidate() { invalidated = true }
    func tick() { _ = target.perform(selector, with: self) }
}
