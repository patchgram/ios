import Foundation

// Unrelated media and peer dependencies. Quote/content logic comes from production sources.
public enum EnginePeer { public struct Id: Equatable { let value: Int64; public init(_ value: Int64) { self.value = value }; public func toInt64() -> Int64 { value } } }
public protocol Media { func isEqual(to other: Media) -> Bool }
public class TelegramMediaFile: Media { public init(decoder: PostboxDecoder) {}; public func isEqual(to other: Media) -> Bool { false } }
public final class TelegramMediaImage: TelegramMediaFile {}
public final class TelegramMediaMap: TelegramMediaFile {}
public struct MemoryBuffer { public init(data: Data) {} }
public struct PostboxDecoder { public init(buffer: MemoryBuffer) {} }
public struct PostboxEncoder { public init() {}; public func encodeObjectToRawData(_ media: Media) -> Data { fatalError("Media is outside this test") } }
public enum AdaptedPostboxDecoder { public struct RawObjectData: Codable { public var data: Data } }
public enum ChatTextInputAttributes {
    public static let bold = NSAttributedString.Key("bold"), italic = NSAttributedString.Key("italic"), monospace = NSAttributedString.Key("monospace"), strikethrough = NSAttributedString.Key("strikethrough"), underline = NSAttributedString.Key("underline"), spoiler = NSAttributedString.Key("spoiler"), textMention = NSAttributedString.Key("mention"), textUrl = NSAttributedString.Key("url"), date = NSAttributedString.Key("date"), customEmoji = NSAttributedString.Key("emoji"), block = NSAttributedString.Key("block"), collapsedBlock = NSAttributedString.Key("collapsed")
}
public final class ChatTextInputTextMentionAttribute: NSObject { let peerId: EnginePeer.Id; init(peerId: EnginePeer.Id) { self.peerId = peerId } }
public final class ChatTextInputTextUrlAttribute: NSObject { let url: String; init(url: String) { self.url = url } }
public final class ChatTextInputTextDateAttribute: NSObject { let date: Int32; init(date: Int32) { self.date = date } }
public final class ChatTextInputTextCustomEmojiAttribute: NSObject {
    let fileId: Int64; let file: TelegramMediaFile?; let enableAnimation: Bool
    init(interactivelySelectedFromPackId: Int64?, fileId: Int64, file: TelegramMediaFile?, enableAnimation: Bool) { self.fileId = fileId; self.file = file; self.enableAnimation = enableAnimation }
}

public enum MessageTextEntityType {
    case Url, Bold, Italic, Code, Strikethrough, Underline, Spoiler
    case TextMention(peerId: EnginePeer.Id), TextUrl(url: String), FormattedDate(format: String?, date: Int32)
    case CustomEmoji(stickerPack: Int64?, fileId: Int64), BlockQuote(isCollapsed: Bool), Pre(language: String?)
}
public struct MessageTextEntity { public var range: Range<Int>; public var type: MessageTextEntityType }
public struct EnabledEntityTypes { static let allUrl = EnabledEntityTypes() }
public func generateTextEntities(_ text: String, enabledTypes: EnabledEntityTypes) -> [MessageTextEntity] { fatalError("Link detection is not used") }

// Button media is unrelated to Calcmula; production quote/text conversion is still compiled.
public struct ChatInputButton: Equatable, Codable { public var label: [ChatInputRun] }
public struct ChatInputButtonRow: Equatable, Codable { public var buttons: [ChatInputButton] }
