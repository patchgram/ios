import Foundation
import PatchgramBadgeHash
import Postbox
import SwiftSignalKit

private let patchgramMaxBadgeDescriptionLength: Int = 512
private let patchgramMaxBadgeTitleLength: Int = 48
// The backend already clamps a peer to `PatchgramVerification.maximumItemsPerSide` per side;
// this is the hard stop on the wire so a malformed payload cannot inflate a snapshot.
private let patchgramMaxBadgeItemsPerPeer: Int = PatchgramVerification.maximumItemsPerSide * 2

/// One entry of the `items` array shared by the snapshot, delta and single-badge endpoints.
private struct PatchgramBadgeItemPayload: Decodable {
    let item: PatchgramBadgeItem

    private enum CodingKeys: String, CodingKey {
        case id
        case beforePrimary
        case placement
        case customEmojiId
        case title
        case description
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        let id: String
        if let value = try? container.decode(String.self, forKey: .id) {
            id = value
        } else if let value = try? container.decode(Int64.self, forKey: .id) {
            id = "\(value)"
        } else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: container, debugDescription: "Missing badge id")
        }
        let trimmedId = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedId.isEmpty, trimmedId.count <= 64 else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: container, debugDescription: "Invalid badge id")
        }

        let placementString = (try container.decodeIfPresent(String.self, forKey: .placement)) ?? PatchgramBadgePlacement.right.rawValue
        guard let placement = PatchgramBadgePlacement(rawValue: placementString.lowercased()) else {
            throw DecodingError.dataCorruptedError(forKey: .placement, in: container, debugDescription: "Invalid badge placement")
        }

        let customEmojiFileId: Int64?
        if let value = try? container.decodeIfPresent(Int64.self, forKey: .customEmojiId) {
            customEmojiFileId = value
        } else if let value = try container.decodeIfPresent(String.self, forKey: .customEmojiId) {
            guard let decodedValue = Int64(value) else {
                throw DecodingError.dataCorruptedError(forKey: .customEmojiId, in: container, debugDescription: "Invalid custom emoji id")
            }
            customEmojiFileId = decodedValue
        } else {
            customEmojiFileId = nil
        }
        if let customEmojiFileId, customEmojiFileId <= 0 {
            throw DecodingError.dataCorruptedError(forKey: .customEmojiId, in: container, debugDescription: "Invalid custom emoji id")
        }

        let title = try PatchgramBadgeItemPayload.decodeText(container: container, forKey: .title, maximumLength: patchgramMaxBadgeTitleLength)
        let description = try PatchgramBadgeItemPayload.decodeText(container: container, forKey: .description, maximumLength: patchgramMaxBadgeDescriptionLength)

        self.item = PatchgramBadgeItem(
            id: trimmedId,
            placement: placement,
            customEmojiFileId: customEmojiFileId,
            title: title,
            description: description,
            beforePrimary: try container.decodeIfPresent(Bool.self, forKey: .beforePrimary) ?? false
        )
    }

    private static func decodeText(container: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys, maximumLength: Int) throws -> String? {
        guard let value = try container.decodeIfPresent(String.self, forKey: key) else {
            return nil
        }
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedValue.count <= maximumLength else {
            throw DecodingError.dataCorruptedError(forKey: key, in: container, debugDescription: "Badge text is too long")
        }
        return trimmedValue.isEmpty ? nil : trimmedValue
    }
}

/// Absent on a backend that predates tiers, and a value this client does not know must not
/// fail the whole payload — both read as the base tier. `none` is a tier of its own: the
/// entitlement fields still arrive with it and are kept, but the model wears no badge for them.
private func patchgramDecodeTier<K: CodingKey>(container: KeyedDecodingContainer<K>, forKey key: K) -> PatchgramVerificationTier {
    let value = (try? container.decodeIfPresent(String.self, forKey: key)) ?? nil
    return value.flatMap { PatchgramVerificationTier(rawValue: $0.lowercased()) } ?? .default
}

