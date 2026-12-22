import Foundation
import PatchgramBadgeHash
import SwiftSignalKit

func expect(_ condition: @autoclosure () -> Bool, _ message: String, line: Int = #line) {
    guard condition() else {
        print("FAIL (\(CommandLine.arguments[1]), line \(line)): \(message)")
        exit(1)
    }
}

func base64URL(_ data: Data) -> String {
    return data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
}

let saltA = Data((0 ..< 16).map { UInt8($0) })
let saltB = Data((0 ..< 16).map { UInt8(0xF0 + $0) })

/// The production C code, outside the counter.
func referenceKey(_ id: Int64, _ salt: Data) -> String {
    let password = Array("patchgram:badge:v2:prod:\(id)".utf8)
    var output = [UInt8](repeating: 0, count: 32)
    expect(patchgram_badge_hash_production(password, password.count, Array(salt), salt.count, &output) == 0, "hash")
    return output.map { String(format: "%02x", $0) }.joined()
}

func feedData(salt: Data, revision: Int64, badges: [(id: Int64, description: String)]) -> Data {
    let object: [String: Any] = [
        "schemaVersion": 2,
        "keyDerivation": ["algorithm": "argon2id", "version": 19, "memoryKiB": 8192, "iterations": 1, "parallelism": 1, "outputBytes": 32, "salt": base64URL(salt), "domain": "patchgram:badge:v2:prod:"] as [String: Any],
        "revision": "\(revision)",
        "badges": badges.map { ["key": referenceKey($0.id, salt), "kind": "developer", "description": $0.description] },
    ]
    return try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
}

let directory = URL(fileURLWithPath: CommandLine.arguments[2])
let feedEntry = patchgramPublicBadgeFeedEntryId().name

final class Launch {
    let postbox: Postbox
    let account: Account
    private(set) var session: PatchgramBadgeFeedSession?

    init(_ name: String, selfId: Int64, contacts: [Int64] = [], chats: [Int64] = [], testingEnvironment: Bool = false, strangerRecheckInterval: Double = 300.0, before: ((Postbox) -> Void)? = nil) {
        self.postbox = Postbox(path: directory.appendingPathComponent(name + ".json"))
        self.postbox.state.contacts = Array(Set(self.postbox.state.contacts).union(contacts))
        self.postbox.state.chats = Array(Set(self.postbox.state.chats).union(chats).union([selfId]))
        before?(self.postbox)
        self.account = Account(postbox: self.postbox, id: selfId, testingEnvironment: testingEnvironment)
        self.session = PatchgramBadgeFeedSession(engine: TelegramEngine(account: self.account), firstKeyWriteDelay: 0.3, keyWriteInterval: 0.3, strangerRecheckInterval: strangerRecheckInterval)
    }

    func end() { self.session = nil }

    /// Until nothing was hashed or written for longer than the write delay.
    func settle() {
        var last = -1
        var quiet = 0
        while quiet < 6 {
            usleep(100_000)
            let current = Int(patchgram_badge_hash_count()) * 1000 + self.postbox.sync { $0.writes.values.reduce(0, +) }
            quiet = current == last ? quiet + 1 : 0
            last = current
        }
    }

    var descriptions: [Int64: String] {
        return self.postbox.sync { _ in self.account.badges.mapValues { $0.description ?? "" } }
    }
}

func hashes() -> Int { return Int(patchgram_badge_hash_count()) }

let contacts = (1 ... 30).map { Int64($0) }
let channel: Int64 = -1_000_000_000_500
let group: Int64 = -77
let selfId: Int64 = 999
let peerCount = contacts.count + 3
let badges: [(id: Int64, description: String)] = [(3, "three"), (5, "five"), (channel, "channel"), (424242, "a stranger")]
let matched: [Int64: String] = [3: "three", 5: "five", channel: "channel"]

func launch(before: ((Postbox) -> Void)? = nil) -> Launch {
    return Launch("main", selfId: selfId, contacts: contacts, chats: [channel, group], before: before)
}

func storedKeys(_ postbox: Postbox, salt: Data) -> [Int64: PatchgramBadgeKey]? {
    let feed = PatchgramPublicBadgeFeed.decode(feedData(salt: salt, revision: 1, badges: []))!
    let data = postbox.sync { $0.state.entries[patchgramBadgeKeyCacheEntryId().name] }.flatMap { CodableEntry(data: $0).get(PatchgramBadgeKeyCache.self)?.data }
    return data.flatMap { PatchgramBadgeKeyStore(data: $0, derivation: feed.keyDerivation.keyTag) }?.keys
}

