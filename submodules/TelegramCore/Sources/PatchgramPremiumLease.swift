import Foundation
import CryptoKit
import Darwin

/// Sleep-inclusive time, independent of changes to the device's calendar clock.
public enum PatchgramPremiumLeaseClock {
    public static var now: Double {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(mach_continuous_time()) * Double(info.numer) / Double(info.denom) / 1_000_000_000
    }

    /// Calendar time, for the subscription's end date, which outlives reboots. The user can move it,
    /// so it is only ever read through `PatchgramPremiumOfflineGrant.remaining`, never backwards.
    public static var wallNow: Double {
        return Date().timeIntervalSince1970
    }

    public static var bootIdentity: String? {
        return self.bootIdentity(readBootTime: {
            var value = timeval()
            var size = MemoryLayout<timeval>.size
            guard sysctlbyname("kern.boottime", &value, &size, nil, 0) == 0 else { return nil }
            return (Int64(value.tv_sec), Int64(value.tv_usec))
        })
    }

    // kern.bootsessionuuid is unavailable to apps on iOS 18+. Wall-derived boot time
    // is only an additional conservative check; shared leases also require a kernel marker.
    static func bootIdentity(readBootTime: () -> (Int64, Int64)?) -> String? {
        guard let (seconds, microseconds) = readBootTime(), seconds > 0,
              microseconds >= 0, microseconds < 1_000_000 else { return nil }
        return "boottime:\(seconds):\(microseconds)"
    }

    public static func deadline(requestStartedAt: Double, issuedAt: Double, expiresAt: Double, now: Double) -> Double? {
        guard requestStartedAt.isFinite, requestStartedAt >= 0, now.isFinite, now >= requestStartedAt,
              issuedAt.isFinite, expiresAt.isFinite, expiresAt > issuedAt else { return nil }
        let deadline = requestStartedAt + min(120, expiresAt - issuedAt)
        return deadline.isFinite && now < deadline ? deadline : nil
    }
}

/// The public trust anchor is shared by the app and extensions. It is never loaded from cache.
public enum PatchgramPremiumTrust {
    /// Ed25519 public key the backend signs Premium responses with (raw 32 bytes, base64), from the
    /// build configuration's "patchgram" object.
    public static let rootPublicKey: Data = Data(base64Encoded: PatchgramBuildConfiguration.premiumRootPublicKey) ?? Data()
}

/// Original server evidence plus an authenticated local request anchor. Reading never renews it.
@usableFromInline struct PatchgramPremiumLease: Codable {
    let responseData: Data
    let requestId: String
    let method: String
    let path: String
    let sessionId: String
    @usableFromInline let requestStartedAt: Double
    let deadline: Double
    let bootIdentity: String

    private struct Response: Decodable {
        let requestId: String
        let payload: String
        let signature: String
    }
    fileprivate struct Payload: Decodable {
        struct Premium: Decodable {
            let active: Bool
            let expiresAt: String?
        }
        let token: String
        let premium: Premium
        let status: String?
        let challengeId: String?
    }
    fileprivate struct Claims: Decodable {
        let iss: String
        let sub: String
        let deviceSessionId: String
        let iat: Double
        let exp: Double
    }

    /// The server-signed answer of a refresh or a bound activation poll for an active
    /// subscription: signature, request binding, token claims and path all checked. Carries no
    /// time limit of its own; the lease and the offline grant each apply theirs.
    fileprivate static func verifiedAnswer(responseData: Data, requestId: String, method: String, path: String, sessionId: String?, rootPublicKey: Data) -> (payload: Payload, claims: Claims)? {
        guard method == "POST",
              let response = try? JSONDecoder().decode(Response.self, from: responseData), response.requestId == requestId,
              let signature = Data(base64Encoded: response.signature),
              let root = try? Curve25519.Signing.PublicKey(rawRepresentation: rootPublicKey),
              root.isValidSignature(signature, for: Data([PatchgramConst.Premium.responseTag, method, path, requestId, response.payload].joined(separator: "\n").utf8)),
              let payload = try? JSONDecoder().decode(Payload.self, from: Data(response.payload.utf8)), payload.premium.active else { return nil }
        let parts = payload.token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, !parts[2].isEmpty, parts[2] != "unsigned" else { return nil }
        var encoded = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while encoded.count % 4 != 0 { encoded.append("=") }
        guard let data = Data(base64Encoded: encoded), let claims = try? JSONDecoder().decode(Claims.self, from: data),
              claims.iss == "patchgram", let userId = Int64(claims.sub), userId > 0,
              !claims.deviceSessionId.isEmpty, sessionId == nil || claims.deviceSessionId == sessionId else { return nil }
        if path != PatchgramConst.Premium.sessionPathPrefix + claims.deviceSessionId + "/refresh" {
            guard let challengeId = payload.challengeId, !challengeId.isEmpty, payload.status == "bound",
                  path == PatchgramConst.Premium.challengePathPrefix + challengeId + "/poll" else { return nil }
        }
        return (payload, claims)
    }

