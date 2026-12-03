import CryptoKit
import DeviceCheck
import Foundation
import TelegramCore

/// Session-scoped App Attest identities. Apple preparation never changes the bound key;
/// only a verified backend acknowledgment may promote a pending identity.
final class PatchgramAppAttest {
    static let shared = PatchgramAppAttest()

    enum Failure: Error {
        case unsupported
        case transient
        case invalidKey
        case obsolete
    }

    enum Identity {
        case session(String)
        case activation(String)
    }

    struct Attestation {
        let keyId: String
        let attestation: String
    }

    struct Pending: Codable {
        var scope: String
        let clientData: Data
        var keyId: String?
        var attestation: String?
        let challengeId: String?
        let challenge: String?
        let expiresAt: Date?
        var activationChallengeId: String?
    }

    private struct Active: Codable {
        let sessionId: String
        let keyId: String
        var invalid: Bool
    }

    private struct RepairRetry: Codable {
        let sessionId: String
        let bootIdentity: String
        let attempt: Int
        let nextAttemptAt: Double
    }

    private struct Storage: Codable {
        var active: Active?
        var pending: [String: Pending] = [:]
        var repairRetry: RepairRetry?
    }

    private static let storageKey = "patchgram.premium.appattest.identities.v2"
    private static let legacyKey = "patchgram.premium.appattest.keyId"
    private let defaults: UserDefaults
    private let service: DCAppAttestService
    private var storage: Storage
    private var preparing = Set<String>()

    init(defaults: UserDefaults = .standard, service: DCAppAttestService = .shared) {
        self.defaults = defaults
        self.service = service
        self.storage = defaults.data(forKey: Self.storageKey).flatMap { try? JSONDecoder().decode(Storage.self, from: $0) } ?? Storage()
    }

    var isSupported: Bool { return self.service.isSupported }
    var keyId: String? { return self.storage.active?.keyId ?? self.defaults.string(forKey: Self.legacyKey) }

    /// Existing installs had a single stored key. Adopt it only for the cached bound session.
    func adoptLegacyKey(sessionId: String) {
        guard self.storage.active == nil, let keyId = self.defaults.string(forKey: Self.legacyKey) else { return }
        self.storage.active = Active(sessionId: sessionId, keyId: keyId, invalid: false)
        self.persist()
        self.defaults.removeObject(forKey: Self.legacyKey)
    }

    static func enrolmentClientData(requestId: String, devicePublicKey: String) -> Data {
        return Data([PatchgramConst.AppAttest.enrolmentTag, requestId, devicePublicKey].joined(separator: "\n").utf8)
    }

    static func repairClientData(sessionId: String, challengeId: String, challenge: String, devicePublicKey: String) -> Data {
        return Data([PatchgramConst.AppAttest.repairTag, sessionId, challengeId, challenge, devicePublicKey].joined(separator: "\n").utf8)
    }

    /// Reuse unfinished enrollment input after transient Apple errors or a lost HTTP reply.
    /// The enrollment request id is also the server challenge id, so an ambiguous send can poll it.
    func enrolmentRequestId(devicePublicKey: String) -> String {
        for pending in self.storage.pending.values.sorted(by: { $0.scope < $1.scope }) {
            guard pending.scope.hasPrefix("activation:"), pending.activationChallengeId == nil,
                  let value = String(data: pending.clientData, encoding: .utf8) else { continue }
            let lines = value.components(separatedBy: "\n")
            if lines.count == 3, lines[0] == PatchgramConst.AppAttest.enrolmentTag, lines[2] == devicePublicKey { return lines[1] }
        }
        return UUID().uuidString.lowercased()
    }

    func attest(requestId: String, devicePublicKey: String, completion: @escaping (Result<Attestation, Failure>) -> Void) {
        self.prepare(Pending(scope: "activation:\(requestId)", clientData: Self.enrolmentClientData(requestId: requestId, devicePublicKey: devicePublicKey), keyId: nil, attestation: nil, challengeId: nil, challenge: nil, expiresAt: nil), completion: completion)
    }

