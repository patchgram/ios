import Foundation
import Security
import CryptoKit
import TelegramCore

/// Server-trust policy for Patchgram's API and legacy media backend.
///
/// Leaf certificates rotate frequently. Pin the intermediate/root SPKI per host instead:
/// Let's Encrypt for the current API and Google Trust Services for legacy media services.
/// System trust and hostname validation are required before checking either pin set.
public enum PatchgramEndpointPolicy {
    // Expected SPKI SHA-256 (base64). Both pinned CAs are EC.
    private static let expectedDigests: Set<String> = [
        "kIdp6NNEd8wsugYyyIYFsi1ylMCED3hZbSR8ZFsa/A4=", // Google Trust Services WE1
        "mEflZT5enoR1FuXLgYYGqnVEoZvmf9c2bVBpiOjYQ0c=", // GTS Root R4
    ]

    // Cloudflare can also issue the Patchgram edge certificates from Let's Encrypt.
    private static let patchgramDigests: Set<String> = [
        "s/tdAOmUzd8syaTuqfgGvFcn6DzA5Cmb+Vby1ST+U3Y=", // Let's Encrypt YE2
        "diGVwiVYbubAI3RW4hB9xU8e/CH2GnkuvVFZE8zmgzI=", // ISRG Root X2
    ]

    // The direct API listener has a separate, publicly trusted Let's Encrypt chain. These pins
    // are used only for the explicit origin route, never to relax the Cloudflare HTTPS policy.
    private static let originDigests: Set<String> = [
        "LoMHBotttiDko50Gi13uXW71eIy7LAttI+rYT8wXF4w=", // Let's Encrypt YR1
        "fk6IOKit1ild5647BH06ujSIq5XbCgqlbYl6ANhhi88=", // ISRG Root YR
    ]

    // ASN.1 SubjectPublicKeyInfo headers, so the raw key returned by
    // SecKeyCopyExternalRepresentation can be wrapped back into the exact SPKI DER the digests were
    // computed over. Cloudflare uses EC; the separate origin chain uses RSA.
    private static let ecP256Header: [UInt8] = [
        0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01,
        0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00,
    ]
    private static let ecP384Header: [UInt8] = [
        0x30, 0x76, 0x30, 0x10, 0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01,
        0x06, 0x05, 0x2B, 0x81, 0x04, 0x00, 0x22, 0x03, 0x62, 0x00,
    ]

    // The backend's domains (each with its subdomains) and the API host, from the build
    // configuration's "patchgram" object.
    private static let pinnedDomains = PatchgramBuildConfiguration.apiPinnedDomains
    private static let originHost = URLComponents(string: PatchgramBuildConfiguration.apiOrigin)?.host?.lowercased() ?? ""

    /// Whether requests to `host` are subject to this policy.
    public static func shouldValidate(host: String?) -> Bool {
        guard let host = host?.lowercased() else {
            return false
        }
        return self.pinnedDomains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Evaluate a server-trust challenge. **Fail-closed** for in-scope hosts: the disposition is
    /// `.cancelAuthenticationChallenge` unless the chain both validates against the system trust
    /// store and contains a cert whose SPKI matches an expected digest. Other hosts get default
    /// handling (so a shared session stays usable for anything else).
    public static func evaluate(_ challenge: URLAuthenticationChallenge) -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let serverTrust = challenge.protectionSpace.serverTrust else {
            return (.performDefaultHandling, nil)
        }
        guard shouldValidate(host: challenge.protectionSpace.host) else {
            return (.performDefaultHandling, nil)
        }
        // Require the chain to validate against the system trust store first.
        var trustError: CFError?
        guard SecTrustEvaluateWithError(serverTrust, &trustError) else {
            return (.cancelAuthenticationChallenge, nil)
        }
        // Then require one of the pinned CAs in the validated chain. Cloudflare's edge certificate for
        // the Patchgram domains may come from either Google Trust Services or Let's Encrypt, so both are accepted.
        let digests = self.expectedDigests.union(self.patchgramDigests)
        let chain = (SecTrustCopyCertificateChain(serverTrust) as? [SecCertificate]) ?? []
        for certificate in chain {
            if let digest = self.spkiSHA256Base64(for: certificate), digests.contains(digest) {
                return (.useCredential, URLCredential(trust: serverTrust))
            }
        }
        return (.cancelAuthenticationChallenge, nil)
    }

