import Foundation

// One Patchgram notification sound the user can pick instead of Telegram's own tones: either an
// entry of the backend-curated pack, a file imported from Files, or an audio message saved from a
// chat. The file itself is staged into the app group's `Library/Sounds` under `fileName` (with a
// `pg_` prefix so it can never collide with the stock cloud tones, whose names are numeric file
// ids) — and `fileName` is carried inside this value on purpose: the Notification Service
// Extension resolves the sound for a push from the settings alone, without reading any registry
// or file metadata, because the extension is memory-constrained.
public struct PatchgramNotificationSound: Codable, Equatable {
    public enum Source: String, Codable {
        case pack
        case local
        case message
    }

    public let id: String
    public let fileName: String
    public let title: String
    public let source: Source

    public init(id: String, fileName: String, title: String, source: Source) {
        self.id = id
        self.fileName = fileName
        self.title = title
        self.source = source
    }

    /// The key of `PatchgramSettings.peerNotificationSounds`. Defined here, next to the map it
    /// keys, because the writer (the app) and the reader (the Notification Service Extension)
    /// live in different processes and must never drift: PatchgramSettings is shared across
    /// accounts, so a peer id alone could collide — the account record id disambiguates.
    public static func peerKey(accountId: Int64, peerId: Int64) -> String {
        return "\(accountId):\(peerId)"
    }
}
