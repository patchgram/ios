import Darwin
import Foundation
import SwiftSignalKit

enum TestTypes {}
struct AccountManagerModifier<Types> {}

// Only the transaction payload is replaced: its production scheduling, cancellation and real
// cross-process lock are compiled unchanged. No accounts, encryption keys or user files are read.
final class TransactionFixture<Types> {
    let queue = Queue(name: "account-lifecycle-test")
    // PRODUCTION_PROPERTY
    let atomicStateLock: AccountManagerAtomicStateLock
    let lockPath: String
    let started = Atomic<Int>(value: 0)

    init(basePath: String) throws {
        self.atomicStateLock = try AccountManagerAtomicStateLock(basePath: basePath)
        self.lockPath = basePath + "/atomic-state.lock"
        // PRODUCTION_INITIALIZER
    }

    func transactionSync<T>(ignoreDisabled: Bool, _ f: (AccountManagerModifier<Types>) -> T) -> T {
        try! self.atomicStateLock.lock()
        defer { self.atomicStateLock.unlock() }
        _ = self.started.modify { $0 + 1 }
        return f(AccountManagerModifier())
    }

    // PRODUCTION_GATE
    // PRODUCTION_TRANSACTION
}

final class CaptureToken {}

var failures: [String] = []
func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { failures.append(message); print("FAIL: \(message)") }
}
func wait(_ semaphore: DispatchSemaphore, _ message: String) {
    expect(semaphore.wait(timeout: .now() + 2.0) == .success, message)
}
func gate(_ fixture: TransactionFixture<TestTypes>, _ enabled: Bool) {
    let done = DispatchSemaphore(value: 0)
    fixture.setCanBeginTransactions(enabled, afterTransactionIfRunning: { done.signal() })
    wait(done, "gate barrier completes")
}
func checkFileUnlocked(_ path: String) -> Bool {
    let fd = open(path, O_RDWR)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    let acquired = flock(fd, LOCK_EX | LOCK_NB) == 0
    if acquired { flock(fd, LOCK_UN) }
    return acquired
}
