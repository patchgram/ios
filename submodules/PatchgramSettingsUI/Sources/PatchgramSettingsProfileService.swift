import Foundation
import CryptoKit
import PatchgramLegacyUI
import TelegramUIPreferences
import PatchgramPreferences

// Patchgram: publishing and fetching shared settings profiles.
//
// Publishing is signed with the device's Secure Enclave key.
// That is not authentication of a person: enrolment is open, so it proves only that a publish came
// from a device the backend has seen before. What it buys is that a single device can be rate
// limited or revoked without a shared secret living in the binary, and that a captured request
// cannot be replayed (the nonce and the timestamp skew see to that).
//
// Fetching needs only the code. A profile is not a secret — it is meant to be handed around — but
// the code is random and long enough that the set of published profiles cannot be walked.
//
// **Nothing fetched here is trusted.** The payload is passed through `sanitizedForImport()` before
// it is shown or stored, which rebuilds it from the local field registry: unknown keys, wrong types,
// out-of-range values and every non-shareable field are dropped. The server validates the same way
// on the way in; this is the half that still holds if the server is wrong or hostile.

public struct PatchgramRemoteProfile: Equatable {
    public let code: String
    public let name: String
    public let emoji: String?
    public let payload: PatchgramProfilePayload
    public let expiresAt: Date?
}

public enum PatchgramSettingsProfileServiceError: Error {
    case notConfigured
    /// The device could not enrol, so the request cannot be signed. Publishing is refused rather
    /// than downgraded to unsigned: an unsigned profile has no value that
    /// outweighs letting the endpoint be written to anonymously.
    case notSigned
    case network
    case notFound
    case rateLimited
    case server(String)

    public var displayText: String {
        switch self {
        case .notConfigured, .notSigned:
            return patchgramLocalized("Could not reach the Patchgram server. Check your connection and try again.")
        case .network:
            return patchgramLocalized("Could not reach the Patchgram server. Check your connection and try again.")
        case .notFound:
            return patchgramLocalized("This profile link is no longer valid.")
        case .rateLimited:
            return patchgramLocalized("Too many attempts. Try again later.")
        case let .server(message):
            return message
        }
    }
}

public enum PatchgramSettingsProfileService {
    private static let timeoutInterval: TimeInterval = 20.0

    // MARK: Links

    /// The client owns `pg://`, so profile links route directly to its profile importer.
    /// The bot link is the shareable form for other clients and browsers.
    public static func shareLink(code: String) -> String {
        return "pg://pgprofile?code=\(code)"
    }

    public static func webShareLink(code: String) -> String {
        return "https://t.me/\(PatchgramVerificationConfiguration.botUsername)?start=pgprofile_\(code)"
    }

