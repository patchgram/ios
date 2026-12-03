import Postbox

/// Marks a message whose local text was replaced by a one-tap translation.
/// The attribute is local-only and stores enough data to restore the original text.
public final class PatchgramQuickTranslationMessageAttribute: MessageAttribute, Equatable {
    public let originalText: String
    public let originalEntities: [MessageTextEntity]

    public var associatedPeerIds: [PeerId] {
        return []
    }

    public init(originalText: String, originalEntities: [MessageTextEntity]) {
        self.originalText = originalText
        self.originalEntities = originalEntities
    }

    public required init(decoder: PostboxDecoder) {
        self.originalText = decoder.decodeStringForKey("text", orElse: "")
        self.originalEntities = decoder.decodeObjectArrayWithDecoderForKey("entities")
    }

    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeString(self.originalText, forKey: "text")
        encoder.encodeObjectArray(self.originalEntities, forKey: "entities")
    }

    public static func == (lhs: PatchgramQuickTranslationMessageAttribute, rhs: PatchgramQuickTranslationMessageAttribute) -> Bool {
        return lhs.originalText == rhs.originalText && lhs.originalEntities == rhs.originalEntities
    }
}