/// Validated public feed. Raw Telegram identifiers never travel over this protocol.
struct PatchgramPublicBadgeFeed: Decodable {
    struct Derivation: Decodable, Equatable {
        let algorithm: String
        let version: Int
        let memoryKiB: Int
        let iterations: Int
        let parallelism: Int
        let outputBytes: Int
        let salt: String
        let domain: String

        var decodedSalt: Data? {
            guard salt.utf8.count == 22, salt.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }) else { return nil }
            guard let data = Data(base64Encoded: salt.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + "=="),
                  data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") == salt else { return nil }
            return data
        }
        /// Everything a key depends on besides the peer's id: keys stored under one tag are never used under another.
        var keyTag: String {
            return [algorithm, "\(version)", "\(memoryKiB)", "\(iterations)", "\(parallelism)", "\(outputBytes)", salt, domain].joined(separator: "|")
        }
        var valid: Bool {
            return algorithm == "argon2id" && version == 19 && memoryKiB == 8192 && iterations == 1 && parallelism == 1 && outputBytes == 32 && domain == "patchgram:badge:v2:prod:" && decodedSalt?.count == 16
        }
    }
    struct Badge: Decodable {
        let key: String
        let kind: PatchgramVerificationKind
        let tier: PatchgramVerificationTier
        let customEmojiFileId: Int64?
        let description: String?
        let items: [PatchgramBadgeItem]

        private enum CodingKeys: String, CodingKey {
            case key
            case kind
            case tier
            case customEmojiId
            case description
            case items
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.key = try container.decode(String.self, forKey: .key)
            guard self.key.utf8.count == 64, self.key.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
                throw DecodingError.dataCorruptedError(forKey: .key, in: container, debugDescription: "Invalid opaque badge key")
            }

            let kind = try container.decode(PatchgramVerificationKind.self, forKey: .kind)
            self.tier = patchgramDecodeTier(container: container, forKey: .tier)

            let customEmojiFileId: Int64?
            if let value = try? container.decodeIfPresent(Int64.self, forKey: .customEmojiId) {
                customEmojiFileId = value
            } else if let value = try container.decodeIfPresent(String.self, forKey: .customEmojiId) {
                guard let decodedValue = Int64(value) else {
                    throw DecodingError.dataCorruptedError(forKey: .customEmojiId, in: container, debugDescription: "Invalid custom emoji id")
                }
                customEmojiFileId = decodedValue
            } else {
                customEmojiFileId = nil
            }
            if let customEmojiFileId, customEmojiFileId <= 0 {
                throw DecodingError.dataCorruptedError(forKey: .customEmojiId, in: container, debugDescription: "Invalid custom emoji id")
            }

            let legacyDescription: String?
            if let value = try container.decodeIfPresent(String.self, forKey: .description) {
                let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmedValue.count <= 512 else {
                    throw DecodingError.dataCorruptedError(forKey: .description, in: container, debugDescription: "Badge description is too long")
                }
                legacyDescription = trimmedValue.isEmpty ? nil : trimmedValue
            } else {
                legacyDescription = nil
            }

            let payloads = try container.decodeIfPresent([PatchgramBadgeItemPayload].self, forKey: .items) ?? []
            guard payloads.count <= patchgramMaxBadgeItemsPerPeer else {
                throw DecodingError.dataCorruptedError(forKey: .items, in: container, debugDescription: "Too many badges for one peer")
            }
            self.items = payloads.map(\.item)

            // The entitlement badge and the granted items coexist: the legacy fields describe the
            // former and are never overwritten by the latter.
            self.kind = kind
            self.customEmojiFileId = customEmojiFileId
            self.description = legacyDescription
        }
    }

    let schemaVersion: Int
    let keyDerivation: Derivation
    let revision: Int64
    let badges: [Badge]
    let learnMoreUrl: String?
    let supporterDescription: String?

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, keyDerivation, revision, badges, learnMoreUrl, supporterDescription
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        self.keyDerivation = try container.decode(Derivation.self, forKey: .keyDerivation)
        let revision = try container.decode(String.self, forKey: .revision)
        guard let value = Int64(revision), value >= 0, String(value) == revision else {
            throw DecodingError.dataCorruptedError(forKey: .revision, in: container, debugDescription: "Invalid revision")
        }
        self.revision = value
        self.badges = try container.decode([Badge].self, forKey: .badges)
        self.learnMoreUrl = try container.decodeIfPresent(String.self, forKey: .learnMoreUrl)
        self.supporterDescription = try container.decodeIfPresent(String.self, forKey: .supporterDescription)
    }

    static func decode(_ data: Data) -> PatchgramPublicBadgeFeed? {
        guard data.count <= 8 * 1024 * 1024,
              let feed = try? JSONDecoder().decode(Self.self, from: data),
              feed.schemaVersion == 2, feed.keyDerivation.valid, feed.revision >= 0,
              feed.badges.count <= 100_000,
              Set(feed.badges.map(\.key)).count == feed.badges.count,
              (feed.supporterDescription?.count ?? 0) <= 512,
              (feed.learnMoreUrl?.count ?? 0) <= 2048 else { return nil }
        return feed
    }

    func key(telegramId: Int64) -> String? {
        guard telegramId != 0, telegramId.magnitude <= 9_007_199_254_740_991, let salt = keyDerivation.decodedSalt else { return nil }
        let password = Data((keyDerivation.domain + String(telegramId)).utf8)
        var output = [UInt8](repeating: 0, count: 32)
        let result = password.withUnsafeBytes { passwordBytes in
            salt.withUnsafeBytes { saltBytes in
                patchgram_badge_hash(passwordBytes.bindMemory(to: UInt8.self).baseAddress, password.count, saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count, &output)
            }
        }
        guard result == 0 else { return nil }
        return output.map { String(format: "%02x", $0) }.joined()
    }
}

