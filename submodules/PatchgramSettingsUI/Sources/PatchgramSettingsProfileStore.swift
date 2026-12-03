import Foundation
import TelegramUIPreferences
import PatchgramPreferences

// Patchgram: on-disk store for named settings profiles.
//
// The profiles live in a single JSON file rather than in the shared settings record on purpose.
// `PatchgramSettings` is read on nearly every layout pass across the app; growing it by twenty
// snapshots of itself would make every one of those reads carry the whole history. Nothing here is
// needed before the profiles screen opens, so it stays out of that path entirely.
//
// The file holds registered switch values and an optional local Appearance snapshot. Local theme
// and wallpaper references stay in the app container and are stripped before sharing. No tokens
// or chat history are captured.

public struct PatchgramSettingsProfileEntry: Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    /// Optional single-emoji marker shown in the list. Purely decorative.
    public var emoji: String?
    public var payload: PatchgramProfilePayload
    public var createdAt: Double
    public var updatedAt: Double
    /// The code this profile was last published under, if it ever was. Kept so the screen can offer
    /// the same link again instead of creating a second copy on the server for every share.
    public var shareCode: String?
    public var shareExpiresAt: Double?

    public init(
        id: String = UUID().uuidString,
        name: String,
        emoji: String? = nil,
        payload: PatchgramProfilePayload,
        createdAt: Double = Date().timeIntervalSince1970,
        updatedAt: Double = Date().timeIntervalSince1970,
        shareCode: String? = nil,
        shareExpiresAt: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.emoji = emoji
        self.payload = payload
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.shareCode = shareCode
        self.shareExpiresAt = shareExpiresAt
    }

    public var isShareLinkValid: Bool {
        guard self.shareCode != nil else {
            return false
        }
        guard let expiresAt = self.shareExpiresAt else {
            return true
        }
        return expiresAt > Date().timeIntervalSince1970
    }

    /// Whether the given settings already carry everything this profile describes. Computed rather
    /// than stored: a profile stops being "the active one" the moment a single switch is flipped
    /// somewhere else in the menu, and only a comparison can notice that.
    public func matches(_ settings: PatchgramSettings, accountId: Int64? = nil) -> Bool {
        return self.payload.changes(against: settings, accountId: accountId).isEmpty
    }
}

private struct PatchgramSettingsProfileFile: Codable {
    var version: Int32
    var profiles: [PatchgramSettingsProfileEntry]
}

public final class PatchgramSettingsProfileStore {
    public static let shared = PatchgramSettingsProfileStore()

    private let queue = DispatchQueue(label: "org.patchgram.settingsProfileStore")
    private var cached: [PatchgramSettingsProfileEntry]?

    private init() {
    }

    private var fileURL: URL {
        let support = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        let directory = support.appendingPathComponent("PatchgramSettingsProfiles", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("profiles.json")
    }

    public func profiles() -> [PatchgramSettingsProfileEntry] {
        return self.queue.sync {
            if let cached = self.cached {
                return cached
            }
            let loaded = self.loadLocked()
            self.cached = loaded
            return loaded
        }
    }

    public func profile(id: String) -> PatchgramSettingsProfileEntry? {
        return self.profiles().first(where: { $0.id == id })
    }

    /// Inserts or replaces a profile and returns the resulting list. Returns nil when the list is
    /// already at `maximumProfileCount` and this would be a new entry — the caller turns that into
    /// a message rather than silently dropping the save.
    @discardableResult
    public func upsert(_ profile: PatchgramSettingsProfileEntry) -> [PatchgramSettingsProfileEntry]? {
        return self.queue.sync {
            var profiles = self.cached ?? self.loadLocked()
            if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
                var updated = profile
                updated.updatedAt = Date().timeIntervalSince1970
                profiles[index] = updated
            } else {
                if profiles.count >= PatchgramSettingsProfile.maximumProfileCount {
                    return nil
                }
                profiles.append(profile)
            }
            self.storeLocked(profiles)
            return profiles
        }
    }

    @discardableResult
    public func remove(id: String) -> [PatchgramSettingsProfileEntry] {
        return self.queue.sync {
            var profiles = self.cached ?? self.loadLocked()
            profiles.removeAll(where: { $0.id == id })
            self.storeLocked(profiles)
            return profiles
        }
    }

    @discardableResult
    public func update(id: String, _ f: (inout PatchgramSettingsProfileEntry) -> Void) -> [PatchgramSettingsProfileEntry] {
        return self.queue.sync {
            var profiles = self.cached ?? self.loadLocked()
            if let index = profiles.firstIndex(where: { $0.id == id }) {
                var entry = profiles[index]
                f(&entry)
                entry.updatedAt = Date().timeIntervalSince1970
                profiles[index] = entry
                self.storeLocked(profiles)
            }
            return profiles
        }
    }

    /// A name that does not collide with an existing profile, so "Profile", "Profile 2", "Profile 3"
    /// come out of repeated saves instead of three identically named rows.
    public func uniqueName(basedOn name: String) -> String {
        let existing = Set(self.profiles().map({ $0.name }))
        let trimmed = String(name.prefix(PatchgramSettingsProfile.maximumNameLength))
        if !existing.contains(trimmed) {
            return trimmed
        }
        var index = 2
        while index < 100 {
            let candidate = "\(trimmed) \(index)"
            if !existing.contains(candidate) {
                return candidate
            }
            index += 1
        }
        return trimmed
    }

    private func loadLocked() -> [PatchgramSettingsProfileEntry] {
        guard let data = try? Data(contentsOf: self.fileURL),
              let file = try? JSONDecoder().decode(PatchgramSettingsProfileFile.self, from: data) else {
            return []
        }
        return file.profiles
    }

    private func storeLocked(_ profiles: [PatchgramSettingsProfileEntry]) {
        self.cached = profiles
        let file = PatchgramSettingsProfileFile(version: PatchgramSettingsProfile.payloadVersion, profiles: profiles)
        guard let data = try? JSONEncoder().encode(file) else {
            return
        }
        try? data.write(to: self.fileURL, options: .atomic)
    }
}
