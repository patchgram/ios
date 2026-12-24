import Foundation

/// The plain copies of the demo videos that `PhoneDemoComponent` plays with AVAssetReader (Premium "What's Included"
/// and Patchgram's usage examples). They are kept in the account's folder, so a demo opened again plays at once, and
/// Storage Usage clears them together with "Misc".
public enum PatchgramDemoVideoCache {
    static let sweeper = PatchgramDemoVideoSweeper(temporaryDirectoryPath: NSTemporaryDirectory())

    public static func directoryPath(accountBasePath: String) -> String {
        return accountBasePath + "/patchgram-demo-videos"
    }

    /// A file at this path is complete: it is written beside it and renamed.
    public static func videoPath(accountBasePath: String, fileId: Int64) -> String {
        return self.directoryPath(accountBasePath: accountBasePath) + "/\(fileId).mp4"
    }

    /// Creates the directory. Call it before every write to `videoPath`: the first call for a directory removes what
    /// a killed export left there, and that is safe only while no export into it can have started.
    public static func prepareDirectory(accountBasePath: String) {
        self.prepareDirectory(accountBasePath: accountBasePath, sweeper: self.sweeper)
    }

    /// Removes every copy before it returns.
    public static func removeAll(accountBasePath: String) {
        self.removeAll(accountBasePath: accountBasePath, sweeper: self.sweeper)
    }

    static func prepareDirectory(accountBasePath: String, sweeper: PatchgramDemoVideoSweeper) {
        let path = self.directoryPath(accountBasePath: accountBasePath)
        sweeper.sweepOnce(directoryPath: path)
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    }

    static func removeAll(accountBasePath: String, sweeper: PatchgramDemoVideoSweeper) {
        try? FileManager.default.removeItem(atPath: self.directoryPath(accountBasePath: accountBasePath))
        sweeper.removeOldTemporaryCopies()
    }
}

/// Removes leftovers, once per process for each place.
final class PatchgramDemoVideoSweeper {
    private let temporaryDirectoryPath: String
    private let lock = NSLock()
    private var sweptTemporaryDirectory = false
    private var sweptDirectoryPaths = Set<String>()

    init(temporaryDirectoryPath: String) {
        self.temporaryDirectoryPath = temporaryDirectoryPath
    }

    func sweepOnce(directoryPath: String) {
        // Held while removing: a second caller must not start its export until the sweep is over.
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        if !self.sweptTemporaryDirectory {
            self.sweptTemporaryDirectory = true
            self.removeOldTemporaryCopies()
        }
        if self.sweptDirectoryPaths.insert(directoryPath).inserted {
            // `MediaBoxContent.write`'s temporary file: ".<uuid>.tgexport" beside the destination.
            removeFiles(inDirectory: directoryPath, where: { $0.hasSuffix(".tgexport") })
        }
    }

    /// Earlier builds copied a video to `tmp/phone-demo-<file id>-<uuid>.mp4` for every view and removed the copy when
    /// the view went away, so an app that was killed left it there for good. Nothing writes these any more.
    func removeOldTemporaryCopies() {
        removeFiles(inDirectory: self.temporaryDirectoryPath, where: { $0.hasPrefix("phone-demo-") })
    }
}

private func removeFiles(inDirectory path: String, where isRemoved: (String) -> Bool) {
    for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] where isRemoved(name) {
        try? FileManager.default.removeItem(atPath: (path as NSString).appendingPathComponent(name))
    }
}
