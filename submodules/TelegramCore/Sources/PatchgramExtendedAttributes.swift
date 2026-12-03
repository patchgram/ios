import Foundation
import Postbox

// Patchgram "Extended Essentials".
//
// `PatchgramDeletedMessageAttribute` marks a message that the server asked us to
// delete while "Save deleted messages" was enabled: instead of removing the message
// from the postbox, the state-management layer stamps it with this attribute so the
// UI can render it (with a deleted marker) like any other message.
//
// `PatchgramEditHistoryAttribute` accumulates the previous text versions of a message
// when "Save edit history" is enabled: every time an EditMessage update replaces the
// text, the old text (with the date that version was posted/edited) is appended here
// before the new content is written.

public final class PatchgramDeletedMessageAttribute: MessageAttribute {
    // The time this client received the deletion; older saved messages have no timestamp.
    public let timestamp: Int32?

    public init(timestamp: Int32? = nil) {
        self.timestamp = timestamp
    }

    required public init(decoder: PostboxDecoder) {
        self.timestamp = decoder.decodeOptionalInt32ForKey("t")
    }

    public func encode(_ encoder: PostboxEncoder) {
        if let timestamp = self.timestamp {
            encoder.encodeInt32(timestamp, forKey: "t")
        } else {
            encoder.encodeNil(forKey: "t")
        }
    }
}

// The media a burned message used to carry, kept beside it rather than in place of it.
//
// A burn destroys the content on the server, and the server keeps describing the message that way
// ever after. Leaving the kept copy in the message's own media meant every refresh tried to bring
// it back in line and took the copy away — a fight there is no winning path by path. So the message
// itself is allowed to become expired content, exactly as the server says, and the copy lives here
// where nothing upstream has any reason to touch it.
public final class PatchgramBurnedMediaAttribute: MessageAttribute {
    public let media: [Media]

    public init(media: [Media]) {
        self.media = media
    }

    // Written and read the way `TelegramMediaFile` stores its alternative representations: each
    // element goes in as a root object, carrying its own type with it. Encoding the fields alone
    // and relying on the array's own type tag reads back as an empty array — the media is silently
    // lost on the way to disk, which is not a failure any signature or test here would catch.
    required public init(decoder: PostboxDecoder) {
        if let decoded = try? decoder.decodeObjectArrayWithCustomDecoderForKey("m", decoder: { innerDecoder in
            return innerDecoder.decodeRootObject()
        }) {
            self.media = decoded.compactMap { $0 as? Media }
        } else {
            self.media = []
        }
    }

    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeObjectArrayWithEncoder(self.media, forKey: "m", encoder: { value, innerEncoder in
            innerEncoder.encodeRootObject(value)
        })
    }
}

public final class PatchgramEditHistoryEntry: PostboxCoding, Equatable {
    // The date this version became visible: the original message date for the first
    // version, or the date of the edit that produced it.
    public let date: Int32
    public let text: String
    // Formatting of this version — bold, links, quotes, custom emoji — so the viewer can draw it
    // the way it was actually posted rather than as flat text. Empty for versions recorded before
    // entities were captured: that history was stored as plain text and cannot be recovered.
    public let entities: [MessageTextEntity]

    public init(date: Int32, text: String, entities: [MessageTextEntity] = []) {
        self.date = date
        self.text = text
        self.entities = entities
    }

    public init(decoder: PostboxDecoder) {
        self.date = decoder.decodeInt32ForKey("d", orElse: 0)
        self.text = decoder.decodeStringForKey("t", orElse: "")
        self.entities = decoder.decodeObjectArrayWithDecoderForKey("en")
    }

    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.date, forKey: "d")
        encoder.encodeString(self.text, forKey: "t")
        encoder.encodeObjectArray(self.entities, forKey: "en")
    }

    public static func ==(lhs: PatchgramEditHistoryEntry, rhs: PatchgramEditHistoryEntry) -> Bool {
        return lhs.date == rhs.date && lhs.text == rhs.text && lhs.entities == rhs.entities
    }
}

// `PatchgramReplySnapshotAttribute` is attached to an outgoing message alongside its
// `ReplyMessageAttribute`. It records enough about the replied-to message so the reply
// quote box can show a useful label (e.g. "Photo", "Video") even if the original
// message is later deleted and no longer available in associatedMessages.
//
// `mediaKind` raw tags (locale-stable): "photo", "video", "gif", "sticker",
// "voice", "round", "audio", "contact", "location", "poll", "file". nil = text-only.
public final class PatchgramReplySnapshotAttribute: MessageAttribute {
    public let mediaKind: String?
    // Caption or text of the replied-to message, truncated to ≤100 characters.
    public let captionText: String
    // Display name of the replied-to message's author at send time.
    public let authorName: String

    public init(mediaKind: String?, captionText: String, authorName: String) {
        self.mediaKind = mediaKind
        self.captionText = captionText
        self.authorName = authorName
    }

    required public init(decoder: PostboxDecoder) {
        self.mediaKind = decoder.decodeOptionalStringForKey("mk")
        self.captionText = decoder.decodeStringForKey("ct", orElse: "")
        self.authorName = decoder.decodeStringForKey("an", orElse: "")
    }

    public func encode(_ encoder: PostboxEncoder) {
        if let mediaKind = self.mediaKind {
            encoder.encodeString(mediaKind, forKey: "mk")
        } else {
            encoder.encodeNil(forKey: "mk")
        }
        encoder.encodeString(self.captionText, forKey: "ct")
        encoder.encodeString(self.authorName, forKey: "an")
    }
}

public final class PatchgramEditHistoryAttribute: MessageAttribute {
    // Keep old versions encoded during background message updates. Expanding the complete history
    // on every edit used gigabytes of temporary entity/string allocations for frequently edited posts.
    private let encodedEntries: [AdaptedPostboxEncoder.RawObjectData]

    // Ordered oldest-first; only the history viewer needs the complete decoded model.
    public var entries: [PatchgramEditHistoryEntry] {
        return self.encodedEntries.map { PatchgramEditHistoryEntry(decoder: PostboxDecoder(buffer: MemoryBuffer(data: $0.data))) }
    }

    public var isEmpty: Bool { return self.encodedEntries.isEmpty }

    // Cache accounting needs text sizes, not thousands of formatting entities.
    public var textByteCount: Int64 {
        return self.encodedEntries.reduce(0) { total, entry in
            let decoder = PostboxDecoder(buffer: MemoryBuffer(data: entry.data))
            return total + Int64(decoder.decodeStringForKey("t", orElse: "").utf8.count)
        }
    }

    public init(entries: [PatchgramEditHistoryEntry]) {
        let encoder = PostboxEncoder()
        self.encodedEntries = entries.map { encoder.encodeObjectToRawData($0) }
    }

    private init(encodedEntries: [AdaptedPostboxEncoder.RawObjectData]) {
        self.encodedEntries = encodedEntries
    }

    public func appending(_ entry: PatchgramEditHistoryEntry) -> PatchgramEditHistoryAttribute {
        var entries = self.encodedEntries
        entries.append(PostboxEncoder().encodeObjectToRawData(entry))
        return PatchgramEditHistoryAttribute(encodedEntries: entries)
    }

    required public init(decoder: PostboxDecoder) {
        self.encodedEntries = decoder.decodeRawObjectArrayForKey("e")
    }

    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeRawObjectArray(self.encodedEntries, forKey: "e")
    }
}
