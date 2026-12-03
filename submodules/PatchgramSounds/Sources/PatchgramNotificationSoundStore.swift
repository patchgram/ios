import Foundation
import AVFoundation
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences
import PatchgramPreferences

// Registry sidecar for one staged notification sound. The audio itself lives in the app group's
// `Library/Sounds` (the one place `UNNotificationSound(named:)` reads from) under
// `pg_<source>_<id>.<ext>`; this JSON row carries what the management UI shows. The Notification
// Service Extension reads neither — the selection value it resolves against embeds the file name.
public struct PatchgramNotificationSoundRegistryEntry: Codable, Equatable {
    public let id: String
    public let title: String
    public let source: PatchgramNotificationSound.Source
    public let fileName: String
    public let duration: Double
    public let addedAt: Int32

    public init(id: String, title: String, source: PatchgramNotificationSound.Source, fileName: String, duration: Double, addedAt: Int32) {
        self.id = id
        self.title = title
        self.source = source
        self.fileName = fileName
        self.duration = duration
        self.addedAt = addedAt
    }

    public var sound: PatchgramNotificationSound {
        return PatchgramNotificationSound(id: self.id, fileName: self.fileName, title: self.title, source: self.source)
    }
}

public enum PatchgramNotificationSoundStoreError: Error {
    case unreadable
    case unsupportedFormat
    case exportFailed
    case storeUnavailable
}

public enum PatchgramNotificationSoundStore {
    // iOS silently ignores notification sounds longer than 30 seconds (the default tri-tone plays
    // instead, with no error anywhere), so everything staged here is hard-trimmed below that.
    public static let maximumDuration: Double = 29.0

    private static let registryFileName = "registry.json"

    // Serializes every load-mutate-write of the registry: imports, pack downloads and the sync
    // finish on different queues, and an unserialized pair loses whichever wrote first.
    private static let registryLock = NSLock()

    // MARK: Directories

    private static func appGroupURL() -> URL? {
        guard let bundleId = Bundle.main.bundleIdentifier else {
            return nil
        }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.\(bundleId)")
    }