    func attestRepair(sessionId: String, challengeId: String, challenge: String, expiresAt: Date, devicePublicKey: String, completion: @escaping (Result<Attestation, Failure>) -> Void) {
        self.prepare(Pending(scope: "repair:\(sessionId)", clientData: Self.repairClientData(sessionId: sessionId, challengeId: challengeId, challenge: challenge, devicePublicKey: devicePublicKey), keyId: nil, attestation: nil, challengeId: challengeId, challenge: challenge, expiresAt: expiresAt), completion: completion)
    }

    func pendingRepair(sessionId: String) -> Pending? {
        // A completed Apple attestation is retained even after challenge expiry: the server may
        // already have committed a repair whose acknowledgment was lost. Retry it verbatim first.
        return self.storage.pending["repair:\(sessionId)"]
    }

    func discardRepair(sessionId: String, challengeId: String) {
        let scope = "repair:\(sessionId)"
        guard self.storage.pending[scope]?.challengeId == challengeId else { return }
        self.storage.pending.removeValue(forKey: scope)
        self.persist()
    }

    func bindActivation(requestId: String, challengeId: String) {
        let oldScope = "activation:\(requestId)"
        guard var pending = self.storage.pending.removeValue(forKey: oldScope) else { return }
        pending.scope = "activation:\(challengeId)"
        pending.activationChallengeId = challengeId
        self.storage.pending[pending.scope] = pending
        self.persist()
    }

    @discardableResult
    func promoteActivation(challengeId: String, sessionId: String) -> Bool {
        // Keep the poll identity until the manager durably saves the matching session. If the
        // process exits between those writes, the same bound acknowledgment can be collected again.
        return self.promote(scope: "activation:\(challengeId)", sessionId: sessionId, expectedKeyId: nil, retainPending: true)
    }

    @discardableResult
    func promoteRepair(sessionId: String, challengeId: String, keyId: String) -> Bool {
        let scope = "repair:\(sessionId)"
        guard self.storage.pending[scope]?.challengeId == challengeId else { return false }
        return self.promote(scope: scope, sessionId: sessionId, expectedKeyId: keyId)
    }

    func discardActivation(challengeId: String) {
        self.storage.pending.removeValue(forKey: "activation:\(challengeId)")
        self.persist()
    }

    /// A signed server rejection can identify a locally usable but server-mismatched key.
    func markRepairRequired(sessionId: String) {
        guard self.storage.active?.sessionId == sessionId else { return }
        self.storage.active?.invalid = true
        self.persist()
    }

    /// Throttle fresh challenges/key creation, including across relaunch. Retrying existing
    /// completed material is exempt: it cannot churn keys and may recover a committed repair.
    func claimFreshRepair(sessionId: String, now: Double, bootIdentity: String) -> Bool {
        guard now.isFinite, now >= 0 else { return false }
        let previous = self.storage.repairRetry
        let sameSessionAndBoot = previous?.sessionId == sessionId && previous?.bootIdentity == bootIdentity
        if sameSessionAndBoot, let previous, now < previous.nextAttemptAt { return false }
        let attempt = sameSessionAndBoot ? min(6, (previous?.attempt ?? 0) + 1) : 1
        let delay = min(900.0, 30.0 * pow(2.0, Double(attempt - 1)))
        self.storage.repairRetry = RepairRetry(sessionId: sessionId, bootIdentity: bootIdentity, attempt: attempt, nextAttemptAt: now + delay)
        self.persist()
        return true
    }

    /// Only an independently verified fresh lease ends a repair failure streak.
    func acknowledgeVerifiedLease(sessionId: String) {
        guard self.storage.repairRetry?.sessionId == sessionId else { return }
        self.storage.repairRetry = nil
        self.persist()
    }

    func needsRepair(sessionId: String) -> Bool {
        guard let active = self.storage.active, active.sessionId == sessionId else { return true }
        return active.invalid
    }

