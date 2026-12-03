import Foundation

/// Which chats the recent-chats strip lists, and in what order.
public enum PatchgramRecentChatsMode: String, CaseIterable {
    /// Chats the user opened on this device, most recently opened first.
    case visited
    /// Chats with the newest messages, newest first (the original behaviour).
    case messages
}

public struct PatchgramRecentChatsSettings: Codable, Equatable {
    public var enabled: Bool = false
    public var mode: PatchgramRecentChatsMode = .visited
    public var atBottom: Bool = false
    public var includeArchive: Bool = true
    // Personal chats, groups, channels, bots, forum topics.
    public var types: Int32 = 31 {
        didSet {
            let validTypes = self.types & 31
            self.types = validTypes != 0 ? validTypes : (oldValue & 31 != 0 ? oldValue & 31 : 31)
        }
    }
    // Unread messages, mentions, reactions, online presence, video chats.
    public var badges: Int32 = 31

    public init() {
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, mode, atBottom, includeArchive, types, badges
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        // A stored value this build does not know falls back to the default rather than failing
        // the whole settings decode.
        self.mode = (try? container.decodeIfPresent(String.self, forKey: .mode)).flatMap(PatchgramRecentChatsMode.init(rawValue:)) ?? .visited
        self.atBottom = try container.decodeIfPresent(Bool.self, forKey: .atBottom) ?? false
        self.includeArchive = try container.decodeIfPresent(Bool.self, forKey: .includeArchive) ?? true
        self.types = (try container.decodeIfPresent(Int32.self, forKey: .types) ?? 31) & 31
        if self.types == 0 {
            self.types = 31
        }
        self.badges = (try container.decodeIfPresent(Int32.self, forKey: .badges) ?? 31) & 31
    }

    // Spelled out because the mode must go in as a plain string: Postbox's adapted encoder has no
    // single-value container, so a synthesized enum encoding traps when the settings are saved.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.enabled, forKey: .enabled)
        try container.encode(self.mode.rawValue, forKey: .mode)
        try container.encode(self.atBottom, forKey: .atBottom)
        try container.encode(self.includeArchive, forKey: .includeArchive)
        try container.encode(self.types, forKey: .types)
        try container.encode(self.badges, forKey: .badges)
    }

    public func includesType(_ index: Int) -> Bool {
        return self.types & (1 << index) != 0
    }

    public func includesBadge(_ index: Int) -> Bool {
        return self.badges & (1 << index) != 0
    }
}
