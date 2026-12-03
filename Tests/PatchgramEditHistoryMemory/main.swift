import Foundation
import Postbox
func expect(_ value: @autoclosure () -> Bool, _ text: String) { if !value() { fatalError(text) } }
let entries = (0 ..< 2000).map { index in
    PatchgramEditHistoryEntry(date: Int32(index), text: "version \(index) " + String(repeating: "text ", count: 100), entities: (0 ..< 64).map { MessageTextEntity(Int32($0)) })
}
let legacy = PostboxEncoder()
legacy.encodeObjectArray(entries, forKey: "e")
let bytes = legacy.makeData()
MessageTextEntity.decodes = 0
let start = Date()
let restored = PatchgramEditHistoryAttribute(decoder: PostboxDecoder(buffer: MemoryBuffer(data: bytes)))
expect(MessageTextEntity.decodes == 0, "Loading history during a message update must not decode all old entities")
PostboxTestReallocations.totalCapacity = 0
let roundTrip = PostboxEncoder()
restored.encode(roundTrip)
expect(PostboxTestReallocations.totalCapacity <= bytes.count * 2, "History serialization must reserve its buffer once, not reallocate the accumulated history for each version")
expect(MessageTextEntity.decodes == 0, "Writing existing history must not decode old entities")
expect(roundTrip.makeData() == bytes, "Existing on-disk history format must stay byte-for-byte compatible")
expect(restored.entries == entries, "Every historic date, text and entity must remain available")
print("Legacy history preserved; no entity decoding on read/write. Fixture: \(entries.count) versions, \(bytes.count) bytes, \(Date().timeIntervalSince(start)) seconds including full viewer decode")
MessageTextEntity.decodes = 0
expect(!restored.isEmpty, "Lazy cache classification must retain edit histories")
expect(restored.textByteCount == entries.reduce(0, { $0 + Int64($1.text.utf8.count) }), "Cache text accounting remains exact")
expect(MessageTextEntity.decodes == 0, "Cache accounting must not decode formatting")
let extra = PatchgramEditHistoryEntry(date: 3000, text: "new version 👋", entities: [MessageTextEntity(4)])
let appended = restored.appending(extra)
let appendedEncoder = PostboxEncoder()
appended.encode(appendedEncoder)
expect(MessageTextEntity.decodes == 0, "Appending a new edit must not decode old formatting")
let legacyReader: [PatchgramEditHistoryEntry] = PostboxDecoder(buffer: MemoryBuffer(data: appendedEncoder.makeData())).decodeObjectArrayWithDecoderForKey("e")
expect(legacyReader == entries + [extra], "Old readers can read every version, including appended edits")
expect(restored.entries.count == entries.count, "Appending cannot mutate a shared existing attribute")

let iterations = 10
MessageTextEntity.decodes = 0
let oldStart = Date()
for _ in 0 ..< iterations {
    autoreleasepool {
        let old: [PatchgramEditHistoryEntry] = PostboxDecoder(buffer: MemoryBuffer(data: bytes)).decodeObjectArrayWithDecoderForKey("e")
        let encoder = PostboxEncoder()
        encoder.encodeObjectArray(old, forKey: "e")
    }
}
let oldTime = Date().timeIntervalSince(oldStart)
let oldDecodes = MessageTextEntity.decodes
MessageTextEntity.decodes = 0
let newStart = Date()
for _ in 0 ..< iterations {
    autoreleasepool {
        let attribute = PatchgramEditHistoryAttribute(decoder: PostboxDecoder(buffer: MemoryBuffer(data: bytes)))
        let encoder = PostboxEncoder()
        attribute.encode(encoder)
    }
}
let newTime = Date().timeIntervalSince(newStart)
expect(MessageTextEntity.decodes == 0, "Repeated background updates keep history lazy")
print("\(iterations) read/write cycles: old \(oldTime)s / \(oldDecodes) entity decodes; new \(newTime)s / \(MessageTextEntity.decodes) entity decodes")