    static func verified(responseData: Data, requestId: String, method: String, path: String, sessionId: String?, requestStartedAt: Double, now: Double, bootIdentity: String, rootPublicKey: Data = PatchgramPremiumTrust.rootPublicKey) -> PatchgramPremiumLease? {
        guard !bootIdentity.isEmpty,
              let answer = Self.verifiedAnswer(responseData: responseData, requestId: requestId, method: method, path: path, sessionId: sessionId, rootPublicKey: rootPublicKey),
              let deadline = PatchgramPremiumLeaseClock.deadline(requestStartedAt: requestStartedAt, issuedAt: answer.claims.iat, expiresAt: answer.claims.exp, now: now) else { return nil }
        let claims = answer.claims
        return PatchgramPremiumLease(responseData: responseData, requestId: requestId, method: method, path: path, sessionId: claims.deviceSessionId, requestStartedAt: requestStartedAt, deadline: deadline, bootIdentity: bootIdentity)
    }

    @inline(__always) func isValid(now: Double, bootIdentity: String, rootPublicKey: Data = PatchgramPremiumTrust.rootPublicKey) -> Bool {
        guard self.bootIdentity == bootIdentity,
              let verified = Self.verified(responseData: responseData, requestId: requestId, method: method, path: path, sessionId: sessionId, requestStartedAt: requestStartedAt, now: now, bootIdentity: bootIdentity, rootPublicKey: rootPublicKey) else { return false }
        return verified.deadline == self.deadline
    }
}

/// Premium kept on this device until the subscription's end date, so that it survives losing the
/// backend, cold launches and reboots — unlike the lease, which lives for minutes and only within
/// one boot. It is the same server-signed response the lease was accepted from, saved sealed in the
/// app group and verified again whenever it is read. The periodic refresh keeps re-checking the
/// subscription and replaces it; a signed answer that the session or subscription is gone deletes it
/// (`PatchgramRuntime.clearPremiumAccess`), and the saved end date stops it with no network at all.
@usableFromInline struct PatchgramPremiumOfflineGrant: Codable {
    let responseData: Data
    let requestId: String
    let method: String
    let path: String
    let sessionId: String
    /// Calendar seconds, from the signed token: the server's clock when it was issued.
    let issuedAt: Double
    /// Calendar seconds, from the signed payload: the end of the paid subscription.
    let subscriptionExpiresAt: Double

    static func verified(responseData: Data, requestId: String, method: String, path: String, sessionId: String?, rootPublicKey: Data = PatchgramPremiumTrust.rootPublicKey) -> PatchgramPremiumOfflineGrant? {
        guard let answer = PatchgramPremiumLease.verifiedAnswer(responseData: responseData, requestId: requestId, method: method, path: path, sessionId: sessionId, rootPublicKey: rootPublicKey),
              let expiresString = answer.payload.premium.expiresAt, let expiresAt = Self.date(expiresString),
              answer.claims.iat.isFinite, expiresAt > answer.claims.iat else { return nil }
        return PatchgramPremiumOfflineGrant(responseData: responseData, requestId: requestId, method: method, path: path, sessionId: answer.claims.deviceSessionId, issuedAt: answer.claims.iat, subscriptionExpiresAt: expiresAt)
    }

    /// A stored grant counts only if its signed response still says exactly what it was saved with.
    func reverified(rootPublicKey: Data) -> Bool {
        guard let fresh = Self.verified(responseData: self.responseData, requestId: self.requestId, method: self.method, path: self.path, sessionId: self.sessionId, rootPublicKey: rootPublicKey) else { return false }
        return fresh.subscriptionExpiresAt == self.subscriptionExpiresAt && fresh.issuedAt == self.issuedAt
    }

