import CryptoKit
import Foundation
import SwiftSignalKit

public struct PatchgramGiftTwoStepScope: OptionSet, Hashable {
    public let rawValue: Int32

    public init(rawValue: Int32) {
        self.rawValue = rawValue
    }

    public static let purchases = PatchgramGiftTwoStepScope(rawValue: 1 << 0)
    public static let sending = PatchgramGiftTwoStepScope(rawValue: 1 << 1)
    public static let transfers = PatchgramGiftTwoStepScope(rawValue: 1 << 2)
    public static let salesAndOffers = PatchgramGiftTwoStepScope(rawValue: 1 << 3)
    public static let upgradesAndConversions = PatchgramGiftTwoStepScope(rawValue: 1 << 4)
    public static let auctionsAndCrafting = PatchgramGiftTwoStepScope(rawValue: 1 << 5)
    public static let profileChanges = PatchgramGiftTwoStepScope(rawValue: 1 << 6)
    public static let gridSending = PatchgramGiftTwoStepScope(rawValue: 1 << 7)

    public static let all: PatchgramGiftTwoStepScope = [
        .purchases,
        .sending,
        .transfers,
        .salesAndOffers,
        .upgradesAndConversions,
        .auctionsAndCrafting,
        .profileChanges,
        .gridSending
    ]
}

// Patchgram runtime feature flags.
//
// TelegramCore is the network layer and is shared with Telegram-Mac, so it must
// not import the UI or preferences modules. The Patchgram feature toggles that
// need to influence outgoing MTProto traffic (never appear online, do not send
// read receipts, do not broadcast the typing status) are therefore mirrored here
// as plain process-global booleans. The UI layer (`SharedAccountContext`) owns the
// persisted `PatchgramSettings` and pushes the resolved values into this holder at
// startup and whenever the settings change.
//
// These are read from background network queues and written from the main queue.
// Bool reads/writes are atomic on the platforms we target and the flags are only
// ever a hint that gates a request, so a plain static is sufficient — a stale read
// during the brief window of a toggle change is harmless (the user is asked to
// relaunch after changing them anyway).
/// Patchgram "Lowercase mode", for text that is written into the source rather than looked up in a
/// catalogue — the rows and menu entries this fork adds. Everything localized is answered where the
/// catalogue is read; this is for everything else, and it lives here because every module can reach
/// TelegramCore.
///
/// The whole string, not just its first letter: a title is capitalised word by word ("Peer ID"), and
/// lowering only the first of them reads as a typo rather than as a choice.
public func patchgramLowercased(_ string: String) -> String {
    guard PatchgramRuntime.lowercaseInterface, !string.isEmpty else {
        return string
    }
    return string.lowercased()
}

public final class PatchgramRuntime {
    public static var emojiTabFirst = false
    public static var standardEmojisFirst = false

    // Marks a notification the service extension wanted to show nothing for: a read receipt, a
    // deletion, read reactions, viewed stories. Suppressing those outright needs
    // `com.apple.developer.usernotifications.filtering`, which this build does not have, so they
    // are delivered blank and silent and swept away instead — by the extension on its next run and
    // by the app when it comes to the foreground. See NotificationContent.generate().
    public static let hiddenNotificationUserInfoKey = PatchgramNotificationCleanup.markerKey

    // The system call UI is back on. It was switched off while push notifications did not reach this
    // build at all, on the reading that the integration needed an entitlement we do not have --
    // CallKit itself needs none. The one that is missing, `pushkit.unrestricted-voip`, is required
    // for the opposite case: it exempts an app from reporting every VoIP push to CallKit. Without
    // it, a VoIP push that the app does not report as a call gets the app terminated, and repeated
    // offences stop VoIP pushes being delivered at all -- so leaving the integration off is the
    // riskier of the two states, not the safer one.
    //
    // Flip to `true` to take calls back out of the system UI: it also hides the switch, so a stored
    // `true` cannot bring the integration back behind it.
    public static let disableCallKitIntegration = false

    // Patchgram does not expose Telegram's App Store purchase flows. Existing Stars balances,
    // Premium entitlements, gift-code activation and prepaid giveaways remain usable.
    public static let disableTelegramPurchases = true

    public enum PremiumFeature: String, Codable, Hashable, CaseIterable {
        case extended
        case accounts
        case calls
        case export
        case ads
        case protectedContent
    }

    @usableFromInline static let premiumLock = NSLock()
    // Storage/signature work is serialized separately. UI and message flags only acquire
    // premiumLock, which must never be held while reading or writing shared files.
    private static let premiumUpdateLock = NSLock()
    private static let premiumNotificationQueue = DispatchQueue(label: "org.patchgram.premium-expiry", qos: .userInitiated)
    @usableFromInline static var premiumLease: PatchgramPremiumLease?
    // The subscription kept until its end date (PatchgramPremiumOfflineGrant), with that end
    // converted to the continuous clock when it was loaded into this process.
    @usableFromInline static var premiumOfflineGrant: (grant: PatchgramPremiumOfflineGrant, deadline: Double)?
    static var premiumWallClockNow: () -> Double = { PatchgramPremiumLeaseClock.wallNow }
    private static var premiumLeaseStore: PatchgramPremiumLeaseStore?
    private static var premiumLeaseTimer: DispatchSourceTimer?
    private static var premiumRevokedAt: Double = -1
    private static let premiumAccessPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    private static let premiumLeaseDeadlinePromise = ValuePromise<Double?>(nil, ignoreRepeated: true)

    /// Native audio receives each renewal's fixed deadline, including active-to-active renewals.
    public static var premiumLeaseDeadlineSignal: Signal<Double?, NoError> {
        return self.premiumLeaseDeadlinePromise.get()
    }

    /// Re-evaluate and cancel ongoing paid work when effective access expires or is revoked.
    public static var premiumAccessSignal: Signal<Bool, NoError> {
        return self.premiumAccessPromise.get()
    }
    private static var premiumBootIdentity: String? { PatchgramPremiumLeaseClock.bootIdentity }
    // The runtime tests inject a deterministic clock through this seam.
    static var premiumClockNow: () -> Double = { PatchgramPremiumLeaseClock.now }

    public static func entFeatureBit(_ feature: PremiumFeature) -> UInt64 {
        switch feature {
        case .extended: return UInt64(1) << 0
        case .accounts: return UInt64(1) << 1
        case .calls: return UInt64(1) << 2
        case .export: return UInt64(1) << 3
        case .ads: return UInt64(1) << 4
        case .protectedContent: return UInt64(1) << 5
        }
    }

    /// Records the verified lease (or nil). Every paid feature is granted while it is current.
    private static func storeEntitlementLocked(_ lease: PatchgramPremiumLease?) {
        self.premiumLease = lease
    }

    /// Whether `feature` is paid for right now: a verified lease that is still current, or the
    /// saved subscription before its end date.
    static func activeLocked(_ feature: PremiumFeature, now: Double) -> Bool {
        return self.effectiveDeadlineLocked(now: now) != nil
    }

    /// The continuous-clock time access ends at, from whichever evidence reaches further.
    static func effectiveDeadlineLocked(now: Double) -> Double? {
        var deadline: Double?
        if let lease = self.premiumLease, now >= lease.requestStartedAt, now < lease.deadline {
            deadline = lease.deadline
        }
        if let offline = self.premiumOfflineGrant, now < offline.deadline {
            deadline = max(deadline ?? offline.deadline, offline.deadline)
        }
        return deadline
    }

    /// Loads the saved subscription into this process. Its end is fixed on the continuous clock
    /// the first time it is seen, and only ever moves earlier for the same response, so changing the
    /// calendar while the app runs changes nothing.
    private static func offlineGrantLocked(from snapshot: (grant: PatchgramPremiumOfflineGrant, highWater: Double)?, now: Double) -> (grant: PatchgramPremiumOfflineGrant, deadline: Double)? {
        guard let snapshot, let remaining = snapshot.grant.remaining(wallNow: self.premiumWallClockNow(), highWater: snapshot.highWater) else { return nil }
        var deadline = now + remaining
        if let current = self.premiumOfflineGrant, current.grant.requestId == snapshot.grant.requestId {
            deadline = min(deadline, current.deadline)
        }
        return (snapshot.grant, deadline)
    }

    /// The device session the saved subscription belongs to, while it still grants access.
    public static var premiumOfflineGrantSessionId: String? {
        self.premiumLock.lock()
        defer { self.premiumLock.unlock() }
        guard let offline = self.premiumOfflineGrant, self.premiumClockNow() < offline.deadline else { return nil }
        return offline.grant.sessionId
    }

    /// The saved end of the subscription (calendar seconds), while it still grants access.
    public static var premiumOfflineGrantExpiresAt: Double? {
        self.premiumLock.lock()
        defer { self.premiumLock.unlock() }
        guard let offline = self.premiumOfflineGrant, self.premiumClockNow() < offline.deadline else { return nil }
        return offline.grant.subscriptionExpiresAt
    }


    /// Configure before processing any account updates. A main-app cold launch revokes cached
    /// access; extensions may consume only the authenticated, still-current shared evidence.
    public static func configurePremiumLeaseStore(rootPath: String, authenticationKey: Data, appGroupIdentifier: String, allowCachedLease: Bool) {
        self.configurePremiumLeaseStore(store: authenticationKey.count == 32 ? PatchgramPremiumLeaseStore(rootPath: rootPath, authenticationKey: authenticationKey, appGroupIdentifier: appGroupIdentifier, rootPublicKey: PatchgramPremiumTrust.rootPublicKey) : nil, allowCachedLease: allowCachedLease, authenticationKey: authenticationKey)
    }

