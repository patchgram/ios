import Foundation

// One participant captured during a group-call recording (the union of everyone who was in the call at
// any point while recording, including those who left before it ended). peerId is the plain user id.
public struct PatchgramCallParticipant: Codable, Equatable {
    public let peerId: Int64
    public let username: String?
    public let name: String

    public init(peerId: Int64, username: String?, name: String) {
        self.peerId = peerId
        self.username = username
        self.name = name
    }
}

// Persisted metadata for one saved call recording. The audio file and this JSON sidecar live side by
// side in the recordings directory (`<id>.<ext>` and `<id>.json`).
public struct PatchgramCallRecordingInfo: Codable, Equatable {
    public let id: String
    public let peerId: Int64
    public let peerName: String
    public let date: Int32
    public let duration: Double
    public let fileName: String
    public let format: String
    // The voice-capture mode the recording was made with (PatchgramCallRecordingVoiceCapture raw value:
    // 0 = only me, 1 = only interlocutor, 2 = everyone). Optional so recordings saved before this field
    // existed still decode (they simply have no stored capture mode).
    public let voiceCapture: Int32?
    // The peer's username (without "@"), captured at record time, for the send caption. Optional — nil
    // when the peer has no username or for recordings saved before this field existed.
    public let peerUsername: String?
    // True for group-call recordings (no single interlocutor); the list shows "Group Call" + a neutral
    // avatar instead of a peer. Optional so recordings saved before this field existed still decode.
    public let isGroupCall: Bool?
    // For group-call recordings: everyone who was in the call while it recorded. Optional/backward-safe.
    public let participants: [PatchgramCallParticipant]?

    public init(id: String, peerId: Int64, peerName: String, date: Int32, duration: Double, fileName: String, format: String, voiceCapture: Int32?, peerUsername: String?, isGroupCall: Bool?, participants: [PatchgramCallParticipant]?) {
        self.id = id
        self.peerId = peerId
        self.peerName = peerName
        self.date = date
        self.duration = duration
        self.fileName = fileName
        self.format = format
        self.voiceCapture = voiceCapture
        self.peerUsername = peerUsername
        self.isGroupCall = isGroupCall
        self.participants = participants
    }
}

public enum PatchgramCallRecordingStore {
    private static var didMigrate = false