    /// Seconds of subscription left. Calendar time never counts as earlier than the latest time
    /// this device has already seen (`highWater`) or than the server's signing time, so setting the
    /// clock back does not buy more Premium.
    func remaining(wallNow: Double, highWater: Double) -> Double? {
        guard wallNow.isFinite else { return nil }
        let effectiveNow = max(wallNow, highWater.isFinite ? highWater : 0, self.issuedAt)
        let remaining = self.subscriptionExpiresAt - effectiveNow
        return remaining > 0 ? remaining : nil
    }

    private static func date(_ value: String) -> Double? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date.timeIntervalSince1970 }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)?.timeIntervalSince1970
    }
}

// Named POSIX semaphores exist only in the kernel, survive app suspension without holding
// file locks, and disappear at reboot. Never create a persisted name while reading a lease.
enum PatchgramPremiumBootMarker {
    static func create(appGroupIdentifier: String) -> String? {
        guard !appGroupIdentifier.isEmpty, appGroupIdentifier.utf8.count + 12 <= 30 else { return nil }
        for _ in 0..<3 {
            let random = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0.prefix(8)) }
            let suffix = random.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
            let name = appGroupIdentifier + "/" + suffix
            let handle = sem_open(name, O_CREAT | O_EXCL, S_IRUSR | S_IWUSR, 0)
            if handle != SEM_FAILED {
                sem_close(handle)
                return name
            }
            if errno != EEXIST { return nil }
        }
        return nil
    }

    static func exists(_ name: String, appGroupIdentifier: String) -> Bool {
        guard name.hasPrefix(appGroupIdentifier + "/"), name.utf8.count <= 30,
              !appGroupIdentifier.isEmpty else { return false }
        let handle = sem_open(name, 0)
        guard handle != SEM_FAILED else { return false }
        sem_close(handle)
        return true
    }

    static func remove(_ name: String) {
        sem_unlink(name)
    }
}

/// What this process last did to the shared evidence: `isComplete` only after a confirmed revocation of both the lease and
/// the saved subscription, with nothing saved since. Everything that did not verifiably reach the disk leaves it false.
enum PatchgramPremiumRevocationRecord {
    private static let lock = NSLock()
    private static var leaseRevoked = false
    private static var offlineGrantRemoved = false

    static func noteLease(revoked: Bool) {
        self.lock.lock()
        self.leaseRevoked = revoked
        self.lock.unlock()
    }

    static func noteOfflineGrant(removed: Bool) {
        self.lock.lock()
        self.offlineGrantRemoved = removed
        self.lock.unlock()
    }

    static var isComplete: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.leaseRevoked && self.offlineGrantRemoved
    }
}

/// The existing protected app-group database key authenticates local timing metadata. The
/// server signature remains mandatory. Cross-process locking prevents an in-flight old request
/// from overwriting a revocation. A missing/corrupt file authorizes nothing.
final class PatchgramPremiumLeaseStore {
    private struct State: Codable { var bootIdentity: String; var revokedAt: Double; var lease: PatchgramPremiumLease?; var bootMarkerName: String? = nil }
    private struct Sealed: Codable { let payload: Data; let mac: Data }
    private struct OfflineState: Codable { var grant: PatchgramPremiumOfflineGrant?; var wallClockHighWater: Double }
    private let url: URL
    private let offlineURL: URL
    private let revocationURL: URL
    private let lockPath: String
    private let key: SymmetricKey
    private let rootPublicKey: Data
    private let appGroupIdentifier: String
    private let readData: (URL) throws -> Data
    private var bootMarkerName: String?
    private var hasBegunSession = false
    private var locallyVerifiedRequestId: String?
    private var verifiedSnapshotMarkerName: String?
    private let readCacheLock = NSLock()
    private var verifiedSnapshotData: Data?
    private var verifiedSnapshotLease: PatchgramPremiumLease?
    private var offlineSnapshotData: Data?
    private var offlineSnapshot: (grant: PatchgramPremiumOfflineGrant, highWater: Double)?
    private var persistedHighWater: Double = 0

