//
//  PatchgramRequests.swift
//
//  Hand-written additions to the generated TDLib surface. The generator was run once upstream
//  with a deliberately small allowlist; regenerating for every new request would churn the whole
//  Generated/ tree, so requests Patchgram needs land here instead, following the exact wire
//  pattern of Generated/API/TDLibApi.swift (DTO wrapper deriving "@type" from the struct name,
//  the shared snake_case encoder/decoder, TDError-first response decoding).
//

import Foundation

// MARK: - Query payloads

/// Returns the list of custom emoji stickers by their identifiers.
public struct GetCustomEmojiStickers: Codable, Equatable, Hashable {
    public let customEmojiIds: [TdInt64]?
    public init(customEmojiIds: [TdInt64]?) {
        self.customEmojiIds = customEmojiIds
    }
}

/// Deletes messages in a chat.
public struct DeleteMessages: Codable, Equatable, Hashable {
    public let chatId: Int64?
    public let messageIds: [Int64]?
    /// True — delete for all chat members; false — delete only for the current user.
    public let revoke: Bool?
    public init(chatId: Int64?, messageIds: [Int64]?, revoke: Bool?) {
        self.chatId = chatId
        self.messageIds = messageIds
        self.revoke = revoke
    }
}

/// Edits the text of a text or game message.
public struct EditMessageText: Codable, Equatable, Hashable {
    public let chatId: Int64?
    public let messageId: Int64?
    public let inputMessageContent: InputMessageContent?
    public init(chatId: Int64?, messageId: Int64?, inputMessageContent: InputMessageContent?) {
        self.chatId = chatId
        self.messageId = messageId
        self.inputMessageContent = inputMessageContent
    }
}

/// Adds a reaction to a message.
public struct AddMessageReaction: Codable, Equatable, Hashable {
    public let chatId: Int64?
    public let messageId: Int64?
    public let reactionType: ReactionType?
    public let isBig: Bool?
    public let updateRecentReactions: Bool?
    public init(chatId: Int64?, messageId: Int64?, reactionType: ReactionType?, isBig: Bool?, updateRecentReactions: Bool?) {
        self.chatId = chatId
        self.messageId = messageId
        self.reactionType = reactionType
        self.isBig = isBig
        self.updateRecentReactions = updateRecentReactions
    }
}

/// Removes a reaction from a message.
public struct RemoveMessageReaction: Codable, Equatable, Hashable {
    public let chatId: Int64?
    public let messageId: Int64?
    public let reactionType: ReactionType?
    public init(chatId: Int64?, messageId: Int64?, reactionType: ReactionType?) {
        self.chatId = chatId
        self.messageId = messageId
        self.reactionType = reactionType
    }
}

/// An APNs device token. Encodes its own "@type" because it is a polymorphic TDLib input
/// (`DeviceToken`) of which the watch only ever sends this one concrete kind — a full generated
/// enum for a single case would be noise.
public struct DeviceTokenApplePush: Codable, Equatable, Hashable {
    public let deviceToken: String?
    public let isAppSandbox: Bool?
    public init(deviceToken: String?, isAppSandbox: Bool?) {
        self.deviceToken = deviceToken
        self.isAppSandbox = isAppSandbox
    }
    private enum CodingKeys: String, CodingKey {
        case type = "@type"
        case deviceToken
        case isAppSandbox
    }
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.deviceToken = try container.decodeIfPresent(String.self, forKey: .deviceToken)
        self.isAppSandbox = try container.decodeIfPresent(Bool.self, forKey: .isAppSandbox)
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode("deviceTokenApplePush", forKey: .type)
        try container.encodeIfPresent(self.deviceToken, forKey: .deviceToken)
        try container.encodeIfPresent(self.isAppSandbox, forKey: .isAppSandbox)
    }
}

/// Registers the currently used device for receiving push notifications.
public struct RegisterDevice: Codable, Equatable, Hashable {
    public let deviceToken: DeviceTokenApplePush?
    public let otherUserIds: [Int64]?
    public init(deviceToken: DeviceTokenApplePush?, otherUserIds: [Int64]?) {
        self.deviceToken = deviceToken
        self.otherUserIds = otherUserIds
    }
}

/// Response of `registerDevice`.
public struct PushReceiverId: Codable, Equatable, Hashable {
    public let id: TdInt64
    public init(id: TdInt64) {
        self.id = id
    }
}

/// Returns information about a user by their identifier.
public struct GetUser: Codable, Equatable, Hashable {
    public let userId: Int64?
    public init(userId: Int64?) {
        self.userId = userId
    }
}

/// Returns full information about a user. The response is decoded into the minimal subset the
/// watch renders (`PatchgramUserFullInfo`) — the full generated model would drag in a dozen
/// nested types nothing here reads.
public struct GetUserFullInfo: Codable, Equatable, Hashable {
    public let userId: Int64?
    public init(userId: Int64?) {
        self.userId = userId
    }
}

