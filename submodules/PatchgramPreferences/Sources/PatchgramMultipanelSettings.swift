import Foundation
import TelegramCore

/// The kinds of chat the multipanel is configured for, each with its own switch and buttons.
public enum PatchgramMultipanelChatType: String, CaseIterable, Codable {
    case users
    case groups
    case channels
    case bots
    case topics

    /// The buttons this kind of chat offers, in the order the panel shows them.
    public var availableButtons: [PatchgramMultipanelButton] {
        switch self {
        case .users:
            return [.pinned, .scrollToTop, .notifications, .media, .clearCache, .search, .call]
        case .groups, .channels, .topics:
            return [.pinned, .scrollToTop, .notifications, .media, .clearCache, .search, .recentActions]
        case .bots:
            return [.pinned, .scrollToTop, .notifications, .media, .clearCache, .search]
        }
    }
}

public enum PatchgramMultipanelButton: String, CaseIterable, Codable {
    case pinned
    case scrollToTop
    case notifications
    case media
    case clearCache
    case search
    case call
    case recentActions
}

/// Appearance → Chats & Channels → Multipanel: a row of quick actions under a chat's header.
/// Device-local and not a settings-profile field (the backend validates every profile key).
public struct PatchgramMultipanelSettings: Codable, Equatable {
    public struct ChatTypeSettings: Codable, Equatable {
        public var isEnabled: Bool
        /// The chosen buttons. Unknown raw values (from a newer build) are dropped on decode.
        public var buttons: [PatchgramMultipanelButton]

        public init(isEnabled: Bool, buttons: [PatchgramMultipanelButton]) {
            self.isEnabled = isEnabled
            self.buttons = buttons
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: StringCodingKey.self)
            self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: "isEnabled") ?? false
            let rawButtons = try container.decodeIfPresent([String].self, forKey: "buttons") ?? []
            self.buttons = rawButtons.compactMap(PatchgramMultipanelButton.init(rawValue:))
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: StringCodingKey.self)
            try container.encode(self.isEnabled, forKey: "isEnabled")
            try container.encode(self.buttons.map(\.rawValue), forKey: "buttons")
        }
    }

    private struct ChatTypeEntry: Codable {
        var type: String
        var settings: ChatTypeSettings

        init(type: String, settings: ChatTypeSettings) {
            self.type = type
            self.settings = settings
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: StringCodingKey.self)
            self.type = try container.decode(String.self, forKey: "type")
            self.settings = try container.decode(ChatTypeSettings.self, forKey: "settings")
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: StringCodingKey.self)
            try container.encode(self.type, forKey: "type")
            try container.encode(self.settings, forKey: "settings")
        }
    }

    /// The stored settings as last seen by the app (`SharedAccountContext` keeps it current).
    public static var current = PatchgramMultipanelSettings()

    // Off until the user turns it on; the per-type defaults below apply once it is.
    public var isEnabled: Bool = false
    public var hideOnScroll: Bool = true
    public var chatTypes: [String: ChatTypeSettings] = [:]

    public init() {
    }

    /// On by default only in channels, where the reference client shows it.
    public static func defaultSettings(for type: PatchgramMultipanelChatType) -> ChatTypeSettings {
        switch type {
        case .users:
            return ChatTypeSettings(isEnabled: false, buttons: [.pinned, .scrollToTop, .notifications, .search])
        case .groups:
            return ChatTypeSettings(isEnabled: false, buttons: [.pinned, .scrollToTop, .search, .recentActions])
        case .channels:
            return ChatTypeSettings(isEnabled: true, buttons: [.pinned, .scrollToTop, .search, .recentActions])
        case .bots:
            return ChatTypeSettings(isEnabled: false, buttons: [.pinned, .scrollToTop, .search])
        case .topics:
            return ChatTypeSettings(isEnabled: false, buttons: [.pinned, .scrollToTop, .search, .recentActions])
        }
    }

    public func settings(for type: PatchgramMultipanelChatType) -> ChatTypeSettings {
        return self.chatTypes[type.rawValue] ?? PatchgramMultipanelSettings.defaultSettings(for: type)
    }

    public mutating func update(_ type: PatchgramMultipanelChatType, _ f: (inout ChatTypeSettings) -> Void) {
        var value = self.settings(for: type)
        f(&value)
        self.chatTypes[type.rawValue] = value
    }

    /// The chosen buttons of a kind of chat in display order, or nothing while the panel is off for it.
    public func buttons(for type: PatchgramMultipanelChatType) -> [PatchgramMultipanelButton] {
        guard self.isEnabled else {
            return []
        }
        let value = self.settings(for: type)
        guard value.isEnabled else {
            return []
        }
        return type.availableButtons.filter { value.buttons.contains($0) }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        let defaults = PatchgramMultipanelSettings()
        // "isOn", not the first builds' "isEnabled": those stored the panel switched on by default,
        // and it is off by default now.
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: "isOn") ?? defaults.isEnabled
        self.hideOnScroll = try container.decodeIfPresent(Bool.self, forKey: "hideOnScroll") ?? defaults.hideOnScroll
        // Stored as a list: Postbox's AdaptedPostboxDecoder cannot decode a dictionary (its keyed
        // container has no `allKeys` and traps, which `try?` does not catch). The first builds wrote
        // a dictionary under "chatTypes"; that key is never read again, so those settings reset.
        let entries = try container.decodeIfPresent([ChatTypeEntry].self, forKey: "chatTypeList") ?? []
        var chatTypes: [String: ChatTypeSettings] = [:]
        for entry in entries {
            chatTypes[entry.type] = entry.settings
        }
        self.chatTypes = chatTypes
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(self.isEnabled, forKey: "isOn")
        try container.encode(self.hideOnScroll, forKey: "hideOnScroll")
        let entries = self.chatTypes.keys.sorted().map { ChatTypeEntry(type: $0, settings: self.chatTypes[$0]!) }
        try container.encode(entries, forKey: "chatTypeList")
    }
}
