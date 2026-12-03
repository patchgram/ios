import Foundation
public let DCErrorDomain = "com.apple.devicecheck.error"
public enum DCError { public enum Code: Int { case unknownSystemFailure = 0, featureUnsupported = 1, invalidInput = 2, invalidKey = 3, serverUnavailable = 4 } }
public final class DCAppAttestService {
    public static let shared = DCAppAttestService()
    public var isSupported = true
    public var generatedKeys = 0
    public var deferKeyGeneration = false
    public var keyCalls: [(String?, Error?) -> Void] = []
    public var attestCalls: [(String, Data, (Data?, Error?) -> Void)] = []
    public var assertionCalls: [(String, Data, (Data?, Error?) -> Void)] = []
    public func generateKey(completionHandler: @escaping (String?, Error?) -> Void) {
        generatedKeys += 1
        if deferKeyGeneration { keyCalls.append(completionHandler) } else { completionHandler("key-\(generatedKeys)", nil) }
    }
    public func attestKey(_ keyId: String, clientDataHash: Data, completionHandler: @escaping (Data?, Error?) -> Void) {
        attestCalls.append((keyId, clientDataHash, completionHandler))
    }
    public func generateAssertion(_ keyId: String, clientDataHash: Data, completionHandler: @escaping (Data?, Error?) -> Void) {
        assertionCalls.append((keyId, clientDataHash, completionHandler))
    }
}