    init(rootPath: String, authenticationKey: Data, appGroupIdentifier: String, rootPublicKey: Data = PatchgramPremiumTrust.rootPublicKey, readData: @escaping (URL) throws -> Data = { try Data(contentsOf: $0) }) {
        self.url = URL(fileURLWithPath: rootPath).appendingPathComponent(PatchgramConst.Premium.leaseFileName)
        self.offlineURL = URL(fileURLWithPath: rootPath).appendingPathComponent(PatchgramConst.Premium.leaseFileName + "-offline")
        self.revocationURL = URL(fileURLWithPath: rootPath).appendingPathComponent(PatchgramConst.Premium.revocationFileName)
        self.lockPath = rootPath + PatchgramConst.Premium.lockFileName
        self.key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: authenticationKey), salt: Data(), info: Data(PatchgramConst.Premium.sharedLeaseInfo.utf8), outputByteCount: 32)
        self.rootPublicKey = rootPublicKey
        self.appGroupIdentifier = appGroupIdentifier
        self.readData = readData
    }

    deinit {
        self.endSession()
    }

    func endSession() {
        if let name = self.bootMarkerName { PatchgramPremiumBootMarker.remove(name) }
        self.bootMarkerName = nil
        self.hasBegunSession = false
        self.locallyVerifiedRequestId = nil
    }

    /// Main-process bootstrap. Revocation must land before any fresh kernel marker exists.
    /// A sandbox/name-limit failure allows only newly verified process-local grants.
    func beginSession(now: Double, bootIdentity: String) -> Bool {
        let oldMarker = self.read()?.bootMarkerName
        guard self.revoke(now: now, bootIdentity: bootIdentity) else { return false }
        if let oldMarker, oldMarker.hasPrefix(self.appGroupIdentifier + "/") {
            PatchgramPremiumBootMarker.remove(oldMarker)
        }
        if let name = self.bootMarkerName { PatchgramPremiumBootMarker.remove(name) }
        self.bootMarkerName = PatchgramPremiumBootMarker.create(appGroupIdentifier: self.appGroupIdentifier)
        self.hasBegunSession = true
        self.locallyVerifiedRequestId = nil
        // Record even an unused fresh marker, so the next cold launch can unlink it
        // after an unclean process death before the first network confirmation.
        if !self.write(State(bootIdentity: bootIdentity, revokedAt: now, lease: nil, bootMarkerName: self.bootMarkerName)) {
            if let name = self.bootMarkerName { PatchgramPremiumBootMarker.remove(name) }
            self.bootMarkerName = nil
        }
        return true
    }

    private func canUseMarker(_ name: String?, requestId: String) -> Bool {
        if let name { return PatchgramPremiumBootMarker.exists(name, appGroupIdentifier: self.appGroupIdentifier) }
        // This memory-only evidence cannot survive a cold launch/reboot. Never permit it
        // for an extension/read-only store or resurrect it from a cached JSON record.
        return self.hasBegunSession && self.bootMarkerName == nil && self.locallyVerifiedRequestId == requestId
    }

    private func locked<T>(_ action: () -> T?) -> T? {
        // The lock file lives in the app group container: if the app is suspended while it holds
        // the lock (an atomic write's fsync can take a while), RunningBoard kills it with 0xdead10cc.
        // The main app keeps itself running for the length of the lock, and skips the write when
        // the system grants no background time; the lease is simply refreshed again later.
        var endBackgroundAssertion: (() -> Void)?
        if let beginBackgroundAssertion = PatchgramRuntime.premiumLeaseBackgroundAssertion {
            guard let end = beginBackgroundAssertion(PatchgramConst.Premium.backgroundAssertionName) else { return nil }
            endBackgroundAssertion = end
        }
        defer { endBackgroundAssertion?() }
        let descriptor = open(self.lockPath, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { return nil }
        defer { flock(descriptor, LOCK_UN) }
        return action()
    }

    private func read(from url: URL? = nil) -> State? {
        guard let data = try? self.readData(url ?? self.url), data.count < 128 * 1024,
              let sealed = try? JSONDecoder().decode(Sealed.self, from: data),
              HMAC<SHA256>.isValidAuthenticationCode(sealed.mac, authenticating: sealed.payload, using: self.key) else { return nil }
        return try? JSONDecoder().decode(State.self, from: sealed.payload)
    }

    private func write(_ state: State, to url: URL? = nil) -> Bool {
        do {
            let payload = try JSONEncoder().encode(state)
            let sealed = Sealed(payload: payload, mac: Data(HMAC<SHA256>.authenticationCode(for: payload, using: self.key)))
            try JSONEncoder().encode(sealed).write(to: url ?? self.url, options: .atomic)
            return true
        } catch { return false }
    }

    private func revokedAt(bootIdentity: String) -> Double? {
        guard FileManager.default.fileExists(atPath: self.revocationURL.path) else { return -1 }
        guard let marker = self.read(from: self.revocationURL), marker.revokedAt.isFinite else { return nil }
        return marker.bootIdentity == bootIdentity ? marker.revokedAt : -1
    }

    @discardableResult func revoke(now: Double, bootIdentity: String) -> Bool {
        // Independent tombstone: a writer already past its validation cannot erase a
        // concurrent revocation by renaming its old snapshot after this point.
        let marker = State(bootIdentity: bootIdentity, revokedAt: now, lease: nil, bootMarkerName: self.bootMarkerName ?? self.read()?.bootMarkerName)
        guard self.write(marker, to: self.revocationURL) else {
            PatchgramPremiumRevocationRecord.noteLease(revoked: false)
            return false
        }
        let _ = self.locked { self.write(marker) }
        PatchgramPremiumRevocationRecord.noteLease(revoked: true)
        return true
    }

    func save(_ lease: PatchgramPremiumLease, now: Double, bootIdentity: String) -> Bool {
        PatchgramPremiumRevocationRecord.noteLease(revoked: false)
        return self.locked {
            guard self.hasBegunSession, lease.isValid(now: now, bootIdentity: bootIdentity, rootPublicKey: self.rootPublicKey),
                  let revokedAt = self.revokedAt(bootIdentity: bootIdentity), lease.requestStartedAt > revokedAt else { return false }
            let state = self.read()
            if let state, state.bootIdentity == bootIdentity {
                guard lease.requestStartedAt > state.revokedAt,
                      lease.requestId != state.lease?.requestId,
                      lease.requestStartedAt > (state.lease?.requestStartedAt ?? -1) else { return false }
            }
            guard self.write(State(bootIdentity: bootIdentity, revokedAt: state?.bootIdentity == bootIdentity ? (state?.revokedAt ?? -1) : -1, lease: lease, bootMarkerName: self.bootMarkerName)) else { return false }
            self.locallyVerifiedRequestId = lease.requestId
            return true
        } ?? false
    }

    func load(now: Double, bootIdentity: String) -> PatchgramPremiumLease? {
        // Atomic replacement makes each snapshot complete. Readers never take the process
        // lock: an extension suspended during a write cannot stall message/UI gates.
        guard let revokedAt = self.revokedAt(bootIdentity: bootIdentity),
              let data = try? self.readData(self.url), data.count < 128 * 1024 else { return nil }
        self.readCacheLock.lock()
        defer { self.readCacheLock.unlock() }
        if self.verifiedSnapshotData == data, let lease = self.verifiedSnapshotLease {
            return self.canUseMarker(self.verifiedSnapshotMarkerName, requestId: lease.requestId) && lease.requestStartedAt > revokedAt && lease.bootIdentity == bootIdentity && now.isFinite && now >= lease.requestStartedAt && now < lease.deadline ? lease : nil
        }
        self.verifiedSnapshotData = nil
        self.verifiedSnapshotLease = nil
        guard let sealed = try? JSONDecoder().decode(Sealed.self, from: data),
              HMAC<SHA256>.isValidAuthenticationCode(sealed.mac, authenticating: sealed.payload, using: self.key),
              let state = try? JSONDecoder().decode(State.self, from: sealed.payload),
              state.bootIdentity == bootIdentity, let lease = state.lease,
              self.canUseMarker(state.bootMarkerName, requestId: lease.requestId),
              lease.requestStartedAt > max(state.revokedAt, revokedAt),
              lease.isValid(now: now, bootIdentity: bootIdentity, rootPublicKey: self.rootPublicKey) else { return nil }
        self.verifiedSnapshotData = data
        self.verifiedSnapshotLease = lease
        self.verifiedSnapshotMarkerName = state.bootMarkerName
        return lease
    }
}

