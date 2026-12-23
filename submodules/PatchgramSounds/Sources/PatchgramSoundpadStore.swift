import Foundation
import AVFoundation
import PatchgramLegacyUI

// One soundpad sound: an entry of the backend pack or a file the user imported. `emojiFileId` is
// a Telegram custom-emoji document id the user assigned through the native picker (nil = the
// grid/list shows a plain glyph). Files live in `Library/PatchgramSoundpad/` of the
// app group, or of the app's own container when the install has no app group.
public struct PatchgramSoundpadSound: Codable, Equatable {
    public enum Source: String, Codable {
        case pack
        case local
    }

    public let id: String
    public let source: Source
    public var title: String
    public let duration: Double
    public var emojiFileId: Int64?
    public var fileName: String
    public var order: Int32
    // The catalog hash the pack file was downloaded against; a changed hash in the catalog means
    // the backend re-encoded the audio and the file must be fetched again. nil for local sounds
    // (and entries staged before this field existed).
    public var sha256: String?
    // Set once the user renames a sound; the hourly sync then stops re-imposing catalog titles.
    public var titleEdited: Bool?
    // A hidden sound stays in the settings list (and keeps its file) but leaves the in-call grid.
    public var hidden: Bool?

    public init(id: String, source: Source, title: String, duration: Double, emojiFileId: Int64?, fileName: String, order: Int32, sha256: String? = nil, titleEdited: Bool? = nil, hidden: Bool? = nil) {
        self.id = id
        self.source = source
        self.title = title
        self.duration = duration
        self.emojiFileId = emojiFileId
        self.fileName = fileName
        self.order = order
        self.sha256 = sha256
        self.titleEdited = titleEdited
        self.hidden = hidden
    }
}

private struct PatchgramSoundpadRegistry: Codable {
    var sounds: [PatchgramSoundpadSound]
    // Curated pack sounds the user swiped away. Remembered separately so the hourly catalog sync
    // does not resurrect them: the pack mirrors the catalog, minus exactly this set.
    var hiddenPackIds: Set<String>
    // Set once the user drags sounds into their own order; the hourly sync then stops re-imposing
    // catalog order on pack sounds, and newly appearing pack sounds append at the end instead.
    var orderEdited: Bool?

    init(sounds: [PatchgramSoundpadSound], hiddenPackIds: Set<String>, orderEdited: Bool? = nil) {
        self.sounds = sounds
        self.hiddenPackIds = hiddenPackIds
        self.orderEdited = orderEdited
    }
}

/// Why a sound was not added. The two are told apart because they need different fixes: another file,
/// or an install that can store it.
public enum PatchgramSoundpadImportError: Error {
    case unreadableAudio
    case storageUnavailable

    public var localizedText: String {
        switch self {
        case .unreadableAudio:
            return patchgramLocalized("The file could not be read as audio.")
        case .storageUnavailable:
            return patchgramLocalized("The sound could not be saved on this device.")
        }
    }
}

public enum PatchgramSoundpadStore {
    // The call mixer holds a whole decoded clip in memory (48 kHz mono int16 ≈ 94 KB/s), so the
    // cap bounds both disk and the in-call footprint.
    public static let maximumDuration: Double = 30.0

    private static let registryFileName = "registry.json"

    // Serializes every load-mutate-write of the registry: the hourly sync runs off-main while
    // the user renames/deletes on the main thread, and an unserialized pair resurrects deleted
    // sounds or drops a rename.
    private static let registryLock = NSLock()

    /// Where the sync writes downloaded pack files before registering them.
    public static func packFileDirectory() -> URL? {
        return self.directory()
    }

    // Inside `Library`, and that is load-bearing: `performAppGroupUpgrades` runs at every launch
    // and deletes every directory at the group's root that is not `telegram-data` or `Library`.
    // A soundpad kept at the root was therefore written correctly and swept away before the next
    // launch could read it — which is exactly how sounds kept vanishing.
    private static func soundpadDirectory(inBase base: URL) -> URL {
        return base.appendingPathComponent("Library", isDirectory: true).appendingPathComponent("PatchgramSoundpad", isDirectory: true)
    }

