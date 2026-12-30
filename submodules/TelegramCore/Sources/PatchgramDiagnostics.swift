import Foundation
import Postbox
import SwiftSignalKit

/// Patchgram's diagnostic log: one JSON object per line, written while Patchgram ▸ Settings ▸ "Diagnostic Logs" is on
/// (off by default, stored on this device, main app only), which also keeps Telegram's file log (MTProto's included) on
/// meanwhile, whatever its own setting says. It records every API request with its timing,
/// size and answer (`NetworkRequestGate`), connection changes, the steps of user-visible operations (opening a chat or a
/// profile, global search) and main-thread stalls, so a slow tap can be matched to the requests behind it.
/// Layout of the files and of the archive: `docs/patchgram-diagnostic-logs.md`.
///
/// Off, every entry point costs one lock-free check.
public enum PatchgramDiagnostics {
    /// One line per request at most this long: the redacted descriptions are cut there.
    static let maximumDescriptionLength = 1500

    private static let maximumFileSize = 8 * 1024 * 1024
    private static let maximumTotalSize: Int64 = 96 * 1024 * 1024
    private static let flushInterval = 1.0
    private static let flushSize = 64 * 1024
    private static let stallInterval = 0.1
    private static let stallThreshold = 0.25

    private final class Flag {
        private let lock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        private var value = false

        init() {
            self.lock.initialize(to: os_unfair_lock())
        }

        func get() -> Bool {
            os_unfair_lock_lock(self.lock)
            let value = self.value
            os_unfair_lock_unlock(self.lock)
            return value
        }

        func swap(_ value: Bool) -> Bool {
            os_unfair_lock_lock(self.lock)
            let previous = self.value
            self.value = value
            os_unfair_lock_unlock(self.lock)
            return previous
        }
    }

    private static let enabled = Flag()
    private static let queue = DispatchQueue(label: "cc.patchgram.diagnostics", qos: .utility)
    private static let writer = Writer()
    private static let operations = Operations()
    private static let processName = ProcessInfo.processInfo.processName
    private static let processStart = CFAbsoluteTimeGetCurrent()
    private static var stallTimer: DispatchSourceTimer?

    public static var isEnabled: Bool {
        return self.enabled.get()
    }

    private static let storedEnabledKey = "PatchgramDiagnosticLogs"
    private static let enabledPromise = ValuePromise<Bool>(false, ignoreRepeated: true)

    /// The switch's value, for its row.
    public static var enabledSignal: Signal<Bool, NoError> {
        return self.enabledPromise.get()
    }

    /// Called with the shared logger: the directory beside Telegram's logs, and the stored switch applied. Extensions
    /// have defaults of their own, where the switch is never on.
    static func configure(logsRootPath: String) {
        guard !logsRootPath.isEmpty else {
            return
        }
        let directory = logsRootPath + "/patchgram-diagnostics"
        self.queue.sync {
            self.writer.logsRootPath = logsRootPath
            self.writer.directory = directory
        }
        if UserDefaults.standard.bool(forKey: self.storedEnabledKey) {
            self.apply(true)
        }
    }