    // Module-internal dependency seam for deterministic runtime tests. Consumer APIs always
    // construct a store with the pinned root and use the real continuous clock above.
    static func configurePremiumLeaseStore(store: PatchgramPremiumLeaseStore?, allowCachedLease: Bool, clock: @escaping () -> Double = { PatchgramPremiumLeaseClock.now }, authenticationKey: Data = Data()) {
        self.premiumUpdateLock.lock()
        self.premiumLock.lock()
        self.premiumClockNow = clock
        self.premiumLeaseStore = store
        self.storeEntitlementLocked(nil)
        if self.premiumLeaseTimer == nil {
            let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInitiated))
            // Use uptime scheduling so calendar rollback cannot postpone notifications.
            // Shared revocation is checked off the UI thread. Every gate independently
            // enforces the signed lease's fixed continuous-time deadline, including sleep.
            timer.schedule(deadline: .now(), repeating: .milliseconds(250))
            timer.setEventHandler { self.revalidatePremiumLease() }
            self.premiumLeaseTimer = timer
            timer.resume()
        }
        self.premiumLock.unlock()
        if !allowCachedLease {
            self.premiumLock.lock()
            let now = self.premiumClockNow()
            self.premiumRevokedAt = now
            self.premiumLock.unlock()
            if let bootIdentity = self.premiumBootIdentity {
                let _ = store?.beginSession(now: now, bootIdentity: bootIdentity)
            }
        }
        self.premiumUpdateLock.unlock()
        // A cold launch revokes the lease, never the saved subscription: it is what keeps Premium
        // available without the backend, so both the app and the extensions load it here.
        self.revalidatePremiumLease()
        self.publishPremiumChange()
    }

    /// Accept a fresh response only with the pinned server signature and a bounded request anchor.
    @discardableResult public static func applyVerifiedPremiumLease(responseData: Data, requestId: String, method: String, path: String, sessionId: String?, requestStartedAt: Double) -> Bool {
        self.premiumUpdateLock.lock()
        defer { self.premiumUpdateLock.unlock() }
        let now = self.premiumClockNow()
        guard let bootIdentity = self.premiumBootIdentity,
              let lease = PatchgramPremiumLease.verified(responseData: responseData, requestId: requestId, method: method, path: path, sessionId: sessionId, requestStartedAt: requestStartedAt, now: now, bootIdentity: bootIdentity, rootPublicKey: PatchgramPremiumTrust.rootPublicKey) else { return false }
        self.premiumLock.lock()
        let mayApply = requestStartedAt > self.premiumRevokedAt && requestStartedAt > (self.premiumLease?.requestStartedAt ?? -1)
        let store = self.premiumLeaseStore
        self.premiumLock.unlock()
        guard mayApply, let store, store.save(lease, now: now, bootIdentity: bootIdentity) else { return false }
        // The same signed answer, kept until the subscription's end for when the backend is gone.
        let wallNow = self.premiumWallClockNow()
        let grant = PatchgramPremiumOfflineGrant.verified(responseData: responseData, requestId: requestId, method: method, path: path, sessionId: sessionId, rootPublicKey: PatchgramPremiumTrust.rootPublicKey)
        var savedGrant: PatchgramPremiumOfflineGrant?
        if let grant, store.saveOfflineGrant(grant, wallNow: wallNow) {
            savedGrant = grant
        }
        let highWater = store.loadOfflineGrant()?.highWater ?? wallNow
        self.premiumLock.lock()
        let currentTime = self.premiumClockNow()
        guard currentTime >= requestStartedAt, currentTime < lease.deadline else {
            self.premiumLock.unlock()
            return false
        }
        self.storeEntitlementLocked(lease)
        if let savedGrant {
            self.premiumOfflineGrant = self.offlineGrantLocked(from: (savedGrant, highWater), now: currentTime)
        }
        self.premiumLock.unlock()
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + max(0, lease.deadline - self.premiumClockNow())) {
            self.revalidatePremiumLease()
        }
        self.publishPremiumChange()
        return true
    }

    public static var currentPremiumLeaseDeadline: Double? {
        self.premiumLock.lock()
        defer { self.premiumLock.unlock() }
        return self.effectiveDeadlineLocked(now: self.premiumClockNow())
    }

    public static var premiumActive: Bool {
        return self.hasPremiumFeature(.extended)
    }

    public static func hasPremiumFeature(_ feature: PremiumFeature) -> Bool {
        // The snapshot was signature-checked when accepted. A UI read must not repeat disk
        // I/O or wait behind storage validation. Its deadline is never renewed by reading.
        self.premiumLock.lock()
        defer { self.premiumLock.unlock() }
        return self.activeLocked(feature, now: self.premiumClockNow())
    }

    /// Pending preserves metadata in the manager, never effective capabilities in the runtime.
    ///
    /// `keepsOfflineGrant` is for a session that still exists while its lease is merely pending (a
    /// cold launch, an App Attest repair): the saved subscription keeps Premium until its end date.
    /// Everything else — a signed answer that the session or subscription is gone, a deactivated
    /// device, a failed activation — removes it too.
    public static func clearPremiumAccess(leasePending: Bool = false, keepsOfflineGrant: Bool = false) {
        self.premiumUpdateLock.lock()
        defer { self.premiumUpdateLock.unlock() }
        self.premiumLock.lock()
        let now = self.premiumClockNow()
        self.premiumRevokedAt = now
        let store = self.premiumLeaseStore
        self.storeEntitlementLocked(nil)
        if !keepsOfflineGrant {
            self.premiumOfflineGrant = nil
        }
        self.premiumLock.unlock()
        if !keepsOfflineGrant {
            store?.removeOfflineGrant()
        }
        if let bootIdentity = self.premiumBootIdentity {
            store?.revoke(now: now, bootIdentity: bootIdentity)
        }
        self.publishPremiumChange()
    }

    /// Refresh shared evidence on the background timer and at explicit lifecycle boundaries.
    /// Ordinary paid gates use the verified snapshot and check its deadline without file I/O.
    public static func revalidatePremiumLease() {
        self.premiumUpdateLock.lock()
        defer { self.premiumUpdateLock.unlock() }
        self.premiumLock.lock()
        let now = self.premiumClockNow()
        let store = self.premiumLeaseStore
        self.premiumLock.unlock()
        let lease = self.premiumBootIdentity.flatMap { store?.load(now: now, bootIdentity: $0) }
        // Another process (the app, for an extension) removes the file when it revokes.
        let offline = store?.loadOfflineGrant()
        store?.noteWallClock(self.premiumWallClockNow())
        self.premiumLock.lock()
        let previousId = self.premiumLease?.requestId
        let previousOffline = self.premiumOfflineGrant.map { "\($0.grant.requestId):\(self.premiumClockNow() < $0.deadline)" }
        let currentTime = self.premiumClockNow()
        if let lease, lease.requestStartedAt > self.premiumRevokedAt,
           currentTime >= lease.requestStartedAt, currentTime < lease.deadline {
            self.storeEntitlementLocked(lease)
        } else {
            self.storeEntitlementLocked(nil)
        }
        self.premiumOfflineGrant = self.offlineGrantLocked(from: offline, now: currentTime)
        let currentOffline = self.premiumOfflineGrant.map { "\($0.grant.requestId):\(currentTime < $0.deadline)" }
        let changed = previousId != self.premiumLease?.requestId || previousOffline != currentOffline
        self.premiumLock.unlock()
        if changed { self.publishPremiumChange() }
    }

    // Accessed only on premiumNotificationQueue. Renewing a lease changes its deadline,
    // but does not require replacing every theme and regenerating all settings icons.
    private static var publishedPremiumUIState: (features: UInt64, offline: Bool, deleted: Bool)?

    @usableFromInline static func publishPremiumChange() {
        // Serialize delivery without holding any lock across subscriber callbacks. Audio
        // action guards may hold their own locks while revalidating this runtime.
        self.premiumNotificationQueue.async {
            self.premiumLock.lock()
            let active = self.activeLocked(.extended, now: self.premiumClockNow())
            let deadline: Double? = active ? self.effectiveDeadlineLocked(now: self.premiumClockNow()) : nil
            let features: UInt64 = PremiumFeature.allCases.reduce(0) { $0 | (self.activeLocked($1, now: self.premiumClockNow()) ? self.entFeatureBit($1) : 0) }
            self.premiumLock.unlock()
            let offline = active && self.alwaysOfflineValue.with { $0 }
            let deleted = active && self.saveDeletedMessagesValue.with { $0 }
            self.premiumLeaseDeadlinePromise.set(deadline)
            self.premiumAccessPromise.set(active)
            self.presenceGatePromise.set(self.presenceGate(premiumActive: active))
            self.saveDeletedMessagesPromise.set(deleted)
            if let previous = self.publishedPremiumUIState, previous.features == features, previous.offline == offline, previous.deleted == deleted {
                return
            }
            self.publishedPremiumUIState = (features, offline, deleted)
            DispatchQueue.main.async {
                self.bumpBlockedPeersVersion()
                self.bumpInterfaceRefresh()
            }
        }
    }

    // Test-only seams: install a lease and publish without going through the signature check.
    // Neither is reachable from another module.
    static func storeEntitlementLockedForTesting(_ lease: PatchgramPremiumLease?) {
        self.premiumLock.lock()
        self.storeEntitlementLocked(lease)
        self.premiumLock.unlock()
    }

    static func publishPremiumChangeForTesting() {
        self.publishPremiumChange()
    }

    /// Blocks until every publish queued so far has been delivered, so a test never reads a
    /// previous test's signals. Internal like the two seams above.
    static func drainPremiumNotificationsForTesting() {
        self.premiumNotificationQueue.sync {}
    }

    // Set by the app process, and only by it. The extensions share this code and apply the same
    // updates against the same postboxes, but they must not start work of their own: the
    // notification service in particular runs under a hard memory and time budget and would be
    // killed mid-notification by a background download.
    public static var isMainApplication: Bool = false {
        didSet {
            if oldValue != self.isMainApplication {
                self.publishPremiumChange()
            }
        }
    }

    private static let disableVisualBadgeKey = "patchgram.appearance.disableVisualBadge"
    private static let disableBadgeEffectKey = "patchgram.appearance.disableBadgeEffect"

    // Appearance switches for the Patchgram verification badge. They are stored locally because
    // they only affect rendering on this client and do not belong in the account's synced settings.
    public static var disableVisualBadge: Bool {
        get {
            return UserDefaults.standard.bool(forKey: self.disableVisualBadgeKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: self.disableVisualBadgeKey)
        }
    }

    public static var disableBadgeEffect: Bool {
        get {
            return UserDefaults.standard.bool(forKey: self.disableBadgeEffectKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: self.disableBadgeEffectKey)
        }
    }

    private static let flatChatListBackgroundKey = "patchgram.debug.flatChatListBackground"
    private static var flatChatListBackgroundForcedValue: Bool = UserDefaults.standard.bool(forKey: PatchgramRuntime.flatChatListBackgroundKey)

    // "New Design [WIP]", mirrored here because the chat list asks for it while laying rows out and
    // this module cannot see the one that owns it — PatchgramProfileDesign is built on top of this
    // one. It pushes the effective value in whenever it or the legacy-design switch changes; the
    // initial value below is the same question asked of the same defaults, for the moment before
    // settings have loaded.
    public static var newProfileDesign: Bool = UserDefaults.standard.bool(forKey: "patchgram.appearance.newProfileDesign") && !UserDefaults.standard.bool(forKey: "patchgram.useOldDesign") {
        didSet {
            if oldValue != newProfileDesign {
                self.bumpInterfaceRefresh()
            }
        }
    }

    // The debug switch forces the flat chat list on whatever the settings say, the way the debug
    // alert switch forces the glass alert. Without it the flat background is simply part of the new
    // design — which is what a build with no debug screen in it gets.
    public static var flatChatListBackgroundForced: Bool {
        get {
            return flatChatListBackgroundForcedValue
        }
        set {
            flatChatListBackgroundForcedValue = newValue
            UserDefaults.standard.set(newValue, forKey: self.flatChatListBackgroundKey)
            self.bumpInterfaceRefresh()
        }
    }

    // Drop the tint the chat list puts behind pinned rows, the archived-chats row, the header, the
    // search field, the band over the top of the list and the block above its first row.
    public static var flatChatListBackground: Bool {
        return self.flatChatListBackgroundForcedValue || self.newProfileDesign
    }

    // A switch that only lives here changes nothing on screen by itself: rows keep the colours they
    // were last laid out with, and anything drawn into an image cached against the theme keeps it
    // until the theme object is replaced. Bumping this makes the shared context republish its
    // presentation data with a fresh theme instance, which redraws both.
    private static var interfaceRefreshVersionValue: Int32 = 0
    private static let interfaceRefreshVersionPromise = ValuePromise<Int32>(0, ignoreRepeated: true)

    public static var interfaceRefreshVersion: Signal<Int32, NoError> {
        return self.interfaceRefreshVersionPromise.get()
    }

    // Bumped when Old Design is switched on or off. The built-in themes read the design while they
    // are made, so the presentation data is rebuilt from its settings (not merely copied, as
    // `bumpInterfaceRefresh` does) whenever this moves.
    private static var designVersionValue: Int32 = 0
    private static let designVersionPromise = ValuePromise<Int32>(0, ignoreRepeated: true)

    public static var designVersion: Signal<Int32, NoError> {
        return self.designVersionPromise.get()
    }

    public static func bumpDesignVersion() {
        self.designVersionValue += 1
        self.designVersionPromise.set(self.designVersionValue)
    }

    public static func bumpInterfaceRefresh() {
        self.interfaceRefreshVersionValue += 1
        self.interfaceRefreshVersionPromise.set(self.interfaceRefreshVersionValue)
    }

    // When enabled, .session files use Telegram's ordinary file UI and do not expose
    // Patchgram account import actions.
    @usableFromInline static var hideSessionFileFeaturesValue = false
    @inlinable @inline(__always) public static var hideSessionFileFeatures: Bool {
        get { return hideSessionFileFeaturesValue && hasPremiumFeature(.accounts) }
        set { hideSessionFileFeaturesValue = newValue }
    }

    // Routes new MTProto connections through Telegram's WebSocket endpoints.
    // Active networks are reset when this value changes.
    public static var webSocketProxyEnabled: Bool = false

    // "WS proxy — Prefer Cloudflare": try the Cloudflare-fronted fallback domains BEFORE Telegram's
    // own kws{dc}.web.telegram.org endpoints. On by default because WS proxy is used precisely when
    // those endpoints are blocked, so leading with Cloudflare avoids stalling on them first.
    public static var wsProxyPreferCloudflare: Bool = true

    // Cloudflare-fronted fallback domains the WS-proxy transport connects through as `kws{dc}.<domain>`.
    // The built-in defaults come from the build configuration's "patchgram" object; the client fetches
    // an updated list from the Patchgram backend and caches it, so a domain that stops working can be
    // swapped from the bot admin panel without shipping a new build. Read on the network queue and
    // written from the main queue, so — unlike the Bool flags above — it is guarded by a lock (array
    // reads/writes are not atomic). An empty override falls back to the built-in defaults; with none,
    // only Telegram's own WebSocket endpoints are used.
    public static let wsProxyCloudflareDomainsDefault: [String] = PatchgramBuildConfiguration.wsProxyDomains

    private static let wsProxyDomainsLock = NSLock()
    private static var wsProxyCloudflareDomainsValue: [String] = PatchgramRuntime.wsProxyCloudflareDomainsDefault

    public static var wsProxyCloudflareDomains: [String] {
        get {
            wsProxyDomainsLock.lock()
            defer { wsProxyDomainsLock.unlock() }
            return wsProxyCloudflareDomainsValue
        }
        set {
            wsProxyDomainsLock.lock()
            wsProxyCloudflareDomainsValue = newValue.isEmpty ? PatchgramRuntime.wsProxyCloudflareDomainsDefault : newValue
            wsProxyDomainsLock.unlock()
        }
    }

    @usableFromInline static let alwaysOfflineValue = Atomic<Bool>(value: false)
    // Whether this process has been told the setting at all. Until then the main app does not know
    // whether the user wants to stay offline, so it holds every account's presence (see presenceGate).
    @usableFromInline static let alwaysOfflineSeededValue = Atomic<Bool>(value: false)
    private static let premiumDeviceSessionValue = Atomic<Bool>(value: false)
    private static let presenceGatePromise = ValuePromise<PresenceGate>(PresenceGate(holdsOffline: true, reassertsOffline: false), ignoreRepeated: true)

    // "Always offline": suppress `account.updateStatus(offline: false)` so the account
    // never announces an online presence to the server. This is the effective feature
    // (the setting AND an active lease), which the read-receipt gates use; the presence
    // itself is decided by `presenceGate`, which also covers the time before a lease is
    // verified.
    @inlinable @inline(__always) public static var alwaysOffline: Bool {
        get {
            return self.alwaysOfflineValue.with { $0 } && self.hasPremiumFeature(.extended)
        }
        set {
            let changed = self.alwaysOfflineValue.swap(newValue) != newValue
            let firstSeed = !self.alwaysOfflineSeededValue.swap(true)
            self.writeAlwaysOfflineMirror(newValue)
            if changed || firstSeed {
                self.publishPremiumChange()
            }
        }
    }

    /// Set by the app's Premium manager: this device holds a Premium session the backend has not
    /// rejected, whether or not its lease is verified right now.
    ///
    /// A cold launch of the app revokes the cached lease until the backend renews it, and a lease
    /// can run out before its renewal lands. In both windows `alwaysOffline` reads false, and the
    /// presence manager used to announce the account online for exactly that long — on every launch.
    /// So the presence stays held while such a session exists; only a signed rejection from the
    /// backend (which removes the session) releases it.
    public static var premiumDeviceSessionPresent: Bool {
        get {
            return self.premiumDeviceSessionValue.with { $0 }
        }
        set {
            if self.premiumDeviceSessionValue.swap(newValue) != newValue {
                self.publishPremiumChange()
            }
        }
    }

    struct PresenceGate: Equatable {
        /// Never announce an online presence.
        var holdsOffline: Bool
        /// Also push the offline state: when the presence manager starts or its intent changes, and
        /// after every request the server counts as activity. Only when the user asked for it — a
        /// hold that merely waits to learn the setting must not mark offline an account that is
        /// online on another device.
        var reassertsOffline: Bool
    }

    private static func presenceGate(premiumActive: Bool) -> PresenceGate {
        let requested = self.alwaysOfflineValue.with { $0 }
        #if os(iOS)
        if self.isMainApplication {
            guard self.alwaysOfflineSeededValue.with({ $0 }) else {
                return PresenceGate(holdsOffline: true, reassertsOffline: false)
            }
            let offline = requested && (premiumActive || self.premiumDeviceSessionValue.with { $0 })
            return PresenceGate(holdsOffline: offline, reassertsOffline: offline)
        } else {
            // An extension never announces a presence. It cannot see the device's Premium session
            // either, and a lease the app's cold launch has just revoked would otherwise leave a
            // message shared or sent through Siri showing the account online; the stored setting is
            // enough to push the offline state back after such a send.
            return PresenceGate(holdsOffline: true, reassertsOffline: requested)
        }
        #else
        let offline = requested && premiumActive
        return PresenceGate(holdsOffline: offline, reassertsOffline: offline)
        #endif
    }

    /// No online status may leave this process (the gate in `Network`'s request path).
    static var holdsOfflinePresence: Bool {
        return self.presenceGate(premiumActive: self.hasPremiumFeature(.extended)).holdsOffline
    }

    /// The offline status is pushed back after activity (`Network.patchgramReassertOffline`).
    static var reassertsOfflinePresence: Bool {
        return self.presenceGate(premiumActive: self.hasPremiumFeature(.extended)).reassertsOffline
    }

    static var presenceGateSignal: Signal<PresenceGate, NoError> {
        return self.presenceGatePromise.get()
    }

    /// Tests only: forget the seeded setting and the Premium session.
    static func resetPresenceGateForTesting(isMainApplication: Bool) {
        let _ = self.alwaysOfflineValue.swap(false)
        let _ = self.alwaysOfflineSeededValue.swap(false)
        let _ = self.premiumDeviceSessionValue.swap(false)
        self.isMainApplication = isMainApplication
        self.publishPremiumChange()
        // Lets every publish queued so far land, so a test never reads a previous test's gate.
        self.premiumNotificationQueue.sync {}
    }

    // The Siri extension sends messages but cannot read `PatchgramSettings` (it links no
    // preferences module), so the app mirrors the "Always offline" request into a file beside the
    // shared data and Siri reads it back.
    private static let alwaysOfflineMirrorLock = NSLock()
    private static var alwaysOfflineMirrorPath: String?
    private static var alwaysOfflineMirroredValue: Bool?

    private static func alwaysOfflineMirrorPath(rootPath: String) -> String {
        return rootPath + "/patchgram-always-offline"
    }

    /// Main app only, before the setting is first seeded: every later write of the setting is
    /// mirrored for the Siri extension.
    public static func configureAlwaysOfflineMirror(rootPath: String) {
        self.alwaysOfflineMirrorLock.lock()
        self.alwaysOfflineMirrorPath = self.alwaysOfflineMirrorPath(rootPath: rootPath)
        self.alwaysOfflineMirroredValue = nil
        self.alwaysOfflineMirrorLock.unlock()
    }

    @usableFromInline static func writeAlwaysOfflineMirror(_ value: Bool) {
        self.alwaysOfflineMirrorLock.lock()
        defer { self.alwaysOfflineMirrorLock.unlock() }
        guard let path = self.alwaysOfflineMirrorPath, self.alwaysOfflineMirroredValue != value else {
            return
        }
        if (try? Data([value ? 1 : 0]).write(to: URL(fileURLWithPath: path), options: .atomic)) != nil {
            self.alwaysOfflineMirroredValue = value
        }
    }

    // "Always offline" ▸ "Warn before sending". The server counts a send as activity and shows the
    // account online until the offline status that follows it lands, so the chat asks first.
    private static let alwaysOfflineSendWarningValue = Atomic<Bool>(value: false)
    public static var alwaysOfflineSendWarning: Bool {
        get {
            return self.alwaysOfflineSendWarningValue.with { $0 }
        }
        set {
            let _ = self.alwaysOfflineSendWarningValue.swap(newValue)
        }
    }

    /// Whether a send has to be confirmed first: the warning is on and the account is being held
    /// offline, including while this device's Premium lease waits to be renewed.
    public static var warnsBeforeSendingWhileOffline: Bool {
        return self.alwaysOfflineSendWarningValue.with { $0 } && self.reassertsOfflinePresence
    }

    /// For an extension that cannot read the settings: seeds the setting from the app's mirror.
    public static func loadAlwaysOfflineMirror(rootPath: String) {
        let data = try? Data(contentsOf: URL(fileURLWithPath: self.alwaysOfflineMirrorPath(rootPath: rootPath)))
        self.alwaysOffline = data?.first == 1
    }

    // "Disable read messages": suppress the `messages.readHistory` / `channels.readHistory`
    // receipts so the other side never sees the messages marked as read. The local
    // unread badge is still cleared (that happens before the network push).
    @usableFromInline static var disableReadMessagesValue = false
    @inlinable @inline(__always) public static var disableReadMessages: Bool {
        get { return disableReadMessagesValue && hasPremiumFeature(.extended) }
        set { disableReadMessagesValue = newValue }
    }

    // Sub-option of "disable read messages": when enabled, read receipts stay suppressed
    // EXCEPT for peers the user has actively interacted with (sent a message, reacted, or
    // pinned) this session — those reads are allowed through so a deliberate action reveals
    // the read as expected.
    @usableFromInline static var readMessagesOnActionValue = false
    @inlinable @inline(__always) public static var readMessagesOnAction: Bool {
        get { return readMessagesOnActionValue && hasPremiumFeature(.extended) }
        set { readMessagesOnActionValue = newValue }
    }

    private static let actionReadLock = NSLock()
    private static var actionReadPeerIds = Set<Int64>()

    // Called from the chat UI when the user performs a read-revealing action in a peer.
    public static func allowReadOnActionForPeer(_ peerId: Int64) {
        actionReadLock.lock()
        actionReadPeerIds.insert(peerId)
        actionReadLock.unlock()
    }

    public static func isReadOnActionAllowed(_ peerId: Int64) -> Bool {
        actionReadLock.lock()
        let result = actionReadPeerIds.contains(peerId)
        actionReadLock.unlock()
        return result
    }

    // Keep history and content receipts on the same exception / read-on-action policy.
    static func shouldSuppressMessageReadReceipts(peerId: Int64) -> Bool {
        return self.disableReadMessages
            && !self.disableReadMessagesExceptions.contains(peerId)
            && !(self.readMessagesOnAction && self.isReadOnActionAllowed(peerId))
    }

    // "Disable writing status": suppress `messages.setTyping` so others never see the
    // "typing…" / recording activity indicator.
    @usableFromInline static var disableWritingStatusValue = false
    @inlinable @inline(__always) public static var disableWritingStatus: Bool {
        get { return disableWritingStatusValue && hasPremiumFeature(.extended) }
        set { disableWritingStatusValue = newValue }
    }

    // Chats the two suppressions above stand down in. No premium gate of their own: an exception can
    // only narrow a feature that is already gated, so a stale set with no entitlement suppresses
    // nothing either way.
    //
    // Guarded, like every mirrored collection or string read off the main queue: the settings mirror writes them on
    // main while sync reads them on its own queues, and an unguarded reader could retain storage being released.
    private static let disableReadMessagesExceptionsValue = Atomic<Set<Int64>>(value: Set())
    public static var disableReadMessagesExceptions: Set<Int64> {
        get { return self.disableReadMessagesExceptionsValue.with { $0 } }
        set { let _ = self.disableReadMessagesExceptionsValue.swap(newValue) }
    }
    private static let disableWritingStatusExceptionsValue = Atomic<Set<Int64>>(value: Set())
    public static var disableWritingStatusExceptions: Set<Int64> {
        get { return self.disableWritingStatusExceptionsValue.with { $0 } }
        set { let _ = self.disableWritingStatusExceptionsValue.swap(newValue) }
    }

    // "Unlimited accounts": raise the add-account cap far beyond the stock 3/4 limit.
    private static var unlimitedAccountsValue = true
    public static var unlimitedAccounts: Bool {
        get { return unlimitedAccountsValue }
        set { unlimitedAccountsValue = newValue }
    }

    // "Seconds in messages": render message timestamps as HH:MM:SS instead of HH:MM.
    // This one is UI-only (it does not affect network traffic); it lives here because
    // the message-timestamp formatter runs deep in the rendering stack with no access
    // to the persisted `PatchgramSettings`, so the resolved value is mirrored into this
    // process-global the same way as the traffic flags above.
    public static var secondsInMessages: Bool = false
    // Where "Seconds in messages" applies, each its own switch under it: the time on a message
    // bubble, the time on a chat list row, a user's last seen, and every other time of something
    // that happened (message info, read and reaction times, media dates, logs).
    public static var secondsInBubbles: Bool = true
    public static var secondsInChatList: Bool = true
    public static var secondsInLastSeen: Bool = false
    public static var secondsInOtherPlaces: Bool = true

    // Percentage applied to standalone stickers and large animated emoji in chats.
    public static var stickerSize: Int32 = 100

    // "Disable spoilers for text": render spoiler-formatted text as plain visible text
    // (chat, previews, notifications) instead of concealing it behind the dust effect.
    // UI-only, mirrored here for the same reason as `secondsInMessages`.
    public static var disableTextSpoilers: Bool = false

    // "Misleading link warning": a formatted link whose text is an address on another host
    // ("vkudaxte.ru" opening google.com) gets a red warning icon after it, and opening it asks first,
    // showing where it really goes. Default on. UI-only, mirrored here so text formatting can read it.
    public static var warnMisleadingLinks: Bool = true

    // "Disable spoilers for media": show spoiler-covered media without the blur cover.
    public static var disableMediaSpoilers: Bool = false

    // "Telegram Codes > Spoiler for codes": cover the codes the service account sends with a
    // spoiler, and keep them covered even when `disableTextSpoilers` is on. Default on — see
    // PatchgramLoginCodeSpoiler.
    public static var loginCodeSpoiler: Bool = true

    // "Messages > Send media in HD": start every send of photos and videos in HD. The picker's quality
    // button still switches one send to SD.
    public static var sendMediaInHighQuality: Bool = true {
        didSet {
            // Legacy photo/video editors are Objective-C and cannot access this Swift type.
            UserDefaults.standard.set(self.sendMediaInHighQuality, forKey: "patchgram.sendMediaInHighQuality")
        }
    }

    // "Messages > Other > Shot": offer rendering selected messages to a shareable image.
    public static var shot: Bool = true

    // "Stories > Story Poster": offer slicing one photo into a 3xN grid of pinned stories that
    // tile into a single image on the profile Posts grid.
    public static var storyPoster: Bool = true

    // "Stickers and emoji size > Show timestamp": draw the time bubble over stickers and large
    // emoji. On by default — that is Telegram's own behaviour.
    public static var addCaptionForSticker: Bool = false
    /// Mirrors `PatchgramSettings.stickerDownloads`: whether menus offer downloading stickers as files.
    public static var stickerDownloads: Bool = false
    /// Mirrors `PatchgramSettings.formattingToolbar`: whether a chat shows formatting buttons above the keyboard.
    public static var formattingToolbar: Bool = false
    public static var stickerTimestamp: Bool = true

    // "Round & voice messages > Custom pitch": the pitch baked into a recorded voice message or
    // round video, -10...10. Read on the recorders' own audio queues.
    public static var customVoicePitchEnabled: Bool = false
    public static var voicePitch: Int32 = 0

    /// The pitch the recorders should apply: 0 whenever the feature is off.
    public static var effectiveVoicePitch: Int32 {
        return customVoicePitchEnabled ? voicePitch : 0
    }

    // Pitch correction for voice messages and round videos, independent of manual pitch.
    public static var voiceAutoTuneEnabled: Bool = false
    private static var voiceAutoTuneKeyValue: Int32 = 0
    public static var voiceAutoTuneKey: Int32 {
        get { return voiceAutoTuneKeyValue }
        set {
            let value = min(11, max(0, newValue))
            guard voiceAutoTuneKeyValue != value else { return }
            voiceAutoTuneKeyValue = value
        }
    }
    private static var voiceAutoTuneScaleValue: Int32 = 0
    public static var voiceAutoTuneScale: Int32 {
        get { return voiceAutoTuneScaleValue }
        set {
            let value = min(2, max(0, newValue))
            guard voiceAutoTuneScaleValue != value else { return }
            voiceAutoTuneScaleValue = value
        }
    }
    private static var voiceAutoTuneStrengthValue: Int32 = 100
    public static var voiceAutoTuneStrength: Int32 {
        get { return voiceAutoTuneStrengthValue }
        set {
            let value = min(100, max(0, newValue))
            guard voiceAutoTuneStrengthValue != value else { return }
            voiceAutoTuneStrengthValue = value
        }
    }

    /// The correction amount applied by the audio pipeline, or zero when disabled.
    public static var effectiveVoiceAutoTuneStrength: Int32 {
        return voiceAutoTuneEnabled ? voiceAutoTuneStrength : 0
    }

    // "Messages > Other > Original date of forwards": show when a forwarded message was written,
    // in its context menu. Read while the menu is built.
    public static var forwardedOriginalDate: Bool = true
    // "Messages - Forward counts": the share icon and count beside a channel post's views.
    public static var showForwardCounts: Bool = false
    // "Messages - Exact view counts": a post's views and forwards as the whole number (6,712), not 6.7K.
    public static var exactViewCounts: Bool = false

    // "Calls > Call Confirmation": ask before placing an outgoing call.
    public static var callConfirmation: Bool = false

    // "Telegram Codes > Protect from screenshots": exclude the chat with the service account from
    // screenshots and screen recordings, the way secret chats are. Default on.
    public static var loginCodeCaptureProtection: Bool = true

    /// Excludes wallet recovery words and private keys from system screen captures.
    public static var walletSecretCaptureProtection: Bool = true {
        didSet {
            if oldValue != self.walletSecretCaptureProtection {
                NotificationCenter.default.post(name: Notification.Name("PatchgramWalletSecretCaptureProtectionChanged"), object: nil)
            }
        }
    }

    // Messages > Context menu visibility switches.
    public static var contextShowSelectFromUser: Bool = true
    public static var contextShowSaveToCloud: Bool = true
    public static var contextShowHideForwardName: Bool = true
    public static var contextShowRestrict: Bool = true
    public static var contextShowReport: Bool = true
    public static var contextMenuOrder: [String] = []
    public static var contextMenuHiddenActions: [String] = []
    public static var contextShowReply: Bool = true
    public static var contextShowPin: Bool = true
    public static var contextShowSaveMedia: Bool = true
    public static var contextShowMessageReplies: Bool = true
    public static var contextShowEmbed: Bool = true
    public static var contextShowBurn: Bool = true

    // Show an in-chat Calcmula suggestion for drafts that end with "=".
    public static var calcmulaSuggestions: Bool = false

    // Translation and transcription service selections mirrored from PatchgramSettings.
    // 0 = Telegram, 1 = GTranslate/Apple, 2 = System for translation.
    public static var translationService: Int32 = 0
    public static var quickTranslateButton: Bool = false

    // Reactions render inline beside the timestamp instead of as buttons under the message.
    public static var hideReactions: Bool = false

    private static let disableChannelJoinedMessageValue = Atomic<Bool>(value: false)
    private static let disableChannelJoinedMessagePromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    public static var disableChannelJoinedMessage: Bool {
        get { return disableChannelJoinedMessageValue.with { $0 } }
        set {
            if disableChannelJoinedMessageValue.swap(newValue) != newValue {
                disableChannelJoinedMessagePromise.set(newValue)
            }
        }
    }
    public static var disableChannelJoinedMessageSignal: Signal<Bool, NoError> {
        return disableChannelJoinedMessagePromise.get()
    }

    private static let disableSimilarChannelsValue = Atomic<Bool>(value: false)
    private static let disableSimilarChannelsPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    public static var disableSimilarChannels: Bool {
        get { return disableSimilarChannelsValue.with { $0 } }
        set {
            if disableSimilarChannelsValue.swap(newValue) != newValue {
                disableSimilarChannelsPromise.set(newValue)
            }
        }
    }
    public static var disableSimilarChannelsSignal: Signal<Bool, NoError> {
        return disableSimilarChannelsPromise.get()
    }

    private static let disableWelcomeMessageValue = Atomic<Bool>(value: false)
    private static let disableWelcomeMessagePromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    public static var disableWelcomeMessage: Bool {
        get { return disableWelcomeMessageValue.with { $0 } }
        set {
            if disableWelcomeMessageValue.swap(newValue) != newValue {
                disableWelcomeMessagePromise.set(newValue)
            }
        }
    }
    public static var disableWelcomeMessageSignal: Signal<Bool, NoError> {
        return disableWelcomeMessagePromise.get()
    }

    /// "Suggest Reaction": offer nothing at all -- the context menu opens with no reaction bar.
    public static var hideSuggestedReactions: Bool = false

    /// "Suggest Reaction — Telegram's suggestions": the bar keeps the server's own order (the account's
    /// top reactions, the chat's allowed set) instead of leading with the chosen reactions.
    public static var serverSuggestedReactions: Bool = false

    /// Say nothing when someone reacts to one of my messages: no reactions button over the
    /// scroll-to-bottom button in the chat, and no badge in the chat list. The reactions are still
    /// on the messages themselves -- only the "you have unseen ones" nagging is dropped.
    public static var hideReactionNotifications: Bool = false

    /// The same for mentions and replies to me: no mentions button in the chat, no chat-list badge.
    public static var hideMentionNotifications: Bool = false

    private static let suggestReactionsValue = Atomic<[String]>(value: [])
    /// "Suggest Reaction": what to offer first in a message's context menu, in order. A built-in
    /// reaction is stored as its own emoji, a custom one as `custom:<fileId>`. Empty uses the
    /// same stable order as the Appearance preview.
    public static var suggestReactions: [String] {
        get { return self.suggestReactionsValue.with { $0 } }
        set { let _ = self.suggestReactionsValue.swap(newValue) }
    }

    /// The stored list as reactions. Anything unparseable is dropped rather than guessed at.
    public static var suggestedReactionValues: [MessageReaction.Reaction] {
        return self.suggestReactions.compactMap(PatchgramRuntime.parseSuggestedReaction)
    }

    /// Stable defaults shared by Appearance, its editor, and the real message bar. Recent
    /// message selections must not rewrite this order or implicitly create saved preferences.
    public static func defaultSuggestedReactionValues(available: [MessageReaction.Reaction], top: [MessageReaction.Reaction]) -> [MessageReaction.Reaction] {
        var result: [MessageReaction.Reaction] = []
        for reaction in available {
            guard self.formatSuggestedReaction(reaction) != nil, !result.contains(reaction) else { continue }
            if case .builtin = reaction, !available.contains(reaction) { continue }
            result.append(reaction)
            if result.count == 7 { break }
        }
        return result
    }

    /// One default order for both Appearance and the message reaction bar.
    public static func effectiveSuggestedReactionValues(available: [MessageReaction.Reaction], top: [MessageReaction.Reaction] = []) -> [MessageReaction.Reaction] {
        let stored = self.suggestedReactionValues
        if !stored.isEmpty {
            return stored
        }
        return self.defaultSuggestedReactionValues(available: available, top: top)
    }

    public static func formatSuggestedReaction(_ reaction: MessageReaction.Reaction) -> String? {
        switch reaction {
        case let .builtin(value):
            return value
        case let .custom(fileId):
            return "custom:\(fileId)"
        case .stars:
            // Paid reactions are a payment, not a preference; they are never offered from here.
            return nil
        }
    }

    public static func parseSuggestedReaction(_ value: String) -> MessageReaction.Reaction? {
        if value.hasPrefix("custom:") {
            guard let fileId = Int64(value.dropFirst("custom:".count)) else {
                return nil
            }
            return .custom(fileId)
        }
        if value.isEmpty {
            return nil
        }
        return .builtin(value)
    }

    // Camera tile in the media picker grid, and its live preview.
    public static var galleryCamera: Bool = true
    public static var galleryCameraPreview: Bool = true

    // Only chat rows observe these changes; changing a swipe preference does not rebuild
    // the global theme or invalidate unrelated settings screens.
    private static let chatListSwipeSettingsPromise = ValuePromise<Int32>(3, ignoreRepeated: true)
    public static var chatListSwipeSettings: Signal<Int32, NoError> {
        return self.chatListSwipeSettingsPromise.get()
    }
    private static let compactChatListValue = Atomic<Bool>(value: false)
    public static var compactChatList: Bool {
        get { return self.compactChatListValue.with { $0 } }
        set {
            guard self.compactChatListValue.swap(newValue) != newValue else { return }
            // Rebuild list entries as well as their nodes: the row heights have changed.
            DispatchQueue.main.async {
                self.bumpInterfaceRefresh()
            }
        }
    }
    public static var chatListSwipeOptions: Bool = true {
        didSet {
            if oldValue != self.chatListSwipeOptions {
                self.publishChatListSwipeSettings()
            }
        }
    }
    public static var swipeToDeleteChat: Bool = true {
        didSet {
            if oldValue != self.swipeToDeleteChat {
                self.publishChatListSwipeSettings()
            }
        }
    }
    private static func publishChatListSwipeSettings() {
        self.chatListSwipeSettingsPromise.set((self.chatListSwipeOptions ? 1 : 0) | (self.swipeToDeleteChat ? 2 : 0))
    }
    public static var doubleTapReactions: Bool = true
    // A quick triple tap on a message sets this reaction instead of the quick one.
    public static var tripleTapReactions: Bool = false
    public static var tripleTapReaction: MessageReaction.Reaction? = .builtin("❤")

    /// The reaction a triple tap sets, or nil when there is none and a double tap must not wait for a
    /// third tap. A custom emoji needs Premium, as the quick reaction does.
    public static func effectiveTripleTapReaction(isPremium: Bool) -> MessageReaction.Reaction? {
        guard self.tripleTapReactions, !self.hideReactions, let reaction = self.tripleTapReaction else {
            return nil
        }
        if case .custom = reaction, !isPremium {
            return nil
        }
        return reaction
    }

    // Pins past the server's pinned-chats limit are kept on this device instead of showing the
    // limit screen (PatchgramLocalPinnedChats). Read on the Postbox queue.
    private static let unlimitedPinnedChatsValue = Atomic<Bool>(value: true)
    public static var unlimitedPinnedChats: Bool {
        get { return self.unlimitedPinnedChatsValue.with { $0 } }
        set { let _ = self.unlimitedPinnedChatsValue.swap(newValue) }
    }

    private static let disableCustomBackgroundValue = Atomic<Bool>(value: false)
    private static let disableCustomBackgroundPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    /// Ignore peer backgrounds locally without modifying their stored preferences.
    public static var disableCustomBackground: Bool {
        get { return disableCustomBackgroundValue.with { $0 } }
        set {
            if disableCustomBackgroundValue.swap(newValue) != newValue {
                disableCustomBackgroundPromise.set(newValue)
            }
        }
    }
    public static var disableCustomBackgroundSignal: Signal<Bool, NoError> {
        return disableCustomBackgroundPromise.get()
    }

    private static let chatAvatarOnlineIndicatorValue = Atomic<Bool>(value: false)
    private static let chatAvatarOnlineIndicatorPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    /// Draw the chat list's online dot on the avatars of message authors who are online right now.
    /// Avatars observe the signal, so switching it changes only the dots, never a bubble's layout.
    public static var chatAvatarOnlineIndicator: Bool {
        get { return chatAvatarOnlineIndicatorValue.with { $0 } }
        set {
            if chatAvatarOnlineIndicatorValue.swap(newValue) != newValue {
                chatAvatarOnlineIndicatorPromise.set(newValue)
            }
        }
    }
    public static var chatAvatarOnlineIndicatorSignal: Signal<Bool, NoError> {
        return chatAvatarOnlineIndicatorPromise.get()
    }

    private static let chatBackgroundEffectValue = Atomic<PatchgramChatBackgroundEffect?>(value: nil)
    private static let chatBackgroundEffectPromise = ValuePromise<PatchgramChatBackgroundEffect?>(nil, ignoreRepeated: true)
    /// What falls over the wallpaper in chats (Patchgram → Appearance → Chats & Channels); nil while the switch is off.
    public static var chatBackgroundEffect: PatchgramChatBackgroundEffect? {
        get { return chatBackgroundEffectValue.with { $0 } }
        set {
            if chatBackgroundEffectValue.swap(newValue) != newValue {
                chatBackgroundEffectPromise.set(newValue)
            }
        }
    }
    public static var chatBackgroundEffectSignal: Signal<PatchgramChatBackgroundEffect?, NoError> {
        return chatBackgroundEffectPromise.get()
    }

    private static let tabIconsValue = Atomic<PatchgramTabIcons>(value: PatchgramTabIcons())
    private static let tabIconsPromise = ValuePromise<PatchgramTabIcons>(PatchgramTabIcons(), ignoreRepeated: true)
    /// The icon of every tab (Patchgram → Appearance → Tabs).
    public static var tabIcons: PatchgramTabIcons {
        get { return tabIconsValue.with { $0 } }
        set {
            if tabIconsValue.swap(newValue) != newValue {
                tabIconsPromise.set(newValue)
            }
        }
    }
    public static func tabIconSignal(_ tab: PatchgramTab) -> Signal<PatchgramTabIconStyle, NoError> {
        return tabIconsPromise.get()
        |> map { $0[tab] }
        |> distinctUntilChanged
    }

    private static let redo3DEnabledValue = Atomic<Bool>(value: false)
    private static let redo3DEnabledPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    /// Show a presentation-only Redo concept gift in the current user's profile.
    public static var redo3DEnabled: Bool {
        get { return redo3DEnabledValue.with { $0 } }
        set {
            if redo3DEnabledValue.swap(newValue) != newValue {
                redo3DEnabledPromise.set(newValue)
            }
        }
    }
    public static var redo3DEnabledSignal: Signal<Bool, NoError> {
        return redo3DEnabledPromise.get()
    }

    /// Use the opt-in black hole animation for subsequent message and chat deletions.
    public static var blackHoleDeletion: Bool = false

    // Pulling past the end of a channel or topic opens the next unread one.
    public static var pullToNextChannel: Bool = true
    public static var pullToNextTopic: Bool = true
    public static var transcriptionService: Int32 = 0
    /// Hides message transcription controls without changing the selected service.
    public static var hideTranscriptionButton: Bool = false {
        didSet {
            if oldValue != self.hideTranscriptionButton {
                self.bumpInterfaceRefresh()
            }
        }
    }

    /// Hides link cards locally and suppresses previews on newly sent messages.
    public static var hidePreviewLinks: Bool = false {
        didSet {
            if oldValue != self.hidePreviewLinks {
                self.bumpInterfaceRefresh()
            }
        }
    }

    /// Posted on the main queue when `disableWidgets` flips, so widget bubbles on screen lay out again.
    public static let disableWidgetsDidChangeNotification = Notification.Name("PatchgramDisableWidgetsDidChange")

    /// Message widgets do not run; their bubbles show a "widgets are turned off" pill.
    public static var disableWidgets: Bool = false {
        didSet {
            if oldValue != self.disableWidgets {
                let post = {
                    NotificationCenter.default.post(name: PatchgramRuntime.disableWidgetsDidChangeNotification, object: nil)
                }
                if Thread.isMainThread {
                    post()
                } else {
                    DispatchQueue.main.async(execute: post)
                }
            }
        }
    }

    // Network throughput controls. Download values: 0 = disabled, 1 = medium, 2 = maximum.
    // Upload boost defaults on — see PatchgramSettings.uploadBoost.
    public static var uploadBoost: Bool = true
    public static var downloadBoost: Int32 = 0

    public static func downloadPartSize(basePartSize: Int64, fileSize: Int64?) -> Int64 {
        let smallFileSizeThreshold: Int64 = 1 * 1024 * 1024
        switch self.downloadBoost {
        case 1:
            if let fileSize, fileSize <= smallFileSizeThreshold {
                return basePartSize
            }
            return 512 * 1024
        case 2:
            if let fileSize, fileSize <= smallFileSizeThreshold {
                return basePartSize
            }
            return 1024 * 1024
        default:
            return basePartSize
        }
    }

    public static func maxPendingDownloadParts(baseValue: Int) -> Int {
        switch self.downloadBoost {
        case 1:
            return 8
        case 2:
            return 12
        default:
            return baseValue
        }
    }

    // "Tab Bar Notifications": whether the unread-count badge on the Chats tab and the
    // "!"/other-accounts badge on the Settings tab are drawn. The two stack — either can be
    // off on its own; both off means no notification badges on the tab bar at all.
    public static var tabBarBadgeChats: Bool = true
    public static var tabBarBadgeSettings: Bool = true
    // Chat folders "Notifications Badge": whether the folder strip draws unread counts on its tabs.
    // The chat list reads the persisted setting reactively; this mirror serves the surfaces that
    // build their strip from a one-off snapshot, such as the share sheet's peer picker.
    public static var folderBadge: Bool = true

    // "Hide Phone": hide the current account's phone number in the self profile and the
    // settings "Is <number> still your number?" prompt, and show "Hidden" instead of the
    // number in the own-profile Number row.
    public static var hidePhone: Bool = false

    // "Local drafts": suppress the `messages.saveDraft` request so drafts stay only on
    // this device (the local postbox draft is still written).
    @usableFromInline static var localDraftsValue = false
    @inlinable @inline(__always) public static var localDrafts: Bool {
        get { return localDraftsValue && hasPremiumFeature(.extended) }
        set { localDraftsValue = newValue }
    }

    // "Extended essentials - Send messages with delay": enqueue outgoing messages as scheduled
    // messages 10-15 seconds in the future.
    @usableFromInline static var sendMessagesWithDelayValue = false
    @inlinable @inline(__always) public static var sendMessagesWithDelay: Bool {
        get { return sendMessagesWithDelayValue && hasPremiumFeature(.extended) }
        set { sendMessagesWithDelayValue = newValue }
    }

    // "Extended essentials — Save deleted messages": when the server pushes a message
    // deletion, keep the local copy (message + any already-cached media) and stamp it
    // with `PatchgramDeletedMessageAttribute` instead of removing it from the postbox.
    //
    // A new deletion can be retained only during a verified lease. Existing saved data
    // and this preference are not removed when the lease expires.
    private static let saveDeletedFromBotsValue = Atomic<Bool>(value: false)
    public static var saveDeletedFromBots: Bool {
        get { return saveDeletedFromBotsValue.with { $0 } }
        set { _ = saveDeletedFromBotsValue.swap(newValue) }
    }

    @usableFromInline static let saveDeletedMessagesValue = Atomic<Bool>(value: false)
    private static let saveDeletedMessagesPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    @inlinable @inline(__always) public static var saveDeletedMessages: Bool {
        get { return saveDeletedMessagesValue.with { $0 } && hasPremiumFeature(.extended) }
        set {
            guard self.saveDeletedMessagesValue.swap(newValue) != newValue else { return }
            self.publishPremiumChange()
        }
    }

    // Lets the wake-up manager re-evaluate which accounts have to keep their update loop
    // running the moment the setting changes, instead of at the next foreground transition.
    public static var saveDeletedMessagesSignal: Signal<Bool, NoError> {
        return self.saveDeletedMessagesPromise.get()
    }

    // "Extended essentials — Save edit history": when an EditMessage update replaces a
    // message's text, append the previous text to `PatchgramEditHistoryAttribute`.
    // New history requires a verified lease; already saved history is preserved.
    @usableFromInline static var saveEditHistoryValue = false
    @inlinable @inline(__always) public static var saveEditHistory: Bool {
        get { return saveEditHistoryValue && hasPremiumFeature(.extended) }
        set { saveEditHistoryValue = newValue }
    }

    // "Extended essentials — Customize": how a saved deleted / edited message is drawn. Opacity is 1...100
    // (percent) applied to the whole message bubble; icon colour is an RGB value or -1 for "use the
    // message's original secondary text colour". Read deep in the message-rendering stack, mirrored
    // here from `PatchgramSettings` like `secondsInMessages`.
    public static var deletedMessageOpacity: Int32 = 100
    public static var deletedMessageIconColor: Int64 = -1
    public static var editedMessageOpacity: Int32 = 100
    public static var editedMessageIconColor: Int64 = -1

    // "Appearance — Rank colors": replacements for the owner / admin rank-tag hues Telegram
    // hardcodes (0x956ac8 and 0x49a355). An RGB value, or -1 for "keep Telegram's own colour".
    // Read from the message-rendering stack and from the member lists, so it is mirrored here from
    // `PatchgramSettings` rather than looked up per row; resolve it through
    // `patchgramOwnerRankBaseColor()` / `patchgramAdminRankBaseColor()` in PatchgramLegacyUI.
    public static var ownerRankColor: Int64 = -1
    public static var adminRankColor: Int64 = -1

    // "Gifts — Multiple gift sending": show an Nx multiplier on the gift-send screen; sending a
    // regular gift with an Nx multiplier issues N independent send requests instead of one.
    public static var multiGiftSending: Bool = false

    // "Gifts — Grid sending": offer a Mode switch on the gift screen that replaces the gift list
    // with a grid of slots, each holding its own gift, note and sender-name choice, sent together.
    public static var giftGridMode: Bool = false

    // "Misc — Whisper": typing "w <recipient> <message>" asks @sottovoxbot for it inline, instead of
    // having to address the bot by hand every time.
    public static var whisperMessages: Bool = false

    // "My Profile": the same covering the Other Profiles switches apply, turned on the account's own
    // profile. Separate from `hidePhone`, which removes the phone row altogether rather than
    // covering it — that is the "Full" option in the same picker.
    public static var myProfileHidePhone: Bool = false
    public static var myProfileHidePhoneOnCapture: Bool = false
    public static var myProfileHideId: Bool = false
    public static var myProfileHideIdOnCapture: Bool = false
    public static var myProfileHideUsernames: Bool = false
    public static var myProfileHideUsernamesOnCapture: Bool = false

    // Accounts: independently hide the visual balance on own and other profiles.
    public static var hideMyProfileVisualBalance: Bool = false
    public static var hideOtherProfilesVisualBalance: Bool = false

    // The last error the server gave for a paid action, kept so the alert can show it.
    //
    // Recorded beside the mapped error rather than folded into it: the mapped cases decide which
    // message the user is shown and which branch runs, and changing what a failure maps to in order
    // to carry a string would quietly reroute every screen that already handles these errors.
    private static let lastServerErrorValue = Atomic<String?>(value: nil)

    public static func patchgramNoteServerError(_ text: String?) {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let _ = lastServerErrorValue.swap((trimmed?.isEmpty ?? true) ? nil : trimmed)
    }

    /// Reads the recorded error and forgets it, so a later failure that carries nothing cannot show
    /// the message of an earlier one.
    public static func patchgramTakeServerError() -> String? {
        return lastServerErrorValue.swap(nil)
    }

    // "Gifts - Choose users": allow sending a gift to multiple selected recipients.
    public static var chooseGiftRecipients: Bool = false

    // "Gifts - Show ID Gifts": show the base gift id in received gift details.
    private static let disableCustomGiftsValue = Atomic<Bool>(value: false)
    private static let disableCustomGiftsPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    public static var disableCustomGifts: Bool {
        get { return disableCustomGiftsValue.with { $0 } }
        set {
            if disableCustomGiftsValue.swap(newValue) != newValue {
                disableCustomGiftsPromise.set(newValue)
            }
        }
    }
    public static var disableCustomGiftsSignal: Signal<Bool, NoError> {
        return disableCustomGiftsPromise.get()
    }
    public static var showGiftIds: Bool = false
    public static var searchInGifts: Bool = true
    // "Gifts - Embed": offer a gift's raw server description in its menu, read in the schema viewer.
    public static var giftEmbed: Bool = false
    // "Gifts - Gift cart": enable the session-only resale marketplace cart.
    public static var giftCart: Bool = false
    public static var nftPurchaseDatePrices: Bool = false
    // "NFT Info - Collectible Prices": the GRAM purchase price beside collectible usernames and numbers.
    public static var nftCollectiblePrices: Bool = false
    // Show those prices in USD instead of GRAM ("Collectible Prices - Currency").
    public static var nftCollectiblePricesInUSD: Bool = false
    public static var giftManager: Bool = false
    /// Skip the model/backdrop/symbol roll shown right after an upgrade.
    public static var skipGiftUpgradeRolling: Bool = false
    // "Gifts - Confirm actions with 2FA": require device-owner authentication before protected
    // gift operations, with Telegram Two-Step Verification as a fallback on unprotected devices.
    public static var confirmGiftActionsWithTwoStep: Bool = false
    public static var giftTwoStepScopes: PatchgramGiftTwoStepScope = .all
    // Which credential the confirmation prompt asks for. Defaults to the account's Two-Step
    // Verification password until the user picks otherwise.
    public static var giftTwoStepMethod: PatchgramGiftGuardMethod = .twoStep

    // "Appearance — Paid Visuals": hide Telegram's paid-visual surfaces. Read deep in the rendering /
    // URL-resolution stack, mirrored here from PatchgramSettings like the other UI flags.
    public static var disablePaidVisualsPremium: Bool = false
    public static var disablePaidVisualsBusiness: Bool = false
    public static var disablePaidVisualsStars: Bool = false
    public static var disablePaidVisualsGifts: Bool = false
    public static var ratingDefaultView: Int32 = 0
    public static var ratingShowRemaining: Bool = false
    public static var disablePaidVisualsRating: Bool = false
    public static var disablePaidVisualsMoney: Bool = false
    public static var hideMoneyNotifications: Bool = false

    // "Appearance — Paid Visuals — AI": hide all AI buttons/entry points across the app. Grouped with
    // the paid-visual toggles in the UI even though it is not itself a paid feature.
    public static var hideAIButtons: Bool = false

    // "Appearance — Paid Visuals — Custom Verification": hide Telegram's custom "verified by an
    // organization/bot" verification (the verificationIconFileId icon + the "verified by …"
    // description/plaques). Does NOT affect the standard blue checkmark or Patchgram verification.
    public static var hideCustomVerification: Bool = false

    /// Keep Telegram's frozen-account warning visible when custom verification is hidden.
    public static func shouldHideCustomVerification(_ verification: PeerVerification) -> Bool {
        let isFrozenAccountWarning = verification.botId == EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(777000))
            && verification.description == "The account was frozen"
        return self.hideCustomVerification && !isFrozenAccountWarning
    }

    // "Other Profiles — Hide Blocked Messages": leave messages written by a blocked person out of
    // the chat, out of what a reply to one of them shows, and out of the chat list preview.
    //
    // Premium, and gated the way the other suppressions here are: what the user chose is kept
    // whatever happens to the subscription, and only the effective value answers false without one,
    // so the setting comes back as it was rather than needing to be found and switched on again.
    //
    // The preference remains stored, but effective suppression requires a current verified lease.
    @usableFromInline static var hideBlockedMessagesValue = false
    @inlinable @inline(__always) public static var hideBlockedMessages: Bool {
        get {
            return hideBlockedMessagesValue && hasPremiumFeature(.accounts)
        }
        set {
            let wasEffective = hideBlockedMessages
            hideBlockedMessagesValue = newValue
            if hideBlockedMessages != wasEffective {
                bumpBlockedPeersVersion()
            }
        }
    }

    // Who is blocked. There is no local store for this — the block list lives on the server and the
    // per-user "is blocked" flag is only cached for people whose full profile has been fetched,
    // which in a group is almost nobody. So it is fetched once per launch and then kept in step with
    // blocking and unblocking done from this device; a block made elsewhere is picked up at the next
    // launch. Held behind a lock because it is read from layout threads while being replaced.
    private static let blockedPeerIdsValue = Atomic<Set<Int64>>(value: Set())

    // Blocking somebody has to take effect where you did it. Nothing in a chat or in the chat list
    // depends on this set, so without a signal to rebuild from, their messages would sit there until
    // something else happened to refresh the screen.
    private static let blockedPeersVersionValue = Atomic<Int32>(value: 0)
    private static let blockedPeersVersionPromise = ValuePromise<Int32>(0, ignoreRepeated: true)
    public static var blockedPeersUpdatedSignal: Signal<Int32, NoError> {
        return blockedPeersVersionPromise.get()
    }

    @usableFromInline static func bumpBlockedPeersVersion() {
        let version = blockedPeersVersionValue.modify { $0 &+ 1 }
        blockedPeersVersionPromise.set(version)
    }

    public static func patchgramSetBlockedPeerIds(_ ids: Set<Int64>) {
        let previous = blockedPeerIdsValue.swap(ids)
        if previous != ids {
            bumpBlockedPeersVersion()
        }
    }

    public static func patchgramSetPeerBlocked(_ id: Int64, blocked: Bool) {
        var changed = false
        let _ = blockedPeerIdsValue.modify { current in
            var current = current
            if blocked {
                changed = current.insert(id).inserted
            } else {
                changed = current.remove(id) != nil
            }
            return current
        }
        if changed {
            bumpBlockedPeersVersion()
        }
    }

    public static func patchgramIsPeerBlocked(_ id: Int64) -> Bool {
        return blockedPeerIdsValue.with { $0.contains(id) }
    }

    // "Round Videos — Start with Rear Camera": begin round-video capture with the rear camera.
    public static var roundVideoRearCamera: Bool = false

    // Ask which camera to use before each round-video recording.
    public static var roundVideoSelectCamera: Bool = false

    // "Round Videos — Force 60 FPS": capture round videos at 60 fps even in Low Power Mode.
    public static var roundVideoForce60FPS: Bool = false

    // Target capture frame rate for round videos. Low Power Mode halves it unless the user
    // has forced 60 fps.
    public static var roundVideoFrameRate: Double {
        if self.roundVideoForce60FPS {
            return 60.0
        }
        return ProcessInfo.processInfo.isLowPowerModeEnabled ? 30.0 : 60.0
    }

    // "Round Videos — Round Video in HD": record and send a video note at 640 rather than Telegram's
    // 400. A note is shown at 212pt at rest and 404pt while it plays, so on a 3x screen 400 is an
    // upscale of up to 3x — that is what makes an ordinary recording look blocky.
    //
    // Off by default. Telegram's inputVideoNote contract allows square H.264 video up to
    // 640x640 and 60 seconds. Keep the encoded dimensions within that range; resolution
    // alone does not determine quality or whether the outgoing round_message flag is set.
    public static var roundVideoHD: Bool = false
    /// Local opt-in for resuming cached voice messages and round videos.
    public static var rememberVoicePlayback: Bool = false

    public static var roundVideoSide: Int32 {
        return self.roundVideoHD ? 640 : 400
    }

    // Bitrate in bits per second. HD reserves more detail per pixel, while 60 fps gets
    // 1.5 times the 30 fps budget to account for inter-frame prediction. Both capture and
    // edited exports use this setting. Keep the existing 4 Mbps ceiling for file size.
    public static var roundVideoBitrate: Int {
        let side = Double(self.roundVideoSide)
        let ratedFrameRate = 30.0 + max(0.0, self.roundVideoFrameRate - 30.0) * 0.5
        let bitsPerPixel = self.roundVideoHD ? 0.20 : 0.14
        return Int(min(max(side * side * ratedFrameRate * bitsPerPixel, 1_000_000.0), 4_000_000.0))
    }

    // "Round Videos — Force x0.5": keep the ultra-wide lens reachable while filming a round video.
    // Only the single-camera session picks a virtual device that owns the ultra-wide, so this
    // forces that session in place of the dual-camera one.
    public static var roundVideoForce05Zoom: Bool = false

    // "Accounts — Other Profiles": put another person's phone, id and usernames behind a spoiler on
    // their profile, each independently. Only other people's — your own rows are governed by the
    // switches above them, and hiding your own from yourself protects nobody.
    public static var otherProfileHidePhone: Bool = false
    public static var otherProfileHideId: Bool = false
    public static var otherProfileHideUsernames: Bool = false

    // The companion to each: keep the value off anything the system captures. It is drawn on the
    // device and left out of screenshots and recordings, so unlike a spoiler it cannot be caught
    // mid-reveal — and unlike removing the row, nothing changes for the person holding the phone.
    public static var otherProfileHidePhoneOnCapture: Bool = false
    public static var otherProfileHideIdOnCapture: Bool = false
    public static var otherProfileHideUsernamesOnCapture: Bool = false

    // The peer ids of the accounts signed in on this device. Display code that has to tell "this is
    // me" from "this is somebody else" — the name fallbacks in LocalizedPeerData, which cannot reach
    // an account context — reads it, because My Profile and Other Profiles hide different things.
    private static let accountPeerIdsLock = NSLock()
    private static var accountPeerIdsValue: Set<Int64> = []
    public static var accountPeerIds: Set<Int64> {
        get {
            accountPeerIdsLock.lock()
            defer { accountPeerIdsLock.unlock() }
            return accountPeerIdsValue
        }
        set {
            accountPeerIdsLock.lock()
            accountPeerIdsValue = newValue
            accountPeerIdsLock.unlock()
        }
    }

    public static func isOwnAccount(_ peerId: Int64) -> Bool {
        // Through the alias first: a preview drawing the account's own message shifts the author's
        // id so the bubble renders as incoming, and asking about the shifted id would answer that
        // this is somebody else — which is how the rank preview came to show a phone number that
        // My Profile had been told to hide.
        let resolvedId = patchgramResolveVerificationAlias(peerId)
        accountPeerIdsLock.lock()
        defer { accountPeerIdsLock.unlock() }
        return accountPeerIdsValue.contains(resolvedId)
    }

    // Set only while Extended essentials is clearing what it saved, and only on the postbox queue the
    // clearing transaction runs on. The attribute merge that keeps the saved material alive across
    // refreshes reads it, so that the one path meant to take it away is not fought by the one meant
    // to protect it.
    public static var extendedCacheIsClearing: Bool = false

    // "Extended essentials — Cache": the ceiling on what the feature keeps, in megabytes. Zero is no
    // ceiling. Trimming happens on a walk of the saved material, so it is checked rarely rather
    // than on every save.
    // "Keep music playing" from Appearance. The setting itself lives in the media-input settings,
    // which the voice recorder has no reach into — it takes the audio session before any of that is
    // resolved — so the answer is mirrored here.
    public static var keepMusicPlayingWhileRecording: Bool = false
    public static var confirmBeforeSendingStickers: Bool = false
    public static var confirmBeforeSendingGIFs: Bool = false
    public static var confirmBeforeSendingVoiceAndRoundMessages: Bool = false

    // "Lowercase mode": the interface starts its lines with a small letter. Read from wherever a
    // string is turned into something on screen, including this fork's own menus.
    public static var lowercaseInterface: Bool = false

    // Extended Essentials' cache policy. The stored values are plain settings; the *effect* (the
    // size/age sweep that deletes kept material) is gated on the getters, so a stored, imported or
    // memory-patched limit does nothing without an active lease.
    private static var extendedCacheLimitMegabytesValue: Int32 = 0
    public static var extendedCacheLimitMegabytes: Int32 {
        get { return extendedCacheLimitMegabytesValue }
        set { extendedCacheLimitMegabytesValue = newValue }
    }

    // The same feature's automatic cleanup: how old kept material may get, in days (zero is never),
    // and the kinds both automatic cleanups leave alone.
    private static var extendedCacheAutoRemovePrivateHoursValue: Int32 = 0
    private static var extendedCacheAutoRemoveGroupHoursValue: Int32 = 0
    private static var extendedCacheAutoRemoveChannelHoursValue: Int32 = 0
    private static var extendedCacheAutoRemoveExcludedKindsValue: Set<Int32> = []
    private static var extendedCachePeerExceptionsValue: [Int64: Int32] = [:]
    public static var extendedCacheAutoRemovePrivateHours: Int32 {
        get { return extendedCacheAutoRemovePrivateHoursValue }
        set { extendedCacheAutoRemovePrivateHoursValue = newValue }
    }
    public static var extendedCacheAutoRemoveGroupHours: Int32 {
        get { return extendedCacheAutoRemoveGroupHoursValue }
        set { extendedCacheAutoRemoveGroupHoursValue = newValue }
    }
    public static var extendedCacheAutoRemoveChannelHours: Int32 {
        get { return extendedCacheAutoRemoveChannelHoursValue }
        set { extendedCacheAutoRemoveChannelHoursValue = newValue }
    }
    public static var extendedCacheAutoRemoveExcludedKinds: Set<Int32> {
        get { return extendedCacheAutoRemoveExcludedKindsValue }
        set { extendedCacheAutoRemoveExcludedKindsValue = newValue }
    }
    public static var extendedCachePeerExceptions: [Int64: Int32] {
        get { return extendedCachePeerExceptionsValue }
        set { extendedCachePeerExceptionsValue = newValue }
    }

    /// The effective cache policy: the stored limits only while the lease is active, otherwise
    /// "no limit, no age, no exceptions" — which makes every sweep a no-op.
    @inlinable @inline(__always) public static var extendedCachePolicyActive: Bool {
        return hasPremiumFeature(.extended)
    }

    // And the third answer: leave the row out of the profile entirely. The account's own profile
    // has its own switches for that, so these apply to other people only.
    public static var otherProfileHidePhoneFull: Bool = false
    public static var otherProfileHideIdFull: Bool = false
    public static var otherProfileHideUsernamesFull: Bool = false

    // Appearance — keyboard button visibility. Existing hide flags retain their stored meaning.
    public static var keyboardAttachButton: Bool = true
    public static var keyboardCommandsButton: Bool = true
    public static var keyboardTTLButton: Bool = true
    public static var keyboardEmojiButton: Bool = true
    public static var keyboardGiftButton: Bool = true
    public static var keyboardAIEditorButton: Bool = true
    public static var hideExpandInputButton: Bool = false

    /// Hides the composer sender selector without changing the selected sending identity.
    public static var hideSendAsButton: Bool = false

    public static var doubleTapToEditMessages: Bool = false
    /// "Edit Text" in the forward options menu (Patchgram → Messages). Read on the main queue
    /// when the menu is built.
    public static var editTextWhenForwarding: Bool = true
    /// "Send Without via @bot" (Patchgram → Messages → Other): an inline bot's result is sent as an ordinary
    /// message with its content instead of through `messages.sendInlineBotResult`, which is what makes the server
    /// mark it "via @bot" (`_internal_outgoingMessageWithChatContextResult`). Read when the message is built.
    public static var sendInlineResultsWithoutVia: Bool = false

    // "Chat Export": the "Export … history" item in a chat profile's ⋯ menu. Paid like the export
    // itself, so a stored or imported `true` shows nothing without an active lease.
    @usableFromInline static var chatExportValue = false
    @inlinable @inline(__always) public static var chatExport: Bool {
        get { return chatExportValue && hasPremiumFeature(.export) }
        set { chatExportValue = newValue }
    }

    /// A plain tap on a message opens its context menu (Patchgram → Messages). Read on the main
    /// queue when a tap ends, so it needs no signal.
    public static var openMessageMenuOnTap: Bool = false
    /// Videos sent as files open in the app's gallery rather than QuickLook (Patchgram → Messages).
    /// Read on the main queue when a file is opened.
    public static var openVideoFilesInGallery: Bool = true
    public static var voiceRecordingButton: Bool = true
    public static var roundVideoRecordingButton: Bool = true
    public static var messageDeletionEffects: Bool = true

    // "Show Profile ID": show the copyable "id" row in a peer's profile. On by default.
    public static var showProfileId: Bool = true

    // "Show Data Center": show the copyable "dc" row (data-center id + city) in a peer's
    // profile. Sub-option of "Show Profile ID"; only effective while it is on. On by default.
    public static var showDataCenter: Bool = true

    // "Data Center next to ID": show the data-center id in brackets after the profile id, e.g.
    // "123456789 (DC 2)", instead of on its own row. Sub-option of "Show Data Center". Off by default.
    public static var showDataCenterWithId: Bool = false

    // "Show Registration Date": show the month a user's account was created, resolved
    // through the Patchgram backend's DateReg proxy. Premium-only and off by default —
    // every uncached peer costs a paid upstream lookup.
    @usableFromInline static var showRegistrationDateValue = false
    @inlinable @inline(__always) public static var showRegistrationDate: Bool {
        get { return showRegistrationDateValue && hasPremiumFeature(.accounts) }
        set { showRegistrationDateValue = newValue }
    }

    // "Show Mutual Contact": add a "Mutual contact" line to the profile of a peer who has you in
    // their contacts too. There is no negative form — the line is simply absent for everybody
    // else, which is also all the server tells us: `mutualContact` is set for contacts only.
    public static var showMutualContact: Bool = true

    // "Show Joined Date": in a channel or group profile, show when this account joined it — the
    // date the server records for your own membership, not the peer's creation date. Only ever
    // about your own membership: there is no such date to show on a user's profile, and none for
    // a channel you have not joined.
    public static var showChannelJoinedDate: Bool = false

    // Context-menu entries, each shown only while its switch in Patchgram → Messages is on.
    public static var contextShowPatchgram: Bool = true
    public static var contextShowSendLogs: Bool = false
    public static var contextShowCopyStickerId: Bool = true
    public static var contextShowEditSticker: Bool = true
    public static var contextShowViewStickerSet: Bool = true
    public static var contextShowAddToFavorites: Bool = true

    // "Ads — Disable ads": suppress all Telegram Ads (sponsored messages in channels/bots/
    // mini-apps via `messages.getSponsoredMessages`, plus sponsored search peers via
    // `contacts.getSponsoredPeers`). The fetch sites short-circuit to an empty result.
    @usableFromInline static var disableAdsValue = false
    @inlinable @inline(__always) public static var disableAds: Bool {
        get { return disableAdsValue && hasPremiumFeature(.ads) }
        set { disableAdsValue = newValue }
    }

    // "Ads — Disable proxy sponsor": suppress the proxy-sponsored (promoted) channel that
    // `help.getPromoData` pins at the top of the chat list. PSAs are left untouched.
    @usableFromInline static var disableProxySponsorValue = false
    @inlinable @inline(__always) public static var disableProxySponsor: Bool {
        get { return disableProxySponsorValue && hasPremiumFeature(.ads) }
        set { disableProxySponsorValue = newValue }
    }

    // "Protected content — Disable TTL": self-destruct / view-once / TTL messages stop disappearing
    // locally (the auto-remove operation is neutralized) AND the server is never told the media was
    // viewed (the `messages.readMessageContents` request is suppressed), so the server-side destruct
    // timer never starts. Distinct from `disableReadMessages` (read-history).
    @usableFromInline static var disableTTLValue = false
    @inlinable @inline(__always) public static var disableTTL: Bool {
        get { return disableTTLValue && hasPremiumFeature(.protectedContent) }
        set { disableTTLValue = newValue }
    }

    // "Media origin": which client outgoing JPEG headers claim to come from, by target id, and the
    // free-text marker used instead. Mirrored for the settings screen to read back; the encoder
    // keeps its own copy, set through ImageCompression, because it lives in a leaf module that
    // cannot see this one.
    // "Show media origin": whether the gallery's more menu names the client that produced the
    // file. Read by the menu helper, which returns no items at all when this is off — an empty
    // row would leave its separator dangling under the last real action.
    public static var showVoiceOrigin: Bool = false
    // Guarded: the recorder and the uploader read these two off the main queue.
    private static let voiceOriginTargetIdValue = Atomic<String>(value: "")
    public static var voiceOriginTargetId: String {
        get { return self.voiceOriginTargetIdValue.with { $0 } }
        set { let _ = self.voiceOriginTargetIdValue.swap(newValue) }
    }
    // "Spoof round video origin" (`PatchgramRoundVideoSpoof`): the client outgoing round videos look recorded by.
    private static let roundVideoOriginTargetIdValue = Atomic<String>(value: "")
    public static var roundVideoOriginTargetId: String {
        get { return self.roundVideoOriginTargetIdValue.with { $0 } }
        set { let _ = self.roundVideoOriginTargetIdValue.swap(newValue) }
    }
    public static var showMediaOrigin: Bool = true
    public static var mediaOriginTargetId: String = ""

    // "Post as channel by default": the peer last chosen in a chat's send-as menu, preselected in
    // every other chat that allows posting as it. Read synchronously from the chat's send-as
    // subscription, which is why it is mirrored here rather than folded into that signal. No premium
    // gate — this one was not asked to have one.
    public static var rememberSendAsPeer: Bool = false
    public static var defaultSendAsPeerId: Int64?

    // "Protected content — Copy/Save protected content": when set, copy-protected ("noforwards")
    // content and paid media are treated as unprotected in the UI, re-enabling Copy / Save / Save to
    // Files / Save GIF / Forward / share. UI-layer only (TelegramUI/GalleryUI guard sites).
    @usableFromInline static var enableCopyProtectedContentValue = false
    @inlinable @inline(__always) public static var enableCopyProtectedContent: Bool {
        get { return enableCopyProtectedContentValue && hasPremiumFeature(.protectedContent) }
        set { enableCopyProtectedContentValue = newValue }
    }

    // "Fix Invisible Name": strip invisible/format characters (soft hyphen, zero-width spaces, bidi
    // controls, BOM) from displayed peer names. Such names produce a degenerate CoreText line that
    // throws the title into the top-left corner; stripping them keeps layout intact. When a name is
    // made entirely of these characters it sanitizes to empty and callers fall back to @username or
    // the phone number (see TelegramCore patchgramSanitizedDisplayName in PatchgramDisplayName.swift and the display sites).
    public static var fixInvisibleName: Bool = true

    // Story controls exposed from Patchgram > Misc. UI flags live here because the
    // affected surfaces are split across independent modules.
    public static var hideStories: Bool = false
    public static var disableSwipeToRecordStory: Bool = false
    public static var warnBeforeViewingStories: Bool = false
    public static var showRepostToStory: Bool = true

    // Suppresses the stories.readStories / stories.incrementStoryViews requests while leaving media
    // loading untouched. A watched story is still marked as watched on this device. The paid effect
    // is the gate on the getter, not the row's visibility: a stored or imported `true` does nothing
    // without an active lease.
    @usableFromInline static var hideMyStoryViewValue = false
    @inlinable @inline(__always) public static var hideMyStoryView: Bool {
        get { return hideMyStoryViewValue && hasPremiumFeature(.extended) }
        set { hideMyStoryViewValue = newValue }
    }

    // "Stories — Save protected stories": a story posted with content protection
    // (`isForwardingDisabled`) stops being treated as protected — the capture-protected secure-layer
    // wrapper comes off, Save to Gallery returns, the story-mention bubble shows the real preview
    // instead of the author's avatar, and share / forward come back by way of
    // `patchgramReuploadableStoryMedia`, which sends the media as the user's own upload rather than
    // as a story reference the server would refuse. Repost stays protected — see
    // EngineStoryItem.isCopyProtected, which is also the seam every consumer reads. The stored flag
    // itself is never rewritten, so turning this off restores protection everywhere without
    // touching cached items.
    @usableFromInline static var enableProtectedStoriesValue = false
    @inlinable @inline(__always) public static var enableProtectedStories: Bool {
        get { return enableProtectedStoriesValue && hasPremiumFeature(.protectedContent) }
        set { enableProtectedStoriesValue = newValue }
    }

    // "Whois": detect bare IPv4 addresses in message text and offer an ip-api.com lookup when an
    // address or a domain link is long-pressed. Read from the message-rendering stack (entity
    // generation), so it is mirrored here like the other UI flags.
    public static var whois: Bool = false

    // Replace outgoing link-only messages with media resolved through Patchgram's Cobalt service.
    public static var downloadTikTokFromLink: Bool = false

    // "Instant View for X post": for x.com / twitter.com link-only messages, send the original link
    // with a preview fronted through fixupx.com.
    public static var instantViewForXPost: Bool = false

    // TikTok "download type": 0 = download the video via Cobalt (original behavior); 1 = instead send
    // the original TikTok link with a video preview fronted through vt.kktiktok.com/{id}. Only consulted
    // when `downloadTikTokFromLink` is enabled.
    public static var tikTokDownloadType: Int32 = 0
    public static var tikTokSourceLink: Bool = true
    // Add the video's description / its author's @username (linked to the profile) to a downloaded
    // TikTok's caption.
    public static var tikTokDescription: Bool = true
    public static var tikTokAuthor: Bool = true
    // Send a downloaded TikTok video as a rich message with a button row instead of a captioned video.
    public static var tikTokRichMessage: Bool = true
    // Downloader (PatchgramSettings.linkDownload*): other sites, video quality (-1 = Auto under 200 MB,
    // 0 = best, else the height), sound (0 = with, 1 = audio only, 2 = without) and audio format (0 = as served, 1 = MP3,
    // 2 = Opus, 3 = OGG, 4 = WAV).
    public static var linkDownloadOtherSites: Bool = false
    public static var linkDownloadVideoQuality: Int32 = -1
    public static var linkDownloadMode: Int32 = 0
    public static var linkDownloadAudioFormat: Int32 = 0
    // Other sites' rich message and source link (TikTok has its own pair above).
    public static var linkDownloadRichMessage: Bool = true
    public static var linkDownloadSourceLink: Bool = true

    // "Calls — Recording calls": show a Record button on the call screen. callRecordingFormat is a
    // PatchgramCallRecordingFormat raw value (0 = m4a/AAC, 1 = wav).
    @usableFromInline static var recordCallsValue = false
    @inlinable @inline(__always) public static var recordCalls: Bool {
        get { return recordCallsValue && hasPremiumFeature(.calls) }
        set { recordCallsValue = newValue }
    }
    public static var callRecordingFormat: Int32 = 0
    // Auto-record a call once it becomes active (default off), and which side(s) to capture
    // (0 = only me, 1 = only interlocutor, 2 = everyone).
    @usableFromInline static var autoRecordCallsValue = false
    @inlinable @inline(__always) public static var autoRecordCalls: Bool {
        get { return autoRecordCallsValue && hasPremiumFeature(.calls) }
        set { autoRecordCallsValue = newValue }
    }
    public static var callRecordingVoiceCapture: Int32 = 2

    private static var callVoiceEffectsRevision: Int32 = 0
    private static let callVoiceEffectsPromise = ValuePromise<Int32>(0, ignoreRepeated: true)

    /// Reapply microphone effects when their settings change during an active call.
    public static var callVoiceEffectsUpdatedSignal: Signal<Int32, NoError> {
        return callVoiceEffectsPromise.get()
    }

    @usableFromInline static func notifyCallVoiceEffectsUpdated() {
        callVoiceEffectsRevision &+= 1
        callVoiceEffectsPromise.set(callVoiceEffectsRevision)
    }

    // "Calls — Custom pitch": real-time pitch shift of the outgoing microphone. `callPitch` is -10...10
    // (0 = neutral). The effective pitch pushed to the call audio device is callPitch when enabled, else 0.
    @usableFromInline static var customCallPitchEnabledValue = false
    @inlinable @inline(__always) public static var customCallPitchEnabled: Bool {
        get { return customCallPitchEnabledValue && hasPremiumFeature(.calls) }
        set {
            guard customCallPitchEnabledValue != newValue else { return }
            customCallPitchEnabledValue = newValue
            notifyCallVoiceEffectsUpdated()
        }
    }
    public static var callPitch: Int32 = 0 {
        didSet {
            if oldValue != callPitch {
                notifyCallVoiceEffectsUpdated()
            }
        }
    }

    // The pitch value actually applied to a call (0 when the feature is disabled).
    public static var effectiveCallPitch: Int32 {
        return customCallPitchEnabled ? callPitch : 0
    }

    // Pitch correction for the outgoing microphone, gated by the calls entitlement.
    @usableFromInline static var callAutoTuneEnabledValue = false
    @inlinable @inline(__always) public static var callAutoTuneEnabled: Bool {
        get { return callAutoTuneEnabledValue && hasPremiumFeature(.calls) }
        set {
            guard callAutoTuneEnabledValue != newValue else { return }
            callAutoTuneEnabledValue = newValue
            notifyCallVoiceEffectsUpdated()
        }
    }
    private static var callAutoTuneKeyValue: Int32 = 0
    public static var callAutoTuneKey: Int32 {
        get { return callAutoTuneKeyValue }
        set {
            let value = min(11, max(0, newValue))
            guard callAutoTuneKeyValue != value else { return }
            callAutoTuneKeyValue = value
            notifyCallVoiceEffectsUpdated()
        }
    }
    private static var callAutoTuneScaleValue: Int32 = 0
    public static var callAutoTuneScale: Int32 {
        get { return callAutoTuneScaleValue }
        set {
            let value = min(2, max(0, newValue))
            guard callAutoTuneScaleValue != value else { return }
            callAutoTuneScaleValue = value
            notifyCallVoiceEffectsUpdated()
        }
    }
    private static var callAutoTuneStrengthValue: Int32 = 100
    public static var callAutoTuneStrength: Int32 {
        get { return callAutoTuneStrengthValue }
        set {
            let value = min(100, max(0, newValue))
            guard callAutoTuneStrengthValue != value else { return }
            callAutoTuneStrengthValue = value
            notifyCallVoiceEffectsUpdated()
        }
    }

    /// The correction amount applied by the audio pipeline, or zero when disabled.
    public static var effectiveCallAutoTuneStrength: Int32 {
        return callAutoTuneEnabled ? callAutoTuneStrength : 0
    }

    // "Calls — Soundpad": Discord-style soundboard mixed into the outgoing call audio.
    // Routing: 0 = the sound is heard by peers and locally, 1 = peers only.
    // Monitor volume is the local playback volume in percent (peers always get full volume).
    @usableFromInline static var soundpadValue = false
    @inlinable @inline(__always) public static var soundpad: Bool {
        get { return soundpadValue && hasPremiumFeature(.calls) }
        set { soundpadValue = newValue }
    }
    public static var soundpadRouting: Int32 = 0
    public static var soundpadMonitorVolume: Int32 = 100

    public static var contextShowSaveForSoundpad: Bool = true

    /// "Settings menu": ids of the stock settings rows and the folder suggestions the user has
    /// switched off. A list of exceptions rather than of what to show, so anything not named here
    /// — including a row added upstream later — stays visible.
    public static var hiddenSettingsRows: Set<String> = []

    public static func showsSettingsRow(_ id: String) -> Bool {
        return !self.hiddenSettingsRows.contains(id)
    }

    // Effective add-account limits when `unlimitedAccounts` is enabled.
    public static let unlimitedAccountsNonPremiumLimit: Int = 1337
    public static let unlimitedAccountsPremiumLimit: Int = 9999
}
