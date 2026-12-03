import Foundation

// Only the unrelated Telegram identifiers and logging are stubbed. Database,
// SqliteValueBox, StorageBox, buffers, queues, signals and SQLCipher are real.
public struct PeerId: Hashable {
    let value: Int64
    public init(_ value: Int64) { self.value = value }
    public func toInt64() -> Int64 { return self.value }
}

public struct MessageId: Hashable {
    let peerId: PeerId
    let namespace: Int32
    let id: Int32
}

private let logLock = NSLock()
private var capturedLogs: [String] = []
public func postboxLog(_ message: @autoclosure () -> String) {
    logLock.lock()
    capturedLogs.append(message())
    logLock.unlock()
}
func takeLogs() -> [String] {
    logLock.lock()
    defer { logLock.unlock() }
    let result = capturedLogs
    capturedLogs.removeAll()
    return result
}
public func postboxLogSync() {}
func printOpenFiles() {}
