import Foundation
import SwiftSignalKit
import MtProtoKit

// Diagnostic logging for the sign-in path. The problem it exists for is a `sendCode` that never
// returns: the alert is the generic network error with "Use Proxy", which is indistinguishable from
// the server dropping the request, from the connection never carrying it, and from a verification
// challenge nobody answered. These lines tell those apart: the request line carries the datacenter,
// engine, api_id and the `system_code` in use; the result line carries the elapsed time and either
// the answer's shape or the server's error code.
//
// Everything that identifies the user or a verification pair is written as a short hash. The full
// phone number, the auth token, the code hash, the nonce and the secret never enter the log.
public enum AuthorizationLog {
    /// First 4 bytes of SHA-256, hex: the `sha256[:8]` the stand documents use.
    public static func fingerprint(_ data: Data) -> String {
        guard !data.isEmpty else {
            return "empty"
        }
        return sha256Digest(data).prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    public static func fingerprint(_ string: String) -> String {
        return self.fingerprint(Data(string.utf8))
    }

    /// Country prefix, last two digits and the digit count — enough to tell two attempts apart.
    public static func maskPhone(_ number: String) -> String {
        let digits = number.filter { $0.isNumber }
        guard digits.count > 4 else {
            return "+… (\(digits.count) digits)"
        }
        return "+\(digits.prefix(2))…\(digits.suffix(2)) (\(digits.count) digits)"
    }

    public static func describe(_ error: MTRpcError) -> String {
        let description = error.errorDescription ?? "<none>"
        return "code=\(error.errorCode) description=\(description)"
    }

    public static func log(_ message: @autoclosure () -> String) {
        Logger.shared.log("Authorization", message())
    }
}

/// Wraps one authorization RPC so the log shows when it left, what the network looked like then,
/// how long it waited and how it ended. Use it directly around `network.request(...)`; the caller's
/// own `map`/`catch` stays above it, so the logged end is the transport verdict, not the mapped
/// `AuthorizationCodeRequestError`.
func loggedAuthorizationRequest<T>(
    _ name: String,
    network: Network,
    detail: @autoclosure @escaping () -> String,
    request: Signal<T, MTRpcError>,
    describeResponse: @escaping (T) -> String
) -> Signal<T, MTRpcError> {
    return Signal { subscriber in
        let start = CFAbsoluteTimeGetCurrent()
        let environment = network.context.apiEnvironment
        var context = "engine=\(network.engineKind.rawValue) dc=\(network.datacenterId) apiId=\(environment.apiId)"
        if let systemCode = environment.systemCode {
            context += " systemCode=\(AuthorizationLog.fingerprint(systemCode))"
        } else {
            context += " systemCode=none"
        }
        if let proxy = environment.socksProxySettings {
            context += " proxy=\(proxy.ip):\(proxy.port)"
        } else {
            context += " proxy=none"
        }
        AuthorizationLog.log("→ \(name) \(context) \(detail())")

        let disposable = request.start(next: { value in
            let elapsed = Int((CFAbsoluteTimeGetCurrent() - start) * 1000.0)
            AuthorizationLog.log("← \(name) \(elapsed) ms \(describeResponse(value))")
            subscriber.putNext(value)
        }, error: { error in
            let elapsed = Int((CFAbsoluteTimeGetCurrent() - start) * 1000.0)
            AuthorizationLog.log("✕ \(name) \(elapsed) ms \(AuthorizationLog.describe(error))")
            subscriber.putError(error)
        }, completed: {
            subscriber.putCompletion()
        })
        return disposable
    }
}