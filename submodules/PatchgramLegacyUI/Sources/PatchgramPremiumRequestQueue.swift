import Foundation

/// Holds the entire assertion/envelope/network lifecycle on the main queue. A timed-out ticket
/// cannot dispatch late Apple work or deliver a late response into authorization state.
final class PatchgramPremiumRequestQueue {
    final class Ticket {
        private(set) var isActive = true
        var onCancel: (() -> Void)?
        fileprivate var release: (() -> Void)?

        func complete(_ action: () -> Void) {
            guard self.isActive else { return }
            self.isActive = false
            self.onCancel = nil
            action()
            let release = self.release
            self.release = nil
            release?()
        }

        fileprivate func timeout(_ action: () -> Void) {
            guard self.isActive else { return }
            let cancel = self.onCancel
            self.complete {
                cancel?()
                action()
            }
        }
    }

    private var pending: [() -> Void] = []
    private var running = false
    private let scheduleTimeout: (Double, @escaping () -> Void) -> Void

    init(scheduleTimeout: @escaping (Double, @escaping () -> Void) -> Void = { delay, action in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: action)
    }) {
        self.scheduleTimeout = scheduleTimeout
    }

    func enqueue(timeout: Double, onTimeout: @escaping () -> Void, operation: @escaping (Ticket) -> Void) {
        self.pending.append { [self] in
            let ticket = Ticket()
            ticket.release = { [weak self] in
                guard let self else { return }
                self.running = false
                self.startNext()
            }
            self.scheduleTimeout(timeout) { ticket.timeout(onTimeout) }
            operation(ticket)
        }
        self.startNext()
    }

    private func startNext() {
        guard !self.running, !self.pending.isEmpty else { return }
        self.running = true
        self.pending.removeFirst()()
    }
}
