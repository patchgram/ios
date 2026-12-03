import Foundation
import Postbox
import SwiftSignalKit

public enum PatchgramVerificationKind: String, Codable, Equatable {
    case supporter
    case developer
}

/// How the peer came by its entitlement badge: the plain purchase, the paid upgrade, an admin's
/// hand — or `none`, when the account wears no entitlement badge and only its granted items.
/// Rides on the verification, not on `items` — it is a fact about the entitlement.
///
/// Compare `none` against a non-optional tier only: `verification?.tier == .none` resolves to
/// `Optional.none` and tests for a missing verification instead.
public enum PatchgramVerificationTier: String, Codable, Equatable {
    case `default`
    case premium
    case custom
    case none

    /// Whether the badge is one the reader can buy for themselves — what Learn More offers.
    public var isPurchasable: Bool {
        switch self {
        case .default, .premium:
            return true
        case .custom, .none:
            return false
        }
    }
}

/// Which side of the peer's name a badge sits on.
public enum PatchgramBadgePlacement: String, Codable, Equatable {
    case left
    case right
}

/// One badge in a peer's badge set. A peer may hold several of these on either side of its
/// name; the legacy single-badge fields on `PatchgramVerification` describe the primary one.
public struct PatchgramBadgeItem: Codable, Equatable {
    /// Stable, backend-assigned identity. Used to keep icon views attached to the same badge
    /// across updates, so reordering does not restart every animation.
    public let id: String
    public let placement: PatchgramBadgePlacement
    /// On the right side, renders this badge before the entitlement badge.
    public let beforePrimary: Bool
    /// `nil` retains the built-in mark for legacy badge items without a custom emoji.
    public let customEmojiFileId: Int64?
    public let title: String?
    public let description: String?

    private enum CodingKeys: String, CodingKey {
        case id
        case beforePrimary
        case placement
        case customEmojiFileId
        case title
        case description
    }

    public init(id: String, placement: PatchgramBadgePlacement, customEmojiFileId: Int64?, title: String?, description: String?, beforePrimary: Bool = false) {
        self.id = id
        self.beforePrimary = beforePrimary
        self.placement = placement
        self.customEmojiFileId = customEmojiFileId
        self.title = title
        self.description = description
    }

    // Raw-value enums use a single-value container, which AdaptedPostboxEncoder does not
    // support — `placement` therefore travels as its raw string inside the keyed container.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.beforePrimary = try container.decodeIfPresent(Bool.self, forKey: .beforePrimary) ?? false
        self.id = try container.decode(String.self, forKey: .id)
        let placementString = try container.decode(String.self, forKey: .placement)
        self.placement = PatchgramBadgePlacement(rawValue: placementString) ?? .right
        self.customEmojiFileId = try container.decodeIfPresent(Int64.self, forKey: .customEmojiFileId)
        self.title = try container.decodeIfPresent(String.self, forKey: .title)
        self.description = try container.decodeIfPresent(String.self, forKey: .description)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if self.beforePrimary {
            try container.encode(true, forKey: .beforePrimary)
        }
        try container.encode(self.id, forKey: .id)
        try container.encode(self.placement.rawValue, forKey: .placement)
        try container.encodeIfPresent(self.customEmojiFileId, forKey: .customEmojiFileId)
        try container.encodeIfPresent(self.title, forKey: .title)
        try container.encodeIfPresent(self.description, forKey: .description)
    }
}

public struct PatchgramVerification: Codable, Equatable {
    public static let defaultSupporterEmojiFileId: Int64 = 5_974_115_581_056_523_734
    /// Ceiling on how many badges a single peer may carry per side. Anything past this is
    /// dropped at decode time so a bad backend payload cannot make a name row unlayoutable.
    public static let maximumItemsPerSide: Int = 16

    public let telegramId: Int64
    public let kind: PatchgramVerificationKind
    public let tier: PatchgramVerificationTier
    public let customEmojiFileId: Int64?
    public let description: String?
    /// Every badge held by the peer, in display order: the entitlement badge described by `kind`
    /// on the right side — unless `tier` is `none` — among the granted items.
    public let items: [PatchgramBadgeItem]

