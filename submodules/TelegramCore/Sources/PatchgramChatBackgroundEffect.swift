import Foundation

/// What falls over the chat wallpaper, below the messages (Patchgram → Appearance → Chats & Channels → Background Effects).
/// The raw values are stored and shared in settings profiles: never renumber them.
public enum PatchgramChatBackgroundEffect: Int32, Codable, CaseIterable {
    case snow = 0
    case rain = 1
    case sakura = 2
    case leaves = 3
}
