import Foundation
import Postbox
public protocol MessageAttribute: PostboxCoding {}
public protocol Media: PostboxCoding {}
public final class MessageTextEntity: PostboxCoding, Equatable {
    public static var decodes = 0
    public let offset: Int32
    public init(_ offset: Int32) { self.offset = offset }
    public init(decoder: PostboxDecoder) { Self.decodes += 1; self.offset = decoder.decodeInt32ForKey("o", orElse: 0) }
    public func encode(_ encoder: PostboxEncoder) { encoder.encodeInt32(self.offset, forKey: "o") }
    public static func == (lhs: MessageTextEntity, rhs: MessageTextEntity) -> Bool { lhs.offset == rhs.offset }
}