    /// The switch: stored, and applied at once.
    public static func setEnabled(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: self.storedEnabledKey)
        self.apply(value)
    }

    private static func apply(_ value: Bool) {
        self.enabledPromise.set(value)
        Logger.sharedIfSet?.patchgramForcesFileLog = value
        let previous = self.enabled.swap(value)
        guard previous != value else {
            return
        }
        self.queue.async {
            if value {
                self.writer.append(self.line(time: CFAbsoluteTimeGetCurrent(), category: "app", event: "logging.on", fields: [
                    "layer": Int(PatchgramApiLayer.currentLayer),
                    "os": ProcessInfo.processInfo.operatingSystemVersionString
                ]))
                self.startStallDetection()
            } else {
                self.writer.append(self.line(time: CFAbsoluteTimeGetCurrent(), category: "app", event: "logging.off", fields: [:]))
                self.stopStallDetection()
                self.writer.flush(close: true)
            }
        }
    }

    /// One event: `category` and `event` name it (`net`/`done`, `chat`/`open.appeared`), `fields` are JSON values.
    public static func log(_ category: String, _ event: String, _ fields: @autoclosure () -> [String: Any] = [:]) {
        guard self.isEnabled else {
            return
        }
        let time = CFAbsoluteTimeGetCurrent()
        let fields = fields()
        self.queue.async {
            self.writer.append(self.line(time: time, category: category, event: event, fields: fields))
        }
    }

    /// The key of a chat in `chat.open` events: the peer id, and the topic or thread after a slash.
    public static func chatKey(peerId: PeerId?, threadId: Int64?) -> String {
        var key = peerId.flatMap { "\($0.toInt64())" } ?? "?"
        if let threadId {
            key += "/\(threadId)"
        }
        return key
    }

    /// The start of `searchKey`'s hash, new with every launch: a query's key says nothing outside its own process, so a
    /// short query cannot be found by hashing likely ones.
    private static let searchKeySeed = UInt64.random(in: UInt64.min ... UInt64.max)

    /// The key of a search query: a seeded hash of its text (FNV-1a), so the text itself stays out of the log.
    public static func searchKey(_ query: String) -> String {
        var hash = self.searchKeySeed
        for byte in query.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    /// Starts an operation the user waits for (`kind` such as "chat.open", `key` such as the peer id); later steps report
    /// the milliseconds since this call. Starting it again with the same key restarts it, unless `ifNotRunning` and it
    /// started less than 10 s ago (a screen made by a path that already began it).
    public static func beginOperation(_ kind: String, key: String, ifNotRunning: Bool = false, _ fields: @autoclosure () -> [String: Any] = [:]) {
        guard self.isEnabled else {
            return
        }
        let time = CFAbsoluteTimeGetCurrent()
        let fields = fields()
        self.queue.async {
            if ifNotRunning, self.operations.isRunning(kind: kind, key: key, time: time) {
                return
            }
            self.operations.begin(kind: kind, key: key, time: time)
            var fields = fields
            fields["key"] = key
            self.writer.append(self.line(time: time, category: kind, event: "begin", fields: fields))
        }
    }

    /// A step of an operation started with `beginOperation`, logged once per step unless `repeats`. `end` closes it;
    /// `endAfter` closes it if that other step was logged, for two last steps that come in either order.
    /// A step of an operation that was not started is dropped.
    public static func operationStep(_ kind: String, key: String, step: String, end: Bool = false, endAfter lastOther: String? = nil, repeats: Bool = false, _ fields: @autoclosure () -> [String: Any] = [:]) {
        guard self.isEnabled else {
            return
        }
        let time = CFAbsoluteTimeGetCurrent()
        let fields = fields()
        self.queue.async {
            guard let elapsed = self.operations.step(kind: kind, key: key, step: step, time: time, end: end, endAfter: lastOther, repeats: repeats) else {
                return
            }
            var fields = fields
            fields["key"] = key
            fields["ms"] = self.milliseconds(elapsed)
            self.writer.append(self.line(time: time, category: kind, event: step, fields: fields))
        }
    }

    /// `operationStep` once `ready` first gives true (a screen's ready signal); `fields` are read then, on the signal's
    /// queue (the main one for a screen), so they can count what the screen shows.
    public static func operationStep(_ kind: String, key: String, step: String, when ready: Signal<Bool, NoError>, end: Bool = false, _ fields: @escaping () -> [String: Any] = { [:] }) {
        guard self.isEnabled else {
            return
        }
        let _ = (ready
        |> filter { $0 }
        |> take(1)).start(next: { _ in
            self.operationStep(kind, key: key, step: step, end: end, fields())
        })
    }

    /// Writes what is buffered, so the files are complete before they are read.
    public static func flush() {
        self.queue.sync {
            self.writer.flush(close: false)
        }
    }

    /// The diagnostic files, oldest first (their names start with the time they were opened).
    public static func files() -> [URL] {
        return self.queue.sync {
            return self.writer.files()
        }
    }

    /// The directory holding Telegram's logs (`app-logs`, the extensions' `*-logs`) and the diagnostic files.
    public static var logsRootPath: String? {
        return self.queue.sync {
            return self.writer.logsRootPath
        }
    }

    /// Deletes every diagnostic file; the log goes on in a new file.
    public static func removeFiles() {
        self.queue.sync {
            self.writer.removeAll()
        }
    }

    /// Deletes one diagnostic file; the one being written is closed first, and the log goes on in a new one.
    public static func removeFile(_ url: URL) {
        self.queue.sync {
            self.writer.remove(url)
        }
    }

    // MARK: - Internals

    static func milliseconds(_ seconds: Double) -> Double {
        return (seconds * 10000.0).rounded() / 10.0
    }

    static func truncated(_ text: String) -> String {
        if text.count <= self.maximumDescriptionLength {
            return text
        }
        return String(text.prefix(self.maximumDescriptionLength)) + "…"
    }

    /// Runs `body` on the diagnostics queue, for work that is too slow for the caller's (describing an answer).
    static func async(_ body: @escaping () -> Void) {
        self.queue.async(execute: body)
    }

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
        return formatter
    }()

    /// `{"ts":…,"t":…,"proc":…,"cat":…,"ev":…, …fields sorted by key}`: the first keys are fixed, so a line reads the
    /// same in every file. `t` is milliseconds since the process started, for durations across lines.
    private static func line(time: CFAbsoluteTime, category: String, event: String, fields: [String: Any]) -> Data {
        var head = "{\"ts\":\"\(self.timestampFormatter.string(from: Date(timeIntervalSinceReferenceDate: time)))\""
        head += ",\"t\":\(self.milliseconds(time - self.processStart))"
        head += ",\"proc\":\(self.jsonString(self.processName))"
        head += ",\"cat\":\(self.jsonString(category)),\"ev\":\(self.jsonString(event))"
        var data = Data(head.utf8)
        if !fields.isEmpty, JSONSerialization.isValidJSONObject(fields), let body = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes]), body.count > 2 {
            data.append(contentsOf: Array(",".utf8))
            data.append(body.subdata(in: 1 ..< body.count - 1))
        }
        data.append(contentsOf: Array("}\n".utf8))
        return data
    }

    private static func jsonString(_ value: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [value], options: [.withoutEscapingSlashes]), let text = String(data: data, encoding: .utf8), text.count >= 2 {
            return String(text.dropFirst().dropLast())
        }
        return "\"\""
    }

    // MARK: - Main-thread stalls

    /// Every 100 ms the main queue is asked to answer; an answer later than 250 ms is a stall, logged with its length.
    private static func startStallDetection() {
        guard self.stallTimer == nil else {
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: self.queue)
        var waiting = false
        timer.schedule(deadline: .now() + self.stallInterval, repeating: self.stallInterval)
        timer.setEventHandler {
            if waiting {
                return
            }
            waiting = true
            let sent = CFAbsoluteTimeGetCurrent()
            DispatchQueue.main.async {
                let answered = CFAbsoluteTimeGetCurrent()
                self.queue.async {
                    waiting = false
                    let delay = answered - sent
                    if delay >= self.stallThreshold {
                        self.writer.append(self.line(time: sent, category: "app", event: "main.stall", fields: ["ms": self.milliseconds(delay)]))
                    }
                }
            }
        }
        self.stallTimer = timer
        timer.resume()
    }

    private static func stopStallDetection() {
        self.stallTimer?.cancel()
        self.stallTimer = nil
    }

    // MARK: - Operations

    /// Accessed only on the diagnostics queue.
    private final class Operations {
        private struct Operation {
            var start: CFAbsoluteTime
            var steps: Set<String> = []
        }

        private var operations: [String: Operation] = [:]

        func begin(kind: String, key: String, time: CFAbsoluteTime) {
            if self.operations.count > 256 {
                self.operations.removeAll()
            }
            self.operations[kind + "|" + key] = Operation(start: time)
        }

        func isRunning(kind: String, key: String, time: CFAbsoluteTime) -> Bool {
            guard let operation = self.operations[kind + "|" + key] else {
                return false
            }
            return time - operation.start < 10.0
        }

        func step(kind: String, key: String, step: String, time: CFAbsoluteTime, end: Bool, endAfter lastOther: String?, repeats: Bool) -> Double? {
            let id = kind + "|" + key
            guard var operation = self.operations[id] else {
                return nil
            }
            if !repeats && operation.steps.contains(step) {
                return nil
            }
            operation.steps.insert(step)
            if end || lastOther.map(operation.steps.contains) == true {
                self.operations.removeValue(forKey: id)
            } else {
                self.operations[id] = operation
            }
            return time - operation.start
        }
    }

    // MARK: - Files

    /// Accessed only on the diagnostics queue.
    private final class Writer {
        var logsRootPath: String?
        var directory: String?
        private var handle: FileHandle?
        private var currentPath: String?
        private var fileSize = 0
        private var buffer = Data()
        private var flushScheduled = false

        private static let fileNameFormatter: DateFormatter = {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.dateFormat = "yyyy-MM-dd'_'HH-mm-ss"
            return formatter
        }()

        func append(_ line: Data) {
            self.buffer.append(line)
            if self.buffer.count >= PatchgramDiagnostics.flushSize {
                self.flush(close: false)
            } else if !self.flushScheduled {
                self.flushScheduled = true
                PatchgramDiagnostics.queue.asyncAfter(deadline: .now() + PatchgramDiagnostics.flushInterval) {
                    self.flushScheduled = false
                    self.flush(close: false)
                }
            }
        }

        func flush(close: Bool) {
            if !self.buffer.isEmpty, let handle = self.currentHandle() {
                if #available(iOS 13.4, macOS 10.15.4, *) {
                    // Throws rather than raising on a full disk.
                    try? handle.write(contentsOf: self.buffer)
                } else {
                    handle.write(self.buffer)
                }
                self.fileSize += self.buffer.count
                self.buffer.removeAll(keepingCapacity: true)
                if self.fileSize >= PatchgramDiagnostics.maximumFileSize {
                    self.closeFile()
                }
            }
            if close {
                self.closeFile()
            }
        }

        func files() -> [URL] {
            guard let directory = self.directory else {
                return []
            }
            let urls = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: directory), includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])) ?? []
            return urls.filter { $0.pathExtension == "jsonl" }.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        }

        func removeAll() {
            self.buffer.removeAll()
            self.closeFile()
            for url in self.files() {
                try? FileManager.default.removeItem(at: url)
            }
        }

        func remove(_ url: URL) {
            if self.currentPath == url.path {
                self.buffer.removeAll()
                self.closeFile()
            }
            try? FileManager.default.removeItem(at: url)
        }

        private func closeFile() {
            if let handle = self.handle {
                if #available(iOS 13.0, macOS 10.15, *) {
                    try? handle.close()
                } else {
                    handle.closeFile()
                }
            }
            self.handle = nil
            self.currentPath = nil
            self.fileSize = 0
        }

        private func currentHandle() -> FileHandle? {
            if let handle = self.handle {
                return handle
            }
            guard let directory = self.directory else {
                return nil
            }
            try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true, attributes: nil)
            self.removeOldFiles()
            let name = "\(Writer.fileNameFormatter.string(from: Date()))-\(PatchgramDiagnostics.processName)-\(ProcessInfo.processInfo.processIdentifier).jsonl"
            let path = directory + "/" + name
            guard FileManager.default.createFile(atPath: path, contents: nil), let handle = FileHandle(forWritingAtPath: path) else {
                return nil
            }
            self.handle = handle
            self.currentPath = path
            self.fileSize = 0
            return handle
        }

        /// Keeps the newest files within `maximumTotalSize`.
        private func removeOldFiles() {
            var total: Int64 = 0
            for url in self.files().reversed() {
                let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                total += size
                if total > PatchgramDiagnostics.maximumTotalSize {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
    }
}
