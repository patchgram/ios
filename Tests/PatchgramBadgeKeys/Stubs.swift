import Foundation
import SwiftSignalKit

// The Postbox and account surface the feed session uses. Values are kept as JSON in a file, so that the next process
// finds what this one wrote.

enum Namespaces {
    enum Peer {
        static let CloudUser: Int32 = 0
        static let CloudGroup: Int32 = 1
        static let CloudChannel: Int32 = 2
    }
    enum CachedItemCollection {
        static let patchgramVerification: Int8 = 56
    }
}

public enum EnginePeer {
    public struct Id: Hashable {
        public typealias Namespace = Int32
        public struct Id: Hashable {
            let value: Int64
            func _internalGetInt64Value() -> Int64 { return self.value }
            static func _internalFromInt64Value(_ value: Int64) -> Id { return Id(value: value) }
        }
        let namespace: Int32
        let id: Id
    }
}

final class ValueBoxKey {
    var bytes: [UInt8]
    init(length: Int) { self.bytes = [UInt8](repeating: 0, count: length) }
    func setUInt8(_ offset: Int, value: UInt8) { self.bytes[offset] = value }
}

struct ItemCacheEntryId {
    let name: String
    init(collectionId: Int8, key: ValueBoxKey) {
        self.name = "\(collectionId):" + key.bytes.map { "\($0)" }.joined(separator: ".")
    }
}

struct CodableEntry {
    let data: Data
    init(data: Data) { self.data = data }
    init?<T: Encodable>(_ value: T) {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        self.data = data
    }
    func get<T: Decodable>(_ type: T.Type) -> T? { return try? JSONDecoder().decode(type, from: self.data) }
}

final class Transaction {
    let postbox: Postbox
    init(_ postbox: Postbox) { self.postbox = postbox }
    func retrieveItemCacheEntry(id: ItemCacheEntryId) -> CodableEntry? { return self.postbox.state.entries[id.name].map(CodableEntry.init(data:)) }
    func putItemCacheEntry(id: ItemCacheEntryId, entry: CodableEntry) {
        self.postbox.state.entries[id.name] = entry.data
        self.postbox.writes[id.name, default: 0] += 1
        self.postbox.save()
    }
    func getContactPeerIds() -> Set<EnginePeer.Id> { return Set(self.postbox.state.contacts.compactMap { PatchgramVerification.peerId(forBotApiId: $0) }) }
    func chatListGetAllPeerIds() -> Set<EnginePeer.Id> { return Set(self.postbox.state.chats.compactMap { PatchgramVerification.peerId(forBotApiId: $0) }) }
    func getPeer(_ id: EnginePeer.Id) -> Int64? {
        self.postbox.peerReads += 1
        return PatchgramVerification.botApiId(for: id).flatMap { self.postbox.known.contains($0) ? $0 : nil }
    }
}

final class Postbox {
    struct State: Codable {
        var entries: [String: Data] = [:]
        var contacts: [Int64] = []
        var chats: [Int64] = []
    }
    private let path: URL
    private let queue = Queue(name: "PostboxStub")
    var state: State
    var writes: [String: Int] = [:]
    var peerReads = 0
    var known: Set<Int64> { return Set(self.state.contacts).union(self.state.chats) }

    init(path: URL) {
        self.path = path
        self.state = (try? Data(contentsOf: path)).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
    }

    func save() { try! JSONEncoder().encode(self.state).write(to: self.path) }

    func transaction<T>(_ f: @escaping (Transaction) -> T) -> Signal<T, NoError> {
        return Signal { subscriber in
            self.queue.async {
                subscriber.putNext(f(Transaction(self)))
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

    func sync<T>(_ f: (Postbox) -> T) -> T {
        var result: T?
        self.queue.sync { result = f(self) }
        return result!
    }
}

public final class Account {
    let postbox: Postbox
    let peerId: EnginePeer.Id
    let testingEnvironment: Bool
    // What the production updater stores: the matched badges with the newest accepted revision.
    var badges: [Int64: PatchgramVerification] = [:]
    var revision: Int64 = -1
    init(postbox: Postbox, id: Int64, testingEnvironment: Bool = false) {
        self.postbox = postbox
        self.peerId = PatchgramVerification.peerId(forBotApiId: id)!
        self.testingEnvironment = testingEnvironment
    }
}

public final class TelegramEngine {
    let account: Account
    init(account: Account) { self.account = account }
}

struct PatchgramVerificationSnapshot: Codable {
    let badges: [PatchgramVerification]
    let revision: Int64
}

private let snapshotEntryId = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.patchgramVerification, key: ValueBoxKey(length: 0))

func patchgramVerificationSnapshot(transaction: Transaction) -> PatchgramVerificationSnapshot? {
    return transaction.retrieveItemCacheEntry(id: snapshotEntryId)?.get(PatchgramVerificationSnapshot.self)
}

func _internal_updatePatchgramVerifications(account: Account, badges: [PatchgramVerification], revision: Int64, force: Bool, publicFeedData: Data? = nil) -> Signal<Bool, NoError> {
    return account.postbox.transaction { transaction -> Bool in
        if !force, let previous = patchgramVerificationSnapshot(transaction: transaction), previous.revision > revision { return false }
        transaction.putItemCacheEntry(id: snapshotEntryId, entry: CodableEntry(PatchgramVerificationSnapshot(badges: badges, revision: revision))!)
        if let publicFeedData {
            transaction.putItemCacheEntry(id: patchgramPublicBadgeFeedEntryId(), entry: CodableEntry(PatchgramPublicBadgeFeedCache(data: publicFeedData))!)
        }
        account.badges = Dictionary(uniqueKeysWithValues: badges.map { ($0.telegramId, $0) })
        account.revision = revision
        return true
    }
}

func _internal_removePatchgramVerificationAccount(_ account: Account) {}
