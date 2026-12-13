import Foundation
import SwiftSignalKit

// A user's account creation month, as resolved by the Patchgram backend's DateReg
// proxy (POST PatchgramConst.API.registrationSuffix).
public struct PatchgramRegistrationDate: Codable, Equatable {
    // 1-12; the upstream has month precision only, there is no day component.
    public let month: Int32
    public let year: Int32
    // 0-100 confidence the upstream attaches to the estimate.
    public let accuracyPercent: Int32

    public init(month: Int32, year: Int32, accuracyPercent: Int32) {
        self.month = month
        self.year = year
        self.accuracyPercent = accuracyPercent
    }

    fileprivate var isValid: Bool {
        return self.month >= 1 && self.month <= 12 && self.year >= 2013 && self.year <= 2100
    }
}

// The result of one registration-date lookup. `unavailable` (throttled, offline,
// no active subscription) must stay distinct from `notFound` so the caller retries
// instead of remembering the peer as dateless.
public enum PatchgramRegistrationDateOutcome {
    case resolved(month: Int32, year: Int32, accuracyPercent: Int32)
    case notFound
    case unavailable
}

// Resolves and caches account registration dates for the "Show Registration Date"
// profile row.
//
// The upstream is billed per lookup, so this deliberately hoards results: a
// creation date never changes, so a resolved entry is kept indefinitely in
// UserDefaults and re-read synchronously on the next profile open (the profile
// item list is built during layout and cannot await a signal). Ids the backend
// could not resolve are remembered for the process lifetime only, so a restart
// retries them; the backend applies its own, longer negative-cache window.
//
// The request itself goes through PatchgramPremiumManager, which signs it with the
// device key bound to the Premium session — the backend refuses anything else, so a
// key lifted out of the IPA cannot spend the DateReg balance. The backend also
// spaces billed lookups per subscription, which is why a cached value is always
// preferred over asking again.
public final class PatchgramRegistrationDateStore {
    public static let shared = PatchgramRegistrationDateStore()

    private static let cacheDefaultsKey = "patchgram.registrationDates.cache"
    // Enough to cover the profiles one session realistically opens; the oldest
    // entries are dropped first so the defaults plist stays small.
    private static let maxCachedEntries = 2000

    private let lock = NSLock()
    private var cache: [Int64: PatchgramRegistrationDate] = [:]
    // Insertion order of `cache`, oldest first, for eviction.
    private var cacheOrder: [Int64] = []
    private var unresolved: Set<Int64> = []
    private var inFlight: Set<Int64> = []
    private var didLoadCache = false

    private let updatedPipe = ValuePipe<Int64>()

    private init() {
    }

    // Emits the peer id whose registration date has just become available, so an
    // open profile can re-render the row it is already showing.
    public var updated: Signal<Int64, NoError> {
        return self.updatedPipe.signal()
    }

    public func cachedDate(userId: Int64) -> PatchgramRegistrationDate? {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.loadCacheIfNeededLocked()
        return self.cache[userId]
    }

    // Starts a lookup unless this id is already cached, already known to be
    // unresolvable, or already in flight. Safe to call on every profile open.
    public func request(userId: Int64) {
        guard userId > 0 else {
            return
        }
        self.lock.lock()
        self.loadCacheIfNeededLocked()
        if self.cache[userId] != nil || self.unresolved.contains(userId) || self.inFlight.contains(userId) {
            self.lock.unlock()
            return
        }
        self.inFlight.insert(userId)
        self.lock.unlock()

        PatchgramPremiumManager.shared.requestRegistrationDate(userId: userId) { [weak self] outcome in
            guard let self else {
                return
            }
            var value: PatchgramRegistrationDate?
            if case let .resolved(month, year, accuracyPercent) = outcome {
                let candidate = PatchgramRegistrationDate(month: month, year: year, accuracyPercent: accuracyPercent)
                value = candidate.isValid ? candidate : nil
            }
            self.lock.lock()
            self.inFlight.remove(userId)
            if let value {
                self.storeLocked(userId: userId, value: value)
            } else if case .unavailable = outcome {
                // Throttled, offline, or no active subscription: leave the id
                // untracked so the next profile open tries again.
            } else {
                // The backend has no date for this account. Remember that for the
                // process lifetime; a relaunch retries, and the backend keeps its own
                // longer negative-cache window anyway.
                self.unresolved.insert(userId)
            }
            self.lock.unlock()
            if value != nil {
                self.updatedPipe.putNext(userId)
            }
        }
    }

    private func loadCacheIfNeededLocked() {
        guard !self.didLoadCache else {
            return
        }
        self.didLoadCache = true
        guard let data = UserDefaults.standard.data(forKey: PatchgramRegistrationDateStore.cacheDefaultsKey),
              let stored = try? JSONDecoder().decode([StoredEntry].self, from: data) else {
            return
        }
        for entry in stored where entry.value.isValid {
            if self.cache.updateValue(entry.value, forKey: entry.userId) == nil {
                self.cacheOrder.append(entry.userId)
            }
        }
    }

    private func storeLocked(userId: Int64, value: PatchgramRegistrationDate) {
        if self.cache.updateValue(value, forKey: userId) == nil {
            self.cacheOrder.append(userId)
        }
        while self.cacheOrder.count > PatchgramRegistrationDateStore.maxCachedEntries {
            let evicted = self.cacheOrder.removeFirst()
            self.cache.removeValue(forKey: evicted)
        }
        let entries = self.cacheOrder.compactMap { id -> StoredEntry? in
            guard let value = self.cache[id] else {
                return nil
            }
            return StoredEntry(userId: id, value: value)
        }
        guard let data = try? JSONEncoder().encode(entries) else {
            return
        }
        UserDefaults.standard.set(data, forKey: PatchgramRegistrationDateStore.cacheDefaultsKey)
    }

    private struct StoredEntry: Codable {
        let userId: Int64
        let value: PatchgramRegistrationDate
    }
}
