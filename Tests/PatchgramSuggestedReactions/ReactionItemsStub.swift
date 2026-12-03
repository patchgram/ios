// Narrow render-resource stand-ins for exercising the production ordering function on the host.
struct TelegramMediaFile {
    struct Accessor {
        struct Id { let id: Int64 }
        let fileId: Id
        init(_ file: TelegramMediaFile) { self.fileId = Id(id: file.id) }
    }
    let id: Int64
}
struct ReactionItem {
    struct Reaction { let rawValue: MessageReaction.Reaction }
    let reaction: Reaction
    let appearAnimation: TelegramMediaFile.Accessor
    let stillAnimation: TelegramMediaFile.Accessor
    let listAnimation: TelegramMediaFile.Accessor
    let largeListAnimation: TelegramMediaFile.Accessor?
    let applicationAnimation: TelegramMediaFile.Accessor?
    let largeApplicationAnimation: TelegramMediaFile.Accessor?
    let isCustom: Bool
}
enum AllowedReactions { case set([MessageReaction.Reaction]); case all }
struct AvailableReactions {
    struct Item {
        let value: MessageReaction.Reaction
        let isEnabled: Bool
        let appearAnimation: TelegramMediaFile.Accessor
        let selectAnimation: TelegramMediaFile.Accessor
        let centerAnimation: TelegramMediaFile.Accessor?
        let aroundAnimation: TelegramMediaFile.Accessor?
        let activateAnimation: TelegramMediaFile.Accessor?
        let effectAnimation: TelegramMediaFile.Accessor?
    }
    let reactions: [Item]
}
struct RecentReactionItem {
    enum Content { case builtin(String); case custom(TelegramMediaFile.Accessor); case stars }
    let content: Content
}
