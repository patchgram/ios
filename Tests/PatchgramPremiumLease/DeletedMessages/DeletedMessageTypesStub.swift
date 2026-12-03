import Foundation
import Postbox
public extension Namespaces { enum Message { public static let allNonRegular: Set<Int32> = [3, 4, 5, 6] } }
public final class PatchgramDeletedMessageAttribute: MessageAttribute { public let timestamp: Int32; public init(timestamp: Int32) { self.timestamp = timestamp } }
public final class PatchgramReplySnapshotAttribute { public init(mediaKind: String?, captionText: String, authorName: String) {} }
public final class PatchgramEditHistoryEntry { public let date: Int32; public let text: String; public init(date: Int32, text: String, entities: [Int]) { self.date = date; self.text = text } }
public final class PatchgramEditHistoryAttribute: MessageAttribute { public func appending(_ entry: PatchgramEditHistoryEntry) -> PatchgramEditHistoryAttribute { PatchgramEditHistoryAttribute(entries: self.entries + [entry]) }; public let entries: [PatchgramEditHistoryEntry]; public init(entries: [PatchgramEditHistoryEntry]) { self.entries = entries } }
public final class EditedMessageAttribute: MessageAttribute { public let date: Int32 = 0 }
public final class TextEntitiesMessageAttribute: MessageAttribute { public let entities: [Int] = [] }
public class TelegramUser: Peer { public let id = PeerId(1); public var botInfo: Bool? = nil; public var firstName: String?; public var lastName: String? }
public class TelegramChannel: Peer { public let id = PeerId(2); public let title = "channel" }
public class TelegramGroup: Peer { public let id = PeerId(3); public let title = "group" }
public class TelegramMediaImage: Media {}
public class TelegramMediaFile: Media { public let isInstantVideo = false; public let isVoice = false; public let isSticker = false; public let isVideoSticker = false; public let isAnimatedSticker = false; public let isAnimated = false; public let isVideo = false; public let isMusic = false }
public class TelegramMediaContact: Media {}
public class TelegramMediaMap: Media {}
public class TelegramMediaPoll: Media {}