    /// Authenticate the existing API hostname when connecting to its explicit origin address.
    /// Routing changes only the TCP destination; hostname validation and CA pinning stay required.
    static func evaluateOriginTrust(_ trust: SecTrust, host: String) -> Bool {
        guard host.lowercased() == originHost,
              SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, host as CFString)) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else { return false }
        return ((SecTrustCopyCertificateChain(trust) as? [SecCertificate]) ?? []).contains { certificate in
            guard let digest = self.spkiSHA256Base64(for: certificate) else { return false }
            return self.originDigests.contains(digest)
        }
    }

    static func spkiSHA256Base64(for certificate: SecCertificate) -> String? {
        guard let publicKey = SecCertificateCopyKey(certificate),
              let attributes = SecKeyCopyAttributes(publicKey) as? [CFString: Any],
              let keyData = SecKeyCopyExternalRepresentation(publicKey, nil) as Data? else {
            return nil
        }
        guard let keyType = attributes[kSecAttrKeyType] as? String else { return nil }
        if keyType == (kSecAttrKeyTypeRSA as String) {
            // SecKey exports RSA as PKCS#1. Wrap it in SubjectPublicKeyInfo before hashing.
            let algorithm = Data([0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01, 0x05, 0x00])
            let bitString = self.der(tag: 0x03, body: Data([0]) + keyData)
            return Data(SHA256.hash(data: self.der(tag: 0x30, body: algorithm + bitString))).base64EncodedString()
        }
        guard keyType == (kSecAttrKeyTypeECSECPrimeRandom as String) else { return nil }
        let keySize = (attributes[kSecAttrKeySizeInBits] as? Int) ?? 0
        let header: [UInt8]
        switch keySize {
        case 256:
            header = self.ecP256Header
        case 384:
            header = self.ecP384Header
        default:
            return nil
        }
        var spki = Data(header)
        spki.append(keyData)
        return Data(SHA256.hash(data: spki)).base64EncodedString()
    }

    private static func der(tag: UInt8, body: Data) -> Data {
        var length = body.count
        var encoded: [UInt8] = []
        repeat {
            encoded.insert(UInt8(length & 0xff), at: 0)
            length >>= 8
        } while length > 0
        let prefix: [UInt8] = body.count < 128 ? [UInt8(body.count)] : [0x80 | UInt8(encoded.count)] + encoded
        return Data([tag] + prefix) + body
    }
}

/// Delegate that applies `PatchgramEndpointPolicy` to a session's server-trust challenges.
public final class PatchgramEndpointSessionDelegate: NSObject, URLSessionDelegate {
    public static let shared = PatchgramEndpointSessionDelegate()

    public func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let (disposition, credential) = PatchgramEndpointPolicy.evaluate(challenge)
        completionHandler(disposition, credential)
    }
}

/// Shared API transport. Cloudflare and the explicit origin each require their own trusted CA pins.
public enum PatchgramEndpointSession {
    public static let shared: PatchgramAPITransport = {
        let session = URLSession(configuration: .default, delegate: PatchgramEndpointSessionDelegate.shared, delegateQueue: nil)
        let url = URL(string: PatchgramVerificationConfiguration.snapshotURLString)!
        var origin = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        origin.path = ""
        origin.query = nil
        // Both HTTPS and WSS go to this one API host and use its normal pinned TLS chain.
        return PatchgramAPITransport(origin: origin.url!, session: session, headers: PatchgramVerificationConfiguration.apiRequestHeaders ?? [:])
    }()
}
