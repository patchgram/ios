import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import ZipArchive

/// Packs Patchgram's diagnostic log and Telegram's logs into one zip, laid out to be read in order
/// (`docs/patchgram-diagnostic-logs.md`):
///
/// - `00-README.txt`: this layout and the fields of an event;
/// - `01-manifest.json`: app, system, device, layer, and every file with its size;
/// - `02-summary.json`: requests by method (count, failures, p50/p90/max), the slowest requests, errors, the steps of
///   operations (opening a chat, a profile, search), main-thread stalls and connection changes;
/// - `10-events/`: the diagnostic log itself, JSON lines, one file per launch, named by the time it was opened;
/// - `20-telegram-logs/<app-logs|notification-logs|…>/`: Telegram's text logs (MTProto and the app), each name
///   prefixed with its creation time in UTC so the names sort in time;
/// - `30-share-sheet/`: the share sheet's own journal of its grid, when there is one.
/// One launch's diagnostic file, as the Logs page lists it.
struct PatchgramDiagnosticSession: Equatable {
    let url: URL
    let start: Date
    let end: Date
    let bytes: Int64

    var id: String {
        return self.url.lastPathComponent
    }
}

enum PatchgramDiagnosticArchive {
    /// The diagnostic files, newest first.
    static func sessions() -> [PatchgramDiagnosticSession] {
        PatchgramDiagnostics.flush()
        return PatchgramDiagnostics.files().reversed().map { url in
            let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey, .fileSizeKey])
            let start = values?.creationDate ?? Date(timeIntervalSince1970: 0)
            return PatchgramDiagnosticSession(url: url, start: start, end: max(start, values?.contentModificationDate ?? start), bytes: Int64(values?.fileSize ?? 0))
        }
    }

    /// A zip of `session` and of Telegram's logs written meanwhile, or of everything when `session` is nil.
    static func make(session: PatchgramDiagnosticSession? = nil) -> Signal<URL?, NoError> {
        return Signal { subscriber in
            DispatchQueue.global(qos: .userInitiated).async {
                subscriber.putNext(self.build(session: session))
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

    private static func utcFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = format
        return formatter
    }

    private static func build(session: PatchgramDiagnosticSession?) -> URL? {
        PatchgramDiagnostics.flush()
        Logger.shared.sync()

        let fileManager = FileManager.default
        let now = Date()
        let name = "patchgram-logs-\(self.utcFormatter("yyyy-MM-dd'_'HH-mm-ss").string(from: session?.start ?? now))"
        let workDirectory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("PatchgramDiagnosticArchive", isDirectory: true)
        try? fileManager.removeItem(at: workDirectory)
        let root = workDirectory.appendingPathComponent(name, isDirectory: true)
        let eventsDirectory = root.appendingPathComponent("10-events", isDirectory: true)
        let telegramDirectory = root.appendingPathComponent("20-telegram-logs", isDirectory: true)
        do {
            try fileManager.createDirectory(at: eventsDirectory, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: telegramDirectory, withIntermediateDirectories: true)
        } catch {
            return nil
        }

        var files: [[String: Any]] = []
        func record(_ url: URL, relativePath: String) {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            files.append(["path": relativePath, "bytes": size])
        }

        let eventFiles = session.flatMap { session in
            PatchgramDiagnostics.files().filter { $0.lastPathComponent == session.id }
        } ?? PatchgramDiagnostics.files()
        for source in eventFiles {
            let target = eventsDirectory.appendingPathComponent(source.lastPathComponent)
            if (try? fileManager.copyItem(at: source, to: target)) != nil {
                record(target, relativePath: "10-events/" + source.lastPathComponent)
            }
        }

        let prefixFormatter = self.utcFormatter("yyyy-MM-dd'_'HH-mm-ss")
        if let logsRootPath = PatchgramDiagnostics.logsRootPath {
            let logsRoot = URL(fileURLWithPath: logsRootPath, isDirectory: true)
            let directories = ((try? fileManager.contentsOfDirectory(at: logsRoot, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.lastPathComponent.hasSuffix("-logs") }
                .sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            for directory in directories {
                var logFiles = ((try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey])) ?? [])
                    .filter { $0.lastPathComponent.hasPrefix("log-") || $0.lastPathComponent.hasPrefix("critlog-") }
                if let session {
                    // Only what was written while the session ran: a file from its creation to its last write.
                    logFiles = logFiles.filter { url in
                        let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
                        let created = values?.creationDate ?? Date(timeIntervalSince1970: 0)
                        let modified = values?.contentModificationDate ?? created
                        return created <= session.end && modified >= session.start
                    }
                }
                guard !logFiles.isEmpty else {
                    continue
                }
                let targetDirectory = telegramDirectory.appendingPathComponent(directory.lastPathComponent, isDirectory: true)
                try? fileManager.createDirectory(at: targetDirectory, withIntermediateDirectories: true)
                for source in logFiles {
                    let created = (try? source.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date(timeIntervalSince1970: 0)
                    let targetName = "\(prefixFormatter.string(from: created))_\(source.lastPathComponent)"
                    let target = targetDirectory.appendingPathComponent(targetName)
                    if (try? fileManager.copyItem(at: source, to: target)) != nil {
                        record(target, relativePath: "20-telegram-logs/\(directory.lastPathComponent)/\(targetName)")
                    }
                }
            }
        }
        // The share sheet's own journal of its grid (`ShareScreenDiagnostics`), kept whatever the switch.
        if let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first {
            let source = documents.appendingPathComponent("share-diagnostics.log")
            if fileManager.fileExists(atPath: source.path) {
                let targetDirectory = root.appendingPathComponent("30-share-sheet", isDirectory: true)
                try? fileManager.createDirectory(at: targetDirectory, withIntermediateDirectories: true)
                let target = targetDirectory.appendingPathComponent("share-diagnostics.log")
                if (try? fileManager.copyItem(at: source, to: target)) != nil {
                    record(target, relativePath: "30-share-sheet/share-diagnostics.log")
                }
            }
        }
        files.sort(by: { ($0["path"] as? String ?? "") < ($1["path"] as? String ?? "") })

        let summary = PatchgramDiagnosticSummary(files: eventFiles).json()
        self.writeJSON(summary, to: root.appendingPathComponent("02-summary.json"))
        self.writeJSON(self.manifest(created: now, files: files), to: root.appendingPathComponent("01-manifest.json"))
        try? self.readme.write(to: root.appendingPathComponent("00-README.txt"), atomically: true, encoding: .utf8)

        let zipURL = workDirectory.appendingPathComponent("\(name).zip")
        let created = SSZipArchive.createZipFile(atPath: zipURL.path, withContentsOfDirectory: root.path, keepParentDirectory: true)
        try? fileManager.removeItem(at: root)
        return created ? zipURL : nil
    }

    private static func writeJSON(_ value: Any, to url: URL) {
        if JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func manifest(created: Date, files: [[String: Any]]) -> [String: Any] {
        let info = Bundle.main.infoDictionary ?? [:]
        var machine = utsname()
        uname(&machine)
        let model = withUnsafeBytes(of: &machine.machine) { bytes -> String in
            return String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        return [
            "created": self.utcFormatter("yyyy-MM-dd'T'HH:mm:ss'Z'").string(from: created),
            "appVersion": info["CFBundleShortVersionString"] as? String ?? "",
            "build": info["CFBundleVersion"] as? String ?? "",
            "system": "iOS \(UIDevice.current.systemVersion)",
            "device": model,
            "apiLayer": Int(PatchgramApiLayer.currentLayer),
            "diagnosticsOn": PatchgramDiagnostics.isEnabled,
            "redacted": Logger.shared.redactSensitiveData,
            "files": files
        ]
    }

    private static let readme = """
    Patchgram diagnostic logs

    Read in this order:
      01-manifest.json   app, system, device, API layer, every file with its size
      02-summary.json    requests by method (count, failures, p50/p90/max ms), the slowest requests, errors,
                         operations step by step, main-thread stalls, connection changes
      10-events/         the diagnostic log: one JSON object per line, one file per launch, oldest first
      20-telegram-logs/  Telegram's own text logs (MTProto and the app), per process, oldest first
      30-share-sheet/    the share sheet's journal of its grid (cells, avatars), when there is one

    Every event line starts with the same keys:
      ts    time, UTC, ISO 8601 with milliseconds
      t     milliseconds since the process started
      proc  process (Patchgram, an extension)
      cat   category: net, app, chat.open, profile.open, picker.open, search, chatlist,
            bubble.glass
      ev    event within the category

    net:  send (id, method, bytes, req), done (id, method, ms, netMs, bytes, res, desc), fail (id, method, ms, code,
          error), cancel (id, method, ms), connection (state). ms is the time in the client from send to answer,
          netMs the time on the wire as the engine measured it. One request has one id in every line about it.
    app:  logging.on, logging.off, main.stall (ms: how long the main thread did not answer).
    chat.open, profile.open, picker.open, search, chatlist: begin, then each step with ms since begin, under one
          key (the peer id; the screen for pickers: peerSelection, contactSelection, contactMultiselection, share,
          shareWithPeers; a hash of the query for search, whose text is never logged).
    bubble.glass: the message bubbles' glass (New Design, Message). settings (kind: system, system.level, telegram,
          flat), visible (bubbles on screen, how many the app shows, the missing ones with why), snapshot (every bubble
          on screen, at a screenshot and when a screen recording starts or ends). The app's side only: a bubble shown
          here but not on the display is lost in the system's renderer.

    In requests and answers (req, desc and Telegram's own MTProto log) every string is redacted but a few that name a
    kind of thing (language, currency, MIME type), and so are bytes, locations and birthdays: no message texts, names,
    phone numbers, codes, passwords, tokens, links or searches. Ids of users, chats and messages are kept. Lines the app
    itself writes to Telegram's own logs can name a channel, a bot's username or a file.
    """
}

/// What `02-summary.json` says about the diagnostic log.
private struct PatchgramDiagnosticSummary {
    private struct MethodStats {
        var durations: [Double] = []
        var failures = 0
        var bytes = 0
    }

    private var methods: [String: MethodStats] = [:]
    private var slowest: [[String: Any]] = []
    private var errors: [String: Int] = [:]
    private var operations: [String: [String: Any]] = [:]
    private var operationOrder: [String] = []
    private var stalls: [[String: Any]] = []
    private var stallTotal = 0.0
    private var connection: [[String: Any]] = []
    private var firstTime: String?
    private var lastTime: String?
    private var cancelled = 0

    init(files: [URL]) {
        for url in files {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
                continue
            }
            for line in data.split(separator: UInt8(ascii: "\n")) {
                guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
                    continue
                }
                self.add(object)
            }
        }
    }

    private mutating func add(_ event: [String: Any]) {
        guard let category = event["cat"] as? String, let name = event["ev"] as? String else {
            return
        }
        if let ts = event["ts"] as? String {
            if self.firstTime == nil {
                self.firstTime = ts
            }
            self.lastTime = ts
        }
        let ms = (event["ms"] as? NSNumber)?.doubleValue ?? 0.0
        switch (category, name) {
        case ("net", "done"), ("net", "fail"):
            let method = event["method"] as? String ?? "?"
            var stats = self.methods[method] ?? MethodStats()
            stats.durations.append(ms)
            stats.bytes += (event["bytes"] as? NSNumber)?.intValue ?? 0
            if name == "fail" {
                stats.failures += 1
                let key = "\(method) \((event["code"] as? NSNumber)?.intValue ?? 0) \(event["error"] as? String ?? "")"
                self.errors[key, default: 0] += 1
            }
            self.methods[method] = stats
            var entry: [String: Any] = ["ts": event["ts"] ?? "", "method": method, "ms": ms]
            for key in ["acc", "id", "netMs", "res", "code", "error"] {
                if let value = event[key] {
                    entry[key] = value
                }
            }
            self.slowest.append(entry)
            if self.slowest.count > 400 {
                self.trimSlowest()
            }
        case ("net", "cancel"):
            self.cancelled += 1
        case ("net", "connection"):
            self.connection.append(["ts": event["ts"] ?? "", "acc": event["acc"] ?? "", "state": event["state"] ?? ""])
            if self.connection.count > 400 {
                self.connection.removeFirst(self.connection.count - 200)
            }
        case ("app", "main.stall"):
            self.stallTotal += ms
            self.stalls.append(["ts": event["ts"] ?? "", "ms": ms])
        default:
            guard let key = event["key"] as? String, category != "net", category != "app" else {
                return
            }
            let id = category + " " + key
            if name == "begin" {
                // A new operation under a key already seen keeps the earlier one under its start time.
                if let previous = self.operations[id] {
                    let earlierId = id + " @" + (previous["ts"] as? String ?? "")
                    self.operations[earlierId] = previous
                    if let index = self.operationOrder.firstIndex(of: id) {
                        self.operationOrder[index] = earlierId
                    }
                }
                var operation: [String: Any] = ["kind": category, "key": key, "ts": event["ts"] ?? "", "steps": [String: Any]()]
                for (field, value) in event where !["ts", "t", "proc", "cat", "ev", "key"].contains(field) {
                    operation[field] = value
                }
                self.operations[id] = operation
                self.operationOrder.append(id)
            } else if var operation = self.operations[id] {
                var steps = operation["steps"] as? [String: Any] ?? [:]
                steps[name] = ms
                operation["steps"] = steps
                operation["maxMs"] = max((operation["maxMs"] as? Double) ?? 0.0, ms)
                self.operations[id] = operation
            }
        }
    }

    private mutating func trimSlowest() {
        self.slowest.sort(by: { (($0["ms"] as? Double) ?? 0) > (($1["ms"] as? Double) ?? 0) })
        self.slowest.removeLast(self.slowest.count - 100)
    }

    private static func percentile(_ sorted: [Double], _ fraction: Double) -> Double {
        guard !sorted.isEmpty else {
            return 0.0
        }
        let index = min(sorted.count - 1, Int((Double(sorted.count - 1) * fraction).rounded()))
        return sorted[index]
    }

    func json() -> [String: Any] {
        var methods: [[String: Any]] = []
        var total = 0
        var failed = 0
        for (method, stats) in self.methods {
            let sorted = stats.durations.sorted()
            total += sorted.count
            failed += stats.failures
            methods.append([
                "method": method,
                "count": sorted.count,
                "failed": stats.failures,
                "p50": Self.percentile(sorted, 0.5),
                "p90": Self.percentile(sorted, 0.9),
                "max": sorted.last ?? 0.0,
                "totalMs": (sorted.reduce(0.0, +) * 10.0).rounded() / 10.0,
                "bytes": stats.bytes
            ])
        }
        methods.sort(by: { (($0["totalMs"] as? Double) ?? 0) > (($1["totalMs"] as? Double) ?? 0) })

        let slowest = Array(self.slowest.sorted(by: { (($0["ms"] as? Double) ?? 0) > (($1["ms"] as? Double) ?? 0) }).prefix(50))
        let errors = self.errors.sorted(by: { $0.value > $1.value }).map { ["error": $0.key, "count": $0.value] as [String: Any] }
        let operations = self.operationOrder.compactMap { self.operations[$0] }
        let slowOperations = Array(operations.sorted(by: { (($0["maxMs"] as? Double) ?? 0) > (($1["maxMs"] as? Double) ?? 0) }).prefix(50))
        let longestStalls = Array(self.stalls.sorted(by: { (($0["ms"] as? Double) ?? 0) > (($1["ms"] as? Double) ?? 0) }).prefix(30))

        return [
            "range": ["from": self.firstTime ?? "", "to": self.lastTime ?? ""],
            "requests": ["total": total, "failed": failed, "cancelled": self.cancelled],
            "methods": methods,
            "slowestRequests": slowest,
            "errors": errors,
            "slowestOperations": slowOperations,
            "operations": Array(operations.suffix(300)),
            "stalls": ["count": self.stalls.count, "totalMs": (self.stallTotal * 10.0).rounded() / 10.0, "longest": longestStalls],
            "connection": Array(self.connection.suffix(200))
        ]
    }
}
