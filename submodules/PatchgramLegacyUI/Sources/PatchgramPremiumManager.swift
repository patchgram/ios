import Foundation
import CryptoKit
import Security
import SwiftSignalKit
import TelegramCore

public struct PatchgramPremiumState: Codable, Equatable {
    public var active: Bool
    public var entitled: Bool?
    public var planId: String?
    public var expiresAt: Date?
    public var leaseExpiresAt: Date?
    public var sourceTelegramId: Int64?
    public var sessionId: String?
    public var activationURL: String?
    public var deviceKeyVersion: Int?

    public init(
        active: Bool,
        entitled: Bool?,
        planId: String?,
        expiresAt: Date?,
        leaseExpiresAt: Date? = nil,
        sourceTelegramId: Int64?,
        sessionId: String?,
        activationURL: String?,
        deviceKeyVersion: Int? = nil
    ) {
        self.active = active
        self.entitled = entitled
        self.planId = planId
        self.expiresAt = expiresAt
        self.leaseExpiresAt = leaseExpiresAt
        self.sourceTelegramId = sourceTelegramId
        self.sessionId = sessionId
        self.activationURL = activationURL
        self.deviceKeyVersion = deviceKeyVersion
    }

    private enum CodingKeys: String, CodingKey {
        case active, entitled, planId, expiresAt, leaseExpiresAt, sourceTelegramId, sessionId, activationURL, deviceKeyVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.active = try container.decodeIfPresent(Bool.self, forKey: .active) ?? false
        self.entitled = try container.decodeIfPresent(Bool.self, forKey: .entitled)
        self.planId = try container.decodeIfPresent(String.self, forKey: .planId)
        self.expiresAt = try container.decodeIfPresent(Date.self, forKey: .expiresAt)
        self.leaseExpiresAt = try container.decodeIfPresent(Date.self, forKey: .leaseExpiresAt)
        self.sourceTelegramId = try container.decodeIfPresent(Int64.self, forKey: .sourceTelegramId)
        self.sessionId = try container.decodeIfPresent(String.self, forKey: .sessionId)
        self.activationURL = try container.decodeIfPresent(String.self, forKey: .activationURL)
        self.deviceKeyVersion = try container.decodeIfPresent(Int.self, forKey: .deviceKeyVersion)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.active, forKey: .active)
        try container.encodeIfPresent(self.entitled, forKey: .entitled)
        try container.encodeIfPresent(self.planId, forKey: .planId)
        try container.encodeIfPresent(self.expiresAt, forKey: .expiresAt)
        try container.encodeIfPresent(self.leaseExpiresAt, forKey: .leaseExpiresAt)
        try container.encodeIfPresent(self.sourceTelegramId, forKey: .sourceTelegramId)
        try container.encodeIfPresent(self.sessionId, forKey: .sessionId)
        try container.encodeIfPresent(self.activationURL, forKey: .activationURL)
        try container.encodeIfPresent(self.deviceKeyVersion, forKey: .deviceKeyVersion)
    }

    public static let inactive = PatchgramPremiumState(
        active: false,
        entitled: false,
        planId: nil,
        expiresAt: nil,
        leaseExpiresAt: nil,
        sourceTelegramId: nil,
        sessionId: nil,
        activationURL: nil,
        deviceKeyVersion: nil
    )
}

private struct PatchgramPremiumStatusResponse: Decodable {
    let active: Bool
    let planId: String?
    let expiresAt: String?
}

private struct PatchgramPremiumChallengeResponse: Decodable {
    let challengeId: String
    let activationUrl: String
    let expiresAt: String
    let status: String
    let token: String?
    let premium: PatchgramPremiumStatusResponse?
}

private struct PatchgramAppStoreRedeemResponse: Codable {
    let claimId: String
    let status: String
    let reason: String?
    let activationUrl: String
}

private struct PatchgramAppStoreClaimResponse: Codable {
    let status: String
    let reason: String?
}

private struct PatchgramPremiumRefreshResponse: Decodable {
    let token: String
    let premium: PatchgramPremiumStatusResponse
}

private struct PatchgramPremiumProtocolError: Decodable {
    let error: String
    let code: String
}

private struct PatchgramPremiumRepairChallenge: Decodable {
    let challengeId: String
    let challenge: String
    let expiresAt: String
}

private struct PatchgramPremiumRepairResponse: Decodable {
    let repaired: Bool
    let attestKeyId: String
}

private struct PatchgramPremiumEntitlementResponse: Decodable {
    let entitled: Bool
}

private struct PatchgramPremiumRegistrationResponse: Decodable {
    let found: Bool
    let month: Int32?
    let year: Int32?
    let accuracyPercent: Int32?
}

/// One of the account's badges, including the read-only primary badge in the editor.
public struct PatchgramOwnBadgeItem: Equatable, Decodable {
    public var isPrimary: Bool { self.id == "primary" }
    public let id: String
    /// `"left"` or `"right"`.
    public let placement: String
    public let customEmojiId: String?
    public let title: String?
    public let description: String?
    public let hidden: Bool

    private enum CodingKeys: String, CodingKey {
        case id
        case placement
        case customEmojiId
        case title
        case description
        case hidden
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.placement = (try container.decodeIfPresent(String.self, forKey: .placement)) ?? "right"
        self.customEmojiId = try container.decodeIfPresent(String.self, forKey: .customEmojiId)
        self.title = try container.decodeIfPresent(String.self, forKey: .title)
        self.description = try container.decodeIfPresent(String.self, forKey: .description)
        self.hidden = (try container.decodeIfPresent(Bool.self, forKey: .hidden)) ?? false
    }

    public var customEmojiFileId: Int64? {
        return self.customEmojiId.flatMap(Int64.init)
    }
}

private struct PatchgramOwnBadgesResponse: Decodable {
    let telegramId: String
    let items: [PatchgramOwnBadgeItem]
}

private struct PatchgramRedoLayoutResponse: Decodable {
    let telegramId: String
    let layout: [PatchgramRedoLayoutEntry]
}

private struct PatchgramPremiumKeyManifest: Codable {
    let version: Int
    let keyId: String
    let algorithm: String
    let publicKey: String
    let validFrom: String
    let validUntil: String
    let signature: String
}

private struct PatchgramPremiumEncryptedEnvelope: Encodable {
    let version: Int
    let keyId: String
    let requestId: String
    let timestamp: Int64
    let ephemeralPublicKey: String
    let nonce: String
    let ciphertext: String
    let tag: String
    let signature: String
    /// Apple App Attest assertion over the same proof message the device key signs. It rides on the
    /// envelope rather than inside the payload because the proof message only exists once the
    /// payload has been encrypted. Absent when App Attest is unavailable on this device.
    let assertion: String?
}

private struct PatchgramPremiumSignedResponse: Decodable {
    let requestId: String
    let payload: String
    let signature: String
}

/// App-wide Premium state. The server owns the entitlement; this object only
/// How an attempt to turn a paid App Store transaction into a subscription ended.
///
/// `.rejected` is terminal — the transaction will never be honoured, so the caller finishes it and
/// stops asking. `.failed` is not: the network, the server or the user's patience gave out, and the
/// transaction stays unfinished so the next launch can try again.
public enum PatchgramAppStoreRedemptionOutcome: Equatable {
    case granted
    case rejected(String?)
    case failed
}

/// caches the last short-lived result and projects it into PatchgramRuntime.
public final class PatchgramPremiumManager {
    public static let shared = PatchgramPremiumManager()

    private static let defaultsKey = "patchgram.premium.state"
    private static let activationChallengeDefaultsKey = "patchgram.premium.activation.challengeId"
    private static let activationDeviceVersionDefaultsKey = "patchgram.premium.activation.deviceKeyVersion"
    private static let manifestDefaultsKey = "patchgram.premium.crypto.manifest"
    private static let manifestVersionDefaultsKey = "patchgram.premium.crypto.manifest.version"
    private static let legacyDeviceKeyService = "cc.patchgram.premium"
    private static let legacyDeviceKeyAccount = "device-signing-key-v1"
    private static let secureEnclaveDeviceKeyTag = "cc.patchgram.premium.device-signing-key-v2"
    private static let accountEntitlementDefaultsKey = "patchgram.premium.accountEntitlement"
    private let appAttest: PatchgramAppAttest
    private let defaults: UserDefaults
    private let deviceSigningKeyProvider: ((Bool) -> DeviceSigningKey?)?
    private let statePromise: ValuePromise<PatchgramPremiumState>
    private var stateValue: PatchgramPremiumState
    // Last known answer of "does one of the local accounts have Premium", persisted so
    // the settings row does not flicker in on every cold start while the check runs.
    private let accountEntitlementPromise: ValuePromise<Bool>
    private var accountEntitlementGeneration = 0
    private var started = false
    // Set by `clear()` only: the launch's own clear always runs (PatchgramPremiumIdleCheck).
    private var clearedThisLaunch = false
    private var pollGeneration = 0
    private var localAccountIds = Set<Int64>()
    private var entitledAccountIds = Set<Int64>()
    private var lastPrimaryAccountId: Int64?
    private var recentAccountIds: [Int64] = []

    public func resolveActivationAccount(currentId: Int64, completion: @escaping (Int64?) -> Void) {
        self.refreshAccountEntitlement { [weak self] in
            guard let self else { completion(nil); return }
            let eligible = self.entitledAccountIds.intersection(self.localAccountIds)
            if eligible.contains(currentId) {
                completion(currentId)
            } else {
                completion(self.recentAccountIds.first(where: { eligible.contains($0) }) ?? eligible.sorted().first)
            }
        }
    }
    private var entitlementRefreshGeneration = 0
    private var lifecycleGeneration = 0
    private var entitlementPollGeneration = 0
    private var pendingActivationSigningKey: DeviceSigningKey?
    // A challenge minted ahead of the tap. Enrolling a device costs two round trips to Apple's
    // attestation servers — and a fresh App Attest key every time, because Apple refuses to attest
    // the same key twice — so doing it when the button is pressed puts two or three seconds between
    // the press and the bot opening. Doing it when the screen appears puts them somewhere nobody is
    // waiting.
    private var prewarmedChallenge: (response: PatchgramPremiumChallengeResponse, key: DeviceSigningKey, mintedAt: Date)?
    private var isPrewarming = false
    private var cachedManifest: PatchgramPremiumKeyManifest?
    // Invalidates in-flight refresh responses when local access is revoked or expires.
    // All state mutations happen on the main queue; URLSession callbacks hop back before
    // checking this generation.
    private var stateGeneration = 0
    private let requestQueue: PatchgramPremiumRequestQueue
    private var refreshInFlight: (sessionId: String, id: UUID)?
    private var repairInFlight: (sessionId: String, id: UUID)?
    private var pendingActivationChallengeId: String?
    private var challengeMintWaiters: [((PatchgramPremiumChallengeResponse?, DeviceSigningKey?) -> Void)] = []
    private var isMintingChallenge = false