struct PatchgramPublicBadgeFeedCache: Codable {
    let data: Data
}

func patchgramPublicBadgeFeedEntryId() -> ItemCacheEntryId {
    let key = ValueBoxKey(length: 1)
    key.setUInt8(0, value: 2)
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.patchgramVerification, key: key)
}

/// The account's badge keys (`PatchgramBadgeKeyStore`), beside the feed and the snapshot in its own encrypted Postbox.
struct PatchgramBadgeKeyCache: Codable {
    let data: Data
}

func patchgramBadgeKeyCacheEntryId() -> ItemCacheEntryId {
    let key = ValueBoxKey(length: 1)
    key.setUInt8(0, value: 3)
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.patchgramVerification, key: key)
}

private let patchgramBadgeObservationLock = NSLock()
private var patchgramBadgeObservers: [UUID: (Int64, Bool) -> Void] = [:]
private var patchgramBadgeFeedObservers: [UUID: (Data) -> Void] = [:]

func _internal_observePatchgramBadgePeer(_ telegramId: Int64) {
    patchgramBadgeObservationLock.lock()
    let observers = Array(patchgramBadgeObservers.values)
    patchgramBadgeObservationLock.unlock()
    for observer in observers { observer(telegramId, false) }
}

/// A peer some account's Postbox has just stored for the first time: accounts that had marked it as one they do not
/// store look again.
func _internal_patchgramBadgePeerStored(_ telegramId: Int64) {
    patchgramBadgeObservationLock.lock()
    let observers = Array(patchgramBadgeObservers.values)
    patchgramBadgeObservationLock.unlock()
    for observer in observers { observer(telegramId, true) }
}