    /// The directory `UNNotificationSound(named:)` resolves against. Stock cloud tones are staged
    /// here by the NSE under numeric file-id names; everything of ours carries a `pg_` prefix so
    /// the two owners can never collide.
    public static func soundsDirectory() -> URL? {
        guard let base = self.appGroupURL() else {
            return nil
        }
        let directory = base.appendingPathComponent("Library", isDirectory: true).appendingPathComponent("Sounds", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
        return directory
    }

    private static func registryDirectory() -> URL? {
        guard let base = self.appGroupURL() else {
            return nil
        }
        let directory = base.appendingPathComponent("patchgram-sounds", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
        if (try? directory.resourceValues(forKeys: [.isExcludedFromBackupKey]))?.isExcludedFromBackup != true {
            var mutableURL = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? mutableURL.setResourceValues(values)
        }
        return directory
    }

    private static func registryURL() -> URL? {
        return self.registryDirectory()?.appendingPathComponent(self.registryFileName)
    }

    // MARK: Registry

    public static func list() -> [PatchgramNotificationSoundRegistryEntry] {
        guard let url = self.registryURL(), let data = try? Data(contentsOf: url) else {
            return []
        }
        guard let entries = try? JSONDecoder().decode([PatchgramNotificationSoundRegistryEntry].self, from: data) else {
            return []
        }
        return entries
    }

    private static func writeRegistry(_ entries: [PatchgramNotificationSoundRegistryEntry]) {
        guard let url = self.registryURL(), let data = try? JSONEncoder().encode(entries) else {
            return
        }
        try? data.write(to: url, options: [.atomic])
    }

    public static func entry(id: String) -> PatchgramNotificationSoundRegistryEntry? {
        return self.list().first(where: { $0.id == id })
    }

    public static func fileURL(fileName: String) -> URL? {
        return self.soundsDirectory()?.appendingPathComponent(fileName)
    }

    public static func isStaged(fileName: String) -> Bool {
        guard let url = self.fileURL(fileName: fileName) else {
            return false
        }
        return FileManager.default.fileExists(atPath: url.path)
    }

    // MARK: Adding

    /// Stages an audio file as a notification sound. mp3 within the duration limit is byte-copied
    /// (iOS plays mp3 from the group `Library/Sounds` as-is); everything else — or anything longer
    /// than the limit — is transcoded/trimmed to m4a. Runs its completion on an arbitrary queue.
    public static func add(fromURL sourceURL: URL, title: String, source: PatchgramNotificationSound.Source, id: String? = nil, completion: @escaping (Result<PatchgramNotificationSoundRegistryEntry, PatchgramNotificationSoundStoreError>) -> Void) {
        guard self.soundsDirectory() != nil else {
            completion(.failure(.storeUnavailable))
            return
        }
        let asset = AVURLAsset(url: sourceURL)
        asset.loadValuesAsynchronously(forKeys: ["duration", "tracks"]) {
            var durationError: NSError?
            guard asset.statusOfValue(forKey: "duration", error: &durationError) == .loaded else {
                completion(.failure(.unreadable))
                return
            }
            let assetDuration = CMTimeGetSeconds(asset.duration)
            guard assetDuration.isFinite, assetDuration > 0.1 else {
                completion(.failure(.unreadable))
                return
            }
            let soundId = id ?? UUID().uuidString.lowercased()
            let sourceExtension = sourceURL.pathExtension.lowercased()
            if sourceExtension == "mp3" && assetDuration <= self.maximumDuration {
                self.stageCopy(sourceURL: sourceURL, soundId: soundId, fileExtension: "mp3", title: title, source: source, duration: assetDuration, completion: completion)
            } else {
                self.stageTranscode(asset: asset, soundId: soundId, title: title, source: source, duration: min(assetDuration, self.maximumDuration), completion: completion)
            }
        }
    }

    private static func stagedFileName(soundId: String, source: PatchgramNotificationSound.Source, fileExtension: String) -> String {
        // The id may come from the backend catalog; keep the name filesystem-safe.
        let safeId = soundId.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return "pg_\(source.rawValue)_\(safeId).\(fileExtension)"
    }

    private static func stageCopy(sourceURL: URL, soundId: String, fileExtension: String, title: String, source: PatchgramNotificationSound.Source, duration: Double, completion: @escaping (Result<PatchgramNotificationSoundRegistryEntry, PatchgramNotificationSoundStoreError>) -> Void) {
        let fileName = self.stagedFileName(soundId: soundId, source: source, fileExtension: fileExtension)
        guard let targetURL = self.fileURL(fileName: fileName) else {
            completion(.failure(.storeUnavailable))
            return
        }
        try? FileManager.default.removeItem(at: targetURL)
        do {
            try FileManager.default.copyItem(at: sourceURL, to: targetURL)
        } catch {
            completion(.failure(.exportFailed))
            return
        }
        completion(.success(self.register(soundId: soundId, title: title, source: source, fileName: fileName, duration: duration)))
    }

    private static func stageTranscode(asset: AVURLAsset, soundId: String, title: String, source: PatchgramNotificationSound.Source, duration: Double, completion: @escaping (Result<PatchgramNotificationSoundRegistryEntry, PatchgramNotificationSoundStoreError>) -> Void) {
        let fileName = self.stagedFileName(soundId: soundId, source: source, fileExtension: "m4a")
        guard let targetURL = self.fileURL(fileName: fileName) else {
            completion(.failure(.storeUnavailable))
            return
        }
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            completion(.failure(.unsupportedFormat))
            return
        }
        try? FileManager.default.removeItem(at: targetURL)
        export.outputURL = targetURL
        export.outputFileType = .m4a
        export.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: self.maximumDuration, preferredTimescale: 44100))
        export.exportAsynchronously {
            guard export.status == .completed else {
                try? FileManager.default.removeItem(at: targetURL)
                completion(.failure(.exportFailed))
                return
            }
            completion(.success(self.register(soundId: soundId, title: title, source: source, fileName: fileName, duration: duration)))
        }
    }

    private static func register(soundId: String, title: String, source: PatchgramNotificationSound.Source, fileName: String, duration: Double) -> PatchgramNotificationSoundRegistryEntry {
        let entry = PatchgramNotificationSoundRegistryEntry(id: soundId, title: title, source: source, fileName: fileName, duration: duration, addedAt: Int32(Date().timeIntervalSince1970))
        self.registryLock.lock()
        var entries = self.list().filter { $0.id != soundId }
        entries.append(entry)
        self.writeRegistry(entries)
        self.registryLock.unlock()
        return entry
    }

    // MARK: Removing

    /// Deletes a sound and scrubs every selection that referenced it, so the next push falls back
    /// to the stock behavior rather than to a dangling file name.
    public static func remove(id: String, accountManager: AccountManager<TelegramAccountManagerTypes>) {
        self.registryLock.lock()
        let entries = self.list()
        guard let entry = entries.first(where: { $0.id == id }) else {
            self.registryLock.unlock()
            return
        }
        if let fileURL = self.fileURL(fileName: entry.fileName) {
            try? FileManager.default.removeItem(at: fileURL)
        }
        self.writeRegistry(entries.filter { $0.id != id })
        self.registryLock.unlock()
        let _ = updatePatchgramSettingsInteractively(accountManager: accountManager, { settings in
            var settings = settings
            if settings.notificationSound?.id == id {
                settings.notificationSound = nil
            }
            settings.peerNotificationSounds = settings.peerNotificationSounds.filter { $0.value.id != id }
            return settings
        }).start()
    }

    // MARK: Hygiene

    /// Deletes `pg_*` files in `Library/Sounds` that nothing references — the leftovers of
    /// interrupted imports. Stock tones (numeric names, no prefix) are never touched. Three
    /// safety rails: file names the current selections point at survive even without a registry
    /// entry, anything modified within the last hour survives (an import's file lands before its
    /// registry row, and a sweep in that window would eat it), and the whole pass runs at most
    /// once per process.
    public static func sweepOrphans() {
        self.registryLock.lock()
        if self.didSweep {
            self.registryLock.unlock()
            return
        }
        self.didSweep = true
        self.registryLock.unlock()
        guard let directory = self.soundsDirectory() else {
            return
        }
        var referenced = Set(self.list().map { $0.fileName })
        referenced.formUnion(PatchgramNotificationSoundResolver.referencedFileNames())
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for url in files {
            let name = url.lastPathComponent
            guard name.hasPrefix("pg_") && !referenced.contains(name) else {
                continue
            }
            if let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, Date().timeIntervalSince(modified) < 60.0 * 60.0 {
                continue
            }
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static var didSweep = false
}