    private static let primaryItemId: String = "primary"

    private enum CodingKeys: String, CodingKey {
        case telegramId
        case kind
        case tier
        case customEmojiFileId
        case description
        case items
    }

    public init(telegramId: Int64, kind: PatchgramVerificationKind, customEmojiFileId: Int64?, description: String?) {
        self.init(telegramId: telegramId, kind: kind, tier: .default, customEmojiFileId: customEmojiFileId, description: description, items: [])
    }

    public init(telegramId: Int64, kind: PatchgramVerificationKind, tier: PatchgramVerificationTier, customEmojiFileId: Int64?, description: String?, items: [PatchgramBadgeItem]) {
        self.telegramId = telegramId
        self.kind = kind
        self.tier = tier
        let effectiveEmojiFileId = kind == .supporter && tier != .none
            ? customEmojiFileId ?? Self.defaultSupporterEmojiFileId
            : customEmojiFileId
        self.customEmojiFileId = effectiveEmojiFileId
        self.description = description
        self.items = PatchgramVerification.canonicalItems(items, tier: tier, customEmojiFileId: effectiveEmojiFileId, description: description)
    }

    /// Composes the set every rendering path works off: the entitlement badge synthesized from the
    /// legacy fields, kept on the right unless `tier` is `none`, among the granted items.
    /// Each side is clamped to `maximumItemsPerSide`, the right side counting the entitlement
    /// badge — so it is the tail of the granted items that goes, never the badge itself.
    private static func canonicalItems(_ items: [PatchgramBadgeItem], tier: PatchgramVerificationTier, customEmojiFileId: Int64?, description: String?) -> [PatchgramBadgeItem] {
        var leftCount = 0
        var rightCount = 0
        var result: [PatchgramBadgeItem] = []
        result.reserveCapacity(min(items.count + 1, PatchgramVerification.maximumItemsPerSide * 2))
        // The id stays reserved for the synthesized badge: a granted item wearing it is dropped
        // whatever the tier.
        var seenIds: Set<String> = [PatchgramVerification.primaryItemId]
        if tier != .none {
            result.append(PatchgramBadgeItem(
                id: PatchgramVerification.primaryItemId,
                placement: .right,
                customEmojiFileId: customEmojiFileId,
                title: nil,
                description: description
            ))
            rightCount += 1
        }
        for item in items {
            guard seenIds.insert(item.id).inserted else {
                continue
            }
            switch item.placement {
            case .left:
                guard leftCount < PatchgramVerification.maximumItemsPerSide else {
                    continue
                }
                leftCount += 1
            case .right:
                guard rightCount < PatchgramVerification.maximumItemsPerSide else {
                    continue
                }
                rightCount += 1
            }
            result.append(item)
        }
        // Keep capacity reserved for the entitlement while allowing extra badges before it.
        if let primaryIndex = result.firstIndex(where: { $0.id == primaryItemId }) {
            let primary = result.remove(at: primaryIndex)
            let before = result.filter { $0.placement == .right && $0.beforePrimary }
            let after = result.filter { $0.placement == .right && !$0.beforePrimary }
            result = result.filter { $0.placement == .left } + before + [primary] + after
        }
        return result
    }

    /// Badges rendered before the name, in display order.
    public var leftItems: [PatchgramBadgeItem] {
        return self.items.filter { $0.placement == .left }
    }

    /// Badges rendered after the name (and after Telegram's own verified/status icons).
    public var rightItems: [PatchgramBadgeItem] {
        return self.items.filter { $0.placement == .right }
    }

    /// The one badge a surface with a single icon slot shows: the first badge on the right,
    /// otherwise the first badge on the left. `nil` when the set is empty.
    public var primaryItem: PatchgramBadgeItem? {
        return self.items.first(where: { $0.placement == .right }) ?? self.items.first
    }