/// Resolves the opaque public feed against peers already known by this account. Argon2 work
/// is serialized across accounts and never runs on a rendering or Postbox transaction queue.
public final class PatchgramBadgeFeedSession {
    private static let queue = Queue(name: "PatchgramBadgeFeed")
    private static let keyMemo = PatchgramBadgeKeyMemo()
    private let account: Account
    private let observerId = UUID()
    private let lifetime = MetaDisposable()
    private let writes = MetaDisposable()
    private var feed: PatchgramPublicBadgeFeed?
    private var feedData: Data?
    private var entries: [String: PatchgramPublicBadgeFeed.Badge] = [:]
    private var hashes: [Int64: String] = [:]
    // Keys derived by this launch or an earlier one, made with the current feed's derivation. It only spares the
    // derivation: a peer still goes through the same checks before its key counts.
    private var keyStore: PatchgramBadgeKeyStore?
    private var loadedKeyData: Data?
    private var keyStoreChanged = false
    private var keyWriteScheduled = false
    private var didWriteKeys = false
    private let firstKeyWriteDelay: Double
    private let keyWriteInterval: Double
    private var matches: [Int64: PatchgramVerification] = [:]
    private var pending: [Int64] = []
    private var pendingSet = Set<Int64>()
    private var checked = Set<Int64>()
    // Peers this account's Postbox did not hold when asked, with the uptime of the answer. Every account observes every
    // drawn name, so without this each account read its database again at every draw of a peer only another one knows.
    // A peer stored by `updatePeersCustom` clears its mark; the interval covers one stored where nothing reports it.
    private var strangers: [Int64: Double] = [:]
    private let strangerRecheckInterval: Double
    private var processing = false
    private var generation: Int64 = 0
    private var loaded = false
    private var migrating = false
    private var resetCacheOnUpdate = false
    private struct DeferredFeed {
        let data: Data
        let revision: Int64
        let accepted: ((String?, String?) -> Void)?
        let broadcast: Bool
    }
    private var deferredFeed: DeferredFeed?
    private let observationLock = NSLock()
    private var observations = Set<Int64>()
    private var storedObservations = Set<Int64>()
    private var observationScheduled = false

    public convenience init(engine: TelegramEngine) {
        self.init(engine: engine, firstKeyWriteDelay: 10.0, keyWriteInterval: 60.0, strangerRecheckInterval: 300.0)
    }

    init(engine: TelegramEngine, firstKeyWriteDelay: Double, keyWriteInterval: Double, strangerRecheckInterval: Double) {
        self.account = engine.account
        self.firstKeyWriteDelay = firstKeyWriteDelay
        self.keyWriteInterval = keyWriteInterval
        self.strangerRecheckInterval = strangerRecheckInterval
        if !self.account.testingEnvironment {
            patchgramBadgeObservationLock.lock()
            patchgramBadgeObservers[self.observerId] = { [weak self] id, stored in self?.observe(id, stored: stored) }
            patchgramBadgeFeedObservers[self.observerId] = { [weak self] data in self?.receive(data: data) }
            patchgramBadgeObservationLock.unlock()
        }
        self.lifetime.set((self.account.postbox.transaction { transaction -> (Data?, Data?, [PatchgramVerification], [Int64]) in
            let snapshot = patchgramVerificationSnapshot(transaction: transaction)
            let data = transaction.retrieveItemCacheEntry(id: patchgramPublicBadgeFeedEntryId())?.get(PatchgramPublicBadgeFeedCache.self)?.data
            let keyData = transaction.retrieveItemCacheEntry(id: patchgramBadgeKeyCacheEntryId())?.get(PatchgramBadgeKeyCache.self)?.data
            var peers = transaction.getContactPeerIds()
            peers.formUnion(transaction.chatListGetAllPeerIds())
            peers.insert(engine.account.peerId)
            let ids = peers.compactMap { PatchgramVerification.botApiId(for: $0) }
            let localBadges = (snapshot?.badges ?? []).filter { badge in
                guard let peerId = PatchgramVerification.peerId(forBotApiId: badge.telegramId) else { return false }
                return transaction.getPeer(peerId) != nil
            }
            return (data, keyData, localBadges, ids)
        } |> deliverOn(Self.queue)).start(next: { [weak self] data, keyData, badges, ids in
            guard let self else { return }
            self.loaded = true
            if self.account.testingEnvironment {
                // A production feed must never lend badges to the test namespace, including
                // flags left in this account by an older raw-ID client.
                self.writes.set(_internal_updatePatchgramVerifications(account: self.account, badges: [], revision: 0, force: true).start())
                return
            }
            self.migrating = data == nil
            self.loadedKeyData = keyData
            if let data, let feed = PatchgramPublicBadgeFeed.decode(data) {
                self.feed = feed
                self.feedData = data
                self.prepareKeyStore(for: feed.keyDerivation)
                self.entries = Dictionary(uniqueKeysWithValues: feed.badges.map { ($0.key, $0) })
                // The opaque feed and matched snapshot are persisted in one transaction.
                // Retain these matches while rebuilding the in-memory hash memo after launch.
                self.matches = Dictionary(uniqueKeysWithValues: badges.map { ($0.telegramId, $0) })
            }
            self.enqueue(ids + badges.map(\.telegramId))
            if let deferred = self.deferredFeed {
                self.deferredFeed = nil
                self.accept(data: deferred.data, accepted: deferred.accepted, broadcast: deferred.broadcast)
            }
            self.process()
        }))
    }