    func assertion(identity: Identity, proofMessage: String, completion: @escaping (Result<String, Failure>) -> Void) {
        guard self.isSupported else { completion(.failure(.unsupported)); return }
        let keyId: String
        switch identity {
        case let .session(sessionId):
            guard let active = self.storage.active, active.sessionId == sessionId, !active.invalid else { completion(.failure(.invalidKey)); return }
            keyId = active.keyId
        case let .activation(challengeId):
            guard let pending = self.storage.pending["activation:\(challengeId)"], pending.attestation != nil, let pendingKey = pending.keyId else { completion(.failure(.invalidKey)); return }
            keyId = pendingKey
        }
        self.service.generateAssertion(keyId, clientDataHash: Data(SHA256.hash(data: Data(proofMessage.utf8)))) { assertion, error in
            Self.onMain {
                guard let assertion, error == nil else {
                    let failure = Self.failure(error)
                    if case .invalidKey = failure, case let .session(sessionId) = identity,
                       self.storage.active?.sessionId == sessionId, self.storage.active?.keyId == keyId {
                        self.storage.active?.invalid = true
                        self.persist()
                    }
                    completion(.failure(failure))
                    return
                }
                completion(.success(assertion.base64EncodedString()))
            }
        }
    }

    private func prepare(_ requested: Pending, completion: @escaping (Result<Attestation, Failure>) -> Void) {
        guard self.isSupported else { completion(.failure(.unsupported)); return }
        guard !self.preparing.contains(requested.scope) else { completion(.failure(.transient)); return }
        var pending = self.storage.pending[requested.scope]
        if pending?.clientData != requested.clientData {
            pending = requested
            self.storage.pending[requested.scope] = requested
            self.persist()
        }
        if let keyId = pending?.keyId, let attestation = pending?.attestation {
            completion(.success(Attestation(keyId: keyId, attestation: attestation)))
            return
        }
        self.preparing.insert(requested.scope)
        var completed = false
        let finish: (Result<Attestation, Failure>) -> Void = { result in
            guard !completed else { return }
            completed = true
            self.preparing.remove(requested.scope)
            completion(result)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { finish(.failure(.transient)) }
        let attest: (String) -> Void = { keyId in
            guard !completed, self.storage.pending[requested.scope]?.clientData == requested.clientData else { finish(.failure(.obsolete)); return }
            self.storage.pending[requested.scope]?.keyId = keyId
            self.persist()
            self.service.attestKey(keyId, clientDataHash: Data(SHA256.hash(data: requested.clientData))) { attestation, error in
                Self.onMain {
                    guard !completed, self.storage.pending[requested.scope]?.keyId == keyId,
                          self.storage.pending[requested.scope]?.clientData == requested.clientData else { finish(.failure(.obsolete)); return }
                    guard let attestation, error == nil else {
                        let failure = Self.failure(error)
                        // invalidKey is definitive for this pending key only. serverUnavailable
                        // and every ambiguous Apple failure keep the exact key + client data.
                        if case .invalidKey = failure { self.storage.pending[requested.scope]?.keyId = nil; self.persist() }
                        finish(.failure(failure))
                        return
                    }
                    let encoded = attestation.base64EncodedString()
                    self.storage.pending[requested.scope]?.attestation = encoded
                    self.persist()
                    finish(.success(Attestation(keyId: keyId, attestation: encoded)))
                }
            }
        }
        if let keyId = pending?.keyId {
            attest(keyId)
        } else {
            self.service.generateKey { keyId, error in
                Self.onMain {
                    guard !completed else { return }
                    guard let keyId, error == nil else { finish(.failure(Self.failure(error))); return }
                    attest(keyId)
                }
            }
        }
    }

    private func promote(scope: String, sessionId: String, expectedKeyId: String?, retainPending: Bool = false) -> Bool {
        guard let pending = self.storage.pending[scope], let keyId = pending.keyId, pending.attestation != nil,
              expectedKeyId == nil || expectedKeyId == keyId else { return false }
        self.storage.active = Active(sessionId: sessionId, keyId: keyId, invalid: false)
        if !retainPending { self.storage.pending.removeValue(forKey: scope) }
        self.persist()
        self.defaults.removeObject(forKey: Self.legacyKey)
        return true
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(self.storage) { self.defaults.set(data, forKey: Self.storageKey) }
    }

    private static func failure(_ error: Error?) -> Failure {
        if let error = error as NSError?, error.domain == DCErrorDomain, error.code == DCError.Code.invalidKey.rawValue { return .invalidKey }
        return .transient
    }

    private static func onMain(_ action: @escaping () -> Void) {
        if Thread.isMainThread { action() } else { DispatchQueue.main.async(execute: action) }
    }
}
