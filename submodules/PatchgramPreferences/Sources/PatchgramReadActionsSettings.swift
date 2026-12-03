import Foundation
import TelegramCore

/// Patchgram → Messages → Read Actions: the read actions this fork adds to the menus, modelled on the
/// Telegram Desktop fork Tele, and where each one shows up.
///
/// Under "Disable read messages" every ordinary read stays on the device, so these are the ways to send a
/// receipt on purpose. An explicit action always sends it: the user named the action. `confirmReceipt` puts
/// a question in front of that while the chat's receipts are hidden.
public struct PatchgramReadActionsSettings: Codable, Equatable {
    /// The stored settings as last seen by the app (`SharedAccountContext` keeps it current), for the menus,
    /// which are built synchronously.
    public static var current = PatchgramReadActionsSettings()

    /// "Mark as Read up to Here" in the message menu. Where it sits there (top level or the Patchgram submenu) is
    /// the Context Menu page's choice, like every other message action (`PatchgramContextMenuAction.markReadUpToHere`).
    public var messageMenu: Bool = true
    /// Show it in every chat, not only while the chat's read receipts are hidden. Tele shows it only in
    /// ghost mode: elsewhere scrolling past a message reads it anyway.
    public var messageMenuAlways: Bool = false
    /// "Read and Send Receipt" in the chat list's long-press menu while the chat's receipts are hidden.
    public var chatListReceipt: Bool = true
    /// "Read Mentions" in the chat list's long-press menu when the chat has unread mentions.
    public var chatListMentions: Bool = true
    /// "Read Reactions" in the chat list's long-press menu when the chat has unread reactions.
    public var chatListReactions: Bool = true
    /// "Read All" in the long-press menus of the All Chats tab and of the Chats tab bar item (folder tabs
    /// and the archive have it already).
    public var readAllChats: Bool = true
    /// Ask before an action sends a receipt the chat would otherwise keep hidden.
    public var confirmReceipt: Bool = false

    public init() {
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        let defaults = PatchgramReadActionsSettings()
        self.messageMenu = try container.decodeIfPresent(Bool.self, forKey: "messageMenu") ?? defaults.messageMenu
        self.messageMenuAlways = try container.decodeIfPresent(Bool.self, forKey: "messageMenuAlways") ?? defaults.messageMenuAlways
        self.chatListReceipt = try container.decodeIfPresent(Bool.self, forKey: "chatListReceipt") ?? defaults.chatListReceipt
        self.chatListMentions = try container.decodeIfPresent(Bool.self, forKey: "chatListMentions") ?? defaults.chatListMentions
        self.chatListReactions = try container.decodeIfPresent(Bool.self, forKey: "chatListReactions") ?? defaults.chatListReactions
        self.readAllChats = try container.decodeIfPresent(Bool.self, forKey: "readAllChats") ?? defaults.readAllChats
        self.confirmReceipt = try container.decodeIfPresent(Bool.self, forKey: "confirmReceipt") ?? defaults.confirmReceipt
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(self.messageMenu, forKey: "messageMenu")
        try container.encode(self.messageMenuAlways, forKey: "messageMenuAlways")
        try container.encode(self.chatListReceipt, forKey: "chatListReceipt")
        try container.encode(self.chatListMentions, forKey: "chatListMentions")
        try container.encode(self.chatListReactions, forKey: "chatListReactions")
        try container.encode(self.readAllChats, forKey: "readAllChats")
        try container.encode(self.confirmReceipt, forKey: "confirmReceipt")
    }

    /// Whether "Mark as Read up to Here" belongs in a chat whose receipts are (or are not) hidden.
    public func showsMessageMenuAction(readReceiptsHidden: Bool) -> Bool {
        return self.messageMenu && (self.messageMenuAlways || readReceiptsHidden)
    }
}