    // The postbox item-cache encoder (AdaptedPostboxEncoder) does not support single-value
    // containers, which a raw-value `Codable` enum uses. Encode `kind` as its raw string in
    // the keyed container instead so the snapshot can be persisted to the item cache.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.telegramId = try container.decode(Int64.self, forKey: .telegramId)
        let kindString = try container.decode(String.self, forKey: .kind)
        let kind = PatchgramVerificationKind(rawValue: kindString) ?? .supporter
        self.kind = kind
        // Snapshots written before tiers have no `tier` key; an unknown value reads as the base tier.
        let tierString = (try? container.decodeIfPresent(String.self, forKey: .tier)) ?? nil
        let tier = tierString.flatMap(PatchgramVerificationTier.init(rawValue:)) ?? .default
        self.tier = tier
        let customEmojiFileId = try container.decodeIfPresent(Int64.self, forKey: .customEmojiFileId)
        let effectiveEmojiFileId = kind == .supporter && tier != .none
            ? customEmojiFileId ?? Self.defaultSupporterEmojiFileId
            : customEmojiFileId
        self.customEmojiFileId = effectiveEmojiFileId
        let description = try container.decodeIfPresent(String.self, forKey: .description)
        self.description = description
        // Snapshots written before multi-badge support have no `items` key at all.
        let items = (try? container.decodeIfPresent([PatchgramBadgeItem].self, forKey: .items)) ?? nil
        self.items = PatchgramVerification.canonicalItems(items ?? [], tier: tier, customEmojiFileId: effectiveEmojiFileId, description: description)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.telegramId, forKey: .telegramId)
        try container.encode(self.kind.rawValue, forKey: .kind)
        if self.tier != .default {
            try container.encode(self.tier.rawValue, forKey: .tier)
        }
        try container.encodeIfPresent(self.customEmojiFileId, forKey: .customEmojiFileId)
        try container.encodeIfPresent(self.description, forKey: .description)
        // Only the granted items are written — decoding rebuilds the synthesized badge from the
        // entitlement fields. An empty unkeyed container encodes as an Int32 array, which cannot
        // be read back as `[PatchgramBadgeItem]`, so with none the key is left out, which also
        // keeps legacy-shaped entries byte-identical.
        let grantedItems = self.items.filter { $0.id != PatchgramVerification.primaryItemId }
        if !grantedItems.isEmpty {
            try container.encode(grantedItems, forKey: .items)
        }
    }
}

public extension PatchgramVerification {
    // The registry and the backend are keyed by raw Bot API ids: positive for users,
    // -100XXXXXXXXXX for channels/supergroups and other negative values for basic groups.
    static func botApiId(for peerId: EnginePeer.Id) -> Int64? {
        let internalId = peerId.id._internalGetInt64Value()
        guard internalId > 0 else {
            return nil
        }
        switch peerId.namespace {
        case Namespaces.Peer.CloudUser:
            return internalId
        case Namespaces.Peer.CloudChannel:
            return -1_000_000_000_000 - internalId
        case Namespaces.Peer.CloudGroup:
            return -internalId
        default:
            return nil
        }
    }

    static func peerId(forBotApiId telegramId: Int64) -> EnginePeer.Id? {
        // PeerId packs the id into 53 bits alongside the namespace, and its encoder answers an
        // unrepresentable value with preconditionFailure — a trap that survives into release
        // builds. Ids reaching this function come from URLs and from the backend, so the range is
        // checked here rather than trusted; every real Telegram id is far below the bound.
        let maximumInternalId: Int64 = 0x007fffffffffffff
        func makeId(_ namespace: EnginePeer.Id.Namespace, _ internalId: Int64) -> EnginePeer.Id? {
            guard internalId > 0, internalId <= maximumInternalId else {
                return nil
            }
            return EnginePeer.Id(namespace: namespace, id: EnginePeer.Id.Id._internalFromInt64Value(internalId))
        }
        if telegramId > 0 {
            return makeId(Namespaces.Peer.CloudUser, telegramId)
        } else if telegramId < -1_000_000_000_000 {
            // Negating Int64.min is itself a trap, so it never reaches the arithmetic below.
            guard telegramId > Int64.min else {
                return nil
            }
            return makeId(Namespaces.Peer.CloudChannel, -telegramId - 1_000_000_000_000)
        } else if telegramId < 0 {
            return makeId(Namespaces.Peer.CloudGroup, -telegramId)
        } else {
            return nil
        }
    }
}