func replaceStoredKeys(_ postbox: Postbox, _ f: (Data) -> Data) {
    let name = patchgramBadgeKeyCacheEntryId().name
    let data = CodableEntry(data: postbox.state.entries[name]!).get(PatchgramBadgeKeyCache.self)!.data
    postbox.state.entries[name] = CodableEntry(PatchgramBadgeKeyCache(data: f(data)))!.data
}

func expectStoredKeysAreFresh(_ launch: Launch, salt: Data, count: Int, line: Int = #line) {
    let keys = storedKeys(launch.postbox, salt: salt)
    expect(keys?.count == count, "stored \(keys?.count ?? -1) keys of \(count)", line: line)
    for (id, key) in keys ?? [:] {
        expect(key.hex == referenceKey(id, salt), "stored key of \(id)", line: line)
    }
}

switch CommandLine.arguments[1] {
case "pure":
    // OpenSSL 4.1.1: openssl kdf -keylen 32 -kdfopt pass:patchgram:badge:v2:prod:<id> -kdfopt hexsalt:<salt>
    //   -kdfopt memcost:8192 -kdfopt lanes:1 -kdfopt threads:1 -kdfopt iter:1 ARGON2ID
    let vectors: [(Data, Int64, String)] = [
        (saltA, 1, "752ea98cd4eeb4a45ce4070f018e3936fe66e9c7908cc9a1ba86506e090de199"),
        (saltA, 123456789, "a7115b608df93fb617d8a65d407e717e9fca38b22fb08d4d4c3d6ed22ade0b9f"),
        (saltA, -1001234567890, "7538d99abe42f72605e36032199c5d7105c3f93950437ff2254ffdc29ea7aa07"),
        (saltA, -4567, "df67beadc22d1a7f4c5897520b2d594782be5f93d9cc3fa1df56ce4ea120c2c1"),
        (saltB, 1, "2e867a510af2b60df6a2ee008e917f347b45a3fd1868a2b623dd3515c609fa98"),
        (saltB, 123456789, "d3e1d4db2c1b54743e278186cafdb2f2bce677631c6e81264b9db295a480467f"),
        (saltB, -1001234567890, "f00d8c52cd76f50436f0726430df9bc8bec58255ddc0d4981c3ce8900c8b2b73"),
        (saltB, -4567, "ebf48aacf8956102b60af932969ab8f2ada7ce36b5376eb3f328ce329fbb5cf8"),
    ]
    for (salt, id, hex) in vectors {
        let feed = PatchgramPublicBadgeFeed.decode(feedData(salt: salt, revision: 1, badges: []))!
        expect(feed.key(telegramId: id) == hex, "OpenSSL vector for \(id)")
        expect(PatchgramBadgeKey(hex: hex)?.hex == hex, "hex round trip")
    }
    let start = CFAbsoluteTimeGetCurrent()
    for id in 1 ... 20 { let _ = referenceKey(Int64(id), saltA) }
    print(String(format: "one key: %.2f ms", (CFAbsoluteTimeGetCurrent() - start) / 20 * 1000))
    for bad in ["", String(repeating: "a", count: 63), String(repeating: "A", count: 64), String(repeating: "g", count: 64), String(repeating: "é", count: 32)] {
        expect(PatchgramBadgeKey(hex: bad) == nil, "rejects \(bad)")
    }

    // The stored form.
    var store = PatchgramBadgeKeyStore(derivation: "tag-a")
    expect(PatchgramBadgeKeyStore(data: store.encoded(), derivation: "tag-a")?.keys.isEmpty == true, "empty store")
    let some = PatchgramBadgeKey(hex: vectors[0].2)!
    let other = PatchgramBadgeKey(hex: vectors[1].2)!
    for id in [1, -1, Int64.max, Int64.min + 1, channel] { expect(store.insert(some, id: id), "insert") }
    expect(!store.insert(some, id: 1), "the same key is no change")
    expect(store.insert(other, id: 1), "another key is")
    let encoded = store.encoded()
    expect(PatchgramBadgeKeyStore(data: encoded, derivation: "tag-a")?.keys == store.keys, "round trip")
    expect(PatchgramBadgeKeyStore(data: Data([0]) + encoded, derivation: "tag-a") == nil, "shifted")
    expect(PatchgramBadgeKeyStore(data: (Data([0]) + encoded).dropFirst(), derivation: "tag-a")?.keys == store.keys, "a slice with another start index")
    for tag in ["tag-b", "tag-", "tag-aa", ""] { expect(PatchgramBadgeKeyStore(data: encoded, derivation: tag) == nil, "other derivation \(tag)") }
    for length in 0 ..< encoded.count { expect(PatchgramBadgeKeyStore(data: encoded.prefix(length), derivation: "tag-a") == nil, "cut to \(length)") }
    for index in 0 ..< encoded.count {
        var damaged = encoded
        damaged[index] ^= 0x10
        expect(PatchgramBadgeKeyStore(data: damaged, derivation: "tag-a") == nil, "damaged at \(index)")
    }
    expect(PatchgramBadgeKeyStore(data: encoded + Data(count: 40), derivation: "tag-a") == nil, "extra record")
    for id in 0 ..< PatchgramBadgeKeyStore.maximumCount + 10 { let _ = store.insert(some, id: Int64(id) + 10_000_000) }
    expect(store.keys.count == PatchgramBadgeKeyStore.maximumCount, "bounded")
    expect(store.insert(other, id: channel), "a full store still replaces")
    let encodeStart = CFAbsoluteTimeGetCurrent()
    let full = store.encoded()
    let decodeStart = CFAbsoluteTimeGetCurrent()
    expect(PatchgramBadgeKeyStore(data: full, derivation: "tag-a")?.keys == store.keys, "full round trip")
    print(String(format: "a full store of %d keys: %d bytes, written in %.0f ms, read in %.0f ms (-Onone)", store.keys.count, full.count, (decodeStart - encodeStart) * 1000, (CFAbsoluteTimeGetCurrent() - decodeStart) * 1000))

    let memo = PatchgramBadgeKeyMemo()
    memo.insert(some, id: 1, derivation: "a")
    memo.insert(other, id: 1, derivation: "b")
    expect(memo.key(id: 1, derivation: "a") == some && memo.key(id: 1, derivation: "b") == other && memo.key(id: 2, derivation: "a") == nil && memo.key(id: 1, derivation: "c") == nil, "memo by derivation")
    memo.insert(some, id: 1, derivation: "c")
    expect(memo.key(id: 1, derivation: "a") == nil && memo.key(id: 1, derivation: "c") == some, "the oldest derivation goes")
    memo.remove(ids: [1])
    expect(memo.key(id: 1, derivation: "b") == nil && memo.key(id: 1, derivation: "c") == nil, "removed under every derivation")

case "first":
    let main = launch()
    main.session!.update(data: feedData(salt: saltA, revision: 10, badges: badges), accepted: { _, _ in })
    main.settle()
    expect(hashes() == peerCount, "the first launch derives every peer: \(hashes())")
    expect(main.descriptions == matched, "matches \(main.descriptions)")
    expectStoredKeysAreFresh(main, salt: saltA, count: peerCount)

    // Another account in the same process: half of its contacts are the first one's.
    let second = Launch("second", selfId: 888, contacts: Array(contacts.prefix(20)) + [101, 102, 103])
    second.session!.update(data: feedData(salt: saltA, revision: 10, badges: badges), accepted: { _, _ in })
    second.settle()
    expect(hashes() == peerCount + 4, "only its own contacts are derived: \(hashes() - peerCount)")
    expect(second.descriptions == [3: "three", 5: "five"], "second account's matches")
    expectStoredKeysAreFresh(second, salt: saltA, count: 24)
    expect(storedKeys(main.postbox, salt: saltA)!.keys.contains(101) == false, "an account stores only its own peers")
    second.end()

case "relaunch":
    let main = launch()
    main.settle()
    expect(hashes() == 0, "a later launch derives nothing: \(hashes())")
    expect(main.postbox.sync { $0.writes[patchgramBadgeKeyCacheEntryId().name] } == nil, "and writes no keys")
    main.postbox.sync { $0.state.contacts.append(31) }
    main.session!.refresh(telegramId: 31)
    main.session!.refresh(telegramId: 5555)
    main.settle()
    expect(hashes() == 1, "a new peer is derived, a stranger is not: \(hashes())")
    expect(main.postbox.sync { $0.writes[patchgramBadgeKeyCacheEntryId().name] } == 1, "one write")
    expectStoredKeysAreFresh(main, salt: saltA, count: peerCount + 1)
    main.session!.update(data: feedData(salt: saltA, revision: 11, badges: badges + [(31, "new"), (7, "seven")]), accepted: { _, _ in })
    main.settle()
    expect(hashes() == 1, "a new revision derives nothing")
    expect(main.descriptions == matched.merging([31: "new", 7: "seven"], uniquingKeysWith: { $1 }), "badges granted later match stored keys: \(main.descriptions)")

case "revoke":
    let main = launch()
    main.settle()
    main.session!.update(data: feedData(salt: saltA, revision: 12, badges: badges.filter { $0.id != 5 }), accepted: { _, _ in })
    main.settle()
    expect(main.descriptions == [3: "three", channel: "channel"], "revoked: \(main.descriptions)")
    var acceptedStale = false
    main.session!.update(data: feedData(salt: saltA, revision: 11, badges: badges), accepted: { _, _ in acceptedStale = true })
    main.settle()
    expect(!acceptedStale && main.descriptions == [3: "three", channel: "channel"] && main.account.revision == 12, "an older revision does not bring it back")
    expect(hashes() == 0, "no derivation")

case "rotate":
    let main = launch()
    main.session!.update(data: feedData(salt: saltB, revision: 12, badges: badges), accepted: { _, _ in })
    main.settle()
    expect(hashes() == peerCount + 1, "a new salt derives every peer again: \(hashes())")
    expect(main.descriptions == matched, "matches under the new salt: \(main.descriptions)")
    expect(storedKeys(main.postbox, salt: saltA) == nil, "the old salt's keys are gone")
    expectStoredKeysAreFresh(main, salt: saltB, count: peerCount + 1)

case "after-rotation":
    let main = launch()
    main.settle()
    main.session!.update(data: feedData(salt: saltB, revision: 13, badges: badges + [(9, "nine")]), accepted: { _, _ in })
    main.settle()
    expect(hashes() == 0, "stored keys of the new salt are used")
    expect(main.descriptions == matched.merging([9: "nine"], uniquingKeysWith: { $1 }), "matches")

case "damaged":
    let main = launch(before: { postbox in replaceStoredKeys(postbox, { data in var data = data; data[data.count / 2] ^= 1; return data }) })
    main.session!.update(data: feedData(salt: saltB, revision: 14, badges: badges), accepted: { _, _ in })
    main.settle()
    expect(hashes() == peerCount + 1, "a damaged value is derived again: \(hashes())")
    expect(main.descriptions == matched, "matches")
    expectStoredKeysAreFresh(main, salt: saltB, count: peerCount + 1)

case "oversized":
    let main = launch(before: { postbox in replaceStoredKeys(postbox, { _ in Data(count: PatchgramBadgeKeyStore.maximumDataSize + 40) }) })
    main.settle()
    expect(hashes() == peerCount + 1, "an oversized value is derived again: \(hashes())")
    expectStoredKeysAreFresh(main, salt: saltB, count: peerCount + 1)
    // Not even the stored type.
    main.end()
    let name = patchgramBadgeKeyCacheEntryId().name
    main.postbox.sync { $0.state.entries[name] = Data("[]".utf8); $0.save() }

case "wrong-key":
    // Intact, but one key is another peer's: only a reset can tell.
    let main = launch(before: { postbox in
        let feed = PatchgramPublicBadgeFeed.decode(feedData(salt: saltB, revision: 1, badges: []))!
        var store = PatchgramBadgeKeyStore(derivation: feed.keyDerivation.keyTag)
        for id in contacts + [31, channel, group, selfId] { let _ = store.insert(PatchgramBadgeKey(hex: referenceKey(id == 3 ? 4 : id, saltB))!, id: id) }
        postbox.state.entries[patchgramBadgeKeyCacheEntryId().name] = CodableEntry(PatchgramBadgeKeyCache(data: store.encoded()))!.data
    })
    main.session!.update(data: feedData(salt: saltB, revision: 15, badges: badges), accepted: { _, _ in })
    main.settle()
    expect(hashes() == 0 && main.descriptions[3] == nil, "the stored key is trusted")
    main.postbox.sync { $0.save() }

case "reset":
    let main = launch()
    main.settle()
    expect(main.descriptions[3] == nil, "still wrong")
    main.session!.resetCacheOnNextUpdate()
    main.session!.update(data: feedData(salt: saltB, revision: 14, badges: badges), accepted: { _, _ in })
    main.settle()
    expect(hashes() == 0, "a stale answer does not use up the reset")
    main.session!.update(data: feedData(salt: saltB, revision: 15, badges: badges), accepted: { _, _ in })
    main.settle()
    expect(hashes() == peerCount + 1, "a reset derives everything again: \(hashes())")
    expect(main.descriptions == matched, "and repairs the match: \(main.descriptions)")
    expectStoredKeysAreFresh(main, salt: saltB, count: peerCount + 1)
    main.session!.update(data: feedData(salt: saltB, revision: 15, badges: badges), accepted: { _, _ in })
    main.settle()
    expect(hashes() == peerCount + 1, "once")

case "after-reset":
    let main = launch()
    main.settle()
    expect(hashes() == 0, "the reset's keys are stored")

case "supersede":
    // Rotations and a revocation arriving while batches are still being derived: the last feed wins.
    let main = launch(before: { $0.state.contacts += (2000 ..< 2100).map { Int64($0) } })
    for step in 0 ..< 6 {
        main.session!.update(data: feedData(salt: step % 2 == 0 ? saltA : saltB, revision: 20 + Int64(step), badges: badges), accepted: { _, _ in })
        usleep(UInt32(step) * 15_000)
    }
    main.session!.update(data: feedData(salt: saltA, revision: 30, badges: [(3, "last"), (2050, "late")]), accepted: { _, _ in })
    main.settle()
    expect(main.descriptions == [3: "last", 2050: "late"] && main.account.revision == 30, "the last feed wins: \(main.descriptions)")
    expectStoredKeysAreFresh(main, salt: saltA, count: peerCount + 101)

case "strangers":
    // A name drawn for one account asks every account, and most do not store that peer.
    let main = Launch("strangers", selfId: selfId, contacts: contacts)
    let feed = feedData(salt: saltA, revision: 40, badges: badges + [(700, "met"), (701, "met silently")])
    main.session!.update(data: feed, accepted: { _, _ in })
    main.settle()
    func reads() -> Int { return main.postbox.sync { $0.peerReads } }
    func draw(_ id: Int64, times: Int) {
        for _ in 0 ..< times {
            _internal_observePatchgramBadgePeer(id)
            usleep(5_000)
        }
        main.settle()
    }
    var before = reads()
    draw(700, times: 20)
    expect(reads() - before == 1, "a stranger is read once, not at every draw: \(reads() - before)")
    main.postbox.sync { $0.state.contacts.append(700) }
    _internal_patchgramBadgePeerStored(700)
    main.settle()
    expect(main.descriptions[700] == "met", "a stranger the account stores later gets its badge")
    before = reads()
    draw(700, times: 20)
    expect(reads() == before, "and is not read again")
    draw(702, times: 1)
    before = reads()
    main.session!.refresh(telegramId: 702)
    main.settle()
    expect(reads() - before == 1, "opening a profile asks again")
    main.end()

    // Stored where nothing reports it (another process): found once the mark is old.
    let short = Launch("strangers-short", selfId: selfId, contacts: contacts, strangerRecheckInterval: 1.0)
    short.session!.update(data: feed, accepted: { _, _ in })
    short.settle()
    _internal_observePatchgramBadgePeer(701)
    short.settle()
    short.postbox.sync { $0.state.contacts.append(701) }
    usleep(1_100_000)
    _internal_observePatchgramBadgePeer(701)
    short.settle()
    expect(short.descriptions[701] == "met silently", "an old mark is checked again")

case "test-account":
    let main = Launch("test", selfId: 1, contacts: contacts, testingEnvironment: true)
    main.session!.update(data: feedData(salt: saltA, revision: 1, badges: badges), accepted: { _, _ in })
    main.settle()
    expect(hashes() == 0 && main.descriptions.isEmpty && storedKeys(main.postbox, salt: saltA) == nil, "a test account takes no part")

default:
    fatalError()
}
print("\(CommandLine.arguments[1]): passed")
