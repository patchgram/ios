import Foundation

/// Local crash files, archived before starting a new capture. Restored from d60ef95779^.
public final class PatchgramCrashArchive {
    public static let shared = PatchgramCrashArchive()

    public struct Entry: Equatable {
        public let id: String
        public let timestamp: Date
        public let reason: PatchgramCrashReason
        public let appVersion: String
        public let device: String
        public let logName: String
        public let byteCount: Int

    }

    private let queue = DispatchQueue(label: "org.patchgram.crashArchive")

    // Resolved once in init rather than lazily: the archive is written from a background queue and
    // read from the main one, and a `lazy var` would let the two race on the first access.
    private let directoryURL: URL?

    private init() {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            self.directoryURL = nil
            return
        }
        var url = base.appendingPathComponent("patchgram-crash-archive-v2", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            // Diagnostics stay on this device and are excluded from backups.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        } catch {
            self.directoryURL = nil
            return
        }
        self.directoryURL = url
    }

    /// Persists the exact local report bytes before the pending capture is removed.
    @discardableResult
    public func store(_ report: PatchgramCrashReport) -> String? {
        guard let directory = self.directoryURL else {
            return nil
        }
        let id = UUID().uuidString
        return self.queue.sync {
            do {
                try report.body.write(to: directory.appendingPathComponent("\(id).log"), options: .atomic)
            } catch {
                return nil
            }
            let metadata: [String: Any] = [
                "id": id,
                "timestamp": report.timestamp.timeIntervalSince1970,
                "reason": report.reason.rawValue,
                "appVersion": report.appVersion,
                "device": report.device,
                "logName": report.logName,
                "byteCount": report.body.count
            ]
            guard self.writeMetadata(metadata, id: id, directory: directory) else {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(id).log"))
                return nil
            }
            return id
        }
    }

    /// Newest first — the crash a user is looking for is almost always the one that just happened.
    public func entries() -> [Entry] {
        guard let directory = self.directoryURL else {
            return []
        }
        return self.queue.sync {
            return self.entriesLocked(directory: directory)
        }
    }

    public func report(for entry: Entry) -> PatchgramCrashReport? {
        guard let directory = self.directoryURL else {
            return nil
        }
        return self.queue.sync {
            guard let body = try? Data(contentsOf: directory.appendingPathComponent("\(entry.id).log"), options: .mappedIfSafe) else {
                return nil
            }
            return PatchgramCrashReport(
                device: entry.device,
                appVersion: entry.appVersion,
                reason: entry.reason,
                timestamp: entry.timestamp,
                logName: entry.logName,
                body: body
            )
        }
    }

    public func remove(id: String) {
        guard let directory = self.directoryURL else {
            return
        }
        self.queue.sync {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(id).log"))
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(id).json"))
        }
    }

    public func removeAll() {
        guard let directory = self.directoryURL else {
            return
        }
        self.queue.sync {
            for entry in self.entriesLocked(directory: directory) {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(entry.id).log"))
                try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(entry.id).json"))
            }
        }
    }

    // MARK: - Storage

    private func entriesLocked(directory: URL) -> [Entry] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            return []
        }
        var result: [Entry] = []
        for name in names where name.hasSuffix(".json") {
            let id = String(name.dropLast(".json".count))
            guard let metadata = self.readMetadata(id: id, directory: directory),
                  let entry = self.entry(from: metadata) else {
                continue
            }
            // Skip incomplete entries whose report file is missing.
            guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("\(entry.id).log").path) else {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
                continue
            }
            result.append(entry)
        }
        return result.sorted(by: { $0.timestamp > $1.timestamp })
    }

    private func entry(from metadata: [String: Any]) -> Entry? {
        guard let id = metadata["id"] as? String, UUID(uuidString: id) != nil,
              let timestamp = metadata["timestamp"] as? TimeInterval,
              let reason = (metadata["reason"] as? String).flatMap(PatchgramCrashReason.init(rawValue:)) else {
            return nil
        }
        return Entry(
            id: id,
            timestamp: Date(timeIntervalSince1970: timestamp),
            reason: reason,
            appVersion: metadata["appVersion"] as? String ?? "unknown",
            device: metadata["device"] as? String ?? "unknown",
            logName: metadata["logName"] as? String ?? "Patchgram-Crash.log",
            byteCount: metadata["byteCount"] as? Int ?? 0
        )
    }

    private func readMetadata(id: String, directory: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("\(id).json")) else {
            return nil
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func writeMetadata(_ metadata: [String: Any], id: String, directory: URL) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: metadata) else {
            return false
        }
        do {
            try data.write(to: directory.appendingPathComponent("\(id).json"), options: .atomic)
        } catch {
            return false
        }
        return true
    }
}
