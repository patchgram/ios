import Foundation
import SwiftSignalKit

/// A paid operation's cancellation boundary. Loss of access permanently disposes its
/// upstream work on the notification queue, independently of UI cleanup or later renewal.
public final class PatchgramPremiumOperationScope: Disposable {
    private let lock = NSLock()
    private var cancelled = false
    private let disposables = DisposableSet()

    public init(accessSignal: Signal<Bool, NoError> = PatchgramRuntime.premiumAccessSignal) {
        self.disposables.add(accessSignal.start(next: { [weak self] active in
            if !active { self?.dispose() }
        }))
    }

    public var isCancelled: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.cancelled
    }

    /// Safe to register before starting work. Registration racing expiry disposes immediately.
    public func add(_ disposable: Disposable) {
        self.disposables.add(disposable)
    }

    public func dispose() {
        self.lock.lock()
        self.cancelled = true
        self.lock.unlock()
        self.disposables.dispose()
    }

    deinit {
        self.dispose()
    }
}
