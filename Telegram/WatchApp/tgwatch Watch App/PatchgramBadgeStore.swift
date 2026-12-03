import Foundation
import Observation
import OSLog

/// Patchgram verification badges for the watch.
///
/// Mirrors the iOS client's `PatchgramVerificationSync` in miniature: one GET of the backend's
/// verification snapshot, reduced to the set of Bot-API peer ids that carry at least one badge.
/// TDLib chat ids ARE Bot-API ids — positive for users, negative for groups and channels — so a
/// chat-list row or a group sender is looked up directly by the id it already holds.
///
/// Deliberately far smaller than the iOS side, and the differences are choices, not omissions:
/// no `/changes` delta endpoint (a watch session is short-lived — a fresh snapshot per launch is
/// both simpler and no heavier), and no left/right placement (a 40mm screen has no room for two
/// badge strips around a name) — each peer renders its primary badge only: the built-in
/// Patchgram mark, or its custom emoji resolved through TDLib by PatchgramEmojiBadgeCache.
@Observable
@MainActor
final class PatchgramBadgeStore {
    static let shared = PatchgramBadgeStore()

    // Keep both in sync with `PatchgramVerificationConfiguration` in the iOS app
    // (submodules/PatchgramLegacyUI/Sources/PatchgramVerificationConfiguration.swift).
    // The key is a public anti-scraping marker, not a secret.
    private static let snapshotURL = URL(string: "https://api.example.com/v1/catalog/snapshot")!
    private static let apiKeyHeaderName = "X-Patchgram-Key"
    private static let apiClientKey = ""

    private static let refreshInterval: TimeInterval = 15 * 60
    private static let maximumResponseBytes = 8 * 1024 * 1024
    private static let maximumIds = 1_000_000

    /// One badge of a peer's set, pinned to a side of the name — the same shape as the iOS
    /// client's `PatchgramBadgeItem`. `customEmojiId == nil` draws the built-in Patchgram mark.
    struct BadgeItem: Equatable, Codable, Hashable {
        var placement: String = "right"
        var customEmojiId: Int64? = nil
        var title: String? = nil
        var text: String? = nil

        var isLeft: Bool { placement == "left" }
    }

    /// What one verified peer carries. `items` is canonical and never empty — a peer described
    /// only by the legacy single-badge fields gets one synthesized right-placed item, mirroring
    /// the iOS model's `canonicalItems`.
    struct PeerBadge: Equatable {
        let items: [BadgeItem]
        /// The legacy top-level description — the primary badge's text on old payloads.
        let description: String?

        var count: Int { items.count }
        var leftItems: [BadgeItem] { items.filter { $0.isLeft } }
        var rightItems: [BadgeItem] { items.filter { !$0.isLeft } }
        /// The badge the single-icon surfaces draw: first right-placed item, else first —
        /// the iOS client's `patchgramPrimaryBadge` reduction.
        var primary: BadgeItem { rightItems.first ?? items[0] }
        var primaryCustomEmojiId: Int64? { primary.customEmojiId }
    }

    private(set) var badges: [Int64: PeerBadge] = [:]
    /// The backend's shared text for peers whose badge has no description of its own.
    private(set) var supporterDescription: String? = nil

    private var didLoadCache = false
    private var isFetching = false
    private var lastFetchAt: Date? = nil
    /// Consecutive failed fetches, for the retry backoff below. A failed first fetch used to
    /// stay failed until the user happened to re-enter the chat list — one flaky DNS answer at
    /// launch cost the whole session its badges.
    private var failureCount = 0
    private let logger = Logger(subsystem: "com.isaac.tgwatch", category: "patchgram-badges")

    func isVerified(_ id: Int64) -> Bool {
        return self.badges[id] != nil
    }

    func badge(for id: Int64) -> PeerBadge? {
        return self.badges[id]
    }

    /// Load the disk cache and refresh from the network when stale. Safe to call from every
    /// surface that renders badges: the cache loads once, and a fetch runs at most once per
    /// `refreshInterval` — so views simply call this from a `.task` and read `isVerified`.
    func refreshIfStale() {
        if !self.didLoadCache {
            self.didLoadCache = true
            self.loadCache()
        }
        if let lastFetchAt, Date().timeIntervalSince(lastFetchAt) < Self.refreshInterval {
            return
        }
        guard !self.isFetching else { return }
        self.isFetching = true
        Task { [weak self] in
            await self?.fetch()
        }
    }