struct PatchgramVerificationSnapshot: Codable, Equatable {
    let badges: [PatchgramVerification]
    let revision: Int64

    private enum CodingKeys: String, CodingKey {
        case badges
        case peerIds
        case revision
    }

    init(badges: [PatchgramVerification], revision: Int64) {
        self.badges = badges
        self.revision = revision
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.revision = try container.decode(Int64.self, forKey: .revision)
        if let badges = try container.decodeIfPresent([PatchgramVerification].self, forKey: .badges) {
            self.badges = badges
        } else {
            let peerIds = try container.decodeIfPresent(Set<Int64>.self, forKey: .peerIds) ?? []
            self.badges = peerIds.map {
                let peerId = EnginePeer.Id($0)
                return PatchgramVerification(telegramId: peerId.id._internalGetInt64Value(), kind: .supporter, customEmojiFileId: nil, description: nil)
            }
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.badges, forKey: .badges)
        try container.encode(self.revision, forKey: .revision)
    }
}

private final class PatchgramVerificationRegistry {
    static let shared = PatchgramVerificationRegistry()

    private let lock = NSLock()
    private var revision: Int64 = Int64.min
    private var badges: [Int64: PatchgramVerification] = [:]
    private var accountSnapshots: [ObjectIdentifier: PatchgramVerificationSnapshot] = [:]
    // Synthetic peer ids that stand in for a real peer. Preview surfaces build throwaway peers with
    // a shifted id (see `patchgramSetVerificationAlias`), which would otherwise miss this registry
    // and silently degrade a developer badge — it only exists here, as a custom emoji — into the
    // static supporter one.
    private var aliases: [Int64: Int64] = [:]

    func replace(with snapshot: PatchgramVerificationSnapshot, account: Account, force: Bool = false) {
        guard !account.testingEnvironment else { return }
        self.lock.lock()
        defer { self.lock.unlock() }
        let accountKey = ObjectIdentifier(account)
        if !force, let previous = self.accountSnapshots[accountKey], previous.revision > snapshot.revision { return }
        self.accountSnapshots[accountKey] = snapshot
        self.revision = self.accountSnapshots.values.map(\.revision).max() ?? Int64.min
        // Every account sees the same authoritative feed, but knows a different set of peers.
        // Only snapshots at the newest feed revision may contribute render metadata.
        self.badges.removeAll(keepingCapacity: true)
        for value in self.accountSnapshots.values where value.revision == self.revision {
            for badge in value.badges { self.badges[badge.telegramId] = badge }
        }
    }

    func removeAccount(_ account: Account) {
        self.lock.lock()
        self.accountSnapshots.removeValue(forKey: ObjectIdentifier(account))
        self.revision = self.accountSnapshots.values.map(\.revision).max() ?? Int64.min
        self.badges.removeAll(keepingCapacity: true)
        for snapshot in self.accountSnapshots.values where snapshot.revision == self.revision {
            for badge in snapshot.badges { self.badges[badge.telegramId] = badge }
        }
        self.lock.unlock()
    }

    func badge(peerId: Int64) -> PatchgramVerification? {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        if let badge = self.badges[peerId] {
            return badge
        }
        if let aliasedId = self.aliases[peerId] {
            return self.badges[aliasedId]
        }
        return nil
    }

    /// The peer a stand-in id stands in for, or the id itself when it stands in for nobody.
    func resolveAlias(_ peerId: Int64) -> Int64 {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.aliases[peerId] ?? peerId
    }

    func setAlias(syntheticId: Int64, originalId: Int64) {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        if syntheticId == originalId {
            self.aliases.removeValue(forKey: syntheticId)
        } else {
            self.aliases[syntheticId] = originalId
        }
    }

    func currentRevision() -> Int64 {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.revision
    }
}

private func patchgramVerificationSnapshotEntryId() -> ItemCacheEntryId {
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.patchgramVerification, key: ValueBoxKey(length: 0))
}