    /// Accepts only the pinned v2 protocol; invalid and older payloads retain
    /// the last good cache. Completion metadata is delivered only after validation.
    public func update(data: Data, accepted: @escaping (String?, String?) -> Void) {
        Self.queue.async { [weak self] in
            self?.accept(data: data, accepted: accepted, broadcast: true)
        }
    }

    /// Rebuilds cached matches from the next validated download, retaining the last good
    /// snapshot if the download fails. Runs on the same queue as feed installation.
    public func resetCacheOnNextUpdate() {
        Self.queue.async { [weak self] in
            self?.resetCacheOnUpdate = true
        }
    }

    private func accept(data: Data, accepted: ((String?, String?) -> Void)?, broadcast: Bool) {
        guard !self.account.testingEnvironment, let candidate = PatchgramPublicBadgeFeed.decode(data) else { return }
        if !self.loaded {
            if let pending = self.deferredFeed, candidate.revision < pending.revision { return }
            // Preserve a source completion when a newer account broadcast supersedes it;
            // its metadata callback receives only the ultimately accepted feed's values.
            self.deferredFeed = DeferredFeed(data: data, revision: candidate.revision, accepted: accepted ?? self.deferredFeed?.accepted, broadcast: broadcast)
            return
        }
        if self.resetCacheOnUpdate {
            // Reject stale responses before invalidating the currently accepted snapshot.
            guard candidate.revision >= (self.feed?.revision ?? 0) else { return }
            let ids = Array(Set(self.matches.keys).union(self.hashes.keys).union(self.checked))
            self.hashes.removeAll()
            self.checked.removeAll()
            self.strangers.removeAll()
            // A reset derives everything again, so a wrong stored key cannot outlive it.
            Self.keyMemo.remove(ids: ids)
            if let keyStore = self.keyStore {
                Self.keyMemo.remove(ids: keyStore.keys.keys)
                self.keyStore = PatchgramBadgeKeyStore(derivation: keyStore.derivation)
                self.scheduleKeyWrite()
            }
            self.loadedKeyData = nil
            self.feedData = nil
            self.enqueue(ids)
            self.resetCacheOnUpdate = false
        }
        guard self.install(data), let feed = self.feed else { return }
        accepted?(feed.learnMoreUrl, feed.supporterDescription)
        if broadcast {
            patchgramBadgeObservationLock.lock()
            let observers = patchgramBadgeFeedObservers.filter { $0.key != self.observerId }.map { $0.value }
            patchgramBadgeObservationLock.unlock()
            // Even an unchanged source download can bring another account's older cache
            // up to date. Recipients apply synchronously and never relay the broadcast.
            for observer in observers { observer(data) }
        }
    }

    private func receive(data: Data) {
        // Every caller already runs on the shared serial queue. Apply in that same turn:
        // enqueueing again would let two equal-revision broadcasts overtake each other.
        self.accept(data: data, accepted: nil, broadcast: false)
    }

    /// Opening a profile only schedules local matching. It never sends the peer ID remotely.
    public func refresh(telegramId: Int64) { self.observe(telegramId, stored: true) }