    private func fetch() async {
        defer { self.isFetching = false }
        var request = URLRequest(url: Self.snapshotURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20.0)
        if !Self.apiClientKey.isEmpty {
            request.setValue(Self.apiClientKey, forHTTPHeaderField: Self.apiKeyHeaderName)
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count <= Self.maximumResponseBytes else {
                self.logger.warning("badge snapshot rejected: status=\((response as? HTTPURLResponse)?.statusCode ?? -1, privacy: .public) bytes=\(data.count, privacy: .public)")
                return
            }
            let snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
            self.badges = snapshot.badges
            self.supporterDescription = snapshot.supporterDescription
            self.lastFetchAt = Date()
            self.failureCount = 0
            self.saveCache()
            self.logger.notice("badge snapshot: \(self.badges.count, privacy: .public) verified peers")
        } catch {
            // A failed refresh keeps whatever the cache gave us and retries on its own: 5s,
            // 15s, then every 60s while the app stays up. Waiting for the next refreshIfStale
            // call instead meant a single flaky DNS answer at launch left the session badge-less.
            self.failureCount += 1
            let delay: TimeInterval = self.failureCount == 1 ? 5 : (self.failureCount == 2 ? 15 : 60)
            self.logger.warning("badge snapshot fetch failed (attempt \(self.failureCount, privacy: .public), retry in \(Int(delay), privacy: .public)s): \(String(describing: error), privacy: .public)")
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard let self, self.lastFetchAt == nil || Date().timeIntervalSince(self.lastFetchAt!) >= Self.refreshInterval else {
                    return
                }
                guard !self.isFetching else { return }
                self.isFetching = true
                await self.fetch()
            }
        }
    }

    // MARK: - Disk cache

    /// One file shared by every account — verification is a property of the peer, not of who is
    /// looking. Lives in Application Support next to nothing else, so a corrupt file costs only
    /// badges until the next successful fetch.
    private static var cacheURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return base.appendingPathComponent("patchgram-badges.json")
    }

    private struct CacheFile: Codable {
        struct Entry: Codable {
            let id: Int64
            var items: [BadgeItem] = []
            var text: String? = nil
        }
        let fetchedAt: Date
        let entries: [Entry]
        var supporterDescription: String? = nil
    }

    private func loadCache() {
        guard let url = Self.cacheURL, let data = try? Data(contentsOf: url),
              let cache = try? JSONDecoder().decode(CacheFile.self, from: data) else {
            return
        }
        var badges: [Int64: PeerBadge] = [:]
        for entry in cache.entries.prefix(Self.maximumIds) where Snapshot.isValidTelegramId(entry.id) && !entry.items.isEmpty {
            badges[entry.id] = PeerBadge(items: entry.items, description: entry.text)
        }
        self.badges = badges
        self.supporterDescription = cache.supporterDescription
        // The cached fetch date participates in the staleness check, so a relaunch within the
        // interval costs no network at all; a stale cache still shows instantly and refreshes.
        self.lastFetchAt = cache.fetchedAt
    }

    private func saveCache() {
        guard let url = Self.cacheURL else { return }
        let cache = CacheFile(
            fetchedAt: self.lastFetchAt ?? Date(),
            entries: self.badges.map { CacheFile.Entry(id: $0.key, items: $0.value.items, text: $0.value.description) },
            supporterDescription: self.supporterDescription
        )
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    // MARK: - Snapshot decoding

    /// The subset of the snapshot the watch consumes. The backend sends ids as either numbers or
    /// strings (JavaScript callers lose precision past 2^53, so the API accepts both), `telegramIds`
    /// under a legacy `ids` alias, and rich per-badge objects the watch reduces to a `PeerBadge`.
    private struct Snapshot: Decodable {
        let badges: [Int64: PeerBadge]
        let supporterDescription: String?

        static let maximumSnapshotIds = 1_000_000

        static func isValidTelegramId(_ id: Int64) -> Bool {
            return id != 0 && id.magnitude <= 9_007_199_254_740_991
        }

        private struct FlexibleId: Decodable {
            let value: Int64?
            init(from decoder: Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let number = try? container.decode(Int64.self) {
                    self.value = number
                } else if let string = try? container.decode(String.self) {
                    self.value = Int64(string)
                } else {
                    self.value = nil
                }
            }
        }

        private struct Item: Decodable {
            let placement: String?
            let customEmojiId: FlexibleId?
            let title: String?
            let description: String?
        }

        private struct Badge: Decodable {
            let telegramId: FlexibleId
            /// The legacy single-badge fields, still primary for the surfaces that draw one icon.
            let customEmojiId: FlexibleId?
            let description: String?
            let items: [Item]?
        }

        private enum CodingKeys: String, CodingKey {
            case telegramIds
            case ids
            case badges
            case supporterDescription
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            var result: [Int64: PeerBadge] = [:]
            let plainIds = (try? container.decode([FlexibleId].self, forKey: .telegramIds))
                ?? (try? container.decode([FlexibleId].self, forKey: .ids))
                ?? []
            for id in plainIds {
                guard let value = id.value, Snapshot.isValidTelegramId(value) else { continue }
                result[value] = PeerBadge(items: [BadgeItem()], description: nil)
            }
            let badges = (try? container.decode([Badge].self, forKey: .badges)) ?? []
            for badge in badges {
                guard let value = badge.telegramId.value, Snapshot.isValidTelegramId(value) else { continue }
                // A payload without items falls back to the legacy single-badge fields — one
                // synthesized right-placed item, exactly the iOS model's `canonicalItems` — so
                // an old backend and this client interoperate.
                var items: [BadgeItem] = (badge.items ?? []).map { item in
                    BadgeItem(
                        placement: (item.placement ?? "right").lowercased() == "left" ? "left" : "right",
                        customEmojiId: (item.customEmojiId?.value ?? 0) > 0 ? item.customEmojiId?.value : nil,
                        title: item.title,
                        text: item.description
                    )
                }
                if items.isEmpty {
                    let legacyEmojiId = (badge.customEmojiId?.value ?? 0) > 0 ? badge.customEmojiId?.value : nil
                    items = [BadgeItem(placement: "right", customEmojiId: legacyEmojiId, title: nil, text: badge.description)]
                }
                result[value] = PeerBadge(items: Array(items.prefix(32)), description: badge.description)
            }
            guard result.count <= Self.maximumSnapshotIds else {
                throw DecodingError.dataCorrupted(DecodingError.Context(codingPath: [], debugDescription: "Snapshot too large"))
            }
            self.badges = result
            self.supporterDescription = try? container.decodeIfPresent(String.self, forKey: .supporterDescription)
        }
    }
}
