import Foundation
import PatchgramCrashNative

/// Restores the capture entry point removed in d60ef95779, using a native signal writer.
/// Each session owns separate pending files, so a failed archive never overwrites a crash.
public enum PatchgramCrashCapture {
    static var directory: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        var directory = base.appendingPathComponent("patchgram-crash-pending", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            return directory
        } catch {
            return nil
        }
    }

    static func install() {
        guard let directory = self.directory else { return }
        let trace = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("trace")
        if trace.path.withCString({ PGCrashInstall($0) }) {
            PatchgramCrashVitals.start(fileURL: trace.deletingPathExtension().appendingPathExtension("vitals"))
        }
    }
}
