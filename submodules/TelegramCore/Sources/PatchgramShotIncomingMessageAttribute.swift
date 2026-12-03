import Postbox

/// In-memory styling for Shot copies only; deliberately not registered for persistence.
public final class PatchgramShotIncomingMessageAttribute: MessageAttribute {
    public let isPreview: Bool

    public init() {
        self.isPreview = true
    }

    public init(decoder: PostboxDecoder) {
        self.isPreview = false
    }

    public func encode(_ encoder: PostboxEncoder) {
    }
}

/// Returns a presentation copy without changing the author, message identity or stored history.
public func patchgramShotMessage(_ message: Message, accountPeerId: PeerId, showOwnMessagesAsIncoming: Bool, showUserpics: Bool = true) -> Message {
    var result = message
    if !showUserpics {
        result = result.withUpdatedAttributes(result.attributes + [PatchgramShotHideAvatarMessageAttribute()])
    }
    if showOwnMessagesAsIncoming, message.author?.id == accountPeerId, !message.effectivelyIncoming(accountPeerId) {
        result = result.withUpdatedFlags(result.flags.union(.Incoming)).withUpdatedAttributes(result.attributes + [PatchgramShotIncomingMessageAttribute()])
    }
    return result
}

/// Presentation-only marker: hiding a Shot avatar must also remove its layout column.
/// Deliberately not registered for persistence.
public final class PatchgramShotHideAvatarMessageAttribute: MessageAttribute {
    public init() {
    }

    public init(decoder: PostboxDecoder) {
    }

    public func encode(_ encoder: PostboxEncoder) {
    }
}