    /// `stored`: the peer may have reached this account's Postbox since it was marked as a stranger.
    private func observe(_ id: Int64, stored: Bool) {
        guard !self.account.testingEnvironment else { return }
        self.observationLock.lock()
        if self.observations.count < 50_000 {
            self.observations.insert(id)
            if stored { self.storedObservations.insert(id) }
        }
        let schedule = !self.observationScheduled
        self.observationScheduled = true
        self.observationLock.unlock()
        if schedule {
            Self.queue.async { [weak self] in
                guard let self else { return }
                self.observationLock.lock()
                let ids = Array(self.observations)
                let storedIds = self.storedObservations
                self.observations.removeAll(keepingCapacity: true)
                self.storedObservations.removeAll(keepingCapacity: true)
                self.observationScheduled = false
                self.observationLock.unlock()
                for id in storedIds { self.strangers.removeValue(forKey: id) }
                self.enqueue(ids)
                self.process()
            }
        }
    }

    @discardableResult private func install(_ data: Data) -> Bool {
        guard let feed = PatchgramPublicBadgeFeed.decode(data) else { return false }
        if let previous = self.feed {
            guard feed.revision >= previous.revision else { return false }
            if feed.revision == previous.revision,
               let lhs = try? JSONSerialization.jsonObject(with: data) as? NSDictionary,
               let rhsData = self.feedData,
               let rhs = try? JSONSerialization.jsonObject(with: rhsData) as? NSDictionary,
               lhs == rhs {
                self.process()
                return true
            }
            // Revision covers entitlement mutations. Text/config edits and public-salt
            // rotation can legitimately change a validated HTTPS feed at the same revision.
        }
        let previousIds = Array(Set(self.matches.keys).union(self.hashes.keys).union(self.checked))
        if self.feed?.keyDerivation != feed.keyDerivation { self.hashes.removeAll() }
        self.prepareKeyStore(for: feed.keyDerivation)
        self.feed = feed
        self.feedData = data
        self.generation += 1
        self.entries = Dictionary(uniqueKeysWithValues: feed.badges.map { ($0.key, $0) })
        self.matches.removeAll(keepingCapacity: true)
        for (id, key) in self.hashes {
            if let entry = self.entries[key] { self.matches[id] = self.badge(id, entry) }
        }
        self.checked.removeAll(keepingCapacity: true)
        self.enqueue(previousIds)
        // Persist feed and matched snapshot together; removals clear flags immediately.
        self.persist()
        self.process()
        return true
    }

    private func badge(_ id: Int64, _ entry: PatchgramPublicBadgeFeed.Badge) -> PatchgramVerification {
        return PatchgramVerification(telegramId: id, kind: entry.kind, tier: entry.tier, customEmojiFileId: entry.customEmojiFileId, description: entry.description, items: entry.items)
    }

    private func enqueue(_ ids: [Int64]) {
        let now = ProcessInfo.processInfo.systemUptime
        for id in ids where self.pending.count < 50_000 {
            if let askedAt = self.strangers[id] {
                guard now - askedAt >= self.strangerRecheckInterval else { continue }
                self.strangers.removeValue(forKey: id)
            }
            guard !self.checked.contains(id), !self.pendingSet.contains(id), PatchgramVerification.peerId(forBotApiId: id) != nil else { continue }
            self.pending.append(id)
            self.pendingSet.insert(id)
        }
    }

