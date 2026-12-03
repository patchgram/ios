import Foundation

let defaultEmojiId: Int64 = 5_974_115_581_056_523_734
var failures = 0
func check(_ condition: Bool, _ name: String) {
    if condition { print("PASS: \(name)") } else { print("FAIL: \(name)"); failures += 1 }
}
let original = PatchgramVerification(telegramId: 17, kind: .supporter, customEmojiFileId: nil, description: nil)
check(original.primaryItem?.customEmojiFileId == defaultEmojiId, "legacy supporter uses emoji instead of SVG")
let custom = PatchgramVerification(telegramId: 18, kind: .supporter, customEmojiFileId: 123456, description: nil)
check(custom.primaryItem?.customEmojiFileId == 123456, "server-provided supporter emoji takes precedence")
let developer = PatchgramVerification(telegramId: 19, kind: .developer, customEmojiFileId: nil, description: nil)
check(developer.primaryItem?.customEmojiFileId == nil, "developer without emoji keeps existing behavior")
let none = PatchgramVerification(telegramId: 20, kind: .supporter, tier: .none, customEmojiFileId: nil, description: nil, items: [])
check(none.primaryItem == nil, "tier none does not invent a badge")
let legacyJSON = Data(#"{"telegramId":17,"kind":"supporter"}"#.utf8)
if let decoded = try? JSONDecoder().decode(PatchgramVerification.self, from: legacyJSON) {
    check(decoded.primaryItem?.customEmojiFileId == defaultEmojiId, "old cached snapshot gains default emoji")
    let roundTrip = try JSONDecoder().decode(PatchgramVerification.self, from: JSONEncoder().encode(decoded))
    check(roundTrip.primaryItem?.customEmojiFileId == defaultEmojiId, "snapshot round trip retains emoji")
} else {
    check(false, "old cached snapshot decodes")
}
exit(failures == 0 ? 0 : 1)
