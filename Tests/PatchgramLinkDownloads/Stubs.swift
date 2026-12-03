import Foundation

public protocol MessageAttribute {}
public protocol Media {}
public typealias MediaId = Int64
public typealias MessageId = Int64
public typealias StoryId = Int64
public typealias ItemCollectionId = Int64
public typealias EnqueueMessageGrouping = Int
public typealias EngineMessageReplySubject = Int64
public struct PostboxDecoder {
    let values: [String: Int32]
    public func decodeInt32ForKey(_ key: String, orElse: Int32) -> Int32 { values[key] ?? orElse }
}
public final class PostboxEncoder {
    var values: [String: Int32] = [:]
    public func encodeInt32(_ value: Int32, forKey: String) { values[forKey] = value }
}
public enum AnyMediaReference {
    case standalone(media: Media)
    public var media: Media { switch self { case let .standalone(media): return media } }
}
public final class TelegramMediaImage: Media {}
public final class TelegramMediaFile: Media {
    let isVideo: Bool
    init(isVideo: Bool) { self.isVideo = isVideo }
}
public final class TelegramMediaWebpage: Media {
    enum Content { case Loaded, Pending }
    let content: Content = .Loaded
}
public enum MessageTextEntityType: Equatable { case Url, TextUrl(url: String), Bold, CustomEmoji(stickerPack: Int64?, fileId: Int64) }
public struct MessageTextEntity: Equatable {
    public let range: Range<Int>
    public let type: MessageTextEntityType
    public init(range: Range<Int>, type: MessageTextEntityType) { self.range = range; self.type = type }
}
public final class TextEntitiesMessageAttribute: MessageAttribute {
    public let entities: [MessageTextEntity]
    public init(entities: [MessageTextEntity]) { self.entities = entities }
}
public final class WebpagePreviewMessageAttribute: MessageAttribute {
    public let leadingPreview: Bool
    public let isManuallyAdded: Bool
    public init(leadingPreview: Bool, forceLargeMedia: Bool?, isManuallyAdded: Bool, isSafe: Bool) {
        self.leadingPreview = leadingPreview; self.isManuallyAdded = isManuallyAdded
    }
}
enum PatchgramLinkDownloadService { case tiktok, xPost }
enum PatchgramLinkDownloadError: Error { case unsupported, previewUnavailable }
enum PatchgramRuntime {
    static var hidePreviewLinks = false
    static var downloadTikTokFromLink = true
    static var tikTokDownloadType: Int32 = 0
    static var tikTokSourceLink = true
    static var instantViewForXPost = true
}
struct AccountContext { let account = 0 }
enum NoError: Error {}
struct Signal<Value, Failure: Error> {
    var values: [Value]
    static func single(_ value: Value) -> Self { Self(values: [value]) }
}
precedencegroup PipePrecedence {
    associativity: left
    higherThan: AssignmentPrecedence
}
infix operator |>: PipePrecedence
func |> <A, B>(value: A, transform: (A) -> B) -> B { transform(value) }
func filter<T, E>(_ predicate: @escaping (T) -> Bool) -> (Signal<T, E>) -> Signal<T, E> {
    { Signal(values: $0.values.filter(predicate)) }
}
func map<T, R, E>(_ transform: @escaping (T) -> R) -> (Signal<T, E>) -> Signal<R, E> {
    { Signal(values: $0.values.map(transform)) }
}
func then<T, E>(_ next: Signal<T, E>) -> (Signal<T, E>) -> Signal<T, E> {
    { Signal(values: $0.values + next.values) }
}
func take<T, E>(_ count: Int) -> (Signal<T, E>) -> Signal<T, E> {
    { Signal(values: Array($0.values.prefix(count))) }
}
enum Queue { static func mainQueue() -> Queue { .main }; case main }
func timeout<T, E>(_ value: Double, queue: Queue, alternate: Signal<T, E>) -> (Signal<T, E>) -> Signal<T, E> {
    { $0.values.isEmpty ? alternate : $0 }
}
enum PreviewResult { case result((webpage: TelegramMediaWebpage, sourceUrl: String)?) }
enum TestPreviewNetwork { static var available = true }
func webpagePreview(account: Int, urls: [String]) -> Signal<PreviewResult, NoError> {
    .single(.result(TestPreviewNetwork.available ? (webpage: TelegramMediaWebpage(), sourceUrl: urls[0]) : nil))
}
