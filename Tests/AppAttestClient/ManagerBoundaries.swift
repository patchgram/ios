import Foundation
import CryptoKit
import TelegramCore

let testRoot = Curve25519.Signing.PrivateKey()
let testEnvelopeKey = Curve25519.KeyAgreement.PrivateKey()
enum PatchgramVerificationConfiguration {
    static var premiumManifestRootPublicKey: String { testRoot.publicKey.rawRepresentation.base64EncodedString() }
    static let apiRequestHeaders: [String: String]? = nil
    static let premiumAppStoreRedeemURLString = "https://premium.test/redeem"
    static func premiumAppStoreClaimURLString(_ id: String) -> String { "https://premium.test/claim/\(id)" }
    static let premiumChallengesURLString = "https://premium.test" + String(PatchgramConst.Premium.challengePathPrefix.dropLast())
    static let premiumManifestURLString = "https://premium.test/manifest"
    static let premiumRegistrationURLString = "https://premium.test/registration"
    static let premiumBadgesURLString = "https://premium.test/badges"
    static let premiumRedoLayoutURLString = "https://premium.test/redo-layout"
    static func premiumEntitlementURLString(telegramId: Int64) -> String { "https://premium.test/entitlement/\(telegramId)" }
    static func premiumSessionRefreshURLString(_ id: String) -> String { "https://premium.test" + PatchgramConst.Premium.sessionPathPrefix + "\(id)/refresh" }
    static func premiumSessionRevokeURLString(_ id: String) -> String { "https://premium.test" + PatchgramConst.Premium.sessionPathPrefix + "\(id)/revoke" }
    static func premiumChallengeURLString(_ id: String) -> String { "https://premium.test" + PatchgramConst.Premium.challengePathPrefix + id }
    static func premiumChallengePollURLString(_ id: String) -> String { "https://premium.test" + PatchgramConst.Premium.challengePathPrefix + "\(id)/poll" }
}
public struct PatchgramRedoLayoutEntry: Codable, Equatable { public let id: String; public let after: Int }
enum PatchgramDeviceDescription { static let current = "Test device" }
public enum PatchgramRegistrationDateOutcome { case unavailable, notFound, resolved(month: Int32, year: Int32, accuracyPercent: Int32) }
final class PatchgramEndpointSession {
    static let shared = PatchgramEndpointSession()
    final class Task {
        let request: URLRequest
        let completion: (Data?, URLResponse?, Error?) -> Void
        var cancelled = false
        init(_ request: URLRequest, _ completion: @escaping (Data?, URLResponse?, Error?) -> Void) { self.request = request; self.completion = completion }
        func resume() { PatchgramEndpointSession.shared.tasks.append(self) }
        func cancel() { cancelled = true }
        func respond(_ payload: [String: Any], status: Int = 200, signed: Bool = true) {
            let requestId = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])?["requestId"] as? String ?? "missing"
            let serialized = String(data: try! JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), encoding: .utf8)!
            let message = ["PATCHGRAM_PREMIUM_RESPONSE_V1", request.httpMethod!, request.url!.path, requestId, serialized].joined(separator: "\n")
            let data = signed ? try! JSONSerialization.data(withJSONObject: ["requestId": requestId, "payload": serialized, "signature": try! testRoot.signature(for: Data(message.utf8)).base64EncodedString()]) : Data(serialized.utf8)
            completion(data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil), nil)
        }
    }
    var tasks: [Task] = []
    func dataTask(with request: URLRequest, completionHandler: @escaping (Data?, URLResponse?, Error?) -> Void) -> Task { return Task(request, completionHandler) }
}
func installManifest(_ defaults: UserDefaults) {
    let formatter = ISO8601DateFormatter()
    let from = formatter.string(from: Date().addingTimeInterval(-3600))
    let until = formatter.string(from: Date().addingTimeInterval(86400))
    let key = testEnvelopeKey.publicKey.rawRepresentation.base64EncodedString()
    let canonical = ["PATCHGRAM_PREMIUM_KEY_MANIFEST_V1", "1", "test", "X25519-HKDF-SHA256-AES-256-GCM", key, from, until].joined(separator: "\n")
    let value: [String: Any] = ["version": 1, "keyId": "test", "algorithm": "X25519-HKDF-SHA256-AES-256-GCM", "publicKey": key, "validFrom": from, "validUntil": until, "signature": try! testRoot.signature(for: Data(canonical.utf8)).base64EncodedString()]
    defaults.set(try! JSONSerialization.data(withJSONObject: value), forKey: "patchgram.premium.crypto.manifest")
}

func decryptPayload(_ task: PatchgramEndpointSession.Task) -> [String: Any] {
    let envelope = try! JSONSerialization.jsonObject(with: task.request.httpBody!) as! [String: Any]
    let requestId = envelope["requestId"] as! String
    let keyId = envelope["keyId"] as! String
    let aad = ["PATCHGRAM_PREMIUM_ENVELOPE_V1", task.request.httpMethod!, task.request.url!.path, keyId, requestId, String((envelope["timestamp"] as! NSNumber).int64Value), envelope["ephemeralPublicKey"] as! String, envelope["nonce"] as! String].joined(separator: "\n")
    let publicKey = try! Curve25519.KeyAgreement.PublicKey(rawRepresentation: Data(base64Encoded: envelope["ephemeralPublicKey"] as! String)!)
    let key = try! testEnvelopeKey.sharedSecretFromKeyAgreement(with: publicKey).hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data("PATCHGRAM_PREMIUM_ENVELOPE_V1\n\(keyId)\n\(requestId)".utf8), sharedInfo: Data("PATCHGRAM_PREMIUM_ENVELOPE_KEY_V1".utf8), outputByteCount: 32)
    let sealed = try! AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: Data(base64Encoded: envelope["nonce"] as! String)!), ciphertext: Data(base64Encoded: envelope["ciphertext"] as! String)!, tag: Data(base64Encoded: envelope["tag"] as! String)!)
    return try! JSONSerialization.jsonObject(with: AES.GCM.open(sealed, using: key, authenticating: Data(aad.utf8))) as! [String: Any]
}
func envelope(_ task: PatchgramEndpointSession.Task) -> [String: Any] { return try! JSONSerialization.jsonObject(with: task.request.httpBody!) as! [String: Any] }
func grant(session: String = "session", duration: Double = 120) -> [String: Any] {
    let issued = Date().timeIntervalSince1970
    let claims: [String: Any] = ["iss": "patchgram", "sub": "123", "deviceSessionId": session, "iat": issued, "exp": issued + duration]
    let encoded = try! JSONSerialization.data(withJSONObject: claims).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    return ["token": "header.\(encoded).signature", "premium": ["active": true, "planId": "year", "expiresAt": ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))]]
}