func patchgramVerificationSnapshot(transaction: Transaction) -> PatchgramVerificationSnapshot? {
    return transaction.retrieveItemCacheEntry(id: patchgramVerificationSnapshotEntryId())?.get(PatchgramVerificationSnapshot.self)
}

func _internal_patchgramVerification(telegramId: Int64) -> PatchgramVerification? {
    _internal_observePatchgramBadgePeer(PatchgramVerificationRegistry.shared.resolveAlias(telegramId))
    return PatchgramVerificationRegistry.shared.badge(peerId: telegramId)
}

/// Declares that `syntheticId` stands for `originalId` when resolving a verification badge.
///
/// Preview surfaces (the admin-rank message preview, for one) render a throwaway copy of a peer
/// under a shifted id, because `Message.effectivelyIncoming` treats a message whose author is the
/// account peer as outgoing and would flip the preview to "your side". The shifted peer keeps the
/// verification *flags* but loses the registry entry that carries a developer's custom emoji, so
/// the badge fell back to the static supporter mark. This maps the stand-in back to the real peer
/// for badge lookups only — nothing else consults it.
public func patchgramSetVerificationAlias(syntheticId: Int64, originalId: Int64) {
    PatchgramVerificationRegistry.shared.setAlias(syntheticId: syntheticId, originalId: originalId)
}

/// The peer a stand-in id stands in for. A preview that draws the account's own message has to shift
/// the author's id to make the bubble render as incoming, and everything keyed by peer id then looks
/// at a peer who does not exist — the badge registry, and the question of whose account this is.
public func patchgramResolveVerificationAlias(_ peerId: Int64) -> Int64 {
    return PatchgramVerificationRegistry.shared.resolveAlias(peerId)
}

func _internal_patchgramVerificationRevision() -> Int64 {
    return PatchgramVerificationRegistry.shared.currentRevision()
}

func _internal_patchgramVerificationSnapshot(transaction: Transaction) -> [Int64: PatchgramVerification]? {
    guard let snapshot = patchgramVerificationSnapshot(transaction: transaction) else {
        return nil
    }
    return snapshot.badges.reduce(into: [:]) { result, badge in
        result[badge.telegramId] = badge
    }
}

func _internal_applyPatchgramVerification(peer: Peer, badges: [Int64: PatchgramVerification]?) -> Peer {
    guard let badges, let telegramId = PatchgramVerification.botApiId(for: peer.id) else {
        return peer
    }

    let badge = badges[telegramId]
    switch peer {
    case let user as TelegramUser:
        var flags = user.flags
        if let badge {
            flags.insert(.isPatchgramVerified)
            if badge.kind == .developer {
                flags.insert(.isPatchgramDeveloper)
            } else {
                flags.remove(.isPatchgramDeveloper)
            }
        } else {
            flags.remove(.isPatchgramVerified)
            flags.remove(.isPatchgramDeveloper)
            flags.remove(.patchgramVerificationMetadataVersion)
        }
        return flags == user.flags ? peer : user.withUpdatedFlags(flags)
    case let channel as TelegramChannel:
        var flags = channel.flags
        if let badge {
            flags.insert(.isPatchgramVerified)
            if badge.kind == .developer {
                flags.insert(.isPatchgramDeveloper)
            } else {
                flags.remove(.isPatchgramDeveloper)
            }
        } else {
            flags.remove(.isPatchgramVerified)
            flags.remove(.isPatchgramDeveloper)
            flags.remove(.patchgramVerificationMetadataVersion)
        }
        return flags == channel.flags ? peer : channel.withUpdatedFlags(flags)
    case let group as TelegramGroup:
        var flags = group.flags
        if let badge {
            flags.insert(.isPatchgramVerified)
            if badge.kind == .developer {
                flags.insert(.isPatchgramDeveloper)
            } else {
                flags.remove(.isPatchgramDeveloper)
            }
        } else {
            flags.remove(.isPatchgramVerified)
            flags.remove(.isPatchgramDeveloper)
            flags.remove(.patchgramVerificationMetadataVersion)
        }
        return flags == group.flags ? peer : group.updateFlags(flags: flags, version: group.version)
    default:
        return peer
    }
}