public struct PatchgramUserFullInfo: Codable, Equatable, Hashable {
    public let bio: FormattedText?
    public let birthdate: Birthdate?
    public let businessInfo: PatchgramBusinessInfo?
    public init(bio: FormattedText?, birthdate: Birthdate?, businessInfo: PatchgramBusinessInfo?) {
        self.bio = bio
        self.birthdate = birthdate
        self.businessInfo = businessInfo
    }
}

public struct PatchgramBusinessInfo: Codable, Equatable, Hashable {
    public let location: PatchgramBusinessLocation?
    public init(location: PatchgramBusinessLocation?) {
        self.location = location
    }
}

public struct PatchgramBusinessLocation: Codable, Equatable, Hashable {
    public let address: String?
    public init(address: String?) {
        self.address = address
    }
}

/// Returns information about a supergroup or channel by its identifier.
public struct GetSupergroup: Codable, Equatable, Hashable {
    public let supergroupId: Int64?
    public init(supergroupId: Int64?) {
        self.supergroupId = supergroupId
    }
}

public struct PatchgramSupergroup: Codable, Equatable, Hashable {
    public let usernames: Usernames?
    public let memberCount: Int?
    /// When the current user joined — or, before any join, when the supergroup was created.
    public let date: Int?
    public init(usernames: Usernames?, memberCount: Int?, date: Int?) {
        self.usernames = usernames
        self.memberCount = memberCount
        self.date = date
    }
}

/// Returns full information about a supergroup or channel; reduced to its description.
public struct GetSupergroupFullInfo: Codable, Equatable, Hashable {
    public let supergroupId: Int64?
    public init(supergroupId: Int64?) {
        self.supergroupId = supergroupId
    }
}

public struct PatchgramSupergroupFullInfo: Codable, Equatable, Hashable {
    public let description: String?
    public let memberCount: Int?
    public init(description: String?, memberCount: Int?) {
        self.description = description
        self.memberCount = memberCount
    }
}

// MARK: - API

extension TDLibApi {
    /// The private generic runner of the generated file, replicated verbatim: DTO wrapper,
    /// error-first decode, continuation bridge.
    private func runPatchgram<Q, R>(query: Q) async throws -> R where Q: Codable, R: Codable {
        let dto = DTO(query, encoder: self.encoder)
        return try await withCheckedThrowingContinuation { continuation in
            do {
                try self.send(query: dto) { result in
                    if let error = try? self.decoder.decode(DTO<TDError>.self, from: result) {
                        continuation.resume(throwing: error.payload)
                    } else {
                        do {
                            continuation.resume(returning: try self.decoder.decode(DTO<R>.self, from: result).payload)
                        } catch {
                            continuation.resume(throwing: error)
                        }
                    }
                }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    public final func getCustomEmojiStickers(customEmojiIds: [TdInt64]?) async throws -> Stickers {
        return try await self.runPatchgram(query: GetCustomEmojiStickers(customEmojiIds: customEmojiIds))
    }

    public final func deleteMessages(chatId: Int64?, messageIds: [Int64]?, revoke: Bool?) async throws -> Ok {
        return try await self.runPatchgram(query: DeleteMessages(chatId: chatId, messageIds: messageIds, revoke: revoke))
    }

    public final func editMessageText(chatId: Int64?, messageId: Int64?, inputMessageContent: InputMessageContent?) async throws -> Message {
        return try await self.runPatchgram(query: EditMessageText(chatId: chatId, messageId: messageId, inputMessageContent: inputMessageContent))
    }

    public final func addMessageReaction(chatId: Int64?, messageId: Int64?, reactionType: ReactionType?, isBig: Bool?, updateRecentReactions: Bool?) async throws -> Ok {
        return try await self.runPatchgram(query: AddMessageReaction(chatId: chatId, messageId: messageId, reactionType: reactionType, isBig: isBig, updateRecentReactions: updateRecentReactions))
    }

    public final func removeMessageReaction(chatId: Int64?, messageId: Int64?, reactionType: ReactionType?) async throws -> Ok {
        return try await self.runPatchgram(query: RemoveMessageReaction(chatId: chatId, messageId: messageId, reactionType: reactionType))
    }

    public final func registerDevice(deviceToken: DeviceTokenApplePush?, otherUserIds: [Int64]?) async throws -> PushReceiverId {
        return try await self.runPatchgram(query: RegisterDevice(deviceToken: deviceToken, otherUserIds: otherUserIds))
    }

    public final func getUser(userId: Int64?) async throws -> User {
        return try await self.runPatchgram(query: GetUser(userId: userId))
    }

    public final func getUserFullInfo(userId: Int64?) async throws -> PatchgramUserFullInfo {
        return try await self.runPatchgram(query: GetUserFullInfo(userId: userId))
    }

    public final func getSupergroup(supergroupId: Int64?) async throws -> PatchgramSupergroup {
        return try await self.runPatchgram(query: GetSupergroup(supergroupId: supergroupId))
    }

    public final func getSupergroupFullInfo(supergroupId: Int64?) async throws -> PatchgramSupergroupFullInfo {
        return try await self.runPatchgram(query: GetSupergroupFullInfo(supergroupId: supergroupId))
    }
}