    /// Pulls a code out of whatever the user pasted: a bare code, a tg:// link, the bot start link,
    /// or any of those with surrounding text.
    public static func parseCode(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return nil
        }
        var candidates: [String] = []
        if let url = URL(string: trimmed) {
            if let query = url.query {
                for pair in query.components(separatedBy: "&") {
                    let parts = pair.components(separatedBy: "=")
                    if parts.count == 2, parts[0].lowercased() == "code" {
                        candidates.append(parts[1])
                    }
                    if parts.count == 2, parts[0].lowercased() == "start", parts[1].hasPrefix("pgprofile_") {
                        candidates.append(String(parts[1].dropFirst("pgprofile_".count)))
                    }
                }
            }
            if let last = url.pathComponents.last {
                candidates.append(last)
            }
        }
        candidates.append(trimmed)
        // Also scan raw text, so pasting a whole sentence with a link in it still works.
        for token in trimmed.components(separatedBy: CharacterSet(charactersIn: " \n\t/?&=")) {
            candidates.append(token.hasPrefix("pgprofile_") ? String(token.dropFirst("pgprofile_".count)) : token)
        }
        for candidate in candidates {
            let normalized = self.normalizeCode(candidate)
            if self.isValidCode(normalized) {
                return normalized
            }
        }
        return nil
    }

    // Mirrors `normalizeProfileCode` on the backend: the alphabet has no I, L, O or U, so the
    // characters a reader would substitute are folded rather than rejected.
    public static func normalizeCode(_ value: String) -> String {
        var result = ""
        for character in value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
            switch character {
            case "I", "L":
                result.append("1")
            case "O":
                result.append("0")
            case "U":
                result.append("V")
            default:
                result.append(character)
            }
        }
        return result
    }

    public static func isValidCode(_ value: String) -> Bool {
        guard value.count == 12 else {
            return false
        }
        let alphabet = Set("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
        return value.allSatisfy({ alphabet.contains($0) })
    }

    // MARK: Requests

    /// Wraps a completion so it always runs on the main queue.
    ///
    /// `PatchgramCrashDeviceIdentity.prepare` answers on its own serial queue, and `URLSession`
    /// answers on a delegate queue. Every caller here drives SwiftUI `@Published` state, which must
    /// only be written from the main thread — off-main writes do not crash loudly, they corrupt the
    /// view graph, which is what a screen that hangs until it is re-entered looks like.
    private static func onMain<T>(_ completion: @escaping (T) -> Void) -> (T) -> Void {
        return { value in
            if Thread.isMainThread {
                completion(value)
            } else {
                DispatchQueue.main.async {
                    completion(value)
                }
            }
        }
    }

    public static func publish(
        name: String,
        emoji: String?,
        payload: PatchgramProfilePayload,
        completion rawCompletion: @escaping (Result<(code: String, expiresAt: Date?), PatchgramSettingsProfileServiceError>) -> Void
    ) {
        let completion = self.onMain(rawCompletion)
        let shareable = payload.shareable()
        guard !shareable.isEmpty else {
            completion(.failure(.server(patchgramLocalized("Profile is empty"))))
            return
        }
        guard let url = URL(string: PatchgramVerificationConfiguration.profilesURLString),
              !PatchgramVerificationConfiguration.profilesURLString.isEmpty else {
            completion(.failure(.notConfigured))
            return
        }

        var body: [String: Any] = [
            "name": name,
            "payload": self.jsonObject(from: shareable)
        ]
        if let emoji, !emoji.isEmpty {
            body["emoji"] = emoji
        }
        guard let bodyData = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else {
            completion(.failure(.server(patchgramLocalized("Profile is empty"))))
            return
        }

        PatchgramCrashDeviceIdentity.shared.prepare { deviceId in
            guard let deviceId else {
                completion(.failure(.notSigned))
                return
            }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: self.timeoutInterval)
            request.httpMethod = "POST"
            request.httpBody = bodyData
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            self.applyCommonHeaders(to: &request)
            guard self.sign(request: &request, deviceId: deviceId, body: bodyData) else {
                completion(.failure(.notSigned))
                return
            }

            self.perform(request) { result in
                switch result {
                case let .success(data):
                    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let code = object["code"] as? String else {
                        completion(.failure(.network))
                        return
                    }
                    let expiresAt = (object["expiresAt"] as? String).flatMap({ ISO8601DateFormatter().date(from: $0) })
                    completion(.success((code: code, expiresAt: expiresAt)))
                case let .failure(error):
                    if case .notFound = error {
                        completion(.failure(.server(patchgramLocalized("Profile sharing is not available on the server yet."))))
                    } else {
                        completion(.failure(error))
                    }
                }
            }
        }
    }

    public static func fetch(
        code: String,
        completion rawCompletion: @escaping (Result<PatchgramRemoteProfile, PatchgramSettingsProfileServiceError>) -> Void
    ) {
        let completion = self.onMain(rawCompletion)
        let normalized = self.normalizeCode(code)
        guard self.isValidCode(normalized) else {
            completion(.failure(.notFound))
            return
        }
        let base = PatchgramVerificationConfiguration.profilesURLString
        guard !base.isEmpty, let url = URL(string: base + "/" + normalized) else {
            completion(.failure(.notConfigured))
            return
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: self.timeoutInterval)
        request.httpMethod = "GET"
        self.applyCommonHeaders(to: &request)

        self.perform(request) { result in
            switch result {
            case let .success(data):
                guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let code = object["code"] as? String,
                      let rawName = object["name"] as? String,
                      let payloadObject = object["payload"] else {
                    completion(.failure(.network))
                    return
                }
                guard let payloadData = try? JSONSerialization.data(withJSONObject: payloadObject),
                      let decoded = try? JSONDecoder().decode(PatchgramProfilePayload.self, from: payloadData) else {
                    completion(.failure(.network))
                    return
                }
                let payload = decoded.sanitizedForImport()
                guard !payload.isEmpty else {
                    completion(.failure(.notFound))
                    return
                }
                let expiresAt = (object["expiresAt"] as? String).flatMap({ ISO8601DateFormatter().date(from: $0) })
                completion(.success(PatchgramRemoteProfile(
                    code: code,
                    name: self.sanitizedName(rawName),
                    emoji: (object["emoji"] as? String).flatMap({ $0.isEmpty ? nil : String($0.prefix(8)) }),
                    payload: payload,
                    expiresAt: expiresAt
                )))
            case let .failure(error):
                completion(.failure(error))
            }
        }
    }

    public static func revoke(
        code: String,
        completion rawCompletion: @escaping (Result<Void, PatchgramSettingsProfileServiceError>) -> Void
    ) {
        let completion = self.onMain(rawCompletion)
        let normalized = self.normalizeCode(code)
        let base = PatchgramVerificationConfiguration.profilesURLString
        guard self.isValidCode(normalized), !base.isEmpty,
              let url = URL(string: base + "/" + normalized + "/revoke") else {
            completion(.failure(.notConfigured))
            return
        }
        PatchgramCrashDeviceIdentity.shared.prepare { deviceId in
            guard let deviceId else {
                completion(.failure(.notSigned))
                return
            }
            // An empty body would be sent as Content-Type: application/json with nothing in it,
            // which the server's JSON parser rejects before the route runs. "{}" is the smallest
            // body that parses, and the signature covers exactly these bytes.
            let bodyData = Data("{}".utf8)
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: self.timeoutInterval)
            request.httpMethod = "POST"
            request.httpBody = bodyData
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            self.applyCommonHeaders(to: &request)
            guard self.sign(request: &request, deviceId: deviceId, body: bodyData) else {
                completion(.failure(.notSigned))
                return
            }
            self.perform(request) { result in
                switch result {
                case .success:
                    completion(.success(Void()))
                case let .failure(error):
                    completion(.failure(error))
                }
            }
        }
    }

    // MARK: Plumbing

    private static func sanitizedName(_ value: String) -> String {
        let cleaned = self.sanitizedText(value, limit: PatchgramSettingsProfile.maximumNameLength)
        return cleaned.isEmpty ? patchgramLocalized("Profile") : cleaned
    }

    /// Text arriving from the server is text somebody else typed. The server strips control
    /// characters and bidi overrides already; doing it again here means a server bug or a swapped
    /// endpoint cannot put a reordering override into the Patchgram UI.
    private static func sanitizedText(_ value: String, limit: Int) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x00 ... 0x1F, 0x7F, 0x200B ... 0x200F, 0x2028, 0x2029, 0x202A ... 0x202E, 0x2066 ... 0x2069:
                scalars.append(" ")
            default:
                scalars.append(scalar)
            }
        }
        let cleaned = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        return String(cleaned.prefix(limit))
    }

    private static func jsonObject(from payload: PatchgramProfilePayload) -> [String: Any] {
        var bools: [String: Any] = [:]
        for (key, value) in payload.bools {
            bools[key] = value
        }
        var ints: [String: Any] = [:]
        for (key, value) in payload.ints {
            ints[key] = Int(value)
        }
        var nullableInts: [String: Any] = [:]
        for (key, value) in payload.nullableInts {
            nullableInts[key] = value.value.flatMap({ Int($0) }) ?? NSNull()
        }
        var object: [String: Any] = [
            "version": Int(payload.version),
            "bools": bools,
            "ints": ints,
            "nullableInts": nullableInts,
            "strings": payload.strings,
            "stringArrays": payload.stringArrays,
            "intArrays": payload.intArrays.mapValues { values in values.map { Int($0) } }
        ]
        if let appearance = payload.appearance, appearance.isValid,
           let data = try? JSONEncoder().encode(appearance),
           let encoded = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            object["appearance"] = encoded
        }
        // localAppearance contains device-bound resource references and must never be published.
        return object
    }

    private static func applyCommonHeaders(to request: inout URLRequest) {
        for (name, value) in PatchgramVerificationConfiguration.apiRequestHeaders ?? [:] {
            request.setValue(value, forHTTPHeaderField: name)
        }
    }

    private static func sign(request: inout URLRequest, deviceId: String, body: Data) -> Bool {
        let nonce = UUID().uuidString
        let timestamp = ISO8601DateFormatter().string(from: Date())
        let bodyDigest = SHA256.hash(data: body).map({ String(format: "%02x", $0) }).joined()
        let canonical = [
            "pgprofile-v1",
            deviceId,
            nonce,
            timestamp,
            bodyDigest
        ].joined(separator: "\n")
        guard let canonicalData = canonical.data(using: .utf8),
              let signature = PatchgramCrashDeviceIdentity.shared.signature(for: canonicalData) else {
            return false
        }
        request.setValue(deviceId, forHTTPHeaderField: "X-Patchgram-Profile-Device")
        request.setValue(nonce, forHTTPHeaderField: "X-Patchgram-Profile-Nonce")
        request.setValue(timestamp, forHTTPHeaderField: "X-Patchgram-Profile-Timestamp")
        request.setValue(signature.base64EncodedString(), forHTTPHeaderField: "X-Patchgram-Profile-Signature")
        return true
    }

    private static func perform(
        _ request: URLRequest,
        completion: @escaping (Result<Data, PatchgramSettingsProfileServiceError>) -> Void
    ) {
        PatchgramEndpointSession.shared.dataTask(with: request) { data, response, _ in
            let deliver = completion
            guard let httpResponse = response as? HTTPURLResponse else {
                deliver(.failure(.network))
                return
            }
            let data = data ?? Data()
            switch httpResponse.statusCode {
            case 200 ..< 300:
                deliver(.success(data))
            case 404:
                deliver(.failure(.notFound))
            case 429:
                deliver(.failure(.rateLimited))
            default:
                if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let message = object["error"] as? String, !message.isEmpty {
                    deliver(.failure(.server(self.sanitizedText(message, limit: 200))))
                } else {
                    deliver(.failure(.network))
                }
            }
        }.resume()
    }
}