// Rebuilds the peer record with the local Patchgram flags matching `badge`, toggling the
// metadata-version bit when only the badge metadata changed so that peer views still emit
// an update. Returns nil when the record already matches.
private func _internal_patchgramVerificationUpdatedPeer(peer: Peer, previousBadge: PatchgramVerification?, badge: PatchgramVerification?) -> Peer? {
    switch peer {
    case let user as TelegramUser:
        var flags = user.flags
        if let badge {
            flags.insert(.isPatchgramVerified)
            if badge.kind == .developer {
                flags.insert(.isPatchgramDeveloper)
            } else {
                flags.remove(.isPatchgramDeveloper)
            }
            if previousBadge != badge && flags == user.flags {
                if flags.contains(.patchgramVerificationMetadataVersion) {
                    flags.remove(.patchgramVerificationMetadataVersion)
                } else {
                    flags.insert(.patchgramVerificationMetadataVersion)
                }
            }
        } else {
            flags.remove(.isPatchgramVerified)
            flags.remove(.isPatchgramDeveloper)
            flags.remove(.patchgramVerificationMetadataVersion)
        }
        return flags == user.flags ? nil : user.withUpdatedFlags(flags)
    case let channel as TelegramChannel:
        var flags = channel.flags
        if let badge {
            flags.insert(.isPatchgramVerified)
            if badge.kind == .developer {
                flags.insert(.isPatchgramDeveloper)
            } else {
                flags.remove(.isPatchgramDeveloper)
            }
            if previousBadge != badge && flags == channel.flags {
                if flags.contains(.patchgramVerificationMetadataVersion) {
                    flags.remove(.patchgramVerificationMetadataVersion)
                } else {
                    flags.insert(.patchgramVerificationMetadataVersion)
                }
            }
        } else {
            flags.remove(.isPatchgramVerified)
            flags.remove(.isPatchgramDeveloper)
            flags.remove(.patchgramVerificationMetadataVersion)
        }
        return flags == channel.flags ? nil : channel.withUpdatedFlags(flags)
    case let group as TelegramGroup:
        var flags = group.flags
        if let badge {
            flags.insert(.isPatchgramVerified)
            if badge.kind == .developer {
                flags.insert(.isPatchgramDeveloper)
            } else {
                flags.remove(.isPatchgramDeveloper)
            }
            if previousBadge != badge && flags == group.flags {
                if flags.contains(.patchgramVerificationMetadataVersion) {
                    flags.remove(.patchgramVerificationMetadataVersion)
                } else {
                    flags.insert(.patchgramVerificationMetadataVersion)
                }
            }
        } else {
            flags.remove(.isPatchgramVerified)
            flags.remove(.isPatchgramDeveloper)
            flags.remove(.patchgramVerificationMetadataVersion)
        }
        return flags == group.flags ? nil : group.updateFlags(flags: flags, version: group.version)
    default:
        return nil
    }
}

func _internal_loadCachedPatchgramVerifications(account: Account) -> Signal<Never, NoError> {
    return account.postbox.transaction { transaction -> PatchgramVerificationSnapshot? in
        return patchgramVerificationSnapshot(transaction: transaction)
    }
    |> mapToSignal { snapshot -> Signal<Never, NoError> in
        if let snapshot {
            PatchgramVerificationRegistry.shared.replace(with: snapshot, account: account)
        }
        return .complete()
    }
}