extension PatchgramPremiumLeaseStore {
    private func sealed(_ value: OfflineState) -> Data? {
        guard let payload = try? JSONEncoder().encode(value) else { return nil }
        return try? JSONEncoder().encode(Sealed(payload: payload, mac: Data(HMAC<SHA256>.authenticationCode(for: payload, using: self.key))))
    }

    private func unsealedOffline(_ data: Data) -> OfflineState? {
        guard data.count < 128 * 1024, let sealed = try? JSONDecoder().decode(Sealed.self, from: data),
              HMAC<SHA256>.isValidAuthenticationCode(sealed.mac, authenticating: sealed.payload, using: self.key) else { return nil }
        return try? JSONDecoder().decode(OfflineState.self, from: sealed.payload)
    }

    /// Main process only. Keeps the device's highest calendar time seen, whatever the grant.
    func saveOfflineGrant(_ grant: PatchgramPremiumOfflineGrant, wallNow: Double) -> Bool {
        PatchgramPremiumRevocationRecord.noteOfflineGrant(removed: false)
        return self.locked {
            guard self.hasBegunSession, grant.reverified(rootPublicKey: self.rootPublicKey) else { return false }
            let previous = (try? self.readData(self.offlineURL)).flatMap(self.unsealedOffline)
            let highWater = max(previous?.wallClockHighWater ?? 0, wallNow.isFinite ? wallNow : 0)
            guard let data = self.sealed(OfflineState(grant: grant, wallClockHighWater: highWater)),
                  (try? data.write(to: self.offlineURL, options: .atomic)) != nil else { return false }
            self.persistedHighWater = highWater
            return true
        } ?? false
    }