    // An install re-signed with a profile that carries no app group has no shared container. The app
    // then keeps its data in this folder of its own container (`AppDelegate`), and so do the sounds.
    // Resolved once per process: which of the two exists depends on the signature alone.
    private static let resolvedDirectory: URL? = {
        let fallback = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first.map { applicationSupport in
            return soundpadDirectory(inBase: applicationSupport.appendingPathComponent("patchgram-app-group", isDirectory: true))
        }
        guard let bundleId = Bundle.main.bundleIdentifier,
              let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.\(bundleId)") else {
            return fallback
        }
        let directory = soundpadDirectory(inBase: group)
        // The app group came back with a proper signature: the sounds saved without it move along.
        if let fallback, FileManager.default.fileExists(atPath: fallback.path), !FileManager.default.fileExists(atPath: directory.path) {
            try? FileManager.default.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.moveItem(at: fallback, to: directory)
        }
        return directory
    }()

    private static func directory() -> URL? {
        guard let directory = self.resolvedDirectory else {
            return nil
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
        } catch {
            // Nothing can be stored if this fails, and it used to fail silently — an earlier attempt
            // to pin a file-protection class here stopped the directory being created at all, and
            // every write after it went nowhere without a word.
            if !FileManager.default.fileExists(atPath: directory.path) {
                return nil
            }
        }
        if (try? directory.resourceValues(forKeys: [.isExcludedFromBackupKey]))?.isExcludedFromBackup != true {
            var mutableURL = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? mutableURL.setResourceValues(values)
        }
        return directory
    }

    /// Nil when the registry exists but could not be read, as opposed to an empty registry meaning
    /// there is nothing saved yet. Every writer here works by reading, changing and writing back, so
    /// conflating the two is how a single failed read erases every sound: the next writer would
    /// persist its own change on top of an emptiness it invented.
    private static func loadRegistryIfReadable() -> PatchgramSoundpadRegistry? {
        guard let directory = self.directory() else {
            return nil
        }
        let url = directory.appendingPathComponent(self.registryFileName)
        if !FileManager.default.fileExists(atPath: url.path) {
            return PatchgramSoundpadRegistry(sounds: [], hiddenPackIds: [])
        }
        guard let data = try? Data(contentsOf: url) else {
            return nil
        }
        guard let registry = try? JSONDecoder().decode(PatchgramSoundpadRegistry.self, from: data) else {
            return nil
        }
        return registry
    }

    private static func loadRegistry() -> PatchgramSoundpadRegistry {
        return self.loadRegistryIfReadable() ?? PatchgramSoundpadRegistry(sounds: [], hiddenPackIds: [])
    }

    @discardableResult
    private static func writeRegistry(_ registry: PatchgramSoundpadRegistry) -> Bool {
        guard let directory = self.directory(), let data = try? JSONEncoder().encode(registry) else {
            return false
        }
        let url = directory.appendingPathComponent(self.registryFileName)
        do {
            try data.write(to: url, options: [.atomic])
            return true
        } catch {
            return false
        }
    }


    public static func list() -> [PatchgramSoundpadSound] {
        return self.loadRegistry().sounds.sorted(by: { lhs, rhs in
            if lhs.order != rhs.order {
                return lhs.order < rhs.order
            }
            return lhs.id < rhs.id
        })
    }

    public static func hiddenPackIds() -> Set<String> {
        return self.loadRegistry().hiddenPackIds
    }

    public static func fileURL(for sound: PatchgramSoundpadSound) -> URL? {
        return self.directory()?.appendingPathComponent(sound.fileName)
    }

    /// Imports a local audio file. Files within the duration cap are copied as-is (the in-call
    /// decoder reads anything AVFoundation opens); longer ones are trimmed to the cap through an
    /// m4a export instead of being rejected. Completion on an arbitrary queue.
    public static func addLocal(fromURL sourceURL: URL, title: String, emojiFileId: Int64?, completion: @escaping (Result<PatchgramSoundpadSound, PatchgramSoundpadImportError>) -> Void) {
        guard let directory = self.directory() else {
            completion(.failure(.storageUnavailable))
            return
        }
        let asset = AVURLAsset(url: sourceURL)
        asset.loadValuesAsynchronously(forKeys: ["duration"]) {
            var error: NSError?
            guard asset.statusOfValue(forKey: "duration", error: &error) == .loaded else {
                completion(.failure(.unreadableAudio))
                return
            }
            let duration = CMTimeGetSeconds(asset.duration)
            guard duration.isFinite, duration > 0.1 else {
                completion(.failure(.unreadableAudio))
                return
            }
            let id = UUID().uuidString.lowercased()
            if duration <= self.maximumDuration {
                let fileExtension = sourceURL.pathExtension.isEmpty ? "mp3" : sourceURL.pathExtension.lowercased()
                let fileName = "\(id).\(fileExtension)"
                do {
                    try FileManager.default.copyItem(at: sourceURL, to: directory.appendingPathComponent(fileName))
                } catch {
                    completion(.failure(.storageUnavailable))
                    return
                }
                self.registerLocal(id: id, title: title, duration: duration, emojiFileId: emojiFileId, fileName: fileName, completion: completion)
            } else {
                let fileName = "\(id).m4a"
                guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
                    completion(.failure(.unreadableAudio))
                    return
                }
                export.outputURL = directory.appendingPathComponent(fileName)
                export.outputFileType = .m4a
                export.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: self.maximumDuration, preferredTimescale: 44100))
                export.exportAsynchronously {
                    guard export.status == .completed else {
                        try? FileManager.default.removeItem(at: directory.appendingPathComponent(fileName))
                        completion(.failure((export.error as? AVError)?.code == .diskFull ? .storageUnavailable : .unreadableAudio))
                        return
                    }
                    self.registerLocal(id: id, title: title, duration: self.maximumDuration, emojiFileId: emojiFileId, fileName: fileName, completion: completion)
                }
            }
        }
    }

    private static func registerLocal(id: String, title: String, duration: Double, emojiFileId: Int64?, fileName: String, completion: @escaping (Result<PatchgramSoundpadSound, PatchgramSoundpadImportError>) -> Void) {
        // A file the registry does not name would stay on disk with nothing to remove it.
        let fail: () -> Void = {
            if let url = self.directory()?.appendingPathComponent(fileName) {
                try? FileManager.default.removeItem(at: url)
            }
            completion(.failure(.storageUnavailable))
        }
        self.registryLock.lock()
        // This one unlocks by hand rather than by defer, so bailing out has to do both — and the
        // caller is waiting on a completion that must arrive either way.
        guard var registry = self.loadRegistryIfReadable() else {
            self.registryLock.unlock()
            fail()
            return
        }
        let nextOrder = (registry.sounds.map { $0.order }.max() ?? 0) + 1
        let sound = PatchgramSoundpadSound(id: id, source: .local, title: title, duration: duration, emojiFileId: emojiFileId, fileName: fileName, order: nextOrder)
        registry.sounds.append(sound)
        let isSaved = self.writeRegistry(registry)
        self.registryLock.unlock()
        if isSaved {
            completion(.success(sound))
        } else {
            fail()
        }
    }

    /// Registers a pack sound whose file the sync has already written into the directory.
    /// Metadata refreshes respect the user's edits: a renamed sound keeps its name, an assigned
    /// emoji is never replaced by the catalog default.
    public static func registerPackSound(id: String, title: String, duration: Double, emojiFileId: Int64?, fileName: String, order: Int32, sha256: String?) {
        self.registryLock.lock()
        defer {
            self.registryLock.unlock()
        }
        guard var registry = self.loadRegistryIfReadable() else {
            return
        }
        guard !registry.hiddenPackIds.contains(id) else {
            return
        }
        if let index = registry.sounds.firstIndex(where: { $0.id == id }) {
            var existing = registry.sounds[index]
            if existing.titleEdited != true {
                existing.title = title
            }
            if registry.orderEdited != true {
                existing.order = order
            }
            existing.sha256 = sha256
            if existing.fileName != fileName {
                // A re-download can land under another extension; the superseded file goes with
                // the old name or it would linger forever (nothing else sweeps this directory).
                if let oldURL = self.directory()?.appendingPathComponent(existing.fileName) {
                    try? FileManager.default.removeItem(at: oldURL)
                }
                existing.fileName = fileName
            }
            if existing.emojiFileId == nil {
                existing.emojiFileId = emojiFileId
            }
            registry.sounds[index] = existing
        } else {
            let effectiveOrder = registry.orderEdited == true ? ((registry.sounds.map { $0.order }.max() ?? 0) + 1) : order
            registry.sounds.append(PatchgramSoundpadSound(id: id, source: .pack, title: title, duration: duration, emojiFileId: emojiFileId, fileName: fileName, order: effectiveOrder, sha256: sha256))
        }
        self.writeRegistry(registry)
    }

    /// Persists the order the user dragged the sounds into: each sound's `order` becomes its index
    /// in `ids`. Also stops the sync from re-imposing catalog order from now on.
    public static func applyUserOrder(ids: [String]) {
        self.registryLock.lock()
        defer {
            self.registryLock.unlock()
        }
        guard var registry = self.loadRegistryIfReadable() else {
            return
        }
        for index in 0 ..< registry.sounds.count {
            if let position = ids.firstIndex(of: registry.sounds[index].id) {
                registry.sounds[index].order = Int32(position)
            }
        }
        registry.orderEdited = true
        self.writeRegistry(registry)
    }

    public static func setHidden(id: String, hidden: Bool) {
        self.registryLock.lock()
        defer {
            self.registryLock.unlock()
        }
        guard var registry = self.loadRegistryIfReadable() else {
            return
        }
        guard let index = registry.sounds.firstIndex(where: { $0.id == id }) else {
            return
        }
        registry.sounds[index].hidden = hidden ? true : nil
        self.writeRegistry(registry)
    }

    /// Drops pack sounds that vanished from the catalog (their files too), keeping local imports.
    public static func prunePackSounds(keepingIds: Set<String>) {
        self.registryLock.lock()
        defer {
            self.registryLock.unlock()
        }
        guard var registry = self.loadRegistryIfReadable() else {
            return
        }
        let removed = registry.sounds.filter { $0.source == .pack && !keepingIds.contains($0.id) }
        guard !removed.isEmpty else {
            return
        }
        for sound in removed {
            if let url = self.fileURL(for: sound) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        registry.sounds.removeAll(where: { sound in removed.contains(where: { $0.id == sound.id }) })
        self.writeRegistry(registry)
    }

    public static func remove(id: String) {
        self.registryLock.lock()
        defer {
            self.registryLock.unlock()
        }
        guard var registry = self.loadRegistryIfReadable() else {
            return
        }
        guard let sound = registry.sounds.first(where: { $0.id == id }) else {
            return
        }
        if let url = self.fileURL(for: sound) {
            try? FileManager.default.removeItem(at: url)
        }
        registry.sounds.removeAll(where: { $0.id == id })
        if sound.source == .pack {
            registry.hiddenPackIds.insert(id)
        }
        self.writeRegistry(registry)
    }

    public static func updateSound(id: String, title: String? = nil, emojiFileId: Int64?? = nil) {
        self.registryLock.lock()
        defer {
            self.registryLock.unlock()
        }
        guard var registry = self.loadRegistryIfReadable() else {
            return
        }
        guard let index = registry.sounds.firstIndex(where: { $0.id == id }) else {
            return
        }
        var sound = registry.sounds[index]
        if let title {
            sound.title = title
            sound.titleEdited = true
        }
        if let emojiFileId {
            sound.emojiFileId = emojiFileId
        }
        registry.sounds[index] = sound
        self.writeRegistry(registry)
    }

    public static func isStaged(_ sound: PatchgramSoundpadSound) -> Bool {
        guard let url = self.fileURL(for: sound) else {
            return false
        }
        return FileManager.default.fileExists(atPath: url.path)
    }
}
