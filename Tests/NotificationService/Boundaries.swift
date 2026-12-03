import Foundation
import UserNotifications

// Network, queue, and UIKit boundaries only; ownership and suppression execute production code.
private final class Queue {
    static let main = Queue()
    static var pending: [() -> Void] = []
    static func mainQueue() -> Queue { main }
    func async(_ body: @escaping () -> Void) { Self.pending.append(body) }
    static func flush() {
        while !pending.isEmpty { pending.removeFirst()() }
    }
}
private let queue = Queue()
private final class Atomic<T> {
    private var value: T
    init(value: T) { self.value = value }
    func with<R>(_ body: (T) -> R) -> R { body(value) }
    func swap(_ value: T) -> T { let old = self.value; self.value = value; return old }
}
private final class QueueLocalObject<T> {
    let value: T
    init(queue: Queue, generate: () -> T) { value = generate() }
}
private final class Logger {
    static let shared = Logger()
    func log(_ tag: String, _ message: String) {}
}
private final class INPerson {}
private final class INImage {}
private enum PatchgramRuntime { static let hiddenNotificationUserInfoKey = "patchgram.hiddenNotification" }
private func patchgramRemoveHiddenNotifications() {}
private var testLockedMessage: String?
private func patchgramNotificationLockedMessage() -> String? { testLockedMessage }
private final class NotificationServiceHandler {
    static var handlers: [NotificationServiceHandler] = []
    static var declineInitialization = false
    let update: (NotificationContent) -> Void
    let complete: () -> Void
    init?(queue: Queue, episode: String, updateCurrentContent: @escaping (NotificationContent) -> Void, completed: @escaping () -> Void, requestIdentifier: String, payload: [AnyHashable: Any]) {
        if Self.declineInitialization { return nil }
        update = updateCurrentContent
        complete = completed
        Self.handlers.append(self)
    }
}
private final class BoxedNotificationServiceHandler {
    let value: NotificationServiceHandler?
    init(value: NotificationServiceHandler?) { self.value = value }
}

private var testEnrichmentCalls = 0

private struct LottieRenderingSettings { static let noAccountFallback = LottieRenderingSettings() }
private struct PeerId {}
