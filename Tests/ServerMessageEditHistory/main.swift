import Foundation
protocol MessageAttribute {}
struct Flags: OptionSet { let rawValue: Int; static let Incoming = Flags(rawValue: 1); static let OutgoingLiveLocation = Flags(rawValue: 2) }
struct TextEntitiesMessageAttribute: MessageAttribute { let entities: [Int] }
struct EditedMessageAttribute: MessageAttribute { let date: Int32 }
struct TranslationMessageAttribute: MessageAttribute {}
struct FactCheckMessageAttribute: MessageAttribute { enum Content { case Pending, full }; let hash: Int; let content: Content }
struct TelegramMediaPaidContent { enum Extended { case full, preview }; let extendedMedia: [Extended] }
struct PatchgramEditHistoryEntry { let date: Int32; let text: String; let entities: [Int] }
struct PatchgramEditHistoryAttribute: MessageAttribute {
    let entries: [PatchgramEditHistoryEntry]
    func appending(_ entry: PatchgramEditHistoryEntry) -> Self { .init(entries: entries + [entry]) }
}
enum PatchgramRuntime { static var saveEditHistory = true }
struct Message {
    var text: String
    var attributes: [MessageAttribute] = []
    var media: [Any] = []
    var localTags: Flags = []
    var flags: Flags = [.Incoming]
    var timestamp: Int32 = 10
    var textEntitiesAttribute: TextEntitiesMessageAttribute? { attributes.first { $0 is TextEntitiesMessageAttribute } as? TextEntitiesMessageAttribute }
}
struct StoreMessage {
    var text: String
    var attributes: [MessageAttribute] = []
    var media: [Any] = []
    var localTags: Flags = []
    var flags: Flags = []
    func withUpdatedLocalTags(_ value: Flags) -> Self { var copy = self; copy.localTags = value; return copy }
    func withUpdatedFlags(_ value: Flags) -> Self { var copy = self; copy.flags = value; return copy }
    func withUpdatedAttributes(_ value: [MessageAttribute]) -> Self { var copy = self; copy.attributes = value; return copy }
    func withUpdatedMedia(_ value: [Any]) -> Self { var copy = self; copy.media = value; return copy }
}
// PRODUCTION
func history(_ message: StoreMessage) -> [PatchgramEditHistoryEntry] {
    (message.attributes.first { $0 is PatchgramEditHistoryAttribute } as? PatchgramEditHistoryAttribute)?.entries ?? []
}
let oldHistory = PatchgramEditHistoryAttribute(entries: [.init(date: 1, text: "original", entities: [])])
let previous = Message(text: "edited once", attributes: [oldHistory, EditedMessageAttribute(date: 20), TextEntitiesMessageAttribute(entities: [7])], localTags: [.OutgoingLiveLocation])
let refreshed = mergedServerMessageUpdate(previous: previous, updated: StoreMessage(text: "edited twice"))
precondition(history(refreshed).map(\.text) == ["original", "edited once"], "feed/common refresh must append previous version exactly once")
precondition(history(refreshed).last!.date == 20 && history(refreshed).last!.entities == [7], "previous edit timestamp/entities are preserved")
precondition(refreshed.flags.contains(.Incoming) && refreshed.localTags.contains(.OutgoingLiveLocation), "upstream flags and local tags remain intact")
let unchanged = mergedServerMessageUpdate(previous: previous, updated: StoreMessage(text: previous.text))
precondition(history(unchanged).count == 1, "unchanged feed post must retain history without another version")
PatchgramRuntime.saveEditHistory = false
let disabled = mergedServerMessageUpdate(previous: previous, updated: StoreMessage(text: "later"))
precondition(history(disabled).map(\.text) == ["original"], "disabled collection retains existing local history")
PatchgramRuntime.saveEditHistory = true
let fresh = mergedServerMessageUpdate(previous: Message(text: "first"), updated: StoreMessage(text: "second", attributes: [oldHistory]))
precondition(history(fresh).map(\.text) == ["first"], "replace stale server-side history instead of duplicating attributes")
precondition(fresh.attributes.filter { $0 is PatchgramEditHistoryAttribute }.count == 1)
print("PASS: shared feed/edit merge appends once, preserves history, timestamp/entities and upstream flags")