    init(defaults: UserDefaults = .standard, appAttest: PatchgramAppAttest = .shared, requestQueue: PatchgramPremiumRequestQueue = PatchgramPremiumRequestQueue(), deviceSigningKeyProvider: ((Bool) -> DeviceSigningKey?)? = nil) {
        self.appAttest = appAttest
        self.defaults = defaults
        self.requestQueue = requestQueue
        self.deviceSigningKeyProvider = deviceSigningKeyProvider
        self.recentAccountIds = (defaults.array(forKey: "patchgram.premium.recentAccounts") as? [NSNumber] ?? []).map { $0.int64Value }
        var cached: PatchgramPremiumState
        if let data = self.defaults.data(forKey: Self.defaultsKey),
           let value = try? JSONDecoder().decode(PatchgramPremiumState.self, from: data) {
            cached = value
        } else {
            cached = .inactive
        }
        if cached.active {
            cached.active = false
            cached.entitled = true
        }
        self.statePromise = ValuePromise(cached, ignoreRepeated: true)
        self.stateValue = cached
        // Seeded from the last answer the backend gave, and nothing else. A session on this
        // device used to count as proof of a subscription, which made the Premium row permanent:
        // a session outlives the subscription that created it, so once activated the row never
        // went away again even with no subscriber signed in.
        self.accountEntitlementPromise = ValuePromise(
            self.defaults.bool(forKey: Self.accountEntitlementDefaultsKey),
            ignoreRepeated: true
        )
        // Cached binding data supports recovery, but never authorizes paid capabilities.
        if cached.activationURL != nil {
            self.pendingActivationChallengeId = self.defaults.string(forKey: Self.activationChallengeDefaultsKey)
        }
        if let sessionId = cached.sessionId { self.appAttest.adoptLegacyKey(sessionId: sessionId) }
        self.applyRuntime(cached)
    }

    public var state: Signal<PatchgramPremiumState, NoError> {
        return self.statePromise.get()
    }

    public var currentState: PatchgramPremiumState {
        return self.stateValue
    }

    // Whether any Telegram account signed in on this device has a Premium entitlement
    // on the backend — a visibility hint, kept apart from the state above because it
    // proves nothing about *this device* and must never gate a feature.
    //
    // It exists so the settings screen can hide the Premium row from people who never
    // bought anything, without hiding it from a buyer who has not activated this device
    // yet: that row is the only way to start activation, and entitlement cannot be
    // discovered from a device that has no session (see refreshEntitlement).
    public var accountEntitlement: Signal<Bool, NoError> {
        return self.accountEntitlementPromise.get()
    }

    public func start() {
        guard !self.started else { return }
        self.started = true
        // Before the cold-launch revocation below: "Always offline" keeps the presence held while
        // this device's session waits for its lease (PatchgramRuntime.premiumDeviceSessionPresent).
        PatchgramRuntime.premiumDeviceSessionPresent = self.currentState.sessionId != nil
        self.expireCachedStateIfNeeded()
        self.restoreSavedSubscriptionIfNeeded()
        if let challengeId = self.pendingActivationChallengeId {
            self.pendingActivationSigningKey = self.deviceSigningKey(preferLegacy: self.defaults.integer(forKey: Self.activationDeviceVersionDefaultsKey) != 2)
            self.pollGeneration += 1
            self.poll(challengeId: challengeId, generation: self.pollGeneration)
        }
        if let sessionId = self.currentState.sessionId {
            self.refresh(sessionId: sessionId)
        }
        self.refreshAccountEntitlement()
        self.scheduleEntitlementPoll()
    }

    public func beginActivation(deviceName: String? = nil, completion: @escaping (URL?) -> Void) {
        self.challengeForActivation { [weak self] response, signingKey in
            guard let self, let response, let signingKey, let activationURL = URL(string: response.activationUrl) else {
                completion(nil)
                return
            }
            self.pendingActivationChallengeId = response.challengeId
            self.defaults.set(response.challengeId, forKey: Self.activationChallengeDefaultsKey)
            self.defaults.set(signingKey.version, forKey: Self.activationDeviceVersionDefaultsKey)
            var state = self.currentState
            state.activationURL = response.activationUrl
            if state.sessionId == nil { state.deviceKeyVersion = signingKey.version }
            self.save(state)
            completion(activationURL)
            // One live poll loop per device — see `beginPolling`.
            self.pollGeneration += 1
            self.poll(challengeId: response.challengeId, generation: self.pollGeneration)
        }
    }