    // Recordings used to live in Documents, which is part of every device backup — an unencrypted
    // iTunes backup handed over the audio of every recorded call. The app group container is
    // excluded from backup (AccountManager marks its root), so they live there now, encrypted.
    public static func directory() -> URL {
        guard let base = self.baseDirectory() else {
            // Nowhere safe to write. Answering with a directory under the temporary path would look
            // like it worked right up until the system emptied it.
            return URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("PatchgramCallRecordingsUnavailable", isDirectory: true)
        }
        let directory = base.appendingPathComponent("Library", isDirectory: true).appendingPathComponent("PatchgramCallRecordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
        ])
        // Marked on the directory itself rather than relying on the app group root being excluded,
        // so staying out of backups does not depend on which base was available.
        if (try? directory.resourceValues(forKeys: [.isExcludedFromBackupKey]))?.isExcludedFromBackup != true {
            var mutableURL = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? mutableURL.setResourceValues(values)
        }
        self.migrateFromDocumentsIfNeeded(into: directory)
        return directory
    }

    // Legacy remembered-base key, still written for older builds that read it.
    private static let baseKindKey = "patchgram.callRecordings.baseKind"

    private enum BaseKind: String {
        case appGroup
        case applicationSupport
    }

    // Everything below goes inside `Library` when the base is the app group: that container's root
    // is swept at every launch by `performAppGroupUpgrades`, which keeps only `telegram-data` and
    // `Library`. Recordings kept at the root were being deleted without anyone deleting them.
    private static func url(for kind: BaseKind) -> URL? {
        switch kind {
        case .appGroup:
            guard let bundleId = Bundle.main.bundleIdentifier else {
                return nil
            }
            return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.\(bundleId)")
        case .applicationSupport:
            guard let applicationSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
                return nil
            }
            try? FileManager.default.createDirectory(at: applicationSupport, withIntermediateDirectories: true)
            return applicationSupport
        }
    }

    // The two bases can end up BOTH holding recordings: a stretch of builds without the app-group
    // entitlement writes to Application Support, and when the group comes back the store would
    // otherwise switch base and the interim recordings would "disappear" while still on disk. So
    // the answer is always the preferred base, and once per process whatever the other base holds
    // is merged in.
    private static var didMergeAlternateBase = false

    private static func baseDirectory() -> URL? {
        let preferred: BaseKind = self.url(for: .appGroup) != nil ? .appGroup : .applicationSupport
        guard let preferredURL = self.url(for: preferred) else {
            // Deliberately no temporary-directory fallback. The system empties it whenever it likes,
            // and a recording written there is one that will be gone without anyone deleting it —
            // worse than not recording at all, which is what returning nothing here means.
            return nil
        }
        if !self.didMergeAlternateBase {
            self.didMergeAlternateBase = true
            self.migrateRecordings(from: preferred == .appGroup ? .applicationSupport : .appGroup, to: preferredURL)
        }
        UserDefaults.standard.set(preferred.rawValue, forKey: self.baseKindKey)
        return preferredURL
    }

    /// Moves an existing store to a new base, so changing where recordings live never loses them.
    private static func migrateRecordings(from kind: BaseKind, to destinationBase: URL) {
        guard let sourceBase = self.url(for: kind) else {
            return
        }
        for folder in ["PatchgramCallRecordings", "PatchgramCallRecordingsCache", "PatchgramCallRecordingsScratch"] {
            let source = sourceBase.appendingPathComponent(folder, isDirectory: true)
            guard FileManager.default.fileExists(atPath: source.path), let files = try? FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) else {
                continue
            }
            let destination = destinationBase.appendingPathComponent(folder, isDirectory: true)
            try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true, attributes: [
                .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
            ])
            for url in files {
                let target = destination.appendingPathComponent(url.lastPathComponent)
                if FileManager.default.fileExists(atPath: target.path) {
                    continue
                }
                try? FileManager.default.moveItem(at: url, to: target)
            }
            if let remaining = try? FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil), remaining.isEmpty {
                try? FileManager.default.removeItem(at: source)
            }
        }
    }

    /// Where the encrypted recording itself is stored. Not playable as-is — see `decryptedURL`.
    public static func fileURL(for info: PatchgramCallRecordingInfo) -> URL {
        return self.directory().appendingPathComponent(info.fileName)
    }

    /// A plaintext copy for playback, sharing or sending, produced on demand. Lives in a cache
    /// directory that `purgeDecryptedCache` empties; callers do not need to clean up individually,
    /// which matters because the share sheet keeps the URL after the call returns.
    public static func decryptedURL(for info: PatchgramCallRecordingInfo) -> URL? {
        let sourceURL = self.fileURL(for: info)
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            return nil
        }
        guard PatchgramCallRecordingCrypto.isEncrypted(url: sourceURL) else {
            return sourceURL
        }
        let cacheDirectory = self.decryptedCacheDirectory()
        let targetURL = cacheDirectory.appendingPathComponent(info.fileName)
        if FileManager.default.fileExists(atPath: targetURL.path) {
            return targetURL
        }
        guard PatchgramCallRecordingCrypto.decryptFile(at: sourceURL, to: targetURL) else {
            return nil
        }
        return targetURL
    }

    public static func decryptedCacheDirectory() -> URL {
        // The cache is the one thing that may live in the temporary directory: it holds copies made
        // for playback, and losing one costs a decrypt, not a recording.
        let base = self.baseDirectory() ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let directory = base.appendingPathComponent("Library", isDirectory: true).appendingPathComponent("PatchgramCallRecordingsCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
        ])
        return directory
    }

    public static func purgeDecryptedCache() {
        let directory = self.decryptedCacheDirectory()
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in files {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - In-progress capture scratch

    /// Where the per-call capture WAVs and their pending-session sidecars live while a recording is
    /// in progress. Deliberately NOT the temporary directory: the system may empty tmp at any point
    /// — including mid-call — and a capture purged under the recorder is a recording silently lost.
    /// Leftovers here are what `PatchgramCallRecordingSalvage` finishes on the next launch.
    public static func scratchDirectory() -> URL {
        guard let base = self.baseDirectory() else {
            return URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("PatchgramCallRecordingsScratchUnavailable", isDirectory: true)
        }
        let directory = base.appendingPathComponent("Library", isDirectory: true).appendingPathComponent("PatchgramCallRecordingsScratch", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
        ])
        if (try? directory.resourceValues(forKeys: [.isExcludedFromBackupKey]))?.isExcludedFromBackup != true {
            var mutableURL = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? mutableURL.setResourceValues(values)
        }
        return directory
    }

    public static func savePendingRecording(_ pending: PatchgramPendingCallRecording) {
        let url = self.scratchDirectory().appendingPathComponent(pending.id + ".pending.json")
        guard let data = try? JSONEncoder().encode(pending) else {
            return
        }
        let payload = PatchgramCallRecordingCrypto.seal(data) ?? data
        try? payload.write(to: url, options: [.completeFileProtectionUntilFirstUserAuthentication])
    }

    public static func pendingRecordings() -> [PatchgramPendingCallRecording] {
        let directory = self.scratchDirectory()
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var result: [PatchgramPendingCallRecording] = []
        for url in files where url.lastPathComponent.hasSuffix(".pending.json") {
            guard let data = try? Data(contentsOf: url) else {
                continue
            }
            let decoded = PatchgramCallRecordingCrypto.open(data) ?? data
            guard let pending = try? JSONDecoder().decode(PatchgramPendingCallRecording.self, from: decoded) else {
                continue
            }
            result.append(pending)
        }
        return result
    }

    /// Removes one pending session: the sidecar and both capture WAVs.
    public static func removePendingRecording(id: String) {
        let directory = self.scratchDirectory()
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(id + ".pending.json"))
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(id + "-mic.wav"))
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(id + "-playout.wav"))
    }

    /// Encrypts a freshly mixed recording into the store. The plaintext source is removed.
    @discardableResult
    public static func storeRecording(from sourceURL: URL, fileName: String) -> Bool {
        let targetURL = self.directory().appendingPathComponent(fileName)
        let result = PatchgramCallRecordingCrypto.encryptFile(at: sourceURL, to: targetURL)
        try? FileManager.default.removeItem(at: sourceURL)
        return result
    }

    public static func list() -> [PatchgramCallRecordingInfo] {
        let directory = self.directory()
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var result: [PatchgramCallRecordingInfo] = []
        for url in files where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url) else {
                continue
            }
            // The sidecar carries the peer's name, username and id, so it is sealed too. Recordings
            // written before this still decode from plain JSON.
            let decoded = PatchgramCallRecordingCrypto.open(data) ?? data
            guard let info = try? JSONDecoder().decode(PatchgramCallRecordingInfo.self, from: decoded) else {
                continue
            }
            result.append(info)
        }
        return result.sorted(by: { $0.date > $1.date })
    }

    public static func save(_ info: PatchgramCallRecordingInfo) {
        let metaURL = self.directory().appendingPathComponent(info.id + ".json")
        guard let data = try? JSONEncoder().encode(info) else {
            return
        }
        let payload = PatchgramCallRecordingCrypto.seal(data) ?? data
        try? payload.write(to: metaURL, options: [.completeFileProtectionUntilFirstUserAuthentication])
    }

    public static func delete(_ info: PatchgramCallRecordingInfo) {
        let directory = self.directory()
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(info.fileName))
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(info.id + ".json"))
        try? FileManager.default.removeItem(at: self.decryptedCacheDirectory().appendingPathComponent(info.fileName))
    }

    // Moves recordings saved by an earlier build out of Documents and encrypts them on the way.
    // Runs once per process; a file that fails to encrypt is left where it is rather than lost.
    private static func migrateFromDocumentsIfNeeded(into directory: URL) {
        guard !self.didMigrate else {
            return
        }
        self.didMigrate = true
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return
        }
        let legacyDirectory = documents.appendingPathComponent("PatchgramCallRecordings", isDirectory: true)
        guard legacyDirectory.path != directory.path,
              FileManager.default.fileExists(atPath: legacyDirectory.path),
              let files = try? FileManager.default.contentsOfDirectory(at: legacyDirectory, includingPropertiesForKeys: nil) else {
            return
        }
        for url in files {
            let targetURL = directory.appendingPathComponent(url.lastPathComponent)
            if url.pathExtension == "json" {
                guard let data = try? Data(contentsOf: url) else {
                    continue
                }
                let payload = PatchgramCallRecordingCrypto.seal(data) ?? data
                if (try? payload.write(to: targetURL, options: [.completeFileProtectionUntilFirstUserAuthentication])) != nil {
                    try? FileManager.default.removeItem(at: url)
                }
            } else if PatchgramCallRecordingCrypto.encryptFile(at: url, to: targetURL) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        if let remaining = try? FileManager.default.contentsOfDirectory(at: legacyDirectory, includingPropertiesForKeys: nil), remaining.isEmpty {
            try? FileManager.default.removeItem(at: legacyDirectory)
        }
    }
}
