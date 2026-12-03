import Foundation
import CryptoKit
import Security
import UIKit

private struct PatchgramCrashDeviceRegistrationResponse: Decodable {
    let deviceId: String
}

/// Per-device signing identity for shared settings profiles.
/// The historical storage keys and registration endpoint preserve existing device registrations.
public final class PatchgramCrashDeviceIdentity {
    public static let shared = PatchgramCrashDeviceIdentity()

    private static let deviceIdDefaultsKey = "patchgram.crash.deviceId"
    // The registration is only valid for the key it was made with. A device restored from a backup
    // keeps this identifier but not the Secure Enclave key behind it, so the fingerprint is stored
    // alongside and re-registration is triggered when the two stop matching.
    private static let fingerprintDefaultsKey = "patchgram.crash.deviceKeyFingerprint"
    private static let secureEnclaveKeyTag = "cc.patchgram.crash.device-signing-key-v1"
    private static let simulatorKeyService = "cc.patchgram.crash"
    private static let simulatorKeyAccount = "device-signing-key-v1"

    private let queue = DispatchQueue(label: "cc.patchgram.crash.identity")
    private var registrationInFlight = false
    private var pendingCompletions: [(String?) -> Void] = []

    private init() {
    }

    public var deviceId: String? {
        guard let deviceId = UserDefaults.standard.string(forKey: Self.deviceIdDefaultsKey),
              let fingerprint = UserDefaults.standard.string(forKey: Self.fingerprintDefaultsKey),
              fingerprint == self.currentFingerprint() else {
            return nil
        }
        return deviceId
    }

    /// Returns the identifier this device is registered under, enrolling it first if needed.
    /// Answers nil when the key is unavailable or the backend cannot be reached.
    public func prepare(completion: @escaping (String?) -> Void) {
        if let deviceId = self.deviceId {
            completion(deviceId)
            return
        }
        self.queue.async {
            self.pendingCompletions.append(completion)
            guard !self.registrationInFlight else {
                return
            }
            self.registrationInFlight = true
            self.register { deviceId in
                self.queue.async {
                    self.registrationInFlight = false
                    let completions = self.pendingCompletions
                    self.pendingCompletions = []
                    for pending in completions {
                        pending(deviceId)
                    }
                }
            }
        }
    }

    public func signature(for data: Data) -> Data? {
        guard let key = self.signingKey() else {
            return nil
        }
        switch key {
        case let .secureEnclave(privateKey):
            var error: Unmanaged<CFError>?
            let signature = SecKeyCreateSignature(privateKey, .ecdsaSignatureMessageX962SHA256, data as CFData, &error)
            error?.release()
            return signature as Data?
        case let .keychain(privateKey):
            return try? privateKey.signature(for: data).derRepresentation
        }
    }

    private func register(completion: @escaping (String?) -> Void) {
        guard let url = URL(string: PatchgramVerificationConfiguration.crashDevicesURLString),
              let publicKey = self.publicKeyRepresentation(),
              let fingerprint = self.currentFingerprint() else {
            completion(nil)
            return
        }
        let payload: [String: Any] = [
            "publicKey": publicKey.base64EncodedString(),
            "deviceName": PatchgramDeviceDescription.current
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else {
            completion(nil)
            return
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20.0)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in PatchgramVerificationConfiguration.apiRequestHeaders ?? [:] {
            request.setValue(value, forHTTPHeaderField: name)
        }
        PatchgramEndpointSession.shared.dataTask(with: request) { data, response, _ in
            guard let httpResponse = response as? HTTPURLResponse, (200 ..< 300).contains(httpResponse.statusCode),
                  let data,
                  let decoded = try? JSONDecoder().decode(PatchgramCrashDeviceRegistrationResponse.self, from: data),
                  !decoded.deviceId.isEmpty else {
                completion(nil)
                return
            }
            let defaults = UserDefaults.standard
            defaults.set(decoded.deviceId, forKey: Self.deviceIdDefaultsKey)
            defaults.set(fingerprint, forKey: Self.fingerprintDefaultsKey)
            completion(decoded.deviceId)
        }.resume()
    }

    private func currentFingerprint() -> String? {
        guard let publicKey = self.publicKeyRepresentation() else {
            return nil
        }
        return SHA256.hash(data: publicKey).map({ String(format: "%02x", $0) }).joined()
    }

    private func publicKeyRepresentation() -> Data? {
        switch self.signingKey() {
        case let .secureEnclave(privateKey):
            guard let publicKey = SecKeyCopyPublicKey(privateKey),
                  let representation = SecKeyCopyExternalRepresentation(publicKey, nil) else {
                return nil
            }
            return Self.p256SPKIRepresentation(representation as Data)
        case let .keychain(privateKey):
            return privateKey.publicKey.derRepresentation
        case nil:
            return nil
        }
    }

    private enum SigningKey {
        case secureEnclave(SecKey)
        case keychain(P256.Signing.PrivateKey)
    }

    private func signingKey() -> SigningKey? {
        #if targetEnvironment(simulator)
        // No Secure Enclave here, and a simulator build is a development build anyway.
        return self.simulatorSigningKey().map(SigningKey.keychain)
        #else
        let tag = Self.secureEnclaveKeyTag.data(using: .utf8)!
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

        // Keep existing key accessibility when creating a signing identity.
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
        return privateKey.map(SigningKey.secureEnclave)
        #endif
    }

    private func simulatorSigningKey() -> P256.Signing.PrivateKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.simulatorKeyService,
            kSecAttrAccount as String: Self.simulatorKeyAccount,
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
            kSecAttrService as String: Self.simulatorKeyService,
            kSecAttrAccount as String: Self.simulatorKeyAccount,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: key.rawRepresentation
        ]
        guard SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess else {
            return nil
        }
        return key
    }

    // SecKeyCopyExternalRepresentation hands back a bare X9.63 point; the backend loads SPKI DER,
    // as it already does for the Premium device keys.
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
