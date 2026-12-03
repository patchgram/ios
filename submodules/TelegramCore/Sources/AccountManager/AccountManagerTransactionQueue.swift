import SwiftSignalKit

/// Serializes account-index work with suspension. A barrier acknowledges that the previous
/// transaction has returned (and released its file lock); paused work retains FIFO order.
final class AccountManagerTransactionQueue {
    private final class Work {
        private let action: Atomic<(() -> Void)?>

        init(_ action: @escaping () -> Void) {
            self.action = Atomic(value: action)
        }

        var isCancelled: Bool {
            return self.action.with { $0 == nil }
        }

        func cancel() {
            _ = self.action.swap(nil)
        }

        func run() {
            self.action.swap(nil)?()
        }
    }

    private let queue: Queue
    private var enabled = true
    private var pending: [Work] = []
    private var stepScheduled = false

    init(queue: Queue) {
        self.queue = queue
    }

    func setEnabled(_ value: Bool, completion: @escaping () -> Void) {
        // Queue.async executes inline on its own queue. Always dispatch so a request made
        // inside a transaction cannot acknowledge suspension before that transaction unlocks.
        self.queue.justDispatch {
            self.enabled = value
            self.scheduleStep()
            completion()
        }
    }

    func enqueue(_ action: @escaping () -> Void) -> Disposable {
        let work = Work(action)
        self.queue.justDispatch {
            if !work.isCancelled {
                self.pending.append(work)
                self.scheduleStep()
            }
        }
        return ActionDisposable { [weak self] in
            // Release captured payloads immediately, even while the storage queue is busy.
            work.cancel()
            self?.queue.justDispatch { [weak self] in
                self?.pending.removeAll(where: { $0 === work })
            }
        }
    }

    private func scheduleStep() {
        assert(self.queue.isCurrent())
        guard self.enabled, !self.stepScheduled, !self.pending.isEmpty else {
            return
        }
        self.stepScheduled = true
        self.queue.justDispatch {
            self.stepScheduled = false
            if self.enabled, !self.pending.isEmpty {
                self.pending.removeFirst().run()
            }
            // One transaction per queue turn lets a queued suspension/cancellation intervene.
            self.scheduleStep()
        }
    }
}