func _internal_updatePatchgramVerifications(account: Account, badges: [PatchgramVerification], revision: Int64, force: Bool, publicFeedData: Data? = nil) -> Signal<Bool, NoError> {
    var badgesByPeerId: [EnginePeer.Id: PatchgramVerification] = [:]
    for badge in badges {
        guard let peerId = PatchgramVerification.peerId(forBotApiId: badge.telegramId) else {
            continue
        }
        badgesByPeerId[peerId] = badge
    }
    let canonicalBadges = badgesByPeerId.values.sorted(by: { $0.telegramId < $1.telegramId })
    let snapshot = PatchgramVerificationSnapshot(badges: canonicalBadges, revision: revision)

    guard let snapshotEntry = CodableEntry(snapshot) else {
        return .single(false)
    }

    return account.postbox.transaction { transaction -> PatchgramVerificationSnapshot? in
        let previousSnapshot = patchgramVerificationSnapshot(transaction: transaction)
        if !force, let previousSnapshot {
            if previousSnapshot.revision > revision {
                return nil
            }
            if previousSnapshot == snapshot {
                if let publicFeedData, let entry = CodableEntry(PatchgramPublicBadgeFeedCache(data: publicFeedData)) {
                    transaction.putItemCacheEntry(id: patchgramPublicBadgeFeedEntryId(), entry: entry)
                }
                return snapshot
            }
        }

        let previousBadges = (previousSnapshot?.badges ?? []).reduce(into: [EnginePeer.Id: PatchgramVerification]()) { result, badge in
            guard let peerId = PatchgramVerification.peerId(forBotApiId: badge.telegramId) else {
                return
            }
            result[peerId] = badge
        }
        let affectedPeerIds = Set(previousBadges.keys).union(badgesByPeerId.keys)
        var updatedPeers: [Peer] = []
        updatedPeers.reserveCapacity(affectedPeerIds.count)

        for peerId in affectedPeerIds {
            guard let peer = transaction.getPeer(peerId) else {
                continue
            }
            if let updatedPeer = _internal_patchgramVerificationUpdatedPeer(peer: peer, previousBadge: previousBadges[peerId], badge: badgesByPeerId[peerId]) {
                updatedPeers.append(updatedPeer)
            }
        }

        if !updatedPeers.isEmpty {
            // The backend snapshot is authoritative; Telegram API merges preserve these local flags.
            transaction.updatePeersInternal(updatedPeers, update: { _, updated in
                return updated
            })
        }

        transaction.putItemCacheEntry(id: patchgramVerificationSnapshotEntryId(), entry: snapshotEntry)
        if let publicFeedData, let entry = CodableEntry(PatchgramPublicBadgeFeedCache(data: publicFeedData)) {
            transaction.putItemCacheEntry(id: patchgramPublicBadgeFeedEntryId(), entry: entry)
        }
        return snapshot
    }
    |> map { acceptedSnapshot -> Bool in
        guard let acceptedSnapshot else {
            return false
        }
        PatchgramVerificationRegistry.shared.replace(with: acceptedSnapshot, account: account, force: force)
        return true
    }
}

func _internal_applyPatchgramVerificationChanges(account: Account, updatedBadges: [PatchgramVerification], removedTelegramIds: [Int64], fromRevision: Int64, revision: Int64) -> Signal<Bool, NoError> {
    return account.postbox.transaction { transaction -> PatchgramVerificationSnapshot? in
        guard revision >= fromRevision, let previousSnapshot = patchgramVerificationSnapshot(transaction: transaction), previousSnapshot.revision == fromRevision else {
            return nil
        }

        let previousBadges = previousSnapshot.badges.reduce(into: [EnginePeer.Id: PatchgramVerification]()) { result, badge in
            guard let peerId = PatchgramVerification.peerId(forBotApiId: badge.telegramId) else {
                return
            }
            result[peerId] = badge
        }

        var badgesByPeerId = previousBadges
        var affectedPeerIds = Set<EnginePeer.Id>()
        for badge in updatedBadges {
            guard let peerId = PatchgramVerification.peerId(forBotApiId: badge.telegramId) else {
                continue
            }
            badgesByPeerId[peerId] = badge
            affectedPeerIds.insert(peerId)
        }
        for telegramId in removedTelegramIds {
            guard let peerId = PatchgramVerification.peerId(forBotApiId: telegramId) else {
                continue
            }
            badgesByPeerId.removeValue(forKey: peerId)
            affectedPeerIds.insert(peerId)
        }

        let canonicalBadges = badgesByPeerId.values.sorted(by: { $0.telegramId < $1.telegramId })
        let snapshot = PatchgramVerificationSnapshot(badges: canonicalBadges, revision: revision)
        guard let snapshotEntry = CodableEntry(snapshot) else {
            return nil
        }

        var updatedPeers: [Peer] = []
        updatedPeers.reserveCapacity(affectedPeerIds.count)

        for peerId in affectedPeerIds {
            guard let peer = transaction.getPeer(peerId) else {
                continue
            }
            if let updatedPeer = _internal_patchgramVerificationUpdatedPeer(peer: peer, previousBadge: previousBadges[peerId], badge: badgesByPeerId[peerId]) {
                updatedPeers.append(updatedPeer)
            }
        }

        if !updatedPeers.isEmpty {
            // The backend snapshot is authoritative; Telegram API merges preserve these local flags.
            transaction.updatePeersInternal(updatedPeers, update: { _, updated in
                return updated
            })
        }

        transaction.putItemCacheEntry(id: patchgramVerificationSnapshotEntryId(), entry: snapshotEntry)
        return snapshot
    }
    |> map { acceptedSnapshot -> Bool in
        guard let acceptedSnapshot else {
            return false
        }
        PatchgramVerificationRegistry.shared.replace(with: acceptedSnapshot, account: account)
        return true
    }
}

