import Foundation
import TDShim

/// Local discriminator for outgoing-message lifecycle. Incoming messages are always `.sent`.
enum SendingState: Equatable, Hashable {
    case sent
    case pending
    case failed
}

extension SendingState {
    init(tdLibState: MessageSendingState?) {
        switch tdLibState {
        case nil, .unsupported:
            self = .sent
        case .messageSendingStatePending:
            self = .pending
        case .messageSendingStateFailed:
            self = .failed
        }
    }
}

/// Cache shape for a chat in `ChatListStore`. Holds only what the chat-list view renders
/// plus the fields the store mutates as TDLib updates arrive.
struct CachedChat: Equatable {
    let id: Int64
    var title: String
    var lastMessage: CachedMessage?
    var unreadCount: Int
    var lastReadInboxMessageId: Int64
    var lastReadOutboxMessageId: Int64
    /// Seconds until unmute. `0` = unmuted; large value = muted.
    var muteFor: Int
    var positions: [ChatPosition]
    /// Plain-text body of the local draft, if any. Non-text drafts collapse to `""`.
    var draftText: String?
    let type: ChatType
    var permissions: ChatPermissions
    /// `ChatPhotoInfo.small` file id (160px). nil when the chat has no photo.
    var avatarSmallFileId: Int? = nil
    /// `ChatPhotoInfo.minithumbnail` JPEG bytes — instant placeholder, no download.
    var avatarMini: Data? = nil
}

/// Reduced shape of `Message` carrying the fields the chat-list preview reads
/// plus the fields the message-history view needs (id for cache key + sort, date for
/// timestamps + day separators, editDate captured for a future "edited" indicator).
struct CachedMessage: Equatable {
    let id: Int64
    let date: Int
    let editDate: Int
    let isOutgoing: Bool
    let senderId: MessageSender
    let content: MessageContent
    let sendingState: SendingState
    let replyTo: MessageReplyTo?
    /// `Message.selfDestructType != nil`: view-once, or self-destructing under a timer once opened.
    /// Read through `isPhoneOnly`. No default, so that every construction says whether it is.
    let hasSelfDestructType: Bool

    /// Self-destructing media, which the watch shows only as a placeholder (`isPhoneOnlyContent`).
    var isPhoneOnly: Bool {
        isPhoneOnlyContent(content, hasSelfDestructType: hasSelfDestructType)
    }

    /// The message's reaction chips, in server order. `var` with a default so the many
    /// hand-built fixtures stay valid, and so `updateMessageInteractionInfo` can swap the
    /// list on a cached message in place.
    var reactions: [CachedReaction] = []
}

/// One reaction chip: what to draw and whether the current user is part of the count.
/// Reduced from TDLib's `MessageReaction`: sender lists and paid-reactor details have no
/// surface on the watch.
struct CachedReaction: Equatable, Hashable {
    /// The reaction emoji, for `reactionTypeEmoji`; nil for custom-emoji and paid reactions.
    let emoji: String?
    /// Custom-emoji id, for `reactionTypeCustomEmoji`; rendered through PatchgramEmojiBadgeCache.
    let customEmojiId: Int64?
    let count: Int
    let isChosen: Bool

    init?(_ reaction: MessageReaction) {
        switch reaction.type {
        case .reactionTypeEmoji(let value):
            self.emoji = value.emoji
            self.customEmojiId = nil
        case .reactionTypeCustomEmoji(let value):
            self.emoji = nil
            self.customEmojiId = value.customEmojiId.rawValue
        default:
            // Paid (star) reactions have no toggle semantics a watch tap could honour.
            return nil
        }
        self.count = reaction.totalCount
        self.isChosen = reaction.isChosen
    }

    /// A quick-row reaction the user is about to add: not on the message yet, so count 0 and
    /// not chosen — exactly the state `toggleReaction` reads as "add".
    init(quickEmoji: String) {
        self.emoji = quickEmoji
        self.customEmojiId = nil
        self.count = 0
        self.isChosen = false
    }

    var reactionType: ReactionType {
        if let emoji {
            return .reactionTypeEmoji(ReactionTypeEmoji(emoji: emoji))
        }
        return .reactionTypeCustomEmoji(ReactionTypeCustomEmoji(customEmojiId: TdInt64(customEmojiId ?? 0)))
    }

    static func list(from interactionInfo: MessageInteractionInfo?) -> [CachedReaction] {
        guard let reactions = interactionInfo?.reactions else { return [] }
        return reactions.reactions.compactMap(CachedReaction.init)
    }
}

extension CachedChat {
    /// Snapshots a TDLib `Chat` into a `CachedChat`.
    init(_ chat: Chat) {
        self.id = chat.id
        self.title = chat.title
        self.lastMessage = chat.lastMessage.map(CachedMessage.init)
        self.unreadCount = chat.unreadCount
        self.lastReadInboxMessageId = chat.lastReadInboxMessageId
        self.lastReadOutboxMessageId = chat.lastReadOutboxMessageId
        self.muteFor = chat.notificationSettings.muteFor
        self.positions = chat.positions
        self.draftText = CachedChat.extractDraftText(chat.draftMessage)
        self.type = chat.type
        self.permissions = chat.permissions
        self.avatarSmallFileId = chat.photo?.small.id
        self.avatarMini = chat.photo?.minithumbnail?.data
    }

    static func extractDraftText(_ draft: DraftMessage?) -> String? {
        guard let draft else { return nil }
        if case .inputMessageText(let inputText) = draft.inputMessageText {
            return inputText.text.text
        }
        return ""
    }
}

extension CachedMessage {
    init(_ message: Message) {
        self.id = message.id
        self.date = message.date
        self.editDate = message.editDate
        self.isOutgoing = message.isOutgoing
        self.senderId = message.senderId
        self.content = message.content
        self.sendingState = SendingState(tdLibState: message.sendingState)
        self.replyTo = message.replyTo
        self.hasSelfDestructType = message.selfDestructType != nil
        self.reactions = CachedReaction.list(from: message.interactionInfo)
    }
}
