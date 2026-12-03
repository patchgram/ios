import Foundation

public enum PatchgramCrashReason: String {
    case unexpected
}

/// The local report value restored from the former sender, without account or server identifiers.
public struct PatchgramCrashReport {
    public let device: String
    public let appVersion: String
    public let reason: PatchgramCrashReason
    public let timestamp: Date
    public let logName: String
    public let body: Data
}

/// Archives confirmed signals/exceptions before opening a new capture. A forced quit, update,
/// watchdog or jetsam without a captured exception is not labelled a confirmed crash.
public enum PatchgramCrashRecovery {
    private static var started = false

    public static func beginLaunch() {
        guard !self.started else { return }
        self.started = true
        if let directory = PatchgramCrashCapture.directory,
           let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) {
            for trace in files.filter({ $0.pathExtension == "trace" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let vitalsURL = trace.deletingPathExtension().appendingPathExtension("vitals")
                guard let data = try? Data(contentsOf: trace) else { continue }
                // A dying process may leave a partial UTF-8 exception string. Keep its frames.
                let text = String(decoding: data, as: UTF8.self)
                let confirmed = text.contains("\nsignal ") || text.contains("\nexception ")
                if confirmed {
                    func field(_ name: String) -> String {
                        return text.split(separator: "\n").first(where: { $0.hasPrefix(name + "=") }).map { String($0.dropFirst(name.count + 1)) } ?? "unknown"
                    }
                    let vitals = (try? String(contentsOf: vitalsURL, encoding: .utf8)) ?? "No pre-crash sample available."
                    let body = text + "\n---- last pre-crash sample (not an atomic crash snapshot) ----\n" + vitals
                    let date = (try? trace.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
                    let report = PatchgramCrashReport(device: field("machine"), appVersion: "\(field("app_version")) (\(field("build")))", reason: .unexpected, timestamp: date, logName: "Patchgram-Crash-\(trace.deletingPathExtension().lastPathComponent).log", body: Data(body.utf8))
                    guard PatchgramCrashArchive.shared.store(report) != nil else { continue }
                }
                try? FileManager.default.removeItem(at: trace)
                try? FileManager.default.removeItem(at: vitalsURL)
            }
        }
        PatchgramCrashCapture.install()
    }
}
