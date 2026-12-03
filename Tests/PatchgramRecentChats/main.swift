import Foundation

// The Postbox-backed history (dedupe, bound, persistence) is covered by
// submodules/TelegramCore/Tests/PatchgramRecentlyOpenedChatsTests.swift.

func expect(_ value: @autoclosure () -> Bool, _ message: String) {
    precondition(value(), message)
}

typealias Key = PatchgramRecentlyOpenedChatKey

let chat = Key(peerId: 0x0000_0002_0000_1234, threadId: nil)
let topic = Key(peerId: 0x0000_0002_0000_1234, threadId: 7)
let negative = Key(peerId: -1_000_000_123, threadId: Int64.max)
expect(chat.data.count == 16, "an entry id is 16 bytes")
expect(Key(data: chat.data) == chat, "a chat round-trips")
expect(Key(data: topic.data) == topic, "a topic round-trips")
expect(Key(data: negative.data) == negative, "full-width ids round-trip")
expect(chat != topic && chat.data != topic.data, "a topic is a separate entry from its chat")
expect(Key(peerId: 5, threadId: 0) == Key(peerId: 5, threadId: nil), "thread 0 means the chat itself")
expect(Key(data: Data(count: 8)) == nil, "ids of another length are ignored")
expect(Key(data: Data(count: 16)) == nil, "an empty peer id is ignored")

let a = Key(peerId: 1, threadId: nil), b = Key(peerId: 2, threadId: nil), c = Key(peerId: 3, threadId: nil), t = Key(peerId: 3, threadId: 9)
// The available map is what passed the filters; its own order (e.g. newest message first) must not matter.
let available: [Key: String] = [c: "c", a: "a", t: "c/9"]
expect(PatchgramRecentlyOpenedChatsPolicy.ordered(opened: [a, b, t, c], available: available) == ["a", "c/9", "c"], "order is open order; chats that are gone or filtered out are skipped")
expect(PatchgramRecentlyOpenedChatsPolicy.ordered(opened: [c, a, t], available: available) == ["c", "a", "c/9"], "a newer open moves a chat forward")
expect(PatchgramRecentlyOpenedChatsPolicy.ordered(opened: [a, a, c], available: available) == ["a", "c"], "duplicates are shown once")
expect(PatchgramRecentlyOpenedChatsPolicy.ordered(opened: [], available: available).isEmpty, "no history, no chats")
let many = (1 ... 60).map { Key(peerId: Int64($0), threadId: nil) }
let shown = PatchgramRecentlyOpenedChatsPolicy.ordered(opened: many, available: Dictionary(uniqueKeysWithValues: many.map { ($0, $0.peerId) }))
expect(shown == Array(1 ... 25).map(Int64.init), "the panel shows the 25 most recently opened")
expect(PatchgramRecentlyOpenedChatsPolicy.storedLimit > PatchgramRecentlyOpenedChatsPolicy.displayedLimit, "more opens are kept than shown, so filters still leave the panel full")
print("Recent Chats history keys and open-order policy passed")

// The "Recent Messages" mode hides a removed chat until a newer incoming message arrives.
let suite = "patchgram-recent-chats-tests." + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }
let baseline = PatchgramRecentMessagePosition(timestamp: 100, namespace: 0, id: 10)
let store = PatchgramRecentChatsDismissals(accountId: 1, defaults: defaults)
expect(!store.isHidden(id: "chat:0", incomingMessages: []), "chats are visible initially")
store.hide(id: "chat:0", at: baseline)
expect(store.isHidden(id: "chat:0", incomingMessages: []), "presence, read-state and outgoing updates do not restore a chat")
expect(store.isHidden(id: "chat:0", incomingMessages: [baseline]), "editing the same incoming message does not restore a chat")
expect(store.isHidden(id: "chat:0", incomingMessages: [.init(timestamp: 90, namespace: 0, id: 9)]), "deleting the newest message or loading older history does not restore a chat")
let reopened = PatchgramRecentChatsDismissals(accountId: 1, defaults: defaults)
expect(reopened.isHidden(id: "chat:0", incomingMessages: []), "dismissal survives controller recreation and app restart")
expect(!PatchgramRecentChatsDismissals(accountId: 2, defaults: defaults).isHidden(id: "chat:0", incomingMessages: []), "accounts are isolated")
expect(!reopened.isHidden(id: "chat:99", incomingMessages: []), "forum topics are isolated")
expect(!reopened.isHidden(id: "chat:0", incomingMessages: [.init(timestamp: 100, namespace: 0, id: 11)]), "a new incoming message in the same second restores the chat")
expect(!PatchgramRecentChatsDismissals(accountId: 1, defaults: defaults).isHidden(id: "chat:0", incomingMessages: []), "restoration is persisted")
store.hide(id: "pending", at: .init(timestamp: 110, namespace: 1, id: 12345))
expect(!store.isHidden(id: "pending", incomingMessages: [.init(timestamp: 110, namespace: 0, id: 12)]), "an incoming server message restores a chat hidden while an outgoing message was pending")
store.hide(id: "chat:0", at: baseline)
expect(!store.isHidden(id: "chat:0", incomingMessages: [.init(timestamp: 99, namespace: 0, id: 12)]), "server message order takes precedence over clock skew")
print("Recent Chats dismissal, incoming-message restoration, persistence and account/topic isolation passed")
