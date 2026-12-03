// The runner prepends the production notification models to this file and links
// the actual Postbox codec and PreferencesEntry implementations.
var checks = 0

func check(_ condition: @autoclosure () -> Bool, _ name: String) {
    precondition(condition(), name)
    checks += 1
}

private func roundTrip(_ state: PatchgramLocalNotificationState, _ name: String) throws {
    let entry = PreferencesEntry(state)!
    let restored = PreferencesEntry(data: entry.data).get(PatchgramLocalNotificationState.self)
    check(restored?.entries == state.entries, "PreferencesEntry: \(name)")
    check(PreferencesEntry(restored)?.data == entry.data, "canonical encoding: \(name)")

    let data = try AdaptedPostboxEncoder().encode(state)
    let decoded = try AdaptedPostboxDecoder().decode(PatchgramLocalNotificationState.self, from: data)
    check(decoded.entries == state.entries, "AdaptedPostboxEncoder: \(name)")

    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: path) }
    try entry.data.write(to: path)
    let reloaded = PreferencesEntry(data: try Data(contentsOf: path)).get(PatchgramLocalNotificationState.self)
    check(reloaded?.entries == state.entries, "relaunch: \(name)")
}

private var reaction = PatchgramLocalNotificationEntry(peerId: 123, threadId: nil, tag: 1 << 8)
reaction.messages["42"] = 1_792_246_000
reaction.revision = 1
reaction.pending = true
// This first write reproduces the reported UInt32 trap before the fix.
try roundTrip(PatchgramLocalNotificationState(entries: ["123:all:256": reaction]), "individual reaction")

try roundTrip(PatchgramLocalNotificationState(), "empty account")
try roundTrip(PatchgramLocalNotificationState(entries: ["empty": PatchgramLocalNotificationEntry(peerId: -123, threadId: nil, tag: 0)]), "empty messages and nil optionals")

private var mention = PatchgramLocalNotificationEntry(peerId: -123, threadId: 456, tag: 1)
mention.clearedThrough = 1_792_246_001
mention.messages = ["1": 1_792_246_000, "2147483647": 1_792_246_002]
mention.serverCount = 2
mention.serverMaxId = Int32.max
mention.revision = Int64.max
try roundTrip(PatchgramLocalNotificationState(entries: ["reaction": reaction, "topic mention": mention]), "multiple peers, topics and event types")

for tag in [UInt32(0), UInt32(1), UInt32(Int32.max), UInt32(Int32.max) + 1, UInt32.max] {
    let entry = PatchgramLocalNotificationEntry(peerId: Int64.min, threadId: Int64.max, tag: tag)
    try roundTrip(PatchgramLocalNotificationState(entries: ["tag:\(tag)": entry]), "tag bit pattern \(tag)")
}

private var large = PatchgramLocalNotificationState()
for peer in 0 ..< 200 {
    var entry = PatchgramLocalNotificationEntry(peerId: Int64(peer), threadId: nil, tag: 256)
    for message in 0 ..< 20 {
        entry.messages[String(message)] = Int32(1_792_246_000 + message)
    }
    large.entries[String(peer)] = entry
}
try roundTrip(large, "200 scopes with 4000 local reads")

private struct LegacyEmptyState: Encodable {
    let entries: [String: PatchgramLocalNotificationEntry] = [:]
}
private let legacy = PreferencesEntry(LegacyEmptyState())!
check(legacy.get(PatchgramLocalNotificationState.self)?.entries.isEmpty == true, "old empty state migrates without dictionary decoding")

private struct UnsupportedState: Encodable {
    let version: Int32 = 99
}
private let unsupported = PreferencesEntry(UnsupportedState())!
check(unsupported.get(PatchgramLocalNotificationState.self) == nil, "unsupported version fails gracefully")
print("Real Postbox notification codec: \(checks) checks passed")
