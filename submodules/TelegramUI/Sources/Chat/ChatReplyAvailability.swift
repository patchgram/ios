import TelegramCore

func canWriteToForumReplyTopic(isClosed: Bool, isOwnedByMe: Bool, isCreator: Bool, canManageTopics: Bool) -> Bool {
    return !isClosed || isOwnedByMe || isCreator || canManageTopics
}

/// Offer the author first, including anonymous messages sent on behalf of a chat.
func suggestedReplyPeers(author: EnginePeer?, accountPeerId: EnginePeer.Id) -> [EnginePeer] {
    guard let author, author.id != accountPeerId else { return [] }
    switch author {
    case .user, .channel, .legacyGroup:
        return [author]
    default:
        return []
    }
}