func _internal_applyPatchgramVerificationBadge(account: Account, telegramId: Int64, badge: PatchgramVerification?) -> Signal<Never, NoError> {
    guard let peerId = PatchgramVerification.peerId(forBotApiId: telegramId) else {
        return .complete()
    }
    if let badge, badge.telegramId != telegramId {
        return .complete()
    }
    return account.postbox.transaction { transaction -> PatchgramVerificationSnapshot? in
        guard let previousSnapshot = patchgramVerificationSnapshot(transaction: transaction) else {
            return nil
        }

        var badgesByPeerId = previousSnapshot.badges.reduce(into: [EnginePeer.Id: PatchgramVerification]()) { result, existingBadge in
            guard let existingPeerId = PatchgramVerification.peerId(forBotApiId: existingBadge.telegramId) else {
                return
            }
            result[existingPeerId] = existingBadge
        }

        let previousBadge = badgesByPeerId[peerId]
        guard previousBadge != badge else {
            return nil
        }
        if let badge {
            badgesByPeerId[peerId] = badge
        } else {
            badgesByPeerId.removeValue(forKey: peerId)
        }

        let canonicalBadges = badgesByPeerId.values.sorted(by: { $0.telegramId < $1.telegramId })
        // The stored revision is intentionally left unchanged so that the periodic delta sync
        // keeps requesting changes against the last server-acknowledged revision.
        let snapshot = PatchgramVerificationSnapshot(badges: canonicalBadges, revision: previousSnapshot.revision)
        guard let snapshotEntry = CodableEntry(snapshot) else {
            return nil
        }

        if let peer = transaction.getPeer(peerId), let updatedPeer = _internal_patchgramVerificationUpdatedPeer(peer: peer, previousBadge: previousBadge, badge: badge) {
            // The backend snapshot is authoritative; Telegram API merges preserve these local flags.
            transaction.updatePeersInternal([updatedPeer], update: { _, updated in
                return updated
            })
        }

        transaction.putItemCacheEntry(id: patchgramVerificationSnapshotEntryId(), entry: snapshotEntry)
        return snapshot
    }
    |> mapToSignal { acceptedSnapshot -> Signal<Never, NoError> in
        if let acceptedSnapshot {
            PatchgramVerificationRegistry.shared.replace(with: acceptedSnapshot, account: account)
        }
        return .complete()
    }
}

func _internal_updatePatchgramVerifiedUsers(account: Account, peerIds: [EnginePeer.Id], revision: Int64, force: Bool) -> Signal<Bool, NoError> {
    let badges = peerIds.filter { $0.namespace == Namespaces.Peer.CloudUser }.map {
        PatchgramVerification(telegramId: $0.id._internalGetInt64Value(), kind: .supporter, customEmojiFileId: nil, description: nil)
    }
    return _internal_updatePatchgramVerifications(account: account, badges: badges, revision: revision, force: force)
}

func _internal_removePatchgramVerificationAccount(_ account: Account) {
    PatchgramVerificationRegistry.shared.removeAccount(account)
}
