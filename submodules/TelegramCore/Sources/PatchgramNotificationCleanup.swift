import Foundation

/// A finite cleanup burst. Call this and its callbacks on one serial queue.
public final class PatchgramNotificationCleanup {
    public static let markerKey = "patchgram.hiddenNotification"

    public static func isHidden(_ userInfo: [AnyHashable: Any]) -> Bool {
        return (userInfo[self.markerKey] as? Bool) == true
    }

    private let fetch: (@escaping ([(identifier: String, isHidden: Bool)]) -> Void) -> Void
    private let remove: ([String]) -> Void
    private let schedule: (Double, @escaping () -> Void) -> Void

    public init(fetch: @escaping (@escaping ([(identifier: String, isHidden: Bool)]) -> Void) -> Void, remove: @escaping ([String]) -> Void, schedule: @escaping (Double, @escaping () -> Void) -> Void) {
        self.fetch = fetch
        self.remove = remove
        self.schedule = schedule
    }

    private var generation = 0
    private var isFetching = false
    private var remainingPasses = 0

    public func requestCleanup() {
        self.generation += 1
        self.remainingPasses = 3
        if !self.isFetching {
            self.scan(generation: self.generation)
        }
    }

    private func scan(generation: Int) {
        self.isFetching = true
        self.fetch { notifications in
            let identifiers = notifications.filter { $0.isHidden }.map { $0.identifier }
            if !identifiers.isEmpty {
                self.remove(identifiers)
            }
            self.isFetching = false
            // An event received during this snapshot must not be swallowed by it.
            if generation != self.generation {
                self.scan(generation: self.generation)
                return
            }
            self.remainingPasses -= 1
            if self.remainingPasses > 0 {
                self.schedule(0.25) {
                    // A newer burst has already scheduled its own final pass.
                    guard generation == self.generation else {
                        return
                    }
                    self.scan(generation: generation)
                }
            }
        }
    }
}