    // Finishes an App Store claim or a device activation with the code the bot sent into the chat of
    // the account that started it. `payload` is the bot `/start` parameter the server handed out
    // (`premium_appstore_<claim>` or `premium_activate_<challenge>`); the code is read back from that
    // account's own chat, which is what proves this app is signed in to it. Unsigned like the
    // redemption: the code is the authentication, and it is single-use.
    public func confirmWithBotCode(payload: String, code: String, completion: @escaping (Bool) -> Void) {
        let urlString: String
        if payload.hasPrefix("premium_appstore_") {
            urlString = PatchgramVerificationConfiguration.premiumAppStoreClaimURLString(String(payload.dropFirst("premium_appstore_".count))) + "/confirm"
        } else if payload.hasPrefix("premium_activate_") {
            urlString = PatchgramVerificationConfiguration.premiumChallengeURLString(String(payload.dropFirst("premium_activate_".count))) + "/confirm"
        } else {
            completion(false)
            return
        }
        guard let url = self.authenticatedURL(urlString) else {
            completion(false)
            return
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30.0)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let headers = PatchgramVerificationConfiguration.apiRequestHeaders {
            for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        }
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["code": code], options: [])
        PatchgramEndpointSession.shared.dataTask(with: request) { [weak self] _, response, _ in
            DispatchQueue.main.async {
                let confirmed = (response as? HTTPURLResponse)?.statusCode == 200
                if confirmed {
                    // The session or the term exists now; the poll loops would find it on their next
                    // tick, this only spares the wait.
                    self?.refreshNow()
                }
                completion(confirmed)
            }
        }.resume()
    }

    // Turns a paid App Store transaction into a subscription.
    //
    // Apple's signature says what was bought; it says nothing about which Telegram account should
    // get it, because the App Store knows an Apple ID and we do not. So the purchase is registered
    // unclaimed and the buyer confirms it in the bot, which is the one place a Telegram identity is
    // handed to us by Telegram rather than asserted by a client. The device challenge minted here
    // rides along, so that single confirmation both grants the term and activates this device.
    //
    // Unsigned, unlike every other Premium call: a first-time buyer has no device session to sign
    // with — one cannot exist before the subscription does — and Apple's signature over the
    // transaction is what the server authenticates instead.
    public func redeemAppStorePurchase(
        signedTransaction: String,
        openConfirmation: @escaping (URL) -> Void,
        completion: @escaping (PatchgramAppStoreRedemptionOutcome) -> Void
    ) {
        self.challengeForActivation { [weak self] challenge, signingKey in
            guard let self else {
                completion(.failed)
                return
            }
            guard let url = self.authenticatedURL(PatchgramVerificationConfiguration.premiumAppStoreRedeemURLString) else {
                completion(.failed)
                return
            }
            var payload: [String: Any] = ["signedTransaction": signedTransaction]
            if let challenge {
                payload["challengeId"] = challenge.challengeId
            }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30.0)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let headers = PatchgramVerificationConfiguration.apiRequestHeaders {
                for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
            }
            request.httpBody = try? JSONSerialization.data(withJSONObject: payload, options: [])

            PatchgramEndpointSession.shared.dataTask(with: request) { data, response, _ in
                DispatchQueue.main.async {
                    guard let httpResponse = response as? HTTPURLResponse else {
                        completion(.failed)
                        return
                    }
                    // A 4xx means this transaction will never be accepted — a forged or replayed
                    // blob, a product we do not sell, a purchase Apple already reversed. Terminal,
                    // so the caller stops holding it open.
                    //
                    // Not every 4xx says that, though. 408, 425 and above all 429 say "not now",
                    // and the Premium endpoints share one per-IP budget with the device polls and
                    // the per-account entitlement checks — so an install with several accounts
                    // signed in can be rate limited in the middle of redeeming. Reading that as a
                    // refusal both showed the buyer a purchase error and *finished* the
                    // transaction, spending a paid receipt on a verdict the server never gave.
                    guard httpResponse.statusCode == 200 else {
                        let isTransient = httpResponse.statusCode >= 500
                            || httpResponse.statusCode == 408
                            || httpResponse.statusCode == 425
                            || httpResponse.statusCode == 429
                        completion(isTransient ? .failed : .rejected(nil))
                        return
                    }
                    guard let data,
                          let decoded = try? JSONDecoder().decode(PatchgramAppStoreRedeemResponse.self, from: data) else {
                        completion(.failed)
                        return
                    }
                    switch decoded.status {
                    case "granted":
                        // Someone already settled it — most likely this buyer, on a previous run.
                        //
                        // Settled is not the same as activated. The term lives on a Telegram
                        // account and the session lives on a device, so a buyer who signed out of
                        // the account that owns the term, or came back on a reinstall, arrives here
                        // with a settled purchase and no session. The challenge minted above is the
                        // way back in, and only the bot can bind it — so the confirmation is opened
                        // on this branch too, not only on the unclaimed one below. Without it this
                        // was a dead end: the poll loop waited on a challenge nobody would ever be
                        // shown, and the buyer kept pressing a button that did nothing.
                        completion(.granted)
                        if let challenge, let signingKey {
                            self.beginPolling(challenge: challenge, signingKey: signingKey)
                            if !self.currentState.active, let confirmationURL = URL(string: decoded.activationUrl) {
                                openConfirmation(confirmationURL)
                            }
                        }
                        return
                    case "rejected", "refunded":
                        completion(.rejected(decoded.reason))
                        return
                    default:
                        break
                    }
                    guard let confirmationURL = URL(string: decoded.activationUrl) else {
                        completion(.failed)
                        return
                    }
                    if let challenge, let signingKey {
                        self.beginPolling(challenge: challenge, signingKey: signingKey)
                    }
                    openConfirmation(confirmationURL)
                    self.pollAppStoreClaim(claimId: decoded.claimId, generation: self.pollGeneration, completion: completion)
                }
            }.resume()
        }
    }

    private func beginPolling(challenge: PatchgramPremiumChallengeResponse, signingKey: DeviceSigningKey) {
        self.pendingActivationChallengeId = challenge.challengeId
        self.pendingActivationSigningKey = signingKey
        self.defaults.set(challenge.challengeId, forKey: Self.activationChallengeDefaultsKey)
        self.defaults.set(signingKey.version, forKey: Self.activationDeviceVersionDefaultsKey)
        var state = self.currentState
        // The poll loop stops as soon as this is nil, so it doubles as the "activation in progress"
        // flag and has to be set before the loop starts.
        state.activationURL = challenge.activationUrl
        if state.sessionId == nil { state.deviceKeyVersion = signingKey.version }
        self.save(state)
        // A device waits on one challenge at a time. Every activation used to start a loop without
        // retiring the one before it, so a buyer who tried twice left two loops running against two
        // challenges — and each one spent requests out of the same per-IP budget the redemption
        // itself needs.
        self.pollGeneration += 1
        self.poll(challengeId: challenge.challengeId, generation: self.pollGeneration)
    }

    // Watches the purchase rather than the device: the challenge poll above only ever reports
    // success, so without this a purchase the server refuses would leave the screen spinning
    // forever instead of saying so.
    private func pollAppStoreClaim(
        claimId: String,
        generation: Int,
        attempt: Int = 0,
        completion: @escaping (PatchgramAppStoreRedemptionOutcome) -> Void
    ) {
        // A subscription that has already landed is the answer, whatever the claim endpoint would
        // say next: the device poll got there first. Checked before the generation guard, because
        // the same `save` that activates the device is what can bump the generation — and reporting
        // a failure on top of a working activation would show an error over a screen that just
        // turned green.
        if self.currentState.active {
            completion(.granted)
            return
        }
        guard generation == self.pollGeneration else {
            completion(.failed)
            return
        }
        // Roughly ten minutes of waiting, which is also when the device challenge expires. Past
        // that the transaction stays unfinished and the next launch picks it up again.
        guard attempt < Self.appStoreClaimPollAttempts else {
            completion(.failed)
            return
        }
        guard let url = self.authenticatedURL(PatchgramVerificationConfiguration.premiumAppStoreClaimURLString(claimId)) else {
            completion(.failed)
            return
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20.0)
        request.httpMethod = "GET"
        if let headers = PatchgramVerificationConfiguration.apiRequestHeaders {
            for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        }
        PatchgramEndpointSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            DispatchQueue.main.async {
                guard let self else {
                    completion(.failed)
                    return
                }
                if self.currentState.active {
                    completion(.granted)
                    return
                }
                guard generation == self.pollGeneration else {
                    completion(.failed)
                    return
                }
                let decoded = data.flatMap { try? JSONDecoder().decode(PatchgramAppStoreClaimResponse.self, from: $0) }
                switch decoded?.status {
                case "granted":
                    completion(.granted)
                case "rejected", "refunded":
                    completion(.rejected(decoded?.reason))
                default:
                    // Still unclaimed, or the check itself failed: a transient error must not read
                    // as a refusal, so keep waiting for the buyer to confirm.
                    let delay = attempt < Self.fastPollAttempts ? Self.fastPollInterval : Self.slowPollInterval
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                        self.pollAppStoreClaim(claimId: claimId, generation: generation, attempt: attempt + 1, completion: completion)
                    }
                }
            }
        }.resume()
    }

    /// Prepares an activation before anybody asks for one. Safe to call on every appearance of the
    /// Premium screen: it does nothing while one is already in flight or still fresh.
    ///
    /// A challenge lives ten minutes server-side; five is used here so a prepared one is never
    /// handed over close enough to expiry to fail on the far side.
    public func prewarmActivation() {
        Queue.mainQueue().async {
            // Never while an activation is in flight: that one owns `pendingActivationSigningKey`,
            // and a challenge minted alongside it would take the field over.
            guard !self.currentState.active, !self.isPrewarming, self.pendingActivationSigningKey == nil,
                  self.freshPrewarmedChallenge() == nil else {
                return
            }
            self.isPrewarming = true
            // The enclosing `async` already holds `self`, and this is a singleton either way.
            //
            // `activating: false` — nobody is waiting on this one yet. The key is installed when
            // the challenge is actually taken (`takePrewarmedChallenge`). Claiming the field here
            // would say an activation was in progress from the moment the Premium screen opened,
            // and `refreshEntitlement` skips its `clear()` for exactly as long as that is true.
            self.mintDeviceChallenge(activating: false) { response, key in
                self.isPrewarming = false
                if let response, let key, self.pendingActivationChallengeId != response.challengeId {
                    self.prewarmedChallenge = (response: response, key: key, mintedAt: Date())
                }
            }
        }
    }

    private func freshPrewarmedChallenge() -> (response: PatchgramPremiumChallengeResponse, key: DeviceSigningKey)? {
        guard let prepared = self.prewarmedChallenge, Date().timeIntervalSince(prepared.mintedAt) < 300.0 else {
            return nil
        }
        return (response: prepared.response, key: prepared.key)
    }

    /// Consumes a prepared challenge if there is one. Each is good for a single activation, so it is
    /// cleared on the way out rather than reused.
    private func takePrewarmedChallenge() -> (response: PatchgramPremiumChallengeResponse, key: DeviceSigningKey)? {
        guard let prepared = self.freshPrewarmedChallenge() else {
            self.prewarmedChallenge = nil
            return nil
        }
        self.prewarmedChallenge = nil
        self.pendingActivationSigningKey = prepared.key
        self.pendingActivationChallengeId = prepared.response.challengeId
        return prepared
    }

    /// Mints a challenge, or hands over one prepared earlier. The callers below cannot tell the
    /// difference except in how long it takes.
    private func challengeForActivation(completion: @escaping (PatchgramPremiumChallengeResponse?, DeviceSigningKey?) -> Void) {
        if let prepared = self.takePrewarmedChallenge() {
            completion(prepared.response, prepared.key)
            return
        }
        self.mintDeviceChallenge(completion: completion)
    }

    // Mints a device challenge and hands back the raw response. Split out of `beginActivation`
    // because redeeming an App Store purchase needs the challenge *id* rather than the activation
    // link: the buyer confirms the purchase in the bot, and the same tap activates the device that
    // paid for it, so both have to travel together.
    private func mintDeviceChallenge(
        deviceName: String? = nil,
        activating: Bool = true,
        completion: @escaping (PatchgramPremiumChallengeResponse?, DeviceSigningKey?) -> Void
    ) {
        self.challengeMintWaiters.append { response, key in
            if activating, let response, let key {
                self.pendingActivationSigningKey = key
                self.pendingActivationChallengeId = response.challengeId
            }
            completion(response, key)
        }
        guard !self.isMintingChallenge else { return }
        self.isMintingChallenge = true
        let generation = self.stateGeneration
        let finish: (PatchgramPremiumChallengeResponse?, DeviceSigningKey?) -> Void = { response, key in
            self.isMintingChallenge = false
            let waiters = self.challengeMintWaiters
            self.challengeMintWaiters.removeAll()
            let isCurrent = generation == self.stateGeneration
            for waiter in waiters { waiter(isCurrent ? response : nil, isCurrent ? key : nil) }
        }
        guard let url = self.authenticatedURL(PatchgramVerificationConfiguration.premiumChallengesURLString),
              let signingKey = self.deviceSigningKey(),
              let publicKeyRepresentation = signingKey.publicKeyRepresentation else {
            finish(nil, nil)
            return
        }
        let devicePublicKey = publicKeyRepresentation.base64EncodedString()
        let requestId = self.appAttest.enrolmentRequestId(devicePublicKey: devicePublicKey)
        self.appAttest.attest(requestId: requestId, devicePublicKey: devicePublicKey) { result in
            guard generation == self.stateGeneration else { finish(nil, nil); return }
            var payload: [String: Any] = ["publicKey": devicePublicKey, "deviceName": deviceName ?? PatchgramDeviceDescription.current, "attestRecovery": true]
            switch result {
            case let .success(attested):
                payload["attestation"] = attested.attestation
                payload["attestKeyId"] = attested.keyId
            case .failure(.unsupported):
                break // The enforced backend decides whether this device can enroll.
            case .failure:
                finish(nil, nil)
                return
            }
            let accept: (Data?, URLResponse?, String?, URL) -> Bool = { data, response, responseRequestId, responseURL in
                guard generation == self.stateGeneration, (response as? HTTPURLResponse)?.statusCode == 200,
                      let data,
                      let decoded = self.signedResponse(data, requestId: responseRequestId, method: "POST", path: responseURL.path, type: PatchgramPremiumChallengeResponse.self),
                      decoded.challengeId == requestId else { return false }
                guard decoded.status != "expired" else {
                    self.appAttest.discardActivation(challengeId: requestId)
                    return false
                }
                self.appAttest.bindActivation(requestId: requestId, challengeId: decoded.challengeId)
                finish(decoded, signingKey)
                return true
            }
            self.sendEncryptedRequest(method: "POST", url: url, payload: payload, signingKey: signingKey, requestId: requestId, requiresAssertion: false) { data, response, _, responseRequestId in
                guard generation == self.stateGeneration else { finish(nil, nil); return }
                if accept(data, response, responseRequestId, url) { return }
                // The server may have created this known challenge before its reply was lost.
                // Poll with the pending key and a fresh proof nonce rather than replacing it.
                guard let pollURL = self.authenticatedURL(PatchgramVerificationConfiguration.premiumChallengePollURLString(requestId)) else { finish(nil, nil); return }
                self.sendEncryptedRequest(method: "POST", url: pollURL, payload: ["challengeId": requestId], signingKey: signingKey) { data, response, _, responseRequestId in
                    if !accept(data, response, responseRequestId, pollURL) { finish(nil, nil) }
                }
            }
        }
    }

    /// Synchronously closes expired access before foreground work, then coalesces a renewal.
    public func revalidateAndRefresh() {
        PatchgramRuntime.revalidatePremiumLease()
        if self.currentState.active, PatchgramRuntime.currentPremiumLeaseDeadline == nil {
            self.expireLease()
        }
        self.refreshNow()
    }

    public func refreshNow() {
        self.refreshAccountEntitlement()
        guard let sessionId = self.currentState.sessionId else {
            self.refreshEntitlement(accountIds: self.localAccountIds)
            return
        }
        self.refresh(sessionId: sessionId)
    }

    public func updateLocalAccountIds(_ ids: Set<Int64>, primaryId: Int64?) {
        if let primaryId, primaryId != self.lastPrimaryAccountId {
            self.lastPrimaryAccountId = primaryId
            self.recentAccountIds.removeAll { $0 == primaryId || !ids.contains($0) }
            self.recentAccountIds.insert(primaryId, at: 0)
            self.defaults.set(self.recentAccountIds.map { NSNumber(value: $0) }, forKey: "patchgram.premium.recentAccounts")
        }
        let changed = self.localAccountIds != ids
        self.localAccountIds = ids
        if changed {
            // Signing into (or out of) an account changes the answer, and this is the
            // only place the manager learns about it.
            self.refreshAccountEntitlement()
        }
        guard let sourceTelegramId = self.currentState.sourceTelegramId,
              self.currentState.active,
              !ids.contains(sourceTelegramId) else {
            if self.currentState.sessionId == nil {
                self.refreshEntitlement(accountIds: ids)
            }
            return
        }
        self.deactivateThisDevice { [weak self] in
            guard let self else { return }
            self.refreshEntitlement(accountIds: self.localAccountIds)
        }
    }

    // Asks the backend whether any locally signed-in account owns Premium. A failed or
    // offline check keeps the previous answer rather than reporting "not entitled":
    // hiding the row on a flaky network would strand a buyer with no way to activate.
    private func refreshAccountEntitlement(completion: (() -> Void)? = nil) {
        let ids = self.localAccountIds.filter { $0 > 0 }.sorted()
        guard !ids.isEmpty else {
            self.entitledAccountIds = []
            self.updateAccountEntitlement(false)
            completion?()
            return
        }
        self.accountEntitlementGeneration += 1
        let generation = self.accountEntitlementGeneration
        var remaining = ids.count
        var entitled = false
        var anyFailed = false
        // `answered == false` means the backend was not reached, which is not the same
        // as "no subscription" — in that case the previous answer is left in place.
        let finishOne: (_ value: Bool, _ answered: Bool) -> Void = { [weak self] value, answered in
            guard let self else { return }
            entitled = entitled || value
            anyFailed = anyFailed || !answered
            remaining -= 1
            guard remaining <= 0 else {
                return
            }
            guard generation == self.accountEntitlementGeneration else {
                if let completion { self.refreshAccountEntitlement(completion: completion) }
                return
            }
            completion?()
            if entitled {
                self.updateAccountEntitlement(true)
            } else if !anyFailed {
                self.updateAccountEntitlement(false)
            }
        }
        for id in ids {
            guard let url = self.authenticatedURL(PatchgramVerificationConfiguration.premiumEntitlementURLString(telegramId: id)) else {
                finishOne(false, false)
                continue
            }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20.0)
            request.httpMethod = "GET"
            if let headers = PatchgramVerificationConfiguration.apiRequestHeaders {
                for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
            }
            PatchgramEndpointSession.shared.dataTask(with: request) { data, response, _ in
                DispatchQueue.main.async {
                    guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200,
                          let data,
                          let decoded = try? JSONDecoder().decode(PatchgramPremiumEntitlementResponse.self, from: data) else {
                        finishOne(false, false)
                        return
                    }
                    if generation == self.accountEntitlementGeneration {
                        if decoded.entitled { self.entitledAccountIds.insert(id) }
                        else { self.entitledAccountIds.remove(id) }
                    }
                    finishOne(decoded.entitled, true)
                }
            }.resume()
        }
    }

    private func updateAccountEntitlement(_ value: Bool) {
        self.defaults.set(value, forKey: Self.accountEntitlementDefaultsKey)
        self.accountEntitlementPromise.set(value)
    }

    private func scheduleEntitlementPoll() {
        self.entitlementPollGeneration += 1
        let generation = self.entitlementPollGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 30.0) { [weak self] in
            guard let self, self.started, generation == self.entitlementPollGeneration else { return }
            if let sessionId = self.currentState.sessionId {
                self.refresh(sessionId: sessionId)
            } else {
                self.refreshEntitlement(accountIds: self.localAccountIds)
            }
            self.scheduleEntitlementPoll()
        }
    }

    public func deactivateThisDevice(completion: (() -> Void)? = nil) {
        guard let sessionId = self.currentState.sessionId,
              let url = self.authenticatedURL(PatchgramVerificationConfiguration.premiumSessionRevokeURLString(sessionId)),
              let signingKey = self.deviceKeyForCurrentSession() else {
            self.clear()
            completion?()
            return
        }
        // Revoke local access before waiting for the network response. This keeps every
        // premium-gated runtime feature disabled immediately after the user disconnects
        // the device, even if the server request is delayed or temporarily unavailable.
        self.clear()
        self.sendEncryptedRequest(method: "POST", url: url, payload: ["sessionId": sessionId], signingKey: signingKey) { _, _, _, _ in
            completion?()
        }
    }

    private func refresh(sessionId: String) {
        guard self.currentState.sessionId == sessionId,
              self.refreshInFlight?.sessionId != sessionId,
              self.repairInFlight?.sessionId != sessionId else { return }
        if self.appAttest.isSupported && (self.appAttest.pendingRepair(sessionId: sessionId) != nil || self.appAttest.needsRepair(sessionId: sessionId)) {
            self.repairAppAttest(sessionId: sessionId)
            return
        }
        self.performRefresh(sessionId: sessionId)
    }

    private func performRefresh(sessionId: String) {
        guard let url = self.authenticatedURL(PatchgramVerificationConfiguration.premiumSessionRefreshURLString(sessionId)),
              let signingKey = self.deviceKeyForCurrentSession() else { return }
        let generation = self.stateGeneration
        let operationId = UUID()
        self.refreshInFlight = (sessionId, operationId)
        let requestStartedAt = PatchgramPremiumLeaseClock.now
        self.sendEncryptedRequest(method: "POST", url: url, payload: ["sessionId": sessionId, "attestRecovery": true], signingKey: signingKey) { [weak self] data, response, error, requestId in
            guard let self else { return }
            if self.refreshInFlight?.id == operationId { self.refreshInFlight = nil }
            guard generation == self.stateGeneration, self.currentState.sessionId == sessionId else { return }
            if let failure = error as? PatchgramAppAttest.Failure, case .invalidKey = failure {
                self.suspendLease()
                self.repairAppAttest(sessionId: sessionId)
                return
            }
            if let data, let rejection = self.signedResponse(data, requestId: requestId, method: "POST", path: url.path, type: PatchgramPremiumProtocolError.self) {
                switch rejection.code {
                case PatchgramConst.AppAttest.repairRequiredCode, PatchgramConst.AppAttest.invalidCode:
                    self.appAttest.markRepairRequired(sessionId: sessionId)
                    self.suspendLease()
                    self.repairAppAttest(sessionId: sessionId)
                case PatchgramConst.Premium.sessionInactiveCode:
                    self.retireInactiveSession()
                    self.refreshEntitlement(accountIds: self.localAccountIds)
                default:
                    break
                }
                return
            }
            guard (response as? HTTPURLResponse)?.statusCode == 200, let data, let requestId,
                  let decoded = self.signedResponse(data, requestId: requestId, method: "POST", path: url.path, type: PatchgramPremiumRefreshResponse.self),
                  let state = self.state(from: decoded.premium, token: decoded.token, sessionId: sessionId, requestStartedAt: requestStartedAt),
                  PatchgramRuntime.applyVerifiedPremiumLease(responseData: data, requestId: requestId, method: "POST", path: url.path, sessionId: sessionId, requestStartedAt: requestStartedAt) else {
                // Connectivity, unsigned HTTP errors and malformed replies never erase binding
                // metadata or move the independently enforced runtime deadline.
                self.expireCachedStateIfNeeded()
                return
            }
            self.appAttest.acknowledgeVerifiedLease(sessionId: sessionId)
            self.save(state)
        }
    }

    private func repairAppAttest(sessionId: String) {
        guard self.currentState.sessionId == sessionId, self.repairInFlight?.sessionId != sessionId,
              self.appAttest.isSupported, let signingKey = self.deviceKeyForCurrentSession(),
              let devicePublicKey = signingKey.publicKeyRepresentation?.base64EncodedString(),
              let refreshURL = self.authenticatedURL(PatchgramVerificationConfiguration.premiumSessionRefreshURLString(sessionId)) else { return }
        let pending = self.appAttest.pendingRepair(sessionId: sessionId)
        let reusesPreparedKey = pending?.keyId != nil && (pending?.attestation != nil || (pending?.expiresAt ?? .distantPast) > Date())
        guard reusesPreparedKey || self.appAttest.claimFreshRepair(sessionId: sessionId, now: PatchgramPremiumLeaseClock.now, bootIdentity: PatchgramPremiumLeaseClock.bootIdentity ?? "unknown") else { return }
        let generation = self.stateGeneration
        let operationId = UUID()
        self.repairInFlight = (sessionId, operationId)
        let baseURL = refreshURL.deletingLastPathComponent().appendingPathComponent("attest")
        let finish: (Bool) -> Void = { [weak self] repaired in
            guard let self, self.repairInFlight?.id == operationId else { return }
            self.repairInFlight = nil
            guard generation == self.stateGeneration, self.currentState.sessionId == sessionId else { return }
            if repaired { self.refresh(sessionId: sessionId) }
        }
        // Includes Apple preparation as well as both server calls; no missing callback can pin
        // repair forever. Pending attestation is persisted for retry after ambiguous completion.
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { finish(false) }
        let isCurrent: () -> Bool = { [weak self] in
            guard let self else { return false }
            return generation == self.stateGeneration && self.currentState.sessionId == sessionId && self.repairInFlight?.id == operationId
        }
        let submit: (String, PatchgramAppAttest.Attestation) -> Void = { challengeId, attested in
            guard isCurrent() else { finish(false); return }
            let url = baseURL.appendingPathComponent("repair")
            let payload: [String: Any] = ["sessionId": sessionId, "challengeId": challengeId, "attestKeyId": attested.keyId, "attestation": attested.attestation]
            self.sendEncryptedRequest(method: "POST", url: url, payload: payload, signingKey: signingKey, requiresAssertion: false) { data, response, _, requestId in
                guard isCurrent() else { finish(false); return }
                if let data, (response as? HTTPURLResponse)?.statusCode == 200,
                   let decoded = self.signedResponse(data, requestId: requestId, method: "POST", path: url.path, type: PatchgramPremiumRepairResponse.self),
                   decoded.repaired, decoded.attestKeyId == attested.keyId,
                   self.appAttest.promoteRepair(sessionId: sessionId, challengeId: challengeId, keyId: decoded.attestKeyId) {
                    finish(true)
                    return
                }
                if let data, let rejection = self.signedResponse(data, requestId: requestId, method: "POST", path: url.path, type: PatchgramPremiumProtocolError.self) {
                    if rejection.code == PatchgramConst.Premium.sessionInactiveCode { self.retireInactiveSession() }
                    // Only an authenticated definitive conflict permits retiring retry material.
                    // A lost response may mean the key was installed; retry identical material.
                    if rejection.code == PatchgramConst.AppAttest.repairConflictCode {
                        self.appAttest.discardRepair(sessionId: sessionId, challengeId: challengeId)
                    }
                }
                finish(false)
            }
        }
        let prepare: (String, String, Date) -> Void = { challengeId, challenge, expiresAt in
            guard isCurrent() else { finish(false); return }
            self.appAttest.attestRepair(sessionId: sessionId, challengeId: challengeId, challenge: challenge, expiresAt: expiresAt, devicePublicKey: devicePublicKey) { result in
                guard isCurrent() else { finish(false); return }
                switch result {
                case let .success(attested): submit(challengeId, attested)
                case .failure: finish(false)
                }
            }
        }
        if let pending = self.appAttest.pendingRepair(sessionId: sessionId), let challengeId = pending.challengeId {
            if let keyId = pending.keyId, let attestation = pending.attestation {
                submit(challengeId, PatchgramAppAttest.Attestation(keyId: keyId, attestation: attestation))
                return
            }
            if let challenge = pending.challenge, let expiresAt = pending.expiresAt, expiresAt > Date() {
                prepare(challengeId, challenge, expiresAt)
                return
            }
        }
        let url = baseURL.appendingPathComponent("challenge")
        self.sendEncryptedRequest(method: "POST", url: url, payload: ["sessionId": sessionId], signingKey: signingKey, requiresAssertion: false) { data, response, _, requestId in
            guard isCurrent() else { finish(false); return }
            guard (response as? HTTPURLResponse)?.statusCode == 200, let data,
                  let decoded = self.signedResponse(data, requestId: requestId, method: "POST", path: url.path, type: PatchgramPremiumRepairChallenge.self),
                  let expiresAt = Self.date(from: decoded.expiresAt), expiresAt > Date() else {
                if let data, let rejection = self.signedResponse(data, requestId: requestId, method: "POST", path: url.path, type: PatchgramPremiumProtocolError.self), rejection.code == PatchgramConst.Premium.sessionInactiveCode { self.retireInactiveSession() }
                finish(false)
                return
            }
            prepare(decoded.challengeId, decoded.challenge, expiresAt)
        }
    }

    // The bot binds the challenge about 200ms after the deep link opens, so the very
    // first poll — sent right after the challenge is created — almost always still
    // reads "pending". Poll once a second at first so the binding is picked up while
    // the user is still looking at the screen, then back off: the challenge stays
    // valid for ten minutes and a user who never completes the bot flow should not be
    // polled at that rate for all of it. The proof timestamps no longer have to
    // increase between requests, so the fast cadence cannot trip replay protection.
    private static let fastPollAttempts = 20
    // 20 fast attempts at 1s plus the rest at 5s lands just past the challenge's ten-minute life.
    private static let appStoreClaimPollAttempts = 130
    private static let fastPollInterval: Double = 1.0
    private static let slowPollInterval: Double = 5.0

    private func poll(challengeId: String, generation: Int, attempt: Int = 0) {
        guard generation == self.pollGeneration else { return }
        guard attempt < Self.appStoreClaimPollAttempts else { self.abandonActivation(); return }
        guard let authenticatedURL = self.authenticatedURL(PatchgramVerificationConfiguration.premiumChallengePollURLString(challengeId)),
              let signingKey = self.pendingActivationSigningKey ?? self.deviceKeyForCurrentSession() else { return }
        let stateGeneration = self.stateGeneration
        let requestStartedAt = PatchgramPremiumLeaseClock.now
        self.sendEncryptedRequest(method: "POST", url: authenticatedURL, payload: ["challengeId": challengeId], signingKey: signingKey) { [weak self] data, response, error, requestId in
            guard let self, generation == self.pollGeneration, stateGeneration == self.stateGeneration else { return }
            let decoded = data.flatMap {
                self.signedResponse($0, requestId: requestId, method: "POST", path: authenticatedURL.path, type: PatchgramPremiumChallengeResponse.self)
            }
            if (response as? HTTPURLResponse)?.statusCode == 200,
               let decoded, decoded.challengeId == challengeId, decoded.status == "bound",
               let token = decoded.token, let premium = decoded.premium, let data, let requestId,
               let sessionId = self.sessionId(from: token),
               var state = self.state(from: premium, token: token, sessionId: sessionId, requestStartedAt: requestStartedAt),
               PatchgramRuntime.applyVerifiedPremiumLease(responseData: data, requestId: requestId, method: "POST", path: authenticatedURL.path, sessionId: sessionId, requestStartedAt: requestStartedAt) {
                guard !self.appAttest.isSupported || self.appAttest.promoteActivation(challengeId: challengeId, sessionId: sessionId) else {
                    PatchgramRuntime.clearPremiumAccess(leasePending: true)
                    self.abandonActivation()
                    return
                }
                self.stateGeneration += 1
                self.pendingActivationSigningKey = nil
                self.pendingActivationChallengeId = nil
                self.prewarmedChallenge = nil
                state.deviceKeyVersion = signingKey.version
                state.activationURL = nil
                self.appAttest.acknowledgeVerifiedLease(sessionId: sessionId)
                self.save(state)
                self.defaults.removeObject(forKey: Self.activationChallengeDefaultsKey)
                self.defaults.removeObject(forKey: Self.activationDeviceVersionDefaultsKey)
                self.appAttest.discardActivation(challengeId: challengeId)
                return
            }
            if let failure = error as? PatchgramAppAttest.Failure, case .invalidKey = failure {
                self.abandonActivation()
                return
            }
            // A challenge the server has retired will never be bound, and this loop is the only
            // thing that can notice. Without it the loop ran for the life of the process — one
            // request every five seconds, forever, against a challenge that died ten minutes
            // in — and those requests were enough on their own to trip the per-IP Premium rate
            // limit, which then failed the redemption that was the way out.
            if decoded?.status == "expired" {
                self.abandonActivation()
                return
            }
            guard self.currentState.activationURL != nil else { return }
            let delay = attempt < Self.fastPollAttempts ? Self.fastPollInterval : Self.slowPollInterval
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                self.poll(challengeId: challengeId, generation: generation, attempt: attempt + 1)
            }
        }
    }

    /// Gives up on the activation this device is waiting for.
    ///
    /// Clearing `pendingActivationSigningKey` is the load-bearing half: `refreshEntitlement` skips
    /// its `clear()` while one is held, precisely so a poll in flight is not cut off — which means a
    /// poll that is never retired also pins a state with no session behind it in place for good.
    private func abandonActivation() {
        self.defaults.removeObject(forKey: Self.activationChallengeDefaultsKey)
        self.defaults.removeObject(forKey: Self.activationDeviceVersionDefaultsKey)
        if let challengeId = self.pendingActivationChallengeId { self.appAttest.discardActivation(challengeId: challengeId) }
        self.pendingActivationChallengeId = nil
        self.pendingActivationSigningKey = nil
        self.pollGeneration += 1
        var state = self.currentState
        guard state.activationURL != nil else { return }
        state.activationURL = nil
        self.save(state)
    }

    // Resolves a peer's account creation month through the backend's DateReg proxy.
    //
    // The lookup costs money upstream, so the backend only answers a request that is
    // signed by this device's key and bound to an active Premium session — the same
    // envelope the device endpoints use.
    //
    // `.notFound` and `.unavailable` are deliberately distinct: the backend spaces
    // billed lookups per subscription and answers 429 in between, and treating that
    // like "this account has no date" would blacklist the peer for the rest of the
    // app's lifetime instead of retrying on the next profile open.
    public func requestRegistrationDate(userId: Int64, completion: @escaping (PatchgramRegistrationDateOutcome) -> Void) {
        guard userId > 0,
              let sessionId = self.currentState.sessionId,
              self.currentState.active,
              let url = self.authenticatedURL(PatchgramVerificationConfiguration.premiumRegistrationURLString),
              let signingKey = self.deviceKeyForCurrentSession() else {
            completion(.unavailable)
            return
        }
        let payload: [String: Any] = ["sessionId": sessionId, "userId": "\(userId)"]
        self.sendEncryptedRequest(method: "POST", url: url, payload: payload, signingKey: signingKey) { [weak self] data, response, _, requestId in
            guard let self,
                  let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200,
                  let data,
                  let decoded = self.signedResponse(data, requestId: requestId, method: "POST", path: url.path, type: PatchgramPremiumRegistrationResponse.self) else {
                // Throttled, unauthorized, offline, or an unverifiable response.
                completion(.unavailable)
                return
            }
            guard decoded.found, let month = decoded.month, let year = decoded.year else {
                completion(.notFound)
                return
            }
            completion(.resolved(month: month, year: year, accuracyPercent: decoded.accuracyPercent ?? 0))
        }
    }

    // MARK: Own badges
    //
    // The account's granted badges, and the two things its owner may do to them: hide one, or
    // move it to the other side of their name. Both are stored server-side, so the change is
    // what everyone else sees rather than a local preference.
    //
    // Unlike the registration lookup this does NOT require an active subscription — only a bound
    // device, which is what proves the caller owns the account. The plain Patchgram mark is not
    // a granted badge and never appears here, so it can be neither hidden nor moved.

    public enum OwnBadgeAction {
        case list
        case hide(itemId: String)
        case show(itemId: String)
        case move(itemId: String, placement: String)
        /// The whole visible arrangement in one write — what a drag-and-drop editor produces.
        /// Hidden badges are simply absent from both arrays and stay untouched server-side.
        case arrange(left: [String], right: [String])
    }

    public func updateOwnBadges(action: OwnBadgeAction, completion: @escaping ([PatchgramOwnBadgeItem]?) -> Void) {
        guard let sessionId = self.currentState.sessionId,
              let url = self.authenticatedURL(PatchgramVerificationConfiguration.premiumBadgesURLString),
              let signingKey = self.deviceKeyForCurrentSession() else {
            completion(nil)
            return
        }

        var payload: [String: Any] = ["sessionId": sessionId]
        switch action {
        case .list:
            payload["action"] = "list"
        case let .hide(itemId):
            payload["action"] = "hide"
            payload["itemId"] = itemId
        case let .show(itemId):
            payload["action"] = "show"
            payload["itemId"] = itemId
        case let .move(itemId, placement):
            payload["action"] = "placement"
            payload["itemId"] = itemId
            payload["placement"] = placement
        case let .arrange(left, right):
            payload["action"] = "arrange"
            payload["left"] = left
            payload["right"] = right
        }

        self.sendEncryptedRequest(method: "POST", url: url, payload: payload, signingKey: signingKey) { [weak self] data, response, _, requestId in
            guard let self,
                  let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200,
                  let data,
                  let decoded = self.signedResponse(data, requestId: requestId, method: "POST", path: url.path, type: PatchgramOwnBadgesResponse.self) else {
                completion(nil)
                return
            }
            completion(decoded.items)
        }
    }

    /// Whether the badge editor can talk to the backend at all. Without a bound device there is
    /// no way to prove which account is asking, so the screen offers the binding instead.
    public var canManageOwnBadges: Bool {
        return self.currentState.sessionId != nil && self.deviceKeyForCurrentSession() != nil
    }

    /// Whether the badge editor can act *for this account*. The device session is bound to one
    /// Telegram account and the backend answers "my badges" for that account alone — so with a
    /// different account in front, the editor would be showing, and editing, someone else's set.
    public func canManageOwnBadges(forTelegramId telegramId: Int64) -> Bool {
        return self.canManageOwnBadges && self.currentState.sourceTelegramId == telegramId
    }

    /// The account this device is bound to, if any.
    public var boundTelegramId: Int64? {
        return self.currentState.sessionId != nil ? self.currentState.sourceTelegramId : nil
    }

    // MARK: Redo gift layout
    //
    // Where the owner keeps their Redo gifts among the gifts on their profile. Stored server-side,
    // because everyone who opens the profile sees the same order; like the badge editor it needs a
    // bound device and no subscription.

    /// Stores the layout for the account this device is bound to. Completes on the main queue with
    /// the layout as stored, or nil when the backend could not be reached or refused it.
    public func updateRedoLayout(_ layout: [PatchgramRedoLayoutEntry], completion: @escaping ([PatchgramRedoLayoutEntry]?) -> Void) {
        let finish: ([PatchgramRedoLayoutEntry]?) -> Void = { result in
            if Thread.isMainThread {
                completion(result)
            } else {
                DispatchQueue.main.async {
                    completion(result)
                }
            }
        }
        guard let sessionId = self.currentState.sessionId,
              let url = self.authenticatedURL(PatchgramVerificationConfiguration.premiumRedoLayoutURLString),
              let signingKey = self.deviceKeyForCurrentSession() else {
            finish(nil)
            return
        }
        let payload: [String: Any] = [
            "sessionId": sessionId,
            "layout": layout.map { ["id": $0.id, "after": $0.after] as [String: Any] }
        ]
        self.sendEncryptedRequest(method: "POST", url: url, payload: payload, signingKey: signingKey) { [weak self] data, response, _, requestId in
            guard let self,
                  let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200,
                  let data,
                  let decoded = self.signedResponse(data, requestId: requestId, method: "POST", path: url.path, type: PatchgramRedoLayoutResponse.self) else {
                finish(nil)
                return
            }
            finish(decoded.layout)
        }
    }

    /// Whether the owner of `telegramId` can arrange their Redo gifts from this device: the device
    /// must be bound to that very account, since the backend stores the layout for the bound one.
    public func canManageRedoLayout(forTelegramId telegramId: Int64) -> Bool {
        return self.canManageOwnBadges(forTelegramId: telegramId)
    }

    private func sendEncryptedRequest(
        method: String,
        url: URL,
        payload: [String: Any],
        signingKey: DeviceSigningKey,
        requestId presetRequestId: String? = nil,
        requiresAssertion: Bool = true,
        staleRetry: Bool = false,
        completion: @escaping (Data?, URLResponse?, Error?, String?) -> Void
    ) {
        if !Thread.isMainThread {
            DispatchQueue.main.async {
                self.sendEncryptedRequest(method: method, url: url, payload: payload, signingKey: signingKey, requestId: presetRequestId, requiresAssertion: requiresAssertion, staleRetry: staleRetry, completion: completion)
            }
            return
        }
        let generation = self.stateGeneration
        self.requestQueue.enqueue(timeout: 45, onTimeout: { completion(nil, nil, URLError(.timedOut), nil) }) { ticket in
            guard generation == self.stateGeneration else {
                ticket.complete { completion(nil, nil, URLError(.cancelled), nil) }
                return
            }
            self.performEncryptedRequest(method: method, url: url, payload: payload, signingKey: signingKey, requestId: presetRequestId, requiresAssertion: requiresAssertion, ticket: ticket) { data, response, error, requestId in
                guard ticket.isActive else { return }
                ticket.complete {
                    guard generation == self.stateGeneration else {
                        completion(nil, nil, URLError(.cancelled), requestId)
                        return
                    }
                    if !staleRetry, (response as? HTTPURLResponse)?.statusCode == 409, let data,
                       let rejection = self.signedResponse(data, requestId: requestId, method: method, path: url.path, type: PatchgramPremiumProtocolError.self), rejection.code == PatchgramConst.AppAttest.counterStaleCode {
                        self.sendEncryptedRequest(method: method, url: url, payload: payload, signingKey: signingKey, requiresAssertion: requiresAssertion, staleRetry: true, completion: completion)
                    } else {
                        completion(data, response, error, requestId)
                    }
                }
            }
        }
    }

    private func performEncryptedRequest(
        method: String, url: URL, payload: [String: Any], signingKey: DeviceSigningKey,
        requestId presetRequestId: String?, requiresAssertion: Bool,
        ticket: PatchgramPremiumRequestQueue.Ticket,
        completion: @escaping (Data?, URLResponse?, Error?, String?) -> Void
    ) {
        self.loadManifest { manifest in
            guard ticket.isActive else { return }
            guard let manifest else {
                completion(nil, nil, nil, nil)
                return
            }
            do {
                guard let payloadData = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
                      payloadData.count <= 32 * 1024,
                      let serverPublicKeyData = Data(base64Encoded: manifest.publicKey),
                      serverPublicKeyData.count == 32,
                      let serverPublicKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: serverPublicKeyData) else {
                    completion(nil, nil, nil, nil)
                    return
                }
                let requestId = presetRequestId ?? UUID().uuidString.lowercased()
                let timestamp = Int64(Date().timeIntervalSince1970)
                let ephemeralPrivateKey = Curve25519.KeyAgreement.PrivateKey()
                let ephemeralPublicKey = ephemeralPrivateKey.publicKey.rawRepresentation.base64EncodedString()
                let nonce = AES.GCM.Nonce()
                let nonceData = Data(nonce)
                let nonceString = nonceData.base64EncodedString()
                let aad = Self.envelopeAAD(
                    method: method,
                    path: url.path,
                    keyId: manifest.keyId,
                    requestId: requestId,
                    timestamp: timestamp,
                    ephemeralPublicKey: ephemeralPublicKey,
                    nonce: nonceString
                )
                let salt = Data((PatchgramConst.Premium.envelopeTag + "\n" + manifest.keyId + "\n" + requestId).utf8)
                let symmetricKey = try ephemeralPrivateKey.sharedSecretFromKeyAgreement(with: serverPublicKey)
                    .hkdfDerivedSymmetricKey(
                        using: SHA256.self,
                        salt: salt,
                        sharedInfo: Data(PatchgramConst.Premium.envelopeKeyInfo.utf8),
                        outputByteCount: 32
                    )
                let sealed = try AES.GCM.seal(payloadData, using: symmetricKey, nonce: nonce, authenticating: Data(aad.utf8))
                let ciphertext = sealed.ciphertext.base64EncodedString()
                let tag = sealed.tag.base64EncodedString()
                let proofMessage = [PatchgramConst.Premium.deviceProofTag, aad, ciphertext, tag].joined(separator: "\n")
                guard let signature = signingKey.signature(for: Data(proofMessage.utf8)) else {
                    completion(nil, nil, nil, nil)
                    return
                }
                // App Attest signs the finished proof message, so it can only run here — after the
                // payload is sealed. It is asynchronous and allowed to fail: a device with no App
                // Attest sends the envelope without an assertion, exactly as before, and the server
                // decides whether that is acceptable for this session.
                let sendEnvelope: (String?) -> Void = { assertion in
                    guard ticket.isActive else { return }
                    let envelope = PatchgramPremiumEncryptedEnvelope(
                        version: 1,
                        keyId: manifest.keyId,
                        requestId: requestId,
                        timestamp: timestamp,
                        ephemeralPublicKey: ephemeralPublicKey,
                        nonce: nonceString,
                        ciphertext: ciphertext,
                        tag: tag,
                        signature: signature.base64EncodedString(),
                        assertion: assertion
                    )
                    guard let body = try? JSONEncoder().encode(envelope) else {
                        completion(nil, nil, nil, nil)
                        return
                    }
                    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20.0)
                    request.httpMethod = method
                    request.httpBody = body
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    if let headers = PatchgramVerificationConfiguration.apiRequestHeaders {
                        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
                    }
                    let task = PatchgramEndpointSession.shared.dataTask(with: request) { data, response, error in
                        DispatchQueue.main.async {
                            guard ticket.isActive else { return }
                            completion(data, response, error, requestId)
                        }
                    }
                    ticket.onCancel = { task.cancel() }
                    task.resume()
                }
                let identity: PatchgramAppAttest.Identity?
                if let sessionId = payload["sessionId"] as? String {
                    identity = .session(sessionId)
                } else if let challengeId = payload["challengeId"] as? String {
                    identity = .activation(challengeId)
                } else {
                    identity = nil
                }
                if requiresAssertion, self.appAttest.isSupported, let identity {
                    self.appAttest.assertion(identity: identity, proofMessage: proofMessage) { result in
                        guard ticket.isActive else { return }
                        switch result {
                        case let .success(assertion): sendEnvelope(assertion)
                        case let .failure(error): completion(nil, nil, error, requestId)
                        }
                    }
                } else {
                    sendEnvelope(nil)
                }
            } catch {
                completion(nil, nil, error, nil)
            }
        }
    }

    private func signedResponse<T: Decodable>(
        _ data: Data,
        requestId: String?,
        method: String,
        path: String,
        type: T.Type
    ) -> T? {
        guard let requestId,
              let response = try? JSONDecoder().decode(PatchgramPremiumSignedResponse.self, from: data),
              response.requestId == requestId,
              let signature = Data(base64Encoded: response.signature),
              let root = Data(base64Encoded: PatchgramVerificationConfiguration.premiumManifestRootPublicKey),
              root.count == 32,
              let rootKey = try? Curve25519.Signing.PublicKey(rawRepresentation: root) else {
            return nil
        }
        let message = [PatchgramConst.Premium.responseTag, method.uppercased(), path, response.requestId, response.payload].joined(separator: "\n")
        guard rootKey.isValidSignature(signature, for: Data(message.utf8)),
              let payloadData = response.payload.data(using: .utf8) else {
            return nil
        }
        return try? JSONDecoder().decode(type, from: payloadData)
    }

    private func loadManifest(completion: @escaping (PatchgramPremiumKeyManifest?) -> Void) {
        let now = Date()
        if let cached = self.cachedManifest, self.isUsableManifest(cached, now: now) {
            completion(cached)
            return
        }
        if let data = self.defaults.data(forKey: Self.manifestDefaultsKey),
           let cached = try? JSONDecoder().decode(PatchgramPremiumKeyManifest.self, from: data),
           self.isUsableManifest(cached, now: now) {
            self.cachedManifest = cached
            completion(cached)
            return
        }
        guard let url = self.authenticatedURL(PatchgramVerificationConfiguration.premiumManifestURLString) else {
            completion(nil)
            return
        }
        // Must bypass the cache, as PatchgramWSProxyDomainsManager already does for
        // the sibling endpoint. A 301 is a *permanent* redirect and CFNetwork keeps
        // replaying it from the on-disk cache without ever hitting the network, so a
        // single stray redirect for this URL wedges Premium indefinitely: the request
        // never leaves the device, which is indistinguishable from having no network.
        // The cache lives in the app container, so it survives restarts and reinstalls.
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20.0)
        request.httpMethod = "GET"
        if let headers = PatchgramVerificationConfiguration.apiRequestHeaders {
            for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        }
        // Evict anything already poisoned for this URL on existing installs.
        URLCache.shared.removeCachedResponse(for: request)
        PatchgramEndpointSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            DispatchQueue.main.async {
                guard let self,
                      let data,
                      (response as? HTTPURLResponse)?.statusCode == 200,
                      let manifest = try? JSONDecoder().decode(PatchgramPremiumKeyManifest.self, from: data),
                      self.isUsableManifest(manifest, now: Date()) else {
                    completion(nil)
                    return
                }
                self.cachedManifest = manifest
                self.defaults.set(data, forKey: Self.manifestDefaultsKey)
                self.defaults.set(manifest.version, forKey: Self.manifestVersionDefaultsKey)
                completion(manifest)
            }
        }.resume()
    }

    private func isUsableManifest(_ manifest: PatchgramPremiumKeyManifest, now: Date) -> Bool {
        guard manifest.algorithm == "X25519-HKDF-SHA256-AES-256-GCM",
              manifest.version >= self.defaults.integer(forKey: Self.manifestVersionDefaultsKey),
              let validFrom = Self.date(from: manifest.validFrom),
              let validUntil = Self.date(from: manifest.validUntil),
              validFrom <= now,
              validUntil.timeIntervalSince(now) > 30,
              let publicKey = Data(base64Encoded: manifest.publicKey), publicKey.count == 32,
              let signature = Data(base64Encoded: manifest.signature),
              let root = Data(base64Encoded: PatchgramVerificationConfiguration.premiumManifestRootPublicKey),
              root.count == 32,
              let rootKey = try? Curve25519.Signing.PublicKey(rawRepresentation: root) else {
            return false
        }
        let canonical = [
            PatchgramConst.Premium.keyManifestTag,
            String(manifest.version),
            manifest.keyId,
            manifest.algorithm,
            manifest.publicKey,
            manifest.validFrom,
            manifest.validUntil
        ].joined(separator: "\n")
        return rootKey.isValidSignature(signature, for: Data(canonical.utf8))
    }

    private static func envelopeAAD(
        method: String,
        path: String,
        keyId: String,
        requestId: String,
        timestamp: Int64,
        ephemeralPublicKey: String,
        nonce: String
    ) -> String {
        return [
            PatchgramConst.Premium.envelopeTag,
            method.uppercased(),
            path,
            keyId,
            requestId,
            String(timestamp),
            ephemeralPublicKey,
            nonce
        ].joined(separator: "\n")
    }

    private func state(from premium: PatchgramPremiumStatusResponse, token: String, sessionId: String?, requestStartedAt: Double) -> PatchgramPremiumState? {
        let tokenParts = token.split(separator: ".")
        guard tokenParts.count == 3, tokenParts[2] != "unsigned" else {
            return nil
        }
        guard let claims = Self.tokenClaims(token),
              claims.issuer == "patchgram",
              claims.sessionId == sessionId,
              let sourceTelegramId = claims.telegramId,
              let tokenExpiry = claims.expiresAt,
              let issuedAt = claims.issuedAt,
              let deadline = PatchgramPremiumLeaseClock.deadline(requestStartedAt: requestStartedAt, issuedAt: issuedAt.timeIntervalSince1970, expiresAt: tokenExpiry.timeIntervalSince1970, now: PatchgramPremiumLeaseClock.now),
              premium.active,
              let expiryString = premium.expiresAt,
              let expiresAt = Self.date(from: expiryString),
              expiresAt > Date(),
              let sessionId else {
            return nil
        }
        return PatchgramPremiumState(
            active: true,
            entitled: true,
            planId: premium.planId,
            expiresAt: expiresAt,
            leaseExpiresAt: Date().addingTimeInterval(max(0, deadline - PatchgramPremiumLeaseClock.now)),
            sourceTelegramId: sourceTelegramId,
            sessionId: sessionId,
            activationURL: self.currentState.activationURL,
            deviceKeyVersion: self.currentState.deviceKeyVersion
        )
    }

    private static func tokenClaims(_ token: String) -> (issuer: String, telegramId: Int64?, sessionId: String?, expiresAt: Date?, issuedAt: Date?)? {
        let parts = token.split(separator: ".")
        guard parts.count == 3, let data = Self.decodeBase64URL(String(parts[1])),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let issuer = json["iss"] as? String else {
            return nil
        }
        let telegramId = (json["sub"] as? String).flatMap(Int64.init)
        let sessionId = json["deviceSessionId"] as? String
        let expiresAt: Date?
        if let value = json["exp"] as? NSNumber {
            expiresAt = Date(timeIntervalSince1970: value.doubleValue)
        } else {
            expiresAt = nil
        }
        let issuedAt = (json["iat"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        return (issuer, telegramId, sessionId, expiresAt, issuedAt)
    }

    private func sessionId(from token: String) -> String? {
        let parts = token.split(separator: ".")
        guard parts.count == 3, let data = Self.decodeBase64URL(String(parts[1])),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["deviceSessionId"] as? String
    }

    private func expireCachedStateIfNeeded() {
        PatchgramRuntime.revalidatePremiumLease()
        if self.currentState.active, PatchgramRuntime.currentPremiumLeaseDeadline == nil {
            self.suspendLease(revokeRuntimeAccess: false)
        }
    }

    /// A cold launch starts inactive until the backend answers. When the subscription saved on the
    /// device still covers this session, show it as active right away: the runtime already grants it,
    /// with or without the backend. The 30-second refresh keeps checking it, and a signed answer that
    /// the session is gone still clears everything.
    private func restoreSavedSubscriptionIfNeeded() {
        guard !self.currentState.active, let sessionId = self.currentState.sessionId,
              PatchgramRuntime.premiumOfflineGrantSessionId == sessionId,
              let expiresAt = PatchgramRuntime.premiumOfflineGrantExpiresAt else { return }
        var state = self.currentState
        state.active = true
        state.entitled = true
        state.expiresAt = Date(timeIntervalSince1970: expiresAt)
        state.leaseExpiresAt = nil
        self.save(state, revokeRuntimeAccess: false)
    }

    private func save(_ state: PatchgramPremiumState, revokeRuntimeAccess: Bool = true) {
        self.stateValue = state
        self.statePromise.set(state)
        // Only a signed rejection (retireInactiveSession, clear) removes the session, so connectivity
        // failures and a renewal in flight never release an "Always offline" presence hold.
        if self.started {
            PatchgramRuntime.premiumDeviceSessionPresent = state.sessionId != nil
        }
        if let data = try? JSONEncoder().encode(state) { self.defaults.set(data, forKey: Self.defaultsKey) }
        if revokeRuntimeAccess { self.applyRuntime(state) }
        self.scheduleLifecycle(for: state)
    }

    private func retireInactiveSession() {
        // Binding a replacement in the bot revokes the old session before its first bound poll.
        // An old refresh can observe that revocation first; keep the pending activation alive.
        guard let challengeId = self.pendingActivationChallengeId, let signingKey = self.pendingActivationSigningKey else {
            self.clear()
            return
        }
        self.stateGeneration += 1
        self.pollGeneration += 1
        self.refreshInFlight = nil
        self.repairInFlight = nil
        var state = self.currentState
        state.active = false
        state.sessionId = nil
        state.leaseExpiresAt = nil
        state.deviceKeyVersion = signingKey.version
        self.save(state)
        self.poll(challengeId: challengeId, generation: self.pollGeneration)
    }

    private func clear() {
        if let challengeId = self.pendingActivationChallengeId { self.appAttest.discardActivation(challengeId: challengeId) }
        self.pendingActivationChallengeId = nil
        self.pendingActivationSigningKey = nil
        self.prewarmedChallenge = nil
        self.defaults.removeObject(forKey: Self.activationChallengeDefaultsKey)
        self.defaults.removeObject(forKey: Self.activationDeviceVersionDefaultsKey)
        self.refreshInFlight = nil
        self.repairInFlight = nil
        self.stateGeneration += 1
        self.pollGeneration += 1
        self.save(.inactive)
        self.clearedThisLaunch = true
    }

    private func applyRuntime(_ state: PatchgramPremiumState) {
        // Active state can only preserve an already verified runtime lease. Cached state and
        // presentation metadata never mint authorization.
        // With the session still in place only the lease is pending: the subscription saved on the
        // device stays until its end date. Without a session (deactivated, or the backend's signed
        // answer that it is gone) the saved subscription goes too.
        if !state.active { PatchgramRuntime.clearPremiumAccess(leasePending: state.sessionId != nil, keepsOfflineGrant: state.sessionId != nil) }
    }

    private func scheduleLifecycle(for state: PatchgramPremiumState) {
        self.lifecycleGeneration += 1
        let generation = self.lifecycleGeneration
        guard state.active, let deadline = PatchgramRuntime.currentPremiumLeaseDeadline else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline - PatchgramPremiumLeaseClock.now)) { [weak self] in
            guard let self, generation == self.lifecycleGeneration else { return }
            PatchgramRuntime.revalidatePremiumLease()
            if PatchgramRuntime.currentPremiumLeaseDeadline == nil { self.expireLease() }
        }
    }

    private func refreshEntitlement(accountIds _: Set<Int64>) {
        self.entitlementRefreshGeneration += 1
        // An account id from the local Telegram session is not proof of
        // ownership to this backend. Entitlement discovery is therefore
        // completed only through the bot-bound device challenge flow.
        guard self.currentState.sessionId == nil else { return }
        // An activation in flight has no session yet either, so it lands here every
        // 30 seconds while the user is still completing the bot deep link. Clearing
        // now would bump pollGeneration and drop activationURL, killing the poll loop
        // that is waiting for the challenge to be bound — and the device would never
        // learn about the session the server creates for it, because there is no
        // lookup-by-account path to recover one.
        guard self.pendingActivationSigningKey == nil, !self.isMintingChallenge, !self.isPrewarming else { return }
        // On a device without Premium this runs every 30 seconds for the life of the process, and a clear rewrites the
        // stored state and the revocation files each time. Once one has landed there is nothing to take away until
        // something below changes.
        guard !self.idleCheck().clearIsRedundant else { return }
        self.clear()
    }

    private func idleCheck() -> PatchgramPremiumIdleCheck {
        return PatchgramPremiumIdleCheck(
            clearedThisLaunch: self.clearedThisLaunch,
            stateIsInactive: self.currentState == .inactive,
            hasPendingActivation: self.pendingActivationChallengeId != nil || self.pendingActivationSigningKey != nil || self.prewarmedChallenge != nil || self.isMintingChallenge || self.isPrewarming,
            hasRequestInFlight: self.refreshInFlight != nil || self.repairInFlight != nil,
            deviceSessionPresent: PatchgramRuntime.premiumDeviceSessionPresent,
            runtimeGrantsAccess: PatchgramRuntime.currentPremiumLeaseDeadline != nil,
            revocationIsPersisted: PatchgramRuntime.premiumRevocationIsPersisted
        )
    }

    enum DeviceSigningKey {
        case secureEnclave(SecKey)
        case legacy(P256.Signing.PrivateKey)

        var version: Int {
            switch self {
            case .secureEnclave:
                return 2
            case .legacy:
                return 1
            }
        }

        var publicKeyRepresentation: Data? {
            switch self {
            case let .secureEnclave(privateKey):
                guard let publicKey = SecKeyCopyPublicKey(privateKey),
                      let representation = SecKeyCopyExternalRepresentation(publicKey, nil) else {
                    return nil
                }
                return PatchgramPremiumManager.p256SPKIRepresentation(representation as Data)
            case let .legacy(privateKey):
                return privateKey.publicKey.derRepresentation
            }
        }

        func signature(for data: Data) -> Data? {
            switch self {
            case let .secureEnclave(privateKey):
                var error: Unmanaged<CFError>?
                let signature = SecKeyCreateSignature(privateKey, .ecdsaSignatureMessageX962SHA256, data as CFData, &error)
                error?.release()
                return signature as Data?
            case let .legacy(privateKey):
                return try? privateKey.signature(for: data).derRepresentation
            }
        }
    }

    private func deviceSigningKey(preferLegacy: Bool = false) -> DeviceSigningKey? {
        if let provider = self.deviceSigningKeyProvider { return provider(preferLegacy) }
        #if targetEnvironment(simulator)
        return self.legacyDeviceSigningKey().map(DeviceSigningKey.legacy)
        #else
        if preferLegacy, let legacyKey = self.legacyDeviceSigningKey() {
            return .legacy(legacyKey)
        }
        let tag = Self.secureEnclaveDeviceKeyTag.data(using: .utf8)!
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrApplicationTag as String: tag,
            kSecReturnRef as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
           let item = result, CFGetTypeID(item) == SecKeyGetTypeID() {
            return .secureEnclave(item as! SecKey)
        }

        guard let access = SecAccessControlCreateWithFlags(
            kCFAllocatorDefault,
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            [.privateKeyUsage],
            nil
        ) else {
            return nil
        }
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: tag,
                kSecAttrAccessControl as String: access
            ] as [String: Any]
        ]
        var error: Unmanaged<CFError>?
        let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &error)
        error?.release()
        return privateKey.map(DeviceSigningKey.secureEnclave)
        #endif
    }

    private func deviceKeyForCurrentSession() -> DeviceSigningKey? {
        return self.deviceSigningKey(preferLegacy: self.currentState.deviceKeyVersion != 2)
    }

    private func legacyDeviceSigningKey() -> P256.Signing.PrivateKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.legacyDeviceKeyService,
            kSecAttrAccount as String: Self.legacyDeviceKeyAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
           let data = result as? Data,
           let key = try? P256.Signing.PrivateKey(rawRepresentation: data) {
            return key
        }

        let key = P256.Signing.PrivateKey()
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.legacyDeviceKeyService,
            kSecAttrAccount as String: Self.legacyDeviceKeyAccount,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: key.rawRepresentation
        ]
        guard SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess else {
            return nil
        }
        return key
    }

    private func authenticatedURL(_ string: String) -> URL? {
        return URL(string: string)
    }

    private func suspendLease(revokeRuntimeAccess: Bool = true) {
        guard self.currentState.active else {
            if revokeRuntimeAccess { PatchgramRuntime.clearPremiumAccess(leasePending: self.currentState.sessionId != nil, keepsOfflineGrant: self.currentState.sessionId != nil) }
            return
        }
        var state = self.currentState
        state.active = false
        state.leaseExpiresAt = nil
        self.save(state, revokeRuntimeAccess: revokeRuntimeAccess)
    }

    private func expireLease() {
        guard let sessionId = self.currentState.sessionId else { return }
        self.suspendLease(revokeRuntimeAccess: false)
        self.refresh(sessionId: sessionId)
    }

    private static func date(from value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }

    private static func decodeBase64URL(_ value: String) -> Data? {
        var base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64.append("=") }
        return Data(base64Encoded: base64)
    }

    private static func p256SPKIRepresentation(_ value: Data) -> Data? {
        if value.first == 0x30 {
            return value
        }
        guard value.count == 65, value.first == 0x04 else {
            return nil
        }
        var result = Data([
            0x30, 0x59,
            0x30, 0x13,
            0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01,
            0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07,
            0x03, 0x42, 0x00
        ])
        result.append(value)
        return result
    }
}