    /// Never waits on the lock: a revocation must land even while a write is stuck.
    func removeOfflineGrant() {
        try? FileManager.default.removeItem(at: self.offlineURL)
        PatchgramPremiumRevocationRecord.noteOfflineGrant(removed: !FileManager.default.fileExists(atPath: self.offlineURL.path))
        self.readCacheLock.lock()
        self.offlineSnapshotData = nil
        self.offlineSnapshot = nil
        self.readCacheLock.unlock()
    }

    /// The saved grant and the highest calendar time recorded with it. Lock-free, like `load`.
    func loadOfflineGrant() -> (grant: PatchgramPremiumOfflineGrant, highWater: Double)? {
        guard let data = try? self.readData(self.offlineURL) else { return nil }
        self.readCacheLock.lock()
        defer { self.readCacheLock.unlock() }
        if self.offlineSnapshotData == data, let snapshot = self.offlineSnapshot {
            return snapshot
        }
        self.offlineSnapshotData = nil
        self.offlineSnapshot = nil
        guard let state = self.unsealedOffline(data), let grant = state.grant,
              grant.reverified(rootPublicKey: self.rootPublicKey) else { return nil }
        let snapshot = (grant, state.wallClockHighWater)
        self.offlineSnapshotData = data
        self.offlineSnapshot = snapshot
        return snapshot
    }

    /// Main process only, and at most every few minutes: moves the recorded calendar high-water
    /// mark forward, so a clock set back after it cannot reopen an expired subscription.
    func noteWallClock(_ wallNow: Double) {
        guard self.hasBegunSession, wallNow.isFinite, wallNow > self.persistedHighWater + 300 else { return }
        let _ = self.locked { () -> Bool? in
            guard let data = try? self.readData(self.offlineURL), let state = self.unsealedOffline(data), state.grant != nil else {
                self.persistedHighWater = wallNow
                return nil
            }
            let highWater = max(state.wallClockHighWater, wallNow)
            if let sealed = self.sealed(OfflineState(grant: state.grant, wallClockHighWater: highWater)),
               (try? sealed.write(to: self.offlineURL, options: .atomic)) != nil {
                self.persistedHighWater = highWater
            }
            return true
        }
    }
}

public extension PatchgramRuntime {
    /// Set once at launch by the main app (TelegramCore cannot reach `UIApplication`): begins a
    /// background task named by the argument and returns the closure that ends it, or nil when the
    /// system grants no background time. Extensions leave it nil.
    static var premiumLeaseBackgroundAssertion: ((String) -> (() -> Void)?)?

    /// Whether the last full revocation (`clearPremiumAccess` without keeping the saved subscription) is confirmed on disk
    /// and nothing was saved after it. False until this process has revoked once, and without a lease store.
    static var premiumRevocationIsPersisted: Bool {
        return PatchgramPremiumRevocationRecord.isComplete
    }
}