    private func process() {
        guard self.loaded, !self.processing, let feed = self.feed, !self.pending.isEmpty else { return }
        self.processing = true
        let batch = Array(self.pending.prefix(16))
        self.pending.removeFirst(batch.count)
        for id in batch { self.pendingSet.remove(id) }
        let generation = self.generation
        self.lifetime.set((self.account.postbox.transaction { transaction -> [Int64] in
            return batch.filter { id in
                guard let peerId = PatchgramVerification.peerId(forBotApiId: id) else { return false }
                return transaction.getPeer(peerId) != nil
            }
        } |> deliverOn(Self.queue)).start(next: { [weak self] known in
            guard let self else { return }
            self.processing = false
            guard generation == self.generation else { self.enqueue(batch); self.process(); return }
            // One observed again meanwhile is pending already and is asked about once more: it may have been stored.
            let askedAt = ProcessInfo.processInfo.systemUptime
            for id in Set(batch).subtracting(known) where !self.pendingSet.contains(id) {
                if self.strangers.count >= 50_000 { self.strangers.removeAll() }
                self.strangers[id] = askedAt
            }
            var changed = false
            for id in known {
                self.strangers.removeValue(forKey: id)
                guard let key = self.hashes[id] ?? self.derivedKey(id, feed) else { continue }
                // Keep memory bounded; evicted hash results can be recomputed on observation.
                if self.hashes.count < 100_000 { self.hashes[id] = key }
                if self.checked.count < 100_000 { self.checked.insert(id) }
                let badge = self.entries[key].map { self.badge(id, $0) }
                if self.matches[id] != badge { self.matches[id] = badge; changed = true }
            }
            if changed { self.persist() }
            // Yield between batches so feed revocations/rotation can supersede queued work.
            Self.queue.async { [weak self] in self?.process() }
        }))
    }

    /// Keys made with other parameters are dropped here, in memory at once and on disk by the next write.
    private func prepareKeyStore(for derivation: PatchgramPublicBadgeFeed.Derivation) {
        let tag = derivation.keyTag
        guard self.keyStore?.derivation != tag else { return }
        self.keyStore = self.loadedKeyData.flatMap { PatchgramBadgeKeyStore(data: $0, derivation: tag) } ?? PatchgramBadgeKeyStore(derivation: tag)
        self.loadedKeyData = nil
    }

    private func derivedKey(_ id: Int64, _ feed: PatchgramPublicBadgeFeed) -> String? {
        guard let derivation = self.keyStore?.derivation else { return feed.key(telegramId: id) }
        if let key = self.keyStore?.keys[id] {
            Self.keyMemo.insert(key, id: id, derivation: derivation)
            return key.hex
        }
        let key: PatchgramBadgeKey
        if let shared = Self.keyMemo.key(id: id, derivation: derivation) {
            key = shared
        } else {
            guard let derived = feed.key(telegramId: id).flatMap(PatchgramBadgeKey.init(hex:)) else { return nil }
            key = derived
            Self.keyMemo.insert(key, id: id, derivation: derivation)
        }
        if self.keyStore?.insert(key, id: id) == true { self.scheduleKeyWrite() }
        return key.hex
    }

    /// One write for everything derived since the last: the whole store is one value.
    private func scheduleKeyWrite() {
        self.keyStoreChanged = true
        guard !self.keyWriteScheduled else { return }
        self.keyWriteScheduled = true
        Self.queue.after(self.didWriteKeys ? self.keyWriteInterval : self.firstKeyWriteDelay) { [weak self] in
            guard let self else { return }
            self.keyWriteScheduled = false
            guard self.keyStoreChanged, let keyStore = self.keyStore else { return }
            self.keyStoreChanged = false
            self.didWriteKeys = true
            guard let entry = CodableEntry(PatchgramBadgeKeyCache(data: keyStore.encoded())) else { return }
            let _ = self.account.postbox.transaction { transaction -> Void in
                transaction.putItemCacheEntry(id: patchgramBadgeKeyCacheEntryId(), entry: entry)
            }.start()
        }
    }

    private func persist() {
        guard let feed = self.feed, let data = self.feedData else { return }
        self.writes.set((_internal_updatePatchgramVerifications(account: self.account, badges: Array(self.matches.values), revision: feed.revision, force: self.migrating, publicFeedData: data)
        |> deliverOn(Self.queue)).start(next: { [weak self] accepted in
            if accepted { self?.migrating = false }
        }))
    }

    deinit {
        patchgramBadgeObservationLock.lock()
        patchgramBadgeObservers.removeValue(forKey: self.observerId)
        patchgramBadgeFeedObservers.removeValue(forKey: self.observerId)
        patchgramBadgeObservationLock.unlock()
        self.lifetime.dispose()
        self.writes.dispose()
        _internal_removePatchgramVerificationAccount(self.account)
    }
}
